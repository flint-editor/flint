# Mermaid diagrams for file previews (src/app/mermaid.s): one diagram drawn to a PNG, run as
#   sh -c "$script" flint-mermaid RENDERER IN PNG ERR BG FG ACCENT BORDER MUTED CODE_BG WIDTH SCALE
# RENDERER is mmdc (the official Mermaid CLI: mermaid.js in headless Chrome) or mmdr (a native
# renderer). The colors are the theme's (#rrggbb): the diagram is drawn in them on BG. The PNG is
# drawn in the screen's pixels, shown as it is (not scaled, so its text stays sharp): the diagram's
# size times SCALE (the window's scale, percent), made smaller to fit WIDTH pixels (the preview's
# text; 0: no limit) and 4096 a side (what a preview shows); written whole (a temporary file
# renamed) and ERR removed; when it cannot be drawn
# ERR says why (the renderer's own message, or how to install it) and there is no PNG.
r=$1 in=$2 out=$3 err=$4 bg=$5 fg=$6 accent=$7 border=$8 muted=$9
shift 9
codebg=$1 width=${2:-0} pct=${3:-200}
# flint started from the Dock has launchd's PATH: the places renderers and node are installed
PATH="$PATH:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/.volta/bin"
for d in "$HOME"/.nvm/versions/node/*/bin; do [ -d "$d" ] && PATH="$PATH:$d"; done
export PATH
base=${out%.png}
tmp=$base.tmp.png
log=$base.log           # the renderer's messages while it runs; ERR only once it has failed
fail() { printf '%s\n' "$1" | sed '/^[[:space:]]*$/d' > "$err"; rm -f "$tmp" "$log" "$base.svg" "$base.json" "$base.pp.json"; exit 1; }

# mix A B AMOUNT: AMOUNT of color B over color A
mix() {
    awk -v a="$1" -v b="$2" -v t="$3" 'function h(s, i) { return index("0123456789abcdef", tolower(substr(s, i, 1))) - 1 }
    function c(s, i) { return h(s, i) * 16 + h(s, i + 1) }
    BEGIN { printf "#%02x%02x%02x", c(a,2)+(c(b,2)-c(a,2))*t, c(a,4)+(c(b,4)-c(a,4))*t, c(a,6)+(c(b,6)-c(a,6))*t }'
}
node=$(mix "$bg" "$fg" 0.06)
vars="\"background\":\"$bg\",\"mainBkg\":\"$node\",\"primaryColor\":\"$node\",\"primaryTextColor\":\"$fg\",\
\"primaryBorderColor\":\"$(mix "$accent" "$bg" 0.15)\",\"secondaryColor\":\"$(mix "$bg" "$fg" 0.09)\",\
\"secondaryTextColor\":\"$fg\",\"secondaryBorderColor\":\"$border\",\"tertiaryColor\":\"$codebg\",\
\"tertiaryTextColor\":\"$fg\",\"tertiaryBorderColor\":\"$border\",\"lineColor\":\"$(mix "$fg" "$bg" 0.35)\",\
\"textColor\":\"$fg\",\"edgeLabelBackground\":\"$bg\",\"clusterBkg\":\"$(mix "$bg" "$fg" 0.03)\",\
\"clusterBorder\":\"$(mix "$fg" "$bg" 0.7)\",\"titleColor\":\"$fg\",\"noteBkgColor\":\"$codebg\",\
\"noteTextColor\":\"$fg\",\"noteBorderColor\":\"$muted\",\"actorBkg\":\"$node\",\
\"actorBorder\":\"$(mix "$accent" "$bg" 0.15)\",\"actorTextColor\":\"$fg\",\"actorLineColor\":\"$muted\",\
\"signalColor\":\"$(mix "$fg" "$bg" 0.2)\",\"signalTextColor\":\"$fg\",\"labelBoxBkgColor\":\"$node\",\
\"labelTextColor\":\"$fg\",\"loopTextColor\":\"$fg\",\"fontFamily\":\"Helvetica Neue, Helvetica, Arial, sans-serif\",\
\"fontSize\":14"
# wider than mmdr's 50/50, which loops edges around tight boxes
flow='"flowchart":{"nodeSpacing":70,"rankSpacing":90}'

# scale W H: the window's scale, less when the width would pass WIDTH (two pixels spare: a renderer
# may round up) or a side 4096 pixels
scale() {
    awk -v w="$1" -v h="$2" -v max="$width" -v pct="$pct" 'BEGIN { s = pct / 100; if (s <= 0) s = 2
        if (max > 0 && w * s > max - 2) s = (max - 2) / w
        m = (w > h ? w : h); if (m * s > 4096) s = 4096 / m
        if (s < 0.05) s = 0.05; printf "%.5f", s }'
}

case $r in
mmdr)
    command -v mmdr >/dev/null 2>&1 || fail "mmdr isn't installed: cargo install mermaid-rs-renderer"
    printf '{"themeVariables":{%s},%s}' "$vars" "$flow" > "$base.json"
    size=$(mmdr -i "$in" -c "$base.json" --size 2>"$log") || fail "$(sed 's/^error: //' "$log")"
    w=$(printf '%s' "$size" | sed -n 's/.*"width": *\([0-9.]*\).*/\1/p' | head -1)
    h=$(printf '%s' "$size" | sed -n 's/.*"height": *\([0-9.]*\).*/\1/p' | head -1)
    [ -n "$w" ] && [ -n "$h" ] || fail "mmdr gave no size"
    s=$(scale "$w" "$h")
    W=$(awk -v w="$w" -v s="$s" 'BEGIN { printf "%d", w * s }')
    H=$(awk -v h="$h" -v s="$s" 'BEGIN { printf "%d", h * s }')
    mmdr -i "$in" -c "$base.json" -e png -o "$tmp" -w "$W" -H "$H" 2>"$log" || fail "$(sed 's/^error: //' "$log")"
    ;;
