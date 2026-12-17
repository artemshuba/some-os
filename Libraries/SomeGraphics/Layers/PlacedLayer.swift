/// Validated placement with parent indices into the same immutable drawing order.
struct PlacedLayer {
    let owner: LayerID.Owner
    let parent: Int?
    let depth: Int
    let matrix: AffineTransform
    let inverse: AffineTransform
    let opacity: Int
    let clip: Rect?
    let size: Size
    let bounds: Rect?

    /// Compose around the local pivot. Keep clips in local space even for a skewed ancestor.
    init(_ layer: Layer, owner: LayerID.Owner, parent: Int?, ancestors: [PlacedLayer]) throws(LayerScene.Refusal) {
        self.owner = owner
        self.parent = parent
        let above = parent.map { ancestors[$0] }
        depth = (above?.depth ?? 0) + 1
        guard depth <= LayerScene.maximumDepth else { throw .limit }

        let p = layer.position
        let q = layer.pivot
        size = layer.size
        clip = layer.clip
        let local = Rect(0, 0, size.width, size.height)
        guard p.isValid, q.isValid, !local.isEmpty, local.isValid, clip?.isValid != false,
            (try? layer.transform.inverted()) != nil
        else { throw .geometry }

        let start = above?.matrix ?? AffineTransform()
        matrix = start.concatenating(AffineTransform(tx: p.x + q.x, ty: p.y + q.y))
            .concatenating(layer.transform)
            .concatenating(AffineTransform(tx: -q.x, ty: -q.y))

        guard let inverse = try? matrix.inverted(), let bounds = try? matrix.bounds(of: local) else {
            throw .geometry
        }

        self.inverse = inverse
        self.bounds = layer.content == nil ? nil : bounds
        opacity = ((above?.opacity ?? 255) * Int(layer.opacity) + 127) / 255
    }
}
