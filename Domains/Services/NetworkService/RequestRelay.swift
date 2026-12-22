import Transport
import someOS

/// Passes the requests of one stream on to the main task, and tells it when the server lets the stream
/// go. Runs until then, or until it is cancelled: the main task does so when the stream is over.
final class RequestRelay: Sendable {
    private let tag: StreamTag
    private let requests: Receiver<StreamRequest>
    private let sink: EventSink

    init(tag: StreamTag, requests: consuming Receiver<StreamRequest>, sink: EventSink) {
        self.tag = tag
        self.requests = requests
        self.sink = sink
    }

    func listen() async {
        while true {
            var request: StreamRequest

            do throws(ChannelError) {
                request = try await requests.receive()
            } catch {
                if error == .closed {
                    try? await sink.send(NetworkEventKind.streamClosed(tag).event())
                }

                return
            }

            let event = NetworkEventKind.request(tag, request.kind).event(page: request.page.take())

            guard (try? await sink.send(event)) != nil else {
                return
            }
        }
    }
}
