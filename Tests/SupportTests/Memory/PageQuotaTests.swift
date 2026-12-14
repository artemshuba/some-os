import Support
import Testing

struct PageQuotaTests {
    /// What `quota` answers to a reservation of each of `counts` pages, in order, and the quota after.
    private static func answers(of quota: PageQuota, reserving counts: [Int]) -> ([Bool], PageQuota) {
        var quota = quota
        let answers = counts.map { quota.reserve($0) }
        return (answers, quota)
    }

    @Test func reservationsUpToTheLimitAreGranted() {
        let (answers, quota) = Self.answers(of: PageQuota(pageLimit: 8), reserving: [4, 4])

        #expect(answers == [true, true])
        #expect(quota.pagesInUse == 8)
        #expect(quota.reservationsGranted == 2)
    }

    @Test func aReservationPastTheLimitChangesNothing() {
        let (answers, quota) = Self.answers(of: PageQuota(pageLimit: 8), reserving: [4, 5])

        #expect(answers == [true, false])
        #expect(quota.pagesInUse == 4)
        #expect(quota.reservationsGranted == 1)
    }

    @Test func releasedPagesCanBeReservedAgain() {
        var (_, quota) = Self.answers(of: PageQuota(pageLimit: 8), reserving: [8])
        quota.release(4)
        let (answers, after) = Self.answers(of: quota, reserving: [4, 1])

        #expect(answers == [true, false])
        #expect(after.pagesInUse == 8)
    }

    @Test func fewerThanOnePageIsRefused() {
        let (answers, quota) = Self.answers(of: PageQuota(pageLimit: 8), reserving: [0, -1])

        #expect(answers == [false, false])
        #expect(quota.reservationsGranted == 0)
    }

    @Test func aCountNearTheLargestIntDoesNotOverflow() {
        let (answers, quota) = Self.answers(of: PageQuota(pageLimit: 8), reserving: [1, Int.max])

        #expect(answers == [true, false])
        #expect(quota.pagesInUse == 1)
    }

    @Test func aNegativeLimitGrantsNothing() {
        let (answers, quota) = Self.answers(of: PageQuota(pageLimit: -3), reserving: [1])

        #expect(answers == [false])
        #expect(quota.pageLimit == 0)
    }
}
