"""The display test's two steps (`make test-display`).

capture <serial log> <monitor socket> <line> <screenshot> <timeout>
    Waits until the kernel's serial log holds <line>, the display domain's word that its frame is
    on the screen, then has QEMU's monitor write the screen to <screenshot> (`screendump`, a binary
    PPM: `P6`, the width, the height and 255, then the pixels' red, green and blue bytes). The
    kernel keeps the frame on the screen for a second after the line
    (Kernel/Core/Boot/DisplayDemonstration.swift, `screenHold`). Gives up after <timeout> seconds.

check <screenshot> <bird>
    Requires the screenshot to be the machine's 640x480 screen showing the display domain's Swift
    logo (Domains/Display/SwiftLogo.swift). It draws the logo again, the same way, from the bird's
    curves in <bird> (Domains/Display/SwiftBird.swift): every pixel wholly inside or outside a
    shape must be its colour exactly, and every pixel on a border its colour within
    BORDER_SAMPLES samples of the coverage either way, as the domain computes in 32-bit floats and
    this check in 64.

Prints one line starting "DISPLAY:" and exits 0 when the step held, 1 when it did not. Run with
`python3 -I`.
"""

import math
import os
import re
import socket
import sys
import time

# The screen QEMU_MACHINE_FLAGS gives the GPU: `xres=640,yres=480`.
WIDTH = 640
HEIGHT = 480

# The colours of the logo, as red, green and blue (Domains/Display/Colour.swift).
BLACK = (0, 0, 0)
WHITE = (255, 255, 255)
SWIFT_ORANGE = (0xF0, 0x51, 0x38)

# The logo's sizes (Domains/Display/SwiftLogo.swift): the square's side as a share of the screen's
# height, its corners' radius as a share of its side, and the bird's width as a share of the side.
SIDE_SHARE = 0.8
RADIUS_SHARE = 0.225
BIRD_SHARE = 0.7

# The bird's width and middle in its own units (Domains/Display/SwiftBird.swift).
BIRD_WIDTH = 15
BIRD_MIDDLE = (7.5, 7.03)

# The bird's curves: each case of SwiftBird.drawn(_:), four points each.
BIRD_CASE = re.compile(r"^\s*(?:case \d+|default):\s*Cubic\((.*)\)\s*$")
BIRD_POINT = re.compile(r"Point\((-?[0-9.]+), (-?[0-9.]+)\)")
BIRD_CURVES = 16

# How far along its tangent each control of a quarter circle lies, as a share of the radius
# (Domains/Display/RoundedSquare.swift).
QUARTER_CIRCLE_CONTROL = 0.552285

# How the domain fills (Domains/Display/OutlineFiller.swift): samples along a pixel's side, and the
# straight edges each curve is cut into.
SAMPLES_PER_SIDE = 4
SAMPLES_PER_PIXEL = SAMPLES_PER_SIDE * SAMPLES_PER_SIDE
EDGES_PER_CURVE = 16

# How many samples a border pixel's coverage may differ by from this check's, either way.
BORDER_SAMPLES = 2

# How far a channel may differ from the nearest colour that coverage allows: its rounding.
CHANNEL_ROUNDING = 1

# How often the serial log is read while waiting for the line, in seconds.
POLL_SECONDS = 0.01

# What QEMU's monitor writes when it waits for a command.
MONITOR_PROMPT = b"(qemu) "

# How many bytes the monitor's answers are read in.
MONITOR_READ_SIZE = 4096

# The PPM's magic number for binary RGB pixels.
PPM_MAGIC = b"P6"

# The largest value of a colour channel this check accepts.
PPM_MAXIMUM = 255

# The bytes of a pixel in the PPM.
PIXEL_BYTES = 3


def main(arguments):
    if len(arguments) == 6 and arguments[0] == "capture":
        return capture(arguments[1], arguments[2], arguments[3].encode(), arguments[4], float(arguments[5]))

    if len(arguments) == 3 and arguments[0] == "check":
        return check(arguments[1], arguments[2])

    print("usage: check-display.py capture <serial log> <monitor socket> <line> <screenshot> <timeout>")
    print("       check-display.py check <screenshot> <bird>")
    return 2


def capture(serial_log, monitor, line, screenshot, timeout):
    """Takes the screenshot once the serial log holds the line."""
    deadline = time.monotonic() + timeout

    while not holds(serial_log, line):
        if time.monotonic() > deadline:
            print("DISPLAY: the line " + repr(line.decode()) + " never came; no screenshot")
            return 1

        time.sleep(POLL_SECONDS)

    seen = time.monotonic()

    try:
        screendump(monitor, screenshot)
    except OSError as error:
        print("DISPLAY: the monitor did not take the screenshot: " + str(error))
        return 1

    print("DISPLAY: took the screenshot %.2f s after the line" % (time.monotonic() - seen))
    return 0


