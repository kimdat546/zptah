import XCTest
import ZptahUI
import ZptahWire

final class PairingTests: XCTestCase {
    private let workspace: [String: Any] = ["projects": [["id": "p1", "name": "storefront", "path": "~/code/storefront"]]]

    private func read(projects: Any, monos: Any) -> PhoneSelection {
        Wire.selection([
            "projects": projects, "monos": monos,
            "available": [
                "projects": [["ref": "r1", "id": "p1", "name": "storefront", "shared": true], ["ref": "r2", "id": "p2", "name": "notes", "shared": true],
                             ["ref": "r3", "name": "infra", "shared": false]],
                "monos": [["ref": "m1", "id": "mono1", "name": "Pixel", "shared": true]],
            ],
        ], workspace: workspace)
    }

    func testReadsWhatIsShared() {
        let selection = read(projects: ["p1", "p2"], monos: NSNull())
        XCTAssertEqual(selection.projects.map(\.id), ["p1", "p2", "r3"])
        XCTAssertEqual(selection.projects.map(\.picked), [true, true, false])
        XCTAssertEqual(selection.projects[0].note, "~/code/storefront")
        XCTAssertFalse(selection.shareNewProjects)
        XCTAssertNil(selection.grantedMonos)
        XCTAssertTrue(Wire.change(selection).params.isEmpty)
    }

    func testOnlyTheChangedGroupIsSentAndUnlistedIdsStay() {
        var selection = read(projects: ["p1", "p2", "closed"], monos: NSNull())
        selection.projects[1].picked = false
        let params = Wire.change(selection).params
        XCTAssertEqual(params["projects"] as? [String], ["p1", "closed"])
        XCTAssertNil(params["monos"])
    }

    func testTurningNewProjectsOffSendsTheList() {
        var selection = read(projects: NSNull(), monos: NSNull())
        XCTAssertTrue(selection.shareNewProjects)
        XCTAssertTrue(Wire.change(selection).params.isEmpty)
        selection.shareNewProjects = false
        XCTAssertEqual(Wire.change(selection).params["projects"] as? [String], ["p1", "p2"])
    }

    func testAddingNamesTheComputersHandleAndSaysThatItWidens() {
        var selection = read(projects: ["p1", "p2", "closed"], monos: ["mono1"])
        selection.projects[1].picked = false
        XCTAssertFalse(Wire.change(selection).widens)
        selection.projects[2].picked = true
        let (params, widens) = Wire.change(selection)
        XCTAssertTrue(widens)
        XCTAssertEqual(params["projects"] as? [String], ["p1", "closed"], "a handle is not an id")
        XCTAssertEqual(params["addProjects"] as? [String], ["r3"])
        XCTAssertNil(params["monos"])
        XCTAssertNil(params["addMonos"])
    }

    func testEverythingAndNewOnesIsNullAndWidens() {
        var selection = read(projects: ["p1", "p2"], monos: ["mono1"])
        selection.shareNewMonos = true
        let (params, widens) = Wire.change(selection)
        XCTAssertTrue(widens)
        XCTAssertTrue(params["monos"] is NSNull)
        XCTAssertNil(params["projects"])
        // One left out means a list, whatever the switch says.
        selection.monos[0].picked = false
        XCTAssertEqual(Wire.change(selection).params["monos"] as? [String], [])
        XCTAssertFalse(Wire.change(selection).widens)
    }

    func testTakingAMonoAwayFromEverythingOnlyNarrows() {
        var selection = read(projects: NSNull(), monos: NSNull())
        selection.monos[0].picked = false
        XCTAssertEqual(Wire.change(selection).params["monos"] as? [String], [])
        XCTAssertFalse(Wire.change(selection).widens)
    }
}
