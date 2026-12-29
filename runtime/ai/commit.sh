#!/bin/sh
# Bundled commit-message helper: the bounded diff a commit message is written from. flint hands it
# to the default agent (acp_once.s) or to a commit-message extension; nothing here talks to a model.
# Only stdout is a protocol: the diff, or one line saying why there is none (exit 1).
set -eu
umask 077
exec 2>/dev/null
fail() { printf '%s\n' "$*"; exit 1; }
action=${FLINT_AI_ACTION:-diff}
provider=${FLINT_AI_PROVIDER:-off}
repo=${FLINT_AI_REPO:-}
[ "$provider" != off ] || { echo 'AI commit messages are off.'; exit 0; }
[ "$action" = diff ] || fail 'Unknown action.'
# GUI launches often have a minimal PATH. Do not source shell startup files.
PATH="${PATH:-/usr/bin:/bin}:/opt/homebrew/bin:/usr/local/bin"
export PATH
work=$(mktemp -d "${TMPDIR:-/tmp}/flint-ai.XXXXXXXX") || fail 'Cannot create a private temporary directory.'
trap 'rm -rf "$work"' EXIT
trap 'exit 130' HUP INT TERM
[ -n "$repo" ] || fail 'Open a Git repository first.'
# No git environment from the parent may change the selected repository/index.
unset GIT_INDEX_FILE GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
git_at() { git -C "$repo" -c core.fsmonitor=false -c core.hooksPath=/dev/null "$@"; }
[ -z "$(git_at ls-files -u)" ] || fail 'Resolve merge conflicts before generating a message.'
git_at diff --cached --quiet --exit-code && staged=0 || staged=$?
[ "$staged" -le 1 ] || fail 'Cannot read the Git index.'
if [ "$staged" = 1 ]; then
    git_at diff --cached --no-ext-diff --no-textconv --no-color --stat --patch --unified=3 > "$work/diff" || fail 'Cannot read staged changes.'
else
    # A separate index models Commit All, including untracked files and unborn HEAD.
    GIT_INDEX_FILE=$work/index git_at read-tree HEAD 2>/dev/null || GIT_INDEX_FILE=$work/index git_at read-tree --empty
    GIT_INDEX_FILE=$work/index git_at add -A -- . || fail 'Cannot read changes for Commit All.'
    GIT_INDEX_FILE=$work/index git_at diff --cached --no-ext-diff --no-textconv --no-color --stat --patch --unified=3 > "$work/diff" || fail 'Cannot read changes.'
fi
[ -s "$work/diff" ] || fail 'No changes to summarize.'
head -c 16000 "$work/diff"
[ "$(wc -c < "$work/diff")" -le 16000 ] || printf '\n[Diff truncated to 16000 bytes.]\n'
