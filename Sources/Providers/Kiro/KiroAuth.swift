import Foundation

// Kiro accounts sign in one of two ways, both with a device code, so no redirect is needed.
//
// AWS Builder ID uses AWS's own SSO-OIDC service: Tidemark registers a public client of its own for each sign-in
// (RegisterClient, as every AWS tool does), the user approves the code at AWS, and the token endpoint hands out an
// access and refresh token. The client's id and secret are kept with the tokens, in the Keychain, since a refresh
// needs them.
//
// Google and GitHub accounts use Kiro's own sign-in service, as Kiro's command line tool does when it runs where it
// can't open a browser: a code for the chosen identity provider, approved on Kiro's site, then tokens and the Kiro
// profile they belong to.

enum KiroAuth {
    /// Credential fields.
    enum Field {
        static let clientID = "clientId", clientSecret = "clientSecret", profile = "profileArn"
        /// An id of the sign-in's own, for an account the usage answer doesn't name.
        static let account = "account"
    }

    // MARK: AWS Builder ID

    enum BuilderID {
        static let oidc = URL(string: "https://oidc.us-east-1.amazonaws.com")!
        static let startURL = "https://view.awsapps.com/start"
        static let scopes = ["codewhisperer:completions", "codewhisperer:analysis", "codewhisperer:conversations"]

        /// The client each sign-in registers, until its code is approved.
        private actor Clients {
            var clients: [String: Client] = [:]
            func set(_ deviceCode: String, _ client: Client?) { clients[deviceCode] = client }
            func get(_ deviceCode: String) -> Client? { clients[deviceCode] }
        }
        private static let clients = Clients()

        struct Client: Equatable, Sendable {
            let id: String
            let secret: String
        }

        static let flow = DeviceCodeFlow(
            start: { http throws(FetchFailure) in
                let client = try await http.decode(request("client/register", [
                    "clientName": "Tidemark", "clientType": "public", "scopes": scopes])) { try registered($0) }
                let device = try await http.decode(request("device_authorization", [
                    "clientId": client.id, "clientSecret": client.secret, "startUrl": startURL])) { try deviceCode($0) }
                await clients.set(device.deviceCode, client)
                return device
            },
            poll: { device, http throws(FetchFailure) in
                guard let client = await clients.get(device.deviceCode) else { throw .signInRequired }
                let (data, response) = try await http.send(request("token", [
                    "clientId": client.id, "clientSecret": client.secret, "deviceCode": device.deviceCode,
                    "grantType": "urn:ietf:params:oauth:grant-type:device_code"]))
                let poll = try poll(status: response.statusCode, body: data, client: client)
                if case .approved = poll { await clients.set(device.deviceCode, nil) }
                return poll
            },
            refresh: { credential, http throws(FetchFailure) in
                guard let refresh = credential.refresh, let id = credential.fields[Field.clientID],
                      let secret = credential.fields[Field.clientSecret] else { throw .signInRequired }
                let (data, response) = try await http.send(request("token", [
                    "clientId": id, "clientSecret": secret, "grantType": "refresh_token", "refreshToken": refresh]))
                return try refreshed(status: response.statusCode, body: data, retryAfter: response.value(forHTTPHeaderField: "Retry-After"),
                                     previous: credential)
            })

        static func request(_ path: String, _ body: [String: Any]) -> URLRequest {
            var request = URLRequest(oidc.appending(path: path), method: "POST")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
            return request
        }

        /// `POST /client/register`: `{clientId, clientSecret, clientSecretExpiresAt}`.
        static func registered(_ data: Data) throws -> Client {
            struct Raw: Decodable { let clientId: String; let clientSecret: String }
            let raw = try JSONDecoder().decode(Raw.self, from: data)
            guard !raw.clientId.isEmpty, !raw.clientSecret.isEmpty else { throw FetchFailure.unreadable }
            return Client(id: raw.clientId, secret: raw.clientSecret)
        }

        /// `POST /device_authorization`: `{deviceCode, userCode, verificationUri, verificationUriComplete, expiresIn,
        /// interval}`, in seconds.
        static func deviceCode(_ data: Data, now: Date = Date()) throws -> DeviceCode {
            struct Raw: Decodable {
                let deviceCode: String
                let userCode: String
                let verificationUri: String
                let verificationUriComplete: String?
                let expiresIn: Double?
                let interval: Double?
            }
            let raw = try JSONDecoder().decode(Raw.self, from: data)
            return try KiroAuth.device(code: raw.deviceCode, user: raw.userCode, link: raw.verificationUri,
                                       complete: raw.verificationUriComplete, interval: raw.interval ?? 5,
                                       expiresIn: raw.expiresIn ?? 600, now: now)
        }

