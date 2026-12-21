#!/usr/bin/env python3
"""Variable fonts (src/gfx/fontvar.s): a glyph's points at a weight, as print-glyph PATH CODEPOINT WGHT prints
them, against fontTools' own instance of the same font. The font is made here with fontTools: one glyph whose
bold tuple names only some of its points (the rest interpolated, gvar's IUP), one whose tuple names every
point, a composite whose component moves, an avar map that bends the axis, and a glyph that gets wider (its
right phantom point moves). Skipped without fontTools."""
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time
import unittest

try:
    from fontTools.fontBuilder import FontBuilder
    from fontTools.pens.ttGlyphPen import TTGlyphPen
    from fontTools.ttLib import TTFont, newTable
    from fontTools.ttLib.tables.TupleVariation import TupleVariation
    from fontTools.ttLib.tables._g_l_y_f import GlyphComponent
    from fontTools.varLib import instancer
except ImportError:
    FontBuilder = None

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()


def make_font(path):
    """A variable font with a wght axis 100-900 (default 400) and an avar map."""
    names = ['.notdef', 'O', 'I', 'W', 'Iacute']
    fb = FontBuilder(1000, isTTF=True)
    fb.setupGlyphOrder(names)
    fb.setupCharacterMap({ord('O'): 'O', ord('I'): 'I', ord('W'): 'W', 0xCD: 'Iacute'})

    def box(x0, y0, x1, y1, inner=None):
        pen = TTGlyphPen(None)
        pen.moveTo((x0, y0))
        pen.lineTo((x0, y1))
        pen.qCurveTo((x0 + (x1 - x0) // 2, y1 + 40), (x1, y1))
        pen.lineTo((x1, y0))
        pen.closePath()
        if inner:
            a, b, c, d = inner
            pen.moveTo((a, b))
            pen.lineTo((c, b))
            pen.lineTo((c, d))
            pen.lineTo((a, d))
            pen.closePath()
        return pen.glyph()

    glyphs = {'.notdef': box(50, 0, 450, 700), 'O': box(60, 0, 540, 700, (160, 100, 440, 600)),
              'I': box(200, 0, 300, 700), 'W': box(20, 0, 780, 700)}
    acute = TTGlyphPen(None).glyph()
    glyphs['Iacute'] = acute
    fb.setupGlyf(glyphs)
    comp = GlyphComponent()
    comp.glyphName, comp.x, comp.y, comp.flags = 'I', 50, 0, 0
    fb.font['glyf']['Iacute'].components = [comp]
    fb.font['glyf']['Iacute'].numberOfContours = -1
    fb.setupHorizontalMetrics({'.notdef': (500, 50), 'O': (600, 60), 'I': (500, 200), 'W': (800, 20),
                               'Iacute': (600, 250)})
    fb.setupHorizontalHeader(ascent=800, descent=-200)
    fb.setupNameTable({'familyName': 'VarTest', 'styleName': 'Regular'})
    fb.setupOS2()
    fb.setupPost()
    fb.setupFvar([('wght', 100, 400, 900, 'Weight')], [])
    avar = newTable('avar')
    avar.segments = {'wght': {-1.0: -1.0, 0.0: 0.0, 0.5: 0.3, 1.0: 1.0}}
    fb.font['avar'] = avar
    glyf = fb.font['glyf']
    var = {}
    # O: a bold tuple naming only some points (None: interpolated); its contours' points and 4 phantoms
    o_pts = len(glyf['O'].getCoordinates(glyf)[0])
    deltas = [None] * (o_pts + 4)
    deltas[0], deltas[2], deltas[4], deltas[6] = (-30, 0), (10, 20), (40, 0), (-15, -10)
    var['O'] = [TupleVariation({'wght': (0, 1, 1)}, deltas)]
    # I: every point, a light tuple too, and an intermediate region
    i_pts = len(glyf['I'].getCoordinates(glyf)[0])
    var['I'] = [TupleVariation({'wght': (0, 1, 1)}, [(-25, 0), (-25, 5), (0, 30), (25, 5), (25, 0)] + [(0, 0)] * 4),
                TupleVariation({'wght': (-1, -1, 0)}, [(10, 0)] * (i_pts + 4)),
                TupleVariation({'wght': (0, 0.5, 1)}, [(3, 3)] * i_pts + [(0, 0)] * 4)]
    # W: wider when bold (its right phantom point)
    w_pts = len(glyf['W'].getCoordinates(glyf)[0])
    var['W'] = [TupleVariation({'wght': (0, 1, 1)}, [(-10, 0)] * w_pts + [(0, 0), (60, 0), (0, 0), (0, 0)])]
    # Iacute: its component moves
    var['Iacute'] = [TupleVariation({'wght': (0, 1, 1)}, [(30, 12), (0, 0), (0, 0), (0, 0), (0, 0)])]
    fb.setupGvar(var)
    fb.save(path)


@unittest.skipIf(FontBuilder is None, 'fontTools is not installed')
@unittest.skipIf(os.name == 'nt', 'the control socket is Unix only')
class FontVar(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='flint-fontvar-')
        work = Path(cls.tmp.name)
        cls.font = work / 'var.ttf'
        make_font(str(cls.font))
        env = dict(os.environ, HOME=str(work), XDG_CONFIG_HOME=str(work / 'config'),
                   XDG_STATE_HOME=str(work / 'state'), TERM='dumb')
        control = work / 'control'
        cls.process = subprocess.Popen([str(EXE), str(work), '--headless', '400x300', '--control', str(control)],
                                       env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        cls.client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        deadline = time.monotonic() + 10
        while True:
            try:
                cls.client.connect(str(control))
                break
            except (FileNotFoundError, ConnectionRefusedError):
                if time.monotonic() > deadline:
                    raise
                time.sleep(0.01)
        cls.reader = cls.client.makefile('r', encoding='utf-8')

    @classmethod
    def tearDownClass(cls):
        cls.client.sendall(b'quit\n')
        cls.process.wait(timeout=10)
        cls.reader.close()
        cls.client.close()
        cls.tmp.cleanup()

    def glyph(self, ch, wght):
        self.client.sendall(f'print-glyph {self.font} {ord(ch)} {wght}\n'.encode())
        out = []
        while True:
            line = self.reader.readline()
            if line in ('ok\n', 'error\n'):
                break
            out.append(line)
        head = out[0]
        n = int(head.split('n=')[1].split()[0])
        adv = int(head.split('adv=')[1])
        return [tuple(map(int, line.split())) for line in out[1:1 + n]], adv

    def expected(self, ch, wght):
        inst = instancer.instantiateVariableFont(TTFont(str(self.font)), {'wght': wght})
        name = inst.getBestCmap()[ord(ch)]
        pts = inst['glyf'][name].getCoordinates(inst['glyf'])[0]
        return [(round(x), round(y)) for x, y in pts], inst['hmtx'][name][0]

    def check(self, ch, wght):
        got, adv = self.glyph(ch, wght)
        want, want_adv = self.expected(ch, wght)
        self.assertEqual(len(got), len(want), ch)
        for i, (g, w) in enumerate(zip(got, want)):
            self.assertLessEqual(abs(g[0] - w[0]), 1, (ch, wght, i, got, want))
            self.assertLessEqual(abs(g[1] - w[1]), 1, (ch, wght, i, got, want))
        self.assertLessEqual(abs(adv - want_adv), 1, (ch, wght))

    def test_some_points_named_the_rest_interpolated(self):
        self.check('O', 700)
        self.check('O', 900)
        self.assertNotEqual(self.glyph('O', 900)[0], self.glyph('O', 400)[0])   # it did move

    def test_every_point_and_an_intermediate_region(self):
        for wght in (550, 650, 700, 900):        # avar bends 0.5 to 0.3: the intermediate region's slope
            self.check('I', wght)

    def test_a_glyph_wider_when_bold(self):
        self.check('W', 700)

    def test_a_component_moved(self):
        self.check('Í', 700)

    def test_the_default_weight_is_the_font_as_it_is(self):
        got, _ = self.glyph('O', 400)            # no instance for its own default: the glyph unmoved
        want, _ = self.expected('O', 400)
        self.assertEqual(got, want)


if __name__ == '__main__':
    unittest.main()
