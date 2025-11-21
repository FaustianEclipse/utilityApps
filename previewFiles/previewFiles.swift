import Cocoa
import PDFKit

class PageMemory {
    private static let defaults = UserDefaults.standard
    private static let prefix = "pdf_page_"
    
    static func save(path: String, page: Int) {
        let key = prefix + path
        defaults.set(page, forKey: key)
        defaults.synchronize()
    }
    
    static func load(path: String) -> Int? {
        let key = prefix + path
        let page = defaults.integer(forKey: key)
        return page > 0 ? page : nil
    }
}

class PDFPreviewWindow: NSWindow {
    private let pdfView: PDFView
    private let filePath: String
    private var fileMonitor: DispatchSourceFileSystemObject?
    private var fileDescriptor: Int32 = -1
    
    init(url: URL, title: String?) {
        self.filePath = url.path
        self.pdfView = PDFView()
        
        // Load PDF first to get page dimensions
        let document = PDFDocument(url: url)
        
        // Get screen dimensions
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let maxWidth = screenFrame.width * 0.8
        let maxHeight = screenFrame.height * 0.8
        
        // Calculate window size based on PDF page ratio
        var windowWidth: CGFloat = 800
        var windowHeight: CGFloat = 600
        
        if let document = document, let firstPage = document.page(at: 0) {
            let pageSize = firstPage.bounds(for: .mediaBox).size
            let pageRatio = pageSize.width / pageSize.height
            let screenRatio = maxWidth / maxHeight
            
            // Maximize to fill 80% of screen while maintaining ratio
            if pageRatio > screenRatio {
                // Page is wider relative to screen - max out width
                windowWidth = maxWidth
                windowHeight = windowWidth / pageRatio
            } else {
                // Page is taller relative to screen - max out height
                windowHeight = maxHeight
                windowWidth = windowHeight * pageRatio
            }
        }
        
        // Create window centered on screen
        let windowFrame = NSRect(
            x: screenFrame.midX - windowWidth / 2,
            y: screenFrame.midY - windowHeight / 2,
            width: windowWidth,
            height: windowHeight
        )
        
        super.init(
            contentRect: windowFrame,
            styleMask: [.titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        
        self.title = title ?? url.lastPathComponent
        self.isReleasedWhenClosed = false
        self.level = .floating
        self.titlebarAppearsTransparent = true
        self.titleVisibility = .hidden
        
        // Remove corner radius for sharp corners
        if let contentView = self.contentView {
            contentView.wantsLayer = true
            contentView.layer?.cornerRadius = 0
        }
        
        // Hide window control buttons
        self.standardWindowButton(.closeButton)?.isHidden = true
        self.standardWindowButton(.miniaturizeButton)?.isHidden = true
        self.standardWindowButton(.zoomButton)?.isHidden = true
        
        // Configure PDF view to fill window
        pdfView.frame = self.contentView!.bounds
        pdfView.autoresizingMask = [.width, .height]
        pdfView.autoScales = true
        pdfView.displayMode = .singlePage
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = NSColor.clear
        
        // Load PDF
        if let document = document {
            pdfView.document = document
            
            // Restore last page
            if let savedPage = PageMemory.load(path: filePath) {
                if savedPage < document.pageCount {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                        if let page = document.page(at: savedPage) {
                            self?.pdfView.go(to: page)
                        }
                    }
                }
            }
        }
        
        self.contentView?.addSubview(pdfView)
        
        // Start monitoring file changes
        startMonitoring(url: url)
    }
    
    override func keyDown(with event: NSEvent) {
        // Close window on ESC key
        if event.keyCode == 53 { // ESC key code
            self.close()
        } else {
            super.keyDown(with: event)
        }
    }
    
    override func close() {
        // Save current page before closing
        if let document = pdfView.document,
           let currentPage = pdfView.currentPage {
            let pageIndex = document.index(for: currentPage)
            PageMemory.save(path: filePath, page: pageIndex)
        }
        
        // Clean up file monitor
        fileMonitor?.cancel()
        
        super.close()
    }
    
    private func startMonitoring(url: URL) {
        let path = url.path
        
        // Open file descriptor
        fileDescriptor = open(path, O_EVTONLY)
        guard fileDescriptor >= 0 else {
            return
        }
        
        // Create dispatch source for file system events
        fileMonitor = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fileDescriptor,
            eventMask: [.write, .extend],
            queue: DispatchQueue.main
        )
        
        fileMonitor?.setEventHandler { [weak self] in
            self?.handleFileChange(url: url)
        }
        
        fileMonitor?.setCancelHandler { [weak self] in
            if let fd = self?.fileDescriptor, fd >= 0 {
                Darwin.close(fd)
            }
        }
        
        fileMonitor?.resume()
    }
    
    private func handleFileChange(url: URL) {
        // Small delay to ensure file write is complete
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self = self else { return }
            
            // Save current page before reload
            var savedPageIndex = 0
            if let document = self.pdfView.document,
               let currentPage = self.pdfView.currentPage {
                savedPageIndex = document.index(for: currentPage)
            }
            
            // Reload document
            if let newDocument = PDFDocument(url: url) {
                self.pdfView.document = newDocument
                
                // Restore to same page
                if savedPageIndex < newDocument.pageCount,
                   let page = newDocument.page(at: savedPageIndex) {
                    self.pdfView.go(to: page)
                }
            }
        }
    }
    
    deinit {
        fileMonitor?.cancel()
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    private var args: Args
    private var previewWindow: PDFPreviewWindow?
    
    init(_ args: Args) {
        self.args = args
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        showPreview(args)
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
    
    func showPreview(_ args: Args) {
        let url = URL(fileURLWithPath: args.path)
        previewWindow = PDFPreviewWindow(url: url, title: args.title)
        previewWindow?.makeKeyAndOrderFront(nil)
    }
}

enum ArgumentsError: Error {
    case invalid
    case empty
}

class Args {
    static let usage: String = "Usage: pdfview [--title <title>] <path>"
    var path: String
    var title: String?
    
    init(path: String, title: String?) {
        self.path = path
        self.title = title
    }
    
    static func from(_ arguments: [String]) throws -> Args {
        if arguments.count <= 1 {
            throw ArgumentsError.empty
        }
        var path: String?
        var title: String?
        var args = arguments[1..<arguments.endIndex]
        
        while args.count > 0 {
            let arg = args.removeFirst()
            if (arg == "--title") {
                guard args.count > 0 else {
                    throw ArgumentsError.invalid
                }
                title = args.removeFirst()
                continue
            }
            path = arg;
        }
        
        guard path != nil else {
            throw ArgumentsError.invalid
        }
        
        return Args(path: path!, title: title)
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
