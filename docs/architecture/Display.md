# Display and composition

[Architecture](../ARCHITECTURE.md) · [Invariants](../INVARIANTS.md) · [Testing](../TESTING.md)

## Graphical terminal

`make run-keyboard` boots the persistent EFI kernel on a disposable disk. QEMU opens
a 1280×720 scanout. Set `RESOLUTION=1920x1080` on the make command line to change
the initial mode. Resizing the host window leaves the guest grid unchanged.

1. [GraphicalOutput](../../System/Startup/GraphicalOutput.swift) starts a supervised
   [Display](../../Domains/Drivers/Display/Display.swift) if the device tree contains a GPU.
   The first enabled output must be scanout zero. The driver validates its size before
   calculating memory requirements, then reports it after attaching the frame and
   setting the scanout. Each axis is bounded independently, from 640×480 to 3840×2160.
   A restart requires the same mode. The [direct demonstration](../../Tests/Guest/Boot/DisplayDemonstration.swift)
   and [layer test](../../Tests/Guest/Boot/Graphics/LayerBoot.swift) explicitly request
   a fixed mode and a first-life fault. The interactive profile requests neither.
2. [Terminal](../../Domains/Services/Terminal/Terminal.swift) reserves a second, equal-sized
   surface under its own page allowance and reports readiness. Each buffer is one
   contiguous run of pages. Two 4K buffers need about 63.3 MiB in addition to the
   firmware and kernel. The interactive launcher provides 256 MiB. Driver discovery
   and terminal startup have separate one-second budgets. An absent device, refused
   mode or failed allocation leaves the serial session usable.
3. [BootSession](../../System/Sessions/BootSession.swift) keeps verbose diagnostics
   on PL011. At boot and on `about`, it prints a plain serial summary and sends a
   [BootInfo](../../Domains/Services/Terminal/BootInfo.swift) value to the graphical terminal.
   The snapshot records the target architecture, number of started cores, installed
   RAM from the boot frame count, active display mode and initial keyboard readiness.
   A timeout is visible even if the keyboard subsequently recovers.
4. The session renders Shell's text, erase, line break and prompt messages.
   Only the session supplies the system identity and the boot panel. Echo, edits
   and command replies travel to Terminal in packets of up to 128 bytes. A final
   message requests presentation. After each complete batch the terminal checks for
   queued work using `receiveWithoutWaiting()`. It draws up to 16 batches in one
   frame, applying every packet in order. With no backlog it presents immediately.
   Idle ticks drive cursor blinking. Only after the compositor returns the surface
   does Terminal acknowledge the batches in that frame. The first prompt does
   not wait for this round trip. A full or closed stream, permanent driver loss
   or two seconds without progress on pending work stops the graphics branch.
   Neither more output nor cursor blinks extend the deadline. Serial stays live.
   The owner closes input and signals Terminal, Compositor and Display before
   joining any of them. A refused or timed-out start uses the same cleanup.
   Only direct scenarios retain a history of per-life consoles and accounts.
5. [RasterText](../../Libraries/RasterText/) stores ASCII and internal glyphs in a row
   ring. A full line wraps on the next printable byte. The renderer updates changed
   cells on the retained surface. The compositor copies that surface to the display
   frame and returns it after presentation. Upload and flush still cover the whole frame.

[The font compiler](../../Tools/console-font.py) reads four [Terminus](../../Fonts/Terminus/)
BDF strikes at build time. The runtime expands the selected strike into coverage bytes.
Cell sizes are 8×16, 10×20, 12×24 and 16×32, with integer doubling at 4K. The grid
retains at least 80 columns and 30 rows. The palette uses a charcoal background,
muted orange diagnostics, light orange output and a stronger prompt and cursor.
There is no runtime font parser, shaping, scrollback or live mode switch.

### Text logo

[SwiftBird.txt](../../Fonts/SwiftBird.txt) contains fourteen rows of Unicode block
elements. The font compiler pads them to 32 columns and maps them to private slots
after printable ASCII. The fifteen quadrant combinations and a horizontal rule
come from Terminus. The line editor continues to accept only printable ASCII.
[BootPanel](../../Domains/Services/Terminal/BootPanel.swift) writes each row beside the
corresponding summary fields using the ordinary grid. The panel scrolls off with
the rest of the text. Serial receives the same values without block characters.

