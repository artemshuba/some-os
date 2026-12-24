import SiteFormat
import Store
import someOS

extension SiteManifest {
    /// What stands for the manifest in every revision.
    static var key: Key<SiteManifest> { Key(entryName) }

    /// The manifest as `transaction` has it, read into pages of `allowance`; nil when there is none that describes
    /// a site. One that lists a file which is not there, or has another length, describes none: the web server
    /// refuses to send that file, so nothing may be built on it.
    static func read(
        in transaction: borrowing Transaction, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> SiteManifest? {
        do throws(StoreError) {
            guard let manifest = try await transaction.read(key, using: allowance) else {
                return nil
            }

            for file in manifest.files {
                guard try await transaction.length(of: LargeKey(file.contentName)) == file.byteCount else {
                    return nil
                }
            }

            return manifest
        } catch {
            guard describesNoSite(error) else { throw error }
            return nil
        }
    }

    /// The manifest of the revision `snapshot`; nil as above.
    static func read(
        in snapshot: borrowing Snapshot, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> SiteManifest? {
        do throws(StoreError) {
            guard let manifest = try await snapshot.read(key, using: allowance) else {
                return nil
            }

            for file in manifest.files {
                guard try await snapshot.length(of: LargeKey(file.contentName)) == file.byteCount else {
                    return nil
                }
            }

            return manifest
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
