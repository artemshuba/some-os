import Support
import Testing

struct VirtqueueIndicesTests {
    /// The descriptors a queue of `size` hands out until it has none, and the queue after.
    private static func drained(size: Int) throws -> ([UInt16], VirtqueueIndices) {
        var indices = try #require(VirtqueueIndices(size: size))
        var taken: [UInt16] = []

        while let descriptor = indices.takeDescriptor() {
            taken.append(descriptor)
        }

        return (taken, indices)
    }

    /// The entries `count` offers fill, starting from `indices`, and the bookkeeping after.
    private static func offers(_ count: Int, from indices: VirtqueueIndices) -> ([Int], VirtqueueIndices) {
        var indices = indices
        let entries = (0..<count).map { _ in indices.offer() }
        return (entries, indices)
    }

    @Test func onlyPowersOfTwoUpToTheMaximumAreSizes() {
        #expect(VirtqueueIndices(size: 1) != nil)
        #expect(VirtqueueIndices(size: 8) != nil)
        #expect(VirtqueueIndices(size: VirtqueueIndices.maximumSize) != nil)
        #expect(VirtqueueIndices(size: 0) == nil)
        #expect(VirtqueueIndices(size: 6) == nil)
        #expect(VirtqueueIndices(size: VirtqueueIndices.maximumSize * 2) == nil)
    }

    @Test func theSizeIsTheLargestPowerOfTwoTheDeviceTakes() {
        #expect(VirtqueueIndices.size(forDeviceMaximum: 8) == 8)
        #expect(VirtqueueIndices.size(forDeviceMaximum: 6) == 4)
        #expect(VirtqueueIndices.size(forDeviceMaximum: 1) == 1)
        #expect(VirtqueueIndices.size(forDeviceMaximum: 1024) == VirtqueueIndices.maximumSize)
        #expect(VirtqueueIndices.size(forDeviceMaximum: 0) == nil)
    }

    @Test func everyDescriptorIsHandedOutOnceLowestFirst() throws {
        let (taken, indices) = try Self.drained(size: 8)

        #expect(taken == [0, 1, 2, 3, 4, 5, 6, 7])
        #expect(indices.freeCount == 0)
    }

    @Test func aFullSizeQueueHandsOutEveryDescriptor() throws {
        let (taken, _) = try Self.drained(size: VirtqueueIndices.maximumSize)

        #expect(taken.count == VirtqueueIndices.maximumSize)
        #expect(taken.last == UInt16(VirtqueueIndices.maximumSize - 1))
    }

    @Test func aDescriptorGivenBackIsHandedOutAgain() throws {
        var (_, indices) = try Self.drained(size: 4)
        indices.giveBack(2)

        #expect(indices.freeCount == 1)
        #expect(indices.takeDescriptor() == 2)
        #expect(indices.takeDescriptor() == nil)
    }

    @Test func offersFillTheRingInTurnAndWrap() throws {
        let (entries, indices) = Self.offers(6, from: try #require(VirtqueueIndices(size: 4)))

        #expect(entries == [0, 1, 2, 3, 0, 1])
        #expect(indices.nextAvailable == 6)
    }

    @Test func theAvailableIndexWrapsAtTwoToTheSixteen() throws {
        let (_, before) = Self.offers(Int(UInt16.max), from: try #require(VirtqueueIndices(size: 8)))
        let (entries, after) = Self.offers(2, from: before)

        #expect(before.nextAvailable == UInt16.max)
        #expect(entries == [7, 0])
        #expect(after.nextAvailable == 1)
    }

    @Test func usedEntriesAreReadUpToTheDevicesIndex() throws {
        var indices = try #require(VirtqueueIndices(size: 4))

        #expect(!indices.hasUsed(deviceIndex: 0))
        #expect(indices.hasUsed(deviceIndex: 2))
        #expect(indices.takeUsed() == 0)
        #expect(indices.takeUsed() == 1)
        #expect(!indices.hasUsed(deviceIndex: 2))
    }

    @Test func aRestartFreesEverythingAndStartsTheRingsAgain() throws {
        var (_, indices) = try Self.drained(size: 4)
        _ = indices.offer()
        _ = indices.takeUsed()
        indices.restart()

        #expect(indices.freeCount == 4)
        #expect(indices.nextAvailable == 0)
        #expect(indices.nextUsed == 0)
    }
}
