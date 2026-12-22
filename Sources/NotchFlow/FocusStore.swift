import AppKit
import Combine
import Foundation
import NotchFlowCore

enum FocusTransitionBanner: Equatable {
    case breakStarted
    case breakFinished
}

/// Persistent @MainActor store for BRAC / Pomodoro focus sessions and proportional breaks.
@MainActor
final class FocusStore: ObservableObject {
    @Published private(set) var focus: NotchFlowCore.FocusState
    @Published private(set) var now: Date = Date()
    @Published var justFinishedCycle: Bool = false
    @Published private(set) var transitionBanner: FocusTransitionBanner?
    @Published private(set) var transitionShakeTrigger: Int = 0

    var onPhaseTransition: ((FocusCompletionEvent) -> Void)?

    private let defaults = UserDefaults.standard
    private let focusStorageKey = "notchflow.focus.state.v1"
    private var tickTimer: Timer?
    private var transitionBannerWorkItem: DispatchWorkItem?

    init() {
        if let data = defaults.data(forKey: focusStorageKey),
           let decoded = try? JSONDecoder().decode(NotchFlowCore.FocusState.self, from: data) {
            self.focus = decoded
        } else {
            self.focus = NotchFlowCore.FocusState(preset: .ninety, goalText: "")
        }

        syncTimer()
    }

    // MARK: - Focus Controls

    var isOnBreak: Bool {
        focus.phase == .onBreak
    }

    var remainingSeconds: TimeInterval {
        focus.remainingSeconds(at: now)
    }

    var formattedRemaining: String {
        focus.formattedRemaining(at: now)
    }

    var formattedRemainingMinutes: String {
        focus.formattedRemainingMinutes(at: now)
    }

    var focusProgress: Double {
        focus.progress(at: now)
    }

    func selectPreset(_ preset: FocusPreset) {
        dismissTransitionBanner()
        justFinishedCycle = false
        focus.selectPreset(preset)
        now = Date()
        saveFocus()
        syncTimer()
    }

    func updateGoalText(_ text: String) {
        focus.goalText = text
        saveFocus()
    }

    func toggleFocusRunning() {
        dismissTransitionBanner()
        justFinishedCycle = false
        if focus.isRunning {
            focus.pause(now: Date())
        } else {
            focus.startOrResume(now: Date())
        }
        now = Date()
        saveFocus()
        syncTimer()
    }

    func resetFocus() {
        dismissTransitionBanner()
        justFinishedCycle = false
        focus.reset()
        now = Date()
        saveFocus()
        syncTimer()
    }

    // MARK: - Tick & Persistence

    private func syncTimer() {
        if focus.isRunning {
            guard tickTimer == nil else { return }
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.handleTick()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            tickTimer = timer
        } else {
            tickTimer?.invalidate()
            tickTimer = nil
        }
    }

    private func handleTick() {
        let current = Date()
        now = current
        if let event = focus.completeIfNeeded(now: current) {
            justFinishedCycle = (event == .finishedBreak)
            saveFocus()
            syncTimer()
            triggerSilentVibrateAlert(for: event)
            onPhaseTransition?(event)
        }
    }

    private func triggerSilentVibrateAlert(for event: FocusCompletionEvent) {
        transitionBannerWorkItem?.cancel()
        transitionBanner = (event == .startedBreak) ? .breakStarted : .breakFinished
        transitionShakeTrigger += 1
        performTrackpadHaptic()

        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.dismissTransitionBanner()
            }
        }
        transitionBannerWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: item)
    }

    private func performTrackpadHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }

    private func dismissTransitionBanner() {
        transitionBannerWorkItem?.cancel()
        transitionBannerWorkItem = nil
        if transitionBanner != nil {
            transitionBanner = nil
        }
    }

    private func saveFocus() {
        if let encoded = try? JSONEncoder().encode(focus) {
            defaults.set(encoded, forKey: focusStorageKey)
        }
    }
}
