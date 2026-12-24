import SiteFormat
import Store

/// One published revision of the site, open to read: its files, and a session on the store that keeps them.
///
/// A class: every response from the revision shares it, and the session ends with the last.
final class SiteRevision: Sendable {
    /// The revision in the store.
    let snapshot: Snapshot

    /// What it holds.
    let manifest: SiteManifest

    /// The revision that `snapshot` reads, which holds what `manifest` says.
    init(_ snapshot: consuming Snapshot, holding manifest: SiteManifest) {
        self.snapshot = snapshot
        self.manifest = manifest
    }
}
