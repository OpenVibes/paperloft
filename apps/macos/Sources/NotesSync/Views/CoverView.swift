import AppKit
import SwiftUI
import NotesSyncCore

// MARK: - Model actions

/// What a cover belongs to.
enum CoverOwner: Hashable {
    case page(String), workspace(String)
}

extension AppModel {
    func setCover(_ id: String, _ cover: String?) {
        undoable("Change Cover", page: id) { store.setCover(id: id, cover) }
    }

    func setCover(_ owner: CoverOwner, _ cover: String?) {
        switch owner {
        case .page(let id): setCover(id, cover)
        case .workspace(let id): undoable("Change Cover", workspace: id) { store.updateWorkspace(id: id) { $0.cover = cover } }
        }
    }

    /// "Add cover": one of the geometric pictures, at random.
    func addCover(_ owner: CoverOwner) { setCover(owner, Cover(source: .preset(CoverPreset.random().name)).raw) }
    func addCover(_ id: String) { addCover(.page(id)) }

    /// "Upload" in the cover picker: pick one picture, upload it, make it the cover.
    func chooseCoverPicture(for owner: CoverOwner) {
        guard let api, isLoggedIn else { showToast("Sign in to a server to upload a cover."); return }
        let panel = NSOpenPanel()
        panel.title = "Choose a cover picture"
        panel.prompt = "Use as cover"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            fileJob = "Uploading cover…"
            defer { fileJob = nil }
            do {
                let f = try PreparedFile.load(url)
                let up = try await api.uploadFile(f.data, filename: f.filename, mimeType: f.mimeType)
                await FileCache.shared.store(f.data, id: up.id)
                setCover(owner, Cover(source: .file(up.id)).raw)
            } catch {
                showToast(Self.describe(error, verb: "upload \(url.lastPathComponent)"))
            }
        }
    }
}

// MARK: - Drawing

extension CoverPreset {
    var gradient: LinearGradient {
        let cs = colors.map { Color(rgb: $0) }
        return LinearGradient(colors: cs.count == 1 ? [cs[0], cs[0]] : cs, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255, opacity: 1)
    }
}

/// The artwork covers in the app's Resources (brand/covers while developing).
@MainActor
enum CoverArt {
    private static let memory: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 40
        return c
    }()

    private static let folder: URL? = {
        let fm = FileManager.default
        if let u = Bundle.main.resourceURL?.appendingPathComponent("Covers"), fm.fileExists(atPath: u.path) { return u }
        var dir = Bundle.main.bundleURL
        for _ in 0..<8 {
            let u = dir.appendingPathComponent("brand/covers")
            if fm.fileExists(atPath: u.path) { return u }
            dir.deleteLastPathComponent()
        }
        return nil
    }()

    static func image(_ preset: CoverPreset, thumbnail: Bool = false) -> NSImage? {
        guard preset.artwork != nil else { return nil }
        let file = preset.name + (thumbnail ? "-thumb" : "") + ".webp"
        if let hit = memory.object(forKey: file as NSString) { return hit }
        guard let folder, let img = NSImage(contentsOf: folder.appendingPathComponent(file)) else { return nil }
        memory.setObject(img, forKey: file as NSString)
        return img
    }
}

/// Pictures for covers: uploaded files through `FileCache`, web pictures through URLSession.
@MainActor
final class CoverImages {
    static let shared = CoverImages()
    private let memory = NSCache<NSString, NSImage>()

    func cached(_ key: String) -> NSImage? { memory.object(forKey: key as NSString) }

    func load(_ source: Cover.Source, api: APIClient?) async -> NSImage? {
        let key: String
        switch source {
        case .preset: return nil
        case .file(let id): key = id
        case .url(let u): key = u
        }
        if let img = cached(key) { return img }
        let data: Data?
        switch source {
        case .file(let id):
            if let local = await FileCache.shared.cachedData(id: id) {
                data = local
            } else if let api {
                data = try? await FileCache.shared.data(id: id, api: api)
            } else {
                data = nil
            }
        case .url(let u):
            guard let url = URL(string: u) else { return nil }
            data = try? await URLSession.shared.data(from: url).0
        case .preset:
            data = nil
        }
        guard let data, let img = NSImage(data: data) else { return nil }
        memory.setObject(img, forKey: key as NSString)
        return img
    }
}

