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
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .padding(.top, 4)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(FocusPreset.allCases) { preset in
                    let isSelected = focusStore.focus.preset == preset
                    Button {
                        focusStore.selectPreset(preset)
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .black : .white.opacity(0.70))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                isSelected ? Color.orange : Color.white.opacity(0.08),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            TextField("Tek hedef (örn. Proje adı)", text: $draftGoal)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .focused($isGoalFieldFocused)
                .onSubmit {
                    focusStore.updateGoalText(draftGoal)
                    isGoalFieldFocused = false
                }

            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.12), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: focusStore.focusProgress)
                        .stroke(Color.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.4), value: focusStore.focusProgress)
                }
                .frame(width: 24, height: 24)

                Text(focusStore.justCompletedFocus ? "Bitti!" : focusStore.formattedRemaining)
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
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
                        .frame(width: 26, height: 24)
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
                        .frame(width: 22, height: 24)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}
