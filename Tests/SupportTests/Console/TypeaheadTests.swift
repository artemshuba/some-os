import Support
import Testing

struct TypeaheadTests {
    /// A buffer that got `text` from the serial port.
    private static func typed(_ text: String) -> Typeahead {
        var typeahead = Typeahead()
        _ = type(text, into: &typeahead)
        return typeahead
    }

    /// Sends `text` from `source` and returns what became of each byte.
    private static func type(
        _ text: String, from source: InputSource = .serial, into typeahead: inout Typeahead
    ) -> [Typeahead.Arrival] {
        text.utf8.map { typeahead.receive($0, from: source) }
    }

    /// Everything that waits.
    private static func drain(_ typeahead: inout Typeahead) -> [UInt8] {
        var bytes: [UInt8] = []

        while let byte = typeahead.next() {
            bytes.append(byte)
        }

        return bytes
    }

    @Test func everyLineEndingIsOneLineFeed() {
        var typeahead = Self.typed("a\rb\nc\r\nd\r\r\n")

        #expect(Self.drain(&typeahead) == Array("a\nb\nc\nd\n\n".utf8))
    }

    @Test func aPairIsOneEndingEvenWhenItsHalvesHaveDifferentOwners() {
        var typeahead = Self.typed("greet\r")
        let command = Self.drain(&typeahead)
        _ = Self.type("\nAda\r", into: &typeahead)

        #expect(command == Array("greet\n".utf8))
        #expect(Self.drain(&typeahead) == Array("Ada\n".utf8))
    }

    @Test func aReturnOfOneSourceDoesNotSwallowALineFeedOfTheOther() {
        var typeahead = Typeahead()
        _ = typeahead.receive(13, from: .keyboard)
        _ = typeahead.receive(10, from: .serial)
        _ = typeahead.receive(10, from: .keyboard)

        #expect(Self.drain(&typeahead) == [10, 10])
    }

    @Test func anInterruptTakesWhatCameBeforeItAndNothingAfter() {
        var typeahead = Typeahead()
        _ = Self.type("version\rhel", into: &typeahead)
        _ = Self.type("p", from: .keyboard, into: &typeahead)
        let arrivals = Self.type("\u{3}about\r", into: &typeahead)

        #expect(arrivals.first == .interrupt)
        #expect(Self.drain(&typeahead) == Array("about\n".utf8))
    }

    @Test func aKeptInterruptIsInFrontOfWhatFollows() {
        var typeahead = Self.typed("shut\u{3}")
        typeahead.keepInterrupt()
        _ = Self.type("down\r", into: &typeahead)

        #expect(Self.drain(&typeahead) == Array("\u{3}down\n".utf8))
    }

    @Test(arguments: [4095, 4096])
    func whatFitsIsKept(count: Int) {
        var typeahead = Typeahead()
        let arrivals = Self.type(String(repeating: "x", count: count - 1) + "\r", into: &typeahead)

        #expect(arrivals.allSatisfy { $0 == .taken })
        #expect(typeahead.count == count)
    }

    @Test func aLineThatDoesNotFitIsLostWholeAndSaidOnce() {
        let kept = String(repeating: "x", count: 4089) + "\n"
        var typeahead = Self.typed(kept)
        let arrivals = Self.type("shutdown\rhelp\r", into: &typeahead)

        #expect(arrivals.count { $0 == .lineLost } == 1)
        #expect(arrivals.count { $0 == .dropped } == 2)
        #expect(Self.drain(&typeahead) == Array((kept + "help\n").utf8))
    }

    @Test func anEndingThatDoesNotFitLosesOnlyItsOwnLine() {
        let kept = String(repeating: "x", count: 4088) + "\n"
        var typeahead = Self.typed(kept + "version")
        let arrivals = Self.type("\rhelp\r", into: &typeahead)

        #expect(arrivals.count { $0 == .lineLost } == 1)
        #expect(!arrivals.contains(.dropped))
        #expect(Self.drain(&typeahead) == Array((kept + "help\n").utf8))
    }

    @Test func anInterruptEndsALostLine() {
        var typeahead = Self.typed(String(repeating: "x", count: 5000))
        _ = Self.type("\u{3}help\r", into: &typeahead)

        #expect(Self.drain(&typeahead) == Array("help\n".utf8))
    }

