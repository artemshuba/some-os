import Support
import Testing

/// A small two-slot board with a real FDT, a v2 handoff page and padded EFI descriptors.
struct FirmwareMemoryTests {
    private typealias Blob = DeviceTreeBlobBuilder.Blob
    private typealias Plan = FirmwareMemory<Blob>

    private static let page = 4096
    private static let header = page
    private static let map = header + page
    private static let slotPages = 4
    private static let imageBytes = UInt64(slotPages * page)
    private static let bankPages = 32
    private static let first = 0x4000_0000
    private static let ram = address(0)..<address(bankPages)

    private static func address(_ pageNumber: Int) -> PhysicalAddress {
        PhysicalAddress(UInt64(first + pageNumber * page))
    }

    /// The loader owns pages 0 through 7. The tree describes a single bank.
    private static func window(stride: Int = 48, dynamic: Bool = false) -> Blob {
        var blob = DeviceTreeBlobBuilder.tree { root in
            root.property("#address-cells", cells: 2)
            root.property("#size-cells", cells: 2)
            root.node("memory") { node in
                node.property("device_type", strings: "memory")
                node.property("reg", cells: 0, UInt32(first), 0, UInt32(bankPages * page))
            }
            root.node("reserved-memory") { reserved in
                reserved.property("#address-cells", cells: 2)
                reserved.property("#size-cells", cells: 2)
                reserved.property("ranges", value: [])
                reserved.node("held") { node in
                    if dynamic {
                        node.property("size", cells: 0, 1)
                    } else {
                        // One byte in each of two pages, in one reg property.
                        node.property(
                            "reg", cells: 0, UInt32(first + 13 * page + 1), 0, 1,
                            0, UInt32(first + 18 * page), 0, 1)
                    }
                }
            }
        }
        let size = blob.bytes.count
        blob.bytes += Array(repeating: 0, count: slotPages * page - size)
        put(0x544f_4f42_454d_4f53, at: header, in: &blob)
        let fields = [2, page, size, 1, stride, 6 * stride]
        for (index, field) in fields.enumerated() {
            put(UInt64(field), at: header + 8 + index * 4, in: &blob, size: 4)
        }

        // Two loader fragments, a hole, and two adjacent conventional ranges in reverse order.
        let entries = [(2, 0, 3), (2, 3, 5), (7, 16, 16), (4, 9, 2), (7, 11, 5), (7, 8, 1)]
        for (index, entry) in entries.enumerated() {
            let at = map + index * stride
            put(UInt64(entry.0), at: at, in: &blob)
            put(address(entry.1).rawValue, at: at + 8, in: &blob)
            put(UInt64(entry.2), at: at + 24, in: &blob)
            put(8, at: at + 32, in: &blob)
        }
        return blob
    }

    private static func put(_ value: UInt64, at: Int, in blob: inout Blob, size: Int = 8) {
        for index in 0..<size {
            blob.bytes[at + index] = UInt8(truncatingIfNeeded: value >> (index * 8))
        }
    }

    /// The word at byte 32: nothing, an address outside RAM, or damage. The page before v2 had none.
    @Test func readsTheBootDeviceOutsideRAM() throws {
        var blob = Self.window()
        func plan() -> Plan? {
            Plan(blob, header: Self.header, ram: Self.ram, imageBytes: Self.imageBytes)
        }

        #expect(try #require(plan()).bootDevice == nil)
        Self.put(0x0a00_3c00, at: Self.header + 32, in: &blob)
        #expect(try #require(plan()).bootDevice == PhysicalAddress(0x0a00_3c00))
        Self.put(1, at: Self.header + 8, in: &blob, size: 4)
        #expect(plan() == nil)
        Self.put(2, at: Self.header + 8, in: &blob, size: 4)
        Self.put(Self.address(20).rawValue, at: Self.header + 32, in: &blob)
        #expect(plan() == nil)
    }

