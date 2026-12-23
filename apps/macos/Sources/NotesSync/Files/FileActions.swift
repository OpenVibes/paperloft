import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import NotesSyncCore

/// Uploaded files (`nsfile://<id>`): a memory + disk cache in front of `GET /api/v1/files/<id>`.
/// Files never change once uploaded, so a cached copy is always current.
actor FileCache {
    static let shared = FileCache()

    private let memory = NSCache<NSString, NSData>()
    private var inFlight: [String: Task<Data, Error>] = [:]
    private let dir: URL

    init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        dir = base.appendingPathComponent("Paperloft/files", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        memory.totalCostLimit = 200 * 1024 * 1024
    }

    func data(id: String, api: APIClient) async throws -> Data {
        if let d = memory.object(forKey: id as NSString) { return d as Data }
        let path = dir.appendingPathComponent(id)
        if let d = try? Data(contentsOf: path) {
            memory.setObject(d as NSData, forKey: id as NSString, cost: d.count)
            return d
        }
        if let t = inFlight[id] { return try await t.value }
        let t = Task { try await api.fileData(id: id) }
        inFlight[id] = t
        defer { inFlight[id] = nil }
        let d = try await t.value
        try? d.write(to: path, options: .atomic)
        memory.setObject(d as NSData, forKey: id as NSString, cost: d.count)
        return d
    }

    /// The bytes if this Mac already has them, without asking the server.
    func cachedData(id: String) -> Data? {
        if let d = memory.object(forKey: id as NSString) { return d as Data }
        return try? Data(contentsOf: dir.appendingPathComponent(id))
    }

    /// Remember the bytes of a file just uploaded, so showing it needs no download.
    func store(_ data: Data, id: String) {
        try? data.write(to: dir.appendingPathComponent(id), options: .atomic)
        memory.setObject(data as NSData, forKey: id as NSString, cost: data.count)
    }
}

/// A file picked from disk, ready to send: HEIC and other image types the server does not read are
/// converted to JPEG, and very large photos are scaled down.
struct PreparedFile {
    var data: Data
    var filename: String
    var mimeType: String

    static let maxBytes = 25 * 1024 * 1024

    static let allowedTypes: [UTType] = [.image, .pdf]

    static func isAllowed(_ url: URL) -> Bool {
        guard url.isFileURL, let t = UTType(filenameExtension: url.pathExtension) else { return false }
        return allowedTypes.contains { t.conforms(to: $0) }
    }

    /// The pictures and PDFs among the files on a pasteboard (dragged, or copied in Finder).
    static func files(on pb: NSPasteboard) -> [URL] {
        ((pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []).filter(isAllowed)
    }

    enum PrepareError: LocalizedError {
        case unreadable(String), unsupported(String), tooLarge(String)
        var errorDescription: String? {
            switch self {
            case .unreadable(let n): return "\(n) could not be read."
            case .unsupported(let n): return "\(n) is not an image or a PDF."
            case .tooLarge(let n): return "\(n) is larger than 25 MB."
            }
        }
    }

    static func load(_ url: URL) throws -> PreparedFile {
        let name = url.lastPathComponent
        guard let data = try? Data(contentsOf: url) else { throw PrepareError.unreadable(name) }
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        if type.conforms(to: .pdf) {
            guard data.count <= maxBytes else { throw PrepareError.tooLarge(name) }
            return PreparedFile(data: data, filename: name, mimeType: "application/pdf")
        }
        guard type.conforms(to: .image) else { throw PrepareError.unsupported(name) }
        let passThrough: [UTType: String] = [.png: "image/png", .jpeg: "image/jpeg", .gif: "image/gif", .webP: "image/webp"]
        if let mime = passThrough.first(where: { type.conforms(to: $0.key) })?.value, data.count <= maxBytes {
            return PreparedFile(data: data, filename: name, mimeType: mime)
        }
        // HEIC, TIFF, RAW... or an oversized image: re-encode as JPEG, at most 4096 px on the long side.
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { throw PrepareError.unreadable(name) }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { throw PrepareError.unreadable(name) }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { throw PrepareError.unreadable(name) }
        guard jpeg.count <= maxBytes else { throw PrepareError.tooLarge(name) }
        let base = (name as NSString).deletingPathExtension
        return PreparedFile(data: jpeg, filename: (base.isEmpty ? "image" : base) + ".jpg", mimeType: "image/jpeg")
    }
}

extension AppModel {
    private func pickFiles(title: String, multiple: Bool, types: [UTType] = PreparedFile.allowedTypes, prompt: String? = nil) -> [URL] {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt ?? (multiple ? "Upload" : "Import")
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = multiple
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return [] }
        return panel.urls
    }

