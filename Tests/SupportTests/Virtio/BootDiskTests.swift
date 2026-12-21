import Support
import Testing

struct BootDiskTests {
    private let address = PhysicalAddress(0x0a00_3c00)
    private let other = PhysicalAddress(0x0a00_3e00)

    @Test func aKernelWithoutALoaderMayGrantEveryDisk() {
        #expect(!BootDisk.none.isDevice(at: address))
        #expect(BootDisk.none.allowsOthers(whenFound: false))
    }

    @Test func aNamedDiskIsNeverGrantedAndLetsOthersOnlyWhenItIsThere() {
        let disk = BootDisk.at(address)
        #expect(disk.isDevice(at: address) && !disk.isDevice(at: other))
        #expect(disk.allowsOthers(whenFound: true))
        #expect(!disk.allowsOthers(whenFound: false))
    }

    @Test func anUnnamedDiskMayBeAnyOfThem() {
        #expect(!BootDisk.unnamed.isDevice(at: address))
        #expect(!BootDisk.unnamed.allowsOthers(whenFound: false))
    }
}
