import Foundation

/// `GetUsageLimits`, the call Kiro's own apps make (AWS JSON 1.0, `AmazonCodeWhispererService.GetUsageLimits`). The
/// `CREDIT` entry of `usageBreakdownList` is the plan's credits this month: `currentUsage` counts every credit used,
/// overage and bonus credits included, against `usageLimit`; `nextDateReset` is in Unix seconds. `freeTrialInfo` is
/// a trial's own credits, `bonuses` grants of extra credits, and `subscriptionInfo.subscriptionTitle` the plan
/// ("KIRO PRO+"). `userInfo` (email and id) comes only when asked for.
enum KiroUsage {
    /// Hosts by the region of the account's Kiro profile; any other region, and an account without a profile
    /// (Builder ID), asks us-east-1.
    static let hosts = ["us-east-1": "codewhisperer.us-east-1.amazonaws.com", "eu-central-1": "q.eu-central-1.amazonaws.com"]

    /// A limit this high is no limit.
    static let unlimited: Decimal = 999_999

    static func request(_ credential: Credential, email: Bool = false) -> URLRequest {
        let profile = credential.fields[KiroAuth.Field.profile]
        let host = profile.flatMap(region).flatMap { hosts[$0] } ?? hosts["us-east-1"]!
        var request = URLRequest(URL(string: "https://\(host)/")!, method: "POST", headers: [
            "Authorization": "Bearer \(credential.secret)",
            "Content-Type": "application/x-amz-json-1.0",
            "X-Amz-Target": "AmazonCodeWhispererService.GetUsageLimits",
        ])
        var body: [String: Any] = [:]
        if let profile { body["profileArn"] = profile }
        if email { body["isEmailRequired"] = true }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        return request
    }

    /// The region of a profile ARN, `arn:aws:codewhisperer:<region>:<account>:profile/<id>`.
    static func region(_ arn: String) -> String? {
        let parts = arn.split(separator: ":", maxSplits: 5, omittingEmptySubsequences: false)
        guard parts.count == 6, parts[0] == "arn", parts[2] == "codewhisperer", parts[5].hasPrefix("profile/") else { return nil }
        return String(parts[3])
    }

    /// One request: its answer's body, or its failure. An expired or revoked token is a 401, or a 400 or 403 whose
    /// AWS error names the token; any other 403 is the account's (suspended, or without Kiro).
    static func send(_ request: URLRequest, http: HTTP) async throws(FetchFailure) -> Data {
        let (data, response) = try await http.send(request)
        try check(status: response.statusCode, body: data, retryAfter: response.value(forHTTPHeaderField: "Retry-After"))
        return data
    }

    static func check(status: Int, body: Data, retryAfter: String?) throws(FetchFailure) {
        if (200..<300).contains(status) { return }
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let type = KiroAuth.error(body) ?? ""
        let message = ((object?["message"] ?? object?["Message"]) as? String ?? "").lowercased()
        if status == 429 || type.contains("Throttling") { throw .rateLimited(Backoff.retryAfter(retryAfter)) }
        if status == 401 || type.contains("ExpiredToken") || type.contains("InvalidToken") || type == "UnauthorizedException" {
            throw .unauthorized
        }
        if status == 400 || status == 403, type == "AccessDeniedException" {
            if message.contains("token") { throw .unauthorized }
            if status == 400 { throw .unauthorized }        // how Kiro's own host answers a token it no longer honours
            throw .forbidden
        }
        if status == 403 || status == 423 { throw .forbidden }
        throw .server(status)
    }

    // MARK: The answer

    struct Limits: Equatable {
        struct Bonus: Equatable {
            var used: Decimal
            var limit: Decimal
            /// `ACTIVE`, `EXHAUSTED` or `EXPIRED`; nil when not sent.
            var status: String?
            var expiresAt: Date?

            /// Still this month's: its use is counted in the total.
            var counted: Bool { status != "EXPIRED" }
            /// Can still be spent.
            func spendable(at now: Date) -> Bool { (status == nil || status == "ACTIVE") && expiresAt.map { $0 > now } != false }
        }

