# Console artwork

[SwiftBird.txt](SwiftBird.txt) is a 32-column text adaptation of the existing
[Swift bird outline](../Tests/Guest/Domains/Painter/SwiftBird.swift), with the wingtips and
joins adjusted for half-cell spacing. The outline converts the elliptical arcs in
Swift-DocC-Render's [SwiftFileIcon](https://github.com/swiftlang/swift-docc-render/blob/2b63cab97d090e61c28cc6c92e26df84a32b97c6/src/components/Icons/SwiftFileIcon.vue)
to cubic curves. Copyright (c) 2021 Apple Inc. and the Swift project authors.
See the [Apache License 2.0 with Runtime Library Exception](SwiftDocC-Render/LICENSE.txt)
and the [notice for the artwork](SwiftDocC-Render/NOTICE.txt).

The [Terminus glyph data](Terminus/) has its own license. The compiler reads the
text and the font separately. Each row must fit in 32 cells and may use spaces
and the fifteen nonempty quadrant combinations.
