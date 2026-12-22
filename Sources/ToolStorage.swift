import Darwin
import Foundation

/// iOS simulators and Ollama models. The app only shows them: their own tools delete for good, without the Trash,
/// so none of this becomes a `Rule` or `Candidate`.
struct ToolStorage {
    struct Size: Equatable {
        var bytes: Int64
        var partial = false
        var text: String { bytes == 0 && partial ? "확인 불가" : diskText(bytes) + (partial ? "+" : "") }
        static func total(_ values: [Self]) -> Self {
            .init(bytes: values.reduce(0) { $0 + $1.bytes }, partial: values.contains(where: \.partial))
        }
    }
    struct Simulator: Identifiable {
        let id: String
        let name: String?
        let runtime: String?
        let lastUsed: Date?
        let running: Bool? // nil when the process list could not be read.
        let size: Size
        let folder: URL
        var command: String? { name != nil && running == false && ToolStorage.uuid(id) ? "xcrun simctl delete " + id : nil }
    }
    struct Model: Identifiable {
        let id: String // Path under manifests/, unique even when the shown name is shortened.
        let name: String
        let size: Size
        /// What only this model uses. Set when it shares files and every other model could be read.
        let exclusive: Size?
        let shared: Bool
        var command: String? { ToolStorage.modelName(name) ? "ollama rm " + name : nil }
    }
    /// `readable` is false when the folder is there but could not be listed in full.
    struct Simulators { var rows = [Simulator](); var readable = true }
    struct Models { var rows = [Model](); var total = Size(bytes: 0); var readable = true; let folder: URL }

    let simulators: Simulators?
    let models: Models?

    var isEmpty: Bool { simulators == nil && models == nil }
    var total: Size {
        var values = (simulators?.rows ?? []).map(\.size)
        if let models { values.append(models.total) }
        if simulators?.readable == false || models?.readable == false { values.append(Size(bytes: 0, partial: true)) }
        return .total(values)
    }

    static func read(_ layout: Layout, booted: () -> Set<String>? = Self.bootedSimulators) -> Self {
        .init(simulators: simulators(in: layout.home.appendingPathComponent("Library/Developer/CoreSimulator/Devices"), booted: booted),
              models: models(in: layout.ollama))
    }

    // MARK: Simulators

    private static func simulators(in root: URL, booted: () -> Set<String>?) -> Simulators? {
        guard Stamp(root.path) != nil else { return nil }
        guard physical(root), let names = try? fm.contentsOfDirectory(atPath: root.path) else { return .init(readable: false) }
        let folders = names.filter { uuid($0) && Stamp(root.path + "/" + $0)?.directory == true }
        guard !folders.isEmpty else { return nil }
        let active = booted()
        let rows = parallelMap(folders) { id -> Simulator? in
            let folder = root.appendingPathComponent(id, isDirectory: true)
            let info = record(folder.appendingPathComponent("device.plist"), id: id)
            if info?["isDeleted"] as? Bool == true { return nil }
            let usage = Usage(folder)
            return Simulator(id: id, name: (info?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                             runtime: (info?["runtime"] as? String).flatMap(runtimeName),
                             lastUsed: info?["lastUsedAt"] as? Date, running: active.map { $0.contains(id) },
                             size: Size(bytes: usage.bytes, partial: usage.partial), folder: folder)
        }.compactMap { $0 }
        return rows.isEmpty ? nil : .init(rows: rows.sorted { ($0.size.bytes, $1.id) > ($1.size.bytes, $0.id) })
    }

    private static func record(_ url: URL, id: String) -> [String: Any]? {
        guard Stamp(url.path)?.regular == true, let data = try? Data(contentsOf: url),
              let info = CareProbe.plist(data) as? [String: Any], info["UDID"] as? String == id else { return nil }
        return info
    }

    static func uuid(_ text: String) -> Bool { UUID(uuidString: text)?.uuidString == text }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-27-2" is iOS 27.2. Device-specific builds add a suffix that is not a version.
    static func runtimeName(_ identifier: String) -> String? {
        let parts = (identifier.split(separator: ".").last ?? "").split(separator: "-")
        guard let platform = parts.first else { return nil }
        let version = parts.dropFirst().prefix { $0.allSatisfy(\.isNumber) }.joined(separator: ".")
        return (platform == "xrOS" ? "visionOS" : String(platform)) + (version.isEmpty ? "" : " " + version)
    }

    /// device.plist can still say "booted" after a restart, so look for the launchd each running simulator has.
    static func bootedSimulators() -> Set<String>? {
        guard let processes = MemoryProcess.list() else { return nil }
        var found = Set<String>()
        for process in processes where process.name == "launchd_sim" {
            guard let id = arguments(of: process.id.pid).flatMap(deviceID) else { return nil }
            found.insert(id)
        }
        return found
    }
    static func deviceID(in arguments: String) -> String? {
        guard let start = arguments.range(of: "/Devices/") else { return nil }
        let id = String(arguments[start.upperBound...].prefix(36))
        return uuid(id) ? id : nil
    }
    private static func arguments(of pid: pid_t) -> String? {
        var query = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix(size), as: UTF8.self)
    }

    // MARK: Ollama

