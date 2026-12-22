/// Why a publication is not taken. Nothing of it may be committed.
public enum PublicationRefusal: Error, Equatable, Sendable {
    /// The bytes start as no publication does, or their head asks for what there is not.
    case notAPublication

    /// The list of files ends inside a file, or goes on past the last.
    case damagedList

    /// The files make no site.
    case list(PublishedListError)

    /// The bytes of the file with this place in the list are not those its digest says.
    case wrongContent(Int)

    /// More bytes came than the publication has.
    case trailingBytes

    /// The bytes ended before the publication did.
    case cut
}
