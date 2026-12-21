import Transport
import someOS

/// A controlled service holds the answer to finish until the caller has cancelled its wait.
/// Then it sends the one answer and closes. Retrying must need no second request.
actor InterruptedFinish {
    private var listener: StreamListener?
    private var stream: ByteStream?

    private init(_ offers: consuming Sender<StreamOffer>) {
        listener = .some(StreamListener(offers: offers))
        stream = nil
    }

    /// Whether a second caller can collect the first caller's answer.
    static func canResume() async -> Bool {
        guard let offers = try? makeChannel(of: StreamOffer.self, capacity: 1) else { return false }
        let owner = InterruptedFinish(offers.first)
        let task = Task { await owner.begin() }

        guard let offer = try? await offers.second.receive() else { return false }
        let peer = StreamPeer(address: 0, port: 1)
        guard (try? await offer.second.send(StreamReply(.opened(peer)))) != nil,
            let request = try? await offer.first.receive(), request.kind == .finish
        else { return false }

        task.cancel()
        guard await task.value, (try? await offer.second.send(StreamReply(.finished))) != nil else {
            return false
        }

        _ = consume offer
        return await owner.resume()
    }

    /// Leaves the stream with its finish still in progress.
    private func begin() async -> Bool {
        guard var listener = listener.take(), var accepted = try? await listener.accept() else { return false }

        do throws(StreamError) {
            try await accepted.finish()
            return false
        } catch {
            stream = .some(accepted)
            return error == .cancelled
        }
    }

    private func resume() async -> Bool {
        guard var stream = stream.take() else { return false }
        return (try? await stream.finish()) != nil
    }
}
