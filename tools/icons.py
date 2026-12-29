#!/usr/bin/env python3
"""Generates src/gfx/icondata.s: icon drawing programs on a 128x128 grid (16 px = 128 units), and
the explorer's tables of file icon names and file types; the icon numbers of the SVG icons go into
src/flint.inc. Ops: W w | M x y | L x y | O cx cy r (ring) | D cx cy r (disc) | P n x y ... (filled
polygon) | F n x y ... preserves SVG contour winding, including holes."""
import json, math, os

def arc(cx, cy, r, a0, a1, n):
    return [(round(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n))),
             round(cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n)))) for i in range(n + 1)]

def line(pts):
    return [('M',) + pts[0]] + [('L',) + p for p in pts[1:]]

box = [(12, 20), (116, 20), (116, 108), (12, 108), (12, 20)]
ICONS = [
    ('CHEV_R',   [('W', 12), ('M', 48, 30), ('L', 82, 64), ('L', 48, 98)]),
    ('CHEV_D',   [('W', 12), ('M', 30, 48), ('L', 64, 82), ('L', 98, 48)]),
    ('FOLDER',   [('W', 10)] + line([(14, 30), (50, 30), (62, 42), (114, 42), (114, 100), (14, 100), (14, 30)])),
    ('FILE',     [('W', 10)] + line([(28, 12), (74, 12), (100, 38), (100, 116), (28, 116), (28, 12)])
                 + line([(74, 12), (74, 38), (100, 38)])),
    ('CLOSE',    [('W', 12), ('M', 38, 38), ('L', 90, 90), ('M', 90, 38), ('L', 38, 90)]),
    ('SIDEBAR',  [('W', 10)] + line(box) + [('M', 48, 20), ('L', 48, 108)]),
    ('PANEL_R',  [('W', 10)] + line(box) + [('M', 80, 20), ('L', 80, 108)]),
    ('SLIDERS',  [('W', 10), ('M', 14, 34), ('L', 114, 34), ('M', 14, 64), ('L', 114, 64), ('M', 14, 94), ('L', 114, 94),
                  ('D', 42, 34, 13), ('D', 86, 64, 13), ('D', 56, 94, 13)]),
    ('SEARCH',   [('W', 11), ('O', 54, 54, 32), ('M', 78, 78), ('L', 110, 110)]),
    ('SPARK',    [('P', 8, 64, 8, 74, 54, 120, 64, 74, 74, 64, 120, 54, 74, 8, 64, 54, 54)]),
    ('MIN',      [('W', 8), ('M', 40, 64), ('L', 88, 64)]),
    ('MAX',      [('W', 8)] + line([(40, 40), (88, 40), (88, 88), (40, 88), (40, 40)])),
    ('RESTORE',  [('W', 8)] + line([(40, 54), (74, 54), (74, 88), (40, 88), (40, 54)])
                 + line([(54, 54), (54, 40), (88, 40), (88, 74), (74, 74)])),
    ('WCLOSE',   [('W', 8), ('M', 42, 42), ('L', 86, 86), ('M', 86, 42), ('L', 42, 86)]),
    ('DOT',      [('D', 64, 64, 30)]),
    ('PLUS',     [('W', 12), ('M', 64, 22), ('L', 64, 106), ('M', 22, 64), ('L', 106, 64)]),
    ('CHECK',    [('W', 13), ('M', 26, 66), ('L', 54, 94), ('L', 104, 36)]),
    ('TERMINAL', [('W', 11), ('M', 22, 38), ('L', 56, 64), ('L', 22, 90), ('M', 64, 94), ('L', 106, 94)]),
    ('BACK',     [('W', 11), ('M', 106, 64), ('L', 26, 64), ('M', 60, 30), ('L', 26, 64), ('L', 60, 98)]),
    ('USER',     [('W', 10), ('O', 64, 42, 22)] + line(arc(64, 122, 46, -160, -20, 10))),
    ('ARROW_DN', [('W', 11), ('M', 64, 18), ('L', 64, 106), ('M', 30, 72), ('L', 64, 106), ('L', 98, 72)]),
    ('REFRESH',  [('W', 11)] + line(arc(64, 64, 40, -60, 230, 16)) + [('P', 3, 94, 10, 98, 46, 62, 40)]),
    ('CHEV_UP',  [('W', 12), ('M', 30, 80), ('L', 64, 46), ('L', 98, 80)]),
    ('CHEV_DN2', [('W', 12), ('M', 30, 48), ('L', 64, 82), ('L', 98, 48)]),
    ('CASE',     [('D', 64, 64, 20)]),
    ('WORD',     [('D', 64, 64, 20)]),
    ('RUNE',     [('W', 11), ('M', 48, 30), ('L', 48, 98), ('M', 48, 30), ('L', 76, 48), ('L', 48, 66), ('L', 80, 98)]),
    ('BRANCH',   [('W', 10), ('O', 40, 26, 13), ('O', 40, 102, 13), ('O', 90, 42, 13), ('M', 40, 39), ('L', 40, 89)]
                 + line([(90, 55), (90, 64), (84, 74), (70, 80), (52, 84), (42, 89)])),
    ('ARROW_UP', [('W', 11), ('M', 64, 110), ('L', 64, 22), ('M', 30, 56), ('L', 64, 22), ('L', 98, 56)]),
    ('MINUS',    [('W', 12), ('M', 22, 64), ('L', 106, 64)]),
    # undo-2: a hook back to the left, its arrowhead open
    ('DISCARD',  [('W', 11)] + line([(48, 78), (20, 50), (48, 22)]) + line([(20, 50), (78, 50)] + arc(78, 79, 29, -90, 90, 12) + [(56, 108)])),
    # FILE and FOLDER with a plus at the lower right, their outlines open around it
    ('FILE_PLUS', [('W', 10)] + line([(86, 62), (86, 36), (62, 12), (20, 12), (20, 116), (62, 116)])
                  + line([(62, 12), (62, 36), (86, 36)]) + [('M', 96, 74), ('L', 96, 118), ('M', 74, 96), ('L', 118, 96)]),
    ('FOLDER_PLUS', [('W', 10)] + line([(114, 64), (114, 42), (62, 42), (50, 30), (12, 30), (12, 100), (64, 100)])
                    + [('M', 96, 76), ('L', 96, 118), ('M', 74, 97), ('L', 118, 97)]),
]

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
inc = os.path.join(root, 'src/flint.inc')
with open(os.path.join(root, 'assets/icons/providers/contours.json')) as source:
    providers = json.load(source)
    # the first providers keep their places; later ones are appended at the end (icon numbers stay)
    for name in ('CLAUDE', 'OPENAI', 'GROK'):
        contours = providers[name]
        ICONS.append((name, [('F', len(points), *[v for point in points for v in point])
                            for points in contours]))