        var plan: String?
        var used: Decimal?
        var limit: Decimal?
        var overages: Decimal = 0
        var overageCharges: Decimal?
        var currency: String?
        var resetsAt: Date?
        var trialUsed: Decimal?
        var trialLimit: Decimal?
        var trialEnds: Date?
        var bonuses: [Bonus] = []
        var email: String?
        var userID: String?
        /// The answer has a credits entry at all.
        var hasCredits = false

        func snapshot(now: Date) -> Snapshot {
            var meters: [Meter] = []
            if let used, let limit, limit > 0, limit < KiroUsage.unlimited {
                // Overage and bonus credits are counted in the total too: the plan's share is what is left.
                let spentBonus = bonuses.filter(\.counted).reduce(Decimal(0)) { $0 + $1.used }
                let plan = max(used - overages - spentBonus, 0)
                if let percent = Wire.percent(used: Wire.Number(plan).double, of: Wire.Number(limit).double) {
                    meters.append(Meter(id: "credits", title: "Monthly credits", label: "mo", noun: "Monthly credits",
                                        percent: overages > 0 ? 100 : percent, resetsAt: resetsAt))
                }
            }
            if let trialUsed, let trialLimit, trialLimit > 0, trialEnds.map({ $0 > now }) ?? true,
               let percent = Wire.percent(used: Wire.Number(trialUsed).double, of: Wire.Number(trialLimit).double) {
                meters.append(Meter(id: "trial", title: "Trial credits", label: "tr", noun: "Trial credits", percent: percent))
            }
            var money: [Money] = []
            let spendable = bonuses.filter { $0.spendable(at: now) }
            if !spendable.isEmpty {
                let left = spendable.reduce(Decimal(0)) { $0 + max($1.limit - $1.used, 0) }
                money.append(Money(id: "bonus", title: "Bonus credits left", role: .credit, amount: left, currency: nil,
                                   digits: Self.digits(left), headline: true))
            }
            if overages > 0 {
                let charges = overageCharges ?? overages * Decimal(string: "0.04")!
                money.append(Money(id: "overage", title: "Overage this month", role: .spend, amount: charges,
                                   currency: currency ?? "USD", end: resetsAt, partial: true))
            }
            let note = hasCredits ? nil : Snapshot.noPlan
            return Snapshot(meters: meters, money: money, plan: plan, note: note, fetchedAt: now)
        }

        /// Whole credits without decimals; Kiro counts fractions of a credit.
        static func digits(_ value: Decimal) -> Int {
            var value = value, whole = Decimal()
            NSDecimalRound(&whole, &value, 0, .plain)
            return whole == value ? 0 : 2
        }

        /// The plan as Kiro titles it, less the product's name: "KIRO PRO+" is "Pro+".
        static func planName(title: String?, type: String?) -> String? {
            let source: String
            if let title {
                source = title
            } else if let type = type?.uppercased(), let tier = type.range(of: "STANDALONE_") {
                source = type[tier.upperBound...].replacingOccurrences(of: "_PLUS", with: "+").replacingOccurrences(of: "_", with: " ")
            } else {
                return nil
            }
            var words = source.split(separator: " ")
            if words.first?.uppercased() == "KIRO" { words.removeFirst() }
            let name = words.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined(separator: " ")
            return name.isEmpty ? nil : name
        }

