import SiteFormat
import Transport
import someOS

/// What one client sends, part by part, and the way to answer it.
struct PublicationInput: ~Copyable {
    /// How long the publisher waits for the next bytes of a client.
    private static let silenceNanoseconds: UInt64 = 10_000_000_000

    /// How long a transfer may take in all, beside the time for its bytes at the lowest rate. A client that sends
    /// one now and then would otherwise keep every other client out.
    private static let baseNanoseconds: UInt64 = 30_000_000_000

    /// The lowest rate a client may send at: a page a second.
    private static let bytesPerSecond: UInt64 = 4096

    private static let nanosecondsPerSecond: UInt64 = 1_000_000_000

    /// How long the publisher reads what the client still sends after the answer, so that closing does not reset
    /// the connection before the client has read it.
    private static let drainNanoseconds: UInt64 = 10_000_000_000

    /// How long the connection may take the answer.
    private static let answerNanoseconds: UInt64 = 10_000_000_000

    private var stream: ByteStream
    private var parser = PublicationParser()

    /// The bytes that came last, until all were parsed.
    private var page: StreamBytes?

    /// How many of them were.
    private var position = 0

    /// When all of the transfer must have come.
    private var end: ClockInstant

    /// Whether the client ended its bytes.
    private var hasEnded = false

    /// What comes on `stream`, accepted now by the clock of `tools`.
    init(_ stream: consuming ByteStream, using tools: PublisherTools) {
        self.stream = stream
        page = nil
        end = tools.deadline(after: Self.baseNanoseconds)
    }

    // MARK: - Reading

    /// The next part of what the client sends; nil once all of it came and is right. Never one that says
    /// ``PublicationEvent/needsMore`` or ``PublicationEvent/refused(_:)``.
    mutating func next(using tools: PublisherTools) async throws(PublisherError) -> PublicationEvent? {
        while true {
            switch nextInPage() {
            case .needsMore:
                page = nil
                position = 0

                guard try await readPage(using: tools) else {
                    if let refusal = parser.end() { throw .refused(.transfer(refusal)) }
                    return nil
                }

            case .refused(let refusal):
                throw .refused(.transfer(refusal))

            case let event:
                return event
            }
        }
    }

    /// Gives the client time for `byteCount` bytes from now on.
    mutating func allowTime(forBytes byteCount: UInt64, using tools: PublisherTools) {
        let (nanoseconds, overflows) = (byteCount / Self.bytesPerSecond)
            .multipliedReportingOverflow(by: Self.nanosecondsPerSecond)
        end = tools.deadline(after: Self.baseNanoseconds).advanced(byNanoseconds: overflows ? .max : nanoseconds)
    }

    /// Copies the bytes of `range`, part of what the last ``PublicationEvent/content(_:file:offset:)`` gave, into
    /// `buffer` from `start` on.
    func copyBytes(_ range: Range<Int>, into buffer: inout PageBuffer, at start: Int) {
        page?.withBytes { source in
            buffer.withMutableBytes { target in
                for index in range {
                    target[start + index - range.lowerBound] = source[index]
                }
            }
        }
    }

    /// What the bytes that came last say next.
    private mutating func nextInPage() -> PublicationEvent {
        guard let page = page.take() else {
            return .needsMore
        }

        let event = page.withBytes { bytes in parser.next(in: bytes, from: &position) }
        self.page = .some(page)
        return event
    }

    /// Waits for more bytes. Returns false when the client ended them.
    private mutating func readPage(using tools: PublisherTools) async throws(PublisherError) -> Bool {
        let deadline = min(end, tools.deadline(after: Self.silenceNanoseconds))

        do throws(StreamError) {
            page = try await stream.read(using: tools.allowance, until: deadline, on: tools.clock)
        } catch {
            switch error {
            case .timedOut: throw .refused(.tooSlow)
            case .outOfResources: throw .refused(.unavailable)
            default: throw .clientGone
            }
        }

        hasEnded = page == nil
        return !hasEnded
    }

    // MARK: - Answering

    /// Sends the client `answer` and ends the connection. One refused in the middle of a transfer still sends:
    /// this reads and drops that for a while, until the client has seen the answer.
    consuming func finish(with answer: PublisherAnswer, using tools: PublisherTools) async {
        page = nil

        do throws(StreamError) {
            let bytes = try Self.page(of: answer.line, from: tools.allowance)
            try await stream.write(bytes, until: tools.deadline(after: Self.answerNanoseconds), on: tools.clock)
            try await stream.finish()
        } catch {
            return
        }

        let deadline = tools.deadline(after: Self.drainNanoseconds)

        while let _ = try? await stream.read(using: tools.allowance, until: deadline, on: tools.clock) {}
    }

    /// `line` in a page of `allowance`, which it is far shorter than.
    private static func page(
        of line: [UInt8], from allowance: borrowing PageAllowance
    ) throws(StreamError) -> StreamBytes {
        var page: PageBuffer

        do throws(PageError) {
            page = try allowance.take(pages: 1)
        } catch {
            throw .outOfResources
        }

        page.withMutableBytes { bytes in
            for index in line.indices {
                bytes[index] = line[index]
            }
        }

        return StreamBytes(page, count: line.count)
    }
}
