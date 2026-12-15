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

    var onFocusCompleted: (() -> Void)?

    private let defaults = UserDefaults.standard
    private let focusStorageKey = "notchflow.focus.state.v1"
    private var tickTimer: Timer?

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

    var focusProgress: Double {
        focus.progress(at: now)
    }

    func selectPreset(_ preset: FocusPreset) {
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
            NSSound(named: "Glass")?.play()
            onFocusCompleted?()
        }
    }

    private func saveFocus() {
        if let encoded = try? JSONEncoder().encode(focus) {
            defaults.set(encoded, forKey: focusStorageKey)
        }
    }

}
