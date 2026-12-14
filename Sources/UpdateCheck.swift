import Foundation

struct UpdateCheck {
    let apps: [MacApp]
    let date: Date
    var versions = [URL: [String: String]]()
    var failed = Set<URL>()

    static func inventory(_ layout: Layout) -> Self {
        var local = layout
        local.strayFinder = { [] }
        return Self(apps: local.inventory().filter { $0.placement == .installed || $0.placement == .system }, date: Date())
    }

    static func outdated(_ data: Data) -> [String: String]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = json["casks"] as? [[String: Any]] else { return nil }
        var values = [String: String]()
        for cask in casks {
            guard let token = cask["name"] as? String ?? cask["token"] as? String,
                  let version = cask["current_version"] as? String, !version.isEmpty else { return nil }
            values[token] = version
        }
        return values
    }

    func checkingBrew() -> Self {
        var result = self
        result.versions.removeAll()
        result.failed.removeAll()
        for prefix in Set(apps.compactMap { $0.source.cask?.prefix }) where CaskCatalog.standard.contains(prefix) {
            var env = ProcessInfo.processInfo.environment
            env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
            env["HOMEBREW_NO_ANALYTICS"] = "1"
            let output = CareProbe.run(prefix.appendingPathComponent("bin/brew").path,
                                       ["outdated", "--cask", "--json=v2"], timeout: 45, env: env)
            if let values = output.flatMap(Self.outdated) { result.versions[prefix] = values }
            else { result.failed.insert(prefix) }
        }
        return result
    }

    static func upgradeCommand(_ cask: Cask) -> String? {
        guard CaskCatalog.standard.contains(cask.prefix),
              cask.token.range(of: #"\A[a-z0-9][a-z0-9+@._-]*\z"#, options: .regularExpression) != nil else { return nil }
        return cask.brew.path + " upgrade --cask " + cask.token
    }

    static func storeVersion(_ data: Data, bundle: String) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let matches = json["results"] as? [[String: Any]] else { return nil }
        let entry = matches.first { ($0["bundleId"] as? String)?.lowercased() == bundle.lowercased() && $0["kind"] as? String == "mac-software" }
        guard let version = entry?["version"] as? String, !version.isEmpty else { return nil }
        return version
    }

    static func lookup(_ bundle: String) async -> String? {
        var parts = URLComponents(string: "https://itunes.apple.com/lookup")!
        parts.queryItems = [URLQueryItem(name: "bundleId", value: bundle), .init(name: "entity", value: "macSoftware"),
                            .init(name: "country", value: Locale.current.region?.identifier ?? "KR")]
        guard let url = parts.url else { return nil }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        guard let (data, response) = try? await session.data(for: URLRequest(url: url, timeoutInterval: 12)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return storeVersion(data, bundle: bundle)
    }
}
