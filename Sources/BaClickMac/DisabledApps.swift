import AppKit
import Foundation

/// One app that pauses effects while it is running.
struct DisabledApp: Codable, Equatable, Identifiable {
    var bundleIdentifier: String
    var displayName: String
    var path: String

    var id: String {
        bundleIdentifier.isEmpty ? path : bundleIdentifier
    }
}

enum DisabledAppResolver {
    static let ownBundleIdentifier = "local.ba-click-mac"

    static func from(url: URL) -> DisabledApp? {
        guard let appURL = applicationURL(from: url) else { return nil }
        guard let bundle = Bundle(url: appURL) else { return nil }
        let id = bundle.bundleIdentifier ?? ""
        if id == ownBundleIdentifier { return nil }
        if id.isEmpty, !FileManager.default.fileExists(atPath: appURL.path) {
            return nil
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        return DisabledApp(
            bundleIdentifier: id,
            displayName: name,
            path: appURL.path
        )
    }

    /// Finder drops may hand us a file inside the bundle; walk up to the `.app`.
    static func applicationURL(from url: URL) -> URL? {
        var current = url.resolvingSymlinksInPath()
        if current.pathExtension.lowercased() == "app" {
            return current
        }
        while current.path != "/" {
            current = current.deletingLastPathComponent()
            if current.pathExtension.lowercased() == "app" {
                return current
            }
        }
        return nil
    }

    static func url(fromDropItem item: Any?) -> URL? {
        if let url = item as? URL { return url }
        if let data = item as? Data {
            if let url = URL(dataRepresentation: data, relativeTo: nil) {
                return url
            }
            if let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                return URL(string: text) ?? URL(fileURLWithPath: text)
            }
        }
        if let text = item as? String {
            return URL(string: text) ?? URL(fileURLWithPath: text)
        }
        return nil
    }
}

enum DisabledAppMatcher {
    static func isBlocked(
        listed: [DisabledApp],
        running: [(bundleIdentifier: String?, path: String?)]
    ) -> Bool {
        guard !listed.isEmpty else { return false }
        for app in running {
            for item in listed {
                if !item.bundleIdentifier.isEmpty,
                   let bid = app.bundleIdentifier,
                   bid == item.bundleIdentifier {
                    return true
                }
                if !item.path.isEmpty,
                   let path = app.path,
                   path == item.path {
                    return true
                }
            }
        }
        return false
    }

    static func isAnyRunning(listed: [DisabledApp]) -> Bool {
        guard !listed.isEmpty else { return false }
        var listedPaths: [String] = []
        for item in listed {
            if !item.bundleIdentifier.isEmpty,
               !NSRunningApplication.runningApplications(withBundleIdentifier: item.bundleIdentifier).isEmpty {
                return true
            }
            if !item.path.isEmpty {
                listedPaths.append(item.path)
            }
        }
        guard !listedPaths.isEmpty else { return false }
        return NSWorkspace.shared.runningApplications.contains { app in
            guard let path = app.bundleURL?.path else { return false }
            return listedPaths.contains(path)
        }
    }
}
