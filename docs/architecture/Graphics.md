# Software graphics

[Architecture](../ARCHITECTURE.md) · [Display](Display.md) · [Tests](../TESTING.md#graphics)

Run `make run-graphics` for a 640×480 sample sheet in a QEMU window. The machine
uses a null block device and powers off thirty seconds after the last presentation.
The [scene](../../Tests/Guest/Domains/GraphicsDemo/Specimen.swift) lives entirely in a typed domain.
The [graphics library](../../Libraries/SomeGraphics/) takes neither capabilities nor time.

## Desktop

Run `make run-desktop` at 1280×720, or choose a startup mode with
`make run-desktop RESOLUTION=1920x1080`. Use `POINTER=mouse` for relative
input. The default tablet maps its endpoints to the first and last pixel. Type
`version` in Terminal and press Return. Drag either title bar to move the window
or its lower right corner to resize it. The three title buttons minimize, toggle
maximization and close. Click the bottom strip to focus a window or reverse a
minimize animation. Escape closes the focused client. Closing both powers off.
The direct guest has a five-minute limit.

The [launcher](../../Tools/run-desktop.py) accepts dimensions from 640×480
through 3840×2160 and supplies 256 MiB of guest RAM. The macOS
[window helper](../../Tools/DesktopWindow.swift) fits the new QEMU process's
window once after the first frame if the launching app has Accessibility access.
This keeps the resize notification out of initial mode discovery. It centers the
window on its screen and limits the content to one point per guest pixel.
Without access, drag a corner once to fit. Window resizing scales the host
image. The guest keeps its initial mode and one logical unit per pixel.

The desktop uses the EFI console's dark terminal background, orange prompt
and light output. The Swift bird's orange marks the active title and task button.

1. [DesktopBoot](../../Tests/Guest/Boot/Graphics/DesktopBoot.swift) introduces
   the same input drivers, timer and supervised display as the postcard scene.
   It waits for the driver to confirm scanout zero before granting any surfaces.
   The validated [extent](../../Libraries/SomeGraphics/Windows/DesktopSize.swift)
   sets the page budgets, pointer bounds, work area and client layout. A new
   display life must attach the same mode.
   A [wallpaper client](../../Tests/Guest/Domains/GraphicsDemo/Wallpaper.swift)
   supplies one opaque root. Two separate typed domains run
   [WindowClient](../../Tests/Guest/Domains/GraphicsDemo/WindowClient.swift).
   Each has its own page budget and private pair of configure and reply channels.
2. [WindowServer](../../Domains/Services/Compositor/WindowServer.swift) serializes
   seat events, frame pulses, display links and client replies. It picks against
   the last completed scanout. [WindowManager](../../Libraries/SomeGraphics/Windows/WindowManager.swift)
   captures a drag until release, input loss or retirement. Focus selects the
   recipient of new text. A held key cannot repeat into a newly focused window.
   The same layer order controls both hits and drawing.
3. [DesktopState](../../Domains/Services/Compositor/DesktopState.swift) queues at
   most 64 bytes per client. An overrun retires that client. One outstanding
   [paint request](../../Protocols/Screen/WindowPaint.swift) per window lets a
   slow painter keep its previous contents while the other client runs. A
   [commit](../../Libraries/SomeGraphics/Windows/WindowFrame.swift) checks the
   serial, dimensions and exact page count before replacing geometry and pixels
   together. Pending resize events coalesce. Two screenfuls per client cover
   the old and new images. The server redraws the full BGRX scanout on
   the CPU using retained pages, including on a new display link.
4. Only [WindowTerminal](../../Tests/Guest/Domains/GraphicsDemo/WindowTerminal.swift)
   has a Shell channel. Shell handles editing and parsing. The
   [host](../../Tests/Guest/Boot/Graphics/DesktopHost.swift) decides on a launch with the same
   [rights](../../System/Sessions/ShellRights.swift) code as the EFI console and offers the same
   catalog. It refuses `greet` and `count`: a window gives a program no input.
   `about` prints the [boot snapshot](../../Domains/Services/Terminal/BootInfo.swift).
   `version` runs the granted program at EL0. `shutdown` retires the other
   client, finishes the terminal and lets the manager drain Display before
   power-off. The terminal keeps 2,048 transcript bytes and uses the fixed
   8×16 strike. Each request receives bounded output and one completion.

## Pointer and keyboard

Run `make run-pointer` for the two postcards with a VirtIO tablet or
`make run-pointer POINTER=mouse` for relative motion. Click to animate, hold
the left button and drag to reposition. Escape closes the focused card.
Close both to power off. The window has a two-minute limit.

1. [InputLives](../../Tests/Guest/Boot/Graphics/InputLives.swift) starts a supervised
   [SeatDriver](../../Domains/Drivers/Keyboard/SeatDriver.swift) per detected input port.
   The driver posts 32 writable buffers, then sends a reset before the first report.
   [PointerDecoder](../../Libraries/SomeGraphics/Layers/PointerDecoder.swift)
   accumulates signed deltas, maps absolute endpoints to pixels 0…639 and 0…479,
   and retains up to 32 ordered button edges with the final XY pair at SYN_REPORT.
   Loss, a short event or overflow invalidates the report and cancels input at sync.
2. [SeatRelay](../../Domains/Services/Compositor/SeatRelay.swift) combines adjacent motion
   reports only between transitions. The compositor serializes input, animation and
   frame completion. [LayerOutput](../../Libraries/SomeGraphics/Layers/LayerOutput.swift)
   tests the last completed output in reverse drawing order. The pixel center goes
   through the viewport inverse, layer inverse and every local clip used for painting.
   Picking uses geometry, including transparent pixels inside the image rectangle.
   The output draws its own cursor last and restores both footprints on movement.
3. [LayerSeat](../../Domains/Services/Compositor/LayerSeat.swift) grants capture until
   the last button lifts. A press sets keyboard focus. Hover and scrolling leave
   focus alone. The compositor cancels the previous client's keyboard state and
   suppresses orphan repeats and releases. Clients have separate channels for
   addressed events. Physical keys and printable US bytes are distinct. A stalled client loses its input stream
   if its 32 messages fill the queue. The compositor never waits on that stream.
4. [PostcardInput](../../Tests/Guest/Domains/GraphicsDemo/PostcardInput.swift)
   anchors each drag to the displayed root translation. The primary press stops
   the spring without waiting for the first movement. A device restart cancels
   the gesture. A departing client leaves held buttons suppressed until release.
   This direct profile uses a single keyboard and one pointer with fixed calibration.
   Hot plug, window management and text composition are outside this demo.

## From hardware to the drawing

1. [Display](../../Domains/Drivers/Display/Display.swift) sets a fixed B8G8R8X8 scanout
   and attaches a 300-page frame. It keeps another page for command I/O.
   Each fenced transfer and flush covers the entire image (Virtio 1.3 §5.7.6).
2. [Compositor](../../Domains/Services/Compositor/Compositor.swift) copies a submitted surface
   into that frame and waits for Display to give the frame back before returning
   the surface. The final hold starts only after a presentation. Driver completion
   gives no information about physical refresh timing.
3. [GraphicsBoot](../../Tests/Guest/Boot/Graphics/GraphicsBoot.swift) wires one life of each
   participant. It grants the client exactly 300 pages, channels of capacity one
   and a capture-free function reading the virtual counter. The direct profile
   claims no disk for I/O. EFI and the driver's restart demonstration are separate.
4. [GraphicsDemo](../../Tests/Guest/Domains/GraphicsDemo/GraphicsDemo.swift) borrows the
   1,228,800 bytes of its one surface through `PageBuffer.withMutableBytes`.
   It checks the filler byte before sending. Moving a `Surface` consumes it, so
   the second draw requires a successful receive. An allocation failure, invalid
   recording or closed channel ends the client without claiming presentation.
5. [Specimen](../../Tests/Guest/Domains/GraphicsDemo/Specimen.swift) builds both frames from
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
one resizable AppKit window. Click to redirect the night postcard or drag it and release.
[LayerView](../../Tools/LayerViewer/LayerView.swift) passes the backing dimensions
and scale to the software output, centers the 640×480 logical scene and draws one
BGRX image. Both producers use [Postcards](../../Libraries/SomeGraphics/Layers/Postcards.swift)
and the G1 rasterizer to draw each source once.

### Ownership and recovery

[LayerBoot](../../Tests/Guest/Boot/Graphics/LayerBoot.swift) introduces two private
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

[LayerCompositor](../../Domains/Services/Compositor/LayerCompositor.swift) serializes commits.
Each [relay](../../Domains/Services/Compositor/LayerSession.swift) forwards one request
and waits for the private answer before taking another. Each external direction
has capacity one. A blocked client cannot stall its peer. There is one output
in flight. The last client leaving ends the demo. The
[display relay](../../Domains/Services/Compositor/DisplayRelay.swift) wakes the compositor
after a restart, including at idle. A new attachment starts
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
1,228,800 bytes per presentation. Guest window policy, pointer hardware, font shaping
and hardware rasterization are outside this demo.

## Frame timing and motion

[FrameTimer](../../Tests/Guest/Boot/Graphics/FrameTimer.swift) receives one absolute deadline
in ARM counter units from the compositor. It sleeps with the kernel clock and checks
the counter again before issuing a pulse. Reading the counter can resolve intervals
much shorter than the scheduler's 10 ms tick. Waking a task still depends on that tick.
[FrameRelay](../../Domains/Services/Compositor/FrameRelay.swift) forwards this pulse alongside
client and display events. At rest the timer is blocked on the request channel.

[FrameLoop](../../Domains/Services/Compositor/FrameLoop.swift) takes a target and the original
event count, answers `scheduled` and advances motion without the producer. A client
can redirect immediately or use `waitForRest` to wait for the final fenced flush.
The barrier consumes one completion and refuses an empty or repeated request.
The demonstration requests a 60 Hz budget for the front card, then 120 Hz for the
survivor. One stream serves all active layers. Each preparation samples the current
time once. [FrameCadence](../../Libraries/SomeGraphics/Motion/FrameCadence.swift)
advances the absolute deadline by a whole number of periods after the frame returns.
A late frame skips elapsed slots in one step. The driver has one buffer in flight.
A completed transfer and flush provide an observable upper bound on driver work.
Physical scanout time is unknown.

[LayerMotion](../../Libraries/SomeGraphics/Motion/LayerMotion.swift) keeps one
translation per grant. It validates the destination on a copy of the scene. The
compositor publishes both axes and all active translations together. A commit
supersedes the owner's track, as does a disconnect. If an overshoot exceeds the
graph's coordinate range, that track finishes at its validated destination.

[Motion](../../Libraries/SomeGraphics/Motion/Motion.swift) stores a target separately
from its starting position and velocity. On a new input it evaluates the old curve
at the event time. Drag follows the bounded pointer, then release uses the last
velocity for up to 100 ms. Reduced motion lands immediately. Each axis uses
[Spring](../../Libraries/SomeGraphics/Motion/Spring.swift) with seconds, points and
points per second. The defaults are unit mass, stiffness 225 and damping 22.
The normalized stiffness ranges from 1 to 40,000 per second squared and half
the normalized damping from 0.25 to 200 per second. The analytic solution uses
a damped sinusoid, a double root or two real roots. A common series around the
double root avoids cancellation. Small argument expansions, range reduction and
two Double refinements of `sqrtf` keep the calculation freestanding. Mechanical
energy must bound both displacement by 0.05 point and speed by 0.5 point/s before
the track snaps to rest.

On macOS a single view uses its display link while motion is active. The link requests
a draw. The view samples the spring when AppKit actually draws. Pressing pauses the
card at the last drawn sample. A click redirects from that position and velocity,
starting the new clock on the first draw. A drag of at least two points takes over
the position and estimates speed from the input timestamps. The viewer
shares the graph, spring and rasterizer with the guest. The
[timing probe](../../Tools/LayerViewer/TimingProbe.swift) records the display link's
timestamp and predicted next refresh when available, plus separate timed software
runs at both budgets. Its last observable step is the finished BGRX image.
