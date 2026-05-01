import HealthKit

/// Handles HealthKit authorization and rolling health context reads.
final class HealthKitManager {
    private let store = HKHealthStore()

    private var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = []
        let ids: [HKQuantityTypeIdentifier] = [
            .heartRate, .restingHeartRate, .vo2Max, .activeEnergyBurned
        ]
        for id in ids {
            if let t = HKObjectType.quantityType(forIdentifier: id) { types.insert(t) }
        }
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleep)
        }
        return types
    }

    func requestAuthorization(completion: @escaping (Bool) -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else {
            completion(false)
            return
        }
        let writeTypes: Set<HKSampleType> = [
            HKObjectType.workoutType()
        ]
        store.requestAuthorization(toShare: writeTypes, read: readTypes) { ok, _ in
            completion(ok)
        }
    }

    // MARK: - Weekly health context

    func weeklyHealthContext() async -> [String: Any] {
        var result: [String: Any] = [:]

        if let sleepAvg = await avgSleepHours(nights: 7) {
            result["sleep_avg_hours"] = sleepAvg
        }
        if let sleepLast = await lastNightSleepHours() {
            result["sleep_last_night_hours"] = sleepLast
        }
        if let rhr = await avgRestingHR(days: 7) {
            result["resting_hr_avg"] = rhr
        }
        if let vo2 = await latestVO2Max() {
            result["vo2max"] = vo2
        }
        return result
    }

    // MARK: - Sleep helpers

    /// Returns a predicate that restricts samples to Apple Health's own aggregated source,
    /// avoiding double-counting when iPhone and Watch both record sleep/HR independently.
    private var appleHealthSourcePredicate: NSPredicate {
        HKQuery.predicateForObjects(from: [HKSource.default()])
    }

    private func avgSleepHours(nights: Int) async -> Double? {
        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return nil }
        let start    = Calendar.current.date(byAdding: .day, value: -nights, to: .now)!
        let timePred = HKQuery.predicateForSamples(withStart: start, end: .now)
        let pred     = NSCompoundPredicate(andPredicateWithSubpredicates: [timePred, appleHealthSourcePredicate])
        let asleepValues: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue,
        ]

        let samples: [HKCategorySample]? = try? await withCheckedThrowingContinuation { cont in
            let q = HKSampleQuery(sampleType: sleepType, predicate: pred,
                                  limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, s, e in
                if let e { cont.resume(throwing: e) } else { cont.resume(returning: s as? [HKCategorySample]) }
            }
            store.execute(q)
        }

        guard let samples else { return nil }

        // Group by calendar day, sum asleep duration per night
        var nightTotals: [String: Double] = [:]
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        for s in samples where asleepValues.contains(s.value) {
            let key = fmt.string(from: s.startDate)
            nightTotals[key, default: 0] += s.endDate.timeIntervalSince(s.startDate)
        }
        guard !nightTotals.isEmpty else { return nil }
        let totalHours = nightTotals.values.reduce(0, +) / 3600
        return (totalHours / Double(nightTotals.count) * 10).rounded() / 10
    }

    private func lastNightSleepHours() async -> Double? {
        let start    = Calendar.current.date(byAdding: .hour, value: -36, to: .now)!
        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return nil }
        let timePred = HKQuery.predicateForSamples(withStart: start, end: .now)
        let pred     = NSCompoundPredicate(andPredicateWithSubpredicates: [timePred, appleHealthSourcePredicate])
        let asleepValues: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue,
        ]
        let samples: [HKCategorySample]? = try? await withCheckedThrowingContinuation { cont in
            let q = HKSampleQuery(sampleType: sleepType, predicate: pred,
                                  limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, s, e in
                if let e { cont.resume(throwing: e) } else { cont.resume(returning: s as? [HKCategorySample]) }
            }
            store.execute(q)
        }
        guard let samples else { return nil }
        let total = samples.filter { asleepValues.contains($0.value) }
            .reduce(0.0) { $0 + $1.endDate.timeIntervalSince($1.startDate) }
        guard total > 0 else { return nil }
        return (total / 3600 * 10).rounded() / 10
    }

    // MARK: - Resting HR

    private func avgRestingHR(days: Int) async -> Int? {
        guard let type = HKObjectType.quantityType(forIdentifier: .restingHeartRate) else { return nil }
        let start = Calendar.current.date(byAdding: .day, value: -days, to: .now)!
        let pred  = HKQuery.predicateForSamples(withStart: start, end: .now)
        let stats: HKStatistics? = try? await withCheckedThrowingContinuation { cont in
            let q = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: pred,
                                     options: .discreteAverage) { _, s, e in
                if let e { cont.resume(throwing: e) } else { cont.resume(returning: s) }
            }
            store.execute(q)
        }
        guard let avg = stats?.averageQuantity()?.doubleValue(for: .init(from: "count/min")) else { return nil }
        return Int(avg.rounded())
    }

    // MARK: - VO2 max

    private func latestVO2Max() async -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: .vo2Max) else { return nil }
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
        let sample: HKQuantitySample? = try? await withCheckedThrowingContinuation { cont in
            let q = HKSampleQuery(sampleType: type, predicate: nil, limit: 1,
                                  sortDescriptors: [sort]) { _, s, e in
                if let e { cont.resume(throwing: e) } else { cont.resume(returning: s?.first as? HKQuantitySample) }
            }
            store.execute(q)
        }
        // VO2 max unit: ml/(kg·min)
        return sample?.quantity.doubleValue(for: HKUnit(from: "ml/kg*min"))
    }
}
