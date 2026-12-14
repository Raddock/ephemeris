#!/usr/bin/env python3
"""Generates the help book's inline SVG illustrations and injects them into the
pages between <!-- fig:NAME --> markers (idempotent). Usage: make_figs.py <en.lproj>"""
import math, random, re, sys

ROOT = sys.argv[1]
W = 680
NOTE = "Illustration, not a real log."


def smooth_noise(rng, n, sigma, k=0.55):
    out, v = [], 0.0
    for _ in range(n):
        v = k * v + (1 - k) * rng.gauss(0, sigma * 2.2)
        out.append(v)
    return out


def pts(xs, ys):
    return " ".join(f"{x:.1f},{y:.1f}" for x, y in zip(xs, ys))


def rms(vals):
    m = sum(vals) / len(vals)
    return math.sqrt(sum((v - m) ** 2 for v in vals) / len(vals))


def t(x, y, s, cls="", anchor="start"):
    c = f' class="{cls}"' if cls else ""
    a = f' text-anchor="{anchor}"' if anchor != "start" else ""
    return f'<text x="{x:.0f}" y="{y:.0f}"{c}{a}>{s}</text>'


def legend(x, y, items):
    """items: [(css class, label)] drawn as swatch + text-ink label."""
    out = []
    for cls, label in items:
        out.append(f'<line x1="{x}" y1="{y-4}" x2="{x+14}" y2="{y-4}" class="{cls}" stroke-width="2.5"/>')
        out.append(t(x + 19, y, label, "lbl"))
        x += 30 + 7 * len(label)
    return "".join(out)


def frame(x0, x1, y0, y1, zero, scale, ticks, unit="″"):
    out = [f'<rect x="{x0}" y="{y0}" width="{x1-x0}" height="{y1-y0}" class="plot"/>']
    for v in ticks:
        y = zero - v * scale
        if y0 <= y <= y1:
            cls = "zero" if v == 0 else "grid"
            out.append(f'<line x1="{x0}" y1="{y:.1f}" x2="{x1}" y2="{y:.1f}" class="{cls}"/>')
            lab = "0" if v == 0 else f"{v:+g}{unit}"
            out.append(t(x0 - 6, y + 4, lab, anchor="end"))
    return "".join(out)


def figure(name, h, body, caption, label):
    return (f'<!-- fig:{name} -->\n<figure class="fig">\n'
            f'<svg viewBox="0 0 {W} {h}" role="img" aria-label="{label}">\n{body}\n</svg>\n'
            f'<figcaption>{caption} <span class="fig-note">{NOTE}</span></figcaption>\n</figure>\n<!-- /fig:{name} -->')


figs = {}

