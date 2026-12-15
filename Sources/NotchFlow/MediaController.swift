import AppKit
import Combine
import Foundation
import NotchFlowCore
import SwiftUI

/// Hybrid Now Playing engine supporting Spotify, Apple Music, and Chrome/Brave YouTube & YouTube Music.
/// Safety invariants:
/// 1. Never launches closed apps via AppleScript (always checks NSWorkspace.runningApplications first).
/// 2. Never blocks the main thread (all osascript invocations run asynchronously via Process).
@MainActor
final class MediaController: ObservableObject {
    @Published private(set) var currentTrack: TrackSnapshot?
    @Published private(set) var artworkImage: NSImage?
    @Published private(set) var accentColor: Color = Color(red: 0.35, green: 0.72, blue: 1.0)
    @Published private(set) var interpolatedPosition: TimeInterval = 0

    private let spotifyBundleID = "com.spotify.client"
    private let appleMusicBundleID = "com.apple.Music"
    private let chromeBundleID = "com.google.Chrome"
    private let braveBundleID = "com.brave.Browser"

    private let scriptQueue = DispatchQueue(label: "com.keremunce.notchflow.osascript", qos: .userInitiated)
    private let artworkCache = NSCache<NSString, NSImage>()

    private var pollTimer: Timer?
    private var progressTimer: Timer?
    private var lastSyncedTrackKey: String = ""
    private var lastAppleMusicArtTrackKey: String = ""
    private var lastArtworkFetchKey: String = ""
    private var isSyncing: Bool = false

    private var distributedObservers: [NSObjectProtocol] = []

    init() {
        subscribeNotifications()
        startTimers()
        Task { await refreshNowPlaying() }
    }

    deinit {
        pollTimer?.invalidate()
        progressTimer?.invalidate()
        let center = DistributedNotificationCenter.default()
        for observer in distributedObservers {
            center.removeObserver(observer)
        }
    }

    // MARK: - Playback Controls

    func togglePlayPause() {
        guard let track = currentTrack else { return }
        switch track.source {
        case .spotify:
            guard isAppRunning(spotifyBundleID) else { return }
            runActionScript("tell application \"Spotify\" to playpause")
        case .appleMusic:
            guard isAppRunning(appleMusicBundleID) else { return }
            runActionScript("tell application \"Music\" to playpause")
        case .youtube, .youtubeMusic:
            controlBrowserPlayback(action: .togglePlayPause, track: track)
        }
    }

    func nextTrack() {
        guard let track = currentTrack else { return }
        switch track.source {
        case .spotify:
            guard isAppRunning(spotifyBundleID) else { return }
            runActionScript("tell application \"Spotify\" to next track")
        case .appleMusic:
            guard isAppRunning(appleMusicBundleID) else { return }
            runActionScript("tell application \"Music\" to next track")
        case .youtube, .youtubeMusic:
            controlBrowserPlayback(action: .next, track: track)
        }
    }

    func previousTrack() {
        guard let track = currentTrack else { return }
        switch track.source {
        case .spotify:
            guard isAppRunning(spotifyBundleID) else { return }
            runActionScript("tell application \"Spotify\" to previous track")
        case .appleMusic:
            guard isAppRunning(appleMusicBundleID) else { return }
            runActionScript("tell application \"Music\" to previous track")
        case .youtube, .youtubeMusic:
            controlBrowserPlayback(action: .previous, track: track)
        }
    }

    func seek(to seconds: TimeInterval) {
        guard let track = currentTrack, track.duration > 0 else { return }
        let clamped = max(0, min(track.duration, seconds))
        interpolatedPosition = clamped

        switch track.source {
        case .spotify:
            guard isAppRunning(spotifyBundleID) else { return }
            runActionScript("tell application \"Spotify\" to set player position to \(clamped)")
        case .appleMusic:
            guard isAppRunning(appleMusicBundleID) else { return }
            runActionScript("tell application \"Music\" to set player position to \(clamped)")
        case .youtube, .youtubeMusic:
            controlBrowserPlayback(action: .seek(clamped), track: track)
        }
    }

    func openSourceApp() {
        guard let track = currentTrack else { return }
        switch track.source {
        case .spotify:
            guard isAppRunning(spotifyBundleID) else { return }
            runActionScript("tell application \"Spotify\" to activate", refreshAfter: false)
        case .appleMusic:
            guard isAppRunning(appleMusicBundleID) else { return }
            runActionScript("tell application \"Music\" to activate", refreshAfter: false)
        case .youtube, .youtubeMusic:
            guard let browser = track.browserName,
                  let targetURL = track.pageURL else { return }
            focusBrowserTab(browserName: browser, urlPrefix: targetURL)
        }
    }

