import Screen
import SomeGraphics
import someOS

/// Coordinates an absolute wake stream, the model targets and independent client barriers.
struct FrameLoop {
    /// One completion per accepted motion. The final fence may precede the wait request.
    private enum Barrier {
        case idle
        case scheduled
        case waiting
    }

    private var tracks = LayerMotion()
    private var cadence: FrameCadence?
    private var barriers: [Barrier] = [.idle, .idle]
    private var event: UInt64 = 0
    private var rate: UInt64 = 0

    /// A client may redirect a motion without waiting for the last frame.
    mutating func command(
        _ animation: LayerRequest.Animation, by owner: LayerID.Owner, in scene: LayerScene,
        answering session: LayerSession, _ grant: borrowing LayerGrant
    ) async -> Bool {
        let response: LayerRequest.Result

        switch animation {
        case .waitForRest:
            guard barriers[owner.rawValue] == .scheduled else {
                try? await session.answers.send(Pair(.refused, nil))
                return true
            }

            if tracks.moving(owner) {
                barriers[owner.rawValue] = .waiting
                return true
            }

            barriers[owner.rawValue] = .idle
            response = .shown

        case .move(let id, let destination, let tick, let reduced):
            let now = grant.now()
            guard tick <= now, now - tick <= grant.frequency,
                (try? tracks.move(
                    id, by: owner, to: destination, at: Double(tick) / Double(grant.frequency),
                    in: scene, reduced: reduced)) != nil
            else {
                try? await session.answers.send(Pair(.refused, nil))
                return true
            }

            event = tick

            if cadence == nil {
                // The two stages of the demonstration exercise both budgets.
                rate = owner == .front ? 60 : 120
                guard let start = try? FrameCadence(start: now, frequency: grant.frequency, rate: rate),
                    (try? await grant.deadlines.send(start.wake)) != nil
                else { return false }

                cadence = start
            }

            barriers[owner.rawValue] = .scheduled
            response = .scheduled
        }

        try? await session.answers.send(Pair(response, nil))
        return true
    }

    /// Stop at the displayed translation. A client already blocked on a barrier
    /// cannot process gestures until its requested animation completes.
    mutating func hold(_ owner: LayerID.Owner) {
        if barriers[owner.rawValue] == .scheduled { cancel(owner) }
    }

    /// A nonanimated commit or disconnect supersedes the grant's current track.
    mutating func cancel(_ owner: LayerID.Owner) {
        barriers[owner.rawValue] = .idle
        tracks.cancel(owner)
    }

    /// Prepare one fresh sample after a wake. Only the display's return is observable.
    mutating func frame(
        _ scene: inout LayerScene, _ base: borrowing PageBuffer, _ top: borrowing PageBuffer,
        _ display: inout LayerDisplay, _ back: LayerSession, _ front: LayerSession, _ grant: borrowing LayerGrant
    ) async -> Bool {
        guard var slot = cadence else { return false }
        if !tracks.active {
            cadence = nil
            return true
        }

        let start = grant.now()
        let seconds = Double(start) / Double(grant.frequency)
        guard (try? tracks.advance(at: seconds, in: &scene)) != nil,
            await display.present(scene, base, top, copied: 0, grant, intermediate: tracks.active)
        else { return false }

        let wake = slot.wake
        let target = slot.target
        guard let skipped = try? slot.advance(after: display.completed) else { return false }
        await grant.console.write(
            "sample \(rate) \(grant.frequency) \(event) \(wake) \(start) \(target) \(display.ready) \(display.completed) \(skipped)"
        )

        for owner in [LayerID.Owner.back, .front] {
            guard barriers[owner.rawValue] == .waiting, !tracks.moving(owner) else { continue }
            barriers[owner.rawValue] = .idle
            let session = owner == .back ? back : front
            try? await session.answers.send(Pair(.shown, nil))
        }

        if tracks.active {
            cadence = slot
            return (try? await grant.deadlines.send(slot.wake)) != nil
        }

        cadence = nil
        return true
    }
}
