#!/bin/sh
# usage: tools/install.sh [prefix]   (default ~/.local; builds a release binary first)
set -e
cd "$(dirname "$0")/.."
prefix=${1:-$HOME/.local}
if [ "$(uname -s)" = Darwin ]; then
    # flint.app into /Applications (~/Applications when that is not writable), flint into prefix/bin;
    # the bundle is build/flint.app and its program keeps the name flint
    ./build.sh release
    apps=/Applications
    [ -w "$apps" ] || apps=$HOME/Applications
    mkdir -p "$apps" "$prefix/bin"
    rm -rf "$apps/flint.app"
    cp -R build/flint.app "$apps/flint.app"
    printf '#!/bin/sh\nexec "%s/flint.app/Contents/MacOS/flint" "$@"\n' "$apps" > "$prefix/bin/flint"
    chmod 755 "$prefix/bin/flint"
    echo "installed $apps/flint.app and $prefix/bin/flint"
    exit 0
fi
./build.sh release
install -Dm755 build/flint "$prefix/bin/flint"
install -Dm644 assets/flint.desktop "$prefix/share/applications/flint.desktop"
install -Dm644 assets/flint-url-handler.desktop "$prefix/share/applications/flint-url-handler.desktop"
install -Dm644 assets/icons/flint.svg "$prefix/share/icons/hicolor/scalable/apps/flint.svg"
command -v update-desktop-database >/dev/null && update-desktop-database -q "$prefix/share/applications" || true
# flint://file/ links, unless another program handles them, or the desktop cannot see the prefix's
# entries: xdg-mime resolves desktop IDs through XDG_DATA_HOME and XDG_DATA_DIRS
case ":${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}:" in
*":$prefix/share:"*) visible=yes ;;
*) visible=no ;;
esac
if [ "$visible" = yes ] && command -v xdg-mime >/dev/null &&
    [ -z "$(xdg-mime query default x-scheme-handler/flint 2>/dev/null)" ]; then
    xdg-mime default flint-url-handler.desktop x-scheme-handler/flint || true
fi
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -qtf "$prefix/share/icons/hicolor" 2>/dev/null || true
echo "installed to $prefix"