    @Test func theOwnerOfALinesStartGetsItSpoiled() {
        var typeahead = Self.typed("shut")
        _ = Self.drain(&typeahead)
        _ = Self.type(String(repeating: "x", count: 4097) + "\rhelp\r", into: &typeahead)

        #expect(Self.drain(&typeahead) == [0, 10] + Array("help\n".utf8))
    }

    @Test func aLostLineStillEndsAfterItsOwnerTookTheMarker() {
        var typeahead = Self.typed("Ada")
        _ = Self.drain(&typeahead)
        _ = Self.type(String(repeating: "x", count: 4097), into: &typeahead)
        let marker = Self.drain(&typeahead)
        _ = Self.type("\rversion\r", into: &typeahead)

        #expect(marker == [0])
        #expect(Self.drain(&typeahead) == Array("\nversion\n".utf8))
    }

    @Test func aLostLineWithoutAnOwnerLeavesNoEnding() {
        var typeahead = Self.typed("Ada\r" + String(repeating: "x", count: 4097))
        let line = Self.drain(&typeahead)
        _ = Self.type("\rversion\r", into: &typeahead)

        #expect(line == Array("Ada\n".utf8))
        #expect(Self.drain(&typeahead) == Array("version\n".utf8))
    }

    @Test func anAbandonedLineIsGoneToItsEnding() {
        var typeahead = Self.typed("Ada Lovelace\rversion\r")
        _ = typeahead.next()
        typeahead.abandonLine()
        typeahead.abandonLine()

        #expect(Self.drain(&typeahead) == Array("version\n".utf8))
    }

    @Test func anAbandonedLineIsGoneEvenWhenItsEndingComesLater() {
        var typeahead = Self.typed("Ada")
        _ = typeahead.next()
        typeahead.abandonLine()
        _ = Self.type(" Lovelace\rversion\r", into: &typeahead)

        #expect(Self.drain(&typeahead) == Array("version\n".utf8))
    }

    @Test func aDiscardTakesEveryLineThatWaits() {
        var typeahead = Self.typed("shutdown\rversion\r")
        _ = typeahead.next()
        typeahead.discard()
        _ = Self.type("help\r", into: &typeahead)

        #expect(Self.drain(&typeahead) == Array("help\n".utf8))
    }

    @Test(arguments: [0, 2, 5])
    func aDiscardTakesTheRestOfTheLineItStopsIn(takenCount: Int) {
        var typeahead = Self.typed("greet")
        for _ in 0..<takenCount { _ = typeahead.next() }
        typeahead.discard()
        typeahead.discard()
        _ = Self.type(" shutdown\rhelp\r", into: &typeahead)

        #expect(Self.drain(&typeahead) == Array("help\n".utf8))
    }

    @Test func aDiscardGoesOnLosingALostLine() {
        var typeahead = Self.typed("help\r" + String(repeating: "x", count: 4097))
        typeahead.discard()
        _ = Self.type("shutdown\rhelp\r", into: &typeahead)

        #expect(Self.drain(&typeahead) == Array("help\n".utf8))
    }

    @Test func whatComesAfterAClearStartsALineOfItsOwn() {
        var typeahead = Self.typed("shut")
        typeahead.discard()
        typeahead.clear()
        _ = Self.type("help\r", into: &typeahead)

        #expect(Self.drain(&typeahead) == Array("help\n".utf8))
    }

    @Test func theEndOfInputOutlivesALostLine() {
        var typeahead = Self.typed(String(repeating: "x", count: 4097) + "\u{4}")

        #expect(Self.drain(&typeahead) == [4])
    }

    @Test func theEndOfInputDoesNotFreeTheRestOfALostLine() {
        var typeahead = Self.typed(String(repeating: "x", count: 4097) + "\u{4}shutdown\rversion\r")

        #expect(Self.drain(&typeahead) == [4] + Array("version\n".utf8))
    }

    @Test func theRingWrapsWithoutMixingLines() {
        var typeahead = Typeahead()

        for round in 0..<1000 {
            _ = Self.type("line \(round)\r\n", into: &typeahead)
            #expect(Self.drain(&typeahead) == Array("line \(round)\n".utf8))
        }
    }
}
