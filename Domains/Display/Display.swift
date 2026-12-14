import SwiftOS

/// A driver domain: it drives the machine's virtio GPU in 2D and shows a test pattern.
///
/// It asks the GPU for its screen's size, makes a resource of that size on the host, draws eight
/// colour bars into a frame of its own pages, attaches the frame to the device, which may read it
/// from then on, and has the screen show it (virtio 1.3, 5.7.6.1 and 5.7.6.2). The kernel writes
/// the memory entries that name the frame's pages; the domain writes only the commands.
///
/// Then it lets the frame go while the device still backs the resource with it, draws white into
/// pages it takes again, and has the device show the resource once more: the screen still shows the
/// bars, as the kernel keeps an attached frame's pages until the device is reset. It says its frame
/// is shown and waits until the kernel lets it end, so that the screen can be checked meanwhile.
public enum Display: DomainProgram {
    public static let name: StaticString = "display"

    /// The pages of its allowance: one for its commands, and two frames of the machine's 640x480
    /// pixels of 4 bytes, 300 pages each: the one it shows, and the one it takes after letting the
    /// first go, while the first's pages still count until the device is reset.
    public static let allowancePages = 601

    /// The pages of its commands and responses.
    private static let commandPages = 1

    /// The resource it makes; the guest picks the ids, and zero means none (virtio 1.3, 5.7.6.8).
    private static let resourceID: UInt32 = 1

    /// The scanout it shows the resource on: the first.
    private static let scanoutID: UInt32 = 0

    /// `VIRTIO_GPU_FORMAT_B8G8R8X8_UNORM`, the layout of ``TestPattern``'s pixels.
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

    public static func run(_ grant: borrowing DisplayGrant) async {
        var control: GPUControl

        do throws(PageError) {
            control = GPUControl(page: try grant.allowance.take(pages: commandPages))
        } catch {
            await grant.console.write("could not take a page for its commands")
            return
        }

        guard let mode = await findMode(&control, grant) else {
            return
        }

        await grant.console.write("found a \(mode.width)x\(mode.height) screen on its first scanout")

        guard let frame = await showPattern(in: mode, &control, grant) else {
            return
        }

        await grant.console.write("showed eight bars through a frame of \(mode.framePages) pages its device keeps")

        guard await showAfterLettingGo(frame, in: mode, &control, grant) else {
            return
        }

        await grant.console.write(
            "let go of its frame, drew white into another, and had its device show the first again")
        try? await grant.shown.send(true)
        _ = try? await grant.hold.receive()
    }

    /// Asks the GPU for its first scanout's size; nil, after a line, when it has none enabled.
    private static func findMode(_ control: inout GPUControl, _ grant: borrowing DisplayGrant) async -> DisplayMode? {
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

        return DisplayMode(width: Int(reply.words[widthWord]), height: Int(reply.words[heightWord]))
    }

    /// Makes the resource, draws the bars into a frame, attaches it as the resource's backing, and
    /// has the first scanout show it; returns the frame, or nil after a line.
    private static func showPattern(
        in mode: DisplayMode,
        _ control: inout GPUControl,
        _ grant: borrowing DisplayGrant
    ) async -> AttachedBuffer? {
        let size = [resourceID, pixelFormat, UInt32(mode.width), UInt32(mode.height)]

        guard await command(.createResource, size, &control, grant) != nil else {
            return nil
        }

        var pages: PageBuffer

        do throws(PageError) {
            pages = try grant.allowance.take(pages: mode.framePages)
        } catch {
            await grant.console.write("could not take the pages of a frame")
            return nil
        }

        pages.withMutableBytes { bytes in TestPattern.draw(into: &bytes, width: mode.width, height: mode.height) }
        let frame: AttachedBuffer

        do throws(VirtioError) {
            frame = try grant.device.attach(pages)
        } catch {
            await grant.console.write("could not attach its frame to its device")
            return nil
        }

        guard await attach(frame, &control, grant),
            await command(.setScanout, mode.wholeScreen + [scanoutID, resourceID], &control, grant) != nil,
            await present(mode, &control, grant)
        else {
            return nil
        }

        return frame
    }

    /// Lets `frame` go, draws white into pages taken anew, and has the device show the resource
    /// again; returns whether it did. The resource is still backed by the frame's pages, which the
    /// kernel keeps: the white pages are others.
    private static func showAfterLettingGo(
        _ frame: consuming AttachedBuffer,
        in mode: DisplayMode,
        _ control: inout GPUControl,
        _ grant: borrowing DisplayGrant
    ) async -> Bool {
        _ = consume frame
        var other: PageBuffer

        do throws(PageError) {
            other = try grant.allowance.take(pages: mode.framePages)
        } catch {
            await grant.console.write("could not take pages again after letting its frame go")
            return false
        }

        other.withMutableBytes { bytes in TestPattern.fill(&bytes, with: TestPattern.full) }
        let shown = await present(mode, &control, grant)
        _ = consume other
        return shown
    }

    /// Has the device copy the frame into the resource and show the resource on the screen.
    private static func present(
        _ mode: DisplayMode,
        _ control: inout GPUControl,
        _ grant: borrowing DisplayGrant
    ) async -> Bool {
        // `TRANSFER_TO_HOST_2D` takes a 64-bit offset into the resource, zero, then the resource.
        let transfer = mode.wholeScreen + [0, 0, resourceID, 0]
        let flush = mode.wholeScreen + [resourceID, 0]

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

        return await check(reply, of: command, grant) ? reply : nil
    }

    /// Whether `reply` says the device did `command`; writes a line when it does not.
    private static func check(_ reply: GPUReply, of command: GPUCommand, _ grant: borrowing DisplayGrant) async -> Bool
    {
        guard reply.type == command.doneType else {
            let response = String(reply.type, radix: 16)
            await grant.console.write("its device refused \(command.name) with response 0x\(response)")
            return false
        }

        return true
    }
}
