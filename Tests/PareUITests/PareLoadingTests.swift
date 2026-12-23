import Testing
import SwiftUI
import AsciiRevealKit
@testable import PareUI

@Test func asciiRevealThemeUsesPareColors() {
    let theme = PareTheme.asciiReveal
    #expect(theme.text == PareTheme.Color.ink)
    #expect(theme.secondary == PareTheme.Color.ink2)
    #expect(theme.glint == PareTheme.Color.accent)
    #expect(theme.surface == PareTheme.Color.fill)
}

@Test func skeletonRowsLookLikeSuggestionRowsAndFitOneLine() {
    #expect(PareSuggestionSkeleton.rows.count == 3)
    for row in PareSuggestionSkeleton.rows {
        #expect(row.contains(" · "))
        #expect(row.count <= 30)
    }
}

@Test func reduceMotionPlaceholderKeepsSkeletonWidth() {
    let config = AsciiRevealConfig.default
    for row in PareSuggestionSkeleton.rows {
        let placeholder = AsciiRevealEngine.reducedMotionPlaceholder(for: row, preset: config.preset, forceNumeric: false)
        #expect(placeholder.count == row.count)
    }
}