# explorer file icons (assets/icons/files, flattened by tools/file-icons.py): F_ and the file's name
FILE_ICONS = {}
with open(os.path.join(root, 'assets/icons/files/contours.json')) as source:
    for name, contours in json.load(source).items():
        FILE_ICONS[name] = len(ICONS)
        ICONS.append(('F_' + name.upper().replace('-', '_'), [('F', len(points), *[v for point in points for v in point])
                                                              for points in contours]))
# Keep the existing embedded icon numbers stable when adding a provider.
ICONS.append(('OPENCODE', [('F', len(points), *[v for point in points for v in point])
                          for points in providers['OPENCODE']]))
# drawn icons added later go last too: a pinned tab's pin, its head, flared foot and needle
ICONS.append(('PIN', [('W', 10)] + line([(40, 14), (88, 14)])
                     + line([(50, 14), (50, 54), (30, 76), (30, 84), (98, 84), (98, 76), (78, 54), (78, 14)])
                     + [('M', 64, 84), ('L', 64, 118)]))
# the extensions button: a puzzle piece (a square with a knob on top and one on the right), and a
# "more" button of three dots
ICONS.append(('PUZZLE', [('W', 10)] + line([(22, 38), (46, 38), (46, 30)] + arc(58, 30, 12, 180, 360, 8)
                                           + [(70, 38), (90, 38), (90, 60), (98, 60)] + arc(98, 72, 12, 270, 450, 8)
                                           + [(90, 84), (90, 108), (22, 108), (22, 38)])))
ICONS.append(('MORE', [('D', 64, 28, 10), ('D', 64, 64, 10), ('D', 64, 100, 10)]))
# icons extensions name in status items, menus and buttons ($(play), contributions-commands design)
ICONS.append(('PLAY', [('P', 3, 40, 22, 106, 64, 40, 106)]))
ICONS.append(('STOP', [('P', 4, 32, 32, 96, 32, 96, 96, 32, 96)]))
ICONS.append(('DEBUG', [('W', 10)] + line([(30, 22), (98, 64), (30, 106), (30, 22)]) + [('D', 96, 100, 14)]))
ICONS.append(('BUG', [('W', 10), ('O', 64, 74, 26), ('D', 64, 36, 13), ('M', 64, 50), ('L', 64, 100),
                      ('M', 38, 62), ('L', 18, 54), ('M', 38, 82), ('L', 16, 84), ('M', 42, 96), ('L', 24, 112),
                      ('M', 90, 62), ('L', 110, 54), ('M', 90, 82), ('L', 112, 84), ('M', 86, 96), ('L', 104, 112)]))
ICONS.append(('WARNING', [('W', 10)] + line([(64, 14), (116, 108), (12, 108), (64, 14)])
                         + [('M', 64, 46), ('L', 64, 76), ('D', 64, 92, 7)]))
ICONS.append(('ERROR', [('W', 10), ('O', 64, 64, 46), ('M', 46, 46), ('L', 82, 82), ('M', 82, 46), ('L', 46, 82)]))
ICONS.append(('INFO', [('W', 10), ('O', 64, 64, 46), ('D', 64, 40, 7), ('M', 64, 58), ('L', 64, 92)]))
ICONS.append(('BELL', [('W', 10)] + line([(28, 92)] + arc(64, 56, 36, 180, 360, 12) + [(100, 92)])
                      + [('M', 18, 94), ('L', 110, 94), ('D', 64, 110, 9), ('M', 64, 14), ('L', 64, 22)]))
ICONS.append(('GEAR', [('W', 10), ('O', 64, 64, 32), ('O', 64, 64, 11)]
                      + [op for k in range(8) for op in (
                          ('M', round(64 + 34 * math.cos(math.radians(45 * k))), round(64 + 34 * math.sin(math.radians(45 * k)))),
                          ('L', round(64 + 52 * math.cos(math.radians(45 * k))), round(64 + 52 * math.sin(math.radians(45 * k)))))]))
ICONS.append(('EDIT', [('W', 10)] + line([(22, 106), (30, 80), (88, 22), (106, 40), (48, 98), (22, 106)])
                      + [('M', 76, 34), ('L', 94, 52)]))