# ---------------------------------------------------------------- A: chart anatomy
def fig_anatomy():
    rng = random.Random(11)
    n, x0, x1, y0, y1, zero, sc = 150, 44, 590, 16, 156, 86, 26
    ra = smooth_noise(rng, n, 0.42)
    dec = [v - 0.15 for v in smooth_noise(rng, n, 0.28)]
    d = 96
    for i in range(d, n):
        k = math.exp(-(i - d) / 4.5)
        ra[i] += 1.9 * k
        dec[i] -= 1.3 * k
    xs = [x0 + (x1 - x0) * i / (n - 1) for i in range(n)]
    cy = lambda v: max(y0, min(y1, zero - v * sc))
    b = [frame(x0, x1, y0, y1, zero, sc, [-2, -1, 0, 1, 2])]
    # settling band and dither marker
    xb0, xb1 = xs[d], xs[d + 15]
    b.append(f'<rect x="{xb0:.1f}" y="{y0}" width="{xb1-xb0:.1f}" height="{y1-y0}" class="band"/>')
    b.append(f'<line x1="{xb0:.1f}" y1="{y0}" x2="{xb0:.1f}" y2="{y1}" class="event"/>')
    b.append(t(xb0 - 5, y0 + 12, "Dither", "lbl", "end"))
    b.append(t(xb1 + 5, y1 - 7, "Settling band", "lbl"))
    b.append(f'<polyline points="{pts(xs, [cy(v) for v in dec])}" class="dec ln"/>')
    b.append(f'<polyline points="{pts(xs, [cy(v) for v in ra])}" class="ra ln"/>')
    # line-end labels
    ye_ra, ye_dec = cy(ra[-1]), cy(dec[-1])
    if abs(ye_ra - ye_dec) < 14:
        mid = (ye_ra + ye_dec) / 2
        ye_ra, ye_dec = (mid - 7, mid + 7) if ye_ra < ye_dec else (mid + 7, mid - 7)
    b.append(f'<line x1="{x1+5}" y1="{ye_ra:.1f}" x2="{x1+15}" y2="{ye_ra:.1f}" class="ra" stroke-width="2.5"/>' + t(x1 + 19, ye_ra + 4, "RA", "lbl"))
    b.append(f'<line x1="{x1+5}" y1="{ye_dec:.1f}" x2="{x1+15}" y2="{ye_dec:.1f}" class="dec" stroke-width="2.5"/>' + t(x1 + 19, ye_dec + 4, "Dec", "lbl"))
    # hover rule + readout
    h = 38
    b.append(f'<line x1="{xs[h]:.1f}" y1="{y0}" x2="{xs[h]:.1f}" y2="{y1}" class="rule"/>')
    b.append(f'<circle cx="{xs[h]:.1f}" cy="{cy(ra[h]):.1f}" r="4" class="ra-fill ring"/>')
    b.append(f'<circle cx="{xs[h]:.1f}" cy="{cy(dec[h]):.1f}" r="4" class="dec-fill ring"/>')
    cx, cyy = xs[h] + 10, y0 + 6
    b.append(f'<rect x="{cx:.1f}" y="{cyy}" width="118" height="50" rx="6" class="card"/>')
    b.append(t(cx + 8, cyy + 15, "0:06:40 · 21:47:52"))
    b.append(f'<line x1="{cx+8:.1f}" y1="{cyy+26}" x2="{cx+20:.1f}" y2="{cyy+26}" class="ra" stroke-width="2.5"/>' + t(cx + 25, cyy + 30, f"RA {ra[h]:+.2f}″", "lbl"))
    b.append(f'<line x1="{cx+8:.1f}" y1="{cyy+40}" x2="{cx+20:.1f}" y2="{cyy+40}" class="dec" stroke-width="2.5"/>' + t(cx + 25, cyy + 44, f"Dec {dec[h]:+.2f}″", "lbl"))
    # time axis: elapsed over clock
    for j, (el, ck) in enumerate([("0:00", "21:41"), ("0:05", "21:46"), ("0:10", "21:51"), ("0:15", "21:56"), ("0:20", "22:01")]):
        x = x0 + (x1 - x0) * j / 4
        b.append(f'<line x1="{x:.1f}" y1="{y1}" x2="{x:.1f}" y2="{y1+4}" class="tick"/>')
        b.append(t(x, y1 + 16, el, "lbl", "middle") + t(x, y1 + 29, ck, "", "middle"))
    b.append(t(x1 + 22, y1 + 16, "elapsed") + t(x1 + 22, y1 + 29, "clock time"))
    return figure("anatomy", 196, "".join(b),
                  "The zero line is the lock position. The pointer's rule and readout name one frame; the time axis gives elapsed time with the clock time under it; a dither shows as a marker with its settling band.",
                  "Guide chart with RA and Dec lines, a hover readout, a dither marker with settling band, and a time axis showing elapsed and clock time")