    // MARK: - Polling & Notifications

    private func subscribeNotifications() {
        let center = DistributedNotificationCenter.default()

        let spotifyObserver = center.addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshNowPlaying()
            }
        }

        let musicObserver = center.addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshNowPlaying()
            }
        }

        distributedObservers = [spotifyObserver, musicObserver]
    }

    private func startTimers() {
        let poll = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshNowPlaying()
            }
        }
        RunLoop.main.add(poll, forMode: .common)
        pollTimer = poll

        let progress = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let track = self.currentTrack, track.isPlaying else { return }
                if track.duration > 0 {
                    self.interpolatedPosition = min(track.duration, self.interpolatedPosition + 1.0)
                } else {
                    self.interpolatedPosition += 1.0
                }
            }
        }
        RunLoop.main.add(progress, forMode: .common)
        progressTimer = progress
    }

    func refreshNowPlaying() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        async let spotifyTask = fetchSpotifySnapshot()
        async let musicTask = fetchAppleMusicSnapshot()

        let spotify = await spotifyTask
        let music = await musicTask

        // Priority 1: Actively playing Spotify or Apple Music
        if let spotify, spotify.isPlaying {
            applySnapshot(spotify)
            return
        }
        if let music, music.isPlaying {
            applySnapshot(music)
            return
        }

        // Priority 2: Chrome / Brave YouTube or YouTube Music
        if let youtube = await fetchBrowserYouTubeSnapshot() {
            if youtube.isPlaying || (spotify == nil && music == nil) {
                applySnapshot(youtube)
                return
            }
        }

        // Priority 3: Paused Spotify or Apple Music (so user can resume with one click)
        if let spotify {
            applySnapshot(spotify)
            return
        }
        if let music {
            applySnapshot(music)
            return
        }

        applySnapshot(nil)
    }

    private func applySnapshot(_ snapshot: TrackSnapshot?) {
        currentTrack = snapshot
        guard let snapshot else {
            interpolatedPosition = 0
            lastSyncedTrackKey = ""
            artworkImage = nil
            accentColor = Color(red: 0.35, green: 0.72, blue: 1.0)
            return
        }

        if snapshot.trackKey != lastSyncedTrackKey || abs(interpolatedPosition - snapshot.position) > 2.2 {
            interpolatedPosition = snapshot.position
        }
        lastSyncedTrackKey = snapshot.trackKey

        loadArtworkIfNeeded(for: snapshot)
    }

    // MARK: - Source Fetchers

    private func fetchSpotifySnapshot() async -> TrackSnapshot? {
        guard isAppRunning(spotifyBundleID) else { return nil }
        let script = """
        tell application "Spotify"
            set pState to player state as string
            if pState is "stopped" then return "NOT_PLAYING"
            set tName to name of current track
            set tArtist to artist of current track
            set tAlbum to album of current track
            set tArt to artwork url of current track
            set tDur to duration of current track
            set tPos to player position
            return pState & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tArt & "|||" & tDur & "|||" & tPos
        end tell
        """
        guard let output = await runAppleScript(script) else { return nil }
        return MediaParsing.parseSpotifyOutput(output)
    }

    private func fetchAppleMusicSnapshot() async -> TrackSnapshot? {
        guard isAppRunning(appleMusicBundleID) else { return nil }
        let artPath = NSTemporaryDirectory() + "notchflow_music_art.dat"
        let checkScript = """
        tell application "Music"
            set pState to player state as string
            if pState is "stopped" then return "NOT_PLAYING"
            set tName to name of current track
            set tArtist to artist of current track
            set tAlbum to album of current track
            set tDur to duration of current track
            set tPos to player position
            return pState & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tDur & "|||" & tPos
        end tell
        """
        guard let baseOutput = await runAppleScript(checkScript) else { return nil }
        guard let parsed = MediaParsing.parseAppleMusicOutput(baseOutput + "|||") else { return nil }

        // Only extract embedded Apple Music artwork bytes when the track changes
        if parsed.trackKey != lastAppleMusicArtTrackKey {
            lastAppleMusicArtTrackKey = parsed.trackKey
            let artScript = """
            tell application "Music"
                try
                    if (count of artworks of current track) > 0 then
                        set artData to raw data of artwork 1 of current track
                        set fRef to open for access POSIX file "\(artPath)" with write permission
                        set eof fRef to 0
                        write artData to fRef
                        close access fRef
                        return "\(artPath)"
                    end if
                end try
                return ""
            end tell
            """
            _ = await runAppleScript(artScript)
        }

        let hasArt = FileManager.default.fileExists(atPath: artPath)
        return TrackSnapshot(
            source: parsed.source,
            title: parsed.title,
            artist: parsed.artist,
            album: parsed.album,
            isPlaying: parsed.isPlaying,
            duration: parsed.duration,
            position: parsed.position,
            artworkLocalPath: hasArt ? artPath : nil
        )
    }

    private func fetchBrowserYouTubeSnapshot() async -> TrackSnapshot? {
        var candidates: [(bundleID: String, appName: String)] = []
        if isAppRunning(braveBundleID) {
            candidates.append((braveBundleID, "Brave Browser"))
        }
        if isAppRunning(chromeBundleID) {
            candidates.append((chromeBundleID, "Google Chrome"))
        }
        guard !candidates.isEmpty else { return nil }

        // Prefer frontmost browser first
        if let frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            candidates.sort { lhs, _ in lhs.bundleID == frontID }
        }

        for candidate in candidates {
            if let snapshot = await queryBrowserYouTube(appName: candidate.appName) {
                return snapshot
            }
        }
        return nil
    }

    private func queryBrowserYouTube(appName: String) async -> TrackSnapshot? {
        let jsSnippet = """
        (function(){
          var v = document.querySelector('video');
          if(!v) return '';
          var st = v.paused ? 'paused' : 'playing';
          var pos = isFinite(v.currentTime) ? v.currentTime : 0;
          var dur = isFinite(v.duration) ? v.duration : 0;
          var ch = '';
          var el = document.querySelector('#owner #channel-name a, ytmusic-player-bar .byline a, ytmusic-player-bar .subtitle yt-formatted-string');
          if(el) ch = el.innerText.trim();
          return st + '|||' + pos + '|||' + dur + '|||' + ch;
        })();
        """.replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

        let script = """
        tell application "\(appName)"
            if (count of windows) = 0 then return "NO_TAB"
            try
                set aTab to active tab of front window
                set aURL to URL of aTab
                if aURL contains "youtube.com/watch" or aURL contains "music.youtube.com/watch" or aURL contains "youtube.com/shorts/" then
                    set aTitle to title of aTab
                    set jsOut to "|||"
                    try
                        set jsRes to execute aTab javascript "\(jsSnippet)"
                        if jsRes is not missing value and jsRes is not "" then
                            set jsOut to jsRes
                        end if
                    end try
                    return "\(appName)|||" & aURL & "|||" & aTitle & "|||" & jsOut
                end if
            end try
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        set tURL to URL of t
                        if tURL contains "youtube.com/watch" or tURL contains "music.youtube.com/watch" or tURL contains "youtube.com/shorts/" then
                            set tTitle to title of t
                            set jsOut to "|||"
                            try
                                set jsRes to execute t javascript "\(jsSnippet)"
                                if jsRes is not missing value and jsRes is not "" then
                                    set jsOut to jsRes
                                end if
                            end try
                            return "\(appName)|||" & tURL & "|||" & tTitle & "|||" & jsOut
                        end if
                    end try
                end repeat
            end repeat
            return "NO_TAB"
        end tell
        """

        guard let output = await runAppleScript(script) else { return nil }
        return MediaParsing.parseBrowserYouTubeOutput(output)
    }

    // MARK: - Browser Control

    private enum BrowserAction {
        case togglePlayPause
        case next
        case previous
        case seek(TimeInterval)
    }

    private func controlBrowserPlayback(action: BrowserAction, track: TrackSnapshot) {
        guard let browserName = track.browserName,
              let pageURL = track.pageURL else { return }

        let targetBundle = browserName.contains("Brave") ? braveBundleID : chromeBundleID
        guard isAppRunning(targetBundle) else { return }

        let jsCommand: String
        switch action {
        case .togglePlayPause:
            jsCommand = "(function(){var v=document.querySelector('video');if(v){if(v.paused){v.play();}else{v.pause();}return 'OK';}return 'NO_VIDEO';})();"
        case .next:
            jsCommand = "(function(){var b=document.querySelector('.ytp-next-button, ytmusic-player-bar .next-button');if(b){b.click();return 'OK';}return 'NO_BTN';})();"
        case .previous:
            jsCommand = "(function(){var b=document.querySelector('.ytp-prev-button, ytmusic-player-bar .previous-button');if(b){b.click();return 'OK';}var v=document.querySelector('video');if(v){v.currentTime=0;return 'OK';}return 'NO_BTN';})();"
        case .seek(let seconds):
            jsCommand = "(function(){var v=document.querySelector('video');if(v){v.currentTime=\(seconds);return 'OK';}return 'NO_VIDEO';})();"
        }

        let escapedURL = pageURL.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "\(browserName)"
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        if (URL of t) contains "\(escapedURL)" then
                            set res to execute t javascript "\(jsCommand)"
                            return res
                        end if
                    end try
                end repeat
            end repeat
            return "NOT_FOUND"
        end tell
        """

        Task {
            let result = await runAppleScript(script)
            if result == nil || result == "NOT_FOUND" {
                // Fallback when "Allow JavaScript from Apple Events" is disabled in browser:
                // send system media key event for play/pause/next/prev if applicable.
                self.sendSystemMediaKeyFallback(for: action)
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            await self.refreshNowPlaying()
        }
    }

    private func focusBrowserTab(browserName: String, urlPrefix: String) {
        let escapedURL = urlPrefix.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "\(browserName)"
            activate
            repeat with w in windows
                set idx to 1
                repeat with t in tabs of w
                    try
                        if (URL of t) contains "\(escapedURL)" then
                            set active tab index of w to idx
                            set index of w to 1
                            return "OK"
                        end if
                    end try
                    set idx to idx + 1
                end repeat
            end repeat
        end tell
        """
        runActionScript(script, refreshAfter: false)
    }

    private func sendSystemMediaKeyFallback(for action: BrowserAction) {
        let keyCode: Int32
        switch action {
        case .togglePlayPause: keyCode = 16 // NX_KEYTYPE_PLAY
        case .next: keyCode = 17 // NX_KEYTYPE_NEXT
        case .previous: keyCode = 18 // NX_KEYTYPE_PREVIOUS
        case .seek: return
        }

        func postKey(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((keyCode << 16) | (down ? 0xa00 : 0xb00))
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ) else { return }
            event.cgEvent?.post(tap: .cghidEventTap)
        }

        postKey(down: true)
        postKey(down: false)
    }

    // MARK: - Artwork & Accent Color

    private func loadArtworkIfNeeded(for snapshot: TrackSnapshot) {
        let key = snapshot.trackKey
        if key == lastArtworkFetchKey && artworkImage != nil { return }
        lastArtworkFetchKey = key

        if let cached = artworkCache.object(forKey: key as NSString) {
            artworkImage = cached
            accentColor = Self.extractAccentColor(from: cached)
            return
        }

        if let localPath = snapshot.artworkLocalPath,
           let image = NSImage(contentsOfFile: localPath) {
            artworkCache.setObject(image, forKey: key as NSString)
            artworkImage = image
            accentColor = Self.extractAccentColor(from: image)
            return
        }

        guard let url = snapshot.artworkURL else {
            artworkImage = nil
            return
        }

        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data),
                  let self else {
                return
            }
            self.artworkCache.setObject(image, forKey: key as NSString)
            if self.currentTrack?.trackKey == key {
                self.artworkImage = image
                self.accentColor = Self.extractAccentColor(from: image)
            }
        }
    }

    private static func extractAccentColor(from image: NSImage) -> Color {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return Color(red: 0.35, green: 0.72, blue: 1.0)
        }
        let width = 1
        let height = 1
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(
            data: &pixel,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return Color(red: 0.35, green: 0.72, blue: 1.0)
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let r = Double(pixel[0]) / 255.0
        let g = Double(pixel[1]) / 255.0
        let b = Double(pixel[2]) / 255.0
        // Keep glow visible on pure black by lifting overly dark colors
        let nsColor = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1.0)
        var hue: CGFloat = 0
        var sat: CGFloat = 0
        var bri: CGFloat = 0
        var alpha: CGFloat = 0
        nsColor.usingColorSpace(.deviceRGB)?.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
        let boosted = NSColor(
            calibratedHue: hue,
            saturation: max(sat, 0.45),
            brightness: max(bri, 0.75),
            alpha: 1.0
        )
        return Color(nsColor: boosted)
    }

    // MARK: - Helpers

    private func isAppRunning(_ bundleID: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    private func runActionScript(_ source: String, refreshAfter: Bool = true) {
        Task {
            _ = await runAppleScript(source)
            if refreshAfter {
                try? await Task.sleep(nanoseconds: 180_000_000)
                await self.refreshNowPlaying()
            }
        }
    }

    private func runAppleScript(_ source: String) async -> String? {
        await withCheckedContinuation { continuation in
            scriptQueue.async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", source]

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(returning: text)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
