import HTTP
import Transport
import someOS

/// One accepted stream of the web server: it reads the head of one request, sends one response, ends
/// its side and reads what the client still sends, so that closing does not reset the connection.
///
/// An actor, so that the stream can move into the task that serves it: the task takes it out once, and
/// uses it alone. A stream it gives up on goes without being finished, which resets the connection.
actor SiteSession {
    /// How long the whole head of the request may take to arrive, from the connection's acceptance.
    private static let headWaitNanoseconds: UInt64 = 10_000_000_000

    /// How long each page of the response may wait for the connection to take it.
    private static let writeWaitNanoseconds: UInt64 = 10_000_000_000

    /// How long the server reads what the client still sends after the response.
    private static let drainWaitNanoseconds: UInt64 = 2_000_000_000

    /// How many bytes the server reads after the response before it gives up on the client.
    private static let drainByteLimit = 65_536

    private var stream: ByteStream?
    private let tools: SiteTools

    init(_ stream: consuming ByteStream, tools: SiteTools) {
        self.stream = .some(stream)
        self.tools = tools
    }

    /// Answers the stream's request. A stream whose client ends before its head, or that fails, ends as
    /// it is.
    func run() async {
        guard var stream = stream.take() else {
            return
        }

        do throws(StreamError) {
            guard let outcome = try await readHead(of: &stream) else {
                try await stream.finish()
                return
            }

            // A request of the test build breaks the server or the driver before its response, which
            // its client therefore never gets.
            let answer = SiteAnswer(to: outcome, from: tools.site)
            await act(on: answer.action)
            try await send(answer, on: &stream)
            try await stream.finish()
            await drain(&stream)
        } catch {
            return
        }
    }

    // MARK: - Request

    /// Reads the request's head until it is complete or refused, or its time runs out; nil when the
    /// client ends before.
    private func readHead(of stream: inout ByteStream) async throws(StreamError) -> HeadOutcome? {
        guard let limits = RequestLimits() else { return .rejected(.fieldsTooLarge) }

        var parser = RequestHeadParser(limits: limits)
        let deadline = tools.deadline(after: Self.headWaitNanoseconds)
        while true {
            let bytes: StreamBytes?

            do throws(StreamError) {
                bytes = try await stream.read(using: tools.allowance, until: deadline, on: tools.clock)
            } catch .timedOut {
                return .rejected(.requestTimeout)
            }

            guard let bytes else { return nil }

            let outcome = bytes.withBytes { span in
                var outcome = HeadOutcome.needsMore
                var index = 0
                while outcome == .needsMore, index < span.count {
                    outcome = parser.receive(span[index])
                    index += 1
                }

                return outcome
            }

            if outcome != .needsMore { return outcome }
        }
    }

    // MARK: - Response

    /// Writes the head and content of `answer`, a page at a time.
    private func send(_ answer: SiteAnswer, on stream: inout ByteStream) async throws(StreamError) {
        var bytes = answer.head.encoded()
        bytes.append(contentsOf: answer.content)

        var start = 0
        while start < bytes.count {
            let count = min(PageBuffer.pageByteCount, bytes.count - start)
            let page = try fill(from: bytes[start..<(start + count)])
            let deadline = tools.deadline(after: Self.writeWaitNanoseconds)
            try await stream.write(page, until: deadline, on: tools.clock)
            start += count
        }
    }

    /// A page of the server's that holds `bytes`.
    private func fill(from bytes: ArraySlice<UInt8>) throws(StreamError) -> StreamBytes {
        var page: PageBuffer

        do throws(PageError) {
            page = try tools.allowance.take(pages: 1)
        } catch {
            throw .outOfResources
        }

        page.withMutableBytes { target in
            for (offset, byte) in bytes.enumerated() {
                target[offset] = byte
            }
        }

        return StreamBytes(page, count: bytes.count)
    }

    // MARK: - End

    /// Reads and drops what the client still sends, until it ends, for a while and a number of bytes.
    private func drain(_ stream: inout ByteStream) async {
        let deadline = tools.deadline(after: Self.drainWaitNanoseconds)
        var count = 0
        while count < Self.drainByteLimit,
            let bytes = try? await stream.read(using: tools.allowance, until: deadline, on: tools.clock)
        {
            count += bytes.count
        }
    }

    /// Does what the test build's request asked for, before its response.
    private func act(on action: SiteAction) async {
        #if SITE_TEST
            switch action {
            case .none:
                return

            case .faultSite:
                preconditionFailure("the web server was asked to fault")

            case .faultLink:
                await armFaultOfTheDriver()
            }
        #endif
    }

    #if SITE_TEST
        /// Asks the kernel to break the network driver at its next transmission, and waits until it is armed,
        /// so that the next thing the server sends breaks it.
        private func armFaultOfTheDriver() async {
            do throws(ChannelError) {
                let armed = try makeChannel(of: Bool.self, capacity: 1)
                try await tools.linkFaults.send(armed.first)
                _ = try await armed.second.receive()
            } catch {
                preconditionFailure("the web server could not ask for a fault of the driver")
            }
        }
    #endif
}
