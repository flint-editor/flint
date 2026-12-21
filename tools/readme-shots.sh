#!/bin/sh
# The README's screenshots, taken headless on macOS from build/flint (./build.sh first): each script
# in tools/shots/scripts runs against a clean HOME (no user config, sessions or agents), on a clone
# of this repository and the demo project in tools/shots/demo, and is written as
# docs/screenshots/NAME.png (1600 px wide).
# usage: tools/readme-shots.sh
set -eu
cd "$(dirname "$0")/.."
root=$PWD
bin=$root/build/flint
[ -x "$bin" ] || { echo "readme-shots: build flint first (./build.sh)" >&2; exit 1; }
work=$(cd "$(mktemp -d)" && pwd -P)   # the real path, so the title bar shows ~/flint/...
trap 'rm -rf "$work"' EXIT
home=$work/home
repo=$home/flint
mkdir -p "$home" "$home/shop" "$root/docs/screenshots"
git clone -q "$root" "$repo"
# the working tree as it is now (committed or not), as one commit
rsync -a --delete --exclude .git --exclude build --exclude docs/screenshots "$root/" "$repo/"
git -C "$repo" add -A
git -C "$repo" -c user.name=flint -c user.email=flint@localhost commit -qm "snapshot" || true
cp -R tools/shots/demo/. "$home/shop/"
# made-up agent sessions, so no real one ends up in a picture
slug=$(printf '%s' "$repo" | sed 's/[^A-Za-z0-9]/-/g')
mkdir -p "$home/.claude/projects/$slug" "$home/.codex/sessions/2026/09/26"
sed "s|@PROJECT@|$repo|g" assets/social/demo/claude.jsonl > "$home/.claude/projects/$slug/d1.jsonl"
sed "s|@PROJECT@|$repo|g" assets/social/demo/codex.jsonl > "$home/.codex/sessions/2026/09/26/rollout-d2.jsonl"
# an uncommitted change for the Git panel and the diff
sed -i '' 's/^# soft wrap: lines are split into visual rows/# soft wrap: each line is split into visual rows/' "$repo/src/app/wrap.s"
printf "PS1='%%F{green}%%n@devbox%%f:%%F{blue}%%~%%f$ '\n" > "$home/.zshrc"

shoot() { # NAME THEME PROJECT FILE SCRIPT [section.key=value...]
    name=$1 theme=$2 project=$3 file=$4 script=$5
    shift 5
    rm -rf "$home/.config/flint" "$home/.local/state/flint" "$home/Library/Application Support/flint"
    mkdir -p "$home/.config/flint"
    {
        printf '[ui]\ntheme = %s\nfollow_system = false\n' "$theme"
        for l in "$@"; do case $l in ui.*) printf '%s\n' "${l#ui.}" ;; esac; done
        printf '[editor]\ncursor_blink = false\n'
        for l in "$@"; do case $l in editor.*) printf '%s\n' "${l#editor.}" ;; esac; done
        printf '[files]\nrestore_session = false\n[updates]\ncheck = false\n'
    } > "$home/.config/flint/config"
    sed "s|@OUT@|$work/$name.ppm|" "tools/shots/scripts/$script" > "$work/$name.rsc"
    (cd "$project" && HOME=$home XDG_CONFIG_HOME=$home/.config XDG_STATE_HOME=$home/.local/state \
        SHELL=/bin/zsh "$bin" "$project" $file --headless 2560x1600 --scale 2 --script "$work/$name.rsc" \
        >/dev/null 2>&1) || true
    if [ -s "$work/$name.ppm" ]; then
        sips -s format png "$work/$name.ppm" --out "$work/$name.png" >/dev/null
        sips --resampleWidth 1600 "$work/$name.png" --out "$root/docs/screenshots/$name.png" >/dev/null
        echo "docs/screenshots/$name.png"
    else
        echo "shot $name failed" >&2
    fi
}
r=$repo
shoot hero flint-dark "$r" src/app/wrap.s hero.rsc
shoot hero-light flint-light "$r" src/app/wrap.s hero.rsc
shoot agents flint-dark "$r" src/app/agents.s agents.rsc
shoot terminal flint-dark "$r" src/app/wrap.s terminal.rsc ui.agents_panel=false
shoot git flint-dark "$r" src/app/wrap.s git.rsc ui.agents_panel=false
shoot diff flint-dark "$r" src/app/wrap.s diff.rsc ui.agents_panel=false
shoot palette flint-dark "$r" src/app/wrap.s palette.rsc ui.agents_panel=false
shoot quickopen flint-dark "$r" src/app/wrap.s quickopen.rsc ui.agents_panel=false
shoot search flint-dark "$r" src/app/wrap.s search.rsc ui.agents_panel=false
shoot settings flint-dark "$r" src/app/wrap.s settings.rsc ui.agents_panel=false
shoot theme-tokyo-night tokyo-night "$home/shop" src/main.rs gallery.rsc ui.agents_panel=false
shoot theme-catppuccin-mocha catppuccin-mocha "$home/shop" api/app.py gallery.rsc ui.agents_panel=false
shoot theme-gruvbox-dark gruvbox-dark "$home/shop" cmd/server/main.go gallery.rsc ui.agents_panel=false
shoot theme-github-light github-light "$home/shop" web/App.tsx gallery.rsc ui.agents_panel=false
