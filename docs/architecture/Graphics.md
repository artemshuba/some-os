# Software graphics

[Architecture](../ARCHITECTURE.md) · [Display](Display.md) · [Tests](../TESTING.md#graphics)

Run `make run-graphics` for a 640×480 sample sheet in a QEMU window. The machine
uses a null block device and powers off thirty seconds after the last presentation.
The [scene](../../Domains/GraphicsDemo/Specimen.swift) lives entirely in a typed domain.
The [graphics library](../../Libraries/SomeGraphics/) takes neither capabilities nor time.

## From hardware to the drawing

1. [Display](../../Domains/Display/Display.swift) sets a fixed B8G8R8X8 scanout
   and attaches a 300-page frame. It keeps another page for command I/O.
   Each fenced transfer and flush covers the entire image (Virtio 1.3 §5.7.6).
2. [Compositor](../../Domains/Compositor/Compositor.swift) copies a submitted surface
   into that frame and waits for Display to give the frame back before returning
   the surface. The final hold starts only after a presentation. Driver completion
   gives no information about physical refresh timing.
3. [GraphicsBoot](../../Kernel/Core/Boot/GraphicsBoot.swift) wires one life of each
   participant. It grants the client exactly 300 pages, channels of capacity one
   and a capture-free function reading the virtual counter. The direct profile
   claims no disk for I/O. EFI and the driver's restart demonstration are separate.
4. [GraphicsDemo](../../Domains/GraphicsDemo/GraphicsDemo.swift) borrows the
   1,228,800 bytes of its one surface through `PageBuffer.withMutableBytes`.
   It checks the filler byte before sending. Moving a `Surface` consumes it, so
   the second draw requires a successful receive. An allocation failure, invalid
   recording or closed channel ends the client without claiming presentation.
5. [Specimen](../../Domains/GraphicsDemo/Specimen.swift) builds both frames from
   primitives, using the [Terminus](../../Fonts/Terminus/OFL.txt) bitmap rows
   generated at build time. The adapter expands each printable ASCII glyph into
   a mask and substitutes a question mark for each unsupported byte.

## Recording

[GraphicsContext](../../Libraries/SomeGraphics/GraphicsContext.swift) records the first
error and refuses to finish a damaged or unbalanced list. `finish()` consumes a
context and produces an immutable [DrawList](../../Libraries/SomeGraphics/DrawList.swift).
No span, client closure, capability or resource handle is stored. Paths are flattened
and masks copied during recording. There are no public resource indices.

Coordinates start at the upper left and increase right and down. Rectangles are
half-open. Nonpositive extents are empty. Coordinates, matrix entries and inverse
entries must be finite and at most 65,536 in magnitude. The outer device scale
is applied once. With column points and matrix rows (a, c, tx) and (b, d, ty),
concatenation yields current × local. Positive angles turn clockwise.
Each clip freezes its transformed intersection in device space. A shear or rotation
that takes a clip off the axes is refused. Save and restore include that frozen clip.

| Resource | Bound per recording |
| --- | ---: |
| Draw commands including masks | 192 |
| Saved states | 8 |
| Source segments per path | 128 |
| Flattened edges across the list | 512 |
| Retained mask bytes, excluding source padding | 24,576 |
| Subdivision depth | 8 |

[Outline](../../Libraries/SomeGraphics/Outline.swift) splits cubics at their
midpoints in device space. Both inner controls must lie within 1/8 pixel of
the corresponding controls of the linear cubic. The convex hull of their
differences bounds the deviation from the chord. Exhausting either the depth
or edge budget refuses the recording. Every subpath must be closed.

## Replay

[RasterTarget](../../Libraries/SomeGraphics/RasterTarget.swift) checks pitch and
accessible bytes with division before any writes. The final row needs only its
visible bytes. Mask pitch follows the same rule with one byte per sample.
[SoftwareRenderer](../../Libraries/SomeGraphics/SoftwareRenderer.swift) then runs
without fallible resource lookup or further validation. The loan ends on return.
A list can be replayed on other targets, including a different pitch or format.

Coverage uses a 4×4 grid with offsets 1/8, 3/8, 5/8 and 7/8. Rectangles count
the two axes separately. Rounded corners clamp the radius to half the smaller
extent. Round shapes are sampled through the inverse matrix. Lines have butt
ends. Scanline intersections alternate inside and outside across all contours.
The renderer reuses 256 coverage bytes and space for 512 Float crossings.
Mask sampling uses the nearest cell at the pixel center, with center clipping.

[Paint](../../Libraries/SomeGraphics/Paint.swift) uses encoded sRGB. For solid
colors, [Pixel](../../Libraries/SomeGraphics/Pixel.swift) multiplies straight
alpha by coverage, then premultiplies RGB. Each multiplication uses integer
(x × y + 127) / 255. Gradients interpolate premultiplied stops at pixel centers,
round to the nearest byte, then multiply by coverage. They clamp at their
endpoints and select the last stop for a degenerate axis or radius.
Source-over adds the source to the destination scaled by the remaining alpha.
BGRA8 holds premultiplied components. BGRX8 ignores the previous X and writes
zero to each touched pixel. All bytes outside the visible rows remain untouched.

Swift lowers Float square root to `sqrtf` on this target. The freestanding
[compiler runtime](../../Kernel/Arch/aarch64/Runtime/CompilerRuntime.S) implements
it using scalar FSQRT. Other profiles can discard that section.

This profile has no window tree, layer transactions, animation clock, pointer
events, font shaping or hardware rasterization. The renderer does no frame pacing.