# ---------------------------------------------------------------- B: zoom + visible-range stats
def fig_zoom():
    rng = random.Random(5)
    n, x0, x1 = 300, 44, 468
    ra = smooth_noise(rng, n, 0.40)
    dec = smooth_noise(rng, n, 0.30)
    for i in range(232, n):
        ra[i] += (i - 232) * 0.085
        dec[i] -= (i - 232) * 0.03
    whole = math.sqrt(rms(ra) ** 2 + rms(dec) ** 2)
    a, z = 70, 190
    vis = math.sqrt(rms(ra[a:z]) ** 2 + rms(dec[a:z]) ** 2)
    b = []
    # top: whole session
    y0, y1, zero, sc = 26, 116, 71, 9
    xs = [x0 + (x1 - x0) * i / (n - 1) for i in range(n)]
    cy = lambda v: max(y0, min(y1, zero - v * sc))
    b.append(t(x0, 16, "Whole session", "lbl"))
    b.append(frame(x0, x1, y0, y1, zero, sc, [-4, 0, 4]))
    b.append(f'<rect x="{xs[a]:.1f}" y="{y0}" width="{xs[z]-xs[a]:.1f}" height="{y1-y0}" class="sel"/>')
    b.append(f'<polyline points="{pts(xs, [cy(v) for v in dec])}" class="dec ln"/>')
    b.append(f'<polyline points="{pts(xs, [cy(v) for v in ra])}" class="ra ln"/>')
    b.append(t((xs[a] + xs[z]) / 2, y0 + 13, "Drag to zoom", "lbl", "middle"))
    b.append(t(xs[262], y1 - 8, "Runaway", "lbl", "middle"))
    # funnel
    y2, y3 = 176, 266
    b.append(f'<line x1="{xs[a]:.1f}" y1="{y1}" x2="{x0}" y2="{y2}" class="funnel"/><line x1="{xs[z]:.1f}" y1="{y1}" x2="{x1}" y2="{y2}" class="funnel"/>')
    # bottom: zoomed
    zero2, sc2 = 221, 30
    m = z - a
    xz = [x0 + (x1 - x0) * i / (m - 1) for i in range(m)]
    cz = lambda v: max(y2, min(y3, zero2 - v * sc2))
    b.append(t((x0 + x1) / 2, y2 - 10, "Zoomed", "lbl", "middle"))
    b.append(frame(x0, x1, y2, y3, zero2, sc2, [-1, 0, 1]))
    b.append(f'<polyline points="{pts(xz, [cz(v) for v in dec[a:z]])}" class="dec ln"/>')
    b.append(f'<polyline points="{pts(xz, [cz(v) for v in ra[a:z]])}" class="ra ln"/>')
    # position bar
    yb = 282
    b.append(f'<rect x="{x0}" y="{yb}" width="{x1-x0}" height="7" rx="3.5" class="track"/>')
    b.append(f'<rect x="{xs[a]:.1f}" y="{yb}" width="{xs[z]-xs[a]:.1f}" height="7" rx="3.5" class="thumb"/>')
    b.append(t(x0, yb + 24, "Position bar: drag it, or scroll over the chart, to move along the session"))
    # stat panels
    px = 492
    for (yy, title, val, frames, tag) in [(26, "Statistics", whole, n, None), (176, "Statistics", vis, m, "Visible range")]:
        b.append(f'<rect x="{px}" y="{yy}" width="{W-px-8}" height="96" rx="8" class="card"/>')
        b.append(t(px + 12, yy + 19, title))
        if tag:
            b.append(f'<rect x="{px+78}" y="{yy+7}" width="88" height="17" rx="8.5" class="pill"/>' + t(px + 122, yy + 19, tag, "lbl", "middle"))
        b.append(t(px + 12, yy + 50, f"{val:.2f}″", "big"))
        b.append(t(px + 12, yy + 70, "Total RMS") + t(px + 12, yy + 84, f"{frames} frames"))
    b.append(legend(px + 2, 150, [("ra", "RA"), ("dec", "Dec")]))
    return figure("zoom", 318, "".join(b),
                  "A runaway at the end of this session dominates the whole-session RMS. Zooming into the steady stretch shows how the mount was guiding before it, and the figures are marked Visible range while they describe only that stretch.",
                  "A whole guiding session with a runaway at the end, and the zoomed steady stretch below it with its own lower RMS and a position bar")

