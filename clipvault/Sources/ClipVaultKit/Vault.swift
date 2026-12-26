import AppKit
import Combine

/// Watches the clipboard, counts every copy and saves what was copied.
@MainActor
public final class Vault: ObservableObject {
    @Published public private(set) var clips: [Clip] = []
    @Published public private(set) var days: [String: Int] = [:]
    @Published public private(set) var today = Vault.dayString(Date())
    @Published public private(set) var lastDeleted: Clip?
    @Published public var paused = false
    @Published public var problem: String?
    /// Copies that were counted but couldn't be read. Stays until the user dismisses it.
    @Published public var missedCount = 0
    /// True when the user has chosen to always allow clipboard reads. Reads often work without it,
    /// so this only matters once one has failed.
    @Published public private(set) var canRead = true

    public var todayCount: Int { days[today] ?? 0 }
    public var totalCount: Int { days.values.reduce(0, +) }

    private let store: Store
    private let pasteboard: NSPasteboard
    private var lastChange: Int
    private let checkAccess: () -> Bool
    /// The app behind a copy that couldn't be read yet, while it's still on the clipboard.
    private var unread: (app: String?, triesLeft: Int)?
    private var deletedContent: ClipContent?
    private var timer: Timer?
    private let thumbnails = NSCache<NSString, NSImage>()

