import Screen
import SomeGraphics
import someOS

/// A stopped client leaves both a visible image and a staged one for the compositor to retire.
public enum PostcardClient: DomainProgram {
    /// Diagnostic prefix for both clients.
    public static let name: StaticString = "postcard"

    /// The front client takes a single image. The back client tests replacement with two.
    public static var imagePages: Int { LayerOutput.imageBytes / PageBuffer.pageByteCount }

    public static func run(_ grant: borrowing PostcardGrant) async {
        if grant.owner == .front {
            guard (try? await grant.ready.receive()) == true else { return }
        } else {
            guard await exerciseRefusals(grant) else { return }
        }

        guard var image = try? grant.allowance.take(pages: imagePages), draw(grant.owner, into: &image) else {
            return
        }

        await grant.console.write("client \(grant.owner.rawValue) raster \(LayerOutput.imageBytes) bytes")
        let upload = LayerRequest(upload: Surface(image, frame: 2))
        guard let queued = try? await exchange(upload, grant) else { return }

        if grant.owner == .back {
            guard queued.first == .replaced, queued.second?.frame == 1 else { return }
            await grant.console.write("replaced 1 before presentation")
        } else {
            guard queued.first == .queued, queued.second == nil else { return }
        }

        let create = LayerRequest(commit: Postcards.placement(grant.owner))
        guard let shown = try? await exchange(create, grant), shown.first == .shown,
            var returned = shown.second, returned.frame == 2
        else { return }

        // Prove that the retained image survives immediate reuse of every returned byte.
        returned.pages.withMutableBytes { bytes in
            for i in 0..<bytes.count { bytes[i] = 0 }
        }

        if grant.events != nil {
            await interact(grant)
            return
        }

        if grant.owner == .back {
            guard (try? await grant.ready.receive()) == true else { return }
        }

        guard await move(grant) else { return }

        if grant.owner == .front {
            returned.frame = 3
            guard let staged = try? await exchange(LayerRequest(upload: returned), grant), staged.first == .queued
            else { return }

            await grant.console.write("moved without raster, holding frame")
            try? await grant.shown?.send(true)
            _ = try? await grant.hold?.receive()
        } else {
            await grant.console.write("survivor moved after disconnect")
        }
    }

    private static func move(_ grant: borrowing PostcardGrant) async -> Bool {
        let request: LayerRequest

        if let now = grant.now {
            let id = LayerID(grant.owner, 0)
            let goal = grant.owner == .front ? Point(92, 38) : Point(106, 60)
            let input = LayerRequest(animation: .move(id, goal, now(), reduced: false))
            guard let started = try? await exchange(input, grant), started.first == .scheduled else { return false }
            request = LayerRequest(animation: .waitForRest)
        } else {
            request = LayerRequest(commit: Postcards.placement(grant.owner, moved: true))
        }

        guard let moved = try? await exchange(request, grant) else { return false }
        return moved.first == .shown && moved.second == nil
    }

    private static func exerciseRefusals(_ grant: borrowing PostcardGrant) async -> Bool {
        if grant.now != nil {
            let empty = LayerRequest(animation: .waitForRest)
            if let reply = try? await exchange(empty, grant), reply.first == .refused && reply.second == nil {
                await grant.console.write("empty motion barrier refused")
            }
        }

        guard let short = try? grant.allowance.take(pages: 1),
            let refused = try? await exchange(LayerRequest(upload: Surface(short, frame: 0)), grant),
            refused.first == .refused, refused.second?.pages.byteCount == PageBuffer.pageByteCount,
            let page = try? grant.allowance.take(pages: imagePages),
            let first = try? await exchange(LayerRequest(upload: Surface(page, frame: 1)), grant),
            first.first == .queued
        else { return false }

        let foreign = LayerRequest(commit: Postcards.placement(.front))
        guard let denied = try? await exchange(foreign, grant), denied.first == .refused,
            let original = denied.second, original.frame == 1,
            let staged = try? await exchange(LayerRequest(upload: original), grant)
        else { return false }

        await grant.console.write("short and foreign refused, both returned")
        return staged.first == .queued
    }

    static func exchange(_ request: consuming LayerRequest, _ grant: borrowing PostcardGrant)
        async throws(ChannelError) -> LayerRequest.Reply
    {
        try await grant.requests.send(request)
        return try await grant.replies.receive()
    }

    private static func draw(_ owner: LayerID.Owner, into image: inout PageBuffer) -> Bool {
        let target = RasterTarget(
            width: LayerOutput.imageWidth, height: LayerOutput.imageHeight,
            rowBytes: LayerOutput.imageWidth * 4, format: .premultipliedBGRA8)
        var renderer = SoftwareRenderer()

        do throws(GraphicsError) {
            let drawing = try Postcards.drawing(owner)
            try image.withMutableBytes { bytes throws(GraphicsError) in
                try renderer.draw(drawing, target: target, into: &bytes)
            }
            return true
        } catch {
            return false
        }
    }
}
