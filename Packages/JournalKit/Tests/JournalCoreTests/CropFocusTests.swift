import Testing
@testable import JournalCore

struct CropFocusTests {
    typealias Box = CropFocus.Box

    @Test func aPortraitInAWideHeaderKeepsTheFace() {
        // A 1500 × 2000 portrait in a 600 × 220 header; the face is a fifth of the way down.
        let p = CropFocus.placement(imageWidth: 1500, imageHeight: 2000, frameWidth: 600, frameHeight: 220,
                                    focus: .init(x: 0.5, y: 0.2))
        #expect(p.width == 600 && p.height == 800)
        #expect(p.y == -50)                        // the face (y 160) sits at the header's middle
        // Cropped around the middle, the header showed 290...510: the face wasn't in it.
        let centred = CropFocus.placement(imageWidth: 1500, imageHeight: 2000, frameWidth: 600, frameHeight: 220, focus: nil)
        #expect(centred.y == -290)
    }

    @Test func thePhotoAlwaysCoversTheFrame() {
        for focus in [CropFocus.Point(x: 0, y: 0), .init(x: 1, y: 1), .init(x: 0.02, y: 0.97)] {
            let p = CropFocus.placement(imageWidth: 2000, imageHeight: 1500, frameWidth: 120, frameHeight: 120, focus: focus)
            #expect(p.x <= 0 && p.y <= 0)
            #expect(p.x + p.width >= 120 && p.y + p.height >= 120)
        }
        let p = CropFocus.placement(imageWidth: 0, imageHeight: 0, frameWidth: 120, frameHeight: 80, focus: nil)
        #expect(p.width == 120 && p.height == 80)
    }

    @Test func facesComeBeforeWhatStandsOut() {
        let face = Box(x: 0.6, y: 0.1, width: 0.2, height: 0.2)
        let rock = Box(x: 0.0, y: 0.6, width: 0.4, height: 0.4)
        #expect(CropFocus.focus(faces: [face], salient: [rock]) == .init(x: 0.7, y: 0.2))
        #expect(CropFocus.focus(faces: [], salient: [rock]) == .init(x: 0.2, y: 0.8))
        #expect(CropFocus.focus(faces: [], salient: []) == .centre)
    }

    @Test func twoPeopleAreBothKeptAndAPasserByIsnt() {
        let a = Box(x: 0.2, y: 0.2, width: 0.2, height: 0.2)
        let b = Box(x: 0.6, y: 0.3, width: 0.2, height: 0.2)
        let far = Box(x: 0.95, y: 0.9, width: 0.04, height: 0.04)
        let focus = CropFocus.focus(faces: [a, b, far], salient: [])
        #expect(abs(focus.x - 0.5) < 1e-9 && abs(focus.y - 0.35) < 1e-9)
    }
}
