import Support
import Testing

@Suite("CoreIndex")
struct CoreIndexTests {
    @Test("takes every number below the limit, and gives each its own bit")
    func acceptsNumbersBelowTheLimit() throws {
        var bits: UInt8 = 0

        for number in 0..<CoreIndex.limit {
            let core = try #require(CoreIndex(rawValue: number))
            #expect(core.rawValue == number)
            #expect(bits & core.bit == 0, "no two cores share a bit")
            bits |= core.bit
        }

        #expect(bits == UInt8.max, "the eight bits of a mask cover the eight cores")
    }

    @Test("refuses a negative number and the limit itself")
    func refusesNumbersOutside() {
        #expect(CoreIndex(rawValue: -1) == nil)
        #expect(CoreIndex(rawValue: CoreIndex.limit) == nil)
    }
}
