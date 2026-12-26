// Checks the vault against a private pasteboard and a temporary database,
// so running it never touches your real clipboard or history.
// Usage: swift run Checks [preview.png]
import AppKit
import ClipVaultKit
import CryptoKit
import SwiftUI

@MainActor var failures = 0
@MainActor var allowed = true
@MainActor func check(_ name: String, _ passed: Bool) {
    print(passed ? "ok    \(name)" : "FAIL  \(name)")
    if !passed { failures += 1 }
}

@MainActor func run() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "clipvault-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "history.db")
    let key = SymmetricKey(size: .bits256)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    func copy(_ text: String) { board.clearContents(); board.setString(text, forType: .string) }

    copy("before launch")
    var vault = try Vault(store: Store(url: url, key: key), pasteboard: board, checkAccess: { allowed })
    vault.poll()
    check("ignores what was there before launch", vault.totalCount == 0)

    copy("alpha-secret-text"); vault.poll(); vault.poll()
    copy("beta"); vault.poll()
    copy("alpha-secret-text"); vault.poll()
    check("counts every copy", vault.totalCount == 3 && vault.todayCount == 3)
    check("groups repeats", vault.clips.map(\.text) == ["alpha-secret-text", "beta"] && vault.clips[0].copyCount == 2)

    board.clearContents()
    let rich = NSPasteboardItem()
    rich.setString("styled", forType: .string)
    rich.setData(Data("{\\rtf1 styled}".utf8), forType: .rtf)
    board.writeObjects([rich]); vault.poll()
    copy("other"); vault.poll()
    let before = vault.totalCount
    vault.restore(vault.clips.first { $0.text == "styled" }!); vault.poll()
    check("restores with formatting", board.string(forType: .string) == "styled" && board.data(forType: .rtf) != nil)
    check("restoring isn't counted", vault.totalCount == before)

    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    for x in 0..<40 { for y in 0..<30 { bitmap.setColor(NSColor(red: CGFloat(x) / 40, green: 0.5, blue: 0.7, alpha: 1), atX: x, y: y) } }
    board.clearContents(); board.setData(bitmap.tiffRepresentation!, forType: .tiff); vault.poll()
    check("saves images", vault.clips[0].text == "Image 40 × 30" && vault.thumbnail(for: vault.clips[0]) != nil)

    let files = [URL(filePath: "/tmp/Budget 2027.pdf"), URL(filePath: "/tmp/notes.txt")]
    board.clearContents(); board.writeObjects(files as [NSURL]); vault.poll()
    check("saves multiple files", vault.clips[0].kind == .file && vault.clips[0].text.split(separator: "\n").count == 2)
    copy("x"); vault.poll()
    vault.restore(vault.clips[1])
    check("restores multiple files", (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.count == 2)

    let count = vault.clips.count, total = vault.totalCount
    board.clearContents()
    board.setString("hunter2-password", forType: .string)
    board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")); vault.poll()
    check("counts but never stores passwords", vault.clips.count == count && vault.totalCount == total + 1)

    vault.paused = true
    copy("while paused"); vault.poll()
    vault.paused = false; vault.poll()
    check("pause skips copies", vault.totalCount == total + 1 && vault.clips.count == count)

    // Announcing a type without data looks like a read that macOS blocks.
    allowed = false
    board.declareTypes([.string], owner: nil); vault.poll(); vault.poll()
    check("reports a blocked copy", vault.missedCount == 1 && !vault.canRead && vault.clips.count == count)
    copy("x"); vault.poll()
    check("a later save doesn't hide it", vault.missedCount == 1)
    vault.missedCount = 0
    board.declareTypes([.string], owner: nil); vault.poll()
    board.setString("recovered", forType: .string) // Same copy: the change count stays put.
    vault.poll()
    check("doesn't retry while blocked", vault.missedCount == 1 && vault.clips.count == count)
    allowed = true; vault.poll()
    check("recovers the copy once allowed", vault.canRead && vault.missedCount == 0 && vault.clips[0].text == "recovered")
    vault.delete(vault.clips[0]); vault.forgetDeleted()
    vault.missedCount = 0

    let victim = vault.clips[2]
    vault.delete(victim)
    check("deletes", !vault.clips.contains(victim))
    vault.undoDelete()
    check("undoes delete", vault.clips[2] == victim)
    vault.togglePin(victim)

    for n in 0..<2000 { copy("bulk \(n)"); vault.poll() }
    check("keeps everything", vault.clips.count == count + 2000 && vault.problem == nil)

    let saved = vault.clips, savedTotal = vault.totalCount
    vault = try Vault(store: Store(url: url, key: key), pasteboard: board, checkAccess: { allowed })
    check("survives restart", vault.clips == saved && vault.totalCount == savedTotal)

    let raw = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .reduce(Data()) { try $0 + Data(contentsOf: $1) }
    check("nothing readable on disk", raw.range(of: Data("alpha-secret".utf8)) == nil && raw.range(of: Data("bulk 1".utf8)) == nil)
    let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    check("file is private to this user", mode == 0o600)
    check("wrong key can't open it", (try? Vault(store: Store(url: url, key: .init(size: .bits256)), pasteboard: board, checkAccess: { allowed })) == nil)

    if CommandLine.arguments.count > 1 { try preview(to: CommandLine.arguments[1], folder: folder, board: board) }
}

/// Draws the window with sample data.
@MainActor func preview(to path: String, folder: URL, board: NSPasteboard) throws {
    let vault = try Vault(store: Store(url: folder.appending(path: "preview.db"), key: .init(size: .bits256)), pasteboard: board, checkAccess: { allowed })
    func copy(_ text: String, times: Int) { for _ in 0..<times { board.clearContents(); board.setString(text, forType: .string); vault.poll() } }
    copy("Meeting moved to Thursday at 3pm, same room as last week. Please bring the printed drafts and your notes.", times: 1)
    copy("git status", times: 7)
    let image = NSImage(size: .init(width: 120, height: 80), flipped: false) { NSColor.systemTeal.setFill(); $0.fill(); return true }
    board.clearContents(); board.setData(image.tiffRepresentation!, forType: .tiff); vault.poll()
    board.clearContents(); board.writeObjects([NSURL(fileURLWithPath: "/tmp/Budget 2027.pdf")]); vault.poll()
    copy("https://example.com/invoice", times: 3)
    vault.togglePin(vault.clips[0])
    let host = NSHostingView(rootView: VaultView(vault: vault, onLock: {}).background(Color(nsColor: .windowBackgroundColor)))
    host.frame = .init(x: 0, y: 0, width: 380, height: 540)
    let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: path))
}

try MainActor.assumeIsolated {
    _ = NSApplication.shared
    try run()
    print(failures == 0 ? "All checks passed" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
