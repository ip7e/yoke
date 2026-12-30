@testable import AppBundle
import AppKit
import Testing

struct FocusBorderTest {
    private let primary = CGRect(x: 0, y: 0, width: 1500, height: 900)
    private let left = CGRect(x: -1000, y: 200, width: 1000, height: 800)

    @Test func testFlipsWindowServerCoordinates() {
        let placement = BorderPlacement(windowFrame: CGRect(x: 100, y: 50, width: 600, height: 400), screens: [primary])
        assertEquals(placement?.screen, primary)
        assertEquals(placement?.border, CGRect(x: 100, y: 450, width: 600, height: 400))
    }

    @Test func testUsesTheScreenThatShowsMostOfTheWindow() {
        let placement = BorderPlacement(windowFrame: CGRect(x: -700, y: 100, width: 800, height: 300), screens: [primary, left])
        assertEquals(placement?.screen, left)
        assertEquals(placement?.border, CGRect(x: 300, y: 300, width: 800, height: 300))
    }

    @Test func testNoBorderForOffscreenWindow() {
        assertEquals(BorderPlacement(windowFrame: CGRect(x: 5000, y: 0, width: 100, height: 100), screens: [primary]), nil)
        assertEquals(BorderPlacement(windowFrame: .zero, screens: []), nil)
    }
}
