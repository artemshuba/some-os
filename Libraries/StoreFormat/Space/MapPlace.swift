/// Which of a store's allocation maps one is: level 0 has a map for each zone, and each level above a
/// map for every ``StoreLayout/mapFanout`` maps under it.
struct MapPlace: BitwiseCopyable, Hashable, Sendable {
    /// How many levels lie under it.
    let level: Int

    /// Which map of its level it is.
    let index: Int

    /// The map above, whose entry says which version of this one is current.
    var parent: MapPlace { MapPlace(level: level + 1, index: index / StoreLayout.mapFanout) }

    /// Which entry of the map above is this one's.
    var positionInParent: Int { index % StoreLayout.mapFanout }

    /// The map that entry `position` of this one stands for.
    func child(_ position: Int) -> MapPlace {
        MapPlace(level: level - 1, index: index * StoreLayout.mapFanout + position)
    }
}
