import SiteFormat

/// The content of a response.
enum SiteBody {
    /// These bytes.
    case bytes([UInt8])

    /// The bytes of this file of a published revision, read as they are sent.
    case stored(SiteFile, SiteRevision)
}