/// The banner at the top of a page or a workspace: a preset fill or a picture cropped to the banner, with
/// Change / Reposition while the pointer is over the page's header, and the same in its right-click menu.
struct CoverBanner: View {
    @Environment(AppModel.self) private var app
    let owner: CoverOwner
    let cover: Cover
    var readOnly = false
    let hover: HeaderHover
    static let height: CGFloat = 248

    @State private var image: NSImage?
    @State private var failed = false
    @State private var showPicker = false
    @State private var repositioning = false
    @State private var draftY: Double = 50
    @State private var dragStartY: Double?

    private var shownY: Double { repositioning ? draftY : cover.y }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                fill(size: geo.size)
                if repositioning {
                    Text("Drag the picture to reposition")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(.black.opacity(0.55)))
                        .foregroundStyle(.white)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(repositioning ? dragGesture(size: geo.size) : nil)
            .overlay(alignment: .bottom) { controls }
        }
        .frame(height: Self.height)
        .background { PointerArea(recheck: showPicker) { hover.set(.cover, $0) } }
        .contextMenu {
            if !readOnly {
                Button("Change cover…") { showPicker = true }
                if canReposition { Button("Reposition") { startRepositioning() } }
                Divider()
                Button("Remove cover") { app.setCover(owner, nil) }
            }
        }
        .onAppear { openRequestedPicker() }
        .onChange(of: app.coverPickerFor) { openRequestedPicker() }
        .onChange(of: owner) { showPicker = false; repositioning = false }
        .task(id: cover.source) { await loadPicture() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cover")
    }

    @ViewBuilder
    private func fill(size: CGSize) -> some View {
        switch cover.source {
        case .preset:
            let preset = cover.preset ?? CoverPreset.named("gray")
            if let art = preset.artwork, let img = CoverArt.image(preset) {
                picture(img, size: size, y: art.focus)
            } else {
                Rectangle().fill(preset.gradient)
            }
        case .file, .url:
            if let image {
                picture(image, size: size, y: shownY)
            } else {
                Rectangle().fill(Color.primary.opacity(0.06))
                    .overlay {
                        if failed {
                            Label("Cover picture could not be loaded", systemImage: "photo.badge.exclamationmark")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
            }
        }
    }

    /// The picture cropped to the banner, with the part at `y` (0 = top, 100 = bottom) showing.
    private func picture(_ img: NSImage, size: CGSize, y: Double) -> some View {
        let h = pictureHeight(img, width: size.width, banner: size.height)
        return Image(nsImage: img)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .frame(width: max(size.width, size.height * aspect(img)), height: h)
            .offset(y: (h - size.height) * (0.5 - y / 100))
            .frame(width: size.width, height: size.height)
    }

    private func aspect(_ img: NSImage) -> CGFloat {
        img.size.width > 0 ? img.size.width / img.size.height : 1
    }

    private func pictureHeight(_ img: NSImage, width: CGFloat, banner: CGFloat) -> CGFloat {
        max(banner, width / aspect(img))
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                let start = dragStartY ?? draftY
                if dragStartY == nil { dragStartY = start }
                guard let image else { return }
                let travel = pictureHeight(image, width: size.width, banner: size.height) - size.height
                guard travel > 1 else { return }
                draftY = min(100, max(0, start - Double(v.translation.height / travel) * 100))
            }
            .onEnded { _ in dragStartY = nil }
    }

    private var canReposition: Bool { cover.isPicture && image != nil }

    private func startRepositioning() {
        draftY = cover.y
        repositioning = true
    }

    /// "Change cover…" in the sidebar's menu asks for this picker.
    private func openRequestedPicker() {
        guard app.coverPickerFor == owner else { return }
        app.coverPickerFor = nil
        // The page may have only just opened; a popover needs the banner to be in the window.
        DispatchQueue.main.async { showPicker = true }
    }

    @ViewBuilder
    private var controls: some View {
        if !readOnly {
            let shown = hover.visible || repositioning || showPicker
            HStack(spacing: 6) {
                Spacer()
                if repositioning {
                    CoverButton(title: "Save position") {
                        var c = cover
                        c.y = draftY
                        app.setCover(owner, c.raw)
                        repositioning = false
                    }
                    CoverButton(title: "Cancel") { repositioning = false }
                } else {
                    CoverButton(title: "Change cover") { showPicker = true }
                        .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                            CoverPicker(owner: owner, cover: cover) { showPicker = false }
                        }
                    if canReposition {
                        CoverButton(title: "Reposition") { startRepositioning() }
                    }
                }
            }
            .frame(maxWidth: Theme.editorMaxWidth)
            .padding(.horizontal, 48)
            .padding(.bottom, 12)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .animation(.easeOut(duration: 0.12), value: shown)
        }
    }

    private func loadPicture() async {
        failed = false
        guard cover.isPicture else { image = nil; return }
        let key: String? = {
            switch cover.source {
            case .file(let id): return id
            case .url(let u): return u
            case .preset: return nil
            }
        }()
        if let key, let hit = CoverImages.shared.cached(key) { image = hit; return }
        image = nil
        image = await CoverImages.shared.load(cover.source, api: app.api)
        failed = image == nil
    }
}