ICONS.append(('TRASH', [('W', 10), ('M', 18, 32), ('L', 110, 32)] + line([(48, 32), (52, 16), (76, 16), (80, 32)])
                       + line([(30, 32), (38, 112), (90, 112), (98, 32)])
                       + [('M', 54, 52), ('L', 56, 92), ('M', 74, 52), ('L', 72, 92)]))
# an eye as Tabler draws it: a lens of four curves with pointed corners and the iris a ring, not a
# filled pupil (24-unit grid: the lens M21 12 c-2.4 4 -5.4 6 -9 6 c-3.6 0 -6.6 -2 -9 -6 c2.4 -4 5.4 -6 9 -6
# c3.6 0 6.6 2 9 6, the iris a circle of radius 2 at 12 12 made a little larger to read at 16 px)
def _eye():
    def cubic(p0, c1, c2, p1, n=8):
        out = []
        for i in range(1, n + 1):
            t = i / n
            u = 1 - t
            out.append(tuple(round((u*u*u*p0[k] + 3*u*u*t*c1[k] + 3*u*t*t*c2[k] + t*t*t*p1[k]) * 128 / 24) for k in (0, 1)))
        return out
    pts = [(112, 64)]
    cur = (21, 12)
    for d1, d2, d in (((-2.4, 4), (-5.4, 6), (-9, 6)), ((-3.6, 0), (-6.6, -2), (-9, -6)),
                      ((2.4, -4), (5.4, -6), (9, -6)), ((3.6, 0), (6.6, 2), (9, 6))):
        end = (cur[0] + d[0], cur[1] + d[1])
        pts += cubic(cur, (cur[0] + d1[0], cur[1] + d1[1]), (cur[0] + d2[0], cur[1] + d2[1]), end)
        cur = end
    return [('W', 10)] + line(pts) + [('O', 64, 64, 13)]
ICONS.append(('EYE', _eye()))
ICONS.append(('LOCK', [('W', 10)] + line([(40, 58), (40, 40)] + arc(64, 40, 24, 180, 360, 10) + [(88, 58)])
                      + line([(24, 58), (104, 58), (104, 114), (24, 114), (24, 58)]) + [('D', 64, 86, 9)]))
ICONS.append(('COPY', [('W', 10)] + line([(44, 44), (110, 44), (110, 112), (44, 112), (44, 44)])
                      + line([(84, 44), (84, 18), (18, 18), (18, 86), (44, 86)])))
ICONS.append(('FILTER', [('W', 10)] + line([(14, 20), (114, 20), (76, 66), (76, 108), (52, 96), (52, 66), (14, 20)])))
ICONS.append(('LIST', [('W', 10), ('D', 22, 32, 8), ('D', 22, 64, 8), ('D', 22, 96, 8),
                       ('M', 44, 32), ('L', 112, 32), ('M', 44, 64), ('L', 112, 64), ('M', 44, 96), ('L', 112, 96)]))
ICONS.append(('BEAKER', [('W', 10)] + line([(48, 14), (48, 52), (16, 110), (112, 110), (80, 52), (80, 14)])
                        + [('M', 40, 14), ('L', 88, 14), ('M', 30, 84), ('L', 98, 84)]))
ICONS.append(('CLOUD', [('W', 10)] + line([(36, 98)] + arc(36, 78, 20, 90, 270, 6) + arc(60, 50, 26, 200, 340, 8)
                                          + arc(92, 70, 22, 270, 450, 8) + [(36, 98)])))
# testing's states: a ring (queued, running) and a slashed circle (skipped)
ICONS.append(('RING', [('W', 12), ('O', 64, 64, 34)]))
ICONS.append(('SLASH', [('W', 11), ('O', 64, 64, 38), ('M', 37, 91), ('L', 91, 37)]))
# the debugger's toolbar (debugview.s; PLAY and STOP above serve as Continue and Stop): pause, step
# over, into and out
ICONS.append(('DBG_PAUSE', [('P', 4, 32, 24, 54, 24, 54, 104, 32, 104), ('P', 4, 74, 24, 96, 24, 96, 104, 74, 104)]))
ICONS.append(('DBG_OVER', [('W', 11)] + line(arc(64, 72, 40, 180, 340, 12)) + [('P', 3, 86, 60, 118, 56, 108, 86),
                                                                              ('D', 64, 104, 11)]))
ICONS.append(('DBG_INTO', [('W', 11), ('M', 64, 12), ('L', 64, 62), ('P', 3, 42, 48, 86, 48, 64, 78),
                           ('D', 64, 104, 11)]))
ICONS.append(('DBG_OUT', [('W', 11), ('M', 64, 84), ('L', 64, 34), ('P', 3, 42, 48, 86, 48, 64, 18),
                          ('D', 64, 108, 11)]))
# the agents panel's spinner (agentspin.s): six frames of "·", "✢", "*", "✶", "✻", "✽" as vectors (the glyphs
# are not in every interface font), each a little larger than the one before
def spokes(n, r0, r1, a0=-90):
    out = []
    for k in range(n):
        a = math.radians(a0 + 360 * k / n)
        out += [('M', round(64 + r0 * math.cos(a)), round(64 + r0 * math.sin(a))),
                ('L', round(64 + r1 * math.cos(a)), round(64 + r1 * math.sin(a)))]
    return out

