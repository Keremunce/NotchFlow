import NotchFlowCore
import SwiftUI

/// Focus timer view for BRAC / Pomodoro sessions (5/25/50/90m) with automatic blue break phase.
struct FocusView: View {
    @ObservedObject var focusStore: FocusStore
    @ObservedObject var windowController: NotchWindowController

    @State private var draftGoal: String = ""
    @SwiftUI.FocusState private var isGoalFieldFocused: Bool

    private let breakBlue = Color(red: 0.25, green: 0.64, blue: 1.0)

    private var activeAccent: Color {
        focusStore.isOnBreak ? breakBlue : Color.orange
    }

    var body: some View {
        HStack(spacing: 12) {
            focusColumn
        }
        .onAppear {
            draftGoal = focusStore.focus.goalText
        }
        .onChange(of: isGoalFieldFocused) { _, focused in
            windowController.isEditingText = focused
            if !focused {
                focusStore.updateGoalText(draftGoal)
            }
        }
    }

    private var focusColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                ForEach(FocusPreset.allCases) { preset in
                    let isSelected = focusStore.focus.preset == preset
                    Button {
                        focusStore.selectPreset(preset)
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.68))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6.5)
                            .background(
                                isSelected ? activeAccent.opacity(0.88) : Color.white.opacity(0.075),
                                in: Capsule()
                            )
                            .overlay(Capsule().stroke(Color.white.opacity(isSelected ? 0.18 : 0.08), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                // Phase / break badge showing proportional break length or active Break state
                HStack(spacing: 4) {
                    if focusStore.isOnBreak {
                        Circle()
                            .fill(breakBlue)
                            .frame(width: 5.5, height: 5.5)
                        Text("Mola")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(breakBlue)
                    } else {
                        Text("+\(focusStore.focus.preset.breakMinutes)m mola")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    focusStore.isOnBreak ? breakBlue.opacity(0.16) : Color.white.opacity(0.055),
                    in: Capsule()
                )
                .overlay(
                    Capsule().stroke(
                        focusStore.isOnBreak ? breakBlue.opacity(0.32) : Color.white.opacity(0.07),
                        lineWidth: 0.7
                    )
                )
            }

            TextField("Tek hedef (örn. Proje adı)", text: $draftGoal)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 0.7))
                .focused($isGoalFieldFocused)
                .onSubmit {
                    focusStore.updateGoalText(draftGoal)
                    isGoalFieldFocused = false
                }

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.12), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: focusStore.focusProgress)
                        .stroke(activeAccent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.4), value: focusStore.focusProgress)
                }
                .frame(width: 30, height: 30)

                Text(focusStore.justFinishedCycle ? "Mola Bitti!" : focusStore.formattedRemaining)
                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                    .foregroundStyle(
                        focusStore.justFinishedCycle
                            ? .green
                            : (focusStore.isOnBreak ? breakBlue : .white)
                    )

                Spacer()

                Button {
                    focusStore.updateGoalText(draftGoal)
                    isGoalFieldFocused = false
                    focusStore.toggleFocusRunning()
                } label: {
                    Image(systemName: focusStore.focus.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(activeAccent, in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    isGoalFieldFocused = false
                    focusStore.resetFocus()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help(focusStore.isOnBreak ? "Molayı geç ve odağa dön" : "Sıfırla")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
