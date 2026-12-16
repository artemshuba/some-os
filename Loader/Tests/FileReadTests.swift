import Testing

@testable import LoaderSupport

/// EFI may split a read into shorter pieces. Only the exact advertised length is success.
struct FileReadTests {
    @Test
    func shortReadsAdvanceByTheirActualLength() {
        var offsets: [UInt] = []
        let complete = FileRead.complete(length: 10) { offset, capacity in
            offsets.append(offset)
            return min(4, capacity)
        }

        #expect(complete)
        #expect(offsets == [0, 4, 8])
    }

    @Test
    func anErrorEarlyEndOrExcessCountStopsTheTransfer() {
        for invalid in [nil, 0, 7, UInt.max] {
            var calls = 0
            let complete = FileRead.complete(length: 10) { _, _ in
                calls += 1
                return calls == 1 ? 4 : invalid
            }

            #expect(!complete)
            #expect(calls == 2)
        }
    }
}