def holds(path, line):
    """Whether the file at path exists and holds line."""
    try:
        with open(path, "rb") as file:
            return line in file.read()
    except FileNotFoundError:
        return False


def screendump(monitor, screenshot):
    """Has QEMU's monitor on the socket write the screen to screenshot, and waits until it did."""
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.connect(monitor)
        read_until_prompt(connection)
        connection.sendall(b"screendump " + os.path.abspath(screenshot).encode() + b"\n")
        read_until_prompt(connection)


def read_until_prompt(connection):
    """Reads the monitor's answer up to its next prompt."""
    answer = b""

    while not answer.endswith(MONITOR_PROMPT):
        part = connection.recv(MONITOR_READ_SIZE)

        if not part:
            raise OSError("the monitor closed")

        answer += part


def check(screenshot, bird_source):
    """Compares every pixel of the screenshot with the logo drawn again."""
    try:
        with open(screenshot, "rb") as file:
            data = file.read()
    except FileNotFoundError:
        print("DISPLAY: there is no screenshot at " + screenshot)
        return 1

    header = ppm_header(data)

    if header is None:
        print("DISPLAY: the screenshot is not a binary PPM of 8-bit channels")
        return 1

    width, height, pixels = header

    if (width, height) != (WIDTH, HEIGHT) or len(pixels) != WIDTH * HEIGHT * PIXEL_BYTES:
        print("DISPLAY: the screen is %dx%d, not %dx%d" % (width, height, WIDTH, HEIGHT))
        return 1

    bird = bird_curves(bird_source)

    if bird is None:
        print("DISPLAY: cannot read %d curves of four points from %s" % (BIRD_CURVES, bird_source))
        return 1

    square_cover, bird_cover = logo_coverage(bird)
    borders = 0

    for row in range(HEIGHT):
        for column in range(WIDTH):
            start = (row * WIDTH + column) * PIXEL_BYTES
            seen = tuple(pixels[start:start + PIXEL_BYTES])
            square, inside = square_cover[row][column], bird_cover[row][column]

            if square in (0, SAMPLES_PER_PIXEL) and inside in (0, SAMPLES_PER_PIXEL):
                expected = logo_colour(square, inside)

                if seen != expected:
                    print("DISPLAY: pixel (%d, %d) is %s, not %s" % (column, row, seen, expected))
                    return 1

                continue

            borders += 1
            low, high = colour_range(square, inside)

            if not all(low[channel] - CHANNEL_ROUNDING <= seen[channel] <= high[channel] + CHANNEL_ROUNDING
                       for channel in range(3)):
                print("DISPLAY: border pixel (%d, %d) is %s, outside %s to %s" % (column, row, seen, low, high))
                return 1

    print("DISPLAY: the screen showed the Swift logo: %d pixels exactly as drawn, %d on its borders within %d "
          "samples" % (WIDTH * HEIGHT - borders, borders, BORDER_SAMPLES))
    return 0


def bird_curves(path):
    """The bird's curves, four points each in its own units, read from SwiftBird.swift; None when the
    file does not hold BIRD_CURVES of them."""
    curves = []

    with open(path) as file:
        for line in file:
            match = BIRD_CASE.match(line)

            if match:
                points = [(float(x), float(y)) for x, y in BIRD_POINT.findall(match.group(1))]

                if len(points) != 4:
                    return None

                curves.append(points)

    return curves if len(curves) == BIRD_CURVES else None


def logo_coverage(bird):
    """How many samples of each pixel lie in the square and in the bird, as SwiftLogo places them."""
    centre = (WIDTH / 2, HEIGHT / 2)
    side = HEIGHT * SIDE_SHARE
    scale = side * BIRD_SHARE / BIRD_WIDTH
    offset = (centre[0] - BIRD_MIDDLE[0] * scale, centre[1] - BIRD_MIDDLE[1] * scale)
    placed = [[(x * scale + offset[0], y * scale + offset[1]) for x, y in curve] for curve in bird]
    return coverage(square_curves(centre, side / 2, side * RADIUS_SHARE)), coverage(placed)