# ---------------------------------------------------------------- C: five patterns (small multiples)
def small(name, build, caption, label, h=132):
    x0, x1, y0, y1, zero, sc = 44, 664, 24, 104, 64, 20
    n = 120
    xs = [x0 + (x1 - x0) * i / (n - 1) for i in range(n)]
    cy = lambda v: max(y0, min(y1, zero - v * sc))
    b = [legend(x0, 15, [("ra", "RA"), ("dec", "Dec")]), frame(x0, x1, y0, y1, zero, sc, [-1, 0, 1])]
    b.append(build(n, xs, cy, x0, x1, y0, y1))
    return figure(name, h, "".join(b), caption, label)


def bars(xs, vals, ybase, cls, step=1, sc=9):
    out = []
    for i in range(0, len(xs), step):
        v = vals[i]
        if abs(v) < 0.05:
            continue
        hh = min(11, abs(v) * sc)
        y = ybase - hh if v > 0 else ybase
        out.append(f'<rect x="{xs[i]-1.3:.1f}" y="{y:.1f}" width="2.6" height="{hh:.1f}" class="{cls}"/>')
    return "".join(out)


def pat_osc():
    def build(n, xs, cy, x0, x1, y0, y1):
        rng = random.Random(2)
        ra = [(0.85 if i % 2 else -0.85) + rng.gauss(0, 0.18) for i in range(n)]
        dec = smooth_noise(rng, n, 0.16)
        corr = [-v for v in ra]
        yb = y1 + 14
        return (f'<polyline points="{pts(xs, [cy(v) for v in dec])}" class="dec ln"/>'
                f'<polyline points="{pts(xs, [cy(v) for v in ra])}" class="ra ln thin"/>'
                f'<line x1="{x0}" y1="{yb}" x2="{x1}" y2="{yb}" class="grid"/>' + bars(xs, corr, yb, "ra-fill bar")
                + t(x1, 15, "RA corrections alternate direction every frame (bottom strip)", "", "end"))
    return small("pat-oscillation", build,
                 "Oscillation: RA crosses zero on nearly every frame and each correction reverses the last. The loop is chasing its own corrections.",
                 "RA trace zig-zagging across zero every frame with corrections alternating direction")


def pat_drift():
    def build(n, xs, cy, x0, x1, y0, y1):
        rng = random.Random(4)
        ra = smooth_noise(rng, n, 0.2)
        dec, v, corr = [], 0.2, []
        for i in range(n):
            v += 0.06
            c = 0.0
            if v > 1.0:
                c = -0.75
                v += c
            dec.append(v + rng.gauss(0, 0.07))
            corr.append(c)
        yb = y1 + 14
        return (f'<polyline points="{pts(xs, [cy(v) for v in ra])}" class="ra ln"/>'
                f'<polyline points="{pts(xs, [cy(v) for v in dec])}" class="dec ln"/>'
                f'<line x1="{x0}" y1="{yb-12}" x2="{x1}" y2="{yb-12}" class="grid"/>' + bars(xs, corr, yb - 12, "dec-fill bar", sc=14)
                + t(x1, 15, "Dec climbs between corrections, and every correction pushes the same way", "", "end"))
    return small("pat-drift", build,
                 "Steady Dec drift: Dec keeps sliding the same way and has to be pushed back in one direction all night. That points at polar alignment before anything else.",
                 "Dec trace repeatedly climbing and being corrected in one direction while RA stays level")


def pat_pe():
    def build(n, xs, cy, x0, x1, y0, y1):
        rng = random.Random(9)
        per = 48
        ra = [1.15 * math.sin(2 * math.pi * i / per) + rng.gauss(0, 0.12) for i in range(n)]
        dec = smooth_noise(rng, n, 0.15)
        xa, xb = xs[12], xs[12 + per]
        yb = y1 + 12
        return (f'<polyline points="{pts(xs, [cy(v) for v in dec])}" class="dec ln"/>'
                f'<polyline points="{pts(xs, [cy(v) for v in ra])}" class="ra ln"/>'
                f'<path d="M{xa:.1f},{yb-5} V{yb} H{xb:.1f} V{yb-5}" class="bracket"/>'
                + t((xa + xb) / 2, yb + 13, "one worm period", "lbl", "middle")
                + t(x1, 15, "RA rises and falls on a fixed interval; Dec does not share it", "", "end"))
    return small("pat-periodic", build,
                 "RA periodic error: a slow wave in RA alone that repeats with the worm gear. Frequency analysis shows it as a spike at that period.",
                 "RA trace as a slow repeating wave with one worm period bracketed, Dec level", h=138)


