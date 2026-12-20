import someOS

/// A driver domain: it drives the machine's virtio entropy device through a capability over the
/// device's queue, and nothing else.
///
/// The entropy device fills each buffer it is given with random bytes, and says how many it wrote
/// (virtio 1.3, 5.4.6). The domain takes one page from its allowance, gives it to the device three
/// times, each as a chain of the page's two halves, and checks each fill: the device wrote the whole
/// page, not only zeros, and not what it wrote the time before.
///
/// Before its fills, it asks for one the kernel must refuse: a page whose written segments overlap.
/// The page comes back when the refused request is dropped, or the fills could not take it.
///
/// The kernel runs it under a supervisor that starts each life on a fresh grant. The first life is
/// told to fault: it gives the device a page and faults on purpose before it takes it back, so that
/// the kernel must reset the device and take the page back before the next life's grant is made.
///
/// A life whose grant has a place to send a seed to does only that.
public enum Entropy: DomainProgram {
    public static let name: StaticString = "entropy"

    /// The pages of its allowance: the one page it gives the device.
    public static let allowancePages = 1

    /// How many times it has the device fill its page.
    private static let fills = 3

    /// How many segments each fill gives the device: the page's two halves, so that the device
    /// writes one request across a chain of two descriptors.
    private static let halves = 2

    /// The bytes of each half of a seed.
    private static let wordByteCount = 8

    /// The FNV-1a hash's starting value, for 64 bits: what tells two fills apart without keeping
    /// the first (Fowler, Noll and Vo's published parameters).
    private static let hashOffsetBasis: UInt64 = 0xcbf2_9ce4_8422_2325

    /// The FNV-1a hash's prime, for 64 bits.
    private static let hashPrime: UInt64 = 0x100_0000_01b3

    public static func run(_ grant: borrowing EntropyGrant) async {
        if grant.seeds != nil {
            await sendSeed(grant)
        } else if grant.faultsOnPurpose {
            await faultWithAPageOut(grant)
        } else {
            await fillThreeTimes(grant)
        }
    }

    /// The first life: gives the device a page to fill, and faults before it takes it back.
    private static func faultWithAPageOut(_ grant: borrowing EntropyGrant) async {
        do throws(PageError) {
            let page = try grant.allowance.take(pages: allowancePages)

            do throws(VirtioError) {
                var chain = VirtioWritableChain()
                let byteCount = page.byteCount
                let whole = chain.add(page)
                chain.deviceWrites(whole, bytes: 0..<byteCount)
                let request = try grant.device.submit(chain)
                await grant.console.write(
                    "gave the device a page to fill, and faults on purpose before it takes it back")
                faultOnPurpose(holding: request)
            } catch {
                await grant.console.write("could not give the device its page")
            }
        } catch {
            await grant.console.write("could not take a page")
        }
    }

    /// The second life: has the kernel refuse an overlap, then the device fill its page three times,
    /// and checks each fill.
    private static func fillThreeTimes(_ grant: borrowing EntropyGrant) async {
        let refused = await askForAnOverlap(grant)
        var page: PageBuffer

        do throws(PageError) {
            page = try grant.allowance.take(pages: allowancePages)
        } catch {
            await grant.console.write("could not take a page")
            return
        }

        await grant.console.write(
            refused
                ? "the kernel refused a request whose written segments overlap, and its page came back"
                : "the kernel did not refuse a request whose written segments overlap")

        var previousHash: UInt64?
        var asExpected = true

        for _ in 0..<fills {
            let written: Int

            do throws(VirtioError) {
                var chain = VirtioWritableChain()
                let byteCount = page.byteCount
                let whole = chain.add(page)

                // Each half of the page is a segment of its own: one request, two descriptors.
                chain.deviceWrites(whole, bytes: 0..<byteCount / halves)
                chain.deviceWrites(whole, bytes: byteCount / halves..<byteCount)

                var used = try await grant.device.submit(chain).completion()
                written = used.writtenByteCount
                page = used.take(whole)
            } catch {
                await grant.console.write("the device did not return its page")
                return
            }

            let hash = page.withBytes { hashOf($0) }
            asExpected = asExpected && written == page.byteCount && page.withBytes { holdsANonZeroByte($0) }
            asExpected = asExpected && hash != previousHash
            previousHash = hash
        }

        await grant.console.write(
            asExpected
                ? "the device filled 4 KiB with random bytes, \(fills) times, each different"
                : "the device filled its page short, with zeros only, or as the time before")
    }

    /// Has the device fill a page, and sends its first bytes as a seed. Sends nothing when the device
    /// wrote less, or only zeros.
    private static func sendSeed(_ grant: borrowing EntropyGrant) async {
        guard let page = try? grant.allowance.take(pages: allowancePages) else {
            return
        }

        var chain = VirtioWritableChain()
        let byteCount = page.byteCount
        let whole = chain.add(page)
        chain.deviceWrites(whole, bytes: 0..<byteCount)

        guard let request = try? grant.device.submit(chain), var used = try? await request.completion(),
            used.writtenByteCount == byteCount
        else {
            return
        }

        var filled = used.take(whole)
        let seed: (UInt64, UInt64)? = filled.withMutableBytes { bytes in
            guard holdsANonZeroByte(bytes.span) else {
                return nil
            }

            let words = (word(of: bytes.span, at: 0), word(of: bytes.span, at: wordByteCount))

            // The seed is a secret, and the page goes back to the kernel.
            for index in bytes.indices {
                bytes[index] = 0
            }

            return words
        }

        if let seed {
            try? await grant.seeds?.send(Pair(seed.0, seed.1))
        }
    }

    /// The word of ``wordByteCount`` bytes at `offset`.
    private static func word(of bytes: Span<UInt8>, at offset: Int) -> UInt64 {
        (0..<wordByteCount).reduce(0) { $0 << UInt8.bitWidth | UInt64(bytes[offset + $1]) }
    }

    /// Gives the device a page whose two segments the device writes overlap; returns whether the
    /// kernel refused it as an invalid chain. The refused chain is dropped, and its page goes back to
    /// the allowance.
    private static func askForAnOverlap(_ grant: borrowing EntropyGrant) async -> Bool {
        do throws(PageError) {
            var chain = VirtioWritableChain()
            let page = try grant.allowance.take(pages: allowancePages)
            let byteCount = page.byteCount
            let whole = chain.add(page)
            chain.deviceWrites(whole, bytes: 0..<byteCount)
            chain.deviceWrites(whole, bytes: 0..<byteCount / halves)

            do throws(VirtioError) {
                _ = try grant.device.submit(chain)
                return false
            } catch {
                return error == .invalidChain
            }
        } catch {
            return false
        }
    }

    /// The FNV-1a hash of `bytes`, 64 bits.
    private static func hashOf(_ bytes: Span<UInt8>) -> UInt64 {
        var hash = hashOffsetBasis

        for index in bytes.indices {
            hash = (hash ^ UInt64(bytes[index])) &* hashPrime
        }

        return hash
    }

    /// Whether `bytes` holds a byte that is not zero.
    private static func holdsANonZeroByte(_ bytes: Span<UInt8>) -> Bool {
        for index in bytes.indices where bytes[index] != 0 {
            return true
        }

        return false
    }

    /// Fails a run-time check while `request`'s page is with the device: the fault that ends the
    /// first life.
    private static func faultOnPurpose(holding request: borrowing VirtioRequest) {
        preconditionFailure("the first life of the entropy domain faults on purpose")
    }
}