        /// Unreadable only when the answer isn't a usage answer at all; inside it every field is optional.
        static func decode(_ data: Data) throws -> Limits {
            struct Raw: Decodable {
                let usageBreakdownList: [Lenient<Entry>]?
                let nextDateReset: Wire.Moment?
                let subscriptionInfo: Subscription?
                let userInfo: User?
                let limits: [Lenient<Ignored>]?

                struct Subscription: Decodable { let subscriptionTitle: String?; let type: String? }
                struct User: Decodable { let email: String?; let userId: String? }
                struct Ignored: Decodable {}
            }
            let raw = try JSONDecoder().decode(Raw.self, from: data)
            guard raw.usageBreakdownList != nil || raw.subscriptionInfo != nil || raw.limits != nil else { throw Unreadable() }
            let entries = (raw.usageBreakdownList ?? []).compactMap(\.value)
            let credit = entries.first { $0.resourceType == "CREDIT" } ?? entries.first { $0.resourceType == nil }
            func trimmed(_ value: String?) -> String? {
                value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
            }
            var limits = Limits(plan: planName(title: trimmed(raw.subscriptionInfo?.subscriptionTitle),
                                               type: trimmed(raw.subscriptionInfo?.type)),
                                email: trimmed(raw.userInfo?.email), userID: trimmed(raw.userInfo?.userId))
            if let credit {
                limits.hasCredits = true
                limits.used = credit.used
                limits.limit = credit.limit
                limits.overages = credit.overages ?? 0
                limits.overageCharges = credit.overageCharges
                limits.currency = credit.currency
                limits.resetsAt = credit.nextDateReset ?? raw.nextDateReset?.date
                if let trial = credit.freeTrialInfo, trial.status == "ACTIVE" {
                    (limits.trialUsed, limits.trialLimit, limits.trialEnds) = (trial.used, trial.limit, trial.expiry)
                }
                limits.bonuses = credit.bonuses.compactMap { bonus in
                    guard let used = bonus.used, let limit = bonus.limit, limit > 0 else { return nil }
                    return Bonus(used: used, limit: limit, status: bonus.status, expiresAt: bonus.expiresAt)
                }
            }
            return limits
        }

        /// A `usageBreakdownList` entry.
        struct Entry: Decodable {
            let resourceType: String?
            let used: Decimal?
            let limit: Decimal?
            let overages: Decimal?
            let overageCharges: Decimal?
            let currency: String?
            let nextDateReset: Date?
            let freeTrialInfo: Trial?
            let bonuses: [Grant]

            private enum Keys: String, CodingKey {
                case resourceType, currentUsage, currentUsageWithPrecision, usageLimit, usageLimitWithPrecision,
                     currentOverages, currentOveragesWithPrecision, overageCharges, currency, nextDateReset, freeTrialInfo,
                     bonuses
            }

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                resourceType = c.text(.resourceType)?.uppercased()
                used = KiroUsage.amount(c, .currentUsageWithPrecision, .currentUsage)
                limit = KiroUsage.amount(c, .usageLimitWithPrecision, .usageLimit)
                overages = KiroUsage.amount(c, .currentOveragesWithPrecision, .currentOverages)
                overageCharges = KiroUsage.amount(c, .overageCharges)
                currency = c.text(.currency)?.uppercased()
                nextDateReset = c.moment(.nextDateReset)
                freeTrialInfo = try? c.decodeIfPresent(Trial.self, forKey: .freeTrialInfo)
                bonuses = ((try? c.decodeIfPresent([Lenient<Grant>].self, forKey: .bonuses)) ?? []).compactMap(\.value)
            }
        }

        struct Trial: Decodable {
            let status: String?
            let used: Decimal?
            let limit: Decimal?
            let expiry: Date?

            private enum Keys: String, CodingKey {
                case freeTrialStatus, freeTrialExpiry, currentUsage, currentUsageWithPrecision, usageLimit, usageLimitWithPrecision
            }

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                status = c.text(.freeTrialStatus)?.uppercased()
                used = KiroUsage.amount(c, .currentUsageWithPrecision, .currentUsage)
                limit = KiroUsage.amount(c, .usageLimitWithPrecision, .usageLimit)
                expiry = c.moment(.freeTrialExpiry)
            }
        }

        struct Grant: Decodable {
            let status: String?
            let used: Decimal?
            let limit: Decimal?
            let expiresAt: Date?

            private enum Keys: String, CodingKey {
                case status, currentUsage, currentUsageWithPrecision, usageLimit, usageLimitWithPrecision, expiresAt
            }

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                status = c.text(.status)?.uppercased()
                used = KiroUsage.amount(c, .currentUsageWithPrecision, .currentUsage)
                limit = KiroUsage.amount(c, .usageLimitWithPrecision, .usageLimit)
                expiresAt = c.moment(.expiresAt)
            }
        }
    }

    /// The first of `keys` that holds a number that isn't negative: the precise figure before the rounded one.
    static func amount<Key: CodingKey>(_ c: KeyedDecodingContainer<Key>, _ keys: Key...) -> Decimal? {
        keys.lazy.compactMap { c.number($0)?.decimal }.first { $0 >= 0 }
    }

    struct Unreadable: Error {}
}