def pat_settle():
    def build(n, xs, cy, x0, x1, y0, y1):
        rng = random.Random(21)
        ra = smooth_noise(rng, n, 0.2)
        dec = smooth_noise(rng, n, 0.16)
        d, e = 34, 92
        for i in range(d, n):
            k = (i - d)
            ra[i] += 1.2 * math.exp(-k / 5)
            if i < e:
                dec[i] += -1.25 + 0.95 * (k / (e - d)) ** 2 + rng.gauss(0, 0.1)
        return (f'<rect x="{xs[d]:.1f}" y="{y0}" width="{xs[e]-xs[d]:.1f}" height="{y1-y0}" class="band-fail"/>'
                f'<line x1="{xs[d]:.1f}" y1="{y0}" x2="{xs[d]:.1f}" y2="{y1}" class="event"/>'
                f'<polyline points="{pts(xs, [cy(v) for v in ra])}" class="ra ln"/>'
                f'<polyline points="{pts(xs, [cy(v) for v in dec])}" class="dec ln"/>'
                + t(xs[d] - 5, y0 + 12, "Dither", "lbl", "end")
                + t((xs[d] + xs[e]) / 2, y0 + 13, "Settling failed: Dec is slow to come back", "lbl", "middle")
                + t(x1, 15, "RA recovers in a few frames; Dec takes most of the band", "", "end"))
    return small("pat-settling", build,
                 "Settling failure after a dither: RA is back within a few frames, but Dec crawls home. A slow Dec reversal like this is the usual sign of backlash.",
                 "After a dither marker RA recovers quickly while Dec returns slowly through a long failed settling band", h=118)


def pat_lost():
    def build(n, xs, cy, x0, x1, y0, y1):
        rng = random.Random(8)
        ra = smooth_noise(rng, n, 0.22)
        dec = smooth_noise(rng, n, 0.18)
        a, z = 62, 84
        out = [f'<rect x="{xs[a]:.1f}" y="{y0}" width="{xs[z]-xs[a]:.1f}" height="{y1-y0}" class="hatch"/>']
        for s, e in [(0, a), (z, n)]:
            off = 0.0 if s == 0 else 0.55
            out.append(f'<polyline points="{pts(xs[s:e], [cy(v + off) for v in dec[s:e]])}" class="dec ln"/>')
            out.append(f'<polyline points="{pts(xs[s:e], [cy(v - off) for v in ra[s:e]])}" class="ra ln"/>')
        # SNR strip
        ys0, ys1 = y1 + 8, y1 + 30
        snr = []
        for i in range(n):
            if i < 40: v = 1.0
            elif i < a: v = 1.0 - 0.8 * (i - 40) / (a - 40)
            elif i < z: v = 0.12
            else: v = min(1.0, 0.3 + 0.7 * (i - z) / 14)
            snr.append(v + rng.gauss(0, 0.03))
        out.append(f'<polyline points="{pts(xs, [ys1 - v * (ys1 - ys0) for v in snr])}" class="good ln"/>')
        out.append(t(x0 - 6, ys1 - 2, "SNR", "", "end"))
        out.append(t((xs[a] + xs[z]) / 2, y0 + 13, "Star lost", "lbl", "middle"))
        out.append(t(x1, 15, "SNR fades first, then frames are lost and left out of the statistics", "", "end"))
        return "".join(out)
    return small("pat-lost", build,
                 "Star-lost cascade: the SNR sub-chart sinks before the star goes, which is how cloud looks. A loss with no fade beforehand points at something mechanical.",
                 "Guide traces with a gap where the star was lost, and an SNR strip below that fades before the gap", h=150)

