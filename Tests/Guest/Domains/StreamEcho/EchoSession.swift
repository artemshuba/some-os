import Transport
import someOS

/// One accepted stream, on its way to the task that sends back what comes on it. An actor, so that the
/// stream can move into that task: the task takes it out once, and uses it alone.
actor EchoSession {
    private var stream: ByteStream?
    private let pages: EchoPages

    init(_ stream: consuming ByteStream, pages: EchoPages) {
        self.stream = .some(stream)
        self.pages = pages
    }

    /// Sends back every byte that comes, and ends the stream once its peer has. Each read waits until
    /// the write before has gone, so a peer that does not read stops its own stream and no other.
    func run() async {
        guard var stream = stream.take() else {
            return
        }

        do throws(StreamError) {
            while let bytes = try await stream.read(using: pages.allowance) {
                try await stream.write(bytes)
            }

            try await stream.finish()
        } catch {
            // The stream is over, and goes as it is: one that was not finished is reset.
            return
        }
    }
}