def star(n, r0, r1):
    pts = []
    for k in range(2 * n):
        a = math.radians(-90 + 180 * k / n)
        r = r1 if k % 2 == 0 else r0
        pts += [round(64 + r * math.cos(a)), round(64 + r * math.sin(a))]
    return [('P', 2 * n) + tuple(pts)]

ICONS.append(('SPIN0', [('D', 64, 64, 12)]))
ICONS.append(('SPIN1', [('W', 14)] + spokes(4, 6, 40) + [('D', 64, 64, 10)]))
ICONS.append(('SPIN2', [('W', 13)] + spokes(6, 0, 40)))
ICONS.append(('SPIN3', star(6, 22, 50)))
ICONS.append(('SPIN4', [('W', 16)] + spokes(8, 12, 50) + [('D', 64, 64, 14)]))
ICONS.append(('SPIN5', [('W', 22)] + spokes(8, 14, 52) + [('D', 64, 64, 20)]))
# the debugger (debugview.s: the run widget, the Debug tab, the Breakpoints dialog): the Sublime
# Debugger's own icons, Lucide and Tabler line icons (ISC and MIT licences) on a 24-unit grid with a
# stroke of 2, converted to this grid; Run to Cursor and Mute Breakpoints, which it has none of, are
# drawn the same way
ICONS.append(('DBG_RESUME', [('W', 11), ('M', 27, 21), ('L', 80, 64), ('L', 27, 107), ('L', 27, 21), ('M', 101, 27), ('L', 101, 101)]))
ICONS.append(('DBG_PAUSE2', [('W', 11), ('M', 48, 21), ('L', 50, 22), ('L', 52, 23), ('L', 53, 25), ('L', 53, 27), ('L', 53, 101), ('L', 53, 103), ('L', 52, 105), ('L', 50, 106), ('L', 48, 107), ('L', 37, 107), ('L', 35, 106), ('L', 34, 105), ('L', 32, 103), ('L', 32, 101), ('L', 32, 27), ('L', 32, 25), ('L', 34, 23), ('L', 35, 22), ('L', 37, 21), ('L', 48, 21), ('M', 91, 21), ('L', 93, 22), ('L', 94, 23), ('L', 96, 25), ('L', 96, 27), ('L', 96, 101), ('L', 96, 103), ('L', 94, 105), ('L', 93, 106), ('L', 91, 107), ('L', 80, 107), ('L', 78, 106), ('L', 76, 105), ('L', 75, 103), ('L', 75, 101), ('L', 75, 27), ('L', 75, 25), ('L', 76, 23), ('L', 78, 22), ('L', 80, 21), ('L', 91, 21)]))
ICONS.append(('DBG_STOP2', [('W', 11), ('M', 93, 24), ('L', 97, 25), ('L', 101, 27), ('L', 103, 31), ('L', 104, 35), ('L', 104, 93), ('L', 103, 97), ('L', 101, 101), ('L', 97, 103), ('L', 93, 104), ('L', 35, 104), ('L', 31, 103), ('L', 27, 101), ('L', 25, 97), ('L', 24, 93), ('L', 24, 35), ('L', 25, 31), ('L', 27, 27), ('L', 31, 25), ('L', 35, 24), ('L', 93, 24)]))
ICONS.append(('DBG_RERUN', [('W', 11), ('M', 107, 59), ('L', 102, 43), ('L', 91, 31), ('L', 77, 24), ('L', 61, 21), ('L', 46, 25), ('L', 33, 35), ('L', 24, 48), ('M', 21, 27), ('L', 21, 48), ('L', 43, 48), ('M', 21, 69), ('L', 26, 85), ('L', 37, 97), ('L', 51, 104), ('L', 67, 107), ('L', 82, 103), ('L', 95, 93), ('L', 104, 80), ('M', 107, 101), ('L', 107, 80), ('L', 85, 80)]))
ICONS.append(('DBG_STEP_OVER', [('W', 11), ('M', 48, 96), ('L', 80, 64), ('L', 48, 32)]))
ICONS.append(('DBG_STEP_INTO', [('W', 11), ('M', 32, 48), ('L', 64, 80), ('L', 96, 48)]))
ICONS.append(('DBG_STEP_OUT', [('W', 11), ('M', 32, 80), ('L', 64, 48), ('L', 96, 80)]))
ICONS.append(('DBG_RUN_CURSOR', [('W', 11), ('M', 21, 64), ('L', 77, 64), ('M', 59, 46), ('L', 77, 64), ('L', 59, 82), ('M', 101, 32), ('L', 101, 96)]))
ICONS.append(('DBG_BPS', [('W', 11), ('O', 64, 64, 48), ('D', 64, 64, 21)]))
ICONS.append(('DBG_MUTE', [('W', 11), ('O', 64, 64, 48), ('M', 30, 98), ('L', 98, 30)]))
ICONS.append(('RUN_OUTLINE', [('W', 11), ('M', 37, 21), ('L', 101, 64), ('L', 37, 107), ('L', 37, 21)]))
ICONS.append(('DBG_BUG', [('W', 11), ('M', 48, 48), ('L', 48, 43), ('L', 49, 37), ('L', 53, 31), ('L', 58, 28), ('L', 64, 27), ('L', 70, 28), ('L', 75, 31), ('L', 79, 37), ('L', 80, 43), ('L', 80, 48), ('M', 43, 48), ('L', 85, 48), ('L', 89, 56), ('L', 91, 64), ('L', 91, 80), ('L', 89, 90), ('L', 83, 99), ('L', 74, 105), ('L', 64, 107), ('L', 54, 105), ('L', 45, 99), ('L', 39, 90), ('L', 37, 80), ('L', 37, 64), ('L', 39, 56), ('L', 43, 48), ('M', 16, 69), ('L', 37, 69), ('M', 91, 69), ('L', 112, 69), ('M', 64, 107), ('L', 64, 75), ('M', 21, 101), ('L', 39, 91), ('M', 107, 101), ('L', 89, 91), ('M', 21, 37), ('L', 41, 50), ('M', 107, 37), ('L', 87, 50)]))
# a session getting ready (the run widget, the status bar): three quarters of a ring, sixteen steps
# round (the first eight are numbered as before; the eight between them come after the icons above)
for k in range(8):
    ICONS.append(('SPINA%d' % k, [('W', 12)] + line(arc(64, 64, 40, 45 * k - 90, 45 * k + 180, 18))))
