/// What a publisher is asked for, once the part of it before the files' bytes has come and is right.
public enum PublicationRequest: Equatable, Sendable {
    /// Make the files of the list the site's next revision, if it is at the revision `expecting`, or at
    /// whichever when that is nil. Their bytes follow.
    case publish(PublishedList, expecting: UInt64?)

    /// Make the revision `to`, or the one before the newest when that is nil, the next one, if the site is at
    /// the revision `expecting`, or at whichever when that is nil.
    case rollBack(to: UInt64?, expecting: UInt64?)

    /// Say which revision the site is at.
    case state
}
