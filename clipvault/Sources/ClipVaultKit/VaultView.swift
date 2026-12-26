import ServiceManagement
import SwiftUI

public struct VaultView: View {
    @ObservedObject var vault: Vault
    let onLock: () -> Void
    @AppStorage("requireUnlock") private var requireUnlock = true
    @ViewState private var search = ""
    @ViewState private var order = Order.recent
    @ViewState private var copiedID: String?
    @ViewState private var opensAtLogin = SMAppService.mainApp.status == .enabled

    enum Order: String, CaseIterable { case recent = "Recent", most = "Most copied", pinned = "Pinned" }

    public init(vault: Vault, onLock: @escaping () -> Void) {
        self.vault = vault
        self.onLock = onLock
    }

    private var visible: [Clip] {
        let found = search.isEmpty ? vault.clips : vault.clips.filter {
            $0.text.localizedCaseInsensitiveContains(search) || ($0.sourceApp ?? "").localizedCaseInsensitiveContains(search)
        }
        switch order {
        case .recent: return found
        case .most: return found.sorted { ($0.copyCount, $0.lastCopied) > ($1.copyCount, $1.lastCopied) }
        case .pinned: return found.filter(\.pinned)
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            header.padding(14)
            if vault.missedCount > 0, !vault.canRead {
                notice("macOS may be blocking copies. Turn on Clip Vault under Privacy & Security, Paste from Other Apps.",
                       button: "Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")!)
                }
            }
            if vault.missedCount > 0 {
                notice(vault.missedCount == 1 ? "1 copy couldn't be saved." : "\(vault.missedCount) copies couldn't be saved.",
                       button: "Dismiss") { vault.missedCount = 0 }
            }
            if let problem = vault.problem { notice(problem, button: "Dismiss") { vault.problem = nil } }
            if vault.paused { notice("Paused. New copies aren't being saved.", button: "Resume") { vault.paused = false } }
            Divider()
            list
            Divider()
            if vault.lastDeleted != nil { notice("Item deleted.", button: "Undo") { vault.undoDelete() } }
            footer.padding(.horizontal, 14).padding(.vertical, 9)
        }
        .frame(width: 380, height: 540)
    }

    private var header: some View {
        VStack(spacing: 12) {
            TextField("Search your copies", text: $search).textFieldStyle(.roundedBorder)
            Picker("Show", selection: $order) {
                ForEach(Order.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented).labelsHidden()
        }
    }

    @ViewBuilder private var list: some View {
        let clips = visible
        if clips.isEmpty {
            VStack(spacing: 5) {
                Text(emptyTitle).font(.headline)
                Text(emptyDetail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(clips) { clip in
                        ClipRow(clip: clip, thumbnail: vault.thumbnail(for: clip), justCopied: copiedID == clip.id,
                                copy: { copy(clip) }, pin: { vault.togglePin(clip) }, delete: { vault.delete(clip) })
                    }
                }
                .padding(6)
            }
        }
    }

    private var emptyTitle: String {
        if !search.isEmpty { return "No matches" }
        return order == .pinned ? "Nothing pinned" : "Nothing copied yet"
    }

    private var emptyDetail: String {
        if !search.isEmpty { return "Try a different word or app name." }
        return order == .pinned ? "Use the pin on an item to keep it here." : "Press ⌘C in any app and it will appear here."
    }

    private var footer: some View {
        HStack {
            Label("Encrypted on this Mac", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
            Spacer()
            if requireUnlock { Button("Lock", action: onLock).controlSize(.small) }
            Menu {
                Toggle("Pause saving", isOn: $vault.paused)
                Toggle("Require Touch ID or password", isOn: $requireUnlock)
                Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin))
                Divider()
                Button("Quit Clip Vault") { NSApp.terminate(nil) }
            } label: { Image(systemName: "gearshape") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Settings")
        }
    }

    private func notice(_ message: String, button: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(button, action: action).controlSize(.small)
        }
        .padding(.horizontal, 14).padding(.vertical, 7).background(.quaternary)
    }

    private func copy(_ clip: Clip) {
        guard vault.restore(clip) else { return }
        copiedID = clip.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedID == clip.id { copiedID = nil }
        }
    }

    private func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            vault.problem = "Couldn't change the login setting. \(error.localizedDescription)"
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct ClipRow: View {
    let clip: Clip
    let thumbnail: NSImage?
    let justCopied: Bool
    let copy: () -> Void
    let pin: () -> Void
    let delete: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: copy) {
                HStack(spacing: 10) {
                    icon.frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preview).lineLimit(2).truncationMode(.tail)
                        detail.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Copy this item again")

            if hovering || clip.pinned {
                Button(action: pin) { Image(systemName: clip.pinned ? "pin.fill" : "pin") }
                    .buttonStyle(.borderless).help(clip.pinned ? "Unpin" : "Pin")
                    .accessibilityLabel(clip.pinned ? "Unpin" : "Pin")
            }
            if hovering {
                Button(action: delete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Delete").accessibilityLabel("Delete")
            }
            Text("\(clip.copyCount)×").font(.callout.weight(.medium)).monospacedDigit()
                .foregroundStyle(clip.copyCount > 1 ? Color.accentColor : .secondary)
                .help("Times copied")
        }
        .padding(8)
        .background(hovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7))
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Copy", action: copy)
            Button(clip.pinned ? "Unpin" : "Pin", action: pin)
            Button("Delete", role: .destructive, action: delete)
        }
    }

    private var detail: Text {
        if justCopied { return Text("Copied to clipboard") }
        let time = Text(clip.lastCopied, format: .relative(presentation: .named))
        return clip.sourceApp.map { Text("\($0), \(time)") } ?? time
    }

    private var preview: String {
        if clip.kind == .file {
            return clip.text.split(separator: "\n").map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        }
        let trimmed = clip.text.prefix(400).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Blank text" : trimmed
    }

    @ViewBuilder private var icon: some View {
        if let thumbnail {
            Image(nsImage: thumbnail).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            let names: [ClipKind: String] = [.text: "text.alignleft", .image: "photo", .file: "doc", .other: "square.dashed"]
            Image(systemName: names[clip.kind]!).font(.system(size: 16)).foregroundStyle(.secondary)
        }
    }
}

/// `@State` is a macro in current SDKs and its plugin ships only with full Xcode.
/// Naming the property wrapper directly lets the Command Line Tools build this too.
private typealias ViewState = SwiftUI.State