for k in range(8):
    ICONS.append(('SPINA%d' % (k + 8), [('W', 12)] + line(arc(64, 64, 40, 45 * k - 90 + 22.5, 45 * k + 180 + 22.5, 18))))
# the Debug Console's Clear: the Sublime Debugger's bin (Tabler, MIT), converted as the icons above
ICONS.append(('DBG_TRASH', [('W', 11), ('M', 21, 37), ('L', 107, 37), ('M', 53, 59), ('L', 53, 91), ('M', 75, 59), ('L', 75, 91), ('M', 27, 37), ('L', 32, 101), ('L', 33, 105), ('L', 35, 109), ('L', 39, 111), ('L', 43, 112), ('L', 85, 112), ('L', 89, 111), ('L', 93, 109), ('L', 95, 105), ('L', 96, 101), ('L', 101, 37), ('M', 48, 37), ('L', 48, 21), ('L', 48, 19), ('L', 50, 18), ('L', 51, 16), ('L', 53, 16), ('L', 75, 16), ('L', 77, 16), ('L', 78, 18), ('L', 80, 19), ('L', 80, 21), ('L', 80, 37)]))
# the bottom panel at full width (Lucide move-horizontal): a line with an arrowhead at each end
ICONS.append(('PANEL_WIDE', [('W', 11), ('M', 11, 64), ('L', 117, 64), ('M', 96, 43), ('L', 117, 64), ('L', 96, 85), ('M', 32, 43), ('L', 11, 64), ('L', 32, 85)]))
# the Run/Debug Configurations toolbar: copy (a sheet on another, both rounded)
ICONS.append(('CFG_COPY', [('W', 9), ('M', 95, 43), ('L', 99, 44), ('L', 103, 46), ('L', 106, 50), ('L', 107, 54), ('L', 107, 95), ('L', 106, 99), ('L', 103, 103), ('L', 99, 106), ('L', 95, 107), ('L', 54, 107), ('L', 50, 106), ('L', 46, 103), ('L', 44, 99), ('L', 43, 95), ('L', 43, 54), ('L', 44, 50), ('L', 46, 46), ('L', 50, 44), ('L', 54, 43), ('L', 95, 43), ('M', 85, 43), ('L', 85, 33), ('L', 84, 29), ('L', 82, 25), ('L', 78, 22), ('L', 74, 21), ('L', 33, 21), ('L', 29, 22), ('L', 25, 25), ('L', 22, 29), ('L', 21, 33), ('L', 21, 74), ('L', 22, 78), ('L', 25, 82), ('L', 29, 84), ('L', 33, 85), ('L', 43, 85)]))
# an attach configuration (a plug)
ICONS.append(('CFG_ATTACH', [('W', 9), ('M', 48, 13), ('L', 48, 43), ('M', 80, 13), ('L', 80, 43), ('M', 32, 43), ('L', 96, 43), ('L', 96, 64), ('L', 92, 80), ('L', 80, 92), ('L', 64, 96), ('L', 48, 92), ('L', 36, 80), ('L', 32, 64), ('L', 32, 43), ('M', 64, 96), ('L', 64, 117)]))
# sort by name (a down arrow, A over Z)
ICONS.append(('CFG_SORT', [('W', 9), ('M', 37, 21), ('L', 37, 107), ('M', 19, 88), ('L', 37, 107), ('L', 56, 88), ('M', 75, 24), ('L', 101, 24), ('L', 75, 56), ('L', 101, 56), ('M', 75, 107), ('L', 88, 75), ('L', 101, 107), ('M', 79, 96), ('L', 97, 96)]))
# the changes tab's layouts: unified (one pane over the other) and split (two panes side by side)
ICONS.append(('DIFF_UNIFIED', [('W', 9)] + line([(18, 22), (110, 22), (110, 58), (18, 58), (18, 22)])
              + line([(18, 70), (110, 70), (110, 106), (18, 106), (18, 70)])))
ICONS.append(('DIFF_SPLIT', [('W', 9)] + line([(18, 22), (58, 22), (58, 106), (18, 106), (18, 22)])
              + line([(70, 22), (110, 22), (110, 106), (70, 106), (70, 22)])))
# the merge view's arrows: a side's change into the result
ICONS.append(('MERGE_RIGHT', [('W', 11), ('M', 18, 64), ('L', 106, 64), ('M', 72, 30), ('L', 106, 64), ('L', 72, 98)]))
ICONS.append(('MERGE_LEFT', [('W', 11), ('M', 110, 64), ('L', 22, 64), ('M', 56, 30), ('L', 22, 64), ('L', 56, 98)]))
# the Debug Console's soft wrap: a line, one that turns back with an arrowhead, a short one
ICONS.append(('DBG_WRAP', [('W', 11), ('M', 19, 32), ('L', 109, 32), ('M', 19, 64), ('L', 91, 64), ('L', 99, 66),
                           ('L', 105, 72), ('L', 107, 80), ('L', 105, 88), ('L', 99, 94), ('L', 91, 96), ('L', 64, 96),
                           ('M', 76, 84), ('L', 64, 96), ('L', 76, 108), ('M', 19, 96), ('L', 43, 96)]))
