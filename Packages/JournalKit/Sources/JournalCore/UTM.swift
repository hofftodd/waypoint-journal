import Foundation

/// UTM → WGS84 latitude/longitude. Published camp lists print UTM (the Rogue atlas gives
/// `UTM N4722071 E0449765`), the app stores degrees (docs/plan.md, Nights).
public enum UTM {
    /// WGS84 ellipsoid and the UTM projection constants.
    static let semiMajorAxis = 6_378_137.0
    static let flattening = 1 / 298.257223563
    /// Scale on the central meridian.
    static let scaleFactor = 0.9996
    static let falseEasting = 500_000.0
    /// Northing of the equator in the southern hemisphere.
    static let falseNorthingSouth = 10_000_000.0

    /// Central meridian of a zone in degrees: zone 33 covers 12°–18° E, so its meridian is 15°.
    static func centralMeridian(zone: Int) -> Double { Double(zone) * 6 - 183 }

    /// The inverse transverse Mercator series (Snyder's UTM inverse, terms to e'⁴):
    /// good to about a metre.
    public static func coordinate(zone: Int, northernHemisphere: Bool,
                                  easting: Double, northing: Double) -> Coordinate {
        let e2 = flattening * (2 - flattening)
        let ep2 = e2 / (1 - e2)
        let x = easting - falseEasting
        let y = northing - (northernHemisphere ? 0 : falseNorthingSouth)

        // Footpoint latitude: the latitude on the central meridian 1 m of northing is worth.
        let m = y / scaleFactor
        let mu = m / (semiMajorAxis * (1 - e2 / 4 - 3 * e2 * e2 / 64 - 5 * e2 * e2 * e2 / 256))
        let e1 = (1 - (1 - e2).squareRoot()) / (1 + (1 - e2).squareRoot())
        let e1b = e1 * e1, e1c = e1b * e1, e1d = e1c * e1
        let φ1 = mu + (3 * e1 / 2 - 27 * e1c / 32) * sin(2 * mu)
            + (21 * e1b / 16 - 55 * e1d / 32) * sin(4 * mu)
            + 151 * e1c / 96 * sin(6 * mu)
            + 1097 * e1d / 512 * sin(8 * mu)

        let sinφ = sin(φ1), cosφ = cos(φ1), tanφ = sinφ / cosφ
        let c1 = ep2 * cosφ * cosφ
        let t1 = tanφ * tanφ
        let oneMinusE2Sin2 = 1 - e2 * sinφ * sinφ
        let n1 = semiMajorAxis / oneMinusE2Sin2.squareRoot()
        let r1 = semiMajorAxis * (1 - e2) / (oneMinusE2Sin2 * oneMinusE2Sin2.squareRoot())
        let d = x / (n1 * scaleFactor)
        let d2 = d * d

        let latitude = φ1 - (n1 * tanφ / r1) * d2 * (0.5
            - (5 + 3 * t1 + 10 * c1 - 4 * c1 * c1 - 9 * ep2) * d2 / 24
            + (61 + 90 * t1 + 298 * c1 + 45 * t1 * t1 - 252 * ep2 - 3 * c1 * c1) * d2 * d2 / 720)
        let longitude = centralMeridian(zone: zone) * .pi / 180 + (d / cosφ) * (1
            - (1 + 2 * t1 + c1) * d2 / 6
            + (5 - 2 * c1 + 28 * t1 - 3 * c1 * c1 + 8 * ep2 + 24 * t1 * t1) * d2 * d2 / 120)

        return Coordinate(latitude: latitude * 180 / .pi, longitude: longitude * 180 / .pi)
    }
}
