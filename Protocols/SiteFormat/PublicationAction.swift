/// What a publication asks for. Part of the format of ``PublicationHead``: never change a value.
enum PublicationAction: UInt8 {
    /// Make the files that follow the site's next revision.
    case publish = 1

    /// Make an earlier revision the next one.
    case rollBack = 2

    /// Say which revision the site is at.
    case state = 3
}
