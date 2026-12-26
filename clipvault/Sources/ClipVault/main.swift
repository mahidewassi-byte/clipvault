import AppKit
import ClipVaultKit
import Combine
import LocalAuthentication
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var vault: Vault!
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var subscription: AnyCancellable?
    private var unlockedUntil = Date.distantPast
    private var authenticating = false

    private var requiresUnlock: Bool { UserDefaults.standard.object(forKey: "requireUnlock") as? Bool ?? true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Two copies running would count everything twice.
        if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            return NSApp.terminate(nil)
        }
        do {
            let url = URL.applicationSupportDirectory.appending(path: "ClipVault/history.db")
            let isNew = !FileManager.default.fileExists(atPath: url.path)
            vault = try Vault(store: Store(url: url, key: KeychainKey.load(mayCreate: isNew)))
        } catch {
            let alert = NSAlert()
            alert.messageText = "Clip Vault couldn't open your history"
            alert.informativeText = error.localizedDescription + "\n\nYour saved history hasn't been changed."
            NSApp.activate()
            alert.runModal()
            return NSApp.terminate(nil)
        }

        addEditMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let button = statusItem.button!
        button.toolTip = "Clip Vault"
        button.target = self
        button.action = #selector(toggle)

        popover.behavior = .transient
        popover.delegate = self
        subscription = vault.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.refreshIcon() }
        refreshIcon()

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(lock), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(lock), name: .init("com.apple.screenIsLocked"), object: nil)
        vault.start()
    }

    private func refreshIcon() {
        let healthy = vault.missedCount == 0 && vault.problem == nil
        statusItem.button?.image = NSImage(systemSymbolName: healthy ? "doc.on.clipboard" : "exclamationmark.triangle",
                                           accessibilityDescription: healthy ? "Clip Vault" : "Clip Vault needs attention")
        statusItem.button?.appearsDisabled = vault.paused
    }

    @objc private func toggle() {
        if popover.isShown { return popover.performClose(nil) }
        if !requiresUnlock || Date() < unlockedUntil { return show() }
        guard !authenticating else { return }
        authenticating = true
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "show your copied items") { success, error in
            // Without a Mac password there is nothing to check against.
            let noPassword = (error as? LAError)?.code == .passcodeNotSet
            Task { @MainActor in
                self.authenticating = false
                if success || noPassword { self.show() }
            }
        }
    }

    private func show() {
        guard let button = statusItem.button else { return }
        popover.contentViewController = NSHostingController(rootView: VaultView(vault: vault) { [weak self] in self?.lock() })
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    @objc private func lock() {
        popover.close()
        unlockedUntil = .distantPast
    }

    /// Stay unlocked briefly so reopening the window doesn't ask every time.
    func popoverWillClose(_ notification: Notification) { unlockedUntil = Date().addingTimeInterval(120) }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        vault.forgetDeleted()
    }

    /// Menu bar apps have no visible menu, but text fields need one for ⌘C, ⌘V and ⌘A.
    private func addEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem()
        item.submenu = edit
        let menu = NSMenu()
        menu.addItem(NSMenuItem())
        menu.addItem(item)
        NSApp.mainMenu = menu
    }
}

MainActor.assumeIsolated {
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { NSApplication.shared.run() }
}
