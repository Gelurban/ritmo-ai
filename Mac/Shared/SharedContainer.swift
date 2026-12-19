import Foundation
import Security
import RitmoClient

struct SharedContainer: Sendable {
    struct Probe: Codable, Equatable, Sendable {
        enum Origin: String, Codable, Sendable { case ritmoMac }
        let origin: Origin
        let timestamp: Date
    }

    enum Status: Equatable, Sendable {
        case available(Probe)
        case unavailable(String)
    }

    private let directory: URL?
    private let localDirectory: URL?
    var usesGroup: Bool { directory != nil && localDirectory == nil }

    init(directory: URL?) {
        self.directory = directory
        localDirectory = directory
    }

    func quotaStore() throws -> SharedQuotaStore {
        guard let root = directory ?? localDirectory else { throw RitmoClientError.storage }
        let quotas = root.appending(path: "Quotas")
        if !usesGroup {
            do {
                try FileManager.default.createDirectory(at: quotas, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch { throw RitmoClientError.storage }
        }
        return try SharedQuotaStore(directory: quotas,
                                    notificationName: usesGroup ? nil : "ritmo.local." + root.lastPathComponent)
    }

    init(bundle: Bundle = .main) {
        if NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            directory = nil
            localDirectory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            return
        }
        // Never ask the OS for a group without the matching entitlement.
        guard let group = bundle.object(forInfoDictionaryKey: "RitmoAppGroup") as? String,
              !group.isEmpty, let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(
                task, "com.apple.security.application-groups" as CFString, nil
              ) as? [String], groups.contains(group) else {
            directory = nil
            localDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first?.appending(path: "Ritmo")
            return
        }
        localDirectory = nil
        directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    func writeAndVerify(at date: Date = .now) -> Status {
        coordinate(writing: Probe(origin: .ritmoMac, timestamp: date))
    }

    func read() -> Status { coordinate(writing: nil) }

    private func coordinate(writing probe: Probe?) -> Status {
        guard let file = directory?.appendingPathComponent("ritmo-probe.json") else {
            return .unavailable("Grupo sin configurar o sin autorización")
        }
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var status = Status.unavailable("No se pudo coordinar el acceso")
        // Read back under the same exclusive grant to avoid competing replacements.
        func access(_ url: URL) {
            do {
                if let probe {
                    try JSONEncoder().encode(probe).write(to: url, options: .atomic)
                }
                let value = try JSONDecoder().decode(Probe.self, from: Data(contentsOf: url))
                if let probe, value != probe {
                    status = .unavailable("La lectura no coincide con la escritura")
                } else {
                    status = .available(value)
                }
            } catch {
                status = .unavailable(probe == nil ? "Sonda ausente o ilegible" : "No se pudo guardar y leer la sonda")
            }
        }
        if probe != nil {
            coordinator.coordinate(writingItemAt: file, options: .forReplacing, error: &error, byAccessor: access)
        } else {
            coordinator.coordinate(readingItemAt: file, options: [], error: &error, byAccessor: access)
        }
        return error == nil ? status : .unavailable("No se pudo coordinar el acceso")
    }
}
