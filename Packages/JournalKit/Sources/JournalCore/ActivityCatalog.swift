import Foundation

/// The fields each activity records. Adding an activity means a new `ActivityKind` case and
/// a list here; the form, drafts and storage pick it up from these specs.
public enum ActivityCatalog {
    /// Fields the user fills that describe the place rather than the day, so research may
    /// fill them too (`FieldSpec.researchFills`). Fields fed by a provider (the water's
    /// name, the gauge) are covered by their source.
    public static let referenceFields: Set<String> = ["fishing.waterType", "rafting.grade"]

    public static func fields(for kind: ActivityKind) -> [FieldSpec] {
        common(kind) + specific(kind) + [
            FieldSpec("\(kind.rawValue).notes", "Notes", .longText, section: "Notes"),
        ]
    }

    /// Weather and companions, first in every activity.
    static func common(_ kind: ActivityKind) -> [FieldSpec] {
        let p = kind.rawValue
        return [
            FieldSpec("\(p).weather", "Weather", .text, source: .weatherSummary, section: "Day"),
            FieldSpec("\(p).airTempHigh", "High", .number(.temperature), source: .airTempHigh, section: "Day"),
            FieldSpec("\(p).airTempLow", "Low", .number(.temperature), source: .airTempLow, section: "Day"),
            FieldSpec("\(p).wind", "Wind", .text, source: .wind, section: "Day"),
            FieldSpec("\(p).companions", "With", .people, section: "Day"),
        ]
    }

