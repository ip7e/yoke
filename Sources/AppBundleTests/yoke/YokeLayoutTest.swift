@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct YokeLayoutTest {
    init() { setUpWorkspacesForTests() }

    @Test func testExactTitleBeatsOrder() {
        let saved = [window(1, "app", "one"), window(2, "app", "two")]
        let live = [window(11, "app", "two"), window(12, "app", "renamed")]
        assertEquals(matchWindows(saved: saved, live: live).all, [id(2): id(11), id(1): id(12)])
    }

    @Test func testNeverMatchesWindowsOfDifferentApps() {
        let match = matchWindows(saved: [window(1, "a", "same"), window(2, nil, "same")], live: [window(11, "b", "same"), window(12, nil, "same")])
        assertEquals(match.all, [:])
    }

    @Test func testTitleMatchSurvivesTitleChange() {
        let saved = [window(1, "app", "one"), window(2, "app", "two")]
        let first = matchWindows(saved: saved, live: [window(12, "app", "two")])
        let second = matchWindows(saved: saved, live: [window(11, "app", "other"), window(12, "app", "one")], previous: first.byTitle)
        assertEquals(second.all, [id(2): id(12), id(1): id(11)])
    }

    @Test func testOrderMatchIsCorrectedOnceTitlesLoad() {
        let saved = [window(1, "app", "one"), window(2, "app", "two")]
        let first = matchWindows(saved: saved, live: [window(11, "app", "")])
        assertEquals(first.all, [id(1): id(11)])
        let second = matchWindows(saved: saved, live: [window(11, "app", "two"), window(12, "app", "one")], previous: first.byTitle)
        assertEquals(second.all, [id(2): id(11), id(1): id(12)])
    }

    @Test func testRestoreAfterReboot() async throws {
        let a = Workspace.getOrCreate(byName: "a").apply {
            TestWindow.new(id: 1, parent: $0.rootTilingContainer)
            TilingContainer.newVTiles(parent: $0.rootTilingContainer, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        let b = Workspace.getOrCreate(byName: "b").apply {
            TestWindow.new(id: 4, parent: $0.floatingWindowsContainer)
        }
        let frame = CGRect(x: 100, y: 120, width: 400, height: 300)
        let layout = try roundTrip(YokeLayout(
            bootSessionId: "previous boot",
            world: PersistedWorld(isDie: false),
            windows: [1, 2, 3].map { SavedWindow(id: id($0), bundleId: "app", title: "", floatingFrame: nil) } +
                [SavedWindow(id: id(4), bundleId: "app", title: "", floatingFrame: frame)],
        ))
        assertEquals(layout.hasValidWindowIds, false)
        for window in a.allLeafWindowsRecursive + b.allLeafWindowsRecursive { window.unbindFromParent() }

        let startup = Workspace.getOrCreate(byName: "startup")
        assertEquals(startup.focusWorkspace(), true)
        TestWindow.new(id: 11, parent: startup.floatingWindowsContainer)
        TestWindow.new(id: 13, parent: startup.floatingWindowsContainer)
        try await layout.restore([id(1): id(11), id(3): id(13)], floatingFramesFor: nil)
        assertEquals(Window.get(byId: 11)?.nodeWorkspace?.name, "a")
        assertEquals(Window.get(byId: 13)?.nodeWorkspace?.name, "a")

        // In tests, Window.get finds only windows that are attached to a workspace
        for id: OpaqueWindowId in [11, 13] { Window.get(byId: id)?.bindAsFloatingWindow(to: startup) }
        TestWindow.new(id: 12, parent: startup.floatingWindowsContainer)
        let floating = TestWindow.new(id: 14, parent: startup.floatingWindowsContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: 10, height: 10))
        try await layout.restore([id(1): id(11), id(2): id(12), id(3): id(13), id(4): id(14)], floatingFramesFor: [id(2), id(4)])
        assertEquals(
            Workspace.getOrCreate(byName: "a").rootTilingContainer.layoutDescription,
            .h_tiles([.window(11), .v_tiles([.window(12), .window(13)])]),
        )
        assertEquals(floating.nodeWorkspace?.name, "b")
        assertEquals(floating.isFloating, true)
        assertEquals(try await floating.getAxRect(.cancellable)?.topLeftCorner, Point(x: 100, y: 120))
        assertEquals(floating.lastFloatingSize, frame.size)
    }

    @Test func testRestoreKeepsTiledWindowThatIsNotInTheLayout() async throws {
        let workspace = Workspace.getOrCreate(byName: "a")
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let layout = YokeLayout(bootSessionId: "", world: PersistedWorld(isDie: false), windows: [])
        try await layout.restore([:], floatingFramesFor: nil)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }

    @Test func testAlreadyPlacedFloatingWindowIsNotMovedAgain() async throws {
        let workspace = Workspace.getOrCreate(byName: "a")
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: Rect(topLeftX: 5, topLeftY: 6, width: 70, height: 80))
        let layout = YokeLayout(
            bootSessionId: "",
            world: PersistedWorld(isDie: false),
            windows: [SavedWindow(id: id(1), bundleId: "app", title: "", floatingFrame: CGRect(x: 100, y: 120, width: 400, height: 300))],
        )
        try await layout.restore([id(1): id(1)], floatingFramesFor: [])
        assertEquals(try await window.getAxRect(.cancellable)?.topLeftCorner, Point(x: 5, y: 6))
    }

    @Test func testSnapshotIsValidInTheSameLogin() throws {
        assertEquals(try roundTrip(YokeLayoutKeeper.shared.snapshot()).hasValidWindowIds, true)
    }
}

private func roundTrip(_ layout: YokeLayout) throws -> YokeLayout {
    try JSONDecoder().decode(YokeLayout.self, from: JSONEncoder().encode(layout))
}

@MainActor private func id(_ nativeId: UInt32) -> PersistedWindowId {
    PersistedWindowId(pid: TestApp.shared.pid, nativeId: nativeId)
}

@MainActor private func window(_ nativeId: UInt32, _ bundleId: String?, _ title: String) -> SavedWindow {
    SavedWindow(id: id(nativeId), bundleId: bundleId, title: title, floatingFrame: nil)
}
