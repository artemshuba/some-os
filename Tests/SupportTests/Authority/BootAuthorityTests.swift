import Support
import Testing

/// ``BootAuthority`` exists once per process.
///
/// One test only: the flag behind `takeOnce` belongs to the process and is never cleared, so a
/// second test that took the authority would see nil or steal it from this one.
struct BootAuthorityTests {
    @Test func theAuthorityIsGivenOnceAndNeverAgain() {
        let first = BootAuthority.takeOnce()
        let second = BootAuthority.takeOnce()

        // The authority cannot be copied, so the expectations take plain answers about it.
        let firstWasGiven = first != nil
        let secondWasGiven = second != nil
        #expect(firstWasGiven, "the first caller gets the authority")
        #expect(!secondWasGiven, "every later caller gets nothing")
    }
}
