import NotchFlowCore
import SwiftUI

/// Focus timer view for BRAC sessions (5/25/50/90m).
struct FocusView: View {
    @ObservedObject var focusStore: FocusStore
    @ObservedObject var windowController: NotchWindowController

    @State private var draftGoal: String = ""
    @SwiftUI.FocusState private var isGoalFieldFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            focusColumn
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
        .padding(.top, 8)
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
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? Color.orange.opacity(0.85) : Color.white.opacity(0.075),
                                in: Capsule()
                            )
                            .overlay(Capsule().stroke(Color.white.opacity(isSelected ? 0.16 : 0.08), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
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
                        .stroke(Color.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.4), value: focusStore.focusProgress)
                }
                .frame(width: 30, height: 30)

                Text(focusStore.justCompletedFocus ? "Bitti!" : focusStore.formattedRemaining)
                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                    .foregroundStyle(focusStore.justCompletedFocus ? .green : .white)

                Spacer()

                Button {
                    focusStore.updateGoalText(draftGoal)
                    isGoalFieldFocused = false
                    focusStore.toggleFocusRunning()
                } label: {
                    Image(systemName: focusStore.focus.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 32, height: 32)
                        .background(Color.orange, in: Circle())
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
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}
