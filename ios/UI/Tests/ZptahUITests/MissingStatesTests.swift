import XCTest
@testable import ZptahSampleData
@testable import ZptahUI

/// What a page says while it reads, when the read fails, and over what it read before.
@MainActor
final class MissingStatesTests: XCTestCase {
    private var backend: SampleBackend!
    private var store: AppStore { backend.store }

    override func setUp() async throws { backend = SampleBackend(delay: .zero) }

    // MARK: Changes

    func testChangesThatCouldNotBeReadAreNotTakenForNone() async {
        let project = store.project
        project.open(Samples.storefront)
        backend.sampleReadsFail = ["changes"]
        await store.loadChanges(Samples.storefront)
        guard case .failed(.unreadable) = project.changes else { return XCTFail("the failure is said") }
        XCTAssertNotNil(project.git.value, "the branch was read")
        await store.loadChanges(Samples.storefront)
        XCTAssertEqual(project.changes.value?.files.count, 3)
        XCTAssertNil(project.stale)
    }

    func testOlderChangesStayAndSaySo() async {
        let project = store.project
        project.open(Samples.storefront)
        await store.loadChanges(Samples.storefront)
        backend.sampleReadsFail = ["git"]
        await store.loadChanges(Samples.storefront)
        XCTAssertEqual(project.stale, .unreadable)
        XCTAssertEqual(project.changes.value?.files.count, 3)
        store.computer.status = .offline
        await store.loadChanges(Samples.storefront)
        XCTAssertEqual(project.stale, .offline)
        store.computer.status = .online
        await store.loadChanges(Samples.storefront)
        XCTAssertNil(project.stale)
        backend.sampleReadsFail = ["git"]
        await store.loadChanges(Samples.storefront)
        project.open(ProjectRef(projectId: "other", name: "other"))
        XCTAssertNil(project.stale, "another working copy starts again")
    }

    // MARK: Computers

    func testTheListOfComputersSaysWhyItIsOld() async {
        backend.sampleReadsFail = ["computers", "computers"]
        await backend.loadComputers()
        XCTAssertTrue(store.computers.isEmpty)
        XCTAssertEqual(store.computersProblem, ReadProblem("Studio Mac did not answer."))
        store.computers = Samples.computers
        await backend.loadComputers()
        XCTAssertNotNil(store.computersProblem, "an old list is not taken for a new one")
        await backend.loadComputers()
        XCTAssertNil(store.computersProblem)
    }

    func testWhatIsWorthTryingAgain() {
        XCTAssertEqual(ReadProblem(FileFailure.busy)?.canRetry, true)
        XCTAssertEqual(ReadProblem(FileFailure.binary)?.canRetry, false)
        XCTAssertEqual(ReadProblem(BackendError("No answer"))?.message, "No answer")
        XCTAssertNil(ReadProblem(CancellationError()), "a page that closed has no problem")
    }
}
