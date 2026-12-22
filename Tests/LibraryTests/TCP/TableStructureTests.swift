import Testing

@testable import TCP

/// The parts a connection table is made of.
struct TableStructureTests {
    private static func secret(_ first: UInt8 = 0) throws -> HashKey {
        let key = HashKey((0..<16).map { first + $0 }.span)
        return try #require(key)
    }

    private static func key(_ port: UInt16, at address: UInt32 = 1) -> ConnectionKey {
        ConnectionKey(remote: Endpoint(address: address, port: port), localPort: 80)
    }

    /// The vector of the authors' reference implementation for the message 00 01 ... 0f.
    @Test func theHashIsSipHash() throws {
        #expect(try Self.secret().hash(0x0706_0504_0302_0100, 0x0f0e_0d0c_0b0a_0908) == 0x3f2a_cc7f_57c2_9bdb)

        let short = HashKey([UInt8](repeating: 0, count: 15).span)
        #expect(short == nil)
    }

    @Test func initialNumbersFollowTheClockAndHideTheirOrigin() throws {
        let numbers = InitialSequence(secret: try Self.secret(), localAddress: 9)
        let start = TransportInstant(nanoseconds: 5_000_000_000)
        let later = TransportInstant(nanoseconds: 6_000_000_000)
        let first = numbers.number(for: Self.key(1), after: nil, now: start)

        #expect(numbers.number(for: Self.key(1), after: nil, now: later).offset(from: first) == 250_000)
        #expect(numbers.number(for: Self.key(2), after: nil, now: start) != first)
        #expect(numbers.number(for: Self.key(1, at: 2), after: nil, now: start) != first)
        let others = InitialSequence(secret: try Self.secret(1), localAddress: 9)
        #expect(others.number(for: Self.key(1), after: nil, now: start) != first)

        let last = first.advanced(by: 1_000)
        #expect(numbers.number(for: Self.key(1), after: last, now: start).offset(from: last) == 65_536)
        #expect(numbers.number(for: Self.key(1), after: first, now: later).offset(from: first) == 250_000)
    }

    @Test func theEarliestDeadlineIsAlwaysFirst() {
        var random = RandomBytes(seed: 0xdead)
        var queue = DeadlineQueue(slotCount: 50)
        var expected = [UInt64?](repeating: nil, count: 50)

        for _ in 0..<20_000 {
            let slot = random.next(below: 50)
            let deadline = random.next(below: 3) == 0 ? nil : UInt64(random.next(below: 1000))
            expected[slot] = deadline
            queue.set(deadline.map(TransportInstant.init(nanoseconds:)), for: slot)

            #expect(queue.first?.deadline.nanoseconds == expected.compactMap(\.self).min())
            #expect(queue.first.map { expected[Int($0.slot)] == $0.deadline.nanoseconds } ?? true)
        }
    }

    @Test func theIndexFindsWhatItHolds() throws {
        var random = RandomBytes(seed: 0x1dea)
        var index = KeyIndex(slotCount: 20, secret: try Self.secret(), localAddress: 9)
        var held = [ConnectionKey?](repeating: nil, count: 20)

        for step in 0..<10_000 {
            let slot = random.next(below: 20)

            if let key = held[slot] {
                index.remove(slot, for: key)
                held[slot] = nil
            } else {
                held[slot] = Self.key(UInt16(step))
                index.insert(slot, for: Self.key(UInt16(step)))
            }

            for slot in held.indices {
                if let key = held[slot] {
                    #expect(index.slot(of: key) { held[$0] == key } == slot)
                }
            }

            #expect(index.slot(of: Self.key(65_000)) { held[$0] == Self.key(65_000) } == nil)
        }
    }

    @Test func slotsTakeTurns() {
        var queue = SlotQueue(slotCount: 3)

        for slot in [2, 0, 2, 1, 0] {
            queue.append(slot)
        }

        let first = queue.removeFirst()
        #expect(first == 2)
        queue.append(2)
        let rest = [queue.removeFirst(), queue.removeFirst(), queue.removeFirst(), queue.removeFirst()]
        #expect(rest == [0, 1, 2, nil])
    }

    @Test func slotsLeaveTheirListFromAnywhere() {
        var random = RandomBytes(seed: 0x1157)
        var links = SlotLinks(slotCount: 12)
        var lists = [SlotLinks.List(), SlotLinks.List()]
        var expected: [[Int]] = [[], []]

        for _ in 0..<20_000 {
            let slot = random.next(below: 12)

            if let list = expected.firstIndex(where: { $0.contains(slot) }) {
                links.remove(slot, from: &lists[list])
                expected[list].removeAll { $0 == slot }
            } else {
                let list = random.next(below: 2)
                links.append(slot, to: &lists[list])
                expected[list].append(slot)
            }

            if random.next(below: 8) == 0 {
                let list = random.next(below: 2)
                let first = links.removeFirst(from: &lists[list])
                #expect(first == expected[list].first)
                expected[list] = Array(expected[list].dropFirst())
            }
        }
    }

    @Test func rangesJoinAndLeaveInOrder() {
        var ranges = ReceivedRanges(capacity: 2)

        // There is room for two, and what joins those needs none.
        let isKept = [10..<20, 30..<40, 50..<60, 20..<30].map { ranges.insert($0) }
        #expect(isKept == [true, true, false, true])
        #expect(ranges.end == 40)

        let isLastKept = ranges.insert(50..<60)
        #expect(isLastKept)

        let reaches = [5, 5].map { ranges.advance(by: $0) }
        #expect(reaches == [5, 35])
        #expect(ranges.end == 20)

        let last = ranges.advance(by: 20)
        #expect(last == 20)
        #expect(ranges.isEmpty)
    }
}
