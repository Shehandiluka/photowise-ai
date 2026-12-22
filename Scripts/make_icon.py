"""Draws the app icon: a contact sheet with one frame ringed in pencil. Needs cairocffi."""
import math, sys, cairocffi as c
S = 1024
s = c.ImageSurface(c.FORMAT_RGB24, S, S); x = c.Context(s)
x.set_source_rgb(0.047, 0.125, 0.110); x.paint()
def rr(a, b, w, h, r):
    x.new_sub_path(); x.arc(a + w - r, b + r, r, -math.pi / 2, 0); x.arc(a + w - r, b + h - r, r, 0, math.pi / 2); x.arc(a + r, b + h - r, r, math.pi / 2, math.pi); x.arc(a + r, b + r, r, math.pi, 1.5 * math.pi); x.close_path()
tones = [0.30, 0.42, 0.34, 0.38, 0.95, 0.31, 0.44, 0.33, 0.40]
w, h, g = 268, 268, 34; o = (S - 3 * w - 2 * g) / 2
for i, t in enumerate(tones):
    a, b = o + (i % 3) * (w + g), o + (i // 3) * (h + g)
    rr(a, b, w, h, 22)
    if i == 4: x.set_source_rgb(0.93, 0.965, 0.95)
    else: x.set_source_rgb(t * 0.55, t * 0.92, t * 0.82)
    x.fill()
    if i == 4:
        x.save(); rr(a, b, w, h, 22); x.clip()
        x.set_source_rgb(0.10, 0.45, 0.37); x.move_to(a, b + h); x.line_to(a, b + 196); x.line_to(a + 84, b + 112); x.line_to(a + 150, b + 178); x.line_to(a + 196, b + 138); x.line_to(a + w, b + 208); x.line_to(a + w, b + h); x.fill()
        x.arc(a + 196, b + 72, 26, 0, 7); x.fill(); x.restore()
x.set_source_rgb(0.30, 0.86, 0.69); x.set_line_width(44); x.set_line_cap(c.LINE_CAP_ROUND)
for i in range(89):
    t = i / 80 * 2 * math.pi - 2.2; k = 1 + 0.035 * math.sin(3 * t) - i / 88 * 0.06
    p = (S / 2 + 236 * k * math.cos(t), S / 2 + 232 * k * math.sin(t))
    (x.move_to if i == 0 else x.line_to)(*p)
x.stroke(); s.write_to_png("/tmp/icon.png")
from PIL import Image
Image.open("/tmp/icon.png").convert("RGB").save(sys.argv[1])
