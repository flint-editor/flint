#!/usr/bin/env python3
"""File previews (preview.s): the eye at a Markdown, CSV or TSV file's top right opens its preview in that
tab, beside the text or in its place ([editor] preview_layout); the preview's two buttons move it to the
other layout and close it; a table's records and cells are read as RFC 4180 has them."""
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXE = Path(os.environ.get('FLINT_TEST_EXE', ROOT / 'build/flint')).resolve()
CONFIG = ('[files]\nrestore_session = false\nrestore_project = false\n'
          '[updates]\ncheck = false\n[git]\nenabled = false\n'
          '[ui]\nagents_panel = false\nsidebar = false\n'
          '[editor]\ncursor_blink = false\n')
MD = '# Title\n\nSome *text* and a [link](other.md).\n\n- one\n- two\n\n```sh\necho hi\n```\n'
CSV = ('name,qty,note\n'
       'apple,3,"red, shiny"\n'
       'pear,12,"says ""hi"""\n'
       'plum,7,"two\nlines"\n'
       'fig,,\n')
TSV = 'a\tb\n1\tx,y\n2\tz\n'


@unittest.skipIf(os.name == 'nt', 'the control socket is Unix only')
class Preview(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='flint-preview-', dir='/tmp')
        self.work = Path(self.tmp.name).resolve()
        self.project = self.work / 'project'
        self.project.mkdir()
        (self.project / 'README.md').write_text(MD, encoding='utf-8')
        (self.project / 'data.csv').write_text(CSV, encoding='utf-8')
        (self.project / 'data.tsv').write_text(TSV, encoding='utf-8')
        (self.project / 'semi.csv').write_text('a;b;c\n1,5;2;3\n', encoding='utf-8')
        (self.project / 'plain.txt').write_text('text\n', encoding='utf-8')
        self.env = dict(os.environ, HOME=str(self.work), XDG_CONFIG_HOME=str(self.work / 'config'),
                        XDG_STATE_HOME=str(self.work / 'state'))
        self.config = self.work / 'config/flint/config'
        self.config.parent.mkdir(parents=True, exist_ok=True)
        self.process = None
        self.client = None
        self.reader = None

    def tearDown(self):
        self.stop()
        self.tmp.cleanup()

    def start(self, extra='', size='1400x800'):
        self.config.write_text(CONFIG + extra, encoding='utf-8')
        control = self.work / 'control'
        control.unlink(missing_ok=True)
        self.process = subprocess.Popen([str(EXE), str(self.project), '--headless', size,
                                         '--scale', '1', '--control', str(control)], env=self.env,
                                        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        self.client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.client.settimeout(15)
        deadline = time.monotonic() + 10
        while True:
            try:
                self.client.connect(str(control))
                break
            except (FileNotFoundError, ConnectionRefusedError):
                if self.process.poll() is not None or time.monotonic() > deadline:
                    self.fail('editor did not start')
                time.sleep(0.01)
        self.reader = self.client.makefile('r', encoding='utf-8')
        self.command('wait 100')

    def stop(self):
        if self.process is not None:
            if self.process.poll() is None:
                self.process.terminate()
                self.process.wait(timeout=10)
            self.process.stderr.close()
            self.process = None
        if self.reader is not None:
            self.reader.close()
            self.reader = None
        if self.client is not None:
            self.client.close()
            self.client = None

    def command(self, line):
        self.client.sendall((line + '\n').encode('utf-8'))
        output = []
        while True:
            reply = self.reader.readline()
            if reply == 'ok\n':
                return ''.join(output)
            self.assertNotIn(reply, ('', 'error\n'), line)
            output.append(reply)

    def open(self, name):
        self.command(f'open {self.project / name}')
        self.command('wait 50')

    def state(self):
        """print-preview: its lines as a dict of the single ones, 'previews' a list of dicts, each with
        its 'rows' (lists of cells) and 'lines'"""
        out = {'previews': []}
        for line in self.command('print-preview').splitlines():
            if line.startswith('preview '):
                out['previews'].append(dict(p.split('=', 1) for p in line.split()[1:]))
                out['previews'][-1]['records'] = []
            elif line.startswith('row '):
                cells, n = line[4:].rsplit(' line=', 1)
                out['previews'][-1]['records'].append((cells.split(' | '), int(n)))
            elif line.startswith(('pane=', 'buttons=', 'grid=')):
                k, v = line.split('=', 1)
                out['previews'][-1][k] = [int(x) for x in v.split(',')]
            elif line.startswith('shown='):
                out['previews'][-1]['shown'] = line[6:]
            elif line.startswith('colw='):
                out['previews'][-1]['colw'] = [int(x) for x in line[5:].split(',') if x]
            elif line.startswith('sel='):
                sel, edit = line[4:].split(' edit=')
                out['previews'][-1]['sel'] = tuple(int(x) for x in sel.split(','))
                out['previews'][-1]['edit'] = tuple(int(x) for x in edit.split(','))
            elif line.startswith('eye='):
                out['eye'] = [int(x) for x in line[4:].split(',')]
            else:
                k, v = line.split('=', 1)
                out[k] = v
        return out

    def click(self, rect, which=0):
        """the middle of a rect; which: the n-th of the buttons side by side in it"""
        x, y, w, h = rect
        if which or w > h:
            w = h
            x += which * h
        self.command(f'click {x + w // 2} {y + h // 2}')
        self.command('wait 50')

    def tabs(self):
        return self.command('print-tabs').strip()

    def test_the_eye_shows_only_on_files_with_a_preview(self):
        self.start()
        self.open('plain.txt')
        self.assertNotIn('eye', self.state())
        self.open('README.md')
        self.assertIn('eye', self.state())
        self.open('data.csv')
        eye = self.state()['eye']
        self.assertGreater(eye[0], 1300)        # at the right
        self.assertLess(eye[1], 120)            # at the top

    def test_markdown_beside_the_text_then_in_its_place_then_closed(self):
        self.start()
        self.open('README.md')
        self.click(self.state()['eye'])
        st = self.state()
        self.assertEqual(self.tabs(), 'tabs=*README.md')        # in the file's own tab
        self.assertEqual(len(st['previews']), 1)
        pv = st['previews'][0]
        self.assertEqual((pv['doc'], pv['kind'], pv['mode']), ('README.md', 'markdown', 'split'))
        self.assertNotIn('eye', st)
        self.assertGreater(pv['pane'][0], 600)
        # typing goes to the text, and the preview is of the new text
        self.command('type x')
        self.command('wait 50')
        self.assertTrue(self.command('print-doc').startswith('x# Title'))
        # the first button: in the text's place; the setting follows
        self.click(pv['buttons'], 0)
        st = self.state()
        self.assertEqual(self.tabs(), 'tabs=*README.md')
        pv = st['previews'][0]
        self.assertEqual(pv['mode'], 'full')
        self.assertEqual(st['layout'], 'full')
        self.assertLess(pv['pane'][0], 100)
        self.assertIn('preview_layout = full', self.config.read_text(encoding='utf-8'))
        # nothing typed reaches the text that is not shown
        self.command('type y')
        self.command('wait 50')
        self.assertTrue(self.command('print-doc').startswith('x# Title'))
        # beside the text again, then the eye closes it
        self.click(self.state()['previews'][0]['buttons'], 0)
        self.assertEqual(self.state()['previews'][0]['mode'], 'split')
        self.click(self.state()['previews'][0]['buttons'], 1)
        self.assertEqual(self.tabs(), 'tabs=*README.md')
        self.assertEqual(self.state()['previews'], [])
        self.assertIn('eye', self.state())

    def test_the_setting_opens_it_in_the_texts_place(self):
        self.start('preview_layout = full\n')
        self.open('README.md')
        self.command('cmd toggle_preview')
        self.command('wait 50')
        st = self.state()
        self.assertEqual(st['previews'][0]['mode'], 'full')
        self.assertEqual(self.tabs(), 'tabs=*README.md')
        self.command('cmd preview_layout')
        self.command('wait 50')
        self.assertEqual(self.state()['previews'][0]['mode'], 'split')
        self.command('cmd toggle_preview')
        self.command('wait 50')
        self.assertEqual(self.state()['previews'], [])

    def test_a_csv_files_records(self):
        self.start()
        self.open('data.csv')
        self.click(self.state()['eye'])
        pv = self.state()['previews'][0]
        self.assertEqual((pv['kind'], pv['mode'], pv['rows'], pv['cols']), ('table', 'split', '5', '3'))
        cells = [r[0] for r in pv['records']]
        self.assertEqual(cells[0], ['name', 'qty', 'note'])
        self.assertEqual(cells[1], ['apple', '3', 'red, shiny'])
        self.assertEqual(cells[2], ['pear', '12', 'says "hi"'])
        self.assertEqual(pv['records'][3], (['plum', '7', 'two\\nlines'], 4))
        self.assertEqual(pv['records'][-1], (['fig', '', ''], 6))

    def test_tabs_and_semicolons(self):
        self.start()
        self.open('data.tsv')
        self.command('cmd toggle_preview')
        self.command('wait 50')
        pv = self.state()['previews'][0]
        self.assertEqual([r[0] for r in pv['records']], [['a', 'b'], ['1', 'x,y'], ['2', 'z']])
        self.open('semi.csv')
        self.command('cmd toggle_preview')
        self.command('wait 50')
        pv = [p for p in self.state()['previews'] if p['doc'] == 'semi.csv'][0]
        self.assertEqual([r[0] for r in pv['records']], [['a', 'b', 'c'], ['1,5', '2', '3']])

    def test_closing_the_file_closes_its_preview(self):
        self.start()
        self.open('data.csv')
        self.click(self.state()['eye'])
        self.assertEqual(self.tabs(), 'tabs=*data.csv')
        self.command('cmd close_tab')
        self.command('wait 100')
        self.assertEqual(self.state()['previews'], [])


    def cell(self, pv, row, col):
        """the middle of a table's cell: record row (0 the column names), column col"""
        hy, bx, by, rh = pv['grid']
        x = bx + sum(pv['colw'][:col]) + pv['colw'][col] // 2
        y = hy + rh // 2 if row == 0 else by + (row - 1) * rh + rh // 2
        return x, y

    def table(self, extra=''):
        self.start(extra)
        self.open('data.csv')
        self.command('cmd toggle_preview')
        self.command('wait 50')
        return self.state()['previews'][0]

    def test_a_click_selects_a_cell_and_a_double_click_edits_it(self):
        pv = self.table('preview_layout = full\n')
        x, y = self.cell(pv, 1, 0)
        self.command(f'click {x} {y}')
        self.command('wait 50')
        pv = self.state()['previews'][0]
        self.assertEqual((pv['sel'], pv['edit']), ((1, 0), (-1, -1)))
        self.command(f'click {x} {y}')
        self.command(f'click {x} {y}')
        self.command('wait 50')
        self.assertEqual(self.state()['previews'][0]['edit'], (1, 0))
        self.command('key ctrl+a')
        self.command('type green')
        self.command('key Return')
        self.command('wait 50')
        doc = self.command('print-doc')
        self.assertTrue(doc.startswith('name,qty,note\ngreen,3,"red, shiny"\n'), doc)
        pv = self.state()['previews'][0]
        self.assertEqual((pv['sel'], pv['edit']), ((2, 0), (-1, -1)))   # Enter: the cell below
        self.assertEqual(pv['records'][1][0], ['green', '3', 'red, shiny'])

    def test_keys_edit_and_requote(self):
        pv = self.table('preview_layout = full\n')
        x, y = self.cell(pv, 1, 1)
        self.command(f'click {x} {y}')
        self.command('key Right')               # note
        self.command('type a, b')                # typing replaces it
        self.command('key Tab')
        self.command('wait 50')
        doc = self.command('print-doc')
        self.assertIn('\napple,3,"a, b"\n', doc)
        self.assertEqual(self.state()['previews'][0]['sel'], (1, 2))
        self.command('key Down')                 # pear's note: was quoted, a quote in it
        self.command('key F2')
        self.command('key End')
        self.command('type !')
        self.command('key Return')
        self.command('wait 50')
        self.assertIn('\npear,12,"says ""hi""!"\n', self.command('print-doc'))
        self.command('key Escape')               # unselects, then closes
        self.assertEqual(self.state()['previews'][0]['sel'], (-1, -1))
        self.command('key ctrl+z')               # undo: one step per cell
        self.command('wait 50')
        self.assertIn('\npear,12,"says ""hi"""\n', self.command('print-doc'))

    def test_escape_keeps_the_text_and_a_missing_cell_is_added(self):
        (self.project / 'data.csv').write_text('a,b,c\n1\n', encoding='utf-8')
        pv = self.table('preview_layout = full\n')
        x, y = self.cell(pv, 1, 0)
        self.command(f'click {x} {y}')
        self.command('type 9')
        self.command('key Escape')
        self.command('wait 50')
        self.assertTrue(self.command('print-doc').startswith('a,b,c\n1\n\n<eod>'))
        self.command('key Right')
        self.command('key Right')
        self.command('type z')
        self.command('key Return')
        self.command('wait 50')
        self.assertTrue(self.command('print-doc').startswith('a,b,c\n1,,z\n\n<eod>'))

    def test_beside_the_text_the_table_has_the_keys_once_pressed(self):
        pv = self.table()
        x, y = self.cell(pv, 0, 0)               # a column name
        self.command(f'click {x} {y}')
        self.command('type id')
        self.command('key Return')
        self.command('wait 50')
        self.assertTrue(self.command('print-doc').startswith('id,qty,note\n'))
        self.command('type q')                   # the table still has them: edits the cell below
        self.command('key Escape')
        self.command('key Escape')
        self.assertTrue(self.command('print-doc').startswith('id,qty,note\napple,'))

    def test_the_search_and_a_filter_keep_the_records_they_match(self):
        pv = self.table('preview_layout = full\n')
        self.command('key ctrl+f')
        self.command('type SHINY')               # either case, in any column
        self.command('wait 50')
        pv = self.state()['previews'][0]
        self.assertEqual(pv['shown'], '1')
        self.command('key Escape')               # empties it
        self.command('wait 50')
        self.assertEqual(self.state()['previews'][0]['shown'], '4')
        self.command('key Tab')                  # qty's filter
        self.command('key Tab')
        self.command('type 1')
        self.command('wait 50')
        pv = self.state()['previews'][0]
        self.assertEqual(pv['shown'], '1')       # pear, 12
        self.command('key Return')               # the first record kept, selected in that column
        self.command('wait 50')
        pv = self.state()['previews'][0]
        self.assertEqual(pv['sel'], (2, 1))
        x, y = self.cell(pv, 1, 0)               # the first row shown is pear
        self.command(f'click {x} {y}')
        self.command('wait 50')
        self.assertEqual(self.state()['previews'][0]['sel'], (2, 0))

if __name__ == '__main__':
    unittest.main()
