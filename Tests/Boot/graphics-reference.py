"""Independent RGB reference for the sample sheet. Coordinates start at the upper left."""
import gzip
import math
from pathlib import Path
import struct
import zlib

WIDTH, HEIGHT = 640, 480
PAPER = (245, 244, 239)
INK = (26, 38, 53)
BLUE = (53, 87, 203)
TEAL = (0, 130, 123)
ORANGE = (235, 87, 54)
SAMPLES = [(x / 8, y / 8) for x in (1, 3, 5, 7) for y in (1, 3, 5, 7)]


def strike(height):
    """Decode printable ASCII directly from the BDF, independently of ConsoleBitmap."""
    with gzip.open(f"Fonts/Terminus/ter-u{height}n.bdf.gz", "rt", encoding="ascii") as source:
        glyphs = {}
        for line in source:
            if line.startswith("ENCODING "):
                code = int(line.split()[1])
            if line.strip() == "BITMAP" and 32 <= code <= 126:
                glyphs[chr(code)] = [int(next(source), 16) for _ in range(height)]
    return glyphs


def blend(dst, src, alpha):
    return tuple((a * alpha + 127) // 255 + (b * (255 - alpha) + 127) // 255
                 for a, b in zip(src, dst))


def gradient(a, b, t):
    return tuple(int(u + (v - u) * min(1, max(0, t)) + 0.5) for u, v in zip(a, b))


def polygon(vertices):
    """Direct ray casting on the independent polyline, one sample at a time."""
    edges = list(zip(vertices, vertices[1:] + vertices[:1]))

    def inside(x, y):
        return sum((b > y) != (d > y) and x < a + (c - a) * (y - b) / (d - b)
                   for (a, b), (c, d) in edges) % 2
    return inside


def chord_ends(p, q, r, s):
    """Use the tangents of the original polynomial to bound chord error on any interval."""
    def value(t):
        return p*(1-t)**3 + 3*q*(1-t)**2*t + 3*r*(1-t)*t*t + s*t**3

    def derivative(t):
        return 3*((q-p)*(1-t)**2 + 2*(r-q)*t*(1-t) + (s-r)*t*t)

    def visit(a, b):
        chord = value(b) - value(a)
        error = max(abs(derivative(t)*(b-a) - chord) / 3 for t in (a, b))
        if error <= 1/8:
            yield value(b)
        else:
            yield from visit(a, (a+b)/2)
            yield from visit((a+b)/2, b)

    return visit(0, 1)


def curves():
    """Evaluate the cubic in double precision. The second loop cuts a hole."""
    rows = {}
    for loop in [
        [(336, 294), (384, 310, 422, 240, 493, 240), (551, 240, 550, 292, 608, 255),
         (563, 346, 506, 270, 452, 300), (413, 322, 362, 325, 336, 294)],
        [(453, 277), (474, 257, 499, 252, 513, 272), (489, 266, 474, 281, 453, 277)]
    ]:
        x, y = loop[0]
        for x1, y1, x2, y2, x3, y3 in loop[1:]:
            for end in chord_ends(complex(x, y), complex(x1, y1), complex(x2, y2), complex(x3, y3)):
                u, v = end.real, end.imag
                for j in range(math.ceil(min(y, v)*4 - .5), math.ceil(max(y, v)*4 - .5)):
                    row = (j + .5) / 4
                    rows.setdefault(row, []).append(x + (u - x)*(row - y)/(v - y))
                x, y = u, v
    return lambda x, y: sum(x < u for u in rows.get(y, ())) % 2


