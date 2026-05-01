import HealthKit

/// Manages an HKWorkoutSession on iPhone (iOS 17+) that mirrors to the paired Apple Watch.
/// Uses HKLiveWorkoutBuilder for real-time calorie accumulation and
/// HKAnchoredObjectQuery for continuous heart rate streaming from Watch.
final class WorkoutSession {
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var hrQuery: HKAnchoredObjectQuery?
    private var completedWorkout: HKWorkout?

    private(set) var latestHeartRate: Int?

    // MARK: - Start

    func start() async {
        let config = HKWorkoutConfiguration()
        config.activityType = .other
        config.locationType = .indoor

        do {
            // iOS 17+: HKWorkoutSession created on iPhone mirrors automatically to paired Watch
            let session = try HKWorkoutSession(healthStore: store, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(
                healthStore: store,
                workoutConfiguration: config
            )
            self.session = session
            self.builder = builder

            session.startActivity(with: .now)
            try await builder.beginCollection(at: .now)
            startHRQuery()
        } catch {
            print("[WorkoutSession] start failed: \(error)")
        }
    }

    // MARK: - Stop

    func stop() async {
        guard let session, let builder else { return }
        session.end()
        hrQuery.map { store.stop($0) }
        hrQuery = nil
        do {
            try await builder.endCollection(at: .now)
            completedWorkout = try await builder.finishWorkout()
        } catch {
            print("[WorkoutSession] stop failed: \(error)")
        }
        self.session = nil
        self.builder = nil
    }

    // MARK: - Heart rate streaming

    private func startHRQuery() {
        guard let hrType = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }
        let query = HKAnchoredObjectQuery(
            type: hrType,
            predicate: nil,
            anchor: nil,
            limit: HKObjectQueryNoLimit
        ) { [weak self] _, samples, _, _, _ in
            self?.processSamples(samples)
        }
        query.updateHandler = { [weak self] _, samples, _, _, _ in
            self?.processSamples(samples)
        }
        store.execute(query)
        hrQuery = query
    }

    private func processSamples(_ samples: [HKSample]?) {
        guard let samples = samples as? [HKQuantitySample], let last = samples.last else { return }
        let bpm = Int(last.quantity.doubleValue(for: .init(from: "count/min")))
        latestHeartRate = bpm
    }

    // MARK: - Post-session data

    func fetchCompletedWorkoutData() async -> [String: Any]? {
        guard let workout = completedWorkout else { return nil }

        let calories = workout.totalEnergyBurned?.doubleValue(for: .kilocalorie())
        let durationS = Int(workout.duration)
        let hrStats = await fetchHRStats(start: workout.startDate, end: workout.endDate)

        var result: [String: Any] = ["duration_s": durationS]
        if let cal = calories { result["calories"] = cal }
        if let avg = hrStats?.averageQuantity()?.doubleValue(for: .init(from: "count/min")) {
            result["avg_hr"] = Int(avg)
        }
        if let max = hrStats?.maximumQuantity()?.doubleValue(for: .init(from: "count/min")) {
            result["max_hr"] = Int(max)
        }
        return result
    }

    private func fetchHRStats(start: Date, end: Date) async -> HKStatistics? {
        guard let hrType = HKObjectType.quantityType(forIdentifier: .heartRate) else { return nil }
        let pred = HKQuery.predicateForSamples(withStart: start, end: end)
        return try? await withCheckedThrowingContinuation { cont in
            let q = HKStatisticsQuery(
                quantityType: hrType,
                quantitySamplePredicate: pred,
                options: [.discreteAverage, .discreteMax]
            ) { _, stats, err in
                if let err { cont.resume(throwing: err) } else { cont.resume(returning: stats) }
            }
            store.execute(q)
        }
    }
}