    @Test func requiresCoverageOfTheEntireImageReservation() throws {
        var blob = Self.window()
        let wider = Self.imageBytes + UInt64(Self.page)

        for size in [0, Self.imageBytes - 1, wider, UInt64.max - UInt64(Self.page - 1)] {
            #expect(Plan(blob, header: Self.header, ram: Self.ram, imageBytes: size) == nil)
        }

        // The conventional page at index 8 becomes the last loader page.
        Self.put(2, at: Self.map + 5 * 48, in: &blob, size: 4)
        let plan = try #require(Plan(blob, header: Self.header, ram: Self.ram, imageBytes: wider))
        #expect(plan.nextRun(from: Self.ram.lowerBound) == Self.address(11)..<Self.address(13))
    }

    @Test(arguments: [40, 48])
    func coalescesBeforeChoosingBitmap(stride: Int) throws {
        let blob = Self.window(stride: stride)
        let plan = try #require(Plan(blob, header: Self.header, ram: Self.ram, imageBytes: Self.imageBytes))
        let expected = [8..<9, 11..<13, 14..<18, 19..<32]
        var cursor = Self.ram.lowerBound
        for pages in expected {
            let run = try #require(plan.nextRun(from: cursor))
            #expect(run == Self.address(pages.lowerBound)..<Self.address(pages.upperBound))
            cursor = run.upperBound
        }
        #expect(plan.nextRun(from: cursor) == nil)
        #expect(plan.bitmapHome(bytes: 3 * 4096 + 1) == Self.address(14)..<Self.address(18))
        #expect(plan.bitmapHome(bytes: 14 * 4096) == nil)
    }

    @Test func rejectsBrokenHeaderOrDescriptor() {
        let header = Self.header
        let map = Self.map
        let changes: [(Int, UInt64, Int)] = [
            (header, 0, 8), (header + 8, 1, 4), (header + 8, 3, 4), (header + 12, 0, 4), (header + 16, 1, 4),
            (header + 20, 2, 4), (header + 24, 32, 4), (header + 24, 41, 4),
            (header + 28, 0, 4), (header + 28, 49, 4), (header + 28, 16320, 4), (header + 40, 1, 4),
            (map, 7, 4), (map + 8, 1, 8), (map + 24, 0, 8), (map + 24, 2, 8),
            (map + 24, 4, 8), (map + 24, UInt64.max, 8), (map + 96 + 8, 1 << 48, 8),
        ]
        for (offset, value, width) in changes {
            var blob = Self.window()
            Self.put(value, at: offset, in: &blob, size: width)
            let plan = Plan(blob, header: header, ram: Self.ram, imageBytes: Self.imageBytes)
            #expect(plan == nil, "offset \(offset), value \(value)")
        }
        #expect(Plan(Self.window(dynamic: true), header: header, ram: Self.ram, imageBytes: Self.imageBytes) == nil)
    }

    @Test func respectsReservationBlockAndAttributes() throws {
        var blob = Self.window()
        // Insert an extra pair before the terminator. All tree fields use big endian.
        let offset = DeviceTreeBlobBuilder.headerByteCount
        blob.bytes.insert(contentsOf: Array(repeating: 0, count: 16), at: offset)
        blob.bytes.removeSubrange(Self.header..<(Self.header + 16))
        for field in [DeviceTreeBlobBuilder.HeaderField.structureOffset, .stringsOffset, .totalSize] {
            blob.setHeader(field, to: blob.header(field) + 16)
        }
        Self.put(UInt64(blob.header(.totalSize)), at: Self.header + 16, in: &blob, size: 4)
        Self.put(Self.address(8).rawValue.bigEndian, at: offset, in: &blob)
        Self.put(UInt64(1).bigEndian, at: offset + 8, in: &blob)
        Self.put(1 << 63 | 8, at: Self.map + 4 * 48 + 32, in: &blob)
        Self.put(0, at: Self.map + 2 * 48 + 32, in: &blob)
        let plan = try #require(Plan(blob, header: Self.header, ram: Self.ram, imageBytes: Self.imageBytes))
        #expect(plan.nextRun(from: Self.ram.lowerBound) == nil)

        Self.put(Self.address(7).rawValue.bigEndian, at: offset, in: &blob)
        #expect(Plan(blob, header: Self.header, ram: Self.ram, imageBytes: Self.imageBytes) == nil)
        blob.setHeader(.memoryReservationOffset, to: 41)
        #expect(Plan(blob, header: Self.header, ram: Self.ram, imageBytes: Self.imageBytes) == nil)
    }
}
