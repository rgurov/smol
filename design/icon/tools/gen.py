"""Generate Smol icon SVGs. Run: python3 -I gen.py <outdir>"""
import sys, os

def squircle(x, y, w, h, r):
    # Apple continuous-corner rounded rect (UIBezierPath reverse-engineered coefficients).
    a, b, c = 1.52866483, 1.08849323, 0.86840689
    p1, p2 = (0.66993427, 0.06549600), (0.63149399, 0.07491100)
    q1, q2 = (0.37282392, 0.16905899), (0.16906013, 0.37282401)
    X, Y = x + w, y + h
    f = lambda v: f"{v:.2f}"
    def corner(cx, cy, sx, sy, swap):
        # returns segments for a corner at (cx,cy); sx,sy point inward; swap flips traversal order
        def P(u, v):  # u along the incoming edge distance, v perpendicular
            return (cx + sx * u * r, cy + sy * v * r) if not swap else (cx + sx * v * r, cy + sy * u * r)
        segs = [
            ("C", P(b, 0), P(c, 0), P(*p1)),
            ("L", P(*p2)),
            ("C", P(*q1), P(*q2), P(p2[1], p2[0])),
            ("L", P(p1[1], p1[0])),
            ("C", P(0, c), P(0, b), P(0, a)),
        ]
        return segs
    d = [f"M{f(x + a*r)},{f(y)}", f"L{f(X - a*r)},{f(y)}"]
    order = [((X, y), -1, 1, False, (X, Y - a*r)),
             ((X, Y), -1, -1, True, (x + a*r, Y)),
             ((x, Y), 1, -1, False, (x, y + a*r)),
             ((x, y), 1, 1, True, None)]
    for (cx, cy), sx, sy, swap, nxt in order:
        for s in corner(cx, cy, sx, sy, swap):
            d.append(s[0] + " ".join(f"{f(px)},{f(py)}" for px, py in s[1:]))
        if nxt:
            d.append(f"L{f(nxt[0])},{f(nxt[1])}")
    return " ".join(d) + " Z"

TOP, BOTTOM = "#FF9A3C", "#F2561D"   # warm orange, subtle top-to-bottom gradient
INK = "#E9501B"                        # mountain/sun on the white frame

def icon(small=False):
    body = squircle(100, 100, 824, 824, 185.4)
    # media frame: 4:3 landscape tile in the center
    if not small:
        fw, fh, fr, sw, head, gap, length = 300, 236, 44, 52, 92, 46, 150
    else:  # 16/32 px: bigger tile, stemless bold chevrons
        fw, fh, fr, sw, head, gap, length = 340, 260, 56, 112, 112, 60, 0
    fx, fy = 512 - fw/2, 512 - fh/2
    arrows = []
    for sx, sy in [(-1, -1), (1, -1), (-1, 1), (1, 1)]:
        cx, cy = 512 + sx*fw/2, 512 + sy*fh/2
        tx, ty = cx + sx*gap, cy + sy*gap          # tip, pointing inward
        bx, by = tx + sx*length, ty + sy*length    # tail
        stem = f"M{bx:.1f},{by:.1f} L{tx:.1f},{ty:.1f} " if length else ""
        arrows.append(f'<path d="{stem}M{tx + sx*head:.1f},{ty:.1f} L{tx:.1f},{ty:.1f} L{tx:.1f},{ty + sy*head:.1f}"/>')
    detail = "" if small else f'''
    <circle cx="{fx+fw-78}" cy="{fy+70}" r="26" fill="{INK}"/>
    <path d="M{fx+34},{fy+fh-34} L{fx+112},{fy+112} L{fx+166},{fy+178} L{fx+196},{fy+146} L{fx+fw-34},{fy+fh-34} Z" fill="{INK}" stroke="{INK}" stroke-width="10" stroke-linejoin="round"/>'''
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <defs>
    <linearGradient id="bg" x1="0" y1="100" x2="0" y2="924" gradientUnits="userSpaceOnUse">
      <stop offset="0" stop-color="{TOP}"/>
      <stop offset="1" stop-color="{BOTTOM}"/>
    </linearGradient>
    <filter id="drop" x="-10%" y="-10%" width="120%" height="125%">
      <feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity="0.30"/>
    </filter>
    <filter id="lift" x="-20%" y="-20%" width="140%" height="140%">
      <feDropShadow dx="0" dy="6" stdDeviation="8" flood-color="#8A2A00" flood-opacity="0.22"/>
    </filter>
  </defs>
  <path d="{body}" fill="url(#bg)" filter="url(#drop)"/>
  <g filter="url(#lift)">
    <g fill="none" stroke="#FFFFFF" stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round">
      {"".join(arrows)}
    </g>
    <rect x="{fx}" y="{fy}" width="{fw}" height="{fh}" rx="{fr}" fill="#FFFFFF"/>{detail}
  </g>
</svg>
'''

def glyph():
    # 18 pt template glyph on a 24-unit grid: landscape frame + four inward corner arrows.
    fw, fh = 8, 6
    fx, fy = 12 - fw/2, 12 - fh/2
    out = []
    for sx, sy in [(-1, -1), (1, -1), (-1, 1), (1, 1)]:
        tx, ty = 12 + sx*(fw/2 + 1.6), 12 + sy*(fh/2 + 1.6)
        bx, by = tx + sx*4, ty + sy*4
        h = 3.2
        out.append(f'<path d="M{bx:.2f},{by:.2f} L{tx:.2f},{ty:.2f} M{tx + sx*h:.2f},{ty:.2f} L{tx:.2f},{ty:.2f} L{tx:.2f},{ty + sy*h:.2f}"/>')
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 24 24">
  <g fill="none" stroke="#000000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
    {"".join(out)}
  </g>
  <rect x="{fx}" y="{fy}" width="{fw}" height="{fh}" rx="1.6" fill="#000000"/>
</svg>
'''

out = sys.argv[1]
open(os.path.join(out, "icon.svg"), "w").write(icon())
open(os.path.join(out, "icon-small.svg"), "w").write(icon(small=True))
open(os.path.join(out, "glyph.svg"), "w").write(glyph())
