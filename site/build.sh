#!/bin/sh
# Builds the website into OUT: the page, the README's screenshots (docs/screenshots) as img/, the
# icon and the built-in font. GitHub Pages serves it (.github/workflows/pages.yml).
# usage: site/build.sh OUT
set -eu
cd "$(dirname "$0")/.."
out=${1:?usage: site/build.sh OUT}
rm -rf "$out"
mkdir -p "$out/img" "$out/fonts"
cp site/index.html site/style.css site/site.js "$out/"
cp docs/screenshots/*.png "$out/img/"
cp assets/icons/flint.svg "$out/img/"
cp assets/fonts/IosevkaFixed-Regular.ttf assets/fonts/LICENSE-Iosevka.md "$out/fonts/"
touch "$out/.nojekyll"
echo "site in $out"
