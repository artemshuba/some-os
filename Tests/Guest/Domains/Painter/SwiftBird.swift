/// The bird of the Swift logo, as one closed outline of sixteen curves.
///
/// The outline is DocC-Render's Swift file icon, a path in a box 15 wide and 14 tall, as the
/// toolchain installs it (`usr/share/docc/render`, its `SwiftFileIcon`). Its elliptical arcs are
/// written here as cubic curves, each of at most a quarter turn; the numbers are its units.
/// DocC-Render is part of the Swift.org open source project, Copyright (c) 2021 Apple Inc. and the
/// Swift project authors, licensed under the Apache License v2.0 with Runtime Library Exception
/// (https://swift.org/LICENSE.txt). The host's check reads the curves from this file
/// (`Tests/Boot/check-display.py`).
struct SwiftBird: Outline {
    /// The width of the bird in its own units.
    static let width: Float = 15

    /// How many curves the bird has.
    private static let curves = 16

    /// How far across its middle lies in its own units: half its width.
    private static let middleX: Float = 7.5

    /// How far down its middle lies in its own units: halfway between its top, 0.31, and its
    /// bottom, 13.75.
    private static let middleY: Float = 7.03

    /// How many screen pixels one of its units takes.
    let scale: Float

    /// Where on the screen its middle lies.
    let centre: Point

    var curveCount: Int {
        Self.curves
    }

    func curve(_ index: Int) -> Cubic {
        let offset = Point(centre.x - Self.middleX * scale, centre.y - Self.middleY * scale)
        return Self.drawn(index).scaled(by: scale, movedBy: offset)
    }

    /// Curve `index` of the bird, in its own units.
    private static func drawn(_ index: Int) -> Cubic {
        switch index {
        case 0: Cubic(Point(14.930, 13.560), Point(14.978, 13.377), Point(15.001, 13.189), Point(15.000, 13.000))
        case 1: Cubic(Point(15.000, 13.000), Point(14.948, 11.809), Point(14.501, 10.669), Point(13.730, 9.760))
        case 2: Cubic(Point(13.730, 9.760), Point(13.915, 9.161), Point(14.006, 8.537), Point(14.000, 7.910))
        case 3: Cubic(Point(14.000, 7.910), Point(13.810, 4.723), Point(12.003, 1.856), Point(9.210, 0.310))
        case 4: Cubic(Point(9.210, 0.310), Point(10.321, 1.744), Point(10.945, 3.496), Point(10.990, 5.310))
        case 5: Cubic(Point(10.990, 5.310), Point(10.981, 6.055), Point(10.842, 6.793), Point(10.580, 7.490))
        case 6: Cubic(Point(10.580, 7.490), Point(7.935, 5.769), Point(5.478, 3.775), Point(3.250, 1.540))
        case 7: Cubic(Point(3.250, 1.540), Point(4.540, 3.434), Point(5.974, 5.226), Point(7.540, 6.900))
        case 8: Cubic(Point(7.540, 6.900), Point(5.392, 5.546), Point(3.361, 4.014), Point(1.470, 2.320))
        case 9: Cubic(Point(1.470, 2.320), Point(3.448, 5.193), Point(5.837, 7.760), Point(8.560, 9.940))
        case 10: Cubic(Point(8.560, 9.940), Point(7.575, 10.526), Point(6.445, 10.820), Point(5.300, 10.790))
        case 11: Cubic(Point(5.300, 10.790), Point(3.384, 10.714), Point(1.536, 10.058), Point(0.000, 8.910))
        case 12: Cubic(Point(0.000, 8.910), Point(1.750, 11.730), Point(4.784, 13.498), Point(8.100, 13.630))
        case 13: Cubic(Point(8.100, 13.630), Point(10.650, 13.630), Point(11.350, 12.430), Point(12.820, 12.430))
        case 14: Cubic(Point(12.820, 12.430), Point(13.625, 12.413), Point(14.368, 12.861), Point(14.730, 13.580))
        default: Cubic(Point(14.730, 13.580), Point(14.790, 13.690), Point(14.880, 13.750), Point(14.930, 13.560))
        }
    }
}
