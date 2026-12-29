import XCTest
import SwiftUI
import UIKit

/// Spec 6: layout geometry at the three supported widths (320 / 393 / 430).
/// These are REAL geometry assertions (content-column math + SwiftUI
/// `sizeThatFits` measurements), not screenshot snapshots — nothing here
/// claims pixel-identical rendering.
final class LayoutTests: XCTestCase {

    // MARK: - Shared layout math (AppMetrics)

    func testContentColumnIsViewportMinusMarginsAtAllWidths() {
        for viewport: CGFloat in [320, 393, 430] {
            let column = AppMetrics.contentWidth(for: viewport)
            let totalMargins = viewport - column
            // Column fits the viewport exactly with symmetric margins.
            XCTAssertLessThanOrEqual(column, viewport)
            XCTAssertEqual(totalMargins / 2, AppMetrics.screenPadding,
                           "margins must be symmetric at \(viewport)pt")
            XCTAssertGreaterThan(column, 0)
        }
        // Historical behaviour: 320pt screen → 280pt column (20pt each side).
        XCTAssertEqual(AppMetrics.contentWidth(for: 320), 280)
        XCTAssertEqual(AppMetrics.contentWidth(for: 393), 353)
        XCTAssertEqual(AppMetrics.contentWidth(for: 430), 390)
    }

    func testHeroNeverWiderThanItsColumnAndNeverOverflows() {
        let heights: [CGFloat] = [568, 667, 812, 844, 932] // SE → 16 Pro Max
        for viewport: CGFloat in [320, 393, 430] {
            let column = AppMetrics.contentWidth(for: viewport)
            for height in heights {
                let side = AppMetrics.heroSide(viewportWidth: viewport, viewportHeight: height)
                XCTAssertLessThanOrEqual(side, column,
                                         "hero wider than column at \(viewport)x\(height)")
                XCTAssertLessThanOrEqual(side, 320, "hero exceeds 320pt cap")
                XCTAssertGreaterThanOrEqual(side, 236, "hero below minimum breathing size")
            }
        }
        // Short screen: height term dominates and shrinks the hero.
        XCTAssertLessThan(
            AppMetrics.heroSide(viewportWidth: 430, viewportHeight: 500),
            AppMetrics.heroSide(viewportWidth: 430, viewportHeight: 900)
        )
    }

    func testScrollBottomPaddingNeverDropsBelowTabBarClearance() {
        XCTAssertGreaterThanOrEqual(AppMetrics.scrollBottomPadding(0), AppMetrics.tabBarClearance)
        XCTAssertGreaterThanOrEqual(AppMetrics.scrollBottomPadding(40), AppMetrics.tabBarClearance)
        // A caller asking for MORE keeps its value.
        XCTAssertEqual(AppMetrics.scrollBottomPadding(200), 200)
        XCTAssertEqual(AppMetrics.scrollBottomPadding(0), AppMetrics.tabBarClearance)
    }

    // MARK: - Real SwiftUI measurement (UIHostingController.sizeThatFits)

    private let widths: [CGFloat] = [320, 393, 430]

    /// Long unbreakable-ish text offered a fixed column must WRAP, never
    /// exceed the offered width (the v2 overflow bug regression guard).
    func testWrappedTextFitsColumnAtEveryWidth() {
        let longLine = String(repeating: "Supercalifragilistic romanized lyric line ", count: 8)
        for width in widths {
            let column = AppMetrics.contentWidth(for: width)
            let view = Text(longLine)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .afterglowWrapped(alignment: .center)
            let fitted = size(of: view, width: column)
            XCTAssertLessThanOrEqual(fitted.width, column + 0.5,
                                     "text overflowed its \(column)pt column at \(width)pt screen")
            // Wrapping means the height grew past a single line.
            XCTAssertGreaterThan(fitted.height, 30)
        }
    }

    /// The constrained scroll column must measure to exactly the shared
    /// content width (so total width == viewport, margins symmetrical).
    func testConstrainedColumnMeasuresToContentWidth() {
        for width in widths {
            let column = AppMetrics.contentWidth(for: width)
            let view = Color.clear
                .frame(width: column, height: 10)
                .padding(.horizontal, AppMetrics.screenPadding)
            let fitted = size(of: view, width: width)
            XCTAssertEqual(fitted.width, width, accuracy: 0.5,
                           "column + margins must equal the \(width)pt viewport")
        }
    }

    /// Status badges are `fixedSize` pills: they must measure to their
    /// intrinsic (compact) size, not stretch, at every supported width.
    func testBadgePillStaysCompactAtEveryWidth() {
        let pill = Text("Sync +1.2s")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.1)))
            .fixedSize(horizontal: true, vertical: false)
        for width in widths {
            let fitted = size(of: pill, width: AppMetrics.contentWidth(for: width))
            XCTAssertLessThan(fitted.width, 160, "badge unexpectedly wide at \(width)pt")
            XCTAssertGreaterThan(fitted.height, 10)
        }
    }

    /// Lyric hero text at the largest supported screen must still fit the
    /// column width without clipping (vertical growth is allowed).
    func testLyricBlockNeverExceedsColumnAtAnyWidth() {
        for width in widths {
            let column = AppMetrics.contentWidth(for: width)
            let lyric = Text("ये दिल है कि मेरा वफ़ादार नहीं रहा")
                .font(.system(size: 46, weight: .bold, design: .rounded))
                .afterglowWrapped(alignment: .center)
            let fitted = size(of: lyric, width: column)
            XCTAssertLessThanOrEqual(fitted.width, column + 0.5,
                                     "lyric line overflowed at \(width)pt")
        }
    }

    /// Phase 3 gate: large Dynamic Type must never push content sideways.
    /// SwiftUI-size-scaled text (`.body`) at accessibility sizes inside the
    /// shared constrained column still wraps within the column.
    func testDynamicTypeScaledTextFitsColumnAtAccessibilitySizes() {
        let longLine = "Now playing a very long line with an unbreakable "
            + "supercalifragilisticexpialidocious word in it"
        for width in widths {
            let column = AppMetrics.contentWidth(for: width)
            for dt in [DynamicTypeSize.accessibility1,
                       DynamicTypeSize.accessibility3,
                       DynamicTypeSize.accessibility5] {
                let view = Text(longLine)
                    .font(.body) // scales with Dynamic Type
                    .environment(\.dynamicTypeSize, dt)
                    .afterglowWrapped(alignment: .center)
                let fitted = size(of: view, width: column)
                XCTAssertLessThanOrEqual(
                    fitted.width, column + 0.5,
                    "DynamicType \(dt) overflowed the \(column)pt column at \(width)pt screen"
                )
                XCTAssertGreaterThan(fitted.height, 0)
            }
        }
    }

    // MARK: - Helper

    private func size<V: View>(of view: V, width: CGFloat) -> CGSize {
        let host = UIHostingController(rootView: view)
        host.view.frame = CGRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}