class Sheet:
    def __init__(self):
        self.rgb = [PAPER] * (WIDTH * HEIGHT)
        self.tolerance = {}
        self.font = {h: strike(h) for h in (16, 32)}

    def text(self, value, x, y, color=INK, height=16, stop=WIDTH):
        width = height // 2
        for char in value:
            for j, bits in enumerate(self.font[height][char]):
                for i in range(width):
                    if x + i < stop and bits & (1 << (width - 1 - i)):
                        self.rgb[(y + j) * WIDTH + x + i] = color
            x += width

    def box(self, x, y, w, h, color):
        for j in range(y, y + h):
            start = j * WIDTH + x
            self.rgb[start:start + w] = [color] * w

    def shape(self, bounds, color, inside, opacity=255, drift=0):
        left, top, right, bottom = bounds
        for y in range(top, bottom):
            for x in range(left, right):
                n = sum(inside(x + dx, y + dy) for dx, dy in SAMPLES)
                index = y * WIDTH + x
                if drift and 0 < n < 16:
                    self.tolerance[index] = drift
                if n:
                    alpha = (opacity * ((255 * n + 8) // 16) + 127) // 255
                    self.rgb[index] = blend(self.rgb[index], color, alpha)

    def circle(self, x, y, r, color, opacity=255):
        self.shape((x-r, y-r, x+r, y+r), color, lambda u, v: (u-x)**2 + (v-y)**2 <= r*r, opacity)

    def draw(self):
        self.text("someOS", 32, 20, INK, 32)
        self.text("SOFTWARE RASTER", 152, 28, BLUE)
        self.text("640 x 480", 488, 28)
        self.circle(600, 36, 7, TEAL)
        for y in [68, 196, 336]:
            self.box(32, y, 576, 1, (202, 205, 205))
        self.text("01  FORM", 32, 84)
        self.box(32, 120, 44, 48, INK)
        for left, r, color in [(88, 8, BLUE), (144, 18, TEAL)]:
            self.shape((left, 120, left+44, 168), color,
                       lambda x, y: max(0, abs(x-left-22)-22+r)**2 + max(0, abs(y-144)-24+r)**2 <= r*r)
        self.circle(224, 144, 24, ORANGE)
        self.shape((262, 119, 302, 170), INK,
                   polygon([(262.8, 167.1), (298.8, 119.1), (301.2, 120.9), (265.2, 168.9)]))
        self.text("02  GRADIENTS", 336, 84)
        for y in range(120, 168):
            for i in range(128):
                self.rgb[y*WIDTH + 336+i] = gradient(BLUE, (97, 227, 188), i/127)
                self.rgb[y*WIDTH + 480+i] = gradient((255, 228, 129), (199, 48, 66), math.hypot(i-52, y-138)/64)
        self.text("03  SOURCE OVER", 32, 212)
        for x, ground in [(32, (255, 255, 255)), (176, INK)]:
            self.box(x, 244, 128, 72, ground)
            self.circle(x+48, 280, 29, (36, 111, 240), 178)
            self.circle(x+80, 280, 29, (255, 85, 40), 160)
        self.text("04  EVEN-ODD", 336, 212)
        self.shape((336, 240, 608, 326), BLUE, curves(), drift=2)
        self.text("05  TRANSFORM + CLIP", 32, 352)
        points = [(-24, -22), (0, -22), (24, 0), (0, 22), (-24, 22), (0, 0)]
        for x, a, b, color, bounds in [
            (56, 1, 0, INK, (32, 394, 80, 438)), (128, 1, .75, BLUE, (86, 374, 170, 458)),
            (204, 1.6, 0, TEAL, (174, 390, 220, 440)), (280, 1, 0, ORANGE, (256, 394, 304, 438))
        ]:
            vertices = [(x + a*u - b*v, 416 + b*u + a*v) for u, v in points]
            self.shape(bounds, color, polygon(vertices), drift=1)
        self.text("06  GLYPH MASKS", 336, 352)
        self.text("Aa Bb", 336, 386, INK, 32)
        self.text("012345", 432, 386, TEAL, 32)
        self.text("WXYZ", 544, 386, ORANGE, 32, stop=602)
        self.text("Terminus  /  8x16 + 16x32", 336, 432, BLUE)

    def compare(self, pixels):
        for index, expected in enumerate(self.rgb):
            actual = tuple(pixels[index*3:index*3+3])
            if actual == expected:
                continue
            # Only antialiased edge pixels have a sample allowance. All other bytes are exact.
            drift = self.tolerance.get(index, 0)
            if drift and max(abs(a-b) for a, b in zip(actual, expected)) <= 16 * drift:
                continue
            raise SystemExit(f"GRAPHICS: pixel ({index%WIDTH},{index//WIDTH}) expected {expected}, got {actual}")


def save_png(pixels, destination, width=WIDTH, height=HEIGHT):
    """Lossless RGB copy of the verified QEMU capture for the handover."""
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    stride = width * 3
    lines = b"".join(b"\0" + pixels[i:i+stride] for i in range(0, len(pixels), stride))
    header = struct.pack(">2I5B", width, height, 8, 2, 0, 0, 0)
    Path(destination).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                                  + chunk(b"IDAT", zlib.compress(lines)) + chunk(b"IEND", b""))
