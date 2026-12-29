#!/bin/sh
# builds test binaries and compares their output with tests/data/*.expected
cd "$(dirname "$0")/.."
./build.sh test || exit 1
fail=0
tmp=$(mktemp) || exit 1
trap 'rm -f "$tmp"' EXIT HUP INT TERM
check() { # name cmd...
    name=$1; shift
    if "$@" > "$tmp" 2>&1 && cmp -s "$tmp" "tests/data/$name.expected"; then
        echo "ok   $name"
    else
        echo "FAIL $name"; fail=1
    fi
}
# suite CMD...: a test suite. FLINT_TEST_JOBS=N (N > 1) queues it to run with N workers at the end
#   (tests/parallel.py); otherwise it runs here, in order. Suites that share something with the rest
#   of the machine (the clipboard, windows and focus, the keychain, a fixed port, Finder or the desktop)
#   or that measure time (stress.py) are not wrapped and always run alone.
jobs=${FLINT_TEST_JOBS:-1}
queue=
if [ "$jobs" -gt 1 ] 2>/dev/null; then
    queue=$(mktemp) || exit 1
    trap 'rm -f "$tmp" "$queue"' EXIT HUP INT TERM
fi
suite() {
    if [ -n "$queue" ]; then printf '%s\n' "$*" >> "$queue"; else "$@" || fail=1; fi
}
check keymap-names-us-ru build/xkb_test tests/data/keymap-names-us-ru.txt
check keymap-gnome-us build/xkb_test tests/data/keymap-gnome-us.txt
check keymap-pl-intl build/xkb_test tests/data/keymap-pl-intl.txt
check doc build/doc_test
check doc-language build/doc_language_test
check doc-language-choice build/doc_language_choice_test
check doc-selections build/doc_selections_test
check doc-multi-edit build/doc_multi_edit_test
check doc-batch build/doc_batch_test
check doc-batch-guard build/doc_batch_guard_test
check editor-multi-type build/editor_multi_type_test
check editor-multi-newline build/editor_multi_newline_test
check editor-multi-delete build/editor_multi_delete_test
check editor-multi-tab build/editor_multi_tab_test
check clipboard-write build/clipboard_write_test
check clipboard-wire build/clipboard_wire_test
check clipboard-metadata build/clipboard_metadata_test
check clipboard-context build/clipboard_context_test
check clipboard-paste-queue build/clipboard_paste_queue_test
if [ "$(uname -s)" = Darwin ]; then
    check mac-clipboard-read build/mac_clipboard_read_test
    check mac-clipboard-metadata build/mac_clipboard_metadata_test
    check mac-clipboard-kinds build/mac_clipboard_kinds_test   # phase 4 tasks 4, 5: files, images, drops
    if python3 tests/mac-clipboard-metadata.py; then :; else fail=1; fi
fi
if [ "$(uname -s)" = Linux ]; then
    if python3 tests/clipboard-faults.py; then :; else fail=1; fi
    check x11-wire build/x11_wire_test
    check x11-paste build/x11_paste_test
    check x11-string build/x11_string_test
    check x11-send build/x11_send_test
    check x11-metadata build/x11_metadata_test
    check ctext build/ctext_test
    check wayland-paste build/wayland_paste_test
    check wayland-send build/wayland_send_test
    check wayland-metadata build/wayland_metadata_test
    check clipboard-async build/clipboard_async_test
    if [ -f /usr/share/fonts/truetype/nanum/NanumGothicCoding.ttf ]; then
        check font-fallback build/font_fallback_test
    else
        echo "skip font-fallback (needs fonts-nanum)"
    fi
