import XCTest
import SwiftUI
@testable import Loadout

/// Text has to stay readable in both appearances: 4.5:1, and 3:1 for controls.
final class ThemeTests: XCTestCase {
    private func channels(_ color: Color, dark: Bool) throws -> [Double] {
        let appearance = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
        var result: [Double] = []
        appearance.performAsCurrentDrawingAppearance {
            if let rgb = NSColor(color).usingColorSpace(.sRGB) {
                result = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map(Double.init)
            }
        }
        XCTAssertEqual(result.count, 3)
        return result
    }

    private func contrast(_ a: Color, _ b: Color, dark: Bool) throws -> Double {
        func luminance(_ color: Color) throws -> Double {
            let c = try channels(color, dark: dark).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        }
        let (x, y) = (try luminance(a), try luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private func check(_ text: [(String, Color)], on surfaces: [(String, Color)], atLeast minimum: Double) throws {
        for dark in [true, false] {
            for (textName, color) in text {
                for (surfaceName, surface) in surfaces {
                    let ratio = try contrast(color, surface, dark: dark)
                    XCTAssertGreaterThanOrEqual(
                        ratio, minimum,
                        "\(textName) on \(surfaceName) is \(String(format: "%.2f", ratio)) in \(dark ? "dark" : "light")"
                    )
                }
            }
        }
    }

    private let surfaces: [(String, Color)] = [
        ("panel", Theme.panel), ("raised", Theme.raised), ("sunken", Theme.sunken),
        ("hover", Theme.hover), ("rowOn", Theme.rowOn), ("chip", Theme.chip),
    ]

    func testTextIsReadableOnEverySurface() throws {
        try check([
            ("text", Theme.text), ("textSecondary", Theme.textSecondary), ("textTertiary", Theme.textTertiary),
            ("accentText", Theme.accentText),
        ], on: surfaces, atLeast: 4.5)
        try check([("white", .white)], on: [("accent", Theme.accent)], atLeast: 4.5)
    }

    func testStatusTextIsReadable() throws {
        try check([("ok", Theme.ok), ("warn", Theme.warn), ("danger", Theme.danger)],
                  on: [("panel", Theme.panel), ("raised", Theme.raised), ("rowOn", Theme.rowOn)], atLeast: 4.5)
        try check([("warn", Theme.warn), ("text", Theme.text)], on: [("warnChip", Theme.warnChip)], atLeast: 4.5)
    }

    func testControlsStandOut() throws {
        try check([("switchOff", Theme.switchOff), ("focus", Theme.focus), ("okDot", Theme.okDot), ("warnDot", Theme.warnDot)],
                  on: [("panel", Theme.panel), ("sunken", Theme.sunken)], atLeast: 3)
        try check([("white knob", .white)], on: [("switchOff", Theme.switchOff), ("accent", Theme.accent)], atLeast: 3)
    }
}
