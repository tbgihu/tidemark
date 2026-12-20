import Foundation
import Testing
@testable import TidemarkCore

@Suite struct KiroTests {
    let now = Date(timeIntervalSince1970: 1_786_000_000)

    /// A Power plan into overage (scrubbed from a real answer).
    static let power = """
    {"daysUntilReset":0,"limits":[],"nextDateReset":1.7882208E9,
     "overageConfiguration":{"__type":"com.amazon.aws.codewhisperer#OverageConfiguration","overageStatus":"ENABLED"},
     "subscriptionInfo":{"overageCapability":"OVERAGE_CAPABLE","subscriptionTitle":"KIRO POWER","type":"Q_DEVELOPER_STANDALONE_POWER"},
     "usageBreakdownList":[{"bonuses":[],"currency":"USD","currentOverages":3603,"currentOveragesWithPrecision":3603.49,
       "currentUsage":13603,"currentUsageWithPrecision":13603.49,"displayName":"Credit","nextDateReset":1.7882208E9,
       "overageCap":10000,"overageCapWithPrecision":10000.0,"overageCharges":144.139711109352,"overageCredits":[],
       "overageRate":0.04,"resourceType":"CREDIT","unit":"INVOCATIONS","usageLimit":10000,"usageLimitWithPrecision":10000.0}]}
    """

    /// A student plan with a bonus grant and an email.
    static let student = """
    {"limits":[],"nextDateReset":1788220800,"daysUntilReset":22,
     "overageConfiguration":{"overageStatus":"DISABLED"},
     "subscriptionInfo":{"subscriptionTitle":"KIRO STUDENT","type":"Q_DEVELOPER_STANDALONE_STUDENT",
                         "overageCapability":"OVERAGE_INCAPABLE"},
     "userInfo":{"email":"student@example.edu","userId":"user-123"},
     "usageBreakdownList":[{"resourceType":"CREDIT","currentUsage":275,"currentUsageWithPrecision":275.5,"usageLimit":1000,
       "usageLimitWithPrecision":1000.0,"currentOverages":0,"nextDateReset":1788220800,"freeTrialInfo":null,
       "bonuses":[{"bonusCode":"WELCOME","displayName":"Welcome bonus","status":"ACTIVE","currentUsage":25,
                   "currentUsageWithPrecision":25.5,"usageLimit":100,"usageLimitWithPrecision":100.0,"expiresAt":1790000000},
                  {"displayName":"Old","status":"EXPIRED","currentUsage":10,"usageLimit":10,"expiresAt":1700000000}]}]}
    """

    @Test func powerPlanIntoOverage() throws {
        let snapshot = try KiroUsage.Limits.decode(Data(Self.power.utf8)).snapshot(now: now)
        let meter = try #require(snapshot[meter: "credits"])
        #expect(meter.label == "mo" && meter.percent == 100)
        #expect(meter.resetsAt == Date(timeIntervalSince1970: 1_788_220_800))
        #expect(snapshot.plan == "Power" && snapshot.note == nil)
        let overage = try #require(snapshot.money.first { $0.id == "overage" })
        #expect(overage.amount == Decimal(string: "144.139711109352") && overage.currency == "USD" && overage.role == .spend)
        #expect(overage.end == meter.resetsAt && !snapshot.money.contains { $0.id == "bonus" })
    }

    @Test func studentPlanWithBonus() throws {
        let limits = try KiroUsage.Limits.decode(Data(Self.student.utf8))
        #expect(limits.email == "student@example.edu" && limits.userID == "user-123")
        let snapshot = limits.snapshot(now: now)
        // 275.5 used, 25.5 of it bonus credits: 250 of the plan's 1,000.
        #expect(snapshot[meter: "credits"]?.percent == 25 && snapshot.plan == "Student")
        let bonus = try #require(snapshot.money.first)
        #expect(bonus.id == "bonus" && bonus.role == .credit && bonus.amount == Decimal(string: "74.5") && bonus.digits == 2)
        #expect(bonus.currency == nil && bonus.headline && snapshot.money.count == 1)
    }