# ---------------------------------------------------------------- D: Library trend
def fig_trend():
    x0, x1, y0, y1 = 44, 664, 30, 170
    sc = (y1 - y0) / 2.0
    vals = [1.35, 1.2, 1.5, 1.1, 1.42, 1.28, 1.6, 0.82, 0.66, 0.9, 0.62, 0.58, 0.64, 0.6]
    scale = 1.0
    n = len(vals)
    xs = [x0 + 26 + (x1 - x0 - 52) * i / (n - 1) for i in range(n)]
    ys = [y1 - v * sc for v in vals]
    b = [f'<rect x="{x0}" y="{y0}" width="{x1-x0}" height="{y1-y0}" class="plot"/>']
    for v in (0.5, 1.0, 1.5):
        y = y1 - v * sc
        b.append(f'<line x1="{x0}" y1="{y:.1f}" x2="{x1}" y2="{y:.1f}" class="grid"/>' + t(x0 - 6, y + 4, f"{v:g}″", anchor="end"))
    b.append(t(x0 - 6, y1 + 4, "0", anchor="end"))
    ysc = y1 - scale * sc
    b.append(f'<line x1="{x0}" y1="{ysc:.1f}" x2="{x1}" y2="{ysc:.1f}" class="scale-line"/>')
    b.append(t(x1 - 6, ysc - 6, "Imaging scale 1.00″/px", "lbl", "end"))
    xa = (xs[6] + xs[7]) / 2
    b.append(f'<line x1="{xa:.1f}" y1="{y0}" x2="{xa:.1f}" y2="{y1}" class="note-line"/>')
    b.append(t(xa + 6, y0 + 13, "Your note: “Switched to off-axis guider”", "lbl"))
    b.append(f'<polyline points="{pts(xs, ys)}" class="trend"/>')
    for x, y, v in zip(xs, ys, vals):
        r = v / scale
        cls = "good-fill" if r < 0.7 else ("warn-fill" if r <= 1.0 else "bad-fill")
        b.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="5" class="{cls} ring"/>')
    for j, lab in enumerate(["Oct 3", "Oct 19", "Nov 2", "Nov 21", "Dec 6"]):
        x = xs[[0, 3, 6, 10, 13][j]]
        b.append(t(x, y1 + 16, lab, "", "middle"))
    lx = x0
    for cls, lab in [("good-fill", "Sub-pixel"), ("warn-fill", "At resolution"), ("bad-fill", "Over resolution")]:
        b.append(f'<circle cx="{lx+5}" cy="{y1+38}" r="5" class="{cls}"/>' + t(lx + 15, y1 + 42, lab, "lbl"))
        lx += 34 + 7 * len(lab)
    b.append(t(x1, y1 + 42, "One point per night: night RMS", "", "end"))
    return figure("trend", 222, "".join(b),
                  "Nights above the dashed imaging-scale line guide coarser than the camera resolves. Here they drop below it from the night of the equipment note onward, which is the kind of before-and-after the trend chart is for.",
                  "Trend chart of night RMS across fourteen nights, above the imaging scale line before an equipment note and below it afterwards")