## Software graphics client

[GraphicsDemo](Graphics.md) uses the same surface round trip and a single driver
life at 640×480. Its only surface returns before it records the second frame.
The compositor reports a last frame only if it actually showed at least one.
The focused profile and its [five boots](../TESTING.md#graphics) are independent
of both the EFI terminal and the 120-frame restart demonstration.

The [layer profile](Graphics.md#retained-layers) reuses the same attached frame,
full transfer and flush, and the same supervisor. Each client owns a private session.
The compositor reserves its own copies and can repaint while both clients are idle.
A display restart wakes it even if neither client sends a new transaction.

## Direct demonstration

`make run-display` keeps the final frame visible for thirty seconds.

```text
Painter ─── Surface ──→ Compositor ─── drawn frame ──→ Display ──→ VirtIO GPU
        ←─ returned ──             ←─ attached buffer ─
```

Read [Screen](../../Protocols/Screen/), [Painter](../../Tests/Guest/Domains/Painter/),
[Compositor](../../Domains/Services/Compositor/) and [Display](../../Domains/Drivers/Display/).
The kernel connects a restarted display through
[DisplayLives](../../System/Startup/DisplayLives.swift).

## The display

Three typed domains bring a starting screen to the virtio GPU: the painter draws it, the
compositor brings each frame to the display, and the display drives the device. The display is a
driver, supervised on a fresh grant for each life; the painter and the compositor outlive it. Their
messages are the `Screen` protocol (`Protocols/Screen`): `Screen`, the one size of every frame,
640x480 pixels of 4 bytes in `B8G8R8X8_UNORM`; `Surface`, a painter's pages and the number of the
frame drawn into them; and `DisplayLink`, the two channel ends of one life of the display.

## Commands and setup

1. **Commands.** `GPUControl` keeps one page for every command and its response: the command, a
   24-byte `virtio_gpu_ctrl_hdr` and its 32-bit words, at the page's start, which the device reads;
   the response at 2 KiB, 512 bytes the device writes. Every command asks for a fence
   (`VIRTIO_GPU_FLAG_FENCE`), so the device answers once it is done (virtio 1.3, 5.7.6.5). A
   response other than `OK_NODATA` or `OK_DISPLAY_INFO` stops the domain with a line. Only what
   the device says it wrote is read: short of the 24-byte header the response has no type, and
   short of the words a command asks for, `GET_DISPLAY_INFO`'s six of the first scanout, it has
   none; either stops the domain with a line.
2. **Setup, in each life of the display.** `GET_DISPLAY_INFO` gives the first scanout's size,
   which the demo fixes at 640x480; `RESOURCE_CREATE_2D` makes resource
   1 of that size; the domain takes a frame of 300 pages, attaches it to the device and sends
   `RESOURCE_ATTACH_BACKING` with its memory entry, which the kernel writes; `SET_SCANOUT` puts the
   resource on the screen (5.7.6.1, 5.7.6.2). Then it hands the frame over to the compositor on
   its life's `frames` channel.

## Rendering and presentation

- **The painter.** It draws into two surfaces of its own pages: the Swift bird once into each,
  then frame after frame only the bar under it, which fills over 120 frames, as a computer shows
  while it starts. The bird is drawn from an outline, in Swift (`SwiftLogo`): small and white in
  the middle of a black screen, a fifth of its height wide, sixteen cubic curves taken from
  DocC-Render's Swift icon in the toolchain (`SwiftBird`). `OutlineFiller` cuts each curve into 16
  straight edges, samples every pixel on a grid of four by four with the even-odd rule, and blends
  the colour over the pixel in the share of its samples inside, so the borders are smooth. The
  bar (`ProgressBar`) is 144 pixels of dark gray track, filled white from the left, `144 * n /
  120` columns at frame n. While the compositor shows one surface, the painter draws the next
  frame into the other; a surface moves to the compositor and back uncopied.
- **The compositor.** For each surface, it copies the surface into the display's frame, the one
  copy, gives the frame back to the display on `drawn`, and once the display hands the frame over
  again, gives the surface back to the painter. The display, given the frame, sends
  `TRANSFER_TO_HOST_2D` and `RESOURCE_FLUSH`, the whole screen each time.

## Restart and frame lifetime

- **A life ends.** The display's first life faults on purpose after frame 40, once it handed the
  frame back. Its end resets the device first (`DomainRegistry.end` closes device slots before
  the others), and the reset ends every attachment the port recorded: the frame, in the channel
  or with the compositor, stays a buffer but no longer an attached one, so no request can name it,
  and its pages go back when the compositor drops it. The compositor, finding its channels closed,
  waits for the next link: the kernel's grant maker (`DisplayLives`) makes each life's two
  channels, gives the display its ends, and sends the compositor the other two on `displays`. The
  next life sets the device up again, attaches a new frame, and the compositor shows frame 41
  through it; the painter only waits a little longer. Each life has a page account of its own, so
  the first life's frame never counts against the second. When the supervisor lets the display go,
  it closes `displays` (`Supervisor.whenLetGo`), so the compositor never waits for a life that
  will not come, and closes the console channels made ahead for lives that never started, so the
  boot never waits for their lines: a display that ends without a fault, refusing the screen it
  found, has only one life.

### Text logo

[SwiftBird.txt](../../Fonts/SwiftBird.txt) contains fourteen rows of Unicode block
elements. The font compiler pads them to 32 columns and maps them to private slots
after printable ASCII. The fifteen quadrant combinations and a horizontal rule
come from Terminus. The line editor continues to accept only printable ASCII.
[BootPanel](../../Domains/Services/Terminal/BootPanel.swift) writes each row beside the
corresponding summary fields using the ordinary grid. The panel scrolls off with
the rest of the text. Serial receives the same values without block characters.

## Direct demonstration constraints

| Design choice | When to revisit it |
| --- | --- |
| The screen is one size, 640x480, which the display requires of its first scanout. The compositor brings one painter's surfaces to one resource, copying the whole surface into the display's frame each time, and the display transfers the whole screen; no damage list, no page flips, no blending of several surfaces. The painter draws one picture, filled outlines and rectangles in solid colours, with no gradients, text or images; white and gray on black, so the screenshot does not show the order of the colour channels. The painter has no timer: its 120 frames go by as fast as the machine draws them, in under a second in QEMU. No cursor, no 3D, no EDID, no blob resources; an attached buffer is one run of frames, so one memory entry, and stays attached until its slot closes or its device is reset; no `DETACH_BACKING`. | Several screens or windows, damage rectangles, page flips between resources, or frames paced by a clock. |

## Verification

Run [the terminal tests](../TESTING.md#efi-image-and-handoff) with `make test-terminal`.
The remaining checks exercise the direct demonstration.

**Frame capture.** After the last frame the compositor drops the display's frame, while the device
could still read it: the port keeps its pages until the device's reset, as required for attached buffers. It says the
last frame is shown on a channel to the kernel and waits on a channel the kernel closes: a
kernel task (`ScreenHold`) sleeps a second first, so `make test-display` has time to take a
screenshot through QEMU's monitor before the reset replaces the screen. `check-display.py` draws
frame 120 again, from the bird's curves in `SwiftBird.swift` and the bar's numbers: a pixel of
the bar, or wholly inside or outside the bird, must match exactly, and a border pixel within two
samples of coverage, as the domain computes in 32-bit floats. The compositor's end closes
`drawn`, the display's second life ends, the device is reset, and the kernel says which frames
went back when. `make run-display` boots a kernel built with `DISPLAY_WATCHED`, whose hold is
thirty seconds, with QEMU's screen in a window (`-display cocoa,zoom-to-fit=on` in place of
`-display none`), so a person can see the screen once they resize the window.

`make test-display-refused` checks that an unsupported scanout size lets the rest of the
boot complete. `make test-short-replies` exercises incomplete GPU responses.
