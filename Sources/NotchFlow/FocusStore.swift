import AppKit
import Combine
import Foundation
import NotchFlowCore

/// Persistent @MainActor store for BRAC focus sessions.
@MainActor
final class FocusStore: ObservableObject {
    @Published private(set) var focus: FocusState
    @Published private(set) var now: Date = Date()
    @Published var justCompletedFocus: Bool = false
    @Published private(set) var showCompletionBanner: Bool = false
    @Published private(set) var completionShakeTrigger: Int = 0

    var onFocusCompleted: (() -> Void)?

    private let defaults = UserDefaults.standard
    private let focusStorageKey = "notchflow.focus.state.v1"
    private var tickTimer: Timer?
    private var completionBannerWorkItem: DispatchWorkItem?

    init() {
        if let data = defaults.data(forKey: focusStorageKey),
           let decoded = try? JSONDecoder().decode(FocusState.self, from: data) {
            self.focus = decoded
        } else {
            self.focus = FocusState(preset: .ninety, goalText: "")
        }

        syncTimer()
    }

    // MARK: - Focus Controls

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
        dismissCompletionBanner()
        justCompletedFocus = false
        focus.selectPreset(preset)
        saveFocus()
        syncTimer()
    }

    func updateGoalText(_ text: String) {
        focus.goalText = text
        saveFocus()
    }

    func toggleFocusRunning() {
        dismissCompletionBanner()
        justCompletedFocus = false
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
        dismissCompletionBanner()
        justCompletedFocus = false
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
        if focus.completeIfNeeded(now: current) {
            justCompletedFocus = true
            saveFocus()
            syncTimer()
            triggerSilentCompletionBanner()
            onFocusCompleted?()
        }
    }

    private func triggerSilentCompletionBanner() {
        completionBannerWorkItem?.cancel()
        showCompletionBanner = true
        completionShakeTrigger += 1

        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.dismissCompletionBanner()
            }
        }
        completionBannerWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: item)
    }

    private func dismissCompletionBanner() {
        completionBannerWorkItem?.cancel()
        completionBannerWorkItem = nil
        if showCompletionBanner {
            showCompletionBanner = false
        }
    }

    private func saveFocus() {
        if let encoded = try? JSONEncoder().encode(focus) {
            defaults.set(encoded, forKey: focusStorageKey)
        }
    }

}
