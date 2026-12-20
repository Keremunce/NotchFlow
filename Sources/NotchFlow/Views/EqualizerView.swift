import SwiftUI

/// Subtle 4-bar live audio visualizer for the compact notch wing and expanded header.
struct EqualizerView: View {
    let isPlaying: Bool
    let color: Color
    var compact: Bool = false

    private let baseHeights: [CGFloat] = [0.45, 0.90, 0.60, 0.78]

    var body: some View {
        let barSpacing: CGFloat = compact ? 1.5 : 2.2
        let barWidth: CGFloat = compact ? 1.8 : 2.3
        let maxBarHeight: CGFloat = compact ? 11 : 13

        TimelineView(.animation(minimumInterval: 0.14, paused: !isPlaying)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate * 5.0
            HStack(spacing: barSpacing) {
                ForEach(0..<4, id: \.self) { idx in
                    let wave = isPlaying
                        ? (0.35 + 0.65 * abs(sin(phase + Double(idx) * 1.15)) * baseHeights[idx])
                        : 0.22
                    Capsule(style: .continuous)
                        .fill(color.opacity(isPlaying ? 0.95 : 0.45))
                        .frame(width: barWidth, height: max(2.5, maxBarHeight * wave))
                        .animation(.easeInOut(duration: 0.16), value: wave)
                }
            }
            .frame(height: compact ? 12 : 14, alignment: .center)
        }
    }
}
