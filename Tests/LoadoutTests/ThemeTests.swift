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

    private func contrast(_ a: [Double], _ b: [Double]) -> Double {
        func luminance(_ color: [Double]) -> Double {
            let c = color.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// What macOS draws for the window's material over a white and a black window, measured
    /// from the screen on macOS 26. Text has to be readable over both.
    private let glass: [(dark: Bool, color: [Double])] = [
        (true, [135, 135, 135]), (true, [62, 50, 38]), (false, [217, 217, 217]), (false, [155, 142, 131]),
    ]

    /// Surfaces are see-through, so each is a pile of layers, from the glass up.
    private func check(_ text: [(String, Color)], on surfaces: [(String, [Color])], atLeast minimum: Double) throws {
        for (dark, below) in glass {
            for (surfaceName, layers) in surfaces {
                let surface = try layers.reduce(below.map { $0 / 255 }) { try layer($1, over: $0, dark: dark) }
                for (textName, color) in text {
                    let ratio = contrast(try channels(color, dark: dark), surface)
                    XCTAssertGreaterThanOrEqual(
                        ratio, minimum,
                        "\(textName) on \(surfaceName) over \(below) is \(String(format: "%.2f", ratio)) in \(dark ? "dark" : "light")"
                    )
                }
            }
        }
    }

    private let surfaces: [(String, [Color])] = [
        ("panel", [Theme.panel]), ("chrome", [Theme.panel, Theme.chrome]), ("raised", [Theme.panel, Theme.raised]),
        ("sunken", [Theme.panel, Theme.sunken]), ("sunken in a card", [Theme.panel, Theme.raised, Theme.sunken]),
        ("hover", [Theme.panel, Theme.hover]), ("rowOn", [Theme.panel, Theme.rowOn]), ("chip", [Theme.panel, Theme.chip]),
        ("floating", [Theme.floating]), ("raised on floating", [Theme.floating, Theme.raised]),
        ("sunken on floating", [Theme.floating, Theme.sunken]),
    ]

    /// A tag or a picked segment, on a row that's on. Never holds the faintest text.
    private let stacked: [(String, [Color])] = [
        ("chip on a row", [Theme.panel, Theme.rowOn, Theme.chip]), ("hover on a row", [Theme.panel, Theme.rowOn, Theme.hover]),
        ("chip on floating", [Theme.floating, Theme.chip]), ("hover on floating", [Theme.floating, Theme.hover]),
    ]

    func testTextIsReadableOnEverySurface() throws {
        try check([
            ("text", Theme.text), ("textSecondary", Theme.textSecondary), ("textTertiary", Theme.textTertiary),
            ("accentText", Theme.accentText),
        ], on: surfaces, atLeast: 4.5)
        try check([("text", Theme.text), ("textSecondary", Theme.textSecondary), ("accentText", Theme.accentText)], on: stacked, atLeast: 4.5)
        try check([("white", .white)], on: [("accent", [Theme.accent]), ("accentHover", [Theme.accentHover])], atLeast: 4.5)
    }

    func testStatusTextIsReadable() throws {
        try check([("ok", Theme.ok), ("warn", Theme.warn), ("danger", Theme.danger)],
                  on: [("panel", [Theme.panel]), ("raised", [Theme.panel, Theme.raised]), ("floating", [Theme.floating]), ("rowOn", [Theme.panel, Theme.rowOn])], atLeast: 4.5)
        try check([("warn", Theme.warn), ("text", Theme.text)], on: [("warnChip", [Theme.warnChip])], atLeast: 4.5)
    }

    func testControlsStandOut() throws {
        try check([("switchOff", Theme.switchOff), ("focus", Theme.focus), ("okDot", Theme.okDot), ("warnDot", Theme.warnDot)],
                  on: [("panel", [Theme.panel]), ("sunken", [Theme.panel, Theme.sunken]), ("sunken on a row", [Theme.panel, Theme.rowOn, Theme.sunken])], atLeast: 3)
        try check([("white knob", .white)], on: [("switchOff", [Theme.switchOff]), ("accent", [Theme.accent])], atLeast: 3)
    }

    func testTextIsReadableOnGlass() throws {
        for (dark, glass) in self.glass {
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