def square_curves(centre, half, radius):
    """The rounded square's eight curves, clockwise from its top side (RoundedSquare.curve(_:))."""
    near = half - radius
    reach = radius * (1 - QUARTER_CIRCLE_CONTROL)

    def at(x, y):
        return (centre[0] + x, centre[1] + y)

    def line(start, end):
        return [start, start, end, end]

    return [
        line(at(-near, -half), at(near, -half)),
        [at(near, -half), at(half - reach, -half), at(half, -half + reach), at(half, -near)],
        line(at(half, -near), at(half, near)),
        [at(half, near), at(half, half - reach), at(half - reach, half), at(near, half)],
        line(at(near, half), at(-near, half)),
        [at(-near, half), at(-half + reach, half), at(-half, half - reach), at(-half, near)],
        line(at(-half, near), at(-half, -near)),
        [at(-half, -near), at(-half, -half + reach), at(-half + reach, -half), at(-near, -half)],
    ]


def coverage(curves):
    """How many of each pixel's samples lie inside the outline, by the even-odd rule, as
    OutlineFiller counts them: rows of pixels, each a list of counts."""
    edges = []

    for curve in curves:
        points = [cubic_point(curve, step / EDGES_PER_CURVE) for step in range(EDGES_PER_CURVE + 1)]

        for start, end in zip(points, points[1:]):
            if start[1] != end[1]:
                edges.append((start, end) if start[1] < end[1] else (end, start))

    counts = [[0] * WIDTH for _ in range(HEIGHT)]

    for row in range(HEIGHT):
        for sample_row in range(SAMPLES_PER_SIDE):
            y = row + (sample_row + 0.5) / SAMPLES_PER_SIDE
            crossings = sorted(top[0] + (y - top[1]) * (bottom[0] - top[0]) / (bottom[1] - top[1])
                               for top, bottom in edges if top[1] <= y < bottom[1])

            for left, right in zip(crossings[0::2], crossings[1::2]):
                first = max(0, math.ceil(left * SAMPLES_PER_SIDE - 0.5))
                end = min(WIDTH * SAMPLES_PER_SIDE, math.ceil(right * SAMPLES_PER_SIDE - 0.5))

                for sample in range(first, end):
                    counts[row][sample // SAMPLES_PER_SIDE] += 1

    return counts


def cubic_point(curve, t):
    """The point a fraction t of the way along the cubic curve of four points."""
    rest = 1 - t
    weights = (rest * rest * rest, 3 * rest * rest * t, 3 * rest * t * t, t * t * t)
    return (sum(weight * point[0] for weight, point in zip(weights, curve)),
            sum(weight * point[1] for weight, point in zip(weights, curve)))


def logo_colour(square, inside):
    """The colour of a pixel with these samples in the square and in the bird: orange over black,
    then white over that, each rounded as Colour.covered(by:share:of:) does."""
    return mix(mix(BLACK, SWIFT_ORANGE, square), WHITE, inside)


def mix(under, over, share):
    """under with share parts in SAMPLES_PER_PIXEL of over on it, each channel rounded."""
    return tuple((u * (SAMPLES_PER_PIXEL - share) + o * share + SAMPLES_PER_PIXEL // 2) // SAMPLES_PER_PIXEL
                 for u, o in zip(under, over))


def colour_range(square, inside):
    """The lowest and highest of each channel a pixel can have when its coverages are within
    BORDER_SAMPLES of these."""
    colours = [logo_colour(s, i)
               for s in range(max(0, square - BORDER_SAMPLES), min(SAMPLES_PER_PIXEL, square + BORDER_SAMPLES) + 1)
               for i in range(max(0, inside - BORDER_SAMPLES), min(SAMPLES_PER_PIXEL, inside + BORDER_SAMPLES) + 1)]
    return tuple(min(c[k] for c in colours) for k in range(3)), tuple(max(c[k] for c in colours) for k in range(3))


def ppm_header(data):
    """The width, the height and the pixels of the binary PPM data; None when it is not one of 8-bit
    channels. The header is four fields apart by whitespace, and one whitespace byte ends it, so the
    pixels start right after that byte, whatever their values."""
    fields = []
    position = 0

    while len(fields) < 4:
        while position < len(data) and data[position:position + 1].isspace():
            position += 1

        start = position

        while position < len(data) and not data[position:position + 1].isspace():
            position += 1

        if start == position:
            return None

        fields.append(data[start:position])

    if fields[0] != PPM_MAGIC or not all(field.isdigit() for field in fields[1:]) or int(fields[3]) != PPM_MAXIMUM:
        return None

    return int(fields[1]), int(fields[2]), data[position + 1:]


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
