import Foundation

/// Snapshot of a CoreAudio process object returned by `kAudioHardwarePropertyProcessObjectList`.
public struct CoreAudioProcessSnapshot: Equatable, Sendable {
    public let objectID: UInt32
    public let pid: Int32
    public let bundleID: String
    public let isRunningOutput: Bool

    public init(objectID: UInt32, pid: Int32, bundleID: String, isRunningOutput: Bool) {
        self.objectID = objectID
        self.pid = pid
        self.bundleID = bundleID
        self.isRunningOutput = isRunningOutput
    }
}

/// Snapshot of an open GUI application from `NSWorkspace`.
public struct RunningAppSnapshot: Equatable, Sendable {
    public let pid: Int32
    public let bundleID: String
    public let name: String
    public let isRegular: Bool

    public init(pid: Int32, bundleID: String, name: String, isRegular: Bool) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
        self.isRegular = isRegular
    }
}

/// Grouped per-application entry combining the parent app with all of its CoreAudio helper processes.
public struct AppAudioEntry: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let bundleID: String
    public let mainPID: Int32
    public let processObjectIDs: [UInt32]
    public let isPlayingAudio: Bool

    public init(
        id: String,
        name: String,
        bundleID: String,
        mainPID: Int32,
        processObjectIDs: [UInt32],
        isPlayingAudio: Bool
    ) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.mainPID = mainPID
        self.processObjectIDs = processObjectIDs
        self.isPlayingAudio = isPlayingAudio
    }
}

/// Pure grouping, sorting, and gain calculation helpers for the per-app audio mixer.
public enum AudioMixerLogic {
    public static func clampVolume(_ value: Float) -> Float {
        min(1.0, max(0.0, value))
    }

    public static func volumePercentage(_ value: Float) -> Int {
        Int((clampVolume(value) * 100.0).rounded())
    }

    public static func effectiveGain(volume: Float, isMuted: Bool) -> Float {
        isMuted ? 0.0 : clampVolume(volume)
    }

    public static func shouldTap(volume: Float, isMuted: Bool) -> Bool {
        isMuted || clampVolume(volume) < 0.995
    }

    /// Groups CoreAudio process objects (including Electron/Chromium `.helper` processes)
    /// under their parent open applications and sorts active/modified apps to the top.
    public static func buildAppEntries(
        apps: [RunningAppSnapshot],
        processes: [CoreAudioProcessSnapshot],
        modifiedAppIDs: Set<String> = [],
        excludedBundleIDs: Set<String> = ["com.keremunce.NotchFlow", "com.apple.finder"]
    ) -> [AppAudioEntry] {
        let excludedLower = Set(excludedBundleIDs.map { $0.lowercased() })
        var seenBundleIDs = Set<String>()
        var matchedObjectIDs = Set<UInt32>()
        var entries: [AppAudioEntry] = []

        for app in apps where app.isRegular {
            let bundleLower = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !bundleLower.isEmpty {
                if excludedLower.contains(bundleLower) || seenBundleIDs.contains(bundleLower) {
                    continue
                }
                seenBundleIDs.insert(bundleLower)
            }

            let appID = bundleLower.isEmpty ? "pid:\(app.pid)" : app.bundleID
            let matchingProcs = processes.filter { proc in
                if proc.pid == app.pid { return true }
                guard !bundleLower.isEmpty else { return false }
                let procBundle = proc.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !procBundle.isEmpty else { return false }
                return procBundle == bundleLower || procBundle.hasPrefix(bundleLower + ".")
            }

            for proc in matchingProcs {
                matchedObjectIDs.insert(proc.objectID)
            }

            let objectIDs = Array(Set(matchingProcs.map(\.objectID))).sorted()
            let isPlaying = matchingProcs.contains(where: \.isRunningOutput)
            let displayName = app.name.isEmpty ? app.bundleID : app.name

            entries.append(
                AppAudioEntry(
                    id: appID,
                    name: displayName,
                    bundleID: app.bundleID,
                    mainPID: app.pid,
                    processObjectIDs: objectIDs,
                    isPlayingAudio: isPlaying
                )
            )
        }

        // Include any standalone audio-producing process that did not map to a regular GUI app
        for proc in processes where proc.isRunningOutput && !matchedObjectIDs.contains(proc.objectID) {
            let procLower = proc.bundleID.lowercased()
            if excludedLower.contains(procLower) || procLower.hasPrefix("com.apple.") {
                continue
            }
            let appID = procLower.isEmpty ? "pid:\(proc.pid)" : proc.bundleID
            if entries.contains(where: { $0.id.lowercased() == appID.lowercased() }) {
                continue
            }
            let fallbackName = proc.bundleID.split(separator: ".").last.map(String.init) ?? "App \(proc.pid)"
            entries.append(
                AppAudioEntry(
                    id: appID,
                    name: fallbackName,
                    bundleID: proc.bundleID,
                    mainPID: proc.pid,
                    processObjectIDs: [proc.objectID],
                    isPlayingAudio: true
                )
            )
        }

        return entries.sorted { lhs, rhs in
            if lhs.isPlayingAudio != rhs.isPlayingAudio {
                return lhs.isPlayingAudio && !rhs.isPlayingAudio
            }
            let lhsModified = modifiedAppIDs.contains(lhs.id)
            let rhsModified = modifiedAppIDs.contains(rhs.id)
            if lhsModified != rhsModified {
                return lhsModified && !rhsModified
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
