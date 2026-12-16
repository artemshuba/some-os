import Screen
import someOS

/// A driver domain: it drives the machine's virtio GPU in 2D, and shows whatever the compositor
/// draws into its frame.
///
/// It asks the GPU for its screen's size, makes a resource of that size on the host, takes a frame
/// of its own pages, attaches it to the device as the resource's backing, which the device may read
/// from then on, and has the first scanout show the resource (virtio 1.3, 5.7.6.1 and 5.7.6.2). The
/// kernel writes the memory entries that name the frame's pages; the domain writes only the
/// commands.
///
/// Then it hands the frame over to the compositor, and each time the frame comes back drawn has the
/// device copy it to the resource and the screen show it, and hands it over again. It ends when the
/// compositor does. A life the kernel asks to fault does so on purpose after a given frame, once it
/// handed the frame back: its device is reset, and the next life starts on a fresh grant.
public enum Display: DomainProgram {
    public static let name: StaticString = "display"

    /// The pages of its allowance: one for its commands, and a frame of the screen, 300 pages.
    public static let allowancePages = 301

    /// The pages of its commands and responses.
    private static let commandPages = 1

    /// The resource it makes; the guest picks the ids, and zero means none (virtio 1.3, 5.7.6.8).
    private static let resourceID: UInt32 = 1

    /// The scanout it shows the resource on: the first.
    private static let scanoutID: UInt32 = 0

    /// `VIRTIO_GPU_FORMAT_B8G8R8X8_UNORM`, the layout of ``Screen``.
    private static let pixelFormat: UInt32 = 2

    /// The words of the first scanout's entry in the display information: x, y, width, height,
    /// enabled and flags.
    private static let scanoutWordCount = 6

    /// Where the width lies in a scanout's entry.
    private static let widthWord = 2

    /// Where the height lies in a scanout's entry.
    private static let heightWord = 3

    /// Where the flag that a scanout is enabled lies in its entry.
    private static let enabledWord = 4

    /// The whole screen, as a command's `virtio_gpu_rect`: x, y, width and height.
    private static func wholeScreen(_ mode: ScreenMode) -> [UInt32] {
        [0, 0, UInt32(mode.width), UInt32(mode.height)]
    }

    public static func run(_ grant: borrowing DisplayGrant) async {
        var control: GPUControl

        do throws(PageError) {
            control = GPUControl(page: try grant.allowance.take(pages: commandPages))
        } catch {
            await grant.console.write("could not take a page for its commands")
            return
        }

        guard let mode = await findScreen(&control, grant), let frame = await attachFrame(mode, &control, grant) else {
            return
        }

        await grant.console.write("attached a frame of \(mode.pages) pages, and hands it to the compositor")
        try? await grant.ready?.send(mode)
        await showFrames(handingOver: frame, mode, &control, grant)
    }

    /// Asks the GPU for its first scanout's size; returns whether it is the screen's, after a line
    /// either way.
    private static func findScreen(_ control: inout GPUControl, _ grant: borrowing DisplayGrant) async -> ScreenMode? {
        guard
            let reply = await command(
                .getDisplayInfo, [], replyWordCount: scanoutWordCount, &control, grant)
        else {
            return nil
        }

        guard reply.words[enabledWord] != 0 else {
            await grant.console.write("found its first scanout disabled")
            return nil
        }

        let width = Int(reply.words[widthWord])
        let height = Int(reply.words[heightWord])
        await grant.console.write("found a \(width)x\(height) screen on its first scanout")

        if let required = grant.requiredMode, width != required.width || height != required.height {
            await grant.console.write("shows only a \(required.width)x\(required.height) screen")
            return nil
        }

        return ScreenMode(width: width, height: height)
    }

    /// Makes the resource, takes a frame, attaches it as the resource's backing, and has the first
    /// scanout show the resource; returns the frame, or nil after a line.
    private static func attachFrame(
        _ mode: ScreenMode,
        _ control: inout GPUControl,
        _ grant: borrowing DisplayGrant
    ) async -> AttachedBuffer? {
        let size = [resourceID, pixelFormat, UInt32(mode.width), UInt32(mode.height)]

        guard await command(.createResource, size, &control, grant) != nil else {
            return nil
        }

        let pages: PageBuffer

        do throws(PageError) {
            pages = try grant.allowance.take(pages: mode.pages)
        } catch {
            await grant.console.write("could not take the pages of a frame")
            return nil
        }

        let frame: AttachedBuffer

        do throws(VirtioError) {
            frame = try grant.device.attach(pages)
        } catch {
            await grant.console.write("could not attach its frame to its device")
            return nil
        }

        guard await attach(frame, &control, grant),
            await command(.setScanout, wholeScreen(mode) + [scanoutID, resourceID], &control, grant) != nil
        else {
            return nil
        }

        return frame
    }