# the Debug Console's Format Logs: a line and two indented under it, a tick before each of those
ICONS.append(('DBG_FORMAT', [('W', 11), ('M', 19, 32), ('L', 109, 32), ('M', 51, 64), ('L', 109, 64),
                             ('M', 51, 96), ('L', 109, 96), ('M', 19, 64), ('L', 29, 64), ('M', 19, 96), ('L', 29, 96)]))
# the Debug Console's Scroll to the End: two lines, an arrow down beside them onto a line under all
ICONS.append(('DBG_END', [('W', 11), ('M', 19, 30), ('L', 66, 30), ('M', 19, 60), ('L', 56, 60),
                          ('M', 19, 104), ('L', 109, 104), ('M', 90, 22), ('L', 90, 80),
                          ('M', 72, 62), ('L', 90, 80), ('L', 108, 62)]))
# file previews (preview.s): a filled eye, its iris a ring around the pupil; a pane split in two, and
# a pane with a tab's bar: where the preview shows
def fill(pts):
    return ('F', len(pts), *[v for p in pts for v in p])

def rrect(x0, y0, x1, y1, r):
    return (arc(x0 + r, y0 + r, r, 180, 270, 4) + arc(x1 - r, y0 + r, r, 270, 360, 4)
            + arc(x1 - r, y1 - r, r, 0, 90, 4) + arc(x0 + r, y1 - r, r, 90, 180, 4) + [(x0, y0 + r)])

ICONS.append(('PV_EYE', [fill(arc(64, 102, 67, 216, 324, 14) + arc(64, 26, 67, 36, 144, 14)),
                         fill(arc(64, 64, 25, 360, 0, 28)), ('D', 64, 64, 12)]))
ICONS.append(('PV_SPLIT', [('W', 10)] + line(rrect(16, 22, 112, 106, 16)) + [('M', 64, 22), ('L', 64, 106)]))
ICONS.append(('PV_TAB', [('W', 10)] + line(rrect(16, 22, 112, 106, 16)) + [('M', 16, 50), ('L', 112, 50)]))
# a Mermaid diagram opened whole (preview.s): four rounded corners
ICONS.append(('PV_FULL', [('W', 10)] + line([(16, 46)] + arc(30, 30, 14, 180, 270, 4) + [(46, 16)])
              + line([(82, 16)] + arc(98, 30, 14, 270, 360, 4) + [(112, 46)])
              + line([(112, 82)] + arc(98, 98, 14, 0, 90, 4) + [(82, 112)])
              + line([(46, 112)] + arc(30, 98, 14, 90, 180, 4) + [(16, 82)])))
# the agents panel's design: a thread's history (a clock), an attachment (a paper clip), a mention (@), a
# model (a chip), effort (a bulb), MCP servers (two racks), skills (a star), an image
ICONS.append(('HISTORY', [('W', 10), ('O', 64, 64, 44), ('M', 64, 40), ('L', 64, 64), ('L', 80, 76)]))
ICONS.append(('CLIP', [('W', 10)] + line([(88, 44), (50, 82)] + arc(41, 74, 12, 45, 225, 6) + [(74, 24)]
                                         + arc(88, 38, 20, 225, 405, 8) + [(60, 94)])))
ICONS.append(('AT', [('W', 10), ('O', 64, 64, 20)] + line([(84, 64), (84, 72)] + arc(100, 72, 16, 180, 0, 8)
                                                          + [(116, 64)] + arc(64, 64, 52, 0, -307, 28))))
ICONS.append(('CHIP', [('W', 10)] + line(rrect(24, 24, 104, 104, 16))
                      + [('M', 48, 12), ('L', 48, 24), ('M', 80, 12), ('L', 80, 24), ('M', 48, 104), ('L', 48, 116),
                         ('M', 80, 104), ('L', 80, 116), ('M', 12, 48), ('L', 24, 48), ('M', 12, 80), ('L', 24, 80),
                         ('M', 104, 48), ('L', 116, 48), ('M', 104, 80), ('L', 116, 80)]))
ICONS.append(('BULB', [('W', 10)] + line([(44, 88), (44, 73)] + arc(64, 48, 32, 141, 399, 16) + [(84, 73), (84, 88), (44, 88)])
                      + [('M', 48, 108), ('L', 80, 108)]))
ICONS.append(('SERVER', [('W', 10)] + line(rrect(20, 20, 108, 52, 8)) + line(rrect(20, 76, 108, 108, 8))))
ICONS.append(('STAR', [('W', 10)] + line([(64, 12), (78, 48), (116, 50), (87, 74), (97, 111), (64, 91), (31, 111),
                                          (41, 74), (12, 50), (50, 48), (64, 12)])))
ICONS.append(('IMAGE', [('W', 10)] + line(rrect(16, 24, 112, 104, 12))
                       + line([(20, 88), (48, 60), (72, 84), (88, 68), (108, 88)])))