    private func needsServer() -> APIClient? {
        guard let api, isLoggedIn else { showToast("Sign in to a server to upload files."); return nil }
        return api
    }

    /// Slash "Image or PDF", Insert menu: pick images/PDFs and put them in the page at `block`.
    func chooseFilesToUpload(at block: UUID?) {
        guard !editor.readOnly, let pageID = editor.pageID, let api = needsServer() else { return }
        let urls = pickFiles(title: "Upload images or PDFs", multiple: true)
        guard !urls.isEmpty else { return }
        uploadFiles(urls, pageID: pageID, at: block, api: api)
    }

    /// "/pdf", Insert menu, toolbar: pick PDFs and put them in the page at `block`, ready to read.
    func choosePDFs(at block: UUID?) {
        guard !editor.readOnly, let pageID = editor.pageID, let api = needsServer() else { return }
        let urls = pickFiles(title: "Import PDFs", multiple: true, types: [.pdf], prompt: "Import")
        guard !urls.isEmpty else { return }
        uploadFiles(urls, pageID: pageID, at: block, api: api)
    }

    /// Files dropped or pasted onto the page.
    func addDroppedFiles(_ urls: [URL], at block: UUID?) {
        guard !editor.readOnly, let pageID = editor.pageID, let api = needsServer() else { return }
        let ok = urls.filter(PreparedFile.isAllowed)
        guard !ok.isEmpty else { showToast("Only PDFs and pictures can be added to a page."); return }
        uploadFiles(ok, pageID: pageID, at: block, api: api)
    }

    /// The text of an uploaded PDF, below its block.
    func importText(ofFile id: String, name: String, below block: UUID) {
        guard let pageID = editor.pageID, let api = needsServer() else { return }
        Task { @MainActor in
            fileJob = "Reading text from \(name)…"
            defer { fileJob = nil }
            do {
                let data = try await FileCache.shared.data(id: id, api: api)
                let r = try await api.importText(data, filename: name, mimeType: "application/pdf")
                guard !r.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { showToast("No text found in \(name)."); return }
                insert(r.text, into: pageID, at: block, undoName: "Import text")
            } catch { showToast(Self.describe(error, verb: "read \(name)")) }
        }
    }

    func uploadFiles(_ urls: [URL], pageID: String, at block: UUID?, api: APIClient) {
        Task { @MainActor in
            var lines: [String] = []
            for (n, url) in urls.enumerated() {
                fileJob = urls.count > 1 ? "Uploading \(n + 1) of \(urls.count)…" : "Uploading \(url.lastPathComponent)…"
                do {
                    let f = try PreparedFile.load(url)
                    let up = try await api.uploadFile(f.data, filename: f.filename, mimeType: f.mimeType)
                    await FileCache.shared.store(f.data, id: up.id)
                    lines.append(up.markdown)
                } catch {
                    showToast(Self.describe(error, verb: "upload \(url.lastPathComponent)"))
                }
            }
            fileJob = nil
            guard !lines.isEmpty else { return }
            insert(lines.joined(separator: "\n\n"), into: pageID, at: block, undoName: "Upload")
        }
    }

    /// Slash "Import text", Insert menu: pick one image or PDF and insert the text read from it.
    func chooseFileToImportText(at block: UUID?) {
        guard !editor.readOnly, let pageID = editor.pageID, let api = needsServer() else { return }
        guard let url = pickFiles(title: "Import text from an image or PDF", multiple: false).first else { return }
        importText(url, pageID: pageID, at: block, api: api)
    }

