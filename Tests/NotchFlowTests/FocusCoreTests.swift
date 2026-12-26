import Foundation
import NotchFlowCore

private var failures = 0

private func check(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition {
        fputs("FAIL [line \(line)]: \(message)\n", stderr)
        failures += 1
    }
}

private func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String = "", line: Int = #line) {
    if actual != expected {
        fputs("FAIL [line \(line)] \(label): expected \(expected), got \(actual)\n", stderr)
        failures += 1
    }
}

private func checkApprox(_ actual: Double, _ expected: Double, accuracy: Double = 0.01, _ label: String = "", line: Int = #line) {
    if abs(actual - expected) > accuracy {
        fputs("FAIL [line \(line)] \(label): expected \(expected) ± \(accuracy), got \(actual)\n", stderr)
        failures += 1
    }
}

private func run(_ name: String, _ block: () -> Void) {
    let before = failures
    block()
    if failures == before {
        print("PASS: \(name)")
    }
}

@main
struct NotchFlowCoreTestRunner {
    static func main() {
        run("testNotchedBuiltInDisplayMetrics") {
            let metrics = NotchMetrics(
                screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956),
                safeAreaTop: 32,
                auxiliaryTopLeftArea: CGRect(x: 0, y: 924, width: 646, height: 32),
                auxiliaryTopRightArea: CGRect(x: 825, y: 924, width: 645, height: 32)
            )

            check(metrics.hasHardwareNotch, "hasHardwareNotch")
            checkApprox(metrics.notchWidth, 179, accuracy: 0.1, "notchWidth")
            checkApprox(metrics.notchHeight, 32, accuracy: 0.1, "notchHeight")
            checkApprox(metrics.panelFrame.maxY, 956, accuracy: 0.1, "panelFrame.maxY")
            checkApprox(metrics.panelFrame.midX, 735, accuracy: 0.1, "panelFrame.midX")
            checkApprox(metrics.notchTriggerRect.midX, 735, accuracy: 0.1, "notchTriggerRect.midX")
            check(metrics.expandedHitRect.height > metrics.notchHeight, "expandedHitRect.height")
        }

        run("testExternalNonNotchedDisplayFallback") {
            let metrics = NotchMetrics(
                screenFrame: CGRect(x: 1470, y: 56, width: 1600, height: 900),
                safeAreaTop: 0,
                auxiliaryTopLeftArea: nil,
                auxiliaryTopRightArea: nil
            )

            check(!metrics.hasHardwareNotch, "!hasHardwareNotch")
            checkApprox(metrics.notchWidth, 172, accuracy: 0.1, "notchWidth")
            checkApprox(metrics.notchHeight, 28, accuracy: 0.1, "notchHeight")
            checkApprox(metrics.panelFrame.maxY, 956, accuracy: 0.1, "panelFrame.maxY")
            checkApprox(metrics.panelFrame.midX, 2270, accuracy: 0.1, "panelFrame.midX")
        }

        run("testParseSpotifyOutput") {
            let raw = "playing|||Blinding Lights|||The Weeknd|||After Hours|||https://i.scdn.co/image/abc|||200040|||45.2"
            let snapshot = MediaParsing.parseSpotifyOutput(raw)

            check(snapshot != nil, "snapshot != nil")
            checkEqual(snapshot?.source, .spotify, "source")
            checkEqual(snapshot?.title, "Blinding Lights", "title")
            checkEqual(snapshot?.artist, "The Weeknd", "artist")
            checkEqual(snapshot?.album, "After Hours", "album")
            checkEqual(snapshot?.isPlaying, true, "isPlaying")
            checkApprox(snapshot?.duration ?? 0, 200.04, accuracy: 0.01, "duration")
            checkApprox(snapshot?.position ?? 0, 45.2, accuracy: 0.01, "position")
            checkEqual(snapshot?.artworkURL?.absoluteString, "https://i.scdn.co/image/abc", "artworkURL")
        }

        run("testParseSpotifyOutputCommaDecimalAndNotPlaying") {
            check(MediaParsing.parseSpotifyOutput("NOT_PLAYING") == nil, "NOT_PLAYING")
            let raw = "paused|||Midnight City|||M83|||Hurry Up|||https://i.scdn.co/image/xyz|||243500,0|||12,75"
            let snapshot = MediaParsing.parseSpotifyOutput(raw)
            checkEqual(snapshot?.isPlaying, false, "isPlaying")
            checkApprox(snapshot?.position ?? 0, 12.75, accuracy: 0.01, "position")
        }

