import Testing

@testable import Support

/// The counts a span of time takes: never short, zero for nothing, and saturated instead of
/// wrapping.
@Suite struct CounterSpanTests {
    /// The counter of QEMU's `virt` machine.
    private static let qemuFrequency: UInt64 = 62_500_000

    /// Attoseconds in a millisecond.
    private static let attosecondsPerMillisecond: Int64 = 1_000_000_000_000_000

    @Test func wholeSpansCountExactly() {
        let tenMilliseconds = CounterSpan.counts(
            seconds: 0, attoseconds: 10 * Self.attosecondsPerMillisecond, countsPerSecond: Self.qemuFrequency)
        #expect(tenMilliseconds == 625_000)

        let twoSeconds = CounterSpan.counts(seconds: 2, attoseconds: 0, countsPerSecond: Self.qemuFrequency)
        #expect(twoSeconds == 125_000_000)
    }

    @Test func aFractionOfACountRoundsUp() {
        // One count at 62.5 MHz is 16 ns; one attosecond over it needs a second count.
        let justOverOne = CounterSpan.counts(
            seconds: 0, attoseconds: 16_000_000_001, countsPerSecond: Self.qemuFrequency)
        #expect(justOverOne == 2)

        let oneAttosecond = CounterSpan.counts(seconds: 0, attoseconds: 1, countsPerSecond: Self.qemuFrequency)
        #expect(oneAttosecond == 1)

        // A counter of 3 Hz: 1.333333333 s is 3.999999999 counts, so four; a nanosecond more is
        // 4.000000002, so five.
        let justUnderAThird: Int64 = 333_333_333_000_000_000
        let justOverAThird: Int64 = 333_333_334_000_000_000
        #expect(CounterSpan.counts(seconds: 1, attoseconds: justUnderAThird, countsPerSecond: 3) == 4)
        #expect(CounterSpan.counts(seconds: 1, attoseconds: justOverAThird, countsPerSecond: 3) == 5)
    }

    @Test func nothingAndLessThanNothingTakeNoCounts() {
        #expect(CounterSpan.counts(seconds: 0, attoseconds: 0, countsPerSecond: Self.qemuFrequency) == 0)
        #expect(CounterSpan.counts(seconds: -1, attoseconds: 0, countsPerSecond: Self.qemuFrequency) == 0)
        #expect(CounterSpan.counts(seconds: 0, attoseconds: -5, countsPerSecond: Self.qemuFrequency) == 0)
    }

    @Test func aSpanTooLongToCountSaturates() {
        let longest = CounterSpan.counts(seconds: .max, attoseconds: 0, countsPerSecond: Self.qemuFrequency)
        #expect(longest == .max)

        let almostLongest = CounterSpan.counts(
            seconds: Int64(UInt64.max / Self.qemuFrequency), attoseconds: 999_999_999_999_999_999,
            countsPerSecond: Self.qemuFrequency)
        #expect(almostLongest == .max)
    }

    @Test func countsTakeWholeNanosecondsRoundedDown() {
        #expect(CounterSpan.nanoseconds(ofCounts: 0, countsPerSecond: Self.qemuFrequency) == 0)
        #expect(CounterSpan.nanoseconds(ofCounts: 1, countsPerSecond: Self.qemuFrequency) == 16)

        // A count of a 3 Hz counter takes 333 333 333.3 ns, and two take 666 666 666.7.
        #expect(CounterSpan.nanoseconds(ofCounts: 1, countsPerSecond: 3) == 333_333_333)
        #expect(CounterSpan.nanoseconds(ofCounts: 2, countsPerSecond: 3) == 666_666_666)
        #expect(CounterSpan.nanoseconds(ofCounts: 3, countsPerSecond: 3) == 1_000_000_000)
    }

    @Test(arguments: [1, 3, 24_000_000, 62_500_000, 1_000_000_000, UInt64(UInt32.max)])
    func timeGoesOnAcrossASecond(countsPerSecond: UInt64) {
        let second = CounterSpan.nanoseconds(ofCounts: 7 * countsPerSecond, countsPerSecond: countsPerSecond)
        let before = CounterSpan.nanoseconds(ofCounts: 7 * countsPerSecond - 1, countsPerSecond: countsPerSecond)
        let after = CounterSpan.nanoseconds(ofCounts: 7 * countsPerSecond + 1, countsPerSecond: countsPerSecond)

        #expect(second == 7_000_000_000)
        #expect(before < second)
        #expect(after >= second)
    }

    @Test func timeGoesOnPastTheProductOfCountsAndNanoseconds() {
        // At 62.5 MHz the counts times 10^9 pass 64 bits after 295 s; a year is 31 536 000 s.
        let fiveMinutes = CounterSpan.nanoseconds(
            ofCounts: 300 * Self.qemuFrequency, countsPerSecond: Self.qemuFrequency)
        #expect(fiveMinutes == 300_000_000_000)

        let year = CounterSpan.nanoseconds(
            ofCounts: 31_536_000 * Self.qemuFrequency + 1, countsPerSecond: Self.qemuFrequency)
        #expect(year == 31_536_000_000_000_016)
    }

    @Test func timeTooLongForNanosecondsSaturates() {
        #expect(CounterSpan.nanoseconds(ofCounts: .max, countsPerSecond: Self.qemuFrequency) == .max)
        #expect(CounterSpan.nanoseconds(ofCounts: .max, countsPerSecond: 1) == .max)
        #expect(CounterSpan.nanoseconds(ofCounts: .max, countsPerSecond: 1_000_000_000) == .max)
    }

    @Test func aDeadlineSaturatesInsteadOfWrapping() {
        #expect(CounterSpan.deadline(from: 100, adding: 25) == 125)
        #expect(CounterSpan.deadline(from: .max - 1, adding: 2) == .max)
        #expect(CounterSpan.deadline(from: 7, adding: .max) == .max)
    }
}
