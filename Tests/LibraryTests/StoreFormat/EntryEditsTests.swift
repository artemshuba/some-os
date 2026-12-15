import Testing

@testable import StoreFormat

struct EntryEditsTests {
    /// A link to an object that is nowhere.
    private static func link(_ number: UInt8) -> StoredLink {
        StoredLink(
            digest: SHA256.digest(of: [number].span),
            places: LocationPair(primary: Locator(block: Int(number) + 10, blockCount: 1, hasLinks: false)))
    }

    @Test func changesLieInTheOrderOfTheirNamesAndTheLastOneCounts() {
        var edits = EntryEdits(limit: 4)

        for (name, number) in [("c", 1), ("a", 2), ("b", 3), ("a", 4)] as [(StoreName, UInt8)] {
            #expect(edits.set(name, to: Self.link(number)) == true)
        }

        #expect(edits.remove("b") == true)
        #expect(edits.remove("absent") == true)
        #expect(edits.rows.map { $0.key } == ["a", "absent", "b", "c"])
        #expect(edits.change(of: "a") == .set(Self.link(4)))
        #expect(edits.change(of: "b") == .removed)
        #expect(edits.change(of: "d") == nil)
    }

    /// Changing a name again needs no room, and what is refused changes nothing.
    @Test func onlySoManyNamesChange() {
        var edits = EntryEdits(limit: 2)
        #expect(edits.set("a", to: Self.link(1)) == true)
        #expect(edits.remove("b") == true)

        #expect(edits.set("c", to: Self.link(2)) == false)
        #expect(edits.remove("0") == false)
        #expect(edits.change(of: "c") == nil)

        #expect(edits.remove("a") == true)
        #expect(edits.set("b", to: Self.link(3)) == true)
        #expect(edits.change(of: "a") == .removed)
        #expect(edits.change(of: "b") == .set(Self.link(3)))
    }

    // MARK: - What a client was shown

    @Test func objectsAreAdmittedAllOrNone() {
        let links = (0..<4).map { Self.link($0) }
        var known = KnownObjects(limit: 3)
        #expect(known.admit([links[0], links[0], links[1]]) == true)
        #expect(known.isFull == false)

        #expect(known.admit([links[2], links[3]]) == false)
        #expect(known[links[2].digest] == nil, "the first of two that do not fit")
        #expect(known.isFull == false)

        #expect(known.admit([links[1], links[2]]) == true)
        #expect(known.isFull)
        #expect(known.admit(Array(links[..<3])) == true, "nothing new")
        #expect(known.admit([links[3]]) == false)
    }

    /// Two equal objects may lie in a store, and a client goes on with the one it saw first.
    @Test func anEqualObjectElsewhereDoesNotTakeTheFirstOnesPlace() {
        let first = Self.link(1)
        let second = StoredLink(digest: first.digest, places: Self.link(2).places)
        var known = KnownObjects(limit: 3)
        #expect(known.admit([first]) == true)
        #expect(known.admit([second]) == true)
        #expect(known[first.digest] == first)
    }
}
