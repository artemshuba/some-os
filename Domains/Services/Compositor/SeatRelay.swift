import Screen
import SomeGraphics
import someOS

/// Compress only adjacent positions from the same source. A transition is always a barrier.
final class SeatRelay: Sendable {
    private let reports: Receiver<SeatPacket>
    private let events: Sender<LayerSession.Event>

    init(_ reports: consuming Receiver<SeatPacket>, _ events: consuming Sender<LayerSession.Event>) {
        self.reports = reports
        self.events = events
    }

    func listen() async {
        while var pending = try? await reports.receive() {
            for _ in 0..<31 {
                guard let next = reports.receiveWithoutWaiting() else { break }
                if !merges(pending, next) {
                    guard (try? await events.send(Pair(.input(pending), nil))) != nil else { return }
                }
                pending = next
            }
            guard (try? await events.send(Pair(.input(pending), nil))) != nil else { return }
        }
    }

    private func merges(_ a: SeatPacket, _ b: SeatPacket) -> Bool {
        guard case .pointer(let first, let old, _) = a, case .pointer(let second, let new, _) = b else {
            return false
        }
        return first == second && old.motionOnly && new.motionOnly && old.buttons == new.buttons
    }
}
