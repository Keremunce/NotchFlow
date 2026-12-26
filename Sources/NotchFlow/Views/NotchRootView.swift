import NotchFlowCore
import SwiftUI

/// Root Dynamic Island container anchored top-center inside NotchPanel.
struct NotchRootView: View {
    @ObservedObject var windowController: NotchWindowController
    @ObservedObject var mediaController: MediaController
    @ObservedObject var focusStore: FocusStore
    @ObservedObject var audioMixerController: AudioMixerController

    @State private var shakeOffset: CGFloat = 0

    private let breakBlue = Color(red: 0.25, green: 0.64, blue: 1.0)

    private var hasActiveMedia: Bool {
        mediaController.currentTrack != nil
    }

    private var isMusicPlaying: Bool {
        mediaController.currentTrack?.isPlaying == true
    }

    private var hasRunningTimer: Bool {
        focusStore.focus.isRunning
    }

    private var timerAccentColor: Color {
        focusStore.isOnBreak ? breakBlue : Color.orange
    }

    private var transitionBanner: FocusTransitionBanner? {
        focusStore.transitionBanner
    }

    private var isShowingTransitionBanner: Bool {
        transitionBanner != nil
    }

    private var isLiveActivityCompact: Bool {
        !windowController.isExpanded && (hasActiveMedia || hasRunningTimer || isShowingTransitionBanner)
    }

    private var currentSize: CGSize {
        let metrics = windowController.metrics
        if windowController.isExpanded {
            return metrics.expandedIslandSize
        }
        if isLiveActivityCompact {
            let rightWingWidth: CGFloat
            if isShowingTransitionBanner && hasActiveMedia {
                rightWingWidth = 66
            } else if isShowingTransitionBanner {
                rightWingWidth = 52
            } else if hasRunningTimer && hasActiveMedia {
                rightWingWidth = isMusicPlaying ? 54 : 78
            } else if hasRunningTimer {
                rightWingWidth = 56
            } else {
                rightWingWidth = 44
            }
            return metrics.compactSize(
                hasLeftWing: hasActiveMedia || hasRunningTimer || isShowingTransitionBanner,
                hasRightWing: hasActiveMedia || hasRunningTimer || isShowingTransitionBanner,
                wingWidth: rightWingWidth
            )
        }
        // Idle collapsed state: melt inside the physical hardware notch,
        // or show a very subtle thin pill on non-notched external displays.
        if metrics.hasHardwareNotch {
            return CGSize(width: metrics.notchWidth, height: metrics.notchHeight)
        } else {
            return CGSize(width: 112, height: 18)
        }
    }

    private var topRadius: CGFloat {
        if windowController.isExpanded { return 24 }
        return isLiveActivityCompact ? 8 : 6
    }

    private var bottomRadius: CGFloat {
        if windowController.isExpanded { return 24 }
        return isLiveActivityCompact ? 13 : 9
    }

