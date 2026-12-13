import Support
import Testing

/// The pool of box address space identifiers: 1 to 255, the lowest free first, zero never.
struct AddressSpaceIdentifiersTests {
    @Test func theFirstIdentifierIsOneAndZeroIsNeverHandedOut() {
        var identifiers = AddressSpaceIdentifiers()

        #expect(identifiers.isHeld(0), "the kernel's identifier")
        #expect(identifiers.take() == 1)
    }

    @Test func allTwoHundredFiftyFiveCanBeHeldAndThenNoneIsLeft() {
        var identifiers = AddressSpaceIdentifiers()
        var taken: [UInt16] = []

        while let identifier = identifiers.take() {
            taken.append(identifier)
        }

        #expect(taken == Array(1...255))
    }

    @Test func aReleasedIdentifierIsTheNextOneTaken() {
        var identifiers = AddressSpaceIdentifiers()

        for _ in 1...200 {
            _ = identifiers.take()
        }

        identifiers.release(130)
        #expect(!identifiers.isHeld(130))
        #expect(identifiers.take() == 130)
        #expect(identifiers.take() == 201)
    }
}
