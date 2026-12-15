import Testing

@testable import StoreFormat

/// Which older revisions the age rule keeps.
struct AgeRuleTests {
    /// The rule as it is written down: ages below 16 are kept, then the numbers divisible by the largest
    /// power of two that is no more than an eighth of the age.
    private static func keeps(_ revision: UInt64, head: UInt64) -> Bool {
        let age = head - revision

        guard age >= 16 else {
            return true
        }

        var spacing: UInt64 = 1

        while spacing <= age / 8 / 2 {
            spacing *= 2
        }

        return revision % spacing == 0
    }

    @Test func theRuleKeepsWhatItSaysAndNothingElse() {
        for head in 1...2_000 as ClosedRange<UInt64> {
            let expected = (1...head).reversed().dropFirst().filter { Self.keeps($0, head: head) }
            #expect(Array(AgeRule(head: head)) == expected, "head \(head)")
        }
    }

    @Test(arguments: [(1, 0), (2, 1), (16, 15), (100, 35), (1_000, 62), (1_000_000, 142)] as [(UInt64, Int)])
    func fewerAreKeptTheOlderTheyGet(head: UInt64, count: Int) {
        #expect(Array(AgeRule(head: head)).count == count)
    }

    @Test func aRevisionLetGoIsLetGoAtEveryLaterHead() {
        var kept = Set<UInt64>()

        for head in 1...3_000 as ClosedRange<UInt64> {
            let next = Set(AgeRule(head: head))
            #expect(next.subtracting(kept).isSubset(of: [head - 1]))
            kept = next
        }
    }

    @Test func noHeadHasMoreThanTheChoiceHasRoomFor() {
        var random = SeededGenerator(seed: 7)
        var heads = (0..<2_000).map { _ in UInt64.random(in: 1..<UInt64.max, using: &random) }
        heads += (0..<64).flatMap { [UInt64(1) << $0, (UInt64(1) << $0) &- 1, ((UInt64(1) << $0) &+ 127)] }
        heads.append(.max - 1)

        for head in heads where head > 0 {
            #expect(AgeRule(head: head).reduce(0) { count, _ in count + 1 } <= AgeRule.maximumKeptCount)
        }
    }

    @Test func aChoiceKeepsWhatWasNotDroppedInOrder() {
        var choice = RevisionChoice(name: "notes", head: 200)
        let kept = Array(AgeRule(head: 200))
        #expect(choice.kept == kept.reversed())

        choice.drop(0)
        choice.drop(17)
        choice.drop(from: 40)
        let expected = kept.enumerated().filter { $0.offset != 0 && $0.offset != 17 && $0.offset < 40 }
        #expect(choice.kept == expected.map { $0.element }.reversed())
    }
}