private struct CoverButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(.regularMaterial))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Picker

/// "Change cover": the built-in artwork, colours and gradients, a picture from disk, or a link.
struct CoverPicker: View {
    @Environment(AppModel.self) private var app
    let owner: CoverOwner
    let cover: Cover?
    let done: () -> Void

    enum Tab: String, CaseIterable { case gallery = "Gallery", upload = "Upload", link = "Link" }
    @State private var tab: Tab = .gallery
    @State private var link = ""
    @State private var linkError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                Spacer()
                if cover != nil {
                    Button("Remove") { app.setCover(owner, nil); done() }.controlSize(.small)
                }
            }
            switch tab {
            case .gallery: gallery
            case .upload: upload
            case .link: linkTab
            }
        }
        .padding(14)
        .frame(width: 440)
    }

    private var current: String? { cover?.preset?.name }

    private var gallery: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(CoverPreset.Section.allCases, id: \.self) { s in
                    section(s.rawValue, CoverPreset.artwork(s), columns: 3)
                }
                section("Colours", CoverPreset.solids)
                section("Gradients", CoverPreset.gradients)
            }
            .padding(.bottom, 2)
        }
        .frame(height: 440)
        .scrollIndicators(.never)
    }

    private func section(_ title: String, _ presets: [CoverPreset], columns: Int = 4) -> some View {
        let w = (408 - CGFloat(columns - 1) * 8) / CGFloat(columns), h: CGFloat = columns == 3 ? 70 : 52
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: 8), count: columns), alignment: .leading, spacing: 8) {
                ForEach(presets) { p in
                    Button {
                        app.setCover(owner, Cover(source: .preset(p.name)).raw)
                        done()
                    } label: {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(p.gradient)
                            .frame(width: w, height: h)
                            .overlay {
                                if let img = CoverArt.image(p, thumbnail: true) {
                                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                                        .frame(width: w, height: h)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                            }
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(
                                current == p.name ? Theme.accent : Color.primary.opacity(0.08),
                                lineWidth: current == p.name ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .help(p.label)
                    .accessibilityLabel("\(p.label) cover")
                }
            }
        }
    }

    private var upload: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                done()
                app.chooseCoverPicture(for: owner)
            } label: {
                Label("Choose a picture…", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            Text("Wide pictures work best, at least 1500 pixels across. You can drag it into place afterwards with Reposition.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var linkTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Paste an image link…", text: $link)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(useLink)
                Button("Use link", action: useLink).disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let linkError {
                Text(linkError).font(.caption).foregroundStyle(.red)
            } else {
                Text("Works with any picture on the web.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func useLink() {
        let t = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = Cover(t), case .url = c.source, URL(string: t)?.host != nil else {
            linkError = "That is not an http(s) link."
            return
        }
        app.setCover(owner, c.raw)
        done()
    }
}
