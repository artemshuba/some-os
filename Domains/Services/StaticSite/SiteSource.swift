/// Where the response to a request comes from.
enum SiteSource {
    /// The site the server was built with: there is no store, or nothing was published in it.
    case builtIn

    /// This revision, the newest when the request came.
    case published(SiteRevision)

    /// What was published cannot be read now. The built-in site must not stand in for it.
    case unavailable
}
