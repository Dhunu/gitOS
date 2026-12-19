import AppKit
import Foundation

struct ExternalApp: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case editor
        case terminal
    }

    let id: String // bundle identifier
    let name: String
    let kind: Kind
    let url: URL

    var icon: NSImage {
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    struct Spec: Sendable {
        let bundleID: String
        let name: String
        let kind: Kind
    }

    static let knownApps: [Spec] = [
        // Editors
        Spec(bundleID: "com.todesktop.230313mzl4w4u92", name: "Cursor", kind: .editor),
        Spec(bundleID: "com.microsoft.VSCode", name: "VS Code", kind: .editor),
        Spec(bundleID: "dev.zed.Zed", name: "Zed", kind: .editor),
        Spec(bundleID: "com.exafunction.windsurf", name: "Windsurf", kind: .editor),
        Spec(bundleID: "com.google.antigravity", name: "Antigravity", kind: .editor),
        Spec(bundleID: "com.apple.dt.Xcode", name: "Xcode", kind: .editor),
        Spec(bundleID: "com.sublimetext.4", name: "Sublime Text", kind: .editor),
        // Terminals
        Spec(bundleID: "com.mitchellh.ghostty", name: "Ghostty", kind: .terminal),
        Spec(bundleID: "dev.warp.Warp-Stable", name: "Warp", kind: .terminal),
        Spec(bundleID: "com.googlecode.iterm2", name: "iTerm2", kind: .terminal),
        Spec(bundleID: "net.kovidgoyal.kitty", name: "Kitty", kind: .terminal),
        Spec(bundleID: "org.alacritty", name: "Alacritty", kind: .terminal),
        Spec(bundleID: "com.apple.Terminal", name: "Terminal", kind: .terminal),
    ]

    private static let cachedInstalled: [ExternalApp] = knownApps.compactMap { spec in
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: spec.bundleID) else {
            return nil
        }
        return ExternalApp(id: spec.bundleID, name: spec.name, kind: spec.kind, url: url)
    }

    static func installed(kind: Kind? = nil) -> [ExternalApp] {
        guard let kind else { return cachedInstalled }
        return cachedInstalled.filter { $0.kind == kind }
    }

    static func preferred(bundleID: String?, kind: Kind) -> ExternalApp? {
        let apps = installed(kind: kind)
        if let bundleID, let match = apps.first(where: { $0.id == bundleID }) {
            return match
        }
        return apps.first
    }

    static func open(_ folderURL: URL, with app: ExternalApp) {
        NSWorkspace.shared.open([folderURL], withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration())
    }
}
