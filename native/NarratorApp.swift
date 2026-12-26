import AppKit
import UniformTypeIdentifiers
import WebKit

@main
final class NarratorApp: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private let studioURL = URL(string: "http://127.0.0.1:8000")!
    private let studioBackground = NSColor(srgbRed: 17 / 255, green: 23 / 255, blue: 20 / 255, alpha: 1)
    private let server = Process()
    private let lifetime = Pipe()
    private let startup = Pipe()
    private var window: NSWindow?
    private var webView: WKWebView?
    private var closing = false

    static func main() {
        let application = NSApplication.shared
        let delegate = NarratorApp()
        application.delegate = delegate
        application.run()
        withExtendedLifetime(delegate) {}
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let quit = NSMenuItem(title: "Quit Narrator", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let close = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let appMenu = NSMenu()
        appMenu.items = [close, quit]
        let item = NSMenuItem()
        item.submenu = appMenu
        let menu = NSMenu()
        menu.addItem(item)
        let editMenu = NSMenu(title: "Edit")
        for (title, action, key) in [
            ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
            ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
        ] {
            editMenu.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        let edit = NSMenuItem()
        edit.submenu = editMenu
        menu.addItem(edit)
        NSApp.mainMenu = menu

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Narrator"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = studioBackground
        window.isReleasedWhenClosed = false
        let status = NSTextField(labelWithString: "Starting Narrator…")
        if let content = window.contentView {
            status.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(status)
            NSLayoutConstraint.activate([
                status.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                status.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            ])
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NSApp.activate(ignoringOtherApps: true)

        guard let path = Bundle.main.object(forInfoDictionaryKey: "NarratorProjectPath") as? String else {
            fail("Install Narrator from its project folder.")
            return
        }
        let project = URL(fileURLWithPath: path, isDirectory: true)
        server.executableURL = project.appendingPathComponent(".venv/bin/python")
        server.arguments = ["-B", "scripts/desktop_server.py"]
        server.currentDirectoryURL = project
        server.standardInput = lifetime
        server.standardOutput = startup

        startup.fileHandleForReading.readabilityHandler = { handle in
            let result = String(decoding: handle.availableData.prefix(1), as: UTF8.self)
            handle.readabilityHandler = nil
            DispatchQueue.main.async {
                guard !self.closing else { return }
                switch result {
                case "1" where self.server.isRunning: self.openStudio()
                case "0": self.fail("Port 8000 is in use. Stop the existing server and open Narrator again.")
                default: self.fail("The Python server exited during startup. Check the project’s Python environment.")
                }
            }
        }
        server.terminationHandler = { _ in
            DispatchQueue.main.async {
                if self.webView != nil && !self.closing {
                    self.fail("The Python server stopped. Reopen Narrator to restart it.")
                }
            }
        }
        do {
            try server.run()
        } catch {
            fail(error.localizedDescription)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        closing = true
        startup.fileHandleForReading.readabilityHandler = nil
        try? lifetime.fileHandleForWriting.close()
    }

    private func openStudio() {
        guard let content = window?.contentView else { return }
        let webView = WKWebView(frame: content.bounds, configuration: WKWebViewConfiguration())
        webView.autoresizingMask = [.width, .height]
        webView.underPageBackgroundColor = studioBackground
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isHidden = true
        content.addSubview(webView)
        self.webView = webView
        var page = URLComponents(url: studioURL, resolvingAgainstBaseURL: false)!
        page.queryItems = [URLQueryItem(name: "launch", value: UUID().uuidString)]
        webView.load(URLRequest(url: page.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
    }

    private func fail(_ message: String) {
        closing = true
        let alert = NSAlert()
        alert.messageText = "Narrator couldn’t open"
        alert.informativeText = message
        alert.runModal()
        NSApp.terminate(nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.isHidden = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard !closing, (error as NSError).code != NSURLErrorCancelled else { return }
        fail("The studio could not load. \(error.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if !closing { fail("WebKit stopped while displaying the studio. Reopen Narrator to try again.") }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = action.request.url else {
            decisionHandler(.cancel)
            return
        }
        if action.shouldPerformDownload {
            decisionHandler(.download)
        } else if url.scheme == studioURL.scheme && url.host == studioURL.host && url.port == studioURL.port {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            if ["http", "https"].contains(url.scheme ?? "") && action.navigationType == .linkActivated {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme ?? "") {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.begin { result in completionHandler(result == .OK ? panel.urls : nil) }
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.begin { result in completionHandler(result == .OK ? panel.url : nil) }
    }
}
