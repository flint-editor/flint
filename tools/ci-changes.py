#!/usr/bin/env python3
"""Which systems a change needs tested: reads changed paths (one per line) on stdin and prints
linux=, macos= and windows= true/false lines for $GITHUB_OUTPUT (.github/workflows/ci.yml).

A path one system owns (its platform layer, build and package scripts, its own tests) tests that
system only. Documentation and the website test nothing. Everything else is shared and tests all
three, so a path this file does not know errs toward more testing, never less.

usage: git diff --name-only BASE...HEAD | tools/ci-changes.py
       tools/ci-changes.py --self-test
"""
import fnmatch
import sys

SYSTEMS = ('linux', 'macos', 'windows')

OWNED = {
    'macos': ['src/mac/*', 'tools/arm64.py', 'tools/build-mac.sh', 'tools/package-mac.sh',
              'tools/verify-mac-release.sh', 'tools/mac-icon.py', 'tools/startup-stats-mac.py',
              'assets/mac/*', 'assets/icons/flint.icns', 'tests/mac-*', 'tests/mac/*'],
    'windows': ['src/win/*', 'tools/build-windows.py', 'tools/package-windows.py',
                'tools/setup-windows-llvm.ps1', 'tools/extract-windows-llvm.py',
                'tools/startup-stats-win.py', 'runtime/windows/*', 'install.ps1', 'assets/windows/*',
                'tests/windows*', 'tests/windows/*', 'tests/winget-*'],
    # the files tools/build-mac.sh and tools/build-windows.py both leave out, and what includes them
    'linux': ['src/start.s', 'src/plat/x11*', 'src/plat/wayland*', 'src/plat/appearance.s', 'src/plat/xim.s',
              'src/plat/ctext.s', 'src/plat/ctdata.s', 'tests/linux*', 'tests/linux/*', 'tests/x11-*',
              'tests/wayland-*', 'tools/setup-linux-desktop.sh', 'tools/startup-stats-x11.py',
              'tools/startup-stats-hyprland.py', 'assets/*.desktop'],
}
# tests nothing: prose, the website, pictures of the app
NOTHING = ['*.md', 'docs/*', 'site/*', 'LICENSE', '.gitignore', '.gitattributes',
           '.github/workflows/pages.yml', 'tools/readme-shots.sh', 'tools/shots/*']


def match(path, patterns):
    return any(fnmatch.fnmatchcase(path, p) for p in patterns)


def systems(paths):
    need = set()
    for path in paths:
        path = path.strip()
        if not path:
            continue
        owners = [s for s in SYSTEMS if match(path, OWNED[s])]
        if owners:
            need.update(owners)
        elif not match(path, NOTHING):
            return set(SYSTEMS)                     # shared
    return need


def self_test():
    cases = [
        (['src/app/editor.s'], {'linux', 'macos', 'windows'}),
        (['src/mac/window.s'], {'macos'}),
        (['src/win/clipboard.s', 'tests/windows-update.py'], {'windows'}),
        (['src/plat/wayland.s', 'tests/linux/wayland_metadata_test.s'], {'linux'}),
        (['src/mac/a.s', 'src/win/b.s'], {'macos', 'windows'}),
        (['README.md', 'site/index.html', 'docs/guide.md'], set()),
        (['README.md', 'src/flint.inc'], {'linux', 'macos', 'windows'}),
        (['.github/workflows/ci.yml'], {'linux', 'macos', 'windows'}),
        (['tools/ci-changes.py'], {'linux', 'macos', 'windows'}),
        (['some/new/place.txt'], {'linux', 'macos', 'windows'}),
        (['src/plat/appearance.s', 'src/start.s'], {'linux'}),
        (['src/plat/xkb.s'], {'linux', 'macos', 'windows'}),       # built everywhere
        (['tools/arm64.py'], {'macos'}),
        ([], set()),
    ]
    bad = [(paths, want, systems(paths)) for paths, want in cases if systems(paths) != want]
    for paths, want, got in bad:
        print(f'FAIL ci-changes {paths}: want {sorted(want)}, got {sorted(got)}')
    print(f'ok   ci-changes ({len(cases) - len(bad)}/{len(cases)})' if not bad else '', end='\n' if not bad else '')
    return 1 if bad else 0


if __name__ == '__main__':
    if '--self-test' in sys.argv:
        sys.exit(self_test())
    need = systems(sys.stdin.read().splitlines())
    for s in SYSTEMS:
        print(f'{s}={"true" if s in need else "false"}')
