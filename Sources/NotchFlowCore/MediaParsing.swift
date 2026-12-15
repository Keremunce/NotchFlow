import Foundation

/// Supported media playback sources in NotchFlow's hybrid Now Playing engine.
public enum MediaSource: String, Equatable, Sendable {
    case spotify = "Spotify"
    case appleMusic = "Apple Music"
    case youtube = "YouTube"
    case youtubeMusic = "YouTube Music"
}

/// Snapshot of currently playing or paused media metadata.
public struct TrackSnapshot: Equatable, Sendable {
    public let source: MediaSource
    public let title: String
    public let artist: String
    public let album: String
    public let isPlaying: Bool
    public let duration: TimeInterval
    public let position: TimeInterval
    public let artworkURL: URL?
    public let artworkLocalPath: String?
    public let browserName: String?
    public let pageURL: String?

    public init(
        source: MediaSource,
        title: String,
        artist: String,
        album: String = "",
        isPlaying: Bool,
        duration: TimeInterval,
        position: TimeInterval,
        artworkURL: URL? = nil,
        artworkLocalPath: String? = nil,
        browserName: String? = nil,
        pageURL: String? = nil
    ) {
        self.source = source
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.duration = max(0, duration)
        self.position = max(0, position)
        self.artworkURL = artworkURL
        self.artworkLocalPath = artworkLocalPath
        self.browserName = browserName
        self.pageURL = pageURL
    }

    /// Stable identity key for artwork caching and track change detection.
    public var trackKey: String {
        "\(source.rawValue)|\(title)|\(artist)|\(artworkURL?.absoluteString ?? "")|\(pageURL ?? "")"
    }
}

/// Pure parsing helpers for Spotify, Apple Music, and browser YouTube/YouTube Music metadata.
public enum MediaParsing {
    public static let delimiter = "|||"

    /// Parses delimited Spotify AppleScript output:
    /// `state|||title|||artist|||album|||artworkURL|||durationMs|||positionSec`
    public static func parseSpotifyOutput(_ raw: String) -> TrackSnapshot? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("NOT_PLAYING") else {
            return nil
        }

        let parts = trimmed.components(separatedBy: delimiter)
        guard parts.count >= 7 else { return nil }

        let state = parts[0].lowercased()
        guard state == "playing" || state == "paused" else { return nil }

        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let artist = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        let album = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
        let artworkURL = URL(string: parts[4].trimmingCharacters(in: .whitespacesAndNewlines))
        let durationMs = parseLocaleNumber(parts[5]) ?? 0
        let positionSec = parseLocaleNumber(parts[6]) ?? 0

