import NotchFlowCore
import SwiftUI

/// Alcove-inspired expanded Now Playing view with interactive scrubbing, artwork glow,
/// playback controls, and a whisper-thin focus timer status pill.
struct MediaExpandedView: View {
    @ObservedObject var mediaController: MediaController
    @ObservedObject var focusStore: FocusStore
    let onSwitchToFocus: () -> Void

    @State private var isDraggingScrubber = false
    @State private var dragPosition: TimeInterval = 0

    var body: some View {
        VStack(spacing: 10) {
            if let track = mediaController.currentTrack {
                activeTrackView(track)
            } else {
                emptyMediaView
            }

            bottomStatusBar
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func activeTrackView(_ track: TrackSnapshot) -> some View {
        HStack(spacing: 14) {
            // Album / Video Artwork
            Button {
                mediaController.openSourceApp()
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                    if let art = mediaController.artworkImage {
                        Image(nsImage: art)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: sourceSymbol(track.source))
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
                .frame(width: 74, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.75)
                )
                .scaleEffect(track.isPlaying ? 1.0 : 0.92)
                .animation(.spring(response: 0.35, dampingFraction: 0.75), value: track.isPlaying)
            }
            .buttonStyle(.plain)
            .help("\(track.source.rawValue) penceresine git")

            // Metadata + Scrubber + Transport
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: sourceSymbol(track.source))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(sourceTint(track.source))
                    Text(track.source.rawValue)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    EqualizerView(isPlaying: track.isPlaying, color: mediaController.accentColor)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(track.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(track.artist.isEmpty ? track.album : track.artist)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.60))
                        .lineLimit(1)
                }

                // Scrubber + Times
                scrubberRow(track)

                // Transport Controls
                HStack(spacing: 22) {
                    Spacer()
                    Button {
                        mediaController.previousTrack()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    .buttonStyle(.plain)

                    Button {
                        mediaController.togglePlayPause()
                    } label: {
                        Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 24)
                    }
                    .buttonStyle(.plain)

                    Button {
                        mediaController.nextTrack()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.top, 1)
            }
        }
    }

    @ViewBuilder
    private func scrubberRow(_ track: TrackSnapshot) -> some View {
        let duration = max(track.duration, 1)
        let displayedPosition = isDraggingScrubber ? dragPosition : min(duration, mediaController.interpolatedPosition)
        let progress = track.duration > 0 ? min(1, max(0, displayedPosition / duration)) : 0

        VStack(spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                        .frame(height: 3.5)
                    Capsule()
                        .fill(mediaController.accentColor.opacity(0.95))
                        .frame(width: max(4, geo.size.width * progress), height: 3.5)
                }
                .frame(height: 12)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard track.duration > 0 else { return }
                            isDraggingScrubber = true
                            let pct = min(1, max(0, value.location.x / max(geo.size.width, 1)))
                            dragPosition = pct * track.duration
                        }
                        .onEnded { value in
                            guard track.duration > 0 else {
                                isDraggingScrubber = false
                                return
                            }
                            let pct = min(1, max(0, value.location.x / max(geo.size.width, 1)))
                            let target = pct * track.duration
                            isDraggingScrubber = false
                            mediaController.seek(to: target)
                        }
                )
            }
            .frame(height: 10)

            HStack {
                Text(track.duration > 0 ? MediaParsing.formatDuration(displayedPosition) : "--:--")
                Spacer()
                Text(track.duration > 0 ? "-" + MediaParsing.formatDuration(max(0, track.duration - displayedPosition)) : "--:--")
            }
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.45))
        }
    }

    private var emptyMediaView: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                Image(systemName: "music.note")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 4) {
                Text("Şu an medya çalmıyor")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text("Spotify, Apple Music veya Chrome/Brave YouTube açtığında burada canlı görünür.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.50))
                    .lineLimit(2)
            }
            Spacer()
        }
        .padding(.vertical, 8)
    }

    private var bottomStatusBar: some View {
        HStack(spacing: 8) {
            Button(action: onSwitchToFocus) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(focusStore.focus.isRunning ? Color.orange : Color.white.opacity(0.3))
                        .frame(width: 6, height: 6)
                    if focusStore.focus.isRunning {
                        Text(focusStore.formattedRemaining)
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.orange)
                        if !focusStore.focus.goalText.isEmpty {
                            Text("· \(focusStore.focus.goalText)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                        }
                    } else {
                        Text("BRAC Odak")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Color.white.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

        }
    }

    private func sourceSymbol(_ source: MediaSource) -> String {
        switch source {
        case .spotify: return "dot.radiowaves.left.and.right"
        case .appleMusic: return "music.note"
        case .youtube, .youtubeMusic: return "play.rectangle.fill"
        }
    }

    private func sourceTint(_ source: MediaSource) -> Color {
        switch source {
        case .spotify: return Color(red: 0.12, green: 0.84, blue: 0.38)
        case .appleMusic: return Color(red: 0.98, green: 0.24, blue: 0.42)
        case .youtube, .youtubeMusic: return Color(red: 1.0, green: 0.22, blue: 0.22)
        }
    }
}