        /// One poll of `POST /token`: a token once approved; otherwise an OAuth error (`authorization_pending`,
        /// `slow_down`, `access_denied`, `expired_token`) with a 400.
        static func poll(status: Int, body: Data, client: Client, now: Date = Date()) throws(FetchFailure) -> DevicePoll {
            if (200..<300).contains(status) {
                guard var credential = try? token(body, previous: nil, now: now) else { throw .unreadable }
                credential.fields = [Field.clientID: client.id, Field.clientSecret: client.secret,
                                     Field.account: APIKey.fingerprint(credential.refresh ?? credential.secret)]
                return .approved(credential)
            }
            switch KiroAuth.error(body) {
            case "authorization_pending", "AuthorizationPendingException": return .pending
            case "slow_down", "SlowDownException": return .slowDown
            case "access_denied", "AccessDeniedException": return .denied
            case "expired_token", "ExpiredTokenException": return .expired
            default: throw status == 429 ? .rateLimited(nil) : .server(status)
            }
        }

        /// A refresh's answer. A refused grant (the refresh token or the client registration has expired) means
        /// signing in again.
        static func refreshed(status: Int, body: Data, retryAfter: String?, previous: Credential,
                              now: Date = Date()) throws(FetchFailure) -> Credential {
            guard (200..<300).contains(status) else {
                if status == 401 || (status == 400 && KiroAuth.error(body) != nil) { throw .signInRequired }
                if status == 429 { throw .rateLimited(Backoff.retryAfter(retryAfter)) }
                throw .server(status)
            }
            do { return try token(body, previous: previous, now: now) } catch { throw .unreadable }
        }

        /// `{accessToken, refreshToken, expiresIn}`; a refresh may leave out the refresh token, which stays.
        static func token(_ data: Data, previous: Credential?, now: Date) throws -> Credential {
            struct Raw: Decodable { let accessToken: String; let refreshToken: String?; let expiresIn: Double? }
            let raw = try JSONDecoder().decode(Raw.self, from: data)
            guard !raw.accessToken.isEmpty, let refresh = raw.refreshToken.flatMap({ $0.isEmpty ? nil : $0 }) ?? previous?.refresh
            else { throw FetchFailure.unreadable }
            return Credential(secret: raw.accessToken, refresh: refresh, expiresAt: now + (raw.expiresIn ?? 3600),
                              fields: previous?.fields ?? [:])
        }
    }

    // MARK: Google and GitHub

    enum Social {
        static let service = URL(string: "https://prod.us-east-1.auth.desktop.kiro.dev")!
        /// The client id Kiro's sign-in service knows device sign-ins by: its command line tool's.
        static let clientID = "Kiro-CLI"

        /// The flow for one identity provider: `Google` or `Github`, as the service names them.
        static func flow(_ provider: String) -> DeviceCodeFlow {
            DeviceCodeFlow(
                start: { http throws(FetchFailure) in
                    try await http.decode(request("oauth/device/authorization", [
                        "clientId": clientID, "loginProvider": provider])) { try deviceCode($0) }
                },
                poll: { device, http throws(FetchFailure) in
                    let (data, response) = try await http.send(request("oauth/device/poll", [
                        "clientId": clientID, "deviceCode": device.deviceCode]))
                    return try poll(status: response.statusCode, body: data)
                },
                refresh: { credential, http throws(FetchFailure) in
                    guard let refresh = credential.refresh else { throw .signInRequired }
                    let (data, response) = try await http.send(request("refreshToken", ["refreshToken": refresh]))
                    return try refreshed(status: response.statusCode, body: data,
                                         retryAfter: response.value(forHTTPHeaderField: "Retry-After"), previous: credential)
                })
        }

        static func request(_ path: String, _ body: [String: String]) -> URLRequest {
            var request = URLRequest(service.appending(path: path), method: "POST")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
            return request
        }

