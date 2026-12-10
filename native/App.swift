//
//  App.swift
//  Containing app for the Browser Memory Safari extension.
//  Safari only loads web extensions that ship inside a macOS app; this app
//  just tells you whether the extension is enabled and opens Safari's settings.
//

import Cocoa
import SafariServices

let extensionBundleID = Bundle.main.object(forInfoDictionaryKey: "BMExtensionBundleIdentifier") as? String
    ?? "local.browsermemory.app.extension"

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let status = NSTextField(labelWithString: "Checking extension state…")

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let title = NSTextField(labelWithString: "Browser Memory")
        title.font = .systemFont(ofSize: 20, weight: .semibold)

        let body = NSTextField(wrappingLabelWithString:
            "Shows how much memory Safari is using, right in the Safari toolbar.\n\n" +
            "Turn it on in Safari → Settings → Extensions. If it isn't listed, enable " +
            "Safari → Settings → Advanced → “Show features for web developers”, then " +
            "Develop → “Allow Unsigned Extensions”.")
        body.preferredMaxLayoutWidth = 380

        status.textColor = .secondaryLabelColor

        let open = NSButton(title: "Open Safari Extensions Settings…", target: self, action: #selector(openSafariSettings))
        open.keyEquivalent = "\r"
        let quit = NSButton(title: "Quit", target: NSApp, action: #selector(NSApplication.terminate(_:)))

        let buttons = NSStackView(views: [quit, open])
        buttons.spacing = 8

        let stack = NSStackView(views: [title, body, status, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 430, height: 260),
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "Browser Memory"
        window.contentView = stack
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        refreshState()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.refreshState() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func refreshState() {
        SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier: extensionBundleID) { state, error in
            DispatchQueue.main.async {
                if let state {
                    self.status.stringValue = state.isEnabled
                        ? "✅ The extension is enabled in Safari."
                        : "The extension is installed but turned off in Safari."
                } else {
                    self.status.stringValue = "Safari hasn't picked up the extension yet (\(error?.localizedDescription ?? "unknown")). See the steps above."
                }
            }
        }
    }

    @objc private func openSafariSettings() {
        SFSafariApplication.showPreferencesForExtension(withIdentifier: extensionBundleID) { error in
            if let error { NSLog("Browser Memory: could not open Safari settings: \(error)") }
        }
    }
}