    @Test func trialUnlimitedAndEmptyAnswers() throws {
        let trial = try KiroUsage.Limits.decode(Data("""
            {"subscriptionInfo":{"subscriptionTitle":"KIRO FREE"},"usageBreakdownList":[{"resourceType":"CREDIT",
              "currentUsage":10,"usageLimit":50,"nextDateReset":"1788220800",
              "freeTrialInfo":{"freeTrialStatus":"ACTIVE","freeTrialExpiry":1790000000,"currentUsage":125,"usageLimit":500}}]}
            """.utf8)).snapshot(now: now)
        #expect(trial[meter: "credits"]?.percent == 20 && trial[meter: "trial"]?.percent == 25 && trial.plan == "Free")
        #expect(trial[meter: "credits"]?.resetsAt == Date(timeIntervalSince1970: 1_788_220_800))

        let unlimited = try KiroUsage.Limits.decode(Data("""
            {"usageBreakdownList":[{"resourceType":"CREDIT","currentUsage":10,"usageLimit":999999}]}
            """.utf8)).snapshot(now: now)
        #expect(unlimited.meters.isEmpty && unlimited.note == nil)

        let none = try KiroUsage.Limits.decode(Data(#"{"limits":[],"usageBreakdownList":[]}"#.utf8)).snapshot(now: now)
        #expect(none.isEmpty && none.note == Snapshot.noPlan)

        #expect(throws: (any Error).self) { try KiroUsage.Limits.decode(Data(#"{"message":"nope"}"#.utf8)) }
    }

    @Test func planNames() {
        #expect(KiroUsage.Limits.planName(title: "KIRO PRO+", type: nil) == "Pro+")
        #expect(KiroUsage.Limits.planName(title: "KIRO PRO MAX", type: nil) == "Pro Max")
        #expect(KiroUsage.Limits.planName(title: nil, type: "Q_DEVELOPER_STANDALONE_PRO_PLUS") == "Pro+")
        #expect(KiroUsage.Limits.planName(title: nil, type: "Q_DEVELOPER_STANDALONE_STUDENT") == "Student")
        #expect(KiroUsage.Limits.planName(title: nil, type: "Q_DEVELOPER_STANDALONE") == nil)
    }

    @Test func requestsByProfileRegion() throws {
        let builder = KiroUsage.request(Credential(secret: "tok"))
        #expect(builder.url?.absoluteString == "https://codewhisperer.us-east-1.amazonaws.com/" && builder.httpMethod == "POST")
        #expect(builder.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        #expect(builder.value(forHTTPHeaderField: "X-Amz-Target") == "AmazonCodeWhispererService.GetUsageLimits")
        #expect(builder.value(forHTTPHeaderField: "Content-Type") == "application/x-amz-json-1.0")
        #expect(String(decoding: builder.httpBody ?? Data(), as: UTF8.self) == "{}")

        let arn = "arn:aws:codewhisperer:eu-central-1:123456789012:profile/ABC"
        let social = KiroUsage.request(Credential(secret: "tok", fields: [KiroAuth.Field.profile: arn]), email: true)
        #expect(social.url?.host() == "q.eu-central-1.amazonaws.com")
        let body = try #require(try JSONSerialization.jsonObject(with: social.httpBody ?? Data()) as? [String: Any])
        #expect(body["profileArn"] as? String == arn && body["isEmailRequired"] as? Bool == true)
        #expect(KiroUsage.region("arn:aws:s3:::bucket") == nil)
    }

    @Test func failures() {
        func failure(_ status: Int, _ body: String) -> FetchFailure? {
            do { try KiroUsage.check(status: status, body: Data(body.utf8), retryAfter: nil) } catch { return error }
            return nil
        }
        #expect(failure(200, "{}") == nil)
        #expect(failure(401, "") == .unauthorized)
        #expect(failure(403, #"{"__type":"com.amazon#ExpiredTokenException","message":"expired"}"#) == .unauthorized)
        #expect(failure(403, #"{"__type":"AccessDeniedException","message":"The bearer token included is invalid"}"#) == .unauthorized)
        #expect(failure(400, #"{"__type":"com.amazon.aws.codewhisperer#AccessDeniedException","message":"Invalid"}"#) == .unauthorized)
        #expect(failure(403, #"{"__type":"AccessDeniedException","reason":"TemporarilySuspended"}"#) == .forbidden)
        #expect(failure(400, #"{"__type":"ThrottlingException"}"#) == .rateLimited(nil))
        #expect(failure(400, #"{"__type":"ValidationException","message":"Invalid profileArn."}"#) == .server(400))
        #expect(failure(500, "") == .server(500))
    }

    // MARK: Sign-in

    @Test func builderIDSignsInAndRefreshes() async throws {
        let seen = Canned.Seen()
        let http = Canned.http([
            "register": (200, #"{"clientId":"cid","clientSecret":"csecret","clientSecretExpiresAt":1790000000}"#),
            "device_authorization": (200, #"{"deviceCode":"dev","userCode":"ABCD-EFGH","verificationUri":"https://device.sso.us-east-1.amazonaws.com/","verificationUriComplete":"https://device.sso.us-east-1.amazonaws.com/?user_code=ABCD-EFGH","expiresIn":600,"interval":1}"#),
            "token": (200, #"{"accessToken":"acc","refreshToken":"ref","expiresIn":3600,"tokenType":"Bearer"}"#),
        ], seen: seen)
        guard case .deviceCode(let flow) = Kiro.builderID.auth else { Issue.record("a device code"); return }
        let device = try await flow.start(http)
        #expect(device.userCode == "ABCD-EFGH" && device.completeURL?.query() == "user_code=ABCD-EFGH")
        guard case .approved(let credential) = try await flow.poll(device, http) else { Issue.record("approved"); return }
        #expect(credential.secret == "acc" && credential.refresh == "ref")
        #expect(credential.fields[KiroAuth.Field.clientID] == "cid" && credential.fields[KiroAuth.Field.clientSecret] == "csecret")
        #expect(credential.fields[KiroAuth.Field.account] != nil)

        let poll = try #require(try JSONSerialization.jsonObject(with: seen.requests[2].httpBody ?? Data()) as? [String: String])
        #expect(poll == ["clientId": "cid", "clientSecret": "csecret", "deviceCode": "dev",
                         "grantType": "urn:ietf:params:oauth:grant-type:device_code"])
        let register = try #require(try JSONSerialization.jsonObject(with: seen.requests[0].httpBody ?? Data()) as? [String: Any])
        #expect(register["clientType"] as? String == "public" && (register["scopes"] as? [String])?.count == 3)

        let renew = try #require(flow.refresh)
        let renewed = try await renew(credential, http)
        #expect(renewed.secret == "acc" && renewed.fields == credential.fields)
        let refresh = try #require(try JSONSerialization.jsonObject(with: seen.requests[3].httpBody ?? Data()) as? [String: String])
        #expect(refresh["grantType"] == "refresh_token" && refresh["refreshToken"] == "ref" && refresh["clientSecret"] == "csecret")
    }

    @Test func builderIDPollsAndRefusals() throws {
        let client = KiroAuth.BuilderID.Client(id: "c", secret: "s")
        func poll(_ status: Int, _ body: String) throws -> DevicePoll {
            try KiroAuth.BuilderID.poll(status: status, body: Data(body.utf8), client: client)
        }
        #expect(try poll(400, #"{"error":"authorization_pending","error_description":null}"#) == .pending)
        #expect(try poll(400, #"{"error":"slow_down"}"#) == .slowDown)
        #expect(try poll(400, #"{"error":"access_denied"}"#) == .denied)
        #expect(try poll(400, #"{"__type":"ExpiredTokenException"}"#) == .expired)
        #expect(throws: FetchFailure.server(500)) { try poll(500, "") }

        let previous = Credential(secret: "a", refresh: "r", fields: ["clientId": "c", "clientSecret": "s"])
        #expect(throws: FetchFailure.signInRequired) {
            try KiroAuth.BuilderID.refreshed(status: 400, body: Data(#"{"error":"invalid_grant"}"#.utf8), retryAfter: nil, previous: previous)
        }
        #expect(throws: FetchFailure.server(400)) {
            try KiroAuth.BuilderID.refreshed(status: 400, body: Data("<html>".utf8), retryAfter: nil, previous: previous)
        }
    }

    @Test func socialSignsInAndRefreshes() async throws {
        let seen = Canned.Seen()
        let arn = "arn:aws:codewhisperer:us-east-1:699475941385:profile/EXAMPLE"
        let http = Canned.http([
            "authorization": (200, #"{"deviceCode":"dev","userCode":"WXYZ-1234","verificationUri":"https://app.kiro.dev/device","verificationUriComplete":"https://app.kiro.dev/device?code=WXYZ-1234","expiresInMilliseconds":300000,"intervalInMilliseconds":5000}"#),
            "poll": (200, #"{"status":"authorized","accessToken":"acc","refreshToken":"ref","expiresIn":3600,"profileArn":"\#(arn)","identityProvider":"google"}"#),
            "refreshToken": (200, #"{"accessToken":"acc2","refreshToken":"ref2","expiresIn":3600}"#),
        ], seen: seen)
        guard case .deviceCode(let flow) = Kiro.google.auth else { Issue.record("a device code"); return }
        let device = try await flow.start(http)
        #expect(device.interval == 5 && device.verificationURL.host() == "app.kiro.dev")
        let start = try #require(try JSONSerialization.jsonObject(with: seen.requests[0].httpBody ?? Data()) as? [String: String])
        #expect(start == ["clientId": "Kiro-CLI", "loginProvider": "Google"])
        guard case .approved(let credential) = try await flow.poll(device, http) else { Issue.record("approved"); return }
        #expect(credential.secret == "acc" && credential.fields[KiroAuth.Field.profile] == arn)

        let renew = try #require(flow.refresh)
        let renewed = try await renew(credential, http)
        #expect(renewed.secret == "acc2" && renewed.refresh == "ref2" && renewed.fields == credential.fields)
        #expect(seen.urls.last == "https://prod.us-east-1.auth.desktop.kiro.dev/refreshToken")

        func poll(_ status: Int, _ body: String) throws -> DevicePoll {
            try KiroAuth.Social.poll(status: status, body: Data(body.utf8))
        }
        #expect(try poll(200, #"{"status":"authorization_pending"}"#) == .pending)
        #expect(try poll(200, #"{"status":"expired_token"}"#) == .expired)
        #expect(try poll(400, #"{"error":"something"}"#) == .pending)
        #expect(throws: FetchFailure.unreadable) { try poll(200, #"{"status":"authorized","accessToken":"a","refreshToken":"r"}"#) }
        #expect(throws: FetchFailure.signInRequired) {
            try KiroAuth.Social.refreshed(status: 401, body: Data(), retryAfter: nil, previous: credential)
        }
    }

    @Test func identifyAndFetch() async throws {
        let credential = Credential(secret: "tok", refresh: "r", fields: [KiroAuth.Field.account: "fp"])
        let identity = try await Kiro.builderID.identify(credential, Canned.http(Self.student))
        #expect(identity == Identity(id: "user-123", name: "student@example.edu", email: "student@example.edu"))
        #expect(Kiro.builderID.accountID(identity.id) == "kiro-builder-id-user-123")

        // Asked for the email, Kiro may refuse: asked again without it, the sign-in names the account.
        let seen = Canned.Seen()
        let refusing = Canned.http(seen: seen) { request in
            let asked = String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("isEmailRequired")
            return asked ? (400, #"{"__type":"ValidationException"}"#) : (200, Self.power)
        }
        let anonymous = try await Kiro.github.identify(credential, refusing)
        #expect(anonymous == Identity(id: "fp", name: "Kiro (GitHub)") && seen.requests.count == 2)

        let snapshot = try await Kiro.google.fetch(Canned.context(Canned.http(Self.power), credential, now: now))
        #expect(snapshot.plan == "Power" && snapshot[meter: "credits"] != nil)
        await #expect(throws: FetchFailure.unauthorized) {
            try await Kiro.google.fetch(Canned.context(Canned.http("", status: 401), credential, now: now))
        }
    }
}
