import SiteFormat
import Store
import someOS

extension SiteManifest {
    /// What stands for the manifest in every revision.
    static var key: Key<SiteManifest> { Key(entryName) }

    /// The manifest as `transaction` has it, read into pages of `allowance`; nil when there is none that describes
    /// a site.
    static func read(
        in transaction: borrowing Transaction, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> SiteManifest? {
        do throws(StoreError) {
            return try await transaction.read(key, using: allowance)
        } catch {
            guard describesNoSite(error) else { throw error }
            return nil
        }
    }

    /// The manifest of the revision `snapshot`.
    static func read(
        in snapshot: borrowing Snapshot, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> SiteManifest? {
        do throws(StoreError) {
            return try await snapshot.read(key, using: allowance)
        } catch {
            guard describesNoSite(error) else { throw error }
            return nil
        }
    }

    /// Whether `error` says that the entry is there and is no manifest.
    private static func describesNoSite(_ error: StoreError) -> Bool {
        switch error {
        case .damaged, .wrongSchema, .unsupportedVersion: true
        default: false
        }
    }
}