        /// `POST /oauth/device/authorization`: `{deviceCode, userCode, verificationUri, verificationUriComplete,
        /// expiresInMilliseconds, intervalInMilliseconds}`.
        static func deviceCode(_ data: Data, now: Date = Date()) throws -> DeviceCode {
            struct Raw: Decodable {
                let deviceCode: String
                let userCode: String
                let verificationUri: String
                let verificationUriComplete: String?
                let expiresInMilliseconds: Double?
                let intervalInMilliseconds: Double?
            }
            let raw = try JSONDecoder().decode(Raw.self, from: data)
            return try KiroAuth.device(code: raw.deviceCode, user: raw.userCode, link: raw.verificationUri,
                                       complete: raw.verificationUriComplete, interval: (raw.intervalInMilliseconds ?? 5000) / 1000,
                                       expiresIn: (raw.expiresInMilliseconds ?? 300_000) / 1000, now: now)
        }

        /// One poll of `POST /oauth/device/poll`: a `status` of `authorization_pending`, `expired_token`,
        /// `invalid_token` or `authorized`, the last with the tokens and the account's Kiro profile.
        static func poll(status: Int, body: Data, now: Date = Date()) throws(FetchFailure) -> DevicePoll {
            guard (200..<300).contains(status) else {
                if status == 429 { throw .rateLimited(nil) }
                // The service answers a code that isn't approved yet with an error status at times: keep waiting.
                if (400..<500).contains(status) {
                    switch KiroAuth.error(body) {
                    case "expired_token": return .expired
                    case "access_denied": return .denied
                    case "slow_down": return .slowDown
                    default: return .pending
                    }
                }
                throw .server(status)
            }
            struct Raw: Decodable { let status: String? }
            switch (try? JSONDecoder().decode(Raw.self, from: body))?.status {
            case "authorized":
                guard var credential = try? token(body, previous: nil, now: now),
                      credential.fields[Field.profile] != nil else { throw .unreadable }
                credential.fields[Field.account] = APIKey.fingerprint(credential.refresh ?? credential.secret)
                return .approved(credential)
            case "expired_token", "invalid_token": return .expired
            case "access_denied": return .denied
            case "slow_down": return .slowDown
            default: return .pending
            }
        }

        /// A refresh's answer: Kiro's service refuses a refresh token it no longer honours with a 400, 401 or 403.
        static func refreshed(status: Int, body: Data, retryAfter: String?, previous: Credential,
                              now: Date = Date()) throws(FetchFailure) -> Credential {
            guard (200..<300).contains(status) else {
                if [400, 401, 403].contains(status) { throw .signInRequired }
                if status == 429 { throw .rateLimited(Backoff.retryAfter(retryAfter)) }
                throw .server(status)
            }
            do { return try token(body, previous: previous, now: now) } catch { throw .unreadable }
        }

        /// `{accessToken, refreshToken, profileArn, expiresIn}`; what a refresh leaves out stays as it was.
        static func token(_ data: Data, previous: Credential?, now: Date) throws -> Credential {
            struct Raw: Decodable {
                let accessToken: String?
                let refreshToken: String?
                let profileArn: String?
                let expiresIn: Double?
            }
            let raw = try JSONDecoder().decode(Raw.self, from: data)
            func present(_ value: String?) -> String? { value.flatMap { $0.isEmpty ? nil : $0 } }
            guard let access = present(raw.accessToken), let refresh = present(raw.refreshToken) ?? previous?.refresh
            else { throw FetchFailure.unreadable }
            var fields = previous?.fields ?? [:]
            if let profile = present(raw.profileArn) { fields[Field.profile] = profile }
            return Credential(secret: access, refresh: refresh, expiresAt: now + (raw.expiresIn ?? 3600), fields: fields)
        }
    }

    // MARK: Shared

    /// A device code, its pages only over HTTPS, its pace and lifetime kept sensible.
    static func device(code: String, user: String, link: String, complete: String?, interval: Double, expiresIn: Double,
                       now: Date) throws -> DeviceCode {
        guard !code.isEmpty, !user.isEmpty, let page = URL(string: link), page.scheme == "https" else {
            throw FetchFailure.unreadable
        }
        return DeviceCode(deviceCode: code, userCode: user, verificationURL: page,
                          completeURL: complete.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil },
                          interval: min(max(interval, 1), 60), expiresAt: now + min(max(expiresIn, 60), 3600))
    }

    /// The error an answer names: an OAuth `error`, or an AWS `__type` without its namespace.
    static func error(_ body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        if let error = object["error"] as? String, !error.isEmpty { return error }
        guard let type = (object["__type"] ?? object["code"]) as? String, !type.isEmpty else { return nil }
        return String(type.split(separator: "#").last ?? Substring(type))
    }
}