        run("testParseAppleMusicOutput") {
            let raw = "playing|||Nights|||Frank Ocean|||Blonde|||307.15|||120.5|||/tmp/notchflow_art.jpg"
            let snapshot = MediaParsing.parseAppleMusicOutput(raw)

            check(snapshot != nil, "snapshot != nil")
            checkEqual(snapshot?.source, .appleMusic, "source")
            checkEqual(snapshot?.title, "Nights", "title")
            checkEqual(snapshot?.artist, "Frank Ocean", "artist")
            checkApprox(snapshot?.duration ?? 0, 307.15, accuracy: 0.01, "duration")
            checkEqual(snapshot?.artworkLocalPath, "/tmp/notchflow_art.jpg", "artworkLocalPath")
        }

        run("testYouTubeIDExtractionAndTitleCleaning") {
            checkEqual(
                MediaParsing.extractYouTubeVideoID(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s"),
                "dQw4w9WgXcQ"
            )
            checkEqual(
                MediaParsing.extractYouTubeVideoID(from: "https://music.youtube.com/watch?v=5qap5aO4i9A&list=RD"),
                "5qap5aO4i9A"
            )
            checkEqual(
                MediaParsing.extractYouTubeVideoID(from: "https://youtu.be/jNQXAC9IVRw"),
                "jNQXAC9IVRw"
            )
            checkEqual(
                MediaParsing.extractYouTubeVideoID(from: "https://www.youtube.com/shorts/abcDEF12345"),
                "abcDEF12345"
            )
            check(MediaParsing.extractYouTubeVideoID(from: "https://www.youtube.com/") == nil, "root url nil")

            checkEqual(
                MediaParsing.cleanYouTubeTitle("(12) Lofi Hip Hop Radio - YouTube"),
                "Lofi Hip Hop Radio"
            )
            checkEqual(
                MediaParsing.cleanYouTubeTitle("Midnight Mix - YouTube Music"),
                "Midnight Mix"
            )
        }

        run("testParseBrowserYouTubeOutput") {
            let raw = "Brave Browser|||https://music.youtube.com/watch?v=5qap5aO4i9A|||(2) Chill Beats - YouTube Music|||playing|||65.4|||360.0|||Lofi Girl"
            let snapshot = MediaParsing.parseBrowserYouTubeOutput(raw)

            check(snapshot != nil, "snapshot != nil")
            checkEqual(snapshot?.source, .youtubeMusic, "source")
            checkEqual(snapshot?.title, "Chill Beats", "title")
            checkEqual(snapshot?.artist, "Lofi Girl", "artist")
            checkEqual(snapshot?.isPlaying, true, "isPlaying")
            checkApprox(snapshot?.position ?? 0, 65.4, accuracy: 0.01, "position")
            checkApprox(snapshot?.duration ?? 0, 360.0, accuracy: 0.01, "duration")
            checkEqual(snapshot?.artworkURL?.absoluteString, "https://i.ytimg.com/vi/5qap5aO4i9A/hqdefault.jpg", "thumbnailURL")
        }

        run("testFocusTimerLifecycleAndBreakCycle") {
            checkEqual(FocusPreset.five.breakMinutes, 1, "5m break")
            checkEqual(FocusPreset.twentyFive.breakMinutes, 5, "25m break")
            checkEqual(FocusPreset.fifty.breakMinutes, 10, "50m break")
            checkEqual(FocusPreset.ninety.breakMinutes, 20, "90m break")

            let t0 = Date(timeIntervalSince1970: 1_700_000_000)
            var state = FocusState(preset: .twentyFive, goalText: "Sample project")

            checkEqual(state.phase, .focus, "initial phase")
            checkEqual(state.formattedRemaining(at: t0), "25:00", "initial formatted")
            checkEqual(state.formattedRemainingMinutes(at: t0), "25", "initial formatted minutes")
            state.startOrResume(now: t0)
            check(state.isRunning, "isRunning")

            let t1 = t0.addingTimeInterval(90)
            checkApprox(state.remainingSeconds(at: t1), 25 * 60 - 90, accuracy: 0.01, "remaining at t1")
            checkEqual(state.formattedRemaining(at: t1), "23:30", "formatted at t1")
            checkEqual(state.formattedRemainingMinutes(at: t1), "24", "formatted minutes at t1")

            let tNearEnd = t0.addingTimeInterval(25 * 60 - 25)
            checkEqual(state.formattedRemainingMinutes(at: tNearEnd), "1", "formatted minutes under 1m")

            state.pause(now: t1)
            check(!state.isRunning, "!isRunning")
            checkApprox(state.remainingWhenPaused, 25 * 60 - 90, accuracy: 0.01, "remainingWhenPaused")

            // Completing focus transitions automatically into running 5m break
            let t2 = t1.addingTimeInterval(300)
            state.startOrResume(now: t2)
            let tFocusEnd = t2.addingTimeInterval(25 * 60 - 90)
            checkEqual(state.completeIfNeeded(now: tFocusEnd), .startedBreak, "focus -> break")
            checkEqual(state.phase, .onBreak, "phase onBreak")
            check(state.isRunning, "break auto-starts")
            checkEqual(state.formattedRemaining(at: tFocusEnd), "05:00", "5m break formatted")
            checkEqual(state.formattedRemainingMinutes(at: tFocusEnd), "5", "5m break bare min")

            // Completing break resets cleanly back to focus ready state
            let tBreakEnd = tFocusEnd.addingTimeInterval(5 * 60)
            checkEqual(state.completeIfNeeded(now: tBreakEnd), .finishedBreak, "break -> finished")
            checkEqual(state.phase, .focus, "phase back to focus")
            check(!state.isRunning, "stopped after break")
            checkEqual(state.formattedRemaining(at: tBreakEnd), "25:00", "ready for next focus")
        }

        run("testLegacyFocusStateDecodingWithoutPhase") {
            let legacyJSON = """
            {"preset":50,"goalText":"Deep work","isRunning":false,"remainingWhenPaused":1200}
            """.data(using: .utf8)!
            let decoded = try? JSONDecoder().decode(FocusState.self, from: legacyJSON)
            checkEqual(decoded?.preset, .fifty, "decoded preset")
            checkEqual(decoded?.phase, .focus, "default phase for legacy JSON")
            checkEqual(decoded?.goalText, "Deep work", "decoded goalText")
        }

        run("testAudioMixerGroupingAndSorting") {
            let apps = [
                RunningAppSnapshot(pid: 523, bundleID: "com.anthropic.claudefordesktop", name: "Claude", isRegular: true),
                RunningAppSnapshot(pid: 36604, bundleID: "com.google.Chrome", name: "Google Chrome", isRegular: true),
                RunningAppSnapshot(pid: 100, bundleID: "com.keremunce.NotchFlow", name: "NotchFlow", isRegular: true),
                RunningAppSnapshot(pid: 101, bundleID: "com.apple.finder", name: "Finder", isRegular: true)
            ]
            let procs = [
                CoreAudioProcessSnapshot(objectID: 144, pid: 523, bundleID: "com.anthropic.claudefordesktop", isRunningOutput: false),
                CoreAudioProcessSnapshot(objectID: 146, pid: 1479, bundleID: "com.anthropic.claudefordesktop.helper", isRunningOutput: false),
                CoreAudioProcessSnapshot(objectID: 147, pid: 1480, bundleID: "com.anthropic.claudefordesktop.helper", isRunningOutput: false),
                CoreAudioProcessSnapshot(objectID: 156, pid: 36604, bundleID: "com.google.Chrome", isRunningOutput: false),
                CoreAudioProcessSnapshot(objectID: 157, pid: 36751, bundleID: "com.google.Chrome.helper", isRunningOutput: true)
            ]

            let entries = AudioMixerLogic.buildAppEntries(
                apps: apps,
                processes: procs,
                modifiedAppIDs: ["com.anthropic.claudefordesktop"]
            )

            checkEqual(entries.count, 2, "excludes NotchFlow and Finder")
            checkEqual(entries[0].name, "Google Chrome", "active audio app sorted first")
            checkEqual(entries[0].isPlayingAudio, true, "helper audio marks parent active")
            checkEqual(entries[0].processObjectIDs, [156, 157], "includes helper objectID")
            checkEqual(entries[1].name, "Claude", "modified app sorted ahead of idle")
            checkEqual(entries[1].processObjectIDs, [144, 146, 147], "groups Claude helpers")

            checkEqual(AudioMixerLogic.volumePercentage(0.3125), 31, "percentage rounding")
            checkEqual(AudioMixerLogic.effectiveGain(volume: 0.6, isMuted: true), 0.0, "muted gain is 0")
            check(AudioMixerLogic.shouldTap(volume: 0.8, isMuted: false), "tap needed under 100%")
            check(!AudioMixerLogic.shouldTap(volume: 1.0, isMuted: false), "no tap at 100% unmuted")
        }

        if failures > 0 {
            fputs("Total failures: \(failures)\n", stderr)
            exit(1)
        }
        print("All 10 NotchFlowCore tests passed!")
    }
}