# ---------------------------------------------------------------- E: drift
def fig_drift():
    rng = random.Random(14)
    n, x0, x1, y0, y1, zero, sc = 140, 44, 600, 16, 136, 96, 22
    minutes = 12.0
    slope = 0.26  # arcsec per minute, drawn
    tm = [minutes * i / (n - 1) for i in range(n)]
    dec = [-0.2 + slope * m + v for m, v in zip(tm, smooth_noise(rng, n, 0.3))]
    mt, md = sum(tm) / n, sum(dec) / n
    fit = sum((a - mt) * (b - md) for a, b in zip(tm, dec)) / sum((a - mt) ** 2 for a in tm)
    icpt = md - fit * mt
    xs = [x0 + (x1 - x0) * i / (n - 1) for i in range(n)]
    cy = lambda v: max(y0, min(y1, zero - v * sc))
    b = [frame(x0, x1, y0, y1, zero, sc, [-1, 0, 1, 2, 3])]
    b.append(f'<polyline points="{pts(xs, [cy(v) for v in dec])}" class="dec ln"/>')
    b.append(f'<line x1="{x0}" y1="{cy(icpt):.1f}" x2="{x1}" y2="{cy(icpt + fit*minutes):.1f}" class="fit"/>')
    b.append(f'<line x1="{x1+5}" y1="{cy(dec[-1]):.1f}" x2="{x1+15}" y2="{cy(dec[-1]):.1f}" class="dec" stroke-width="2.5"/>' + t(x1 + 19, cy(dec[-1]) + 4, "Dec", "lbl"))
    b.append(t(x0 + 10, y0 + 16, f"Drift: {fit:+.2f}″ per minute", "lbl"))
    b.append(t(x0 + 10, y0 + 31, "the slope of the straight line fitted through the trace"))
    for j in range(5):
        x = x0 + (x1 - x0) * j / 4
        b.append(t(x, y1 + 15, f"{int(minutes*j/4)} min", "", "middle"))
    return figure("drift", 160, "".join(b),
                  "Drift is the slow trend under the frame-to-frame noise. A steady Dec slope like this one is what the polar-alignment estimate is computed from.",
                  "Dec trace with a straight fitted line through it showing a steady upward drift")

# ---------------------------------------------------------------- F: lost star
def fig_loststar():
    rng = random.Random(31)
    n, x0, x1, y0, y1, zero, sc = 160, 44, 622, 16, 146, 106, 9
    ra = smooth_noise(rng, n, 0.5)
    dec = smooth_noise(rng, n, 0.4)
    a = 108
    for i in range(a, n):
        ra[i] += (i - a) * 0.17
        dec[i] += (i - a) * 0.05
    xs = [x0 + (x1 - x0) * i / (n - 1) for i in range(n)]
    cy = lambda v: max(y0, min(y1, zero - v * sc))
    b = [frame(x0, x1, y0, y1, zero, sc, [-4, 0, 4, 8])]
    b.append(f'<rect x="{xs[a]:.1f}" y="{y0}" width="{x1-xs[a]:.1f}" height="{y1-y0}" class="hatch"/>')
    b.append(f'<polyline points="{pts(xs, [cy(v) for v in dec])}" class="dec ln"/>')
    b.append(f'<polyline points="{pts(xs, [cy(v) for v in ra])}" class="ra ln"/>')
    b.append(f'<line x1="{x1+5}" y1="{cy(ra[-1])+2:.1f}" x2="{x1+15}" y2="{cy(ra[-1])+2:.1f}" class="ra" stroke-width="2.5"/>' + t(x1 + 19, cy(ra[-1]) + 6, "RA", "lbl"))
    b.append(f'<line x1="{x1+5}" y1="{cy(dec[-1]):.1f}" x2="{x1+15}" y2="{cy(dec[-1]):.1f}" class="dec" stroke-width="2.5"/>' + t(x1 + 19, cy(dec[-1]) + 4, "Dec", "lbl"))
    b.append(t(x0 + 10, y0 + 16, "Ordinary guiding", "lbl"))
    b.append(t(xs[a] + 8, y1 - 22, "Star moving steadily away, never returning", "lbl"))
    b.append(t(xs[a] + 8, y1 - 8, "Left out of the other observations"))
    return figure("loststar", 160, "".join(b),
                  "When the star runs away at the end of a session, Ephemeris reports it once as “Guiding lost the star” and keeps that stretch from coloring its reading of the rest.",
                  "Guide traces steady for most of a session, then moving steadily away from the lock position in a marked final stretch")

