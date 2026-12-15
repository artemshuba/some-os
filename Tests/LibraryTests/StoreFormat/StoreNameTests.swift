import Testing

@testable import StoreFormat

struct StoreNameTests {
    /// The bytes `name` takes in the format.
    private static func bytes(of name: StoreName) -> [UInt8] {
        var bytes = [UInt8](repeating: 0xff, count: StoreName.byteCount)
        var span = bytes.mutableSpan
        name.store(into: &span, at: 0)
        return bytes
    }

    @Test(arguments: ["a", "welcome", "привет", String(repeating: "x", count: StoreName.maximumByteCount)])
    func aNameReadsBackFromItsTextAndItsBytes(text: String) throws {
        let name = try #require(StoreName(text))

        #expect(name.text == text)
        #expect(StoreName(in: Self.bytes(of: name).span, at: 0) == name)
    }

    @Test(arguments: ["", "a\0b", String(repeating: "x", count: StoreName.maximumByteCount + 1)])
    func textThatIsEmptyTooLongOrHoldsAZeroIsNoName(text: String) {
        #expect(StoreName(text) == nil)
    }

    @Test func bytesAreNoNameWithoutTextOrWithSomethingAfterItOrOutsideUTF8() {
        let empty = [UInt8](repeating: 0, count: StoreName.byteCount)
        #expect(StoreName(in: empty.span, at: 0) == nil, "no text")

        var gap = Self.bytes(of: "ab")
        gap[5] = 1
        #expect(StoreName(in: gap.span, at: 0) == nil, "a byte after the zeros")

        var invalid = Self.bytes(of: "ab")
        invalid[1] = 0xff
        #expect(StoreName(in: invalid.span, at: 0) == nil, "text that is not UTF-8")

        let endless = [UInt8](repeating: 0x61, count: StoreName.byteCount)
        #expect(StoreName(in: endless.span, at: 0) == nil, "no zero at the end")
    }

    @Test func namesAreInTheOrderOfTheirBytes() {
        let names: [StoreName] = ["a", "aa", "ab", "abcdefgh", "abcdefghi", "b", "\u{e9}"]

        #expect(names.shuffled().sorted() == names)
    }

    @Test(arguments: [
        ("store.root", true), ("store.", true), ("store", false), ("storeroot", false), ("a.store.b", false),
    ])
    func onlyNamesThatStartWithStoreAndADotAreTheStores(text: String, isTheStores: Bool) throws {
        #expect(try #require(StoreName(text)).belongsToTheStore == isTheStores)
    }
}
