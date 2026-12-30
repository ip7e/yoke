@testable import AppBundle
import AppKit
import Common
import HotKey
import Testing

@MainActor
@Suite(.serializedGlobally)
struct YokeTest {
    init() {
        setUpWorkspacesForTests()
        yokeAfterActions = [:]
    }

    @Test func testYokeModeCanBeEnteredAndExitedWithCmdEsc() {
        injectYokeBindingsIntoConfig()
        assertEquals(bindingNotations(mode: mainModeId), ["cmd-esc"])
        assertEquals(bindingNotations(mode: "yoke"), ["cmd-esc", "enter", "esc"])
    }

    @Test func testSameKeyRunsTheActionOfItsOwnMode() {
        var fired: [String] = []
        addBinding(toMode: mainModeId, key: .escape, modifiers: .command, commands: nil) { fired.append("enter yoke") }
        addBinding(toMode: "yoke", key: .escape, modifiers: .command, commands: nil) { fired.append("exit yoke") }

        yokeAfterBinding(mode: mainModeId, "cmd-esc")
        yokeAfterBinding(mode: "yoke", "cmd-esc")
        yokeAfterBinding(mode: "yoke", "cmd-c")

        assertEquals(fired, ["enter yoke", "exit yoke"])
    }

    @Test func testCtrlMakesADifferentKeyCombo() {
        let c = UInt16(Key.c.carbonKeyCode)
        yokeSetRegisteredKeys([YokeKeyCombo(keyCode: c, flags: [])])
        defer { yokeSetRegisteredKeys([]) }

        assertEquals(yokeCheckRegisteredKey(YokeKeyCombo(keyCode: c, flags: [])), true)
        assertEquals(yokeCheckRegisteredKey(YokeKeyCombo(keyCode: c, flags: .maskAlphaShift)), true)
        assertEquals(yokeCheckRegisteredKey(YokeKeyCombo(keyCode: c, flags: .maskControl)), false)
    }

    @Test func testOnboardingKeyMonitorsCanBeRemoved() {
        installOnboardingKeyMonitors()
        assertEquals(areOnboardingKeyMonitorsInstalled, true)
        removeOnboardingKeyMonitors()
        assertEquals(areOnboardingKeyMonitorsInstalled, false)
    }

    @Test func testInlineConfigHasNoErrorsOrWarnings() {
        let result = readConfig(forceConfigUrl: nil).parseConfigResult
        assertEquals(result.errors, [])
        assertEquals(result.warnings, [])
        assertEquals(result.config.onWindowDetected.count, 1)
        assertEquals(result.config.gaps.inner.horizontal, .constant(10))
    }

    @Test func testReloadConfigKeepsYokeBindings() async {
        let result = await reloadConfig_nonCancellable(forceConfigUrl: defaultConfigUrl)
        assertEquals(result.isOk, true)
        assertEquals(bindingNotations(mode: mainModeId), ["cmd-esc"])
        assertEquals(bindingNotations(mode: "yoke"), ["cmd-esc", "enter", "esc"])
    }

    @Test func testYokeCommandsParse() {
        for cmd in [
            "focus up", "move left", "join-with down", "resize smart +150", "resize smart -60", "layout floating tiling",
            "layout tiles accordion", "layout horizontal vertical", "workspace 9", "move-node-to-workspace 1", "mode yoke",
        ] {
            assertEquals(parseYokeCommand(cmd) != nil, true, additionalMsg: cmd)
        }
    }

    @Test func testMergeStacksWindowsIntoOneAccordion() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
            assertEquals(TestWindow.new(id: 3, parent: $0).focusWindow(), true)
        }

        await parseYokeCommand("join-with left").orDie().run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_accordion([.window(2), .window(3)])]))

        assertEquals(Window.get(byId: OpaqueWindowId(1))?.focusWindow(), true)
        await parseYokeCommand("join-with right").orDie().run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([.v_accordion([.window(2), .window(3), .window(1)])]))
    }

    private func bindingNotations(mode: String) -> [String] {
        (config.modes[mode]?.bindings.values.map(\.descriptionWithKeyNotation) ?? []).sorted()
    }
}
