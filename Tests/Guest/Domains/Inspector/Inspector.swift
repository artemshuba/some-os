import Store
import StoreFormat
import someOS

/// Has the storage domain read and check all of its store, beside whoever else uses it, and says what was found.
///
/// It asks once, gives a second scrub up, and asks again: what the first one wrote again is whole then, and what is
/// lost is still lost. When the storage domain ends meanwhile, it asks the next.
///
/// Only kernels built with `SELFTEST_STORAGE_RECOVERY` and `SELFTEST_STORAGE_SPACE` start it. For the first,
/// `Tests/Boot/damage-store.py` damages the store before, and knows what the inspector has to say.
public enum Inspector: DomainProgram {
    public static let name: StaticString = "inspector"

    public static func run(_ grant: borrowing InspectorGrant) async {
        while let right = try? await grant.rights.receive() {
            let inspection = Inspection(right)

            do throws(StoreError) {
                let (first, firstEndedCount) = try await inspection.scrub()
                await report(first, to: grant.console)

                let gaveUp = await inspection.giveUp()
                let (second, secondEndedCount) = try await inspection.scrub()
                let isSettled = second.badCopyCount == 0 && second.lostCount == first.lostCount
                await grant.console.write(
                    gaveUp && isSettled
                        ? "gave a scrub up, asked again, and found no copy bad any more"
                        : "asked again, and found something else than before")

                if firstEndedCount + secondEndedCount > 0 {
                    await grant.console.write("asked anew after a scrub gave way to making room")
                }

                return
            } catch {
                guard error == .closed else {
                    await grant.console.write("was refused a scrub")
                    return
                }

                await grant.console.write("lost the storage domain, and asks the next")
            }
        }

        await grant.console.write("found no storage domain to ask")
    }

    /// Writes what `report` says to `console`.
    private static func report(_ report: ScrubReport, to console: borrowing Console) async {
        await console.write("had the store read: \(report.objectCount) objects in \(report.blockCount) blocks")
        await console.write("bad copies: \(report.badCopyCount), and \(report.repairedCopyCount) are whole again")

        if let block = report.firstLostBlock {
            await console.write("lost objects: \(report.lostCount), the first at block \(block)")
        }

        if report.skippedCount > 0 {
            await console.write("passed over: \(report.skippedCount) parts whose allocation maps could not be read")
        }

        await console.write(
            report.isStoreWhole ? "the store is whole" : "the store is not whole, and its clients go on with the rest")
    }
}
