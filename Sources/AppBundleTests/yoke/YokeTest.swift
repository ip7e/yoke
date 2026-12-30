@testable import AppBundle
import AppKit
import Common
import HotKey
import XCTest

@MainActor
final class YokeTest: XCTestCase {
    override func setUp() async throws {
        setUpWorkspacesForTests()
        yokeAfterActions = [:]
    }

    func testYokeModeCanBeEnteredAndExitedWithCmdEsc() {
        injectYokeBindingsIntoConfig()
        assertEquals(bindingNotations(mode: mainModeId), ["cmd-esc"])
        assertEquals(bindingNotations(mode: "yoke"), ["cmd-esc", "enter", "esc"])
    }

    func testSameKeyRunsTheActionOfItsOwnMode() {
        var fired: [String] = []
        addBinding(toMode: mainModeId, key: .escape, modifiers: .command, commands: nil) { fired.append("enter yoke") }
        addBinding(toMode: "yoke", key: .escape, modifiers: .command, commands: nil) { fired.append("exit yoke") }

        yokeAfterBinding(mode: mainModeId, "cmd-esc")
        yokeAfterBinding(mode: "yoke", "cmd-esc")
        yokeAfterBinding(mode: "yoke", "cmd-c")

        assertEquals(fired, ["enter yoke", "exit yoke"])
    }

    func testCtrlMakesADifferentKeyCombo() {
        let c = UInt16(Key.c.carbonKeyCode)
        yokeSetRegisteredKeys([YokeKeyCombo(keyCode: c, flags: [])])
        defer { yokeSetRegisteredKeys([]) }

        assertEquals(yokeCheckRegisteredKey(YokeKeyCombo(keyCode: c, flags: [])), true)
        assertEquals(yokeCheckRegisteredKey(YokeKeyCombo(keyCode: c, flags: .maskAlphaShift)), true)
        assertEquals(yokeCheckRegisteredKey(YokeKeyCombo(keyCode: c, flags: .maskControl)), false)
    }

    func testOnboardingKeyMonitorsCanBeRemoved() {
        installOnboardingKeyMonitors()
        assertEquals(areOnboardingKeyMonitorsInstalled, true)
        removeOnboardingKeyMonitors()
        assertEquals(areOnboardingKeyMonitorsInstalled, false)
    }

    private func bindingNotations(mode: String) -> [String] {
        (config.modes[mode]?.bindings.values.map(\.descriptionWithKeyNotation) ?? []).sorted()
    }
}