# the panel bar's top entries (panelbar.s): Explorer and Git, Tabler's file-text and git-commit (MIT)
# on their 24-unit grid with a stroke of 2, converted as the debugger's icons above
def g24(pts):
    return [(round(x * 128 / 24), round(y * 128 / 24)) for x, y in pts]
def arc24(cx, cy, r, a0, a1, n=6):
    return g24([(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
                 cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)])
ICONS.append(('RAIL_FILES', [('W', 11)]
                            + line(g24([(14, 3)]) + g24([(19, 8), (19, 19)]) + arc24(17, 19, 2, 0, 90)
                                   + g24([(7, 21)]) + arc24(7, 19, 2, 90, 180) + g24([(5, 5)])
                                   + arc24(7, 5, 2, 180, 270) + g24([(14, 3)]))
                            + line(g24([(14, 3), (14, 7)]) + arc24(15, 7, 1, 180, 90, 4) + g24([(19, 8)]))
                            + line(g24([(9, 9), (10, 9)])) + line(g24([(9, 13), (15, 13)]))
                            + line(g24([(9, 17), (15, 17)]))))
ICONS.append(('RAIL_GIT', [('W', 11), ('O', 64, 64, 16), ('M', 64, 16), ('L', 64, 48), ('M', 64, 80), ('L', 64, 112)]))
# the bottom panel's full-screen toggle (termview.s): Tabler's arrows-diagonal, and
# arrows-diagonal-minimize-2 while the panel fills the window (MIT), converted as the two above
ICONS.append(('PANEL_MAX', [('W', 11)] + line(g24([(16, 4), (20, 4), (20, 8)])) + line(g24([(14, 10), (20, 4)]))
                           + line(g24([(8, 20), (4, 20), (4, 16)])) + line(g24([(4, 20), (10, 14)]))))
ICONS.append(('PANEL_UNMAX', [('W', 11)] + line(g24([(18, 10), (14, 10), (14, 6)])) + line(g24([(20, 4), (14, 10)]))
                             + line(g24([(6, 14), (10, 14), (10, 18)])) + line(g24([(10, 14), (4, 20)]))))
# the Docker extension's rail entry and its rows (flint-personal): Tabler's brand-docker, box, stack-2
# and database (MIT) on their 24-unit grid, the whale's curves as polylines
def ell24(cx, cy, rx, ry, a0, a1, n=10):
    return g24([(cx + rx * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
                 cy + ry * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)])
ICONS.append(('RAIL_DOCKER', [('W', 9)]
                             + line(g24([(22, 12.54), (20.2, 11.9), (19.2, 11.0), (18.48, 9.6), (17.6, 10.9),
                                         (17.56, 12.0), (17.0, 13.0), (3, 13), (3.4, 16.2), (5.5, 19.2),
                                         (9.2, 20), (13.5, 19.7), (17.0, 18.0), (19.05, 15), (20.6, 14.3),
                                         (22, 12.54)]))
                             + line(g24([(5, 13), (5, 10), (14, 10)])) + line(g24([(8, 13), (8, 7), (14, 7)]))
                             + line(g24([(11, 13), (11, 4), (14, 4), (14, 13)]))))
ICONS.append(('BOX', [('W', 10)] + line(g24([(12, 3), (20, 7.5), (20, 16.5), (12, 21), (4, 16.5), (4, 7.5), (12, 3)]))
                     + line(g24([(4, 7.5), (12, 12), (20, 7.5)])) + line(g24([(12, 12), (12, 21)]))))
ICONS.append(('LAYERS', [('W', 10)] + line(g24([(12, 4), (4, 8), (12, 12), (20, 8), (12, 4)]))
                        + line(g24([(4, 12), (12, 16), (20, 12)])) + line(g24([(4, 16), (12, 20), (20, 16)]))))
ICONS.append(('DATABASE', [('W', 10)] + line(ell24(12, 6, 8, 3, 0, 360, 16))
                          + line(g24([(4, 6)]) + ell24(12, 12, 8, 3, 180, 0) [::-1][::-1] + g24([(20, 6)]))
                          + line(g24([(4, 12)]) + ell24(12, 18, 8, 3, 180, 0) + g24([(20, 12)]))))
# the GitHub & GitLab extension's rail entry (flint-personal): Tabler's git-pull-request (MIT) on its
# 24-unit grid: two rings on the left joined by a line, a ring bottom right whose line goes up and over
# to the top left with an arrowhead
ICONS.append(('PULL_REQUEST', [('W', 10), ('O', 32, 32, 11), ('O', 32, 96, 11), ('O', 96, 96, 11)]
                              + line(g24([(6, 8), (6, 16)]))
                              + line(g24([(18, 16), (18, 8)]) + arc24(16, 8, 2, 0, -90) + g24([(11, 6)]))
                              + line(g24([(14, 9), (11, 6), (14, 3)]))))
# the agents panel's later provider marks (assets/icons/providers, tools/gen-agent-icons.py), at the end so
# the icons before keep their numbers
for name in ('GEMINI', 'CURSOR', 'DEVIN', 'GITHUBCOPILOT', 'CLINE', 'QWEN', 'KIMI', 'GOOSE', 'KIRO', 'JUNIE',
             'MISTRAL', 'ANTIGRAVITY'):
    ICONS.append((name, [('F', len(points), *[v for point in points for v in point]) for points in providers[name]]))