    /// Hands `frame` over, then shows it each time it comes back drawn and hands it over again,
    /// until the compositor ends; faults on purpose after the frame the grant names.
    private static func showFrames(
        handingOver frame: consuming AttachedBuffer,
        _ mode: ScreenMode,
        _ control: inout GPUControl,
        _ grant: borrowing DisplayGrant
    ) async {
        var shownCount = 0
        var handed = await handOver(frame, grant)

        // The compositor closes its end when it ends: the frame is with it, or let go.
        while handed {
            let drawn: AttachedBuffer

            do throws(ChannelError) {
                drawn = try await grant.drawn.receive()
            } catch {
                break
            }

            guard await present(mode, &control, grant) else {
                return
            }

            shownCount += 1
            handed = await handOver(drawn, grant)

            if shownCount == grant.faultsAfterFrames {
                await grant.console.write("showed \(shownCount) frames, and faults on purpose")
                faultOnPurpose()
            }
        }

        await grant.console.write("showed \(shownCount) frames")
    }

    /// Hands `frame` over to the compositor; returns whether it did.
    private static func handOver(_ frame: consuming AttachedBuffer, _ grant: borrowing DisplayGrant) async -> Bool {
        do throws(ChannelError) {
            try await grant.frames.send(frame)
            return true
        } catch {
            return false
        }
    }

    /// Has the device copy the frame into the resource and show the resource on the screen.
    private static func present(_ mode: ScreenMode, _ control: inout GPUControl, _ grant: borrowing DisplayGrant) async
        -> Bool
    {
        // `TRANSFER_TO_HOST_2D` takes a 64-bit offset into the resource, zero, then the resource.
        let transfer = wholeScreen(mode) + [0, 0, resourceID, 0]
        let flush = wholeScreen(mode) + [resourceID, 0]

        guard await command(.transferToHost, transfer, &control, grant) != nil else {
            return false
        }

        return await command(.flushResource, flush, &control, grant) != nil
    }

    /// Attaches `frame` as the resource's backing; returns whether the device did, after a line when
    /// it did not.
    private static func attach(
        _ frame: borrowing AttachedBuffer,
        _ control: inout GPUControl,
        _ grant: borrowing DisplayGrant
    ) async -> Bool {
        guard let reply = await control.attach(frame, to: resourceID, on: grant.device) else {
            await grant.console.write("lost its device")
            return false
        }

        return await check(reply, of: .attachBacking, grant)
    }

    /// Sends `command` with `words`; returns the reply with `replyWordCount` words when the device
    /// did it, or nil after a line.
    private static func command(
        _ command: GPUCommand,
        _ words: [UInt32],
        replyWordCount: Int = 0,
        _ control: inout GPUControl,
        _ grant: borrowing DisplayGrant
    ) async -> GPUReply? {
        guard let reply = await control.send(command, words, replyWordCount: replyWordCount, on: grant.device) else {
            await grant.console.write("lost its device")
            return nil
        }

        return await check(reply, of: command, wordCount: replyWordCount, grant) ? reply : nil
    }

    /// Whether `reply` says the device did `command`, with `wordCount` words of its data; writes a
    /// line when it does not.
    private static func check(
        _ reply: GPUReply,
        of command: GPUCommand,
        wordCount: Int = 0,
        _ grant: borrowing DisplayGrant
    ) async -> Bool {
        guard reply.type != GPUReply.noType else {
            await grant.console.write("its device answered \(command.name) short of a response")
            return false
        }

        guard reply.type == command.doneType else {
            let response = String(reply.type, radix: 16)
            await grant.console.write("its device refused \(command.name) with response 0x\(response)")
            return false
        }

        guard reply.words.count == wordCount else {
            await grant.console.write("its device answered \(command.name) short of its data")
            return false
        }

        return true
    }

    /// Faults, as the life the kernel asked to, with its frame handed over and its device live.
    private static func faultOnPurpose() {
        preconditionFailure("a life of the display faults on purpose")
    }
}
