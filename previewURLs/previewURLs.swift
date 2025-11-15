import Cocoa
import WebKit

class WebPreviewWindow: NSWindow {
    private var webView: WKWebView!
    private var urlToLoad: URL?
    private var urlTextField: NSTextField?
    
    init(url: URL?) {
        self.urlToLoad = url
        
        // Calculate 80% of screen size and center
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = screen.width * 0.8
        let height = screen.height * 0.8
        let x = screen.origin.x + (screen.width - width) / 2
        let y = screen.origin.y + (screen.height - height) / 2
        let contentRect = NSRect(x: x, y: y, width: width, height: height)
        
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        
        self.title = ""
        self.isReleasedWhenClosed = false

        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isMovableByWindowBackground = true
        
        // Hide miniaturize and zoom buttons, keep close button
        self.standardWindowButton(.miniaturizeButton)?.isHidden = true
        self.standardWindowButton(.zoomButton)?.isHidden = true
        self.standardWindowButton(.closeButton)?.isHidden = true
        
        setupWebView()
        setupEscapeHandler()
        
        if url == nil {
            setupURLInput()
        } else {
            loadURL()
        }
        
        // Make window float on top
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        
    }
    
    private func setupWebView() {
        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        
        webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.allowsBackForwardNavigationGestures = true
        
        if let contentView = self.contentView {
            contentView.addSubview(webView)
            
            NSLayoutConstraint.activate([
                webView.topAnchor.constraint(equalTo: contentView.topAnchor),
                webView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                webView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
            ])
        }
    }
    
    private func setupURLInput() {
        guard let contentView = self.contentView else { return }
        
        // Create container for centered input
        let container = NSView(frame: .zero)
        container.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(container)
        
        // Create text field
        let textField = NSTextField(frame: .zero)
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.placeholderString = "https://example.com"
        textField.font = NSFont.systemFont(ofSize: 14)
        textField.target = self
        textField.action = #selector(handleURLInput(_:))
        container.addSubview(textField)
        self.urlTextField = textField
        
        NSLayoutConstraint.activate([
            // Center container
            container.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            container.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            container.widthAnchor.constraint(equalToConstant: 400),
            
            // Text field constraints
            textField.topAnchor.constraint(equalTo: container.topAnchor),
            textField.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            textField.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            textField.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            textField.heightAnchor.constraint(equalToConstant: 28)
        ])
        
        // Make text field first responder
        self.makeFirstResponder(textField)
    }
    
    @objc private func handleURLInput(_ sender: NSTextField) {
        let urlString = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        
        guard !urlString.isEmpty else { return }
        
        // Add https:// if no protocol specified
        var finalURLString = urlString
        if !urlString.hasPrefix("http://") && !urlString.hasPrefix("https://") && !urlString.hasPrefix("file://") {
            finalURLString = "https://" + urlString
        }
        
        guard let url = URL(string: finalURLString) else {
            let alert = NSAlert()
            alert.messageText = "Invalid URL"
            alert.informativeText = "Please enter a valid URL"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        
        // Remove input UI and load URL
        sender.superview?.removeFromSuperview()
        self.urlToLoad = url
        setupEscapeHandler()
        loadURL()
    }
    
    private func setupEscapeHandler() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // ESC key
                self?.close()
                NSApp.terminate(nil)
                return nil
            }
            return event
        }
    }
    
    private func loadURL() {
        guard let url = urlToLoad else { return }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        webView.load(request)
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    private var args: Args
    private var window: WebPreviewWindow?
    
    init(_ args: Args) {
        self.args = args
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        
        var url: URL? = nil
        
        if let urlString = args.url {
            url = URL(string: urlString)
            if url == nil {
                print("Invalid URL: \(urlString)")
                NSApp.terminate(nil)
                return
            }
        }
        
        window = WebPreviewWindow(
            url: url
        )
        window?.makeKeyAndOrderFront(nil)
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}

enum ArgumentsError: Error {
    case invalid
    case empty
}

class Args {
    static let usage: String = """
    Usage: webpreview [url]
    
    If no URL is provided, a search field will appear.
    
    Examples:
        webpreview
        webpreview https://example.com
    """
    
    var url: String?
    
    init(url: String? = nil) {
        self.url = url
    }
    
    static func from(_ arguments: [String]) throws -> Args {
        var url: String?
        var args = arguments[1..<arguments.endIndex]
        
        if args.count > 0 {
            url = args.removeFirst()
        }
        
        return Args(url: url)
    }
}

// main
guard let args = try? Args.from(CommandLine.arguments) else {
    print(Args.usage)
    exit(1)
}

let app = NSApplication.shared
let delegate = AppDelegate(args)
app.delegate = delegate
app.run()
