import Foundation
import SwiftData
import JournalCore
import JournalStore
#if canImport(HealthKit)
import HealthKit
import CoreLocation
#endif

/// Apple Health workouts for a day (docs/plan.md, Capture → Workouts). Read-only. A workout's
/// GPS route goes into the device store as recorded fixes, so the track summary, the day's
/// place and trip camp matching use it exactly as if Waypoint had recorded it.
@MainActor
public enum HealthWorkouts {
    private static let importedKey = "importedWorkoutRoutes"

    nonisolated public static var isAvailable: Bool {
        #if canImport(HealthKit)
        HKHealthStore.isHealthDataAvailable()
        #else
        false
        #endif
    }

    #if canImport(HealthKit)
    private static let store = HKHealthStore()

    private static var readTypes: Set<HKObjectType> {
        [HKObjectType.workoutType(), HKSeriesType.workoutRoute(),
         HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
    }
    #endif

    /// Asks once; iOS shows nothing on later calls. Answers are private to the user, so a
    /// refusal looks the same as having no workouts.
    public static func requestAuthorization() async {
        #if canImport(HealthKit)
        guard isAvailable, IntelligenceSettings.load().useHealthWorkouts else { return }
        try? await store.requestAuthorization(toShare: [], read: readTypes)
        #endif
    }

    /// Workouts in `interval`, without importing their routes: for deciding whether a day
    /// gets an entry at all.
    public static func summaries(in interval: DateInterval) async -> [WorkoutSignal] {
        #if canImport(HealthKit)
        guard isAvailable, IntelligenceSettings.load().useHealthWorkouts else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [SortDescriptor(\.startDate)])
        guard let workouts = try? await query.result(for: store) else { return [] }
        // Whether each has a route, without reading it: "went somewhere" depends on it.
        var signals: [WorkoutSignal] = []
        for workout in workouts { signals.append(signal(for: workout, hasRoute: await hasRoute(workout))) }
        return signals
        #else
        return []
        #endif
    }

    /// The day's workouts, after importing the routes of any not imported yet.
    public static func workouts(for day: JournalDay, in context: ModelContext) async -> [WorkoutSignal] {
        #if canImport(HealthKit)
        guard isAvailable, IntelligenceSettings.load().useHealthWorkouts else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: day.interval.start, end: day.interval.end)
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [SortDescriptor(\.startDate)])
        guard let workouts = try? await query.result(for: store) else { return [] }

        var signals: [WorkoutSignal] = []
        var imported = Set(UserDefaults.standard.stringArray(forKey: importedKey) ?? [])
        for workout in workouts {
            let points = await route(of: workout)
            let id = workout.uuid.uuidString
            if !points.isEmpty, !imported.contains(id) {
                for location in points {
                    context.insert(LocationSample(
                        timestamp: location.timestamp,
                        coordinate: Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
                        altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
                        horizontalAccuracy: location.horizontalAccuracy,
                        speed: location.speed >= 0 ? location.speed : nil,
                        isActivityRecording: true))
                }
                imported.insert(id)
            }
            signals.append(signal(for: workout, hasRoute: !points.isEmpty))
        }
        try? context.save()
        UserDefaults.standard.set(Array(imported.suffix(500)), forKey: importedKey)
        return signals
        #else
        return []
        #endif
    }

    #if canImport(HealthKit)
    private static func hasRoute(_ workout: HKWorkout) async -> Bool {
        let query = HKSampleQueryDescriptor(predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
                                            sortDescriptors: [], limit: 1)
        return !((try? await query.result(for: store)) ?? []).isEmpty
    }

    private static func route(of workout: HKWorkout) async -> [CLLocation] {
        let query = HKSampleQueryDescriptor(predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
                                            sortDescriptors: [])
        guard let routes = try? await query.result(for: store) else { return [] }
        var locations: [CLLocation] = []
        for route in routes {
            do {
                for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: store) {
                    locations.append(location)
                }
            } catch { continue }
        }
        return locations
    }

    private static func signal(for workout: HKWorkout, hasRoute: Bool) -> WorkoutSignal {
        let type = workout.workoutActivityType
        let distanceTypes: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling,
                                                        .distanceDownhillSnowSports, .distanceSwimming,
                                                        .distanceCrossCountrySkiing, .distancePaddleSports,
                                                        .distanceRowing, .distanceSkatingSports]
        let distance = distanceTypes.lazy
            .compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }
            .first
        let ascent = (workout.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())
        let heart = workout.statistics(for: HKQuantityType(.heartRate))
        let bpm = HKUnit.count().unitDivided(by: .minute())
        // A walk is a hike when it climbs or goes long; a stroll round town is not.
        var kind = kind(for: type)
        if type == .walking, (ascent ?? 0) < 150, workout.duration < 2 * 3600 { kind = nil }
        return WorkoutSignal(
            kind: kind, name: name(for: type), start: workout.startDate, end: workout.endDate,
            distanceMetres: distance, elevationGainMetres: ascent,
            activeEnergyKcal: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
            averageHeartRate: heart?.averageQuantity()?.doubleValue(for: bpm),
            maxHeartRate: heart?.maximumQuantity()?.doubleValue(for: bpm),
            source: workout.sourceRevision.source.name, hasRoute: hasRoute,
            isIndoor: (workout.metadata?[HKMetadataKeyIndoorWorkout] as? NSNumber)?.boolValue)
    }

    /// Workout type → activity module (walks are narrowed in `signal`). Types with no
    /// module map to nil.
    static func kind(for type: HKWorkoutActivityType) -> ActivityKind? {
        switch type {
        case .hiking, .walking: .hiking
        case .cycling, .handCycling: .biking
        case .downhillSkiing, .snowboarding, .snowSports: .skiing
        // Apple has no backcountry type; tours are logged as cross-country skiing or hiking
        // (a hike becomes a tour in `ActivityInference` when its track has ski laps).
        case .crossCountrySkiing: .backcountrySkiing
        case .paddleSports, .rowing: .rafting
        case .fishing: .fishing
        default: nil
        }
    }

    static func name(for type: HKWorkoutActivityType) -> String {
        switch type {
        case .hiking: "Hiking"
        case .walking: "Walking"
        case .running: "Running"
        case .cycling: "Cycling"
        case .handCycling: "Hand cycling"
        case .downhillSkiing: "Downhill skiing"
        case .snowboarding: "Snowboarding"
        case .crossCountrySkiing: "Cross-country skiing"
        case .snowSports: "Snow sports"
        case .paddleSports: "Paddling"
        case .rowing: "Rowing"
        case .waterSports: "Water sports"
        case .surfingSports: "Surfing"
        case .fishing: "Fishing"
        case .swimming: "Swimming"
        case .climbing: "Climbing"
        default: "Workout"
        }
    }
    #endif
}
