import Foundation

/// What a numeric field measures. Values are always stored in the SI unit named here.
public enum UnitKind: String, Codable, Sendable, CaseIterable {
    case temperature   // °C
    case flow          // m³/s
    case stage         // m (gauge height)
    case snowDepth     // cm
    case distance      // m
    case elevation     // m
    case duration      // s
    case length        // cm (fish length)
    case mass          // kg
    case speed         // m/s
    case none
}

public enum MeasurementSystemChoice: Sendable { case metric, us }

/// Conversions in and out of the stored SI units.
public enum Units {
    public static func fahrenheit(fromCelsius c: Double) -> Double { c * 9 / 5 + 32 }
    public static func celsius(fromFahrenheit f: Double) -> Double { (f - 32) * 5 / 9 }
    public static func cubicMetresPerSecond(fromCubicFeetPerSecond cfs: Double) -> Double { cfs * 0.028316846592 }
    public static func cubicFeetPerSecond(fromCubicMetresPerSecond cms: Double) -> Double { cms / 0.028316846592 }
    public static func metres(fromFeet ft: Double) -> Double { ft * 0.3048 }
    public static func centimetres(fromInches inches: Double) -> Double { inches * 2.54 }

    /// Decimals a value of `kind` gets in a sentence: whole degrees, feet or metres of
    /// elevation, and snow depth ("3,906.7 feet" of climbing reads as false precision); one
    /// decimal for the rest ("13.3 mi", "6.8 h", a 20.5 in trout).
    public static func sentenceDigits(_ kind: UnitKind) -> ClosedRange<Int> {
        switch kind {
        case .temperature, .elevation, .snowDepth: 0...0
        default: 0...1
        }
    }

    /// A stored SI value as a sentence shows it: "3,907 ft", "13.3 mi".
    public static func sentence(_ value: Double, _ kind: UnitKind, system: MeasurementSystemChoice) -> String {
        let d = display(value, kind, system: system)
        return "\(d.value.formatted(.number.precision(.fractionLength(sentenceDigits(kind))))) \(d.symbol)"
    }

    /// Display value and unit symbol for a stored SI value.
    public static func display(_ value: Double, _ kind: UnitKind, system: MeasurementSystemChoice) -> (value: Double, symbol: String) {
        switch (kind, system) {
        case (.temperature, .metric): return (value, "°C")
        case (.temperature, .us): return (fahrenheit(fromCelsius: value), "°F")
        case (.flow, .metric): return (value, "m³/s")
        case (.flow, .us): return (cubicFeetPerSecond(fromCubicMetresPerSecond: value), "ft³/s")
        case (.stage, .metric), (.elevation, .metric): return (value, "m")
        case (.stage, .us), (.elevation, .us): return (value / 0.3048, "ft")
        case (.snowDepth, .metric), (.length, .metric): return (value, "cm")
        case (.snowDepth, .us), (.length, .us): return (value / 2.54, "in")
        case (.distance, .metric): return (value / 1000, "km")
        case (.distance, .us): return (value / 1609.344, "mi")
        case (.duration, _): return (value / 3600, "h")
        case (.mass, .metric): return (value, "kg")
        case (.mass, .us): return (value / 0.45359237, "lb")
        case (.speed, .metric): return (value * 3.6, "km/h")
        case (.speed, .us): return (value * 2.2369362921, "mph")
        case (.none, _): return (value, "")
        }
    }

    /// Inverse of `display`: what the user typed, back to SI.
    public static func stored(fromDisplay value: Double, _ kind: UnitKind, system: MeasurementSystemChoice) -> Double {
        let one = display(1, kind, system: system).value
        if kind == .temperature {
            return system == .us ? celsius(fromFahrenheit: value) : value
        }
        return value / one
    }
}
