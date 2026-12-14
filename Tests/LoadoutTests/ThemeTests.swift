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
        contrast(try channels(a, dark: dark), try channels(b, dark: dark))
    }

    private func contrast(_ a: [Double], _ b: [Double]) -> Double {
        func luminance(_ color: [Double]) -> Double {
            let c = color.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        }
        let (x, y) = (luminance(a), luminance(b))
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
        ("chrome", Theme.chrome), ("panel", Theme.panel), ("raised", Theme.raised),
        ("floating", Theme.floating), ("sunken", Theme.sunken),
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
                  on: [("panel", Theme.panel), ("raised", Theme.raised), ("floating", Theme.floating), ("rowOn", Theme.rowOn)], atLeast: 4.5)
        try check([("warn", Theme.warn), ("text", Theme.text)], on: [("warnChip", Theme.warnChip)], atLeast: 4.5)
    }

    func testControlsStandOut() throws {
        try check([("switchOff", Theme.switchOff), ("focus", Theme.focus), ("okDot", Theme.okDot), ("warnDot", Theme.warnDot)],
                  on: [("panel", Theme.panel), ("sunken", Theme.sunken)], atLeast: 3)
        try check([("white knob", .white)], on: [("switchOff", Theme.switchOff), ("accent", Theme.accent)], atLeast: 3)
    }

    /// What macOS draws for the sidebar's material over a white and a black window, measured
    /// from the screen on macOS 26. Text has to be readable over both.
    func testTextIsReadableOnGlass() throws {
        let measured: [(dark: Bool, glass: [Double])] = [
            (true, [135, 135, 135]), (true, [62, 50, 38]), (false, [217, 217, 217]), (false, [155, 142, 131]),
        ]
        for (dark, glass) in measured {
            let tinted = try layer(Theme.glassTint, over: glass.map { $0 / 255 }, dark: dark)
            for (name, fill) in [("bare", Color.clear), ("band", Theme.glassBand), ("hover", Theme.glassHover)] {
                let surface = try layer(fill, over: tinted, dark: dark)
                for (textName, text) in [("text", Theme.text), ("textSecondary", Theme.textSecondary), ("accentText", Theme.accentText)] {
                    let ratio = contrast(try channels(text, dark: dark), surface)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(textName) on \(name) glass over \(glass) is \(ratio)")
                }
            }
            let selected = try layer(Theme.glassSelected, over: tinted, dark: dark)
            XCTAssertGreaterThanOrEqual(contrast(try channels(Theme.text, dark: dark), selected), 4.5)
        }
    }

    private func layer(_ color: Color, over below: [Double], dark: Bool) throws -> [Double] {
        var alpha = 0.0
        try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
            alpha = Double(NSColor(color).usingColorSpace(.sRGB)?.alphaComponent ?? 0)
        }
        return zip(try channels(color, dark: dark), below).map { $0 * alpha + $1 * (1 - alpha) }
    }
}