fi
check editor-clipboard build/editor_clipboard_test
check editor-paste build/editor_paste_test
check snippet build/snippet_test
check snippet-choice build/snippet_choice_test
check snippet-unicode build/snippet_unicode_test
check snippet-regex build/snippet_regex_test
check snippet-regex-state build/snippet_regex_state_test
check snippet-regex-scope build/snippet_regex_scope_test
check snippet-regex-match build/snippet_regex_match_test
check snippet-regex-limits build/snippet_regex_limits_test
check snippet-replacement build/snippet_replacement_test
check snippet-case build/snippet_case_test
check snippet-case-api build/snippet_case_api_test
check snippet-transform build/snippet_transform_test
check snippet-transform-api build/snippet_transform_api_test
check snippet-transform-indent build/snippet_transform_indent_test
check snippet-transform-payload build/snippet_transform_payload_test
check snippet-indent-capture build/snippet_indent_capture_test
check snippet-transform-leave build/snippet_transform_leave_test
check snippet-base64 build/snippet_base64_test
check config env XDG_CONFIG_HOME=tests/data/config-reload build/config_test
check ext-settings-target env XDG_CONFIG_HOME=tests/data/ext-settings-target build/ext_settings_target_test
check ext-send build/ext_send_test
suite python3 tests/ext-flush.py
suite python3 tests/ext-events.py --negative-controls
suite python3 tests/ext-pending-commands.py
suite python3 tests/ext-pending-owner.py
suite python3 tests/file-read-limited.py
suite python3 tests/dir-scan.py
check config-strings build/config_strings_test
check keys build/keys_test
check ui-clip build/ui_clip_test
check fill build/fill_test
check memmove build/memmove_test
suite python3 tests/mem-try.py
suite python3 tests/mem-helpers.py
check syntax build/syntax_test
check syntax-word build/grammar_test --try tests/data/region-word.syn tests/data/region-word.txt
# (a home of no themes: the user's own would be listed after the built-in ones)
check themes env HOME=/nonexistent XDG_CONFIG_HOME=/nonexistent build/theme_test
check term build/term_test
check diff build/diff_test
# agents: connections to a long-lived child (agent_conn.s)
for s in exit stderr spawnfail echo fill stop linger bigline biglinenl watchfull watchlate guard reopen breaklast; do
    check agent-conn-$s build/agent_conn_test $s tests/scripts/fake-agent.py
