import SwiftOS

/// A typed domain that checks the filler's buffer: each time the buffer comes, it checks every byte
/// the filler wrote and writes its own, then passes the buffer back. When the passes are done, it
/// takes a page of its own and faults on purpose while it holds it, so that the kernel must take
/// the page back from a domain that never dropped it.
public enum Checker: DomainProgram {
    public static let name: StaticString = "checker"

    /// The pages of its allowance, enough for the one it faults holding.
    public static let allowancePages = 1

    /// How many passes the buffer makes, both ways together, as the filler's.
    private static let passes = 100

    public static func run(_ grant: borrowing CheckerGrant) async {
        do throws(ChannelError) {
            for pass in stride(from: 1, to: passes, by: 2) {
                var buffer = try await grant.fromFiller.receive()

                guard holds(buffer, writtenFor: pass - 1) else {
                    await grant.console.write("found a byte the filler did not write")
                    return
                }

                write(&buffer, for: pass)
                try await grant.toFiller.send(buffer)
            }
        } catch {
            await grant.console.write("lost the buffer before the passes ended")
            return
        }

        await grant.console.write(
            "checked every byte the filler wrote and wrote its own, then faults on purpose holding a page")
        faultOnPurpose(holding: try? grant.allowance.take(pages: allowancePages))
    }

    /// The byte at `index` of the buffer as it is written for `pass`: the rule the filler shares.
    private static func byte(at index: Int, for pass: Int) -> UInt8 {
        UInt8(truncatingIfNeeded: index &* 7 &+ pass)
    }

    /// Whether every byte of `buffer` is as written for `pass`.
    private static func holds(_ buffer: borrowing PageBuffer, writtenFor pass: Int) -> Bool {
        buffer.withBytes { bytes in
            for index in bytes.indices where bytes[index] != byte(at: index, for: pass) {
                return false
            }

            return true
        }
    }

    /// Writes every byte of `buffer` for `pass`.
    private static func write(_ buffer: inout PageBuffer, for pass: Int) {
        buffer.withMutableBytes { bytes in
            for index in bytes.indices {
                bytes[index] = byte(at: index, for: pass)
            }
        }
    }

    /// Fails a run-time check while `page` is still held: the domain's end must give it back.
    private static func faultOnPurpose(holding page: borrowing PageBuffer?) {
        preconditionFailure("the checker faults on purpose")
    }
}
