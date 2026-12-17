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

## Retained layers

`make run-layers` shows the two postcards in QEMU. `make run-layer-viewer` opens
one resizable AppKit window. Click the scene to move the night postcard back and forth.
[LayerView](../../Tools/LayerViewer/LayerView.swift) passes the backing dimensions
and scale to the software output, centers the 640×480 logical scene and draws one
BGRX image. It has no timer. Both producers use [Postcards](../../Libraries/SomeGraphics/Layers/Postcards.swift)
and the G1 rasterizer to draw each source once.

### Ownership and recovery

[LayerBoot](../../Kernel/Core/Boot/LayerBoot.swift) introduces two private
[request channels](../../Protocols/Screen/LayerRequest.swift) and the supervised
display. The channel assigns the grant. An upload moves one complete 320×240
premultiplied BGRA image (75 pages). The first waits in the pending slot.
Another valid upload returns its predecessor as `replaced`. A short upload
returns as `refused` and leaves the pending slot alone. A commit validates
its one or two edits together. Refusal returns the candidate without changing
the retained image. Success copies the candidate into the owner's reserved
75 pages and returns it as `shown` only after a fenced transfer and flush.
A metadata-only commit reuses the retained pixels. A client can write again
as soon as it receives its pages. Dropping the session releases outstanding pages.

[LayerCompositor](../../Domains/Compositor/LayerCompositor.swift) serializes commits.
Each [relay](../../Domains/Compositor/LayerSession.swift) forwards one request
and waits for the private answer before taking another. Each external direction
has capacity one. A blocked client cannot stall its peer. There is one output
in flight. The last client leaving ends the demo. The [display relay](../../Domains/Compositor/DisplayRelay.swift)
wakes the compositor after a restart, including at idle. A new attachment starts
with empty history. An interrupted presentation retries on the new attachment.

### Graph and damage

[LayerScene](../../Libraries/SomeGraphics/Layers/LayerScene.swift) holds six slots
per grant. Generation zero retires a slot after wraparound. Parent and content
references stay within the grant. Validation checks the final graph for missing
parents, cycles, depth above four, invalid geometry and singular transforms.
Roots and siblings sort by increasing order, then by grant and slot. The traversal
paints a parent before its children. The local matrix is
T(position + pivot) × transform × T(−pivot). Each descendant inherits opacity
individually and is clipped in each ancestor's local coordinates.

[LayerOutput](../../Libraries/SomeGraphics/Layers/LayerOutput.swift) keeps a
snapshot per persistent backing. The caller creates a fresh output on replacement
or resize. The first draw clears the entire display. Later draws clear a single
rectangle enclosing old and new bounds for every owner with a changed revision,
including descendants. They replay all intersecting images in order. This can
overdraw unaffected pixels. Sampling uses the nearest pixel at the transformed
center. Untrusted premultiplied color channels are clamped to alpha.

The six passes cover the first upload, full recovery, overlap, motion, departure
and motion of the survivor. Every pass logs cleared pixels, blended samples,
a diagnostic checksum of all output bytes, copied source bytes and completed
transfer bytes. The checksum itself reads the full buffer. VirtIO still transfers
1,228,800 bytes per presentation. No guest window policy, animation scheduler,
pointer input, font shaping or hardware rasterization is involved.
