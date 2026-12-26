import AppKit
import Combine
import Foundation

/// AppDelegate wiring the menu bar companion item, global hotkey (⌥⌘N),
/// display parameter observer, and core controllers.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var mediaController: MediaController!
    private var focusStore: FocusStore!
    private var audioMixerController: AudioMixerController!
    private var windowController: NotchWindowController!
    private var hotKeyManager: GlobalHotKeyManager!
    private var statusItem: NSStatusItem!
    private var screenObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        mediaController = MediaController()
        focusStore = FocusStore()
        audioMixerController = AudioMixerController()
        windowController = NotchWindowController(
            mediaController: mediaController,
            focusStore: focusStore,
            audioMixerController: audioMixerController
        )

        hotKeyManager = GlobalHotKeyManager { [weak self] in
            self?.windowController.toggleFromHotKeyOrMenu()
        }

        setupStatusBarMenu()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.windowController.updateScreenGeometry()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        audioMixerController?.stopAllTaps()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    // MARK: - Menu Bar Companion

    private func setupStatusBarMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "NotchFlow")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let toggleTitle = windowController.isExpanded ? "Adacığı Kapat (⌥⌘N)" : "Adacığı Aç (⌥⌘N)"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleIsland), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let refreshItem = NSMenuItem(title: "Müzik Durumunu Yenile", action: #selector(refreshMedia), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(refreshItem)

        menu.addItem(.separator())

        let screenMenuItem = NSMenuItem(title: "Hedef Ekran", action: nil, keyEquivalent: "")
        let screenSubmenu = NSMenu()
        for mode in ScreenTargetMode.allCases {
            let item = NSMenuItem(title: mode.rawValue, action: #selector(selectScreenMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (windowController.screenMode == mode) ? .on : .off
            screenSubmenu.addItem(item)
        }
        screenMenuItem.submenu = screenSubmenu
        menu.addItem(screenMenuItem)

        menu.addItem(.separator())

        let restartItem = NSMenuItem(title: "NotchFlow'u Yeniden Başlat", action: #selector(restartApp), keyEquivalent: "")
        restartItem.target = self
        menu.addItem(restartItem)

        let quitItem = NSMenuItem(title: "NotchFlow'dan Çık", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func toggleIsland() {
        windowController.toggleFromHotKeyOrMenu()
    }

    @objc private func refreshMedia() {
        Task { @MainActor in
            await mediaController.refreshNowPlaying()
        }
    }

    @objc private func selectScreenMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = ScreenTargetMode(rawValue: raw) else { return }
        windowController.screenMode = mode
    }

    @objc private func restartApp() {
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launcher.arguments = ["-n", Bundle.main.bundleURL.path]
        do {
            try launcher.run()
            NSApp.terminate(nil)
        } catch {
            NSLog("NotchFlow yeniden başlatılamadı: %@", error.localizedDescription)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
