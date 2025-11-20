import Cocoa
import PDFKit

class PageMemory {
    private static let defaults = UserDefaults.standard
    private static let prefix = "pdf_page_"
    
    static func save(path: String, page: Int) {
        let key = prefix + path
        defaults.set(page, forKey: key)
        defaults.synchronize()
        print("Saved page \(page) for: \(path)")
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
        
        // Create window
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let windowFrame = NSRect(
            x: screenFrame.midX - 400,
            y: screenFrame.midY - 300,
            width: 800,
            height: 600
        )
        
        super.init(
            contentRect: windowFrame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        
        self.title = title ?? url.lastPathComponent
        self.isReleasedWhenClosed = false
        self.level = .floating
        
        // Configure PDF view
        pdfView.frame = self.contentView!.bounds
        pdfView.autoresizingMask = [.width, .height]
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        
        // Load PDF
        if let document = PDFDocument(url: url) {
            pdfView.document = document
            
            // Restore last page
            if let savedPage = PageMemory.load(path: filePath) {
                if savedPage < document.pageCount {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                        if let page = document.page(at: savedPage) {
                            self?.pdfView.go(to: page)
                            print("Restored to page \(savedPage + 1) of \(document.pageCount)")
                        }
                    }
                }
            }
        }
        
        self.contentView?.addSubview(pdfView)
        
        // Start monitoring file changes
        startMonitoring(url: url)
    }
    
    override func close() {
        // Save current page before closing
        if let document = pdfView.document,
           let currentPage = pdfView.currentPage {
            let pageIndex = document.index(for: currentPage)
            PageMemory.save(path: filePath, page: pageIndex)
            print("Closing on page \(pageIndex + 1) of \(document.pageCount)")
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
            print("Failed to open file for monitoring")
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
                
                print("File reloaded")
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
