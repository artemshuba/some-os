import CryptoKit
import StoreFormat
import Testing

struct SHA256Tests {
    /// `count` bytes that differ from their neighbors.
    private static func message(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
    }

    /// What macOS's own implementation gives for `bytes`, in hexadecimal.
    private static func reference(_ bytes: [UInt8]) -> String {
        CryptoKit.SHA256.hash(data: bytes).map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    /// The messages and digests NIST publishes as examples of FIPS 180-4: one block, and two.
    @Test(arguments: [
        ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        (
            "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        ),
    ])
    func theStandardsExamplesHaveTheirDigests(text: String, digest: String) {
        #expect(StoreFormat.SHA256.digest(of: Array(text.utf8).span).hexadecimal == digest)
    }

    /// Every length around the ends of the first blocks, where the padding changes its shape.
    @Test func everyLengthUpToThreeBlocksHasTheDigestMacOSGives() {
        for count in 0...200 {
            let message = Self.message(count)
            #expect(
                StoreFormat.SHA256.digest(of: message.span).hexadecimal == Self.reference(message),
                "the digest of \(count) bytes")
        }
    }

    @Test func theLargestObjectHasTheDigestMacOSGives() {
        let message = Self.message(StoreGeometry.maximumObjectByteCount)
        #expect(StoreFormat.SHA256.digest(of: message.span).hexadecimal == Self.reference(message))
    }

    @Test func aMessageGivenInTwoPartsHasTheDigestOfTheWhole() {
        let message = Self.message(200)
        let whole = StoreFormat.SHA256.digest(of: message.span)

        for cut in 0...message.count {
            var hash = StoreFormat.SHA256()
            hash.update(with: message.span.extracting(0..<cut))
            hash.update(with: message.span.extracting(cut..<message.count))
            #expect(hash.finish() == whole, "cut after \(cut) bytes")
        }
    }

    @Test func aDigestReadsBackFromItsBytes() {
        let digest = StoreFormat.SHA256.digest(of: Self.message(3).span)
        var bytes = [UInt8](repeating: 0xff, count: Digest.byteCount + 2)
        var span = bytes.mutableSpan
        digest.store(into: &span, at: 1)

        #expect(Digest(in: bytes.span, at: 1) == digest)
        #expect(bytes.first == 0xff && bytes.last == 0xff, "no byte outside the digest's is written")
    }
}