*)
    command -v mmdc >/dev/null 2>&1 || fail "mmdc isn't installed: npm install -g @mermaid-js/mermaid-cli"
    command -v node >/dev/null 2>&1 || fail "mmdc needs node, which isn't on the PATH"
    printf '{"theme":"base","themeVariables":{%s},%s}' "$vars" "$flow" > "$base.json"
    # puppeteer's own Chrome when it has one downloaded, else its default
    p=
    chrome=$(ls -d "$HOME"/.cache/puppeteer/chrome-headless-shell/*/*/chrome-headless-shell 2>/dev/null | sort | tail -1)
    if [ -n "$chrome" ]; then
        printf '{"executablePath":"%s","headless":"shell"}' "$chrome" > "$base.pp.json"
        p="-p $base.pp.json"
    fi
    # its size first (a wide diagram is squeezed into 800 pixels unless --size names its longest side)
    # shellcheck disable=SC2086
    mmdc -q -i "$in" -o "$base.svg" -c "$base.json" -b "$bg" $p 2>"$log" ||
        fail "$(grep -v '^ *at \|mermaid-cli-intercept' "$log" | sed 's/^Error: //' | head -6)"
    # the first viewBox is the diagram's (its arrowheads' markers have their own after it)
    box=$(grep -o 'viewBox="[^"]*"' "$base.svg" | head -1 | awk -F'[" ]+' '{ print $4, $5 }')
    w=${box% *} h=${box#* }
    [ -n "$box" ] || fail "mmdc gave an SVG without a size"
    s=$(scale "$w" "$h")
    m=$(awk -v w="$w" -v h="$h" 'BEGIN { printf "%d", (w > h ? w : h) + 1 }')
    # shellcheck disable=SC2086
    mmdc -q -i "$in" -o "$tmp" -c "$base.json" -b "$bg" --size "$m" -s "$s" $p 2>"$log" ||
        fail "$(grep -v '^ *at \|mermaid-cli-intercept' "$log" | sed 's/^Error: //' | head -6)"
    rm -f "$base.svg"
    ;;
esac
[ -s "$tmp" ] || fail "$r wrote no picture"
mv -f "$tmp" "$out"
rm -f "$err" "$log" "$base.json" "$base.pp.json"