    var body: some View {
        let metrics = windowController.metrics
        let shape = NotchShape(topRadius: topRadius, bottomRadius: bottomRadius)

        ZStack(alignment: .top) {
            Color.clear

            ZStack(alignment: .top) {
                // Pure #000000 body + subtle artwork ambient glow when expanded
                shape
                    .fill(Color.black)
                    .overlay {
                        if windowController.isExpanded, mediaController.currentTrack != nil {
                            RadialGradient(
                                colors: [
                                    mediaController.accentColor.opacity(0.22),
                                    Color.clear
                                ],
                                center: UnitPoint(x: 0.22, y: 0.45),
                                startRadius: 6,
                                endRadius: 190
                            )
                            .clipShape(shape)
                        }
                    }
                    .overlay {
                        if windowController.isExpanded || isLiveActivityCompact || !metrics.hasHardwareNotch {
                            let strokeColor: Color = switch transitionBanner {
                            case .breakStarted:
                                breakBlue.opacity(0.60)
                            case .breakFinished:
                                Color.green.opacity(0.50)
                            case nil:
                                Color.white.opacity(windowController.isExpanded ? 0.11 : 0.08)
                            }
                            shape.stroke(strokeColor, lineWidth: isShowingTransitionBanner ? 1.0 : 0.75)
                        }
                    }
                    .shadow(
                        color: Color.black.opacity(windowController.isExpanded ? 0.55 : 0.22),
                        radius: windowController.isExpanded ? 18 : 6,
                        y: windowController.isExpanded ? 8 : 2
                    )

                if windowController.isExpanded {
                    expandedContent(notchHeight: metrics.notchHeight)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                } else if isLiveActivityCompact {
                    compactLiveActivityContent(notchWidth: metrics.notchWidth, notchHeight: metrics.notchHeight)
                        .transition(.opacity)
                } else if !metrics.hasHardwareNotch {
                    // Subtle resting pill dot on external monitor
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 30, height: 3)
                        .padding(.top, 7.5)
                }
            }
            .frame(width: currentSize.width, height: currentSize.height)
            .offset(x: shakeOffset)
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: windowController.isExpanded)
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: isLiveActivityCompact)
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: currentSize)
            .onChange(of: focusStore.transitionShakeTrigger) { _, _ in
                runNotchShake()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func compactLiveActivityContent(notchWidth: CGFloat, notchHeight: CGFloat) -> some View {
        HStack(spacing: 0) {
            // Left Wing: Artwork or Focus indicator
            HStack(spacing: 4) {
                if let art = mediaController.artworkImage {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 19, height: 19)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else if let track = mediaController.currentTrack {
                    Image(systemName: track.source == .spotify ? "dot.radiowaves.left.and.right" : "music.note")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(mediaController.accentColor)
                } else if transitionBanner == .breakFinished {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.green)
                } else if hasRunningTimer || transitionBanner == .breakStarted {
                    Circle()
                        .fill(timerAccentColor)
                        .frame(width: 7, height: 7)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 8)

            // Center spacer reserved for physical MacBook notch
            Spacer()
                .frame(width: notchWidth)

            // Right Wing: Live equalizer and/or running focus/break countdown or phase transition pill
            HStack(spacing: 4) {
                if transitionBanner == .breakStarted {
                    Text("Mola")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(breakBlue)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else if transitionBanner == .breakFinished {
                    Text("Hazır")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else if hasRunningTimer {
                    Text(isMusicPlaying ? focusStore.formattedRemainingMinutes : focusStore.formattedRemaining)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(timerAccentColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if let track = mediaController.currentTrack {
                    EqualizerView(isPlaying: track.isPlaying, color: mediaController.accentColor, compact: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 6)
        }
        .frame(height: notchHeight)
        .padding(.horizontal, 8)
    }

    @ViewBuilder
    private func expandedContent(notchHeight: CGFloat) -> some View {
        VStack(spacing: 10) {
            // Shared expanded container: tabs above the active view with a clear gap.
            // Top bar tucked cleanly under the hardware notch
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    ForEach(IslandTab.allCases, id: \.self) { tab in
                        let selected = windowController.activeTab == tab
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                windowController.activeTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : .white.opacity(0.58))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? Color.white.opacity(0.14) : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Color.white.opacity(0.055), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.07), lineWidth: 0.7))

                Spacer()

                Button {
                    windowController.isPinned.toggle()
                } label: {
                    Image(systemName: windowController.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(windowController.isPinned ? timerAccentColor : .white.opacity(0.45))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help(windowController.isPinned ? "Sabitlemeyi kaldır" : "Açık sabitle")

                Button {
                    windowController.collapse()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.50))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Kapat (⌥⌘N)")
            }
            .padding(.top, max(notchHeight + 2, 12))

            Group {
                switch windowController.activeTab {
                case .media:
                    MediaExpandedView(mediaController: mediaController)
                case .focus:
                    FocusView(
                        focusStore: focusStore,
                        windowController: windowController
                    )
                case .audio:
                    AudioMixerView(audioMixer: audioMixerController)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 44)
        .padding(.bottom, 18)
        .padding(.top, 8)
    }

    private func runNotchShake() {
        let keyframes: [(offset: CGFloat, delay: TimeInterval)] = [
            (7, 0.00),
            (-7, 0.07),
            (5, 0.14),
            (-4, 0.21),
            (2, 0.28),
            (0, 0.35)
        ]
        for frame in keyframes {
            DispatchQueue.main.asyncAfter(deadline: .now() + frame.delay) {
                withAnimation(.easeInOut(duration: 0.065)) {
                    shakeOffset = frame.offset
                }
            }
        }
    }
}
