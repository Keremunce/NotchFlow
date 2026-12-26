import NotchFlowCore
import SwiftUI

/// Minimal Alcove-style 3rd tab ("Ses") for System Master volume and per-application mute/volume.
struct AudioMixerView: View {
    @ObservedObject var audioMixer: AudioMixerController

    var body: some View {
        VStack(spacing: 8) {
            masterRow

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.75)

            if let error = audioMixer.statusError {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange.opacity(0.9))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if audioMixer.apps.isEmpty {
                Spacer()
                Text("Açık uygulama bulunamadı")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(audioMixer.apps) { app in
                            appRow(app)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .onAppear {
            audioMixer.setLivePolling(enabled: true)
        }
        .onDisappear {
            audioMixer.setLivePolling(enabled: false)
        }
    }

    private var masterRow: some View {
        HStack(spacing: 9) {
            Button {
                audioMixer.toggleMasterMute()
            } label: {
                Image(systemName: audioMixer.isMasterMuted || audioMixer.masterVolume <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(audioMixer.isMasterMuted ? .red : .white.opacity(0.9))
                    .frame(width: 24, height: 24)
                    .background(
                        audioMixer.isMasterMuted ? Color.red.opacity(0.18) : Color.white.opacity(0.08),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .help(audioMixer.isMasterMuted ? "Sesi aç" : "Tüm sesi kapat")

            Text(audioMixer.outputDeviceName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)
                .frame(width: 108, alignment: .leading)

            VolumeBarSlider(
                value: audioMixer.isMasterMuted ? 0 : audioMixer.masterVolume,
                accentColor: audioMixer.isMasterMuted ? .red : .white
            ) { newVal in
                audioMixer.setMasterVolume(newVal)
            }

            Text("\(audioMixer.isMasterMuted ? 0 : AudioMixerLogic.volumePercentage(audioMixer.masterVolume))%")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 32, alignment: .trailing)
        }
    }

    @ViewBuilder
    private func appRow(_ app: MixedAppItem) -> some View {
        let effectiveValue = app.isMuted ? 0 : app.volume
        let accent: Color = app.isMuted ? .red : (app.isPlayingAudio ? Color(red: 0.25, green: 0.64, blue: 1.0) : .white.opacity(0.85))

        HStack(spacing: 9) {
            ZStack(alignment: .bottomTrailing) {
                if let icon = app.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 19, height: 19)
                        .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 19, height: 19)
                }

                if app.isPlayingAudio && !app.isMuted {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5.5, height: 5.5)
                        .overlay(Circle().stroke(Color.black, lineWidth: 1))
                        .offset(x: 1.5, y: 1.5)
                }
            }
            .frame(width: 24, height: 22)

            Text(app.name)
                .font(.system(size: 11, weight: app.isPlayingAudio ? .semibold : .regular))
                .foregroundStyle(app.isMuted ? .white.opacity(0.45) : .white.opacity(0.88))
                .lineLimit(1)
                .frame(width: 108, alignment: .leading)

            VolumeBarSlider(
                value: effectiveValue,
                accentColor: accent
            ) { newVal in
                audioMixer.setAppVolume(appID: app.id, volume: newVal)
            }

            Text("\(AudioMixerLogic.volumePercentage(effectiveValue))%")
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(app.isMuted ? .red.opacity(0.85) : .white.opacity(0.50))
                .frame(width: 32, alignment: .trailing)

            Button {
                audioMixer.toggleAppMute(appID: app.id)
            } label: {
                Image(systemName: app.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(app.isMuted ? .red : .white.opacity(0.60))
                    .frame(width: 22, height: 22)
                    .background(
                        app.isMuted ? Color.red.opacity(0.18) : Color.white.opacity(0.06),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .help(app.isMuted ? "\(app.name) sesini aç" : "\(app.name) sesini kapat")
        }
        .padding(.vertical, 2)
    }
}

/// Slim, touch-responsive capsule slider matching NotchFlow's scrubber aesthetic.
private struct VolumeBarSlider: View {
    let value: Float
    let accentColor: Color
    let onChange: (Float) -> Void

    var body: some View {
        GeometryReader { geo in
            let progress = CGFloat(AudioMixerLogic.clampVolume(value))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(height: 4)
                Capsule()
                    .fill(accentColor.opacity(0.92))
                    .frame(width: max(4, geo.size.width * progress), height: 4)
            }
            .frame(height: 16)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let pct = Float(min(1.0, max(0.0, gesture.location.x / max(geo.size.width, 1))))
                        onChange(pct)
                    }
            )
        }
        .frame(height: 16)
    }
}