done
# debugger: the JSON builder and parser
check json build/json_test
check sha1 build/sha1_test
check base64 build/base64_test   # phase 4 task 2: attachments' encoder
check urilist build/urilist_test   # phase 4 tasks 4, 5: text/uri-list as paths (X11, Wayland)
check mention build/mention_test   # phase 4 task 7: mentions, against the extension's own rules
check images build/image_test $(ls tests/data/images/* | LC_ALL=C sort)
check thumbhdr build/thumbhdr_test $(ls tests/data/images/* | LC_ALL=C sort)   # phase 4 task 6: Base64, headers
suite python3 tests/image-fuzz.py 1 20
check cpu build/cpu_test
check cols build/cols_test
check icon-guard build/icon_guard_test   # bad icon sizes draw nothing (the 0.20.0 chip x crash)
check textarea build/textarea_test
check strfind build/str_test tests/data/strfind.txt
check versions build/update_test tests/data/versions.txt
python3 tests/mac-package.py || fail=1
python3 tests/windows-package.py || fail=1
suite python3 tests/installer-unicode.py
suite python3 tests/install-command.py
suite python3 tools/ci-changes.py --self-test
check paths build/path_test tests/data/paths.txt
check urls build/url_test tests/data/urls.txt
check grammars env HOME=/nonexistent XDG_CONFIG_HOME=tests/data/config build/grammar_test tests/data/detect.txt tests/data/samples
dups=$(grep -h '^files' runtime/syntax/*.syn | sed 's/^files *= *//' | tr ' ' '\n' | grep -v '^$' | sort | uniq -d)
if [ -z "$dups" ]; then echo "ok   grammar-patterns"; else echo "FAIL grammar-patterns: $dups"; fail=1; fi
check prefix-tag build/grammar_test --try tests/data/prefix-tag.syn tests/data/prefix-tag.txt
check fileicons env HOME=/nonexistent XDG_CONFIG_HOME=tests/data/fileicons-config build/fileicon_test tests/data/fileicons.txt
if [ "$(build/flint --version)" = "flint $(cat VERSION)" ]; then echo "ok   version"; else echo "FAIL version"; fail=1; fi
suite python3 tests/palette-scroll.py
suite python3 tests/commit-wrap.py
suite python3 tests/git-reset.py
suite python3 tests/git-untracked.py
suite python3 tests/git-fsmonitor.py
suite python3 tests/git-trust.py
suite python3 tests/live-reload.py
suite python3 tests/tooltips.py
suite python3 tests/terminal-tabs.py
suite python3 tests/terminal-panel.py
suite python3 tests/terminal-keys.py
suite python3 tests/terminal-links.py
suite python3 tests/terminals.py       # tasks and terminals: programs' tabs, run-as-user approval
suite python3 tests/task-patterns.py   # tasks and terminals: patterns, matchers, the Problems store
suite python3 tests/terminals-feature.py   # tasks and terminals: the terminals feature
suite python3 tests/tasks.py           # tasks and terminals: the tasks feature and commands
suite python3 tests/project-tasks.py   # the project's own tasks: tasks.ini, launch.ini, detection, the Run sidebar
suite python3 tests/code-tools.py      # the Formatters & Linters page, code-tools, provider-default
python3 tests/new-window.py || fail=1
python3 tests/file-launch.py || fail=1
suite python3 tests/readonly-save.py
suite python3 tests/save.py
suite python3 tests/save-actions.py
suite python3 tests/reopen-tab.py
python3 tests/focused-zoom.py || fail=1
suite python3 tests/acp.py   # ACP agents against the fake: thread, permission, changes, comments
suite python3 tests/agent-terminal.py   # terminal threads in the agents panel: a shell, [terminal]'s settings, the editor's context
suite python3 tests/acp-local.py   # a local model through an OpenAI-compatible API, against tests/scripts/fake-openai.py
suite python3 tests/acp-registry.py   # the ACP registry's Add an agent page: rows, filters, Add, downloads
suite python3 tests/claude-bridge.py   # claude in flint's terminal: the bridge and its tools
suite python3 tests/ext-agents.py
suite python3 tests/ext-review.py
suite python3 tests/ext-tools.py
suite python3 tests/ext-prompts.py
sh tests/files.sh || fail=1
sh tests/update.sh || fail=1
python3 tests/commit-ai.py || fail=1
python3 tests/acp-once.py || fail=1      # a request to the default agent with no thread
python3 tests/ghost-ai.py || fail=1      # inline suggestions from the default agent
python3 tests/ai-off.py || fail=1        # [ai] enabled = false
sh tests/detach.sh || fail=1
sh tests/blink.sh || fail=1
suite python3 tests/field-blink.py
sh tests/session.sh || fail=1
python3 tests/window-state.py || fail=1
python3 tests/desktop-ux.py || fail=1
python3 tests/mac-launch.py || fail=1
python3 tests/x11-auth.py || fail=1
python3 tests/linux-clipboard.py || fail=1
python3 tests/wayland-clipboard.py || fail=1
python3 tests/linux-clip-kinds.py || fail=1     # phase 4 tasks 4, 5: X11 TARGETS, uri-list, PNG, XDND
python3 tests/wayland-clip-kinds.py || fail=1   # phase 4 task 4: the Wayland offer's kinds
suite python3 tests/explorer-delete.py
suite python3 tests/explorer-create.py
suite python3 tests/explorer-tabs.py
suite python3 tests/settings-ui.py
suite python3 tests/settings-search.py
python3 tests/appearance.py || fail=1
suite python3 tests/editor-matrix.py
suite python3 tests/editor-hscroll.py
suite python3 tests/multicursor.py
suite python3 tests/multicursor-vim.py
suite python3 tests/splitter.py
suite python3 tests/scroll-sensitivity.py
python3 tests/window-focus.py || fail=1
suite python3 tests/new-tab.py
suite python3 tests/tab-drag.py
suite python3 tests/tab-pin.py
suite python3 tests/tab-view.py
suite python3 tests/terminal-font.py
suite python3 tests/shift-wheel.py
python3 tests/stress.py || fail=1
suite python3 tests/ext-host.py
suite python3 tests/ext-commands.py
# resources, workspaces, secrets and lifecycle
suite python3 tests/ext-lifecycle.py
python3 tests/ext-secrets.py || fail=1
suite python3 tests/ext-vdoc.py
python3 tests/ext-urls.py || fail=1
suite python3 tests/ext-files.py
suite python3 tests/ext-settings-scoped.py
suite python3 tests/workspace-folders.py
# contributions and commands
suite python3 tests/when.py
suite python3 tests/ext-command-args.py
suite python3 tests/ext-run-command.py
suite python3 tests/keys-chords.py
suite python3 tests/keymap-import.py
suite python3 tests/edmotion.py
suite python3 tests/ext-menus.py
suite python3 tests/ext-status-items.py
suite python3 tests/ext-sdk-commands.py
suite python3 tests/langconf.py
suite python3 tests/icon-themes.py
suite python3 tests/ext-contrib-page.py
# source control: Git data, commit messages, quick diff, version control panels
suite python3 tests/ext-scm.py
suite python3 tests/new-extension.py   # flint new-extension and Extensions: New Extension…
suite python3 tests/submit-extension.py   # flint submit-extension and Extensions: Submit to Index…
# editor presentation
python3 tests/inc-names.py > /dev/null || { python3 tests/inc-names.py; fail=1; }
python3 tests/ctl-names.py > /dev/null || { python3 tests/ctl-names.py; fail=1; }
python3 tests/enum-values.py --negative-control > /dev/null || { python3 tests/enum-values.py --negative-control; fail=1; }
python3 tests/asm-pitfalls.py --negative-control > /dev/null || { python3 tests/asm-pitfalls.py --negative-control; fail=1; }
check edtape build/edtape_test
suite python3 tests/presentation.py
suite python3 tests/folding.py
suite python3 tests/semantic.py
suite python3 tests/hints.py
suite python3 tests/lens.py
suite python3 tests/highlights.py
suite python3 tests/colors.py
suite python3 tests/ghost.py
suite python3 tests/ext-snapshots.py
suite python3 tests/snippets.py
suite python3 tests/snippet-variants.py
suite python3 tests/snippet-transforms.py
suite python3 tests/snippet-choices.py
suite python3 tests/snippet-final.py
suite python3 tests/snippet-context.py
suite python3 tests/ext-providers.py
suite python3 tests/ext-language.py
suite python3 tests/ext-selections.py
suite python3 tests/ext-scheduling.py
suite python3 tests/ext-watch.py
suite python3 tests/ext-watch-native.py
suite python3 tests/ext-boundaries.py
suite python3 tests/ext-confine.py
suite python3 tests/ext-ui.py
# notebooks and custom editors (wider parity A, B)
suite python3 tests/ext-notebooks.py
suite python3 tests/ext-editors.py
# extension management: versions, roll back, updates, removal, development installs
suite python3 tests/ext-updates.py
suite python3 tests/ext-remove-clean.py
suite python3 tests/ext-dev-install.py
suite python3 tests/ext-browse.py
suite python3 tests/ext-packs.py
suite python3 tests/ext-data.py
# views group: places, retained trees, logs, tabs
suite python3 tests/ext-views-tree.py
suite python3 tests/ext-views-log.py
suite python3 tests/ext-notify.py
suite python3 tests/ext-views-picture.py
suite python3 tests/markdown.py
suite python3 tests/ext-views-form.py
suite python3 tests/ext-views-table.py
suite python3 tests/ext-quick.py
suite python3 tests/ext-views-doc.py
suite python3 tests/ext-fuzz.py 1 4
# debugger (DAP client) with the fake adapter tests/dap/fakedap.py
for t in debug-launch debug-framing debug-config debug-breakpoints debug-step debug-lifetime debug-view debug-gutter debug-transport debug-terminal debug-feature debug-tasks debug-review debug-sessions debug-questions debug-variables debug-configs debug-threads debug-remote debug-real; do
    suite python3 tests/$t.py
done
# testing: the test explorer (feature "tests")
suite python3 tests/testing.py
suite python3 tests/testing-real.py   # skips without TESTS_DIR (a flint-editor/tests checkout)
# WebAssembly extension host (src/wasm): the core spec suite needs wabt's wast2json
if command -v wast2json >/dev/null; then python3 tests/wasm-spec.py || fail=1; else echo "skip wasm-spec (no wast2json)"; fi
suite python3 tests/wasm-host.py
suite python3 tests/wasm-wasi.py
suite python3 tests/wasm-fuzz.py 1 2 --count 100
# language features: the query engine, completion items, code actions, rename and formatting,
# file diagnostics, the Results panel and hierarchies, the peek view, the hover card, selection
# ranges, workspace symbols, document links
for t in langfeat-query complete-items complete-triggers code-actions rename-format file-diagnostics results peek hover-query \
         selection-ranges workspace-symbols document-links definition-link; do
    suite python3 tests/$t.py
done
suite python3 tests/langfeat-real.py
# workspace edits and the editor model: transactions, disk edits, file operations
suite python3 tests/wsedit.py
suite python3 tests/ext-reveal.py
suite python3 tests/ext-linked.py
if [ "$(uname -s)" = Darwin ] || command -v strace >/dev/null; then
    status=0
    sh tests/file-faults.sh || status=$?
    [ "$status" = 0 ] || [ "$status" = 77 ] || fail=1
fi
[ -x tests/ui.sh ] && { tests/ui.sh || fail=1; }
if [ -n "$queue" ]; then
    python3 tests/parallel.py -j "$jobs" "$queue" || fail=1
fi
exit $fail