        return TrackSnapshot(
            source: .spotify,
            title: title,
            artist: artist,
            album: album,
            isPlaying: state == "playing",
            duration: durationMs / 1000.0,
            position: positionSec,
            artworkURL: artworkURL
        )
    }

    /// Parses delimited Apple Music AppleScript output:
    /// `state|||title|||artist|||album|||durationSec|||positionSec|||artworkPath`
    public static func parseAppleMusicOutput(_ raw: String) -> TrackSnapshot? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("NOT_PLAYING") else {
            return nil
        }

        let parts = trimmed.components(separatedBy: delimiter)
        guard parts.count >= 6 else { return nil }

        let state = parts[0].lowercased()
        guard state == "playing" || state == "paused" else { return nil }

        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let artist = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        let album = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
        let durationSec = parseLocaleNumber(parts[4]) ?? 0
        let positionSec = parseLocaleNumber(parts[5]) ?? 0
        let artworkPath = parts.count >= 7 ? parts[6].trimmingCharacters(in: .whitespacesAndNewlines) : ""

        return TrackSnapshot(
            source: .appleMusic,
            title: title,
            artist: artist,
            album: album,
            isPlaying: state == "playing",
            duration: durationSec,
            position: positionSec,
            artworkLocalPath: artworkPath.isEmpty ? nil : artworkPath
        )
    }

    /// Parses delimited browser YouTube / YouTube Music output:
    /// `browser|||tabURL|||tabTitle|||jsState|||jsPosition|||jsDuration|||jsChannel`
    public static func parseBrowserYouTubeOutput(_ raw: String) -> TrackSnapshot? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("NO_TAB") else {
            return nil
        }

        let parts = trimmed.components(separatedBy: delimiter)
        guard parts.count >= 3 else { return nil }

        let browser = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let pageURL = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTitle = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)

        guard let videoID = extractYouTubeVideoID(from: pageURL) else {
            return nil
        }

        let isYouTubeMusic = pageURL.lowercased().contains("music.youtube.com")
        let source: MediaSource = isYouTubeMusic ? .youtubeMusic : .youtube

        let jsState = parts.count > 3 ? parts[3].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : ""
        let jsPosition = parts.count > 4 ? (parseLocaleNumber(parts[4]) ?? 0) : 0
        let jsDuration = parts.count > 5 ? (parseLocaleNumber(parts[5]) ?? 0) : 0
        let jsChannel = parts.count > 6 ? parts[6].trimmingCharacters(in: .whitespacesAndNewlines) : ""

        let cleanedTitle = cleanYouTubeTitle(rawTitle)
        guard !cleanedTitle.isEmpty else { return nil }

        let isPlaying: Bool
        if jsState == "playing" {
            isPlaying = true
        } else if jsState == "paused" {
            isPlaying = false
        } else {
            // When JS execution in browser is disabled, assume playing if it's an active watch tab
            // unless explicitly paused.
            isPlaying = true
        }

        let artist = jsChannel.isEmpty ? (browser.isEmpty ? source.rawValue : browser) : jsChannel
        let thumbnailURL = youtubeThumbnailURL(for: videoID)

        return TrackSnapshot(
            source: source,
            title: cleanedTitle,
            artist: artist,
            album: "",
            isPlaying: isPlaying,
            duration: jsDuration,
            position: jsPosition,
            artworkURL: thumbnailURL,
            browserName: browser,
            pageURL: pageURL
        )
    }

    /// Extracts the 11-character YouTube video ID from standard watch, YouTube Music, short, or shorts URLs.
    public static func extractYouTubeVideoID(from urlString: String) -> String? {
        guard let url = URL(string: urlString),
              let host = url.host?.lowercased() else {
            return nil
        }

        if host == "youtu.be" {
            let candidate = url.pathComponents.dropFirst().first ?? ""
            return isValidYouTubeID(candidate) ? candidate : nil
        }

        guard host.contains("youtube.com") else {
            return nil
        }

        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = components.queryItems?.first(where: { $0.name == "v" })?.value,
           isValidYouTubeID(v) {
            return v
        }

        let pathParts = url.pathComponents
        if let shortsIndex = pathParts.firstIndex(of: "shorts"),
           shortsIndex + 1 < pathParts.count {
            let candidate = pathParts[shortsIndex + 1]
            return isValidYouTubeID(candidate) ? candidate : nil
        }

        if let embedIndex = pathParts.firstIndex(of: "embed"),
           embedIndex + 1 < pathParts.count {
            let candidate = pathParts[embedIndex + 1]
            return isValidYouTubeID(candidate) ? candidate : nil
        }

        return nil
    }

    /// Returns the high-quality YouTube thumbnail URL for a given video ID.
    public static func youtubeThumbnailURL(for videoID: String) -> URL? {
        guard isValidYouTubeID(videoID) else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg")
    }

    /// Strips leading unread notification badge counts like "(3) " and trailing " - YouTube" / " - YouTube Music".
    public static func cleanYouTubeTitle(_ rawTitle: String) -> String {
        var title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip leading "(N) " notification counters
        if title.hasPrefix("("),
           let closeIdx = title.firstIndex(of: ")"),
           closeIdx < title.endIndex {
            let inside = title[title.index(after: title.startIndex)..<closeIdx]
            if !inside.isEmpty, inside.allSatisfy(\.isNumber) {
                let afterParen = title.index(after: closeIdx)
                title = String(title[afterParen...]).trimmingCharacters(in: .whitespaces)
            }
        }

        for suffix in [" - YouTube Music", " - YouTube"] {
            if title.hasSuffix(suffix) {
                title = String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }

        return title
    }

    private static func isValidYouTubeID(_ id: String) -> Bool {
        guard id.count == 11 else { return false }
        return id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    /// Parses numbers that may use `.` or `,` decimal separators depending on macOS locale.
    private static func parseLocaleNumber(_ string: String) -> Double? {
        let cleaned = string
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        return Double(cleaned)
    }

    /// Formats seconds as `m:ss` or `h:mm:ss`.
    public static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
