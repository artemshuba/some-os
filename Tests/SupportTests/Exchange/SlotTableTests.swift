import Testing

@testable import Support

/// The capabilities' slots: a slot answers only its holder and only names of its generation, a
/// closed slot's index is reused under a new generation, and a holder's end closes all it held.
@Suite struct SlotTableTests {
    private let alice = SlotHolder.domain(1)
    private let bob = SlotHolder.domain(2)

    @Test func aSlotAnswersOnlyItsHolder() {
        var table = SlotTable<String>()
        let slot = table.mint("console", heldBy: alice)

        #expect(table.content(of: slot, heldBy: alice) == "console")
        #expect(table.content(of: slot, heldBy: bob) == nil)
        #expect(table.content(of: slot, heldBy: .kernel) == nil)
        #expect(table.holder(of: slot) == alice)
    }

    @Test func aStaleNameFindsNothingAfterItsIndexIsReused() {
        var table = SlotTable<String>()
        let old = table.mint("first", heldBy: alice)
        let closed = table.close(old, heldBy: alice)
        let new = table.mint("second", heldBy: alice)

        #expect(closed == "first")
        #expect(new.index == old.index)
        #expect(new.generation != old.generation)
        #expect(table.content(of: old, heldBy: alice) == nil)
        #expect(table.content(of: new, heldBy: alice) == "second")
        #expect(table.holder(of: old) == nil)
    }

    @Test func onlyTheHolderClosesOrMovesASlot() {
        var table = SlotTable<String>()
        let slot = table.mint("sender", heldBy: alice)

        let closedByBob = table.close(slot, heldBy: bob)
        let movedByBob = table.move(slot, from: bob, to: .kernel)
        #expect(closedByBob == nil)
        #expect(!movedByBob)
        #expect(table.holder(of: slot) == alice)

        let moved = table.move(slot, from: alice, to: bob)
        #expect(moved)
        #expect(table.content(of: slot, heldBy: bob) == "sender")
        #expect(table.content(of: slot, heldBy: alice) == nil)
    }

    @Test func closingAStaleNameChangesNothing() {
        var table = SlotTable<String>()
        let old = table.mint("first", heldBy: alice)
        _ = table.close(old, heldBy: alice)
        let new = table.mint("second", heldBy: alice)

        let closedAgain = table.close(old, heldBy: alice)
        #expect(closedAgain == nil)
        #expect(table.content(of: new, heldBy: alice) == "second")
        #expect(table.openCount == 1)
    }

    @Test func closingAllOfAHolderLeavesTheOthers() {
        var table = SlotTable<String>()
        let a1 = table.mint("a1", heldBy: alice)
        let b1 = table.mint("b1", heldBy: bob)
        let a2 = table.mint("a2", heldBy: alice)

        #expect(table.count(heldBy: alice) == 2)
        #expect(table.slots(heldBy: alice) == [a1, a2])
        let closed = table.closeAll(heldBy: alice)

        #expect(closed == ["a1", "a2"])
        #expect(table.count(heldBy: alice) == 0)
        #expect(table.content(of: a1, heldBy: alice) == nil)
        #expect(table.content(of: a2, heldBy: alice) == nil)
        #expect(table.content(of: b1, heldBy: bob) == "b1")
        #expect(table.openCount == 1)
    }

    @Test func closingAllSparesTheNamedSlots() {
        var table = SlotTable<String>()
        let a1 = table.mint("a1", heldBy: alice)
        let a2 = table.mint("a2", heldBy: alice)
        let a3 = table.mint("a3", heldBy: alice)

        let closed = table.closeAll(heldBy: alice, sparing: [a2])

        #expect(closed == ["a1", "a3"])
        #expect(table.content(of: a1, heldBy: alice) == nil)
        #expect(table.content(of: a2, heldBy: alice) == "a2")
        #expect(table.content(of: a3, heldBy: alice) == nil)
        #expect(table.openCount == 1)
    }

    @Test func aStaleNameSparesNothing() {
        var table = SlotTable<String>()
        let old = table.mint("old", heldBy: alice)
        _ = table.close(old, heldBy: alice)
        let reused = table.mint("new", heldBy: alice)

        let closed = table.closeAll(heldBy: alice, sparing: [old])

        #expect(reused.index == old.index)
        #expect(closed == ["new"])
        #expect(table.openCount == 0)
    }

    @Test func anotherHoldersNameSparesNothingOfThisOne() {
        var table = SlotTable<String>()
        let b1 = table.mint("b1", heldBy: bob)
        let a1 = table.mint("a1", heldBy: alice)

        let closed = table.closeAll(heldBy: alice, sparing: [b1])

        #expect(closed == ["a1"])
        #expect(table.content(of: a1, heldBy: alice) == nil)
        #expect(table.content(of: b1, heldBy: bob) == "b1")
    }

    @Test func aMovedSlotStaysChargedToWhoMintedItUntilItCloses() {
        var table = SlotTable<String>()
        let slot = table.mint("receiver", heldBy: alice)
        table.move(slot, from: alice, to: .kernel)

        #expect(table.count(heldBy: alice) == 0)
        #expect(table.count(chargedTo: alice) == 1, "a slot on its way in a message still costs its maker")

        _ = table.close(slot, heldBy: .kernel)
        #expect(table.count(chargedTo: alice) == 0)
    }

    @Test func aReusedIndexIsChargedToItsNewMaker() {
        var table = SlotTable<String>()
        let old = table.mint("grant", heldBy: alice, chargedTo: .kernel)
        _ = table.close(old, heldBy: alice)
        let new = table.mint("own", heldBy: bob)

        #expect(new.index == old.index)
        #expect(table.count(chargedTo: .kernel) == 0)
        #expect(table.count(chargedTo: bob) == 1)
        #expect(table.count(chargedTo: alice) == 0)
    }

    @Test func aNameFromNowhereFindsNothing() {
        let table = SlotTable<String>()

        #expect(table.content(of: SlotID(index: 7, generation: 0), heldBy: alice) == nil)
        #expect(table.holder(of: SlotID(index: 0, generation: 0)) == nil)
    }
}
