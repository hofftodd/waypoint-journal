import Testing
@testable import JournalCore

struct PlaceNamesTests {
    @Test func addressesAndPostcodesArentPlaces() {
        for name in ["97760", "97760-1234", "9810", "61065 Minaret Cir", "12B Frankton Road, Queenstown", "100 NW Wall St.", "2500 Highway 97"] {
            #expect(PlaceNames.isAddress(name), "\(name)")
        }
    }

    @Test func realPlacesAreKept() {
        for name in ["Smith Rock State Park", "Grey Butte Trail Connector", "7 Mile Creek", "49 North", "Highway 97", "Maupin City Park",
                     "Mt. Bachelor", "Fergburger", "Lake Mackenzie Hut", "10 Barrel Brewing", "Mile 12 Camp", "3 Sisters Trailhead Road", "Gore", ""] {
            #expect(!PlaceNames.isAddress(name), "\(name)")
        }
    }

    @Test func placesDropsAddressesAndRepeats() {
        #expect(PlaceNames.places(["Smith Rock State Park", "97760", "smith rock state park", "61065 Minaret Cir", "Terrebonne"])
                == ["Smith Rock State Park", "Terrebonne"])
    }
}
