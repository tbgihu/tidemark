import Foundation

/// Kiro: the credits of a Kiro plan this month, any trial and bonus credits, and overage, for an account signed in
/// with AWS Builder ID, Google or GitHub.
enum Kiro {
    static let id = "kiro"

    static let provider = Provider(
        id: id, name: "Kiro", company: "Kiro", brandColor: BrandColor(hex: 0x9046FF),
        order: Registry.order(of: id), recommendedMinimumInterval: 300, logins: [builderID, google, github])

    static let builderID = login(
        id: "builder-id", title: "AWS Builder ID", symbol: "person.crop.circle", flow: KiroAuth.BuilderID.flow,
        secretItem: "kiro-builder-id-tokens", fallbackName: "Kiro (Builder ID)")
    static let google = login(
        id: "google", title: "Google Account", symbol: "g.circle", flow: KiroAuth.Social.flow("Google"),
        secretItem: "kiro-google-tokens", fallbackName: "Kiro (Google)")
    static let github = login(
        id: "github", title: "GitHub Account", symbol: "chevron.left.forwardslash.chevron.right",
        flow: KiroAuth.Social.flow("Github"), secretItem: "kiro-github-tokens", fallbackName: "Kiro (GitHub)")

    static func login(id: String, title: String, symbol: String, flow: DeviceCodeFlow, secretItem: String,
                      fallbackName: String) -> Login {
        Login(
            id: id, title: title, subtitle: "Sign in to see your Kiro credits", symbol: symbol,
            auth: .deviceCode(flow), minimumInterval: 60, secretItem: secretItem,
            history: .meters([ChartedMeter(id: "credits", label: "credits", title: "Monthly credits"),
                              ChartedMeter(id: "trial", label: "trial", title: "Trial credits")]),
            texts: LoginTexts(forbidden: "Kiro didn’t let Tidemark read this account’s usage."),
            accountID: { "kiro-\(id)-" + $0 },
            identify: { credential, http throws(FetchFailure) in
                try await identify(credential, http: http, fallbackName: fallbackName)
            },
            fetch: { context throws(FetchFailure) in
                let data = try await KiroUsage.send(KiroUsage.request(context.credential), http: context.http)
                do { return try KiroUsage.Limits.decode(data).snapshot(now: context.now) } catch { throw .unreadable }
            })
    }

    /// Who an account is: the email and id the usage answer gives when asked for them. Where Kiro won't say (it may
    /// refuse the question for some accounts), the sign-in's own id names it.
    static func identify(_ credential: Credential, http: HTTP, fallbackName: String) async throws(FetchFailure) -> Identity {
        let data: Data
        do {
            data = try await KiroUsage.send(KiroUsage.request(credential, email: true), http: http)
        } catch .server(400) {
            data = try await KiroUsage.send(KiroUsage.request(credential), http: http)
        }
        let limits: KiroUsage.Limits
        do { limits = try KiroUsage.Limits.decode(data) } catch { throw .unreadable }
        guard let id = limits.userID ?? credential.fields[KiroAuth.Field.account] else { throw .unreadable }
        let email = limits.email ?? ""
        return Identity(id: id, name: email.isEmpty ? fallbackName : email, email: email)
    }
}