    static func specific(_ kind: ActivityKind) -> [FieldSpec] {
        switch kind {
        case .home:
            return [
                FieldSpec("home.highlight", "Highlight", .text, section: "Day"),
                FieldSpec("home.places", "Out and about", .longText, source: .placesVisited, section: "Day"),
                FieldSpec("home.distance", "Distance walked", .number(.distance), source: .trackDistance, section: "Day"),
            ]
        case .fishing:
            return [
                FieldSpec("fishing.water", "River or lake", .text, source: .waterBody, section: "Water"),
                FieldSpec("fishing.waterType", "Water type", .choice(["River", "Stream", "Lake", "Sea", "Estuary"]), section: "Water"),
                FieldSpec("fishing.gauge", "Gauge", .text, source: .gaugeName, section: "Water"),
                FieldSpec("fishing.waterTemp", "Water temp", .number(.temperature), source: .waterTemp, section: "Water"),
                FieldSpec("fishing.flow", "Flow", .number(.flow), source: .waterFlow, section: "Water"),
                FieldSpec("fishing.stage", "Gauge height", .number(.stage), source: .waterStage, section: "Water"),
                FieldSpec("fishing.clarity", "Clarity", .choice(["Clear", "Slightly coloured", "Coloured", "Muddy"]), section: "Water"),
                FieldSpec("fishing.method", "Method", .choice(["Fly", "Spin", "Bait", "Troll", "Surf"]), section: "Fishing"),
                FieldSpec("fishing.catches", "Fish caught", .catches, section: "Fishing"),
                FieldSpec("fishing.hatch", "Hatch or bait seen", .text, section: "Fishing", placeholder: "e.g. caddis in the evening"),
                FieldSpec("fishing.whatWorked", "What worked", .longText, section: "Fishing"),
                FieldSpec("fishing.whatDidnt", "What didn't", .longText, section: "Fishing"),
                FieldSpec("fishing.guide", "Guide or outfitter", .text, section: "Fishing"),
            ]
        case .skiing:
            return [
                FieldSpec("skiing.resort", "Ski area", .text, source: .primaryPlace, section: "Snow"),
                FieldSpec("skiing.newSnow", "New snow (24 h)", .number(.snowDepth), source: .newSnow24h, section: "Snow"),
                FieldSpec("skiing.snowDepth", "Snow depth", .number(.snowDepth), source: .snowDepth, section: "Snow"),
                FieldSpec("skiing.snowStation", "Snow station", .text, source: .snowStation, section: "Snow"),
                FieldSpec("skiing.conditions", "Conditions", .choice(["Powder", "Packed powder", "Groomed", "Crud", "Spring", "Ice", "Slush"]), section: "Snow"),
                FieldSpec("skiing.visibility", "Visibility", .choice(["Bluebird", "Good", "Flat light", "Whiteout"]), section: "Snow"),
                FieldSpec("skiing.runs", "Runs", .integer, source: .skiRuns, section: "Skiing"),
                FieldSpec("skiing.vertical", "Vertical", .number(.elevation), source: .skiVertical, section: "Skiing"),
                FieldSpec("skiing.maxSpeed", "Top speed", .number(.speed), source: .maxSpeed, section: "Skiing"),
                FieldSpec("skiing.favoriteRun", "Best run", .text, section: "Skiing"),
                FieldSpec("skiing.gear", "Skis or board", .text, section: "Skiing"),
            ]
        case .backcountrySkiing:
            return [
                FieldSpec("backcountrySkiing.area", "Area", .text, source: .primaryPlace, section: "Tour", placeholder: "e.g. Tumalo Mountain"),
                FieldSpec("backcountrySkiing.route", "Route", .text, section: "Tour", placeholder: "e.g. up the skin track, down the NE bowl"),
                FieldSpec("backcountrySkiing.laps", "Laps", .integer, source: .tourLaps, section: "Tour"),
                FieldSpec("backcountrySkiing.skinVertical", "Skinned", .number(.elevation), source: .skinVertical, section: "Tour"),
                FieldSpec("backcountrySkiing.skinTime", "Time skinning", .number(.duration), source: .skinTime, section: "Tour"),
                FieldSpec("backcountrySkiing.descent", "Skied", .number(.elevation), source: .tourDescent, section: "Tour"),
                FieldSpec("backcountrySkiing.highPoint", "High point", .number(.elevation), source: .highPoint, section: "Tour"),
                FieldSpec("backcountrySkiing.distance", "Distance", .number(.distance), source: .trackDistance, section: "Tour"),
                FieldSpec("backcountrySkiing.maxSpeed", "Top speed", .number(.speed), source: .maxSpeed, section: "Tour"),
                FieldSpec("backcountrySkiing.heartRate", "Average heart rate (bpm)", .integer, source: .averageHeartRate, section: "Tour"),
                FieldSpec("backcountrySkiing.energy", "Active energy (kcal)", .integer, source: .activeEnergy, section: "Tour"),
                FieldSpec("backcountrySkiing.newSnow", "New snow (24 h)", .number(.snowDepth), source: .newSnow24h, section: "Snow"),
                FieldSpec("backcountrySkiing.snowDepth", "Snow depth", .number(.snowDepth), source: .snowDepth, section: "Snow"),
                FieldSpec("backcountrySkiing.snowStation", "Snow station", .text, source: .snowStation, section: "Snow"),
                FieldSpec("backcountrySkiing.conditions", "Conditions", .choice(["Powder", "Wind-affected", "Crust", "Corn", "Mank", "Ice"]), section: "Snow"),
                FieldSpec("backcountrySkiing.aspects", "Aspects skied", .text, section: "Snow", placeholder: "e.g. N, NE"),
                FieldSpec("backcountrySkiing.avalancheDanger", "Avalanche danger", .choice(AvalancheDanger.names), source: .avalancheDanger, section: "Avalanche"),
                FieldSpec("backcountrySkiing.avalancheProblems", "Avalanche problems", .text, source: .avalancheProblems, section: "Avalanche", placeholder: "e.g. wind slab on N–E aspects"),
                FieldSpec("backcountrySkiing.observations", "Observations", .longText, section: "Avalanche", placeholder: "Whumpfs, cracking, recent slides, pit results"),
                FieldSpec("backcountrySkiing.gear", "Skis or splitboard", .text, section: "Tour"),
            ]
        case .hiking:
            return [
                FieldSpec("hiking.trail", "Trail", .text, source: .trailName, section: "Trail"),
                FieldSpec("hiking.distance", "Distance", .number(.distance), source: .trackDistance, section: "Trail"),
                FieldSpec("hiking.elevationGain", "Elevation gain", .number(.elevation), source: .elevationGain, section: "Trail"),
                FieldSpec("hiking.highPoint", "High point", .number(.elevation), source: .highPoint, section: "Trail"),
                FieldSpec("hiking.movingTime", "Moving time", .number(.duration), source: .movingTime, section: "Trail"),
                FieldSpec("hiking.heartRate", "Average heart rate (bpm)", .integer, source: .averageHeartRate, section: "Trail"),
                FieldSpec("hiking.energy", "Active energy (kcal)", .integer, source: .activeEnergy, section: "Trail"),
                FieldSpec("hiking.trailConditions", "Trail conditions", .choice(["Dry", "Muddy", "Snow", "Ice", "Overgrown", "Washed out"]), section: "Trail"),
                FieldSpec("hiking.difficulty", "Difficulty", .choice(["Easy", "Moderate", "Hard", "Very hard"]), section: "Trail"),
                FieldSpec("hiking.wildlife", "Wildlife", .text, section: "Trail"),
                FieldSpec("hiking.hut", "Hut or campsite", .waypoints([.hut, .campsite, .lodging]), source: .overnightStop, section: "Trail"),
            ]
        case .biking:
            return [
                FieldSpec("biking.route", "Route", .text, source: .trailName, section: "Ride"),
                FieldSpec("biking.indoor", "Indoor", .toggle, source: .indoorWorkout, section: "Ride"),
                FieldSpec("biking.bike", "Bike", .choice(["Road", "Gravel", "Mountain", "E-bike", "Touring", "Hybrid"]), section: "Ride"),
                FieldSpec("biking.surface", "Surface", .choice(["Paved", "Gravel", "Singletrack", "Mixed"]), section: "Ride"),
                FieldSpec("biking.distance", "Distance", .number(.distance), source: .trackDistance, section: "Ride"),
                FieldSpec("biking.elevationGain", "Climbing", .number(.elevation), source: .elevationGain, section: "Ride"),
                FieldSpec("biking.highPoint", "High point", .number(.elevation), source: .highPoint, section: "Ride"),
                FieldSpec("biking.movingTime", "Moving time", .number(.duration), source: .movingTime, section: "Ride"),
                FieldSpec("biking.averageSpeed", "Average speed", .number(.speed), source: .averageSpeed, section: "Ride"),
                FieldSpec("biking.maxSpeed", "Top speed", .number(.speed), source: .maxSpeed, section: "Ride"),
                FieldSpec("biking.heartRate", "Average heart rate (bpm)", .integer, source: .averageHeartRate, section: "Ride"),
                FieldSpec("biking.energy", "Active energy (kcal)", .integer, source: .activeEnergy, section: "Ride"),
                FieldSpec("biking.stops", "Stops", .longText, source: .placesVisited, section: "Ride", placeholder: "Cafés, viewpoints, towns"),
                FieldSpec("biking.mechanicals", "Mechanicals", .text, section: "Ride", placeholder: "Flats, repairs"),
                FieldSpec("biking.overnight", "Stayed at", .waypoints([.lodging, .campsite]), source: .overnightStop, section: "Overnight"),
                FieldSpec("biking.dayOfTrip", "Day of trip", .integer, section: "Overnight"),
                FieldSpec("biking.rental", "Rental or shop", .text, section: "Ride"),
            ]
        case .rafting:
            return [
                FieldSpec("rafting.river", "River", .text, source: .waterBody, section: "River"),
                FieldSpec("rafting.section", "Section", .text, section: "River", placeholder: "e.g. Shotover canyon"),
                FieldSpec("rafting.putIn", "Put-in", .text, section: "River"),
                FieldSpec("rafting.takeOut", "Take-out", .text, section: "River"),
                FieldSpec("rafting.gauge", "Gauge", .text, source: .gaugeName, section: "River"),
                FieldSpec("rafting.flow", "Flow", .number(.flow), source: .waterFlow, section: "River"),
                FieldSpec("rafting.waterTemp", "Water temp", .number(.temperature), source: .waterTemp, section: "River"),
                FieldSpec("rafting.grade", "Grade", .choice(["I", "II", "III", "IV", "V"]), section: "River"),
                FieldSpec("rafting.distance", "Distance", .number(.distance), source: .trackDistance, section: "Trip"),
                FieldSpec("rafting.time", "Time on water", .number(.duration), source: .movingTime, section: "Trip"),
                FieldSpec("rafting.craft", "Craft", .choice(["Raft", "Kayak", "Packraft", "Inflatable kayak", "Canoe"]), section: "Trip"),
                FieldSpec("rafting.role", "Role", .choice(["Paddler", "Oarsman", "Guide", "Passenger"]), section: "Trip"),
                FieldSpec("rafting.outfitter", "Outfitter or guide", .text, section: "Trip"),
                FieldSpec("rafting.rapids", "Rapids", .waypoints([.rapid, .scout, .portage, .swim]), source: .waypoints, section: "Rapids"),
                FieldSpec("rafting.campsite", "Camp", .waypoints([.campsite, .lodging]), source: .overnightStop, section: "Camp"),
                FieldSpec("rafting.dayOfTrip", "Day of trip", .integer, section: "Trip"),
                FieldSpec("rafting.swims", "Swims", .integer, section: "Trip"),
            ]
        case .camping:
            return [
                FieldSpec("camping.campsite", "Campsite", .waypoints([.campsite]), source: .overnightStop, section: "Camp"),
                FieldSpec("camping.siteType", "Kind of site", .choice(["Developed campground", "DOC campsite", "Dispersed", "Backcountry", "River camp", "Beach", "Hut", "Holiday park"]), section: "Camp"),
                FieldSpec("camping.siteNumber", "Site", .text, section: "Camp", placeholder: "e.g. 14"),
                FieldSpec("camping.shelter", "Shelter", .choice(["Tent", "Campervan", "Rooftop tent", "Hammock", "Bivy", "Under the stars", "Hut"]), section: "Camp"),
                FieldSpec("camping.nightLow", "Overnight low", .number(.temperature), source: .airTempLow, section: "Camp"),
                FieldSpec("camping.water", "Water", .choice(["Tap", "Stream or river (treated)", "Carried in", "None"]), section: "Camp"),
                FieldSpec("camping.toilet", "Toilet", .choice(["Flush", "Long drop", "Groover / carry out", "None"]), section: "Camp"),
                FieldSpec("camping.fire", "Campfire", .toggle, section: "Camp"),
                FieldSpec("camping.cost", "Cost", .text, section: "Camp"),
                FieldSpec("camping.bugs", "Sandflies or bugs", .choice(["None", "Some", "Bad", "Unbearable"]), section: "Camp"),
                FieldSpec("camping.wouldReturn", "Would camp here again", .toggle, section: "Camp"),
            ]
        case .roadTrip:
            return [
                FieldSpec("roadTrip.route", "Route", .text, section: "Drive", placeholder: "e.g. Queenstown to Te Anau"),
                FieldSpec("roadTrip.vehicle", "Vehicle", .choice(["Car", "Campervan", "RV", "Motorbike", "Rental car"]), section: "Drive"),
                FieldSpec("roadTrip.distance", "Distance driven", .number(.distance), source: .trackDistance, section: "Drive"),
                FieldSpec("roadTrip.drivingTime", "Driving time", .number(.duration), source: .drivingTime, section: "Drive"),
                FieldSpec("roadTrip.stops", "Towns and stops", .longText, source: .placesVisited, section: "Drive"),
                FieldSpec("roadTrip.viewpoints", "Viewpoints", .waypoints([.viewpoint, .other]), source: .waypoints, section: "Drive"),
                FieldSpec("roadTrip.meals", "Meals", .longText, source: .foodPlaces, section: "Drive"),
                FieldSpec("roadTrip.roadConditions", "Roads", .choice(["Good", "Roadworks", "Gravel", "Snow or ice", "Closed or detour"]), section: "Drive"),
                FieldSpec("roadTrip.fuel", "Fuel or charging", .text, section: "Drive"),
                FieldSpec("roadTrip.overnight", "Stayed at", .waypoints([.lodging, .campsite]), source: .overnightStop, section: "Overnight"),
                FieldSpec("roadTrip.dayOfTrip", "Day of trip", .integer, section: "Overnight"),
            ]
        case .travel:
            return [
                FieldSpec("travel.places", "Places visited", .longText, source: .placesVisited, section: "Day"),
                FieldSpec("travel.meals", "Meals", .longText, source: .foodPlaces, section: "Day"),
                FieldSpec("travel.distance", "Distance walked", .number(.distance), source: .trackDistance, section: "Day"),
                FieldSpec("travel.highlight", "Highlight", .text, section: "Day"),
                FieldSpec("travel.transport", "Getting around", .choice(["Walking", "Car", "Bus", "Train", "Ferry", "Flight", "Bike"]), section: "Day"),
                FieldSpec("travel.overnight", "Stayed at", .waypoints([.lodging, .campsite]), source: .overnightStop, section: "Overnight"),
            ]
        }
    }
}
