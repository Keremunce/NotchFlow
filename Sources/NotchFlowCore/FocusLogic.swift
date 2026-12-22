import Foundation

/// Preset durations for BRAC / Pomodoro focus sessions and proportional breaks.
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

    /// Proportional break minutes for each work preset:
    /// 5m -> 1m, 25m -> 5m, 50m -> 10m, 90m -> 20m (BRAC ultradian rest).
    public var breakMinutes: Int {
        switch self {
        case .five: return 1
        case .twentyFive: return 5
        case .fifty: return 10
        case .ninety: return 20
        }
    }

    public var breakDurationSeconds: TimeInterval {
        TimeInterval(breakMinutes * 60)
    }
}

/// Active phase of the focus-break cycle.
public enum FocusPhase: String, Codable, Sendable {
    case focus
    case onBreak
}

/// Event emitted when a running phase reaches zero.
public enum FocusCompletionEvent: Equatable, Sendable {
    case startedBreak
    case finishedBreak
}

/// Pure wall-clock-based timer state for the Focus & Break cycle.
public struct FocusState: Equatable, Codable, Sendable {
    public var preset: FocusPreset
    public var phase: FocusPhase
    public var goalText: String
    public var isRunning: Bool
    public var remainingWhenPaused: TimeInterval
    public var endDate: Date?

    public init(
        preset: FocusPreset = .ninety,
        phase: FocusPhase = .focus,
        goalText: String = "",
        isRunning: Bool = false,
        remainingWhenPaused: TimeInterval? = nil,
        endDate: Date? = nil
    ) {
        self.preset = preset
        self.phase = phase
        self.goalText = goalText
        self.isRunning = isRunning
        let fallbackDuration = phase == .onBreak ? preset.breakDurationSeconds : preset.durationSeconds
        self.remainingWhenPaused = remainingWhenPaused ?? fallbackDuration
        self.endDate = endDate
    }

    enum CodingKeys: String, CodingKey {
        case preset, phase, goalText, isRunning, remainingWhenPaused, endDate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let preset = try container.decodeIfPresent(FocusPreset.self, forKey: .preset) ?? .ninety
        let phase = try container.decodeIfPresent(FocusPhase.self, forKey: .phase) ?? .focus
        let goalText = try container.decodeIfPresent(String.self, forKey: .goalText) ?? ""
        let isRunning = try container.decodeIfPresent(Bool.self, forKey: .isRunning) ?? false
        let fallbackDuration = phase == .onBreak ? preset.breakDurationSeconds : preset.durationSeconds
        let remaining = try container.decodeIfPresent(TimeInterval.self, forKey: .remainingWhenPaused) ?? fallbackDuration
        let endDate = try container.decodeIfPresent(Date.self, forKey: .endDate)

        self.init(
            preset: preset,
            phase: phase,
            goalText: goalText,
            isRunning: isRunning,
            remainingWhenPaused: remaining,
            endDate: endDate
        )
    }

    public var activePhaseDuration: TimeInterval {
        phase == .onBreak ? preset.breakDurationSeconds : preset.durationSeconds
    }

    public func remainingSeconds(at now: Date = Date()) -> TimeInterval {
        if isRunning, let endDate {
            return max(0, endDate.timeIntervalSince(now))
        }
        return max(0, remainingWhenPaused)
    }

    public func progress(at now: Date = Date()) -> Double {
        let total = activePhaseDuration
        guard total > 0 else { return 0 }
        let elapsed = total - remainingSeconds(at: now)
        return min(1, max(0, elapsed / total))
    }

    public mutating func selectPreset(_ newPreset: FocusPreset, now: Date = Date()) {
        preset = newPreset
        phase = .focus
        isRunning = false
        endDate = nil
        remainingWhenPaused = newPreset.durationSeconds
    }

    public mutating func startOrResume(now: Date = Date()) {
        guard !isRunning else { return }
        let remaining = remainingWhenPaused > 0 ? remainingWhenPaused : activePhaseDuration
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
        phase = .focus
        isRunning = false
        endDate = nil
        remainingWhenPaused = preset.durationSeconds
    }

    /// Checks whether a running phase has reached zero:
    /// - Focus completion automatically starts the proportional break phase.
    /// - Break completion resets cleanly to the Focus phase (paused, ready for next round).
    @discardableResult
    public mutating func completeIfNeeded(now: Date = Date()) -> FocusCompletionEvent? {
        guard isRunning, let endDate, now >= endDate else {
            return nil
        }

        switch phase {
        case .focus:
            phase = .onBreak
            isRunning = true
            remainingWhenPaused = preset.breakDurationSeconds
            self.endDate = now.addingTimeInterval(preset.breakDurationSeconds)
            return .startedBreak
        case .onBreak:
            phase = .focus
            isRunning = false
            self.endDate = nil
            remainingWhenPaused = preset.durationSeconds
            return .finishedBreak
        }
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
