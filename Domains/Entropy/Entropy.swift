import SwiftOS

/// A driver domain: it drives the machine's virtio entropy device through a capability over the
/// device's queue, and nothing else.
///
/// The entropy device fills each buffer it is given with random bytes, and says how many it wrote
/// (virtio 1.3, 5.4.6). The domain takes one page from its allowance, gives it to the device three
/// times, and checks each fill: the device wrote the whole page, not only zeros, and not what it
/// wrote the time before.
///
/// The kernel runs it under a supervisor that starts each life on a fresh grant. The first life is
/// told to fault: it gives the device a page and faults on purpose before it takes it back, so that
/// the kernel must reset the device and take the page back before the next life's grant is made.
public enum Entropy: DomainProgram {
    public static let name: StaticString = "entropy"

    /// The pages of its allowance: the one page it gives the device.
    public static let allowancePages = 1

    /// How many times it has the device fill its page.
    private static let fills = 3

    /// The FNV-1a hash's starting value, for 64 bits: what tells two fills apart without keeping
    /// the first (Fowler, Noll and Vo's published parameters).
    private static let hashOffsetBasis: UInt64 = 0xcbf2_9ce4_8422_2325

    /// The FNV-1a hash's prime, for 64 bits.
    private static let hashPrime: UInt64 = 0x100_0000_01b3

    public static func run(_ grant: borrowing EntropyGrant) async {
        if grant.faultsOnPurpose {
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
                let request = try grant.device.submit(page, for: .deviceWrites)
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

    /// The second life: has the device fill its page three times, and checks each fill.
    private static func fillThreeTimes(_ grant: borrowing EntropyGrant) async {
        var page: PageBuffer

        do throws(PageError) {
            page = try grant.allowance.take(pages: allowancePages)
        } catch {
            await grant.console.write("could not take a page")
            return
        }

        var previousHash: UInt64?
        var asExpected = true

        for _ in 0..<fills {
            let written: Int

            do throws(VirtioError) {
                let used = try await grant.device.submit(page, for: .deviceWrites).completion()
                written = used.writtenByteCount
                page = used.buffer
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