    func importText(_ url: URL, pageID: String, at block: UUID?, api: APIClient) {
        Task { @MainActor in
            fileJob = "Reading text from \(url.lastPathComponent)…"
            defer { fileJob = nil }
            do {
                let f = try PreparedFile.load(url)
                let r = try await api.importText(f.data, filename: f.filename, mimeType: f.mimeType)
                guard !r.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    showToast("No text found in \(url.lastPathComponent).")
                    return
                }
                insert(r.text, into: pageID, at: block, undoName: "Import text")
                let pages = r.pages > 1 ? " from \(r.pages) pages" : ""
                showToast("Imported \(r.chars) characters\(pages).")
            } catch {
                showToast(Self.describe(error, verb: "read \(url.lastPathComponent)"))
            }
        }
    }

    /// Into the open editor when that page is still open, otherwise appended to the page directly.
    private func insert(_ markdown: String, into pageID: String, at block: UUID?, undoName: String) {
        if editor.pageID == pageID {
            editor.insertBlocks(markdown, at: block, undoName: undoName)
        } else if let lp = store.page(id: pageID) {
            let base = lp.page.content.trimmingCharacters(in: .whitespacesAndNewlines)
            let joined = (base.isEmpty ? "" : base + "\n\n") + markdown.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
            store.setContent(id: pageID, joined)
            coordinator?.noteLocalEdit()
        }
    }

    /// A click on an `nsfile://` link (a PDF): download it and open it in its default app.
    func openFile(_ id: String) {
        guard let api else { showToast("Sign in to a server to open files."); return }
        Task { @MainActor in
            fileJob = "Opening file…"
            defer { fileJob = nil }
            do {
                let data = try await FileCache.shared.data(id: id, api: api)
                let ext = data.starts(with: Array("%PDF".utf8)) ? "pdf" : (NSImage(data: data) != nil ? "png" : "bin")
                let name = editor.blocks.lazy.compactMap { Self.linkLabel(in: $0.text, id: id) }.first ?? "file"
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Paperloft-\(id)", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                var filename = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "📄", with: "").trimmingCharacters(in: .whitespaces)
                if (filename as NSString).pathExtension.lowercased() != ext { filename += ".\(ext)" }
                let url = dir.appendingPathComponent(filename)
                try data.write(to: url, options: .atomic)
                NSWorkspace.shared.open(url)
            } catch {
                showToast(Self.describe(error, verb: "open the file"))
            }
        }
    }

    private static func linkLabel(in text: String, id: String) -> String? {
        guard let r = text.range(of: "](nsfile://\(id))", options: .caseInsensitive),
              let open = text[..<r.lowerBound].lastIndex(of: "[") else { return nil }
        return String(text[text.index(after: open)..<r.lowerBound])
    }

    static func describe(_ error: Error, verb: String) -> String {
        if let e = error as? APIError {
            switch e {
            case .offline: return "Could not \(verb): your server is not reachable."
            case let .server(_, _, message): return "Could not \(verb): \(message)"
            default: break
            }
        }
        return "Could not \(verb): \(error.localizedDescription)"
    }
}

/// An image block's picture: web images directly, `nsfile://` images through the cache.
struct BlockImage: View {
    @Environment(AppModel.self) private var app
    let markdown: String
    @State private var image: NSImage?
    @State private var failed = false

    private var target: String? {
        guard let open = markdown.range(of: "]("), let close = markdown.lastIndex(of: ")"), open.upperBound <= close else { return nil }
        return String(markdown[open.upperBound..<close]).trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        if let t = target, let fid = FileLink.fileID(fromURL: t) {
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(maxWidth: min(image.size.width, 720), maxHeight: 480, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .onTapGesture(count: 2) { app.openFile(fid) }
                        .help("Double-click to open")
                } else if failed {
                    Label("Image could not be loaded", systemImage: "photo.badge.exclamationmark")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small).frame(height: 40)
                }
            }
            .task(id: fid) { await load(fid) }
        } else if let t = target, t.hasPrefix("http://") || t.hasPrefix("https://"), let url = URL(string: t) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit().frame(maxHeight: 360).clipShape(RoundedRectangle(cornerRadius: 6))
                case .failure:
                    Label("Image could not be loaded", systemImage: "photo.badge.exclamationmark")
                        .font(.caption).foregroundStyle(.secondary)
                default:
                    ProgressView().controlSize(.small).frame(height: 40)
                }
            }
        } else {
            Label("Image", systemImage: "photo").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func load(_ id: String) async {
        failed = false
        guard let api = app.api else { failed = true; return }
        do {
            let data = try await FileCache.shared.data(id: id, api: api)
            if let img = NSImage(data: data) { image = img } else { failed = true }
        } catch {
            failed = true
        }
    }
}
