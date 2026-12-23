import Testing
import Foundation
import PithCore
@testable import PareUI

private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func candidate(_ id: String, kind: FileKind, bytes: Int64, daysAgo: Double) -> PareSuggestion {
    PareSuggestion(
        id: id,
        name: id,
        kind: kind,
        bytes: bytes,
        date: now.addingTimeInterval(-daysAgo * 86_400),
        source: .file(URL(fileURLWithPath: "/tmp/\(id)"))
    )
}

@Test func suggestionEligibilityUsesFiveMegabytesAndFourteenDays() {
    #expect(PareSuggestionRules.isEligible(bytes: 5_000_001, date: now.addingTimeInterval(-3_600), now: now))
    #expect(!PareSuggestionRules.isEligible(bytes: 5_000_000, date: now.addingTimeInterval(-3_600), now: now))
    #expect(!PareSuggestionRules.isEligible(bytes: 4_999_999, date: now.addingTimeInterval(-3_600), now: now))

    #expect(PareSuggestionRules.isEligible(bytes: 10_000_000, date: now.addingTimeInterval(-13 * 86_400), now: now))
    // Exactly on the cutoff is too old: the scan asks for creationDate > now-14d.
    #expect(!PareSuggestionRules.isEligible(bytes: 10_000_000, date: now.addingTimeInterval(-14 * 86_400), now: now))
    #expect(!PareSuggestionRules.isEligible(bytes: 10_000_000, date: now.addingTimeInterval(-14 * 86_400 - 1), now: now))
}

@Test func suggestionRankPutsVideosFirstThenNewestInEachGroup() {
    let candidates = [
        candidate("photo-1", kind: .image, bytes: 6_000_000, daysAgo: 1),
        candidate("video-3", kind: .video, bytes: 20_000_000, daysAgo: 3),
        candidate("pdf-2", kind: .pdf, bytes: 7_000_000, daysAgo: 2),
        candidate("video-1", kind: .video, bytes: 50_000_000, daysAgo: 1),
        candidate("photo-5", kind: .image, bytes: 6_000_000, daysAgo: 5)
    ]

    let ranked = PareSuggestionRules.rank(candidates, hidden: [], now: now)
    #expect(ranked.map(\.id) == ["video-1", "video-3", "photo-1", "pdf-2", "photo-5"])
}

@Test func suggestionRankDropsSmallOldAndShrunkCandidates() {
    let candidates = [
        candidate("big-new", kind: .image, bytes: 9_000_000, daysAgo: 2),
        candidate("small-new", kind: .image, bytes: 4_000_000, daysAgo: 1),
        candidate("big-old", kind: .video, bytes: 90_000_000, daysAgo: 20),
        candidate("shrunk", kind: .video, bytes: 60_000_000, daysAgo: 1)
    ]

    let ranked = PareSuggestionRules.rank(candidates, hidden: ["shrunk"], now: now)
    #expect(ranked.map(\.id) == ["big-new"])
}

@Test func suggestionRankIsCappedAtFive() {
    let candidates = (0..<8).map { index in
        candidate("item-\(index)", kind: index.isMultiple(of: 2) ? .video : .image,
                  bytes: 10_000_000, daysAgo: Double(index))
    }

    let ranked = PareSuggestionRules.rank(candidates, hidden: [], now: now)
    #expect(ranked.count == 5)
    // The four videos come first, newest first, then the newest photo.
    #expect(ranked.map(\.id) == ["item-0", "item-2", "item-4", "item-6", "item-1"])
}

@Test func suggestionDetailShowsSizeAndDay() {
    let yesterday = now.addingTimeInterval(-86_400)
    let threeDays = now.addingTimeInterval(-3 * 86_400)

    #expect(PareSuggestionText.name(kind: .video, date: yesterday, now: now) == "Video from yesterday")
    #expect(PareSuggestionText.name(kind: .image, date: threeDays, now: now) == "Photo from 3 days ago")
    #expect(PareSuggestionText.detail(bytes: 84_000_000, date: yesterday, now: now, inCloud: false)
            == " · 84 MB · 1 day ago")
    #expect(PareSuggestionText.detail(bytes: 84_000_000, date: yesterday, now: now, inCloud: true)
            == " · 84 MB · in iCloud")
}
