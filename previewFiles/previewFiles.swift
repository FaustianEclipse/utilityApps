import Cocoa
import QuickLookUI
import PDFKit

class PreviewItem: NSObject, QLPreviewItem {
    private var url: URL
    private var title: String
    
    convenience init(path: String) {
        let url = URL(fileURLWithPath: path)
        let title = url.lastPathComponent
        self.init(url: url, title: title)
    }
    
    convenience init(path: String, title: String) {
        let url = URL(fileURLWithPath: path)
        self.init(url: url, title: title)
    }
    
    init(url: URL, title: String) {
        self.url = url
        self.title = title
    }
    
    var previewItemURL: URL! {
        return url
    }
    
    var previewItemTitle: String! {
        return title
    }
    
    // Add method to update URL (forces refresh)
    func touch() {
        // Trigger KVO notification by reassigning
        let tempUrl = self.url
        self.url = tempUrl
    }
}

class Preview: NSObject, QLPreviewPanelDelegate, QLPreviewPanelDataSource {
    private let panel: QLPreviewPanel = QLPreviewPanel.shared()
    private var item: PreviewItem
    private var fileMonitor: DispatchSourceFileSystemObject?
    private var fileDescriptor: Int32 = -1
    
    init(item: PreviewItem) {
        self.item = item
    }
    
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        return 1
    }
    
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        return item
    }
    
    func show() {
        panel.currentPreviewItemIndex = 0
        panel.dataSource = self
        panel.delegate = self
        panel.updateController()
        panel.makeKeyAndOrderFront(nil)
        
        let defaults = UserDefaults.standard
        if let lastFile = defaults.string(forKey: "lastFile"), lastFile == item.previewItemURL.path {
            let lastPage = defaults.integer(forKey: "lastPage")
            print("Restoring page for file: \(lastFile) to page: \(lastPage)")
            if lastPage > 0 {
                // Restore page
                setCurrentPage(page: lastPage)
            }
        }
        
        // Start monitoring the file
        startMonitoring()
    }
    
    private func startMonitoring() {
        guard let url = item.previewItemURL else { return }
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
            eventMask: [.write, .extend, .delete, .rename],
            queue: DispatchQueue.main
        )
        
        fileMonitor?.setEventHandler { [weak self] in
            self?.handleFileChange()
        }
        
        fileMonitor?.setCancelHandler { [weak self] in
            if let fd = self?.fileDescriptor, fd >= 0 {
                close(fd)
            }
        }
        
        fileMonitor?.resume()
    }
    
    private func handleFileChange() {
        // Small delay to ensure file write is complete
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self = self else { return }
            
            // Force refresh by refreshing the current item
            self.panel.reloadData()
            self.panel.refreshCurrentPreviewItem()
            
            // Alternative approach: update the controller
            self.panel.updateController()
        }
    }
    
    func previewPanelWillClose(_ panel: QLPreviewPanel!) {
        print("Preview panel will close")
        saveCurrentPage()
    }
    
    private func saveCurrentPage() {
        let page = getCurrentPage()
        print("Saving page for file: \(item.previewItemURL.path) page: \(page)")
        let defaults = UserDefaults.standard
        defaults.set(item.previewItemURL.path, forKey: "lastFile")
        defaults.set(page, forKey: "lastPage")
    }
    
    private func getCurrentPage() -> Int {
        if let contentView = panel.contentView {
            if let pdfView = findPdfView(in: contentView) {
                if let page = pdfView.currentPage {
                    let pageNumber = pdfView.document?.index(for: page) ?? 0
                    print("Found PDFView, current page: \(pageNumber)")
                    return pageNumber
                }
            }
        }
        print("Could not find PDFView")
        return 0
    }

    private func setCurrentPage(page: Int) {
        print("Setting current page to: \(page)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            if let contentView = self?.panel.contentView {
                if let pdfView = self?.findPdfView(in: contentView) {
                    print("Found PDFView for setting page")
                    if let document = pdfView.document, page < document.pageCount {
                        if let pageToGo = document.page(at: page) {
                            pdfView.go(to: pageToGo)
                            print("Successfully went to page: \(page)")
                        }
                    }
                } else {
                    print("Could not find PDFView for setting page")
                }
            }
        }
    }
    
    private func findPdfView(in view: NSView) -> PDFView? {
        if let pdfView = view as? PDFView {
            return pdfView
        }
        for subview in view.subviews {
            if let pdfView = findPdfView(in: subview) {
                return pdfView
            }
        }
        return nil
    }
    
    deinit {
        fileMonitor?.cancel()
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    private var args: Args
    
    init(_ args: Args) {
        self.args = args
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        view(args)
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
    
    func view(_ args: Args) {
        let item = PreviewItem.from(args: args)
        let preview = Preview(item: item)
        preview.show()
    }
}

extension PreviewItem {
    static func from(args: Args) -> PreviewItem {
        guard let title = args.title else {
            return PreviewItem(path: args.path)
        }
        return PreviewItem(path: args.path, title: title)
    }
}

enum ArgumentsError: Error {
    case invalid
    case empty
}

class Args {
    static let usage: String = "Usage: ql [--title <title>] <path>"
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
