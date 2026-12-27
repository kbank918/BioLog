import SwiftUI
import StrandDesign

/// Start, watch, pause and end a live workout, or add a past one.
///
/// `AppModel` publishes about once a second, so this small view is the only part of the Workouts page that
/// observes it.
struct WorkoutStartControl: View {
    let onAdd: () -> Void

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var live: LiveState
    @State private var showLiveWorkout = false
    @State private var showStartSport = false
    @State private var confirmingEnd = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let workout = model.activeWorkout {
                activeCard(workout)
                addButton(.secondary)
            } else if live.bonded {
                HStack(spacing: 10) {
                    NoopButton("Start workout", kind: .primary, fullWidth: true) { showStartSport = true }
                    addButton(.secondary)
                }
            } else {
                addButton(.primary)
                Text("Connect your strap to start a live workout.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            }
        }
        // Closing the live view only hides it: the workout keeps recording.
        .sheet(isPresented: $showLiveWorkout) {
            LiveWorkoutView(onClose: { showLiveWorkout = false })
                .environmentObject(model)
                .environmentObject(model.live)
        }
        .workoutSelectionCover(isPresented: $showStartSport) {
            StartWorkoutSheet { name in
                model.startWorkout(sport: name)
                showLiveWorkout = true
            }
        }
        .alert("End this workout?", isPresented: $confirmingEnd) {
            Button("Cancel", role: .cancel) { }
            Button("End workout", role: .destructive) { model.endWorkout() }
        } message: {
            Text("This stops recording and saves what's captured so far. It can't be resumed.")
        }
    }

    private func addButton(_ kind: NoopButtonKind) -> some View {
        NoopButton("Add workout", systemImage: "plus", kind: kind, fullWidth: true, action: onAdd)
    }

    private func activeCard(_ workout: AppModel.ActiveWorkout) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Circle().fill(workout.isPaused ? StrandPalette.textTertiary : StrandPalette.statusCritical)
                        .frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(WorkoutSource.displaySport(workout.sport)).font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary).lineLimit(1)
                    if workout.isPaused {
                        Text("Paused").font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    }
                    Spacer(minLength: 8)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(ActiveWorkoutClock.clock(Int(workout.elapsed(at: context.date))))
                            .font(StrandFont.number(20)).monospacedDigit()
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                HStack(spacing: 8) {
                    NoopButton(workout.isPaused ? "Resume" : "Pause", kind: .secondary, fullWidth: true) {
                        model.toggleWorkoutPause()
                    }
                    NoopButton("Open", kind: .secondary, fullWidth: true) { showLiveWorkout = true }
                    NoopButton("End", kind: .destructive, fullWidth: true) { confirmingEnd = true }
                }
            }
        }
    }
}
