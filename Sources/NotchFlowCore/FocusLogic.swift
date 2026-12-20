import Foundation

/// Preset durations for BRAC deep focus and short routine timers.
public enum FocusPreset: Int, CaseIterable, Codable, Sendable, Identifiable {
    case five = 5
    case twentyFive = 25
    case fifty = 50
    case ninety = 90

    public var id: Int { rawValue }

    public var label: String {
        "\(rawValue)m"
    }

    public var durationSeconds: TimeInterval {
        TimeInterval(rawValue * 60)
    }
}

/// Pure wall-clock-based timer state for the Focus module.
public struct FocusState: Equatable, Codable, Sendable {
    public var preset: FocusPreset
    public var goalText: String
    public var isRunning: Bool
    public var remainingWhenPaused: TimeInterval
    public var endDate: Date?

    public init(
        preset: FocusPreset = .ninety,
        goalText: String = "",
        isRunning: Bool = false,
        remainingWhenPaused: TimeInterval? = nil,
        endDate: Date? = nil
    ) {
        self.preset = preset
        self.goalText = goalText
        self.isRunning = isRunning
        self.remainingWhenPaused = remainingWhenPaused ?? preset.durationSeconds
        self.endDate = endDate
    }

    public func remainingSeconds(at now: Date = Date()) -> TimeInterval {
        if isRunning, let endDate {
            return max(0, endDate.timeIntervalSince(now))
        }
        return max(0, remainingWhenPaused)
    }

    public func progress(at now: Date = Date()) -> Double {
        let total = preset.durationSeconds
        guard total > 0 else { return 0 }
        let elapsed = total - remainingSeconds(at: now)
        return min(1, max(0, elapsed / total))
    }

    public mutating func selectPreset(_ newPreset: FocusPreset, now: Date = Date()) {
        preset = newPreset
        isRunning = false
        endDate = nil
        remainingWhenPaused = newPreset.durationSeconds
    }

    public mutating func startOrResume(now: Date = Date()) {
        guard !isRunning else { return }
        let remaining = remainingWhenPaused > 0 ? remainingWhenPaused : preset.durationSeconds
        isRunning = true
        endDate = now.addingTimeInterval(remaining)
    }

    public mutating func pause(now: Date = Date()) {
        guard isRunning else { return }
        remainingWhenPaused = remainingSeconds(at: now)
        isRunning = false
        endDate = nil
    }

    public mutating func reset() {
        isRunning = false
        endDate = nil
        remainingWhenPaused = preset.durationSeconds
    }

    /// Checks whether a running session has reached zero; if so, resets to paused-at-zero and returns true.
    @discardableResult
    public mutating func completeIfNeeded(now: Date = Date()) -> Bool {
        guard isRunning, let endDate, now >= endDate else {
            return false
        }
        isRunning = false
        self.endDate = nil
        remainingWhenPaused = 0
        return true
    }

    /// Formats remaining time as `MM:SS` (e.g. `89:42` or `05:00`).
    public func formattedRemaining(at now: Date = Date()) -> String {
        let total = Int(ceil(remainingSeconds(at: now)))
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Formats remaining time in whole minutes as a bare number (e.g. `89`, `1`), rounded up.
    public func formattedRemainingMinutes(at now: Date = Date()) -> String {
        let remaining = remainingSeconds(at: now)
        guard remaining > 0 else { return "0" }
        let minutes = Int(ceil(remaining / 60.0))
        return "\(minutes)"
    }
}