    private struct Manifest: Decodable {
        struct Layer: Decodable { let digest: String }
        let config: Layer?
        let layers: [Layer]
    }

    private static func models(in root: URL) -> Models? {
        guard Stamp(root.path) != nil else { return nil }
        let manifests = root.appendingPathComponent("manifests")
        guard physical(root), Stamp(root.path)?.directory == true else { return .init(readable: false, folder: root) }
        guard Stamp(manifests.path) != nil else { return nil }
        var readable = true
        var found = [(id: String, digests: Set<String>?)]()
        // Always manifests/host/namespace/model/tag.
        func walk(_ path: [String]) {
            let folder = manifests.path + path.map { "/" + $0 }.joined()
            guard let names = try? fm.contentsOfDirectory(atPath: folder) else { readable = false; return }
            for name in names where !name.hasPrefix(".") {
                guard let stamp = Stamp(folder + "/" + name) else { readable = false; continue }
                if path.count < 3 {
                    if stamp.directory { walk(path + [name]) }
                } else if stamp.regular {
                    found.append(((path + [name]).joined(separator: "/"), digests(URL(fileURLWithPath: folder + "/" + name))))
                }
            }
        }
        if Stamp(manifests.path)?.directory == true { walk([]) } else { readable = false }
        guard !found.isEmpty || !readable else { return nil }

        var uses = [String: Int](), sizes = [String: Size]()
        for digest in found.flatMap({ $0.digests ?? [] }) {
            uses[digest, default: 0] += 1
            if sizes[digest] == nil { sizes[digest] = blob(digest, in: root) }
        }
        let complete = readable && !found.contains { $0.digests == nil }
        let rows = found.map { id, digests -> Model in
            guard let digests else { return Model(id: id, name: displayName(id), size: Size(bytes: 0, partial: true), exclusive: nil, shared: false) }
            let own = digests.filter { uses[$0] == 1 }
            // Nearly every model has a small licence or template in common. Only a noticeable overlap changes what a reader would expect.
            let common = Size.total(digests.subtracting(own).compactMap { sizes[$0] })
            let shared = common.bytes >= 1_000_000
            return Model(id: id, name: displayName(id), size: .total(digests.compactMap { sizes[$0] }),
                         exclusive: shared && complete ? .total(own.compactMap { sizes[$0] }) : nil, shared: shared)
        }
        var total = Size.total(Array(sizes.values))
        if !complete { total.partial = true }
        return .init(rows: rows.sorted { ($0.size.bytes, $1.id) > ($1.size.bytes, $0.id) }, total: total, readable: readable, folder: root)
    }

    private static func digests(_ url: URL) -> Set<String>? {
        guard let data = try? Data(contentsOf: url), let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return nil }
        let all = manifest.layers.map(\.digest) + (manifest.config.map { [$0.digest] } ?? [])
        // A digest becomes part of a path below, so it has to be exactly a hash.
        guard !all.isEmpty, all.allSatisfy({ $0.hasPrefix("sha256:") && $0.utf8.count == 71 && $0.utf8.dropFirst(7).allSatisfy(hex) }) else { return nil }
        return Set(all)
    }
    private static func hex(_ byte: UInt8) -> Bool { (48...57).contains(byte) || (97...102).contains(byte) }

    /// Allocated size, as for every other file in the app. Downloads that never finished have no blob under this name.
    private static func blob(_ digest: String, in root: URL) -> Size {
        let url = root.appendingPathComponent("blobs/sha256-" + digest.dropFirst(7))
        guard physical(url), Stamp(url.path)?.regular == true else { return Size(bytes: 0, partial: true) }
        let usage = Usage(url)
        return Size(bytes: usage.bytes, partial: usage.partial)
    }

    /// The name `ollama list` shows: the default host and namespace are left out.
    static func displayName(_ id: String) -> String {
        var parts = id.split(separator: "/").map(String.init)
        guard parts.count == 4 else { return id }
        let tag = parts.removeLast()
        if parts[0] == "registry.ollama.ai" {
            parts.removeFirst()
            if parts[0] == "library" { parts.removeFirst() }
        }
        return parts.joined(separator: "/") + ":" + tag
    }

    /// Only names that need no quoting and cannot be read as an option go into a command.
    static func modelName(_ name: String) -> Bool {
        let halves = name.split(separator: ":", omittingEmptySubsequences: false)
        guard halves.count == 2, name.utf8.count <= 200 else { return false }
        let parts = halves[0].split(separator: "/", omittingEmptySubsequences: false) + [halves[1]]
        return parts.count <= 4 && parts.allSatisfy { part in
            guard let first = part.utf8.first, letterOrDigit(first) else { return false }
            return part.utf8.allSatisfy { letterOrDigit($0) || $0 == 45 || $0 == 46 || $0 == 95 }
        }
    }
    private static func letterOrDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }
}

extension Layout {
    /// Apps opened from Finder rarely see OLLAMA_MODELS; Ollama's own default is used then.
    var ollama: URL {
        if home == userHome, let value = ProcessInfo.processInfo.environment["OLLAMA_MODELS"], value.hasPrefix("/") {
            return URL(fileURLWithPath: value).standardizedFileURL
        }
        return home.appendingPathComponent(".ollama/models")
    }
}
