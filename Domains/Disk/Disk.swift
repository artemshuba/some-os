import Block
import SwiftOS

/// A driver domain: it drives the machine's virtio block device, and serves its clients'
/// ``BlockRequest``s over a channel.
///
/// It reads the disk's size from the device's configuration and its agreed features, then checks
/// that it reads the device's answers: it asks for a sector past the disk's end, which the device
/// must fail. Then it serves its clients until the last lets go. A client's buffer goes to the
/// device and back in the answer, never copied; a request that does not fit the disk is refused
/// before the device sees it. A disk the kernel asks to leave early does so around the request its
/// grant names, so that a kernel built to test its clients can show they end.
public enum Disk: DomainProgram {
    public static let name: StaticString = "disk"

    /// The pages of its allowance: one for the headers and statuses of its requests, and one for
    /// its check of the device.
    public static let allowancePages = 2

    /// The pages of the header and status of every request.
    private static let headerPages = 1

    /// The pages its check of the device reads into.
    private static let checkPages = 1

    /// An offset no virtio MMIO device's configuration reaches on QEMU's `virt`: a slot's window is
    /// 512 bytes, its configuration the last 256 of them. The kernel must refuse it.
    private static let outsideConfigurationOffset = 256

    public static func run(_ grant: borrowing DiskGrant) async {
        let geometry: BlockGeometry

        do throws(VirtioError) {
            geometry = try BlockGeometry(of: grant.device)
        } catch {
            await grant.console.write("could not read its device's size")
            return
        }

        await grant.console.write(
            kernelRefusesAFieldOutside(grant.device)
                ? "the kernel refused a configuration field outside the window of its device"
                : "the kernel read a configuration field outside the window of its device")
        await grant.console.write(
            "found \(geometry.sectorCount) sectors of \(BlockRequest.sectorByteCount) bytes, "
                + (geometry.isReadOnly ? "read-only" : "writable")
                + (geometry.flushes ? ", with a write cache it flushes" : ", with no way to make a write durable"))

        var header: PageBuffer?

        do throws(PageError) {
            header = try grant.allowance.take(pages: headerPages)
        } catch {
            await grant.console.write("could not take a page for its requests' headers")
            return
        }

        await grant.console.write(
            await deviceFailsPastTheEnd(of: geometry, header: &header, grant)
                ? "its device failed a read past the end of the disk, and the status said so"
                : "its device did not say it failed a read past the end of the disk")
        await serveClients(of: geometry, header: &header, grant)
    }

    /// Serves requests until the last client lets its sender go, then says how many it served;
    /// leaves earlier where the grant says, after a line.
    private static func serveClients(
        of geometry: BlockGeometry, header: inout PageBuffer?, _ grant: borrowing DiskGrant
    ) async {
        var served = 0
        var onDevice = 0

        while true {
            let number = served + 1

            if grant.departure == .beforeReceiving(request: number) {
                await grant.console.write("leaves on purpose before it receives request \(number)")
                return
            }

            var request: BlockRequest

            do throws(ChannelError) {
                request = try await grant.requests.receive()
            } catch {
                break
            }

            if grant.departure == .afterReceiving(request: number) {
                await grant.console.write("leaves on purpose with request \(number) received, before serving it")
                return
            }

            let reply = await serve(&request, on: geometry, header: &header, grant.device, onDevice: &onDevice)

            if grant.departure == .afterServing(request: number) {
                await grant.console.write("leaves on purpose with request \(number) served, before answering it")
                return
            }

            // A client that let its answer's sender go wants no answer.
            try? await request.reply.send(reply)
            served += 1
        }

        await grant.console.write(
            "served \(served) requests, \(onDevice) of them on its device, and finished when its client let go")
    }

    /// Asks the kernel for a configuration field the device's window does not hold; returns whether
    /// the kernel refused it.
    private static func kernelRefusesAFieldOutside(_ device: borrowing VirtioDevice) -> Bool {
        do throws(VirtioError) {
            _ = try device.configuration(at: outsideConfigurationOffset, as: UInt32.self)
            return false
        } catch {
            return error == .outsideConfiguration
        }
    }

    /// Asks the device for the sector past the disk's end; returns whether the device failed it.
    private static func deviceFailsPastTheEnd(
        of geometry: BlockGeometry, header: inout PageBuffer?, _ grant: borrowing DiskGrant
    ) async -> Bool {
        do throws(PageError) {
            let page = try grant.allowance.take(pages: checkPages)
            let reply = await VirtioBlockRequest.perform(
                .read, from: geometry.sectorCount, with: page, header: &header, on: grant.device)
            return reply.result == .deviceError
        } catch {
            return false
        }
    }

    /// Answers `request`: refuses it when it does not fit the disk, or has the device do it;
    /// counts the requests that reached the device in `onDevice`.
    private static func serve(
        _ request: inout BlockRequest,
        on geometry: BlockGeometry,
        header: inout PageBuffer?,
        _ device: borrowing VirtioDevice,
        onDevice: inout Int
    ) async -> BlockReply {
        let command: VirtioBlockCommand

        switch request.operation {
        case .measure:
            return BlockReply(geometry)
        case .read:
            command = .read
        case .write:
            command = .write
        case .flush:
            guard geometry.flushes else {
                return BlockReply(.unsupported, giving: nil)
            }

            onDevice += 1
            return await VirtioBlockRequest.perform(.flush, from: 0, with: nil, header: &header, on: device)
        }

        guard let buffer = request.buffer.take() else {
            return BlockReply(.invalidBuffer, giving: nil)
        }

        guard buffer.byteCount % BlockRequest.sectorByteCount == 0 else {
            return BlockReply(.invalidBuffer, giving: buffer)
        }

        guard geometry.holds(UInt64(buffer.byteCount / BlockRequest.sectorByteCount), from: request.sector) else {
            return BlockReply(.outOfRange, giving: buffer)
        }

        guard command == .read || !geometry.isReadOnly else {
            return BlockReply(.readOnly, giving: buffer)
        }

        onDevice += 1
        return await VirtioBlockRequest.perform(
            command, from: request.sector, with: buffer, header: &header, on: device)
    }
}
