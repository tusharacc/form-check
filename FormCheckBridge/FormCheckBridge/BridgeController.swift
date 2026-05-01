import Foundation

/// Top-level coordinator — owns all subsystems and drives their lifecycle.
@MainActor
final class BridgeController: ObservableObject {
    @Published var serverAddress: String = "Starting…"
    @Published var workoutActive: Bool   = false
    @Published var lastHR: Int?          = nil
    @Published var lastEvent: String     = "Waiting for FormCheck…"

    let healthKit  = HealthKitManager()
    let workout    = WorkoutSession()
    private var server: BridgeServer?
    private let audio = AudioKeepAlive()

    func start() {
        audio.start()
        healthKit.requestAuthorization { [weak self] granted in
            guard let self else { return }
            Task { @MainActor in
                if granted {
                    self.lastEvent = "HealthKit authorized"
                } else {
                    self.lastEvent = "HealthKit authorization denied"
                }
            }
        }
        let srv = BridgeServer(controller: self)
        srv.start { [weak self] address in
            Task { @MainActor [weak self] in
                self?.serverAddress = address
            }
        }
        self.server = srv
    }

    func handleStartSession() async {
        lastEvent = "Starting Watch workout…"
        await workout.start()
        workoutActive = true
        lastEvent = "Workout started"
    }

    func handleStopSession() async {
        lastEvent = "Stopping Watch workout…"
        await workout.stop()
        workoutActive = false
        lastEvent = "Workout ended"
    }

    func currentHeartRate() -> Int? {
        let hr = workout.latestHeartRate
        Task { @MainActor [weak self] in
            self?.lastHR = hr
        }
        return hr
    }

    func sessionData() async -> [String: Any]? {
        return await workout.fetchCompletedWorkoutData()
    }

    func weeklyHealth() async -> [String: Any] {
        return await healthKit.weeklyHealthContext()
    }
}