# rail entries of the API client and the TODO list (flint-personal), after the marks so those keep their
# numbers: Tabler's world (a globe: its outline, a meridian, two parallels) and list-check (three ticked
# lines), MIT, on their 24-unit grid
ICONS.append(('GLOBE', [('W', 10), ('O', 64, 64, 48)] + line(ell24(12, 12, 4, 9, 0, 360, 20))
                       + line(g24([(3.6, 9), (20.4, 9)])) + line(g24([(3.6, 15), (20.4, 15)]))))
ICONS.append(('CHECKLIST', [('W', 10)]
                           + line(g24([(3.5, 5.5), (5, 7), (7.5, 4.5)])) + line(g24([(11, 6), (20, 6)]))
                           + line(g24([(3.5, 11.5), (5, 13), (7.5, 10.5)])) + line(g24([(11, 12), (20, 12)]))
                           + line(g24([(3.5, 17.5), (5, 19), (7.5, 16.5)])) + line(g24([(11, 18), (20, 18)]))))
# the notebook's selected-cell strip (nbview.s): run this cell and all below, a filled triangle with an
# arrow down beside it
ICONS.append(('NB_RUN_BELOW', [('P', 3, 14, 14, 74, 48, 14, 82), ('W', 11), ('M', 94, 50), ('L', 94, 112),
                               ('M', 72, 90), ('L', 94, 112), ('L', 116, 90)]))
# icon_mask keys its cache by icon | size << 8
assert len(ICONS) <= 256, len(ICONS)
# the color names of file icons, in the order of their theme slots from T_ICON (src/app/theme.s)
COLORS = ['red', 'orange', 'yellow', 'green', 'blue', 'purple', 'pink', 'cyan', 'grey', 'white']

def file_icon(icon, color, where):
    # as src/app/fileicon.s reads them: names in any case, and gray for grey
    names = {name.lower(): name for name in FILE_ICONS}
    assert icon.lower() in names, '%s: no icon %s' % (where, icon)
    color = 'grey' if color.lower() == 'gray' else color.lower()
    assert color in COLORS, '%s: no color %s' % (where, color)
    return FILE_ICONS[names[icon.lower()]], COLORS.index(color)

# grammars name their icon at run time (icon = name color, grey when the color is left out); check
# the built-in ones here
for f in sorted(os.listdir(os.path.join(root, 'runtime/syntax'))):
    for line in open(os.path.join(root, 'runtime/syntax', f), encoding='utf-8'):
        key, eq, value = line.partition('=')
        words = value.split()
        if eq and key.strip() == 'icon' and words:
            file_icon(words[0], words[1] if len(words) > 1 else 'grey', f)
# types.txt: patterns, then icon and color; whole names first, as file_icon tries them first
types = []
for n, line in enumerate(open(os.path.join(root, 'assets/icons/files/types.txt'), encoding='utf-8')):
    words = line.split()
    if not words or words[0].startswith('#'):
        continue
    icon, color = file_icon(words[-2], words[-1], 'types.txt:%d' % (n + 1))
    for pat in words[:-2]:
        ext = pat.startswith('*.')
        name = pat[2:] if ext else pat
        assert name and '*' not in name and len(name) < 256 and name.isascii(), pat
        types.append((ext, name.lower(), icon, color))
types.sort(key=lambda e: e[0])

def name_bytes(s):
    return ', '.join(str(b) for b in s.encode())

out = ['# vector icon programs, generated by tools/icons.py', '.section .rodata', '.globl icon_table',
       '.p2align 3', 'icon_table:']
out += ['    .quad ic_%s' % n.lower() for n, _ in ICONS]
for name, prog in ICONS:
    b = []
    for c in prog:
        b += [ord(c[0])] + list(c[1:])
    b.append(0)
    assert all(0 <= v <= 255 for v in b), name
    out.append('ic_%s: .byte %s' % (name.lower(), ', '.join(map(str, b))))
# file_icon_names: length, icon, name; a length of 0 ends it
out += ['# file icon names for the grammars\' icon keys: length, icon, name', '.globl file_icon_names',
        'file_icon_names:']
for name, icon in sorted(FILE_ICONS.items()):
    out.append('    .byte %d, %d, %s    # %s' % (len(name), icon, name_bytes(name), name))
out.append('    .byte 0')
# file_types: length, 1 for an extension, icon, color, lowercase name or extension
out += ['# types.txt: length, 1 for an extension (0 for a whole name), icon, color, lowercase pattern',
        '.globl file_types', 'file_types:']
for ext, name, icon, color in types:
    out.append('    .byte %d, %d, %d, %d, %s    # %s' % (len(name), ext, icon, color, name_bytes(name), name))
out.append('    .byte 0')
open(os.path.join(root, 'src/gfx/icondata.s'), 'w').write('\n'.join(out) + '\n')

# icon numbers in src/flint.inc: the drawn icons are written by hand there (checked here), the
# others between the markers
BEGIN, END = '# icons from SVG files (tools/icons.py)\n', '# end of the icons from SVG files\n'
text = open(inc).read()
head, rest = text.split(BEGIN)
_, tail = rest.split(END)
import re
for name, value in re.findall(r'^\.equ IC_(\w+), (\d+)', head, re.M):
    assert ICONS[int(value)][0] == name, ('flint.inc: IC_%s is not icon %s' % (name, value))
first = len(re.findall(r'^\.equ IC_\w+, \d+', head, re.M))
gen = ['.equ IC_%s, %d\n' % (name, n) for n, (name, _) in enumerate(ICONS) if n >= first]
gen.append('.equ IC_COUNT, %d\n' % len(ICONS))
open(inc, 'w').write(head + BEGIN + ''.join(gen) + END + tail)
