import Foundation
import QuotaCore

public typealias RowKey = QuotaRow.ID

/// Only recognized accounts and windows cross the wire-to-cache boundary.
public struct QuotasPayload: Codable, Sendable {
    public let version: Int
    public let generatedAt: Date
    public let intervalSeconds: Int
    public internal(set) var accounts: [Account]

    public struct Account: Codable, Sendable {
        public let id: String
        public let provider: Provider
        public let alias: String
        public let plan: String?
        public let weight: Double?
        public let status: ReadingStatus
        public let checkedAt: Date?
        public internal(set) var windows: [Window]
        public internal(set) var invalidKeys: Set<String>

        var groups: [QuotaGroup] {
            provider == .claude ? [.claudeWeekly, .claudeFable] : [provider.weekly]
        }
    }

    public struct Window: Codable, Sendable {
        public let key: String
        public let durationMinutes: Double
        public let usedPercent: Double
        public let remainingPercent: Double
        public let resetsAt: Date?
        public let resetCredits: BankedResets?

        public init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            key = try fields.decode(String.self, forKey: .key)
            durationMinutes = try fields.decode(Double.self, forKey: .durationMinutes)
            usedPercent = try fields.decode(Double.self, forKey: .usedPercent)
            remainingPercent = try fields.decode(Double.self, forKey: .remainingPercent)
            resetsAt = try fields.decodeIfPresent(Date.self, forKey: .resetsAt)
            // Both v1 and legacy caches may omit this independent extension.
            let credits = try? fields.decodeIfPresent(BankedResets.self, forKey: .resetCredits)
            resetCredits = credits.flatMap { $0.availableCount > 0 ? $0 : nil }
        }

        var valid: Bool {
            durationMinutes > 0 && (durationMinutes * 60).isFinite &&
            (0...100).contains(usedPercent) && (0...100).contains(remainingPercent)
        }
    }
}

// Cache decoding only. The wire envelope below has its own required fields.
extension QuotasPayload.Account {
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        provider = try fields.decode(Provider.self, forKey: .provider)
        alias = try fields.decode(String.self, forKey: .alias)
        plan = try? fields.decode(String.self, forKey: .plan)
        weight = try? fields.decode(Double.self, forKey: .weight)
        status = try fields.decodeIfPresent(ReadingStatus.self, forKey: .status) ?? .unknown
        checkedAt = try fields.decodeIfPresent(Date.self, forKey: .checkedAt)
        windows = try fields.decodeIfPresent([QuotasPayload.Window].self, forKey: .windows) ?? []
        invalidKeys = try fields.decodeIfPresent(Set<String>.self, forKey: .invalidKeys) ?? []
    }
}

public enum SnapshotParser {
    public static func parse(_ data: Data) throws -> QuotasPayload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { input in
            let text = try input.singleValueContainer().decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) {
                return date
            }
            return try Date.ISO8601FormatStyle().parse(text)
        }
        do {
            return try decoder.decode(Response.self, from: data).payload
        } catch let error as RitmoClientError {
            throw error
        } catch {
            throw RitmoClientError.invalidPayload
        }
    }

    private struct Response: Decodable {
        let payload: QuotasPayload
        enum Field: CodingKey {
            case version, generatedAt, intervalSeconds, accounts, id, provider, alias, plan, weight, status, checkedAt, windows, key
        }

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: Field.self)
            let version = try root.decode(Int.self, forKey: .version)
            guard version == 1 else { throw RitmoClientError.incompatibleVersion(version) }
            let interval = try root.decode(Int.self, forKey: .intervalSeconds)
            guard (300...86_400).contains(interval) else { throw RitmoClientError.invalidPayload }
            var input = try root.nestedUnkeyedContainer(forKey: .accounts)
            var seen = Set<String>()
            var accounts: [QuotasPayload.Account] = []
            while !input.isAtEnd {
                let item = try input.nestedContainer(keyedBy: Field.self)
                let id = try item.decode(String.self, forKey: .id)
                guard !id.isEmpty, seen.insert(id).inserted else { throw RitmoClientError.invalidPayload }
                guard let provider = Provider(rawValue: try item.decode(String.self, forKey: .provider)) else {
                    continue
                }
                let status = try item.decode(String.self, forKey: .status)
                let plan = try? item.decode(String.self, forKey: .plan)
                let weight = try? item.decode(Double.self, forKey: .weight)
                var account = QuotasPayload.Account(
                    id: id, provider: provider, alias: try item.decode(String.self, forKey: .alias),
                    plan: plan.flatMap { (1...40).contains($0.count) && $0.allSatisfy {
                        $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " ")
                    } ? $0 : nil },
                    weight: weight,
                    status: ReadingStatus(rawValue: status) ?? .unknown,
                    checkedAt: try? item.decodeIfPresent(Date.self, forKey: .checkedAt),
                    windows: [], invalidKeys: []
                )
                var windows = try item.nestedUnkeyedContainer(forKey: .windows)
                var keys = Set<String>()
                while !windows.isAtEnd {
                    let row = try windows.superDecoder()
                    let key = try row.container(keyedBy: Field.self).decode(String.self, forKey: .key)
                    guard account.groups.contains(where: { $0.key == key }) else { continue }
                    guard keys.insert(key).inserted else { throw RitmoClientError.invalidPayload }
                    if let window = try? QuotasPayload.Window(from: row), window.valid {
                        account.windows.append(window)
                    } else {
                        account.invalidKeys.insert(key)
                    }
                }
                accounts.append(account)
            }
            payload = QuotasPayload(version: version, generatedAt: try root.decode(Date.self, forKey: .generatedAt),
                                    intervalSeconds: interval, accounts: accounts)
        }
    }
}