    /// Markers that password managers and similar apps put on private or temporary copies.
    private static let privateMarkers: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword",
    ]
    private static let keptTypes: [NSPasteboard.PasteboardType] = [.string, .rtf, .html, .fileURL, .URL, .png]

    /// macOS asks before each clipboard read unless the user chose to always allow it.
    public static func generalClipboardAllowed() -> Bool {
        guard #available(macOS 15.4, *) else { return true }
        return NSPasteboard.general.accessBehavior == .alwaysAllow
    }

    public init(store: Store, pasteboard: NSPasteboard = .general,
                checkAccess: @escaping () -> Bool = Vault.generalClipboardAllowed) throws {
        self.checkAccess = checkAccess
        canRead = checkAccess()
        self.store = store
        self.pasteboard = pasteboard
        lastChange = pasteboard.changeCount
        clips = try store.loadClips().sorted { $0.lastCopied > $1.lastCopied }
        days = try store.loadDays()
    }

    public func start() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func poll() {
        let day = Self.dayString(Date())
        if day != today { today = day }
        let allowed = checkAccess()
        if allowed != canRead { canRead = allowed }
        let change = pasteboard.changeCount
        guard change != lastChange else { return retryUnread() }
        lastChange = change
        unread = nil
        guard !paused else { return }

        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        guard !types.isEmpty else { return } // The clipboard was only cleared.
        do {
            try store.countCopy(on: day)
            days[day, default: 0] += 1
            guard types.isDisjoint(with: Self.privateMarkers) else { return }
            let app = NSWorkspace.shared.frontmostApplication?.localizedName
            let content = readContent()
            if content.isEmpty {
                missedCount += 1
                unread = (app, 20)
            } else {
                try save(content, from: app)
            }
        } catch {
            problem = "A copy wasn't saved. \(error.localizedDescription)"
        }
    }

    /// Tries again once reading is allowed. Waiting for that avoids repeated permission prompts.
    private func retryUnread() {
        guard let waiting = unread, canRead, !paused else { return }
        let content = readContent()
        guard !content.isEmpty else {
            unread = waiting.triesLeft > 1 ? (waiting.app, waiting.triesLeft - 1) : nil
            return
        }
        unread = nil
        do {
            try save(content, from: waiting.app)
            missedCount = max(0, missedCount - 1)
        } catch {
            problem = "A copy wasn't saved. \(error.localizedDescription)"
        }
    }

    // MARK: - Capture

    private func readContent() -> ClipContent {
        (pasteboard.pasteboardItems ?? []).compactMap { item in
            var data: [String: Data] = [:]
            for type in Self.keptTypes where item.types.contains(type) { data[type.rawValue] = item.data(forType: type) }
            // TIFFs are uncompressed; keep the same pixels as PNG.
            if data[NSPasteboard.PasteboardType.png.rawValue] == nil, let tiff = item.data(forType: .tiff) {
                if let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    data[NSPasteboard.PasteboardType.png.rawValue] = png
                } else {
                    data[NSPasteboard.PasteboardType.tiff.rawValue] = tiff
                }
            }
            if data.isEmpty { // An app-specific format: keep it whole.
                for type in item.types { data[type.rawValue] = item.data(forType: type) }
            }
            return data.isEmpty ? nil : data
        }
    }

    private func save(_ content: ClipContent, from app: String?) throws {
        func values(_ type: NSPasteboard.PasteboardType) -> [Data] { content.compactMap { $0[type.rawValue] } }
        let files = values(.fileURL).compactMap { URL(dataRepresentation: $0, relativeTo: nil)?.path }
        let text = values(.string).map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
        let images = values(.png) + values(.tiff)

        let kind: ClipKind
        let label: String
        let identity: Data
        if !files.isEmpty {
            (kind, label) = (.file, files.joined(separator: "\n"))
            identity = Data(label.utf8)
        } else if !text.isEmpty {
            (kind, label) = (.text, text)
            identity = Data(text.utf8)
        } else if let image = images.first {
            let size = NSBitmapImageRep(data: image).map { " \($0.pixelsWide) × \($0.pixelsHigh)" } ?? ""
            (kind, label) = (.image, "Image" + size)
            identity = images.reduce(Data(), +)
        } else {
            (kind, label) = (.other, content[0].keys.sorted().first ?? "Unknown item")
            identity = content.flatMap { item in item.keys.sorted().map { Data($0.utf8) + item[$0]! } }.reduce(Data(), +)
        }

        let id = store.identifier(for: Data(kind.rawValue.utf8) + [0] + identity)
        let now = Date()
        if let index = clips.firstIndex(where: { $0.id == id }) {
            var clip = clips[index]
            clip.copyCount += 1
            clip.lastCopied = now
            clip.sourceApp = app ?? clip.sourceApp
            try store.insert(clip, content: content) // Keep the newest formatting.
            clips.remove(at: index)
            clips.insert(clip, at: 0)
        } else {
            let clip = Clip(id: id, kind: kind, text: label, copyCount: 1, firstCopied: now,
                            lastCopied: now, pinned: false, sourceApp: app)
            try store.insert(clip, content: content)
            clips.insert(clip, at: 0)
        }
    }

    // MARK: - Actions

    /// Puts a saved item back on the clipboard. This isn't counted as a new copy.
    @discardableResult
    public func restore(_ clip: Clip) -> Bool {
        do {
            guard let content = try store.content(of: clip.id) else { throw VaultError("The item is missing.") }
            let items = content.map { data in
                let item = NSPasteboardItem()
                for (type, value) in data { item.setData(value, forType: .init(type)) }
                return item
            }
            poll() // Capture anything copied since the last check before replacing it.
            pasteboard.clearContents()
            let written = pasteboard.writeObjects(items)
            lastChange = pasteboard.changeCount
            return written
        } catch {
            problem = "Couldn't copy that item. \(error.localizedDescription)"
            return false
        }
    }

    public func togglePin(_ clip: Clip) {
        guard let index = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        var changed = clips[index]
        changed.pinned.toggle()
        attempt { try store.update(changed); clips[index] = changed }
    }

    public func delete(_ clip: Clip) {
        attempt {
            let content = try store.content(of: clip.id)
            try store.delete(id: clip.id)
            clips.removeAll { $0.id == clip.id }
            (lastDeleted, deletedContent) = (clip, content)
        }
    }

    public func undoDelete() {
        guard let clip = lastDeleted, let content = deletedContent else { return }
        attempt {
            if !clips.contains(where: { $0.id == clip.id }) {
                try store.insert(clip, content: content)
                clips.append(clip)
                clips.sort { $0.lastCopied > $1.lastCopied }
            }
            forgetDeleted()
        }
    }

    public func forgetDeleted() { (lastDeleted, deletedContent) = (nil, nil) }

    public func thumbnail(for clip: Clip) -> NSImage? {
        if let cached = thumbnails.object(forKey: clip.id as NSString) { return cached }
        guard clip.kind == .image, let item = try? store.content(of: clip.id)?.first,
              let data = item[NSPasteboard.PasteboardType.png.rawValue] ?? item[NSPasteboard.PasteboardType.tiff.rawValue],
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160,
              ] as CFDictionary) else { return nil }
        let thumbnail = NSImage(cgImage: image, size: .zero)
        thumbnails.setObject(thumbnail, forKey: clip.id as NSString)
        return thumbnail
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
    }

    static func dayString(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
}