# ---------------------------------------------------------------- G: MCP connection diagram
def fig_mcp():
    def box(x, y, w, h, title, sub=None, cls="node"):
        s = f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="9" class="{cls}"/>'
        if sub:
            s += t(x + w / 2, y + h / 2 - 2, title, "lbl", "middle") + t(x + w / 2, y + h / 2 + 13, sub, "", "middle")
        else:
            s += t(x + w / 2, y + h / 2 + 4, title, "lbl", "middle")
        return s

    def arrow(x1, y1, x2, y2):
        return f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" class="arrow" marker-end="url(#ah)"/>'

    b = ['<defs><marker id="ah" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,1 L9,5 L0,9 Z" class="ahead"/></marker></defs>']
    b.append(box(16, 18, 150, 40, "Claude Code"))
    b.append(box(16, 72, 150, 40, "Codex"))
    b.append(box(16, 158, 150, 40, "Claude Desktop"))
    b.append(box(264, 30, 180, 70, "Ephemeris, open", "server at a local address", "node strong"))
    b.append(box(264, 152, 180, 52, "Bundled helper", "launched by Claude Desktop"))
    b.append(box(540, 84, 124, 62, "Log Library", "read-only", "node strong"))
    b.append(arrow(166, 38, 262, 56) + arrow(166, 92, 262, 74))
    b.append(arrow(166, 178, 262, 178))
    b.append(arrow(444, 65, 538, 102) + arrow(444, 178, 538, 130))
    b.append(t(214, 132, "one shared connection,", "", "middle") + t(214, 145, "with an access token", "", "middle"))
    b.append(t(492, 60, "live library", "", "middle") + t(497, 176, "library file", "", "middle"))
    body = "".join(b)
    return (f'<!-- fig:mcp -->\n<figure class="fig">\n<svg viewBox="0 0 {W} 216" role="img" aria-label="Claude Code and Codex connect to the server inside Ephemeris, Claude Desktop launches a bundled helper, and both routes read the Log Library without writing to it">\n{body}\n</svg>\n'
            '<figcaption>Claude Code and Codex share the server inside Ephemeris, so Ephemeris has to be open. Claude Desktop launches the bundled helper, which works with Ephemeris closed. Either way the library is only read.</figcaption>\n</figure>\n<!-- /fig:mcp -->')


FIGS = {
    "anatomy": fig_anatomy(), "zoom": fig_zoom(), "pat-oscillation": pat_osc(), "pat-drift": pat_drift(),
    "pat-periodic": pat_pe(), "pat-settling": pat_settle(), "pat-lost": pat_lost(), "trend": fig_trend(),
    "drift": fig_drift(), "loststar": fig_loststar(), "mcp": fig_mcp(),
}

# page -> [(figure name, anchor regex the figure is inserted AFTER (end of that paragraph/element))]
PLACE = {
    "reading-the-chart.html": [("anatomy", r'<p class="lede">.*?</p>')],
    "zoom-and-exclusions.html": [("zoom", r'<h2>What zoom affects</h2>\s*<p>.*?</p>')],
    "common-patterns.html": [
        ("pat-oscillation", r'<h2>Oscillation.*?</h2>\s*<p>.*?</p>'),
        ("pat-drift", r'<h2>Steady Dec drift</h2>\s*<p>.*?</p>'),
        ("pat-periodic", r'<h2>RA periodic error</h2>\s*<p>.*?</p>'),
        ("pat-settling", r'<h2>Settling failures after dither</h2>\s*<p>.*?</p>'),
        ("pat-lost", r'<h2>Star-lost cascades</h2>\s*<p>.*?</p>'),
    ],
    "log-library.html": [("trend", r'<h2>Trend chart</h2>\s*<p>.*?</p>')],
    "statistics.html": [("drift", r'<h2>Drift RA, Drift Dec</h2>\s*<p>.*?</p>')],
    "observations.html": [("loststar", r'<h2>When guiding lost the star</h2>\s*<p>.*?</p>')],
    "mcp-claude.html": [("mcp", r'<h2>One connection, shared</h2>\s*<p>.*?</p>')],
}

for page, items in PLACE.items():
    path = f"{ROOT}/pgs/{page}"
    s = open(path).read()
    for name, anchor in items:
        block = FIGS[name]
        marker = re.compile(rf'<!-- fig:{re.escape(name)} -->.*?<!-- /fig:{re.escape(name)} -->', re.S)
        if marker.search(s):
            s = marker.sub(lambda m: block, s)
        else:
            m = re.search(anchor, s, re.S)
            assert m, (page, name)
            s = s[:m.end()] + "\n" + block + s[m.end():]
    open(path, "w").write(s)
    print("updated", page)
