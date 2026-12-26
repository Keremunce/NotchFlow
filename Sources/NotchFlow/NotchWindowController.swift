import AppKit
import Combine
import NotchFlowCore
import SwiftUI

enum ScreenTargetMode: String, CaseIterable {
    case notchedPreferred = "Dahili Çentikli Ekran (Önerilen)"
    case activeMouseScreen = "Farenin Olduğu Ekran"
    case externalIfAvailable = "Harici Monitör (Varsa)"
}

enum IslandTab: String, CaseIterable {
    case media = "Müzik"
    case focus = "Odak"
    case audio = "Ses"
}

/// Manages the floating NotchPanel lifecycle, hover/click hit-testing, and display switching.
@MainActor
final class NotchWindowController: ObservableObject {
    @Published var isExpanded: Bool = false
    @Published var isPinned: Bool = false
    @Published var activeTab: IslandTab = .media
    @Published var isEditingText: Bool = false
    @Published private(set) var metrics: NotchMetrics
    @Published var screenMode: ScreenTargetMode {
        didSet {
            UserDefaults.standard.set(screenMode.rawValue, forKey: screenModeKey)
            updateScreenGeometry()
        }
    }

    let mediaController: MediaController
    let focusStore: FocusStore
    let audioMixerController: AudioMixerController

    private let panel: NotchPanel
    private var hostingView: NSHostingView<NotchRootView>!
    private let screenModeKey = "notchflow.screen.mode.v1"

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?

    private var hoverOpenWorkItem: DispatchWorkItem?
    private var hoverCloseWorkItem: DispatchWorkItem?
    private var completionAutoCollapseWorkItem: DispatchWorkItem?

    init(
        mediaController: MediaController,
        focusStore: FocusStore,
        audioMixerController: AudioMixerController
    ) {
        self.mediaController = mediaController
        self.focusStore = focusStore
        self.audioMixerController = audioMixerController

        let savedModeRaw = UserDefaults.standard.string(forKey: screenModeKey) ?? ""
        let initialMode = ScreenTargetMode(rawValue: savedModeRaw) ?? .notchedPreferred
        self.screenMode = initialMode

        let initialScreen = Self.pickScreen(mode: initialMode)
        let initialMetrics = Self.computeMetrics(for: initialScreen)
        self.metrics = initialMetrics
        self.panel = NotchPanel(contentRect: initialMetrics.panelFrame)

        self.hostingView = NSHostingView(
            rootView: NotchRootView(
                windowController: self,
                mediaController: mediaController,
                focusStore: focusStore,
                audioMixerController: audioMixerController
            )
        )

        panel.contentView = hostingView
        panel.setFrame(initialMetrics.panelFrame, display: true)
        panel.orderFrontRegardless()

        installMouseMonitors()

        focusStore.onPhaseTransition = { [weak self] _ in
            self?.notifyFocusTransition()
        }
    }

    deinit {
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
    }

    // MARK: - Expansion Controls

    func expand(pinned: Bool = false) {
        cancelTimers()
        if pinned { isPinned = true }
        panel.allowKeyFocus = true
        panel.ignoresMouseEvents = false
        guard !isExpanded else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
            isExpanded = true
        }
    }

    func collapse() {
        cancelTimers()
        isPinned = false
        isEditingText = false
        panel.allowKeyFocus = false
        panel.resignKey()
        panel.ignoresMouseEvents = true
        guard isExpanded else { return }
        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
            isExpanded = false
        }
    }

    func toggleFromHotKeyOrMenu() {
        if isExpanded {
            collapse()
        } else {
            expand(pinned: true)
        }
    }

    /// Silent, non-intrusive transition notification: if the island is already expanded,
    /// switch to the Focus tab so the active phase is visible; otherwise keep it compact
    /// and let the notch shake + subtle phase pill notify quietly without stealing space.
    func notifyFocusTransition() {
        if isExpanded {
            activeTab = .focus
        }
    }

    func updateScreenGeometry() {
        let targetScreen = Self.pickScreen(mode: screenMode)
        let newMetrics = Self.computeMetrics(for: targetScreen)
        metrics = newMetrics
        panel.setFrame(newMetrics.panelFrame, display: true)
    }

    // MARK: - Mouse Hover & Click Tracking

    private func installMouseMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor in
                self?.handleMouseMoved(at: NSEvent.mouseLocation)
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            Task { @MainActor in
                self?.handleMouseMoved(at: NSEvent.mouseLocation)
            }
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.handleLeftClick(at: NSEvent.mouseLocation, isLocal: false)
            }
        }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            Task { @MainActor in
                self?.handleLeftClick(at: NSEvent.mouseLocation, isLocal: true)
            }
            return event
        }
    }

    private func handleMouseMoved(at screenPoint: NSPoint) {
        if screenMode == .activeMouseScreen {
            let currentScreen = Self.pickScreen(mode: .activeMouseScreen)
            if currentScreen.frame != metrics.screenFrame {
                updateScreenGeometry()
            }
        }

        if !isExpanded {
            if metrics.notchTriggerRect.contains(screenPoint) {
                scheduleHoverOpen()
            } else {
                hoverOpenWorkItem?.cancel()
                hoverOpenWorkItem = nil
            }
        } else {
            if metrics.expandedHitRect.contains(screenPoint) || isPinned || isEditingText {
                hoverCloseWorkItem?.cancel()
                hoverCloseWorkItem = nil
            } else {
                scheduleHoverClose()
            }
        }
    }

    private func handleLeftClick(at screenPoint: NSPoint, isLocal: Bool) {
        if !isExpanded {
            if metrics.notchTriggerRect.contains(screenPoint) {
                expand(pinned: true)
            }
        } else {
            if !metrics.expandedHitRect.contains(screenPoint) && !isLocal {
                collapse()
            }
        }
    }

    private func scheduleHoverOpen() {
        guard hoverOpenWorkItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hoverOpenWorkItem = nil
            if self.metrics.notchTriggerRect.contains(NSEvent.mouseLocation) {
                self.expand(pinned: false)
            }
        }
        hoverOpenWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: item)
    }

    private func scheduleHoverClose() {
        guard hoverCloseWorkItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hoverCloseWorkItem = nil
            guard !self.isPinned, !self.isEditingText else { return }
            if !self.metrics.expandedHitRect.contains(NSEvent.mouseLocation) {
                self.collapse()
            }
        }
        hoverCloseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func cancelTimers() {
        hoverOpenWorkItem?.cancel()
        hoverOpenWorkItem = nil
        hoverCloseWorkItem?.cancel()
        hoverCloseWorkItem = nil
        completionAutoCollapseWorkItem?.cancel()
        completionAutoCollapseWorkItem = nil
    }

    // MARK: - Screen Selection

    private static func pickScreen(mode: ScreenTargetMode) -> NSScreen {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return NSScreen.main! }

        switch mode {
        case .notchedPreferred:
            return screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? screens[0]
        case .activeMouseScreen:
            let loc = NSEvent.mouseLocation
            return screens.first(where: { $0.frame.contains(loc) })
                ?? screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.main
                ?? screens[0]
        case .externalIfAvailable:
            return screens.first(where: { $0.safeAreaInsets.top == 0 })
                ?? screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.main
                ?? screens[0]
        }
    }

    private static func computeMetrics(for screen: NSScreen) -> NotchMetrics {
        NotchMetrics(
            screenFrame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea,
            auxiliaryTopRightArea: screen.auxiliaryTopRightArea
        )
    }
}
