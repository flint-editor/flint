# git changes tab: the work tree's changed files in one read-only diff tab, beside source control.
#   All files: every file's diff under its own header (a chevron folds it, Open file opens it);
#   one file: the selected file alone. Clicking a file in source control (here or in the history)
#   selects it: one file shows it, all files scrolls to it. Scrolling all files selects the file at
#   the top. [ and ] (or the toolbar's arrows) go to the previous and next file. [git] diff_files
#   keeps the choice.
#
#   Each file's diff is asked for in turn (git diff HEAD, or --no-index for an untracked file) and
#   kept in ch_raw; a render puts the files shown into one unified text, a file starting at a line
#   "\1path" (or "\2path" folded), which diffview_answer reads as a DK_FILE header. The list is
#   fetched again when git's status changes (g_git_ver).
#
#   Staging: each file's changes not staged (git diff -U0) are kept too, in ch_uraw. A hunk with any of
#   them in its lines stages those (git apply --cached --unidiff-zero); one without unstages itself
#   (git apply --cached -R); Restore takes it out of the work tree (git apply -R, with --index first).
.include "flint.inc"

.equ CF_path, 0                 # owned
.equ CF_len, 8
.equ CF_off, 16                 # its diff in ch_raw
.equ CF_end, 24
.equ CF_add, 32                 # u32 lines added
.equ CF_del, 36
.equ CF_line, 40                # u32 its header's line in the doc, -1 when not shown
.equ CF_flags, 44
.equ CF_sline, 48               # u32 its header's row side by side, -1 when not shown
.equ CF_uoff, 56                # its changes not staged (git diff -U0) in ch_uraw
.equ CF_uend, 64
.equ CF_SIZE, 72
.equ CFF_FOLDED, 1
.equ CH_MAX, 400                # files at most

.equ ID_CH, 0x5f2000            # + 0..7: the toolbar
.equ ID_CH_LINE, 0x5f2100       # + (line & 0x3f) * 8 + button: a header's or a hunk's buttons

.equ ACT_MODE, 1
.equ ACT_PREV, 2
.equ ACT_NEXT, 3
.equ ACT_FOLD, 4
.equ ACT_OPEN, 5
.equ ACT_LAYOUT, 6
.equ ACT_HSTAGE, 7              # a hunk (ch_arg its unified line)
.equ ACT_HUNSTAGE, 8
.equ ACT_HRESTORE, 9
.equ ACT_FSTAGE, 10             # a file (ch_arg its index)
.equ ACT_FUNSTAGE, 11
.equ ACT_FRESTORE, 12
.equ ACT_ALL, 13                # 0 stage all, 1 unstage all
.equ ACT_COMMIT, 14
.equ ACT_AREA, 15               # arg: AREA_*
.equ AREA_ALL, 0                # the work tree against HEAD
.equ AREA_STAGED, 1             # the index against HEAD (the source control's Staged Changes)
.equ AREA_UNSTAGED, 2           # the work tree against the index (its Changes)
.equ ACT_RETRY, 99              # restore: the work tree alone, the index differing

.data
.globl cfg_diff_files
cfg_diff_files: .long 0         # 0 all files, 1 one file
.globl cfg_diff_layout
cfg_diff_layout: .long 0        # 0 unified, 1 side by side

.bss
.p2align 3
ch_doc: .quad 0                 # the tab's document, or 0
ch_files: .zero VEC_SIZE        # CF
ch_new: .zero VEC_SIZE
ch_raw: .zero SB_SIZE
ch_tmp: .zero SB_SIZE
ch_lbl: .zero SB_SIZE
ch_idx: .quad 0                 # the file asked for
ch_seq: .quad 0
ch_rseq: .quad 0
ch_sel: .quad 0                 # owned path of the selected file, or 0
ch_arg: .quad 0
ch_one: .quad 0                 # one file: the index shown
ch_scrolled: .quad 0            # DOC_scrolly when last looked at
ch_ver: .long 0
ch_busy: .long 0
ch_want: .long 0                # scroll to the selected file after the next render
ch_act: .long 0
ch_add: .long 0
ch_del: .long 0
ch_side: .long 0                # source control shown beside
ch_moved: .long 0               # the view was scrolled to the selection this frame
ch_lmax: .long 0                # side by side: each side's largest line number
ch_rmax: .long 0
.p2align 3
ch_left: .quad 0                # side by side: the old and new sides, documents of their own
ch_right: .quad 0
ch_lsb: .zero SB_SIZE
ch_rsb: .zero SB_SIZE
ch_ldl: .zero VEC_SIZE
ch_rdl: .zero VEC_SIZE
ch_sync: .quad 0                # the sides' scroll when last made the same
ch_syncx: .quad 0
ch_umap: .zero VEC_SIZE         # side by side: per new side row, its unified line (u32, -1 none)
ch_lmap: .zero VEC_SIZE         # and per old side row
ch_uraw: .zero SB_SIZE          # each file's changes not staged
ch_patch: .zero SB_SIZE         # the patch being applied (git reads it as it runs)
hk_off: .quad 0                 # hunk_at: the hunk in ch_raw, the end of its file's header
hk_end: .quad 0
hk_hend: .quad 0
hk_ns: .long 0                  # its new lines: start, count
hk_nc: .long 0
ch_hover: .quad 0               # the unified line of the hunk under the pointer, the last frame
ch_hover_new: .quad 0           # this frame's
ch_rdoc: .quad 0                # changes_line_extra: the row drawn
bk_off: .quad 0                 # block_at: the block's lines in ch_raw
bk_end: .quad 0
bk_os: .long 0                  # its old lines: start, count
bk_oc: .long 0
ch_area: .long 0                # AREA_*: which changes the tab shows
ch_pon: .long 0                 # the hovered block's first row was drawn this frame, at ch_py
ch_py: .long 0
ch_rrow: .quad 0
ch_ry: .long 0
ch_rh: .long 0
ch_phase: .long 0               # fetching: 0 the diff, 1 the changes not staged
ch_applying: .long 0

.text

# FN git_show_changes(path ptr, len): the changes tab, with that file selected (len 0: as it was)
FN git_show_changes
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    cmp dword ptr [rip + g_git_on], 0
    je 9f
    test r13, r13
    jz 1f
    mov rdi, r12
    mov rsi, r13
    call set_sel
    mov dword ptr [rip + ch_want], 1
1:  mov rbx, [rip + ch_doc]
    test rbx, rbx
    jnz 2f
    call create_tab
    mov dword ptr [rip + ch_want], 1
    call fetch
    jmp 9f
2:  mov rdi, rbx
    call tab_of
    test rax, rax
    js 9f
    mov rdi, rax
    call app_activate_tab
    cmp dword ptr [rip + ch_busy], 0
    jne 9f
    test r13, r13
    jz 9f
    cmp dword ptr [rip + cfg_diff_files], 0
    je 3f
    call render
    jmp 9f
3:  call scroll_to_sel
9:  EPILOGUE

# FN git_show_changes_abs(path cstr) -> eax 1 shown: the changes tab, all of them, with the file of that
#   absolute path selected; 0 (nothing done) with git off or a path outside the work tree
FN git_show_changes_abs
    PROLOGUE
    mov rbx, rdi
    xor eax, eax
    cmp dword ptr [rip + g_git_on], 0
    je 9f
    mov r12, [rip + g_git_root]
    test r12, r12
    jz 8f
    mov r13, [rip + g_git_rootlen]
    mov rdi, rbx
    call strlen
    mov r14, rax
    cmp r14, r13
    jbe 8f
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r12
    mov rcx, r13
    call str_starts
    test eax, eax
    jz 8f
    cmp byte ptr [rbx + r13], '/'
    jne 8f
    lea rdi, [rbx + r13 + 1]
    mov rsi, r14
    sub rsi, r13
    dec rsi
    mov edx, -1                 # (no group: every change)
    call git_show_changes_in
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
9:  EPILOGUE

# FN git_show_changes_in(path, len, group): git_show_changes, with the changes of the source control's
#   group the file was clicked in: GG_STAGED those staged, GG_CHANGES those not staged
FN git_show_changes_in
    mov eax, AREA_STAGED
    cmp edx, GG_STAGED
    je 1f
    mov eax, AREA_UNSTAGED
    cmp edx, GG_CHANGES
    je 1f
    xor eax, eax
1:  push rdi
    push rsi
    mov edi, eax
    call set_area
    pop rsi
    pop rdi
    jmp git_show_changes

# set_area(area): the tab shows those changes, asked of git again when they are others
set_area:
    cmp [rip + ch_area], edi
    je 9f
    mov [rip + ch_area], edi
    cmp qword ptr [rip + ch_doc], 0
    je 9f
    cmp dword ptr [rip + ch_busy], 0
    jne 8f
    sub rsp, 8
    mov dword ptr [rip + ch_want], 1
    call fetch
    add rsp, 8
9:  ret
8:  mov dword ptr [rip + ch_ver], -1    # git is busy: changes_tick asks again when it is done
    ret

# FN cmd_git_all_changes(): Git: Show All Changes
FN cmd_git_all_changes
    push rax
    xor edi, edi
    call set_area
    pop rax
    xor edi, edi
    xor esi, esi
    jmp git_show_changes

# FN changes_gone(): its document is being freed (diffview_free)
FN changes_gone
    mov qword ptr [rip + ch_doc], 0
    mov dword ptr [rip + ch_busy], 0
    inc qword ptr [rip + ch_seq]
    ret

# FN changes_active() -> eax 1 when the changes tab is the one shown
FN changes_active
    xor eax, eax
    mov rcx, [rip + ch_doc]
    test rcx, rcx
    jz 9f
    cmp rcx, [rip + g_doc]
    jne 9f
    mov rdi, [rip + g_tab_cur]
    test rdi, rdi
    js 9f
    imul rdi, rdi, TAB_SIZE
    add rdi, [rip + g_tabs + VEC_ptr]
    cmp qword ptr [rdi + TAB_kind], TAB_DOC
    jne 9f
    cmp [rdi + TAB_doc], rcx
    jne 9f
    mov eax, 1
9:  ret

# FN changes_selected(path cstr, group) -> eax 1 when it is the file selected in the changes tab shown,
#   in the group (GG_*) the tab shows
FN changes_selected
    push rbx
    mov rbx, rdi
    xor eax, eax
    cmp dword ptr [rip + ch_area], AREA_STAGED  # in the group the tab shows (esi GG_*)
    jne 1f
    cmp esi, GG_STAGED
    jne 9f
1:  cmp dword ptr [rip + ch_area], AREA_UNSTAGED
    jne 2f
    cmp esi, GG_CHANGES
    jne 9f
2:  call changes_active
    test eax, eax
    jz 9f
    xor eax, eax
    mov rsi, [rip + ch_sel]
    test rsi, rsi
    jz 9f
    mov rdi, rbx
    call strcmp_eq
9:  pop rbx
    ret

# set_sel(ptr, len): the selected file
set_sel:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov rdi, [rip + ch_sel]
    call mem_free
    mov rdi, rbx
    mov rsi, r12
    call mem_dup
    mov [rip + ch_sel], rax
    add rsp, 8
    pop r12
    pop rbx
    ret

# set_sel_i(index): the selected file by its place in the list
set_sel_i:
    imul rax, rdi, CF_SIZE
    add rax, [rip + ch_files + VEC_ptr]
    mov rdi, [rax + CF_path]
    mov rsi, [rax + CF_len]
    jmp set_sel

# sel_index() -> rax the selected file's index, or -1
sel_index:
    push rbx
    mov rdi, [rip + ch_sel]
    test rdi, rdi
    jz 8f
    call strlen
    mov rsi, rax
    mov rdi, [rip + ch_sel]
    lea rdx, [rip + ch_files]
    call find_in
    pop rbx
    ret
8:  mov rax, -1
    pop rbx
    ret

# find_in(ptr, len, vec) -> rax the index of the CF with that path, or -1
find_in:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    xor ebx, ebx
1:  cmp rbx, [r14 + VEC_len]
    jae 8f
    imul r15, rbx, CF_SIZE
    add r15, [r14 + VEC_ptr]
    cmp [r15 + CF_len], r13
    jne 2f
    mov rdi, [r15 + CF_path]
    mov rsi, r12
    mov rdx, r13
    call memeq
    test eax, eax
    jz 2f
    mov rax, rbx
    EPILOGUE
2:  inc rbx
    jmp 1b
8:  mov rax, -1
    EPILOGUE

# tab_of(doc) -> rax its tab's index, or -1
tab_of:
    xor eax, eax
1:  cmp rax, [rip + g_tabs + VEC_len]
    jae 8f
    imul rcx, rax, TAB_SIZE
    add rcx, [rip + g_tabs + VEC_ptr]
    cmp qword ptr [rcx + TAB_kind], TAB_DOC
    jne 2f
    cmp [rcx + TAB_doc], rdi
    je 9f
2:  inc rax
    jmp 1b
8:  mov rax, -1
9:  ret

# create_tab(): a new read-only diff document in a tab of its own
create_tab:
    PROLOGUE
    call doc_new
    mov r15, rax
    or dword ptr [r15 + DOC_flags], DF_READONLY
    mov edi, DV_SIZE
    call mem_alloc
    mov rbx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, DV_SIZE
    rep stosb
    mov dword ptr [rbx + DV_flags], DVF_CHANGES
    mov [r15 + DOC_diff], rbx
    lea rdi, [rip + .Ltitle]
    call strlen
    lea rdi, [rip + .Ltitle]
    mov rsi, rax
    call mem_dup
    mov [rbx + DV_name], rax
    mov [r15 + DOC_name], rax
    mov rdi, r15
    call doc_language_refresh
    mov [rip + ch_doc], r15
    mov rdi, r15
    mov esi, TAB_DOC
    call app_add_tab
    EPILOGUE

# ---------------- fetching ----------------

# fetch(): the changed files from source control's list, then each one's diff in turn
fetch:
    PROLOGUE 16
    mov eax, [rip + g_git_ver]
    mov [rip + ch_ver], eax
    inc qword ptr [rip + ch_seq]
    mov dword ptr [rip + ch_busy], 1
    call scm_list_vec
    mov r12, rax
    mov qword ptr [rip + ch_new + VEC_len], 0
    xor ebx, ebx
1:  cmp rbx, [r12 + VEC_len]
    jae 5f
    cmp qword ptr [rip + ch_new + VEC_len], CH_MAX
    jae 5f
    imul r13, rbx, GF_SIZE
    add r13, [r12 + VEC_ptr]
    mov rdi, [r13 + GF_path]
    call strlen
    mov r14, rax
    test r14, r14
    jz 4f
    mov rcx, [r13 + GF_path]
    cmp byte ptr [rcx + r14 - 1], '/'
    je 4f                       # an untracked folder has no diff of its own
    mov eax, [rip + ch_area]    # the group the tab shows
    cmp eax, AREA_STAGED
    jne 31f
    cmp dword ptr [r13 + GF_group], GG_STAGED
    jne 4f
31: cmp eax, AREA_UNSTAGED
    jne 32f
    cmp dword ptr [r13 + GF_group], GG_CHANGES
    jne 4f
32:
    mov rdi, [r13 + GF_path]
    mov rsi, r14
    lea rdx, [rip + ch_new]
    call find_in
    test rax, rax
    jns 4f                      # staged and not staged: one file
    lea rdi, [rip + ch_new]
    mov esi, CF_SIZE
    call vec_push
    mov r15, rax
    mov rdi, [r13 + GF_path]
    mov rsi, r14
    call mem_dup
    mov [r15 + CF_path], rax
    mov [r15 + CF_len], r14
    mov qword ptr [r15 + CF_off], 0
    mov qword ptr [r15 + CF_end], 0
    mov qword ptr [r15 + CF_add], 0
    mov dword ptr [r15 + CF_line], -1
    mov dword ptr [r15 + CF_sline], -1
    mov dword ptr [r15 + CF_flags], 0
    mov qword ptr [r15 + CF_uoff], 0
    mov qword ptr [r15 + CF_uend], 0
    # a file folded stays folded
    mov rdi, [r15 + CF_path]
    mov rsi, r14
    lea rdx, [rip + ch_files]
    call find_in
    test rax, rax
    js 4f
    imul rax, rax, CF_SIZE
    add rax, [rip + ch_files + VEC_ptr]
    mov eax, [rax + CF_flags]
    and eax, CFF_FOLDED
    mov [r15 + CF_flags], eax
4:  inc rbx
    jmp 1b
5:  # the old list goes; the new one takes its place
    xor ebx, ebx
6:  cmp rbx, [rip + ch_files + VEC_len]
    jae 7f
    imul rax, rbx, CF_SIZE
    add rax, [rip + ch_files + VEC_ptr]
    mov rdi, [rax + CF_path]
    call mem_free
    inc rbx
    jmp 6b
7:  xor ecx, ecx
    lea rsi, [rip + ch_files]
    lea rdi, [rip + ch_new]
8:  cmp ecx, VEC_SIZE
    jae 9f
    mov rax, [rsi + rcx]
    mov rdx, [rdi + rcx]
    mov [rsi + rcx], rdx
    mov [rdi + rcx], rax
    add ecx, 8
    jmp 8b
9:  lea rdi, [rip + ch_raw]
    call sb_clear
    lea rdi, [rip + ch_uraw]
    call sb_clear
    mov dword ptr [rip + ch_phase], 0
    mov qword ptr [rip + ch_idx], 0
    call fetch_next
    EPILOGUE

# fetch_next(): ask for the next file's diff, or show them all
fetch_next:
    PROLOGUE 80
    mov rax, [rip + ch_idx]
    cmp rax, [rip + ch_files + VEC_len]
    jb 1f
    mov dword ptr [rip + ch_busy], 0
    call render
    EPILOGUE
1:  imul rbx, rax, CF_SIZE
    add rbx, [rip + ch_files + VEC_ptr]
    mov edi, 16
    call mem_alloc
    mov r13, rax
    mov rcx, [rip + ch_seq]
    mov [r13], rcx
    lea rax, [rip + .Ldiff]
    mov [rsp], rax
    lea rax, [rip + .Lno_color]
    mov [rsp + 8], rax
    lea rax, [rip + .Lno_ext]
    mov [rsp + 16], rax
    cmp dword ptr [rip + ch_phase], 0
    je 11f
    lea rax, [rip + .Lu0]       # the changes not staged, without context
    mov [rsp + 24], rax
    lea rax, [rip + .Ldashdash]
    mov [rsp + 32], rax
    mov rax, [rbx + CF_path]
    mov [rsp + 40], rax
    mov qword ptr [rsp + 48], 0
    jmp 3f
11: mov rdi, [rbx + CF_path]
    mov rsi, [rbx + CF_len]
    call git_status_rel
    cmp eax, 'U'
    je 2f
    lea rax, [rip + .Lhead]     # against HEAD, the index (staged) or the work tree against the index
    cmp dword ptr [rip + ch_area], AREA_STAGED
    jne 12f
    lea rax, [rip + .Lg_cached]
12: mov [rsp + 24], rax
    lea rax, [rip + .Ldashdash]
    mov [rsp + 32], rax
    mov rax, [rbx + CF_path]
    mov [rsp + 40], rax
    mov qword ptr [rsp + 48], 0
    cmp dword ptr [rip + ch_area], AREA_UNSTAGED
    jne 3f
    lea rax, [rip + .Ldashdash]
    mov [rsp + 24], rax
    mov rax, [rbx + CF_path]
    mov [rsp + 32], rax
    mov qword ptr [rsp + 40], 0
    jmp 3f
2:  lea rax, [rip + .Lno_index]
    mov [rsp + 24], rax
    lea rax, [rip + .Ldashdash]
    mov [rsp + 32], rax
    lea rax, [rip + .Ldevnull]
    mov [rsp + 40], rax
    mov rax, [rbx + CF_path]
    mov [rsp + 48], rax
    mov qword ptr [rsp + 56], 0
3:  mov rdi, rsp
    lea rsi, [rip + ch_answer]
    mov rdx, r13
    xor ecx, ecx
    xor r8d, r8d
    call git_run
    test eax, eax
    jnz 9f
    mov dword ptr [rip + ch_busy], 0    # git did not start: show what there is
    call render
9:  EPILOGUE

# ch_answer(ctx, ptr, len, status): one file's diff
ch_answer:
    PROLOGUE 16
    mov rax, [rdi]
    cmp rax, [rip + ch_seq]
    jne 9f
    cmp qword ptr [rip + ch_doc], 0
    je 9f
    mov r12, rsi
    mov r13, rdx
    mov rax, [rip + ch_idx]
    cmp rax, [rip + ch_files + VEC_len]
    jae 9f
    imul rbx, rax, CF_SIZE
    add rbx, [rip + ch_files + VEC_ptr]
    cmp dword ptr [rip + ch_phase], 0
    jne 21f
    mov rax, [rip + ch_raw + SB_len]
    mov [rbx + CF_off], rax
    lea rdi, [rip + ch_raw]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    test r13, r13
    jz 1f
    cmp byte ptr [r12 + r13 - 1], 10
    je 1f
    lea rdi, [rip + ch_raw]
    mov esi, 10
    call sb_push_byte
1:  mov rax, [rip + ch_raw + SB_len]
    mov [rbx + CF_end], rax
    # lines added and deleted: those in hunks
    xor r14d, r14d              # in a hunk
    xor ecx, ecx                # added
    xor edx, edx                # deleted
    lea r15, [r12 + r13]
    mov rsi, r12                # line start
2:  cmp rsi, r15
    jae 6f
    movzx eax, byte ptr [rsi]
    cmp eax, '@'
    jne 3f
    mov r14d, 1
    jmp 5f
3:  cmp eax, 'd'
    jne 31f
    xor r14d, r14d
    jmp 5f
31: test r14d, r14d
    jz 5f
    cmp eax, '+'
    jne 4f
    inc ecx
    jmp 5f
4:  cmp eax, '-'
    jne 5f
    inc edx
5:  # past the line's end
    cmp rsi, r15
    jae 6f
    cmp byte ptr [rsi], 10
    lea rsi, [rsi + 1]
    jne 5b
    jmp 2b
6:  mov [rbx + CF_add], ecx
    mov [rbx + CF_del], edx
    mov rdi, [rbx + CF_path]
    mov rsi, [rbx + CF_len]
    call git_status_rel
    cmp eax, 'U'
    je 7f
    mov dword ptr [rip + ch_phase], 1   # then its changes not staged
    call fetch_next
    jmp 9f
7:  mov rax, [rip + ch_uraw + SB_len]   # untracked: none staged
    mov [rbx + CF_uoff], rax
    mov [rbx + CF_uend], rax
    inc qword ptr [rip + ch_idx]
    call fetch_next
    jmp 9f
21: mov rax, [rip + ch_uraw + SB_len]
    mov [rbx + CF_uoff], rax
    lea rdi, [rip + ch_uraw]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    test r13, r13
    jz 22f
    cmp byte ptr [r12 + r13 - 1], 10
    je 22f
    lea rdi, [rip + ch_uraw]
    mov esi, 10
    call sb_push_byte
22: mov rax, [rip + ch_uraw + SB_len]
    mov [rbx + CF_uend], rax
    mov dword ptr [rip + ch_phase], 0
    inc qword ptr [rip + ch_idx]
    call fetch_next
9:  EPILOGUE

# ---------------- the document ----------------

# shown(index) -> eax 1 when the file is in the document (r14-free: reads ch_one)
shown:
    mov eax, 1
    cmp dword ptr [rip + cfg_diff_files], 0
    je 9f
    xor eax, eax
    cmp rdi, [rip + ch_one]
    sete al
9:  ret

# render(): the files shown into the document
render:
    PROLOGUE 32
    mov rbx, [rip + ch_doc]
    test rbx, rbx
    jz 9f
    lea rdi, [rip + ch_tmp]
    call sb_clear
    mov dword ptr [rip + ch_add], 0
    mov dword ptr [rip + ch_del], 0
    cmp qword ptr [rip + ch_sel], 0
    jne 0f
    cmp qword ptr [rip + ch_files + VEC_len], 0
    je 0f
    xor edi, edi                # none selected yet: the first
    call set_sel_i
0:  call sel_index
    cmp dword ptr [rip + cfg_diff_files], 0
    je 1f
    test rax, rax
    jns 1f
    xor eax, eax                # one file and none selected: the first
    cmp qword ptr [rip + ch_files + VEC_len], 0
    je 1f
    mov [rip + ch_one], rax
    xor edi, edi
    call set_sel_i
    mov rax, [rip + ch_one]
1:  mov [rip + ch_one], rax
    xor r12d, r12d
2:  cmp r12, [rip + ch_files + VEC_len]
    jae 5f
    imul r13, r12, CF_SIZE
    add r13, [rip + ch_files + VEC_ptr]
    mov dword ptr [r13 + CF_line], -1
    mov eax, [r13 + CF_add]
    add [rip + ch_add], eax
    mov eax, [r13 + CF_del]
    add [rip + ch_del], eax
    mov rdi, r12
    call shown
    test eax, eax
    jz 4f
    mov r14d, 1
    cmp dword ptr [rip + cfg_diff_files], 0
    jne 3f
    test dword ptr [r13 + CF_flags], CFF_FOLDED
    jz 3f
    mov r14d, 2
3:  lea rdi, [rip + ch_tmp]
    mov esi, r14d
    call sb_push_byte
    lea rdi, [rip + ch_tmp]
    mov rsi, [r13 + CF_path]
    mov rdx, [r13 + CF_len]
    call sb_push
    lea rdi, [rip + ch_tmp]
    mov esi, 10
    call sb_push_byte
    cmp r14d, 1
    jne 4f
    mov rsi, [r13 + CF_off]
    mov rdx, [r13 + CF_end]
    sub rdx, rsi
    add rsi, [rip + ch_raw + SB_ptr]
    lea rdi, [rip + ch_tmp]
    call sb_push
4:  inc r12
    jmp 2b
5:  # read as one diff (diffview.s), a header per file
    inc qword ptr [rip + ch_rseq]
    mov rax, [rip + ch_rseq]
    or eax, 0x40000000
    mov [rbx + DOC_gseq], eax
    mov qword ptr [rsp], 1
    mov qword ptr [rsp + 8], 0
    mov [rsp + 16], rbx
    mov [rsp + 24], rax
    mov rdi, rsp
    mov rsi, [rip + ch_tmp + SB_ptr]
    mov rdx, [rip + ch_tmp + SB_len]
    xor ecx, ecx
    call diffview_answer
    mov rdi, rbx                # the files' language (changes_lang_path)
    call doc_language_refresh
    # each header's line
    mov r15, [rbx + DOC_diff]
    xor r12d, r12d              # file
    xor r13d, r13d              # line
6:  cmp r13, [r15 + DV_n]
    jae 8f
    imul rax, r13, DL_SIZE
    add rax, [r15 + DV_lines]
    cmp dword ptr [rax + DL_kind], DK_FILE
    jne 7f
61: cmp r12, [rip + ch_files + VEC_len]
    jae 8f
    mov rdi, r12
    call shown
    test eax, eax
    jnz 62f
    inc r12
    jmp 61b
62: imul rax, r12, CF_SIZE
    add rax, [rip + ch_files + VEC_ptr]
    mov [rax + CF_line], r13d
    inc r12
7:  inc r13
    jmp 6b
8:  cmp dword ptr [rip + cfg_diff_layout], 0
    je 80f
    call build_split
80: cmp dword ptr [rip + ch_want], 0
    je 81f
    call scroll_to_sel
81: mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# FN changes_lang_path() -> rax a path whose language the tab's text takes: the file shown (one file),
#   or the first when every file shown has its extension (all files); else 0, plain text
FN changes_lang_path
    PROLOGUE 16
    xor eax, eax
    mov rcx, [rip + ch_files + VEC_len]
    test rcx, rcx
    jz 9f
    cmp dword ptr [rip + cfg_diff_files], 0
    je 1f
    mov rax, [rip + ch_one]
    cmp rax, rcx
    jb 0f
    xor eax, eax
0:  imul rax, rax, CF_SIZE
    add rax, [rip + ch_files + VEC_ptr]
    mov rax, [rax + CF_path]
    jmp 9f
1:  mov rax, [rip + ch_files + VEC_ptr]
    mov rdi, [rax + CF_path]
    mov rsi, [rax + CF_len]
    call ext_of
    mov r12, rax                # the first file's extension
    mov r13, rdx
    test r13, r13
    jz 8f
    mov ebx, 1
2:  cmp rbx, [rip + ch_files + VEC_len]
    jae 7f
    imul r14, rbx, CF_SIZE
    add r14, [rip + ch_files + VEC_ptr]
    mov rdi, [r14 + CF_path]
    mov rsi, [r14 + CF_len]
    call ext_of
    cmp rdx, r13
    jne 8f
    mov rdi, rax
    mov rsi, r12
    call memeq
    test eax, eax
    jz 8f
    inc rbx
    jmp 2b
7:  mov rax, [rip + ch_files + VEC_ptr]
    mov rax, [rax + CF_path]
    jmp 9f
8:  xor eax, eax
9:  EPILOGUE

# ext_of(ptr, len) -> rax, rdx the extension after the name's last dot (length 0: none)
ext_of:
    lea rax, [rdi + rsi]
    xor edx, edx
1:  cmp rax, rdi
    jbe 8f
    movzx ecx, byte ptr [rax - 1]
    cmp ecx, '/'
    je 8f
    cmp ecx, '.'
    je 9f
    dec rax
    inc rdx
    jmp 1b
8:  xor edx, edx
9:  ret

# scroll_to_sel(): the selected file's header at the top
scroll_to_sel:
    PROLOGUE
    mov rbx, [rip + ch_doc]
    test rbx, rbx
    jz 9f
    mov dword ptr [rip + ch_want], 0
    call sel_index
    test rax, rax
    js 9f
    imul rdi, rax, CF_SIZE
    add rdi, [rip + ch_files + VEC_ptr]
    call row_of
    cmp eax, -1
    je 9f
    mov r12d, eax
    cmp dword ptr [rip + cfg_diff_layout], 0
    je 1f
    cmp qword ptr [rip + ch_left], 0
    je 1f
    mov rdi, [rip + ch_left]
    mov rsi, r12
    call set_top
    mov rdi, [rip + ch_right]
    mov rsi, r12
    call set_top
    mov rax, r12
    shl rax, 8
    mov [rip + ch_sync], rax
    mov qword ptr [rip + ch_syncx], 0
    jmp 2f
1:  mov rdi, rbx
    mov rsi, r12
    call set_top
2:  mov dword ptr [rip + ch_moved], 1
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# set_top(doc, line): the line at the top, the cursor on it
set_top:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    call doc_line_start
    mov [rbx + DOC_cur], rax
    mov [rbx + DOC_anchor], rax
    mov [rbx + DOC_wtop], r12
    mov qword ptr [rbx + DOC_woff], 0
    mov qword ptr [rbx + DOC_scrollx], 0
    mov rax, r12
    shl rax, 8
    mov [rbx + DOC_scrolly], rax
    add rsp, 8
    pop r12
    pop rbx
    ret

# row_of(cf) -> eax its header's row in the layout shown, -1 when not shown
row_of:
    mov eax, [rdi + CF_line]
    cmp dword ptr [rip + cfg_diff_layout], 0
    je 1f
    mov eax, [rdi + CF_sline]
1:  ret

# view_doc() -> rax the document whose scroll the view shows: the new side, side by side
view_doc:
    mov rax, [rip + ch_doc]
    cmp dword ptr [rip + cfg_diff_layout], 0
    je 1f
    mov rcx, [rip + ch_right]
    test rcx, rcx
    jz 1f
    mov rax, rcx
1:  ret

# follow(): all files, scrolled by the user: the file at the top is the one selected
follow:
    PROLOGUE
    cmp qword ptr [rip + ch_doc], 0
    je 9f
    call view_doc
    mov rbx, rax
    mov rax, [rbx + DOC_scrolly]
    cmp dword ptr [rip + ch_moved], 0
    je 1f
    mov dword ptr [rip + ch_moved], 0
    mov [rip + ch_scrolled], rax
    jmp 9f
1:  cmp rax, [rip + ch_scrolled]
    je 9f
    mov [rip + ch_scrolled], rax
    cmp dword ptr [rip + cfg_diff_files], 0
    jne 9f
    sar rax, 8
    inc rax                     # a header on the top line counts
    mov r13, rax
    mov r12, -1
    xor r14d, r14d
2:  cmp r14, [rip + ch_files + VEC_len]
    jae 4f
    imul rdi, r14, CF_SIZE
    add rdi, [rip + ch_files + VEC_ptr]
    call row_of
    mov ecx, eax
    cmp ecx, -1
    je 3f
    cmp rcx, r13
    ja 4f
    mov r12, r14
3:  inc r14
    jmp 2b
4:  test r12, r12
    js 9f
    call sel_index
    cmp rax, r12
    je 9f
    mov rdi, r12
    call set_sel_i
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# ---------------- drawing ----------------

# FN changes_draw(x, y, w, h): the toolbar, the diff, and source control on the right, unless the
#   sidebar's Git view shows it
FN changes_draw
    PROLOGUE 48
    mov rax, [rip + ch_hover_new]   # the hunk hovered last frame; this frame finds it again
    mov [rip + ch_hover], rax
    mov qword ptr [rip + ch_hover_new], 0   # none: line 0 is a header, never a change
    mov dword ptr [rip + ch_pon], 0
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    # source control: a third of the width, at most 320 points; none when narrow
    xor eax, eax
    M ecx, MI_64
    imul ecx, ecx, 9
    cmp edx, ecx
    jl 1f
    M eax, MI_64
    imul eax, eax, 5
    mov ecx, edx
    mov r8d, 3
    push rax
    mov eax, ecx
    xor edx, edx
    div r8d
    mov ecx, eax
    pop rax
    cmp eax, ecx
    jle 1f
    mov eax, ecx
1:  mov [rsp + 16], eax         # its width
    xor ecx, ecx
    test eax, eax
    setnz cl
    mov [rip + ch_side], ecx
    call side_git_shown         # none while the sidebar's Git view shows it (places.s)
    test eax, eax
    jz 11f
    mov dword ptr [rsp + 16], 0
    mov dword ptr [rip + ch_side], 1
11:
    mov eax, [rsp + 8]
    sub eax, [rsp + 16]
    mov [rsp + 20], eax         # the diff's width
    M eax, MI_32
    add eax, [rip + g_mt + 4*MI_4]
    mov [rsp + 24], eax         # the toolbar's height
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    call toolbar
    cmp dword ptr [rsp + 16], 0
    je 2f
    mov edi, [rsp]
    add edi, [rsp + 20]
    mov esi, [rsp + 4]
    mov edx, [rsp + 16]
    mov ecx, [rsp + 12]
    call scm_draw
    mov edi, [rsp]
    add edi, [rsp + 20]
    mov esi, [rsp + 4]
    M edx, MI_1
    mov ecx, [rsp + 12]
    COLOR r8d, T_BORDER
    call gfx_fill
2:  # the diff
    mov eax, [rsp + 12]
    sub eax, [rsp + 24]
    mov [rsp + 28], eax
    cmp dword ptr [rip + cfg_diff_layout], 0
    je 3f
    cmp qword ptr [rip + ch_left], 0
    je 3f
    mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, [rsp + 24]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 28]
    call draw_split
    mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, [rsp + 24]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 28]
    call block_pill
    call follow
    call hover_moved
    EPILOGUE
3:  mov rbx, [rip + g_doc]
    mov eax, [rsp + 28]
    xor edx, edx
    div dword ptr [rip + g_lh]
    mov rsi, [rbx + DOC_scrolly]
    shr rsi, 8
    lea rsi, [rsi + rax + 2]
    mov rdi, rbx
    call syntax_prepare
    mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, [rsp + 24]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 28]
    call editor_draw
    mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, [rsp + 24]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 28]
    call block_pill
    call follow
    call hover_moved
    EPILOGUE

# FN changes_relayout(): the layout chosen in another diff tab (diffsplit.s): the changes tab's text again
FN changes_relayout
    cmp qword ptr [rip + ch_doc], 0
    je 9f
    cmp dword ptr [rip + ch_busy], 0
    jne 9f
    jmp render
9:  ret

# hover_moved(): another frame when the hunk under the pointer changed, for its buttons
hover_moved:
    mov rax, [rip + ch_hover_new]
    cmp rax, [rip + ch_hover]
    je 9f
    mov dword ptr [rip + g_dirty], 1
9:  ret

# draw_split(x, y, w, h): the old side on the left, the new on the right, scrolled together
draw_split:
    PROLOGUE 48
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov eax, edx
    sub eax, [rip + g_mt + 4*MI_1]
    sar eax, 1
    mov [rsp + 16], eax         # the left side's width
    mov rax, [rip + g_doc]
    mov [rsp + 24], rax
    mov eax, [rip + cfg_word_wrap]
    mov [rsp + 32], eax
    mov dword ptr [rip + cfg_word_wrap], 0  # rows side by side stay rows
    mov rdi, [rip + ch_left]
    mov esi, [rsp + 12]
    call prep
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 16]
    mov ecx, [rsp + 12]
    call editor_draw
    mov rdi, [rip + ch_right]
    mov esi, [rsp + 12]
    call prep
    mov edi, [rsp]
    add edi, [rsp + 16]
    add edi, [rip + g_mt + 4*MI_1]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    sub edx, [rsp + 16]
    sub edx, [rip + g_mt + 4*MI_1]
    mov ecx, [rsp + 12]
    call editor_draw
    mov edi, [rsp]
    add edi, [rsp + 16]
    mov esi, [rsp + 4]
    M edx, MI_1
    mov ecx, [rsp + 12]
    COLOR r8d, T_BORDER
    call gfx_fill
    mov eax, [rsp + 32]
    mov [rip + cfg_word_wrap], eax
    mov rax, [rsp + 24]
    mov [rip + g_doc], rax
    call sync_scroll
    EPILOGUE

# prep(doc, h): the document is the one drawn, its visible lines' syntax ready
prep:
    push rbx
    mov rbx, rdi
    mov [rip + g_doc], rdi
    mov eax, esi
    xor edx, edx
    div dword ptr [rip + g_lh]
    mov rsi, [rbx + DOC_scrolly]
    shr rsi, 8
    lea rsi, [rsi + rax + 2]
    mov rdi, rbx
    call syntax_prepare
    pop rbx
    ret

# sync_scroll(): the side scrolled takes the other with it
sync_scroll:
    mov rdi, [rip + ch_left]
    mov rsi, [rip + ch_right]
    mov rax, [rdi + DOC_scrolly]
    mov rcx, [rsi + DOC_scrolly]
    cmp rax, [rip + ch_sync]
    je 1f
    mov [rsi + DOC_scrolly], rax
    mov [rip + ch_sync], rax
    mov dword ptr [rip + g_dirty], 1
    jmp 2f
1:  cmp rcx, [rip + ch_sync]
    je 2f
    mov [rdi + DOC_scrolly], rcx
    mov [rip + ch_sync], rcx
    mov dword ptr [rip + g_dirty], 1
2:  mov rax, [rdi + DOC_scrollx]
    mov rcx, [rsi + DOC_scrollx]
    cmp rax, [rip + ch_syncx]
    je 3f
    mov [rsi + DOC_scrollx], rax
    mov [rip + ch_syncx], rax
    mov dword ptr [rip + g_dirty], 1
    ret
3:  cmp rcx, [rip + ch_syncx]
    je 4f
    mov [rdi + DOC_scrollx], rcx
    mov [rip + ch_syncx], rcx
    mov dword ptr [rip + g_dirty], 1
4:  ret

# side_doc(flags) -> rax a read-only document for one side, out of any tab
side_doc:
    PROLOGUE
    mov r12d, edi
    call doc_new
    mov r15, rax
    or dword ptr [r15 + DOC_flags], DF_READONLY
    mov edi, DV_SIZE
    call mem_alloc
    mov rbx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, DV_SIZE
    rep stosb
    mov [rbx + DV_flags], r12d
    mov [r15 + DOC_diff], rbx
    lea rdi, [rip + .Ltitle]
    call strlen
    lea rdi, [rip + .Ltitle]
    mov rsi, rax
    call mem_dup
    mov [rbx + DV_name], rax
    mov [r15 + DOC_name], rax
    mov rax, r15
    EPILOGUE

# build_split(): the unified text as two sides: a run of deleted lines beside the added lines that
#   follow it, the shorter side padded; context, hunk and file lines on both
build_split:
    PROLOGUE 48
    cmp qword ptr [rip + ch_left], 0
    jne 1f
    mov edi, DVF_CHANGES | DVF_SIDE | DVF_LEFT | DVF_OWN
    call side_doc
    mov [rip + ch_left], rax
    mov edi, DVF_CHANGES | DVF_SIDE | DVF_OWN
    call side_doc
    mov [rip + ch_right], rax
1:  lea rdi, [rip + ch_lsb]
    call sb_clear
    lea rdi, [rip + ch_rsb]
    call sb_clear
    mov qword ptr [rip + ch_ldl + VEC_len], 0
    mov qword ptr [rip + ch_rdl + VEC_len], 0
    mov qword ptr [rip + ch_umap + VEC_len], 0
    mov qword ptr [rip + ch_lmap + VEC_len], 0
    mov dword ptr [rip + ch_lmax], 0
    mov dword ptr [rip + ch_rmax], 0
    xor eax, eax
11: cmp rax, [rip + ch_files + VEC_len]
    jae 12f
    imul rcx, rax, CF_SIZE
    add rcx, [rip + ch_files + VEC_ptr]
    mov dword ptr [rcx + CF_sline], -1
    inc rax
    jmp 11b
12: mov rbx, [rip + ch_doc]
    mov r15, [rbx + DOC_diff]
    xor r12d, r12d              # the unified line
2:  cmp r12, [r15 + DV_n]
    jae 8f
    imul rax, r12, DL_SIZE
    add rax, [r15 + DV_lines]
    mov ecx, [rax + DL_kind]
    cmp ecx, DK_DEL
    je 4f
    cmp ecx, DK_ADD
    je 4f
    # the same line on both sides
    mov [rsp], ecx
    mov ecx, [rax + DL_old]
    mov [rsp + 4], ecx
    mov ecx, [rax + DL_new]
    mov [rsp + 8], ecx
    cmp dword ptr [rsp], DK_FILE
    jne 3f
    mov rdi, r12
    call file_at_line
    test rax, rax
    js 3f
    imul rax, rax, CF_SIZE
    add rax, [rip + ch_files + VEC_ptr]
    mov rcx, [rip + ch_ldl + VEC_len]
    mov [rax + CF_sline], ecx
3:  xor edi, edi
    mov esi, [rsp]
    mov rdx, r12
    mov ecx, [rsp + 4]
    call side_emit
    mov edi, 1
    mov esi, [rsp]
    mov rdx, r12
    mov ecx, [rsp + 8]
    call side_emit
    inc r12
    jmp 2b
4:  # a run: the deleted lines, then the added ones
    mov r13, r12
5:  cmp r13, [r15 + DV_n]
    jae 6f
    imul rax, r13, DL_SIZE
    add rax, [r15 + DV_lines]
    cmp dword ptr [rax + DL_kind], DK_DEL
    jne 6f
    inc r13
    jmp 5b
6:  mov r14, r13
61: cmp r14, [r15 + DV_n]
    jae 7f
    imul rax, r14, DL_SIZE
    add rax, [r15 + DV_lines]
    cmp dword ptr [rax + DL_kind], DK_ADD
    jne 7f
    inc r14
    jmp 61b
7:  mov [rsp + 16], r12         # deleted [r12, r13), added [r13, r14)
    mov [rsp + 24], r13
    mov [rsp + 32], r14
    xor ebx, ebx                # the row of the run
71: mov rax, [rsp + 16]
    add rax, rbx
    cmp rax, [rsp + 24]
    jb 72f
    mov rax, [rsp + 24]
    add rax, rbx
    cmp rax, [rsp + 32]
    jae 79f
72: # the left: a deleted line, or nothing
    mov rax, [rsp + 16]
    add rax, rbx
    cmp rax, [rsp + 24]
    jae 73f
    mov rdx, rax
    imul rax, rax, DL_SIZE
    add rax, [r15 + DV_lines]
    mov ecx, [rax + DL_old]
    xor edi, edi
    mov esi, DK_DEL
    call side_emit
    jmp 74f
73: xor edi, edi
    mov esi, DK_PAD
    mov rdx, -1
    xor ecx, ecx
    call side_emit
74: # the right: an added line, or nothing
    mov rax, [rsp + 24]
    add rax, rbx
    cmp rax, [rsp + 32]
    jae 75f
    mov rdx, rax
    imul rax, rax, DL_SIZE
    add rax, [r15 + DV_lines]
    mov ecx, [rax + DL_new]
    mov edi, 1
    mov esi, DK_ADD
    call side_emit
    jmp 76f
75: mov edi, 1
    mov esi, DK_PAD
    mov rdx, -1
    xor ecx, ecx
    call side_emit
76: inc rbx
    jmp 71b
79: mov r12, [rsp + 32]
    jmp 2b
8:  xor edi, edi
    call side_finish
    mov edi, 1
    call side_finish
    EPILOGUE

# file_at_line(line) -> rax the file whose header is that unified line, or -1
file_at_line:
    xor eax, eax
1:  cmp rax, [rip + ch_files + VEC_len]
    jae 8f
    imul rcx, rax, CF_SIZE
    add rcx, [rip + ch_files + VEC_ptr]
    mov ecx, [rcx + CF_line]
    cmp rcx, rdi
    je 9f
    inc rax
    jmp 1b
8:  mov rax, -1
9:  ret

# side_emit(side, kind, unified line or -1, number): a row of side 0 (old) or 1 (new)
side_emit:
    PROLOGUE 16
    mov ebx, edi
    mov r12d, esi
    mov r13, rdx
    mov r14d, ecx
    lea r15, [rip + ch_lsb]
    lea rax, [rip + ch_ldl]
    test ebx, ebx
    jz 1f
    lea r15, [rip + ch_rsb]
    lea rax, [rip + ch_rdl]
1:  mov [rsp], rax
    cmp qword ptr [rax + VEC_len], 0
    je 2f
    mov rdi, r15
    mov esi, 10
    call sb_push_byte
2:  test r13, r13
    js 3f
    mov rdi, [rip + ch_doc]
    mov rsi, r13
    call doc_line_text
    mov rdi, r15
    mov rsi, rax
    call sb_push
3:  mov rdi, [rsp]
    mov esi, DL_SIZE
    call vec_push
    mov [rax + DL_kind], r12d
    mov dword ptr [rax + DL_old], 0
    mov dword ptr [rax + DL_new], 0
    lea rcx, [rip + ch_lmax]
    test ebx, ebx
    jnz 4f
    mov [rax + DL_old], r14d
    jmp 5f
4:  mov [rax + DL_new], r14d
    lea rcx, [rip + ch_rmax]
5:  cmp r14d, [rcx]
    jbe 9f
    mov [rcx], r14d
9:  lea rdi, [rip + ch_lmap]
    test ebx, ebx
    jz 10f
    lea rdi, [rip + ch_umap]
10: mov esi, 4
    call vec_push
    mov [rax], r13d
    EPILOGUE

# side_finish(side): the side's rows into its document
side_finish:
    PROLOGUE
    mov rbx, [rip + ch_left]
    lea r12, [rip + ch_lsb]
    lea r13, [rip + ch_ldl]
    mov r14d, [rip + ch_lmax]
    test edi, edi
    jz 1f
    mov rbx, [rip + ch_right]
    lea r12, [rip + ch_rsb]
    lea r13, [rip + ch_rdl]
    mov r14d, [rip + ch_rmax]
1:  mov rdi, rbx
    mov rsi, [r12 + SB_ptr]
    mov rdx, [r12 + SB_len]
    call doc_replace_all
    mov r15, [rbx + DOC_diff]
    mov rdi, [r15 + DV_lines]
    call mem_free
    mov rax, [r13 + VEC_len]
    mov [r15 + DV_n], rax
    imul rdi, rax, DL_SIZE
    mov [rsp], rdi
    call mem_alloc
    mov [r15 + DV_lines], rax
    mov rdi, rax
    mov rsi, [r13 + VEC_ptr]
    mov rdx, [rsp]
    call memcpy
    mov [r15 + DV_maxno], r14d
    mov qword ptr [rbx + DOC_svalid], 0
    mov rdi, rbx
    call doc_len
    cmp [rbx + DOC_cur], rax
    jbe 2f
    mov [rbx + DOC_cur], rax
2:  cmp [rbx + DOC_anchor], rax
    jbe 3f
    mov [rbx + DOC_anchor], rax
3:  mov rdi, rbx
    call ed_top_inside
    mov rdi, rbx
    call doc_language_refresh
    EPILOGUE

# toolbar(x, y, w, h): All files and One file, the previous and next file, the counts
toolbar:
    PROLOGUE 64
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    COLOR r8d, T_PANEL
    call gfx_fill
    mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, [rsp + 12]
    sub esi, [rip + g_mt + 4*MI_1]
    mov edx, [rsp + 8]
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    M r15d, MI_28               # a button's size
    mov eax, [rsp + 12]
    sub eax, r15d
    sar eax, 1
    add eax, [rsp + 4]
    mov [rsp + 16], eax         # its top
    mov r14d, [rsp]
    add r14d, [rip + g_mt + 4*MI_8]
    # the two layouts: unified, side by side
    xor ebx, ebx
51: cmp ebx, 2
    jae 53f
    cmp ebx, [rip + cfg_diff_layout]
    jne 52f
    mov edi, r14d
    mov esi, [rsp + 16]
    mov edx, r15d
    mov ecx, r15d
    M r8d, MI_RADIUS
    COLOR r9d, T_ACTIVE
    call gfx_round_rect
52: lea edi, [rbx + ID_CH + 4]
    mov esi, r14d
    mov edx, [rsp + 16]
    mov ecx, r15d
    mov r8d, r15d
    mov r9d, IC_DIFF_UNIFIED
    test ebx, ebx
    jz 521f
    mov r9d, IC_DIFF_SPLIT
521: call ui_icon_btn
    mov r8d, eax
    lea edi, [rbx + ID_CH + 4]
    mov esi, r14d
    mov edx, [rsp + 16]
    add edx, r15d
    mov ecx, r15d
    lea r9, [rip + .Lt_unified]
    test ebx, ebx
    jz 522f
    lea r9, [rip + .Lt_split]
522: call tip_note_text
    test eax, UB_CLICK
    jz 523f
    mov dword ptr [rip + ch_act], ACT_LAYOUT
    mov [rip + ch_arg], rbx
    mov dword ptr [rip + g_dirty], 1
523: add r14d, r15d
    add r14d, [rip + g_mt + 4*MI_2]
    inc ebx
    jmp 51b
53: add r14d, [rip + g_mt + 4*MI_12]
    # the two views
    xor ebx, ebx
1:  cmp ebx, 2
    jae 3f
    cmp ebx, [rip + cfg_diff_files]
    jne 2f
    mov edi, r14d
    mov esi, [rsp + 16]
    mov edx, r15d
    mov ecx, r15d
    M r8d, MI_RADIUS
    COLOR r9d, T_ACTIVE
    call gfx_round_rect
2:  lea edi, [rbx + ID_CH]
    mov esi, r14d
    mov edx, [rsp + 16]
    mov ecx, r15d
    mov r8d, r15d
    mov r9d, IC_LIST
    test ebx, ebx
    jz 21f
    mov r9d, IC_FILE
21: call ui_icon_btn
    mov r8d, eax
    lea edi, [rbx + ID_CH]
    mov esi, r14d
    mov edx, [rsp + 16]
    add edx, r15d
    mov ecx, r15d
    lea r9, [rip + .Lt_all]
    test ebx, ebx
    jz 22f
    lea r9, [rip + .Lt_one]
22: call tip_note_text
    test eax, UB_CLICK
    jz 23f
    mov dword ptr [rip + ch_act], ACT_MODE
    mov [rip + ch_arg], rbx
    mov dword ptr [rip + g_dirty], 1
23: add r14d, r15d
    add r14d, [rip + g_mt + 4*MI_2]
    inc ebx
    jmp 1b
3:  add r14d, [rip + g_mt + 4*MI_12]
    # the previous and next file
    xor ebx, ebx
4:  cmp ebx, 2
    jae 6f
    lea edi, [rbx + ID_CH + 2]
    mov esi, r14d
    mov edx, [rsp + 16]
    mov ecx, r15d
    mov r8d, r15d
    mov r9d, IC_ARROW_UP
    test ebx, ebx
    jz 41f
    mov r9d, IC_ARROW_DN
41: call ui_icon_btn
    mov r8d, eax
    lea edi, [rbx + ID_CH + 2]
    mov esi, r14d
    mov edx, [rsp + 16]
    add edx, r15d
    mov ecx, r15d
    lea r9, [rip + .Lt_prev]
    test ebx, ebx
    jz 42f
    lea r9, [rip + .Lt_next]
42: call tip_note_text
    test eax, UB_CLICK
    jz 43f
    lea eax, [rbx + ACT_PREV]
    mov [rip + ch_act], eax
    mov dword ptr [rip + g_dirty], 1
43: add r14d, r15d
    add r14d, [rip + g_mt + 4*MI_2]
    inc ebx
    jmp 4b
6:  add r14d, [rip + g_mt + 4*MI_12]
    # "3 files", or "2 of 3 files"; then +added -deleted
    lea rdi, [rip + ch_lbl]
    call sb_clear
    cmp dword ptr [rip + ch_busy], 0
    je 61f
    lea rdi, [rip + ch_lbl]
    lea rsi, [rip + .Lloading]
    call sb_push_cstr
    jmp 65f
61: cmp dword ptr [rip + cfg_diff_files], 0
    je 62f
    cmp qword ptr [rip + ch_files + VEC_len], 0
    je 62f
    mov rsi, [rip + ch_one]
    inc rsi
    lea rdi, [rip + ch_lbl]
    call sb_push_u64
    lea rdi, [rip + ch_lbl]
    lea rsi, [rip + .Lof]
    call sb_push_cstr
62: lea rdi, [rip + ch_lbl]
    mov rsi, [rip + ch_files + VEC_len]
    call sb_push_u64
    lea rdi, [rip + ch_lbl]
    lea rsi, [rip + .Lfiles]
    cmp qword ptr [rip + ch_files + VEC_len], 1
    jne 63f
    lea rsi, [rip + .Lfile]
63: call sb_push_cstr
    lea rdi, [rip + ch_lbl]
    lea rsi, [rip + .Larea_staged]
    cmp dword ptr [rip + ch_area], AREA_STAGED
    je 64f
    lea rsi, [rip + .Larea_unstaged]
    cmp dword ptr [rip + ch_area], AREA_UNSTAGED
    jne 65f
64: call sb_push_cstr
65: lea rdi, [rip + ch_lbl]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + g_face_ui]
    mov esi, r14d
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8, [rip + ch_lbl + SB_ptr]
    COLOR r9d, T_MUTED
    call ui_text_c
    mov r14d, eax
    cmp dword ptr [rip + ch_busy], 0
    jne 9f
    add r14d, [rip + g_mt + 4*MI_12]
    mov edi, '+'
    mov esi, [rip + ch_add]
    call count_label
    lea rdi, [rip + g_face_ui]
    mov esi, r14d
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8, [rip + ch_lbl + SB_ptr]
    COLOR r9d, T_GIT_ADD
    call ui_text_c
    mov r14d, eax
    add r14d, [rip + g_mt + 4*MI_6]
    mov edi, '-'
    mov esi, [rip + ch_del]
    call count_label
    lea rdi, [rip + g_face_ui]
    mov esi, r14d
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8, [rip + ch_lbl + SB_ptr]
    COLOR r9d, T_GIT_DEL
    call ui_text_c
9:  # Commit, Unstage All and Stage All at the right end: the staged changes shown, Commit and
    #   Unstage All; those not staged, Commit and Stage All
    mov edx, [rsp]
    add edx, [rsp + 8]
    sub edx, [rip + g_mt + 4*MI_8]
    mov [rsp + 20], edx
    xor ebx, ebx
91: cmp ebx, 3
    jae 92f
    cmp ebx, 1
    jne 911f
    cmp dword ptr [rip + ch_area], AREA_UNSTAGED
    je 93f
911: cmp ebx, 2
    jne 912f
    cmp dword ptr [rip + ch_area], AREA_STAGED
    je 93f
912:
    lea rax, [rip + .Ltb_labels]
    mov rdi, [rax + rbx*8]
    lea esi, [rbx + ID_CH + 6]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 16]
    sub ecx, [rip + g_mt + 4*MI_2]
    mov r8d, r15d
    add r8d, [rip + g_mt + 4*MI_4]
    call text_button
    sub edx, [rip + g_mt + 4*MI_4]
    mov [rsp + 20], edx
    test eax, eax
    jz 93f
    mov dword ptr [rip + ch_act], ACT_COMMIT
    test ebx, ebx
    jz 94f
    mov dword ptr [rip + ch_act], ACT_ALL
    lea rax, [rbx - 1]
    xor rax, 1                  # 1 Unstage All, 2 Stage All
    mov [rip + ch_arg], rax
94: mov dword ptr [rip + g_dirty], 1
93: inc ebx
    jmp 91b
92: EPILOGUE

# count_label(sign, n): "+n" or "-n" in ch_lbl, ended by a 0
count_label:
    push rbx
    push r12
    sub rsp, 8
    mov ebx, edi
    mov r12d, esi
    lea rdi, [rip + ch_lbl]
    call sb_clear
    lea rdi, [rip + ch_lbl]
    mov esi, ebx
    call sb_push_byte
    lea rdi, [rip + ch_lbl]
    mov esi, r12d
    call sb_push_u64
    lea rdi, [rip + ch_lbl]
    xor esi, esi
    call sb_push_byte
    add rsp, 8
    pop r12
    pop rbx
    ret

# FN changes_line_extra(doc, line, y, h) (diffview_line): a file header's chevron, then right after
#   its path icons to open, restore, unstage and stage it, its counts at the right end; a hunk's
#   restore and stage (or unstage) at its row's right end while the pointer is on the hunk
FN changes_line_extra
    PROLOGUE 48
    mov [rsp], rsi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov [rsp + 24], rdi
    mov [rip + ch_rdoc], rdi
    mov [rip + ch_rrow], rsi
    mov [rip + ch_ry], edx
    mov [rip + ch_rh], ecx
    call hover_row
    mov rax, [rsp + 24]
    mov rax, [rax + DOC_diff]
    test dword ptr [rax + DV_flags], DVF_LEFT
    jnz 50f                     # side by side: the headers' buttons are on the new side
    mov eax, [rsp]
    and eax, 0x3f
    lea r13d, [rax*8 + ID_CH_LINE]
    xor ebx, ebx
1:  cmp rbx, [rip + ch_files + VEC_len]
    jae 50f
    imul r12, rbx, CF_SIZE
    add r12, [rip + ch_files + VEC_ptr]
    mov rdi, r12
    call row_of
    cmp rax, [rsp]
    je 2f
    inc rbx
    jmp 1b
2:  # the chevron, in the gutter (all files)
    cmp dword ptr [rip + cfg_diff_files], 0
    jne 3f
    M r15d, MI_24
    mov eax, [rsp + 12]
    sub eax, r15d
    sar eax, 1
    add eax, [rsp + 8]
    mov edx, eax
    mov edi, r13d
    mov esi, [rip + g_ed_x]
    add esi, [rip + g_mt + 4*MI_4]
    mov ecx, r15d
    mov r8d, r15d
    mov r9d, IC_CHEV_D
    test dword ptr [r12 + CF_flags], CFF_FOLDED
    jz 21f
    mov r9d, IC_CHEV_R
21: call ui_icon_btn
    test eax, UB_CLICK
    jz 3f
    mov dword ptr [rip + ch_act], ACT_FOLD
    mov [rip + ch_arg], rbx
    mov dword ptr [rip + g_dirty], 1
3:  # right after the path: open, restore, unstage, stage
    mov rdi, [rsp + 24]
    mov rsi, [rsp]
    call doc_line_text
    lea rdi, [rip + g_face_code]
    mov rsi, rax
    call text_width
    mov r14d, [rip + g_ed_tx]
    mov rcx, [rsp + 24]
    sub r14d, [rcx + DOC_scrollx]
    add r14d, eax
    add r14d, [rip + g_mt + 4*MI_12]
    mov rdi, [r12 + CF_path]
    mov rsi, [r12 + CF_len]
    call scm_path_state
    call area_bits
    mov r15d, eax
    lea edi, [r13 + 1]
    mov esi, IC_FILE
    lea rdx, [rip + .Lt_open]
    mov ecx, ACT_OPEN
    call row_icon
    mov eax, r15d
    and eax, 5
    cmp eax, 1
    jne 32f                     # nothing to restore, or untracked
    lea edi, [r13 + 4]
    mov esi, IC_DISCARD
    lea rdx, [rip + .Lt_frestore]
    mov ecx, ACT_FRESTORE
    call row_icon
32: test r15d, 2
    jz 33f
    lea edi, [r13 + 3]
    mov esi, IC_MINUS
    lea rdx, [rip + .Lt_funstage]
    mov ecx, ACT_FUNSTAGE
    call row_icon
33: test r15d, 1
    jz 4f
    lea edi, [r13 + 2]
    mov esi, IC_PLUS
    lea rdx, [rip + .Lt_fstage]
    mov ecx, ACT_FSTAGE
    call row_icon
4:  # "+a -d" at the right end
    mov r14d, [rip + g_ed_x]
    add r14d, [rip + g_ed_w]
    sub r14d, [rip + g_mt + 4*MI_20]
    mov edi, '-'
    mov esi, [r12 + CF_del]
    call count_label
    call lbl_width
    sub r14d, eax
    lea rdi, [rip + g_face_small]
    mov esi, r14d
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    mov r8, [rip + ch_lbl + SB_ptr]
    COLOR r9d, T_GIT_DEL
    call ui_text_c
    sub r14d, [rip + g_mt + 4*MI_6]
    mov edi, '+'
    mov esi, [r12 + CF_add]
    call count_label
    call lbl_width
    sub r14d, eax
    lea rdi, [rip + g_face_small]
    mov esi, r14d
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    mov r8, [rip + ch_lbl + SB_ptr]
    COLOR r9d, T_GIT_ADD
    call ui_text_c
    jmp 9f
50: # the hovered block's first row: block_pill draws its buttons there, over the text
    cmp dword ptr [rip + ch_pon], 0
    jne 9f
    cmp qword ptr [rip + ch_hover], 0
    je 9f
    call unified_row
    cmp rax, -1
    je 9f
    mov rdi, rax
    call block_start
    cmp rax, [rip + ch_hover]
    jne 9f
    mov eax, [rip + ch_ry]
    mov [rip + ch_py], eax
    mov dword ptr [rip + ch_pon], 1
9:  EPILOGUE

# area_bits(eax scm_path_state's bits) -> eax those the tab's changes have: staged ones alone show
#   staged (unstage), those not staged the rest (discard, stage)
area_bits:
    cmp dword ptr [rip + ch_area], AREA_STAGED
    jne 1f
    and eax, 2
    ret
1:  cmp dword ptr [rip + ch_area], AREA_UNSTAGED
    jne 2f
    and eax, 5
2:  ret

# block_pill(x, y, w, h): the hovered block's buttons on a raised panel at the right end of its first
#   row, over the text: restore (↶) and stage (+), or unstage (−) alone once it is staged whole; a new
#   file stages as a whole. x y w h: the diff, which clips it
block_pill:
    PROLOGUE 32
    cmp dword ptr [rip + ch_pon], 0
    je 9f
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov rdi, [rip + ch_hover]
    call block_at
    test rax, rax
    js 9f
    imul r12, rax, CF_SIZE
    add r12, [rip + ch_files + VEC_ptr]
    mov rdi, [r12 + CF_path]
    mov rsi, [r12 + CF_len]
    call scm_path_state
    mov r15d, 1                 # 0 stage alone, 1 unstage alone, 2 restore and stage
    cmp dword ptr [rip + ch_area], AREA_STAGED
    je 1f
    mov r15d, 0
    test eax, 4
    jnz 1f
    mov r15d, 2
    cmp dword ptr [rip + ch_area], AREA_UNSTAGED
    je 1f
    mov rdi, r12
    xor esi, esi
    call unstaged_hunks
    mov r15d, 1
    test eax, eax
    jz 1f
    mov r15d, 2
1:  M r13d, MI_24               # the panel: the icons, MI_2 between, inside its MI_1 border (a
    add r13d, [rip + g_mt + 4*MI_2]     #   button hovered fills it)
    cmp r15d, 2
    je 2f
    xor r13d, r13d
2:  M eax, MI_24
    add r13d, eax
    add r13d, [rip + g_mt + 4*MI_2]
    mov r14d, [rsp]
    add r14d, [rsp + 8]
    sub r14d, [rip + g_mt + 4*MI_20]
    sub r14d, r13d              # its left
    mov eax, [rip + g_lh]
    mov [rip + ch_rh], eax
    mov eax, [rip + ch_py]
    mov [rip + ch_ry], eax
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call gfx_clip_push
    M ecx, MI_24                # the panel's height: the icon's and MI_1 above and below
    add ecx, [rip + g_mt + 4*MI_2]
    mov esi, [rip + g_lh]
    sub esi, ecx
    sar esi, 1
    add esi, [rip + ch_py]
    mov edi, r14d
    mov edx, r13d
    M r8d, MI_6
    COLOR r9d, T_BORDER
    COLOR eax, T_PANEL
    push rax
    push rax
    call gfx_frame
    add rsp, 16
    add r14d, [rip + g_mt + 4*MI_1]
    mov rbx, [rip + ch_hover]   # row_icon's argument: the block's first line
    cmp r15d, 1
    je 4f
    jb 3f
    mov edi, ID_CH + 0x40
    mov esi, IC_DISCARD
    lea rdx, [rip + .Lt_hrestore]
    mov ecx, ACT_HRESTORE
    call row_icon
3:  mov edi, ID_CH + 0x41
    mov esi, IC_PLUS
    lea rdx, [rip + .Lt_hstage]
    mov ecx, ACT_HSTAGE
    call row_icon
    jmp 5f
4:  mov edi, ID_CH + 0x41
    mov esi, IC_MINUS
    lea rdx, [rip + .Lt_hunstage]
    mov ecx, ACT_HUNSTAGE
    call row_icon
5:  call gfx_clip_pop
9:  EPILOGUE

# block_at(uline) -> rax the file whose block of changes starts at that line of the unified document,
#   or -1; hunk_at's hunk around it, hk_ns/hk_nc the block's new lines, bk_os/bk_oc its old ones (a
#   count of 0: after that line, as git diff -U0 has it), bk_off/bk_end its lines in ch_raw
block_at:
    PROLOGUE 16
    mov r12, rdi
    call block_start
    cmp rax, r12
    jne 8f
    mov r15, [rip + ch_doc]
    mov r15, [r15 + DOC_diff]
    mov rbx, r12                # its hunk's row
1:  test rbx, rbx
    jz 8f
    dec rbx
    imul rax, rbx, DL_SIZE
    add rax, [r15 + DV_lines]
    mov eax, [rax + DL_kind]
    cmp eax, DK_HUNK
    je 2f
    cmp eax, DK_FILE
    je 8f
    jmp 1b
2:  mov rdi, rbx
    call hunk_at
    test rax, rax
    js 8f
    mov [rsp], rax
    xor r13d, r13d              # the old and new lines before the block
    xor r14d, r14d
    lea rcx, [rbx + 1]
3:  cmp rcx, r12
    jae 4f
    imul rax, rcx, DL_SIZE
    add rax, [r15 + DV_lines]
    mov edx, [rax + DL_old]
    test edx, edx
    cmovnz r13d, edx
    mov edx, [rax + DL_new]
    test edx, edx
    cmovnz r14d, edx
    inc rcx
    jmp 3b
4:  mov [rip + bk_os], r13d
    mov [rip + hk_ns], r14d
    mov dword ptr [rip + bk_oc], 0
    mov dword ptr [rip + hk_nc], 0
    mov rcx, r12
5:  cmp rcx, [r15 + DV_n]
    jae 6f
    imul rax, rcx, DL_SIZE
    add rax, [r15 + DV_lines]
    mov edx, [rax + DL_kind]
    cmp edx, DK_DEL
    jne 52f
    cmp dword ptr [rip + bk_oc], 0
    jne 51f
    mov edx, [rax + DL_old]
    mov [rip + bk_os], edx
51: inc dword ptr [rip + bk_oc]
    inc rcx
    jmp 5b
52: cmp edx, DK_ADD
    jne 6f
    cmp dword ptr [rip + hk_nc], 0
    jne 53f
    mov edx, [rax + DL_new]
    mov [rip + hk_ns], edx
53: inc dword ptr [rip + hk_nc]
    inc rcx
    jmp 5b
6:  sub rcx, r12
    mov [rsp + 8], rcx          # its rows
    mov rdi, [rip + hk_off]     # its lines: past the @@ line and the rows before it
    mov rsi, r12
    sub rsi, rbx
    call raw_rows
    mov [rip + bk_off], rax
    mov rdi, rax
    mov rsi, [rsp + 8]
    call raw_rows
    mov [rip + bk_end], rax
    mov rax, [rsp]
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# raw_rows(off, n) -> rax past n lines of hunk_at's hunk in ch_raw from off, and the notes ("\ No
#   newline at end of file") after them, which have no row
raw_rows:
    mov r8, [rip + ch_raw + SB_ptr]
    mov r9, [rip + hk_end]
    mov rax, rdi
1:  cmp rax, r9
    jae 9f
    cmp byte ptr [r8 + rax], 92
    je 2f
    test rsi, rsi
    jz 9f
    dec rsi
2:  cmp rax, r9
    jae 9f
    cmp byte ptr [r8 + rax], 10
    lea rax, [rax + 1]
    jne 2b
    jmp 1b
9:  ret

# unified_row() -> rax the unified line of the row drawn (ch_rdoc, ch_rrow), or -1
unified_row:
    mov rax, [rip + ch_rrow]
    mov rcx, [rip + ch_rdoc]
    cmp rcx, [rip + ch_doc]
    je 9f
    cmp rcx, [rip + ch_right]
    je 1f
    cmp rcx, [rip + ch_left]
    jne 8f
1:  cmp rax, [rip + ch_umap + VEC_len]
    jae 8f
    mov rcx, rax
    mov rdx, [rip + ch_umap + VEC_ptr]
    mov eax, [rdx + rcx*4]
    cmp eax, -1
    jne 9f
    cmp rcx, [rip + ch_lmap + VEC_len]  # nothing on the new side: the old side's line
    jae 8f
    mov rdx, [rip + ch_lmap + VEC_ptr]
    mov eax, [rdx + rcx*4]
    cmp eax, -1
    jne 9f
8:  mov rax, -1
9:  ret

# block_start(uline) -> rax the first line of the block of changes (lines added or deleted, one
#   after another) that line of the unified document is in, or -1 when it is not a change
block_start:
    mov rax, rdi
    mov rcx, [rip + ch_doc]
    mov rcx, [rcx + DOC_diff]
    cmp rax, [rcx + DV_n]
    jae 8f
    call 5f
    jne 8f
1:  test rax, rax
    jz 9f
    dec rax
    call 5f
    je 1b
    inc rax
9:  ret
8:  mov rax, -1
    ret
5:  imul rdx, rax, DL_SIZE      # ZF: line rax is added or deleted
    add rdx, [rcx + DV_lines]
    mov edx, [rdx + DL_kind]
    cmp edx, DK_ADD
    je 6f
    cmp edx, DK_DEL
6:  ret

# hover_row(): the pointer on the row drawn: its block of changes is the one hovered (ch_hover_new, read the
#   next frame as ch_hover)
hover_row:
    sub rsp, 8
    mov edi, [rip + g_ed_x]
    mov esi, [rip + ch_ry]
    mov edx, [rip + g_ed_w]
    mov ecx, [rip + ch_rh]
    call ui_in
    test eax, eax
    jz 9f
    call unified_row
    cmp rax, -1
    je 9f
    mov rdi, rax                # the block of changes it is in
    call block_start
    cmp rax, -1
    je 9f
    mov [rip + ch_hover_new], rax
9:  add rsp, 8
    ret

# row_icon(id, icon, tip, act): an icon button at r14d on the row drawn, r14d moved right past it;
#   a click is act with rbx (the caller's registers)
row_icon:
    push r12
    sub rsp, 16
    mov r12d, ecx
    mov ecx, r14d
    call icon_at
    test eax, eax
    jz 1f
    mov [rip + ch_act], r12d
    mov [rip + ch_arg], rbx
    mov dword ptr [rip + g_dirty], 1
1:  M eax, MI_24
    add r14d, eax
    add r14d, [rip + g_mt + 4*MI_2]
    add rsp, 16
    pop r12
    ret

# row_icon_left(id, icon, tip, act): row_icon, r14d moved left instead, for the next one
row_icon_left:
    push r12
    sub rsp, 16
    mov r12d, ecx
    mov ecx, r14d
    call icon_at
    test eax, eax
    jz 1f
    mov [rip + ch_act], r12d
    mov [rip + ch_arg], rbx
    mov dword ptr [rip + g_dirty], 1
1:  M eax, MI_24
    sub r14d, eax
    sub r14d, [rip + g_mt + 4*MI_2]
    add rsp, 16
    pop r12
    ret

# icon_at(id, icon, tip, x) -> eax 1 when clicked: an icon button with its tip, centred on the row
icon_at:
    PROLOGUE 32
    mov ebx, edi
    mov r12d, esi
    mov r13, rdx
    mov r14d, ecx
    M r15d, MI_24
    mov edx, [rip + ch_rh]
    sub edx, r15d
    sar edx, 1
    add edx, [rip + ch_ry]
    mov [rsp], edx
    mov edi, ebx
    mov esi, r14d
    mov ecx, r15d
    mov r8d, r15d
    mov r9d, r12d
    call ui_icon_btn
    mov [rsp + 4], eax
    mov r8d, eax
    mov edi, ebx
    mov esi, r14d
    mov edx, [rsp]
    add edx, r15d
    mov ecx, r15d
    mov r9, r13
    call tip_note_text
    xor eax, eax
    test dword ptr [rsp + 4], UB_CLICK
    setnz al
    EPILOGUE

# lbl_width() -> eax ch_lbl's width in the small face
lbl_width:
    sub rsp, 8
    mov rdx, [rip + ch_lbl + SB_len]
    dec rdx                     # less its 0
    lea rdi, [rip + g_face_small]
    mov rsi, [rip + ch_lbl + SB_ptr]
    call text_width
    add rsp, 8
    ret

# text_button(label, id, right, y, h) -> eax 1 when clicked, edx its left edge
text_button:
    PROLOGUE 32
    mov rbx, rdi
    mov r12d, esi
    mov r15d, edx
    mov [rsp], ecx              # y
    mov r14d, r8d               # h
    mov rdi, rbx
    call strlen
    lea rdi, [rip + g_face_small]
    mov rsi, rbx
    mov rdx, rax
    call text_width
    add eax, [rip + g_mt + 4*MI_16]
    mov r13d, eax
    sub r15d, r13d
    mov edi, r12d
    mov esi, r15d
    mov edx, [rsp]
    add edx, [rip + g_mt + 4*MI_2]
    mov ecx, r13d
    mov r8d, r14d
    sub r8d, [rip + g_mt + 4*MI_4]
    call ui_btn
    test eax, UB_HOVER          # a button under the pointer: the hand
    jz 97f
    push rax
    push rax
    call ui_hand
    pop rax
    pop rax
97:
    mov [rsp + 4], eax
    COLOR r9d, T_BORDER
    COLOR eax, T_BG
    test dword ptr [rsp + 4], UB_HOVER
    jz 1f
    COLOR eax, T_HOVER
1:  mov edi, r15d
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_2]
    mov edx, r13d
    mov ecx, r14d
    sub ecx, [rip + g_mt + 4*MI_4]
    M r8d, MI_4
    push rax
    push rax
    call gfx_frame
    add rsp, 16
    COLOR eax, T_FG
    lea rdi, [rip + g_face_small]
    mov esi, r15d
    mov edx, [rsp]
    mov ecx, r13d
    mov r8d, r14d
    mov r9, rbx
    push rax
    push rax
    call ui_text_center
    add rsp, 16
    xor eax, eax
    test dword ptr [rsp + 4], UB_CLICK
    setnz al
    mov edx, r15d
    EPILOGUE

# ---------------- after the frame ----------------

# FN changes_tick(): a click's action, and the list again when git's status moved
FN changes_tick
    PROLOGUE
    mov rbx, [rip + ch_doc]
    test rbx, rbx
    jz 9f
    mov eax, [rip + ch_act]
    test eax, eax
    jz 5f
    mov dword ptr [rip + ch_act], 0
    cmp dword ptr [rip + ch_busy], 0
    jne 5f
    mov r12, [rip + ch_arg]
    cmp eax, ACT_AREA
    jne 18f
    mov edi, r12d
    call set_area
    jmp 5f
18: cmp eax, ACT_LAYOUT
    jne 0f
    mov [rip + cfg_diff_layout], r12d
    call config_save
    mov dword ptr [rip + ch_want], 1
    call render
    jmp 5f
0:  cmp eax, ACT_MODE
    jne 1f
    mov [rip + cfg_diff_files], r12d
    call config_save
    mov dword ptr [rip + ch_want], 1
    call render
    jmp 5f
1:  cmp eax, ACT_FOLD
    jne 2f
    cmp r12, [rip + ch_files + VEC_len]
    jae 5f
    imul rax, r12, CF_SIZE
    add rax, [rip + ch_files + VEC_ptr]
    xor dword ptr [rax + CF_flags], CFF_FOLDED
    mov rdi, r12
    call set_sel_i
    mov dword ptr [rip + ch_want], 1
    call render
    jmp 5f
2:  cmp eax, ACT_OPEN
    jne 25f
    mov rdi, r12
    call open_file
    jmp 5f
25: cmp eax, ACT_HSTAGE
    jb 3f
    cmp eax, ACT_HRESTORE
    ja 26f
    mov rdi, r12
    mov esi, eax
    call hunk_op
    jmp 5f
26: cmp eax, ACT_FRESTORE
    ja 27f
    cmp r12, [rip + ch_files + VEC_len]
    jae 5f
    imul rcx, r12, CF_SIZE
    add rcx, [rip + ch_files + VEC_ptr]
    lea edx, [rax - ACT_FSTAGE]
    mov rdi, [rcx + CF_path]
    mov rsi, [rcx + CF_len]
    call scm_path_op
    jmp 5f
27: cmp eax, ACT_COMMIT
    jne 271f
    mov edi, [rip + ch_side]
    call scm_commit_beside
    jmp 5f
271: test r12, r12
    jnz 28f
    call cmd_git_stage_all
    jmp 5f
28: call cmd_git_unstage_all
    jmp 5f
3:  # the previous or next file
    mov r13, [rip + ch_files + VEC_len]
    test r13, r13
    jz 5f
    mov r14d, eax
    call sel_index
    test rax, rax
    js 31f
    cmp r14d, ACT_NEXT
    je 32f
    test rax, rax
    jz 33f
    dec rax
    jmp 33f
32: inc rax
    cmp rax, r13
    jb 33f
    dec rax
    jmp 33f
31: xor eax, eax
33: mov rdi, rax
    call set_sel_i
    mov dword ptr [rip + ch_want], 1
    cmp dword ptr [rip + cfg_diff_files], 0
    je 34f
    call render
    jmp 5f
34: call scroll_to_sel
5:  # git's status moved: the files again
    cmp dword ptr [rip + ch_busy], 0
    jne 9f
    cmp dword ptr [rip + g_git_on], 0
    je 9f
    mov eax, [rip + g_git_ver]
    cmp eax, [rip + ch_ver]
    je 9f
    call fetch
9:  EPILOGUE

# open_file(index): the file in a tab of its own
open_file:
    PROLOGUE
    cmp rdi, [rip + ch_files + VEC_len]
    jae 9f
    imul rbx, rdi, CF_SIZE
    add rbx, [rip + ch_files + VEC_ptr]
    cmp qword ptr [rip + g_git_root], 0
    je 9f
    lea rdi, [rip + ch_lbl]
    call sb_clear
    lea rdi, [rip + ch_lbl]
    mov rsi, [rip + g_git_root]
    mov rdx, [rip + g_git_rootlen]
    call sb_push
    lea rdi, [rip + ch_lbl]
    mov esi, '/'
    call sb_push_byte
    lea rdi, [rip + ch_lbl]
    mov rsi, [rbx + CF_path]
    mov rdx, [rbx + CF_len]
    call sb_push
    mov rdi, [rip + ch_lbl + SB_ptr]
    mov rsi, [rip + ch_lbl + SB_len]
    call mem_dup
    mov rdi, rax
    call app_open_file
9:  EPILOGUE

# FN changes_key(keysym, cp, mods) -> eax 1 if used: [ and ] go to the previous and next file
FN changes_key
    push rbx
    mov ebx, esi
    call changes_active
    test eax, eax
    jz 9f
    xor eax, eax
    test edx, MOD_CTRL | MOD_ALT | MOD_SUPER
    jnz 9f
    mov ecx, ACT_NEXT
    cmp ebx, ']'
    je 1f
    mov ecx, ACT_PREV
    cmp ebx, '['
    jne 9f
1:  mov [rip + ch_act], ecx
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
9:  pop rbx
    ret

# ---------------- staging ----------------

# scan_hunk(text, off, end, k) -> rax where the k-th hunk ("@@" line) from off starts (-1: none), rdx
#   where it ends, r8 where the first starts (-1: none)
scan_hunk:
    mov r10, rdx
    mov r8, -1
    mov rax, -1
    mov r9, rsi
1:  cmp r9, r10
    jae 7f
    cmp byte ptr [rdi + r9], '@'
    jne 3f
    lea r11, [r9 + 1]
    cmp r11, r10
    jae 3f
    cmp byte ptr [rdi + r11], '@'
    jne 3f
    cmp r8, -1
    jne 2f
    mov r8, r9
2:  cmp rax, -1
    jne 6f                      # the hunk after the one wanted: its end
    test rcx, rcx
    jnz 21f
    mov rax, r9
    jmp 3f
21: dec rcx
3:  cmp r9, r10                 # the next line
    jae 7f
    cmp byte ptr [rdi + r9], 10
    lea r9, [r9 + 1]
    jne 3b
    jmp 1b
6:  mov rdx, r9
    ret
7:  mov rdx, r10
    ret

# parse_plus(text, off) -> eax, edx the new lines' start and count of the "@@ -a,b +c,d @@" line at off
parse_plus:
    mov r9, rsi
1:  movzx eax, byte ptr [rdi + r9]
    cmp eax, 10
    je 8f
    cmp eax, '+'
    je 2f
    inc r9
    jmp 1b
2:  inc r9
    xor eax, eax
3:  movzx ecx, byte ptr [rdi + r9]
    sub ecx, '0'
    cmp ecx, 9
    ja 4f
    imul eax, eax, 10
    add eax, ecx
    inc r9
    jmp 3b
4:  mov edx, 1
    cmp byte ptr [rdi + r9], ','
    jne 9f
    inc r9
    xor edx, edx
5:  movzx ecx, byte ptr [rdi + r9]
    sub ecx, '0'
    cmp ecx, 9
    ja 9f
    imul edx, edx, 10
    add edx, ecx
    inc r9
    jmp 5b
8:  xor eax, eax
    xor edx, edx
9:  ret

# hunk_at(uline) -> rax the file whose hunk row is that line of the unified document, or -1; the hunk
#   in hk_off/hk_end (ch_raw), hk_hend its file's header's end, hk_ns/hk_nc its new lines
hunk_at:
    PROLOGUE
    mov r12, rdi
    mov rbx, -1                 # the file: the last header above the line
    xor r13d, r13d
    xor ecx, ecx
1:  cmp rcx, [rip + ch_files + VEC_len]
    jae 2f
    imul rax, rcx, CF_SIZE
    add rax, [rip + ch_files + VEC_ptr]
    mov eax, [rax + CF_line]
    cmp eax, -1
    je 11f
    cmp rax, r12
    jae 11f
    mov rbx, rcx
    mov r13, rax
11: inc rcx
    jmp 1b
2:  test rbx, rbx
    js 8f
    mov r15, [rip + ch_doc]
    mov r15, [r15 + DOC_diff]
    cmp r12, [r15 + DV_n]
    jae 8f
    imul rax, r12, DL_SIZE
    add rax, [r15 + DV_lines]
    cmp dword ptr [rax + DL_kind], DK_HUNK
    jne 8f
    xor r14d, r14d              # the hunks above it in the file
    lea rcx, [r13 + 1]
3:  cmp rcx, r12
    jae 4f
    imul rax, rcx, DL_SIZE
    add rax, [r15 + DV_lines]
    cmp dword ptr [rax + DL_kind], DK_HUNK
    jne 31f
    inc r14
31: inc rcx
    jmp 3b
4:  imul r15, rbx, CF_SIZE
    add r15, [rip + ch_files + VEC_ptr]
    mov rdi, [rip + ch_raw + SB_ptr]
    mov rsi, [r15 + CF_off]
    mov rdx, [r15 + CF_end]
    mov rcx, r14
    call scan_hunk
    cmp rax, -1
    je 8f
    mov [rip + hk_off], rax
    mov [rip + hk_end], rdx
    mov [rip + hk_hend], r8
    mov rdi, [rip + ch_raw + SB_ptr]
    mov rsi, rax
    call parse_plus
    mov [rip + hk_ns], eax
    mov [rip + hk_nc], edx
    mov rax, rbx
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# unstaged_hunks(cf, push) -> eax how many of the file's changes not staged touch the hunk of
#   hunk_at; push: those go onto ch_patch
unstaged_hunks:
    PROLOGUE 32
    mov rbx, rdi
    mov r12d, esi
    xor r13d, r13d
    mov r14, [rbx + CF_uoff]
    mov r15d, [rip + hk_ns]     # the hunk's lines [r15d, [rsp])
    mov eax, [rip + hk_nc]
    test eax, eax
    jnz 0f
    mov eax, 1
0:  add eax, r15d
    mov [rsp], eax
1:  mov rdi, [rip + ch_uraw + SB_ptr]
    mov rsi, r14
    mov rdx, [rbx + CF_uend]
    xor ecx, ecx
    call scan_hunk
    cmp rax, -1
    je 9f
    mov [rsp + 8], rax
    mov [rsp + 16], rdx
    mov rdi, [rip + ch_uraw + SB_ptr]
    mov rsi, rax
    call parse_plus
    test edx, edx
    jnz 2f
    mov edx, 1                  # lines deleted after line c: c and c + 1 are beside them
2:  add edx, eax
    inc edx
    cmp eax, [rsp]
    jae 4f
    cmp edx, r15d
    jbe 4f
    inc r13d
    test r12d, r12d
    jz 4f
    lea rdi, [rip + ch_patch]
    mov rsi, [rip + ch_uraw + SB_ptr]
    add rsi, [rsp + 8]
    mov rdx, [rsp + 16]
    sub rdx, [rsp + 8]
    call sb_push
4:  mov r14, [rsp + 16]
    jmp 1b
9:  mov eax, r13d
    EPILOGUE

# hunk_op(uline, act): stage, unstage or restore the hunk on that line of the unified document, as a
#   patch git applies: staging, the changes not staged in it to the index; unstaging, the hunk out of
#   the index; restoring, the hunk out of the work tree (and the index, when the two are the same)
hunk_op:
    PROLOGUE
    mov r12, rdi
    mov r13d, esi
    cmp dword ptr [rip + ch_applying], 0
    jne 9f
    call block_at
    test rax, rax
    js 9f
    imul rbx, rax, CF_SIZE
    add rbx, [rip + ch_files + VEC_ptr]
    mov rdi, [rbx + CF_path]
    mov rsi, [rbx + CF_len]
    call scm_path_state
    test eax, 4
    jz 1f
    cmp r13d, ACT_HSTAGE        # untracked: the file as a whole
    jne 9f
    mov rdi, [rbx + CF_path]
    mov rsi, [rbx + CF_len]
    xor edx, edx
    call scm_path_op
    jmp 9f
1:  lea rdi, [rip + ch_patch]
    call sb_clear
    cmp r13d, ACT_HSTAGE
    jne 3f
    mov rdi, [rip + ch_uraw + SB_ptr]
    mov rsi, [rbx + CF_uoff]
    mov rdx, [rbx + CF_uend]
    xor ecx, ecx
    call scan_hunk
    cmp r8, -1
    je 9f
    mov rdx, r8                 # the header of git diff -U0
    sub rdx, [rbx + CF_uoff]
    mov rsi, [rip + ch_uraw + SB_ptr]
    add rsi, [rbx + CF_uoff]
    lea rdi, [rip + ch_patch]
    call sb_push
    mov rdi, rbx
    mov esi, 1
    call unstaged_hunks
    test eax, eax
    jz 9f
    lea rdi, [rip + .Lap_stage]
    jmp 5f
3:  mov rdx, [rip + hk_hend]    # the header of git diff HEAD, and the block as a hunk of its own
    sub rdx, [rbx + CF_off]
    mov rsi, [rip + ch_raw + SB_ptr]
    add rsi, [rbx + CF_off]
    lea rdi, [rip + ch_patch]
    call sb_push
    lea rdi, [rip + ch_patch]
    lea rsi, [rip + .Lbk_old]
    call sb_push_cstr
    lea rdi, [rip + ch_patch]
    mov esi, [rip + bk_os]
    call sb_push_u64
    lea rdi, [rip + ch_patch]
    mov esi, ','
    call sb_push_byte
    lea rdi, [rip + ch_patch]
    mov esi, [rip + bk_oc]
    call sb_push_u64
    lea rdi, [rip + ch_patch]
    lea rsi, [rip + .Lbk_new]
    call sb_push_cstr
    lea rdi, [rip + ch_patch]
    mov esi, [rip + hk_ns]
    call sb_push_u64
    lea rdi, [rip + ch_patch]
    mov esi, ','
    call sb_push_byte
    lea rdi, [rip + ch_patch]
    mov esi, [rip + hk_nc]
    call sb_push_u64
    lea rdi, [rip + ch_patch]
    lea rsi, [rip + .Lbk_end]
    call sb_push_cstr
    mov rdx, [rip + bk_end]
    sub rdx, [rip + bk_off]
    mov rsi, [rip + ch_raw + SB_ptr]
    add rsi, [rip + bk_off]
    lea rdi, [rip + ch_patch]
    call sb_push
    lea rdi, [rip + .Lap_unstage]
    cmp r13d, ACT_HUNSTAGE
    je 5f
    lea rdi, [rip + .Lap_restore_index]
5:  mov esi, r13d
    call apply_patch
9:  EPILOGUE

# apply_patch(args, act): git apply ARGS with ch_patch as its input; ap_answer sees how it went
apply_patch:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov edi, 16
    call mem_alloc
    mov [rax], r12d
    mov rdx, rax
    mov rdi, rbx
    lea rsi, [rip + ap_answer]
    mov rcx, [rip + ch_patch + SB_ptr]
    mov r8, [rip + ch_patch + SB_len]
    call git_run
    test eax, eax
    jz 9f
    mov dword ptr [rip + ch_applying], 1
9:  EPILOGUE

# ap_answer(ctx, ptr, len, status)
ap_answer:
    PROLOGUE
    mov ebx, [rdi]
    mov dword ptr [rip + ch_applying], 0
    test ecx, ecx
    jz 5f
    cmp ebx, ACT_HRESTORE
    jne 3f
    lea rdi, [rip + .Lap_restore]   # the index is not the work tree: the work tree alone
    mov esi, ACT_RETRY
    call apply_patch
    jmp 9f
3:  lea rdi, [rip + .Lf_stage]
    cmp ebx, ACT_HSTAGE
    je 4f
    lea rdi, [rip + .Lf_unstage]
    cmp ebx, ACT_HUNSTAGE
    je 4f
    lea rdi, [rip + .Lf_restore]
4:  call app_toast
    jmp 9f
5:  mov edi, 1
    call git_refresh
9:  EPILOGUE

# hunk_line(n) -> rax the unified line of the n-th block of changes, or -1
hunk_line:
    push rbx
    push r12
    sub rsp, 8
    mov r12, rdi
    xor ebx, ebx
1:  mov rax, [rip + ch_doc]
    mov rax, [rax + DOC_diff]
    cmp rbx, [rax + DV_n]
    jae 8f
    mov rdi, rbx
    call block_start
    cmp rax, rbx
    jne 2f
    test r12, r12
    jz 9f
    dec r12
2:  inc rbx
    jmp 1b
8:  mov rax, -1
9:  add rsp, 8
    pop r12
    pop rbx
    ret

# ---------------- tests ----------------

# FN c_print_changes(sb, ...): "changes area=0|1|2 mode=all|one sel=PATH busy=0|1 side=0|1 +A -D", then per file
#   "file=PATH +A -D line=L folded=0|1" (print-changes)
FN c_print_changes
    PROLOGUE
    mov rbx, rdi
    cmp qword ptr [rip + ch_doc], 0
    jne 1f
    mov rdi, rbx
    lea rsi, [rip + .Lp_none]
    call sb_push_cstr
    xor eax, eax
    EPILOGUE
1:  mov rdi, rbx
    lea rsi, [rip + .Lp_head]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Lp_area]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + ch_area]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lp_mode]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Lp_all]
    cmp dword ptr [rip + cfg_diff_files], 0
    je 2f
    lea rsi, [rip + .Lp_one]
2:  call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Lp_layout]
    cmp dword ptr [rip + cfg_diff_layout], 0
    je 21f
    lea rsi, [rip + .Lp_split]
21: call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Lp_sel]
    call sb_push_cstr
    mov rsi, [rip + ch_sel]
    test rsi, rsi
    jz 3f
    mov rdi, rbx
    call sb_push_cstr
3:  mov rdi, rbx
    lea rsi, [rip + .Lp_busy]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + ch_busy]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lp_side]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + ch_side]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lp_top]
    call sb_push_cstr
    call view_doc
    mov rsi, [rax + DOC_scrolly]
    sar rsi, 8
    mov rdi, rbx
    call sb_push_u64
    mov rdi, rbx
    mov esi, [rip + ch_add]
    mov edx, [rip + ch_del]
    call push_counts
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    xor r12d, r12d
4:  cmp r12, [rip + ch_files + VEC_len]
    jae 8f
    imul r13, r12, CF_SIZE
    add r13, [rip + ch_files + VEC_ptr]
    mov rdi, rbx
    lea rsi, [rip + .Lp_file]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [r13 + CF_path]
    mov rdx, [r13 + CF_len]
    call sb_push
    mov rdi, rbx
    mov esi, [r13 + CF_add]
    mov edx, [r13 + CF_del]
    call push_counts
    mov rdi, rbx
    lea rsi, [rip + .Lp_line]
    call sb_push_cstr
    mov eax, [r13 + CF_line]
    cmp eax, -1
    jne 5f
    mov rdi, rbx
    mov esi, '-'
    call sb_push_byte
    jmp 6f
5:  mov rdi, rbx
    mov esi, eax
    call sb_push_u64
6:  mov rdi, rbx
    lea rsi, [rip + .Lp_row]
    call sb_push_cstr
    mov eax, [r13 + CF_sline]
    cmp eax, -1
    jne 61f
    mov rdi, rbx
    mov esi, '-'
    call sb_push_byte
    jmp 62f
61: mov rdi, rbx
    mov esi, eax
    call sb_push_u64
62: mov rdi, rbx
    lea rsi, [rip + .Lp_folded]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [r13 + CF_flags]
    and esi, CFF_FOLDED
    call sb_push_u64
    # each block of changes shown: S staged, U with changes not staged
    mov rdi, rbx
    lea rsi, [rip + .Lp_hunks]
    call sb_push_cstr
    mov eax, [r13 + CF_line]
    cmp eax, -1
    je 69f
    lea r14, [rax + 1]
64: mov rcx, [rip + ch_doc]
    mov rcx, [rcx + DOC_diff]
    cmp r14, [rcx + DV_n]
    jae 69f
    imul rdx, r14, DL_SIZE
    add rdx, [rcx + DV_lines]
    mov eax, [rdx + DL_kind]
    cmp eax, DK_FILE
    je 69f
    mov rdi, r14                # each block of changes
    call block_at
    test rax, rax
    js 68f
    mov rdi, [r13 + CF_path]
    mov rsi, [r13 + CF_len]
    call scm_path_state
    mov esi, 'U'
    test eax, 4
    jnz 67f
    mov rdi, r13
    xor esi, esi
    call unstaged_hunks
    mov esi, 'S'
    test eax, eax
    jz 67f
    mov esi, 'U'
67: mov rdi, rbx
    call sb_push_byte
68: inc r14
    jmp 64b
69: mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    inc r12
    jmp 4b
8:  xor eax, eax
    EPILOGUE

# FN c_print_changes_split(sb, ...): side by side, per row "K left | K right", K the row's kind:
#   space context, - deleted, + added, @ hunk, F file, i note, . nothing on that side
FN c_print_changes_split
    mov rsi, [rip + ch_left]
    mov rdx, [rip + ch_right]
    jmp print_sides

# FN c_print_diff_split(sb, ...): a diff tab of git's (diffsplit.s) as c_print_changes_split prints the
#   changes tab, or "unified" when it is not side by side
FN c_print_diff_split
    PROLOGUE 16
    mov rbx, rdi
    call diffsplit_shown
    test eax, eax
    jnz 1f
    mov rdi, rbx
    lea rsi, [rip + .Lp_unified]
    call sb_push_cstr
    jmp 9f
1:  mov edi, 1
    call diffsplit_side
    mov [rsp], rax
    xor edi, edi
    call diffsplit_side
    mov rdi, rbx
    mov rsi, rax
    mov rdx, [rsp]
    call print_sides
9:  xor eax, eax
    EPILOGUE

# print_sides(sb, left, right): per row "K left | K right"
print_sides:
    PROLOGUE 16
    mov rbx, rdi
    mov r15, rsi
    mov [rsp], rdx
    test r15, r15
    jz 9f
    xor r12d, r12d
1:  mov rax, [r15 + DOC_diff]
    cmp r12, [rax + DV_n]
    jae 9f
    mov rdi, r15
    call push_row
    mov rdi, rbx
    lea rsi, [rip + .Lp_bar]
    call sb_push_cstr
    mov rdi, [rsp]
    call push_row
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    inc r12
    jmp 1b
9:  xor eax, eax
    EPILOGUE
# push_row(doc): row r12 of a side onto rbx as "K text" (the caller's registers)
push_row:
    push r13
    push r14
    sub rsp, 8
    mov r13, rdi
    mov rax, [r13 + DOC_diff]
    cmp r12, [rax + DV_n]
    jae 9f
    imul rcx, r12, DL_SIZE
    add rcx, [rax + DV_lines]
    mov ecx, [rcx + DL_kind]
    lea rax, [rip + .Lp_kinds]
    movzx esi, byte ptr [rax + rcx]
    mov rdi, rbx
    call sb_push_byte
    mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    mov rdi, r13
    mov rsi, r12
    call doc_line_text
    mov rdi, rbx
    mov rsi, rax
    call sb_push
9:  add rsp, 8
    pop r14
    pop r13
    ret

# push_counts(sb, added, deleted): " +A -D"
push_counts:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    lea rsi, [rip + .Lp_plus]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, r12d
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lp_minus]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, r13d
    call sb_push_u64
    pop r13
    pop r12
    pop rbx
    ret

# FN c_changes_act(sb, rest, len): changes-act ACTION [N] runs a toolbar or header action as a
#   click would: all | one | prev | next | fold N | open N
FN c_changes_act
    PROLOGUE 16
    mov rbx, rdi
    mov r13, rsi                # the word
    lea r15, [rsi + rdx]        # the end
1:  cmp r13, r15
    jae 7f
    cmp byte ptr [r13], ' '
    jne 2f
    inc r13
    jmp 1b
2:  mov r14, r13
3:  cmp r14, r15
    jae 4f
    cmp byte ptr [r14], ' '
    je 4f
    inc r14
    jmp 3b
4:  sub r14, r13                # its length
    xor r12d, r12d
5:  lea rax, [rip + .La_names]
    mov rdx, [rax + r12*8]
    test rdx, rdx
    jz 7f
    mov rdi, r13
    mov rsi, r14
    call str_eq_cstr
    test eax, eax
    jnz 6f
    inc r12
    jmp 5b
6:  lea rax, [rip + .La_acts]
    lea rax, [rax + r12*8]
    mov ecx, [rax]
    mov [rip + ch_act], ecx
    mov ecx, [rax + 4]
    mov [rip + ch_arg], rcx
    cmp ecx, -1
    jne 8f
    # the number after it
    lea rdi, [r13 + r14]
62: cmp rdi, r15
    jae 8f
    cmp byte ptr [rdi], ' '
    jne 63f
    inc rdi
    jmp 62b
63: mov rsi, r15
    sub rsi, rdi
    call parse_u64
    mov [rip + ch_arg], rax
    jmp 8f
7:  mov rdi, rbx
    lea rsi, [rip + .La_bad]
    call sb_push_cstr
    xor eax, eax
    EPILOGUE
8:  mov eax, [rip + ch_act]
    cmp eax, ACT_HSTAGE
    jb 81f
    cmp eax, ACT_HRESTORE
    ja 81f
    cmp qword ptr [rip + ch_doc], 0
    je 81f
    mov rdi, [rip + ch_arg]     # the n-th hunk
    call hunk_line
    mov [rip + ch_arg], rax
81: call changes_tick
    xor eax, eax
    EPILOGUE

.section .rodata
.Ltitle: .asciz "Changes"
.Ldiff: .asciz "diff"
.Lno_color: .asciz "--no-color"
.Lno_ext: .asciz "--no-ext-diff"
.Lhead: .asciz "HEAD"
.Lno_index: .asciz "--no-index"
.Ldashdash: .asciz "--"
.Ldevnull: .asciz "/dev/null"
.Lt_unified: .asciz "Unified"
.Lt_split: .asciz "Side by side"
.Lt_all: .asciz "All files"
.Lt_one: .asciz "One file"
.Lt_prev: .asciz "Previous file  ["
.Lt_next: .asciz "Next file  ]"
.Lloading: .asciz "Loading changes"
.Lof: .asciz " of "
.Lfiles: .asciz " files"
.Larea_staged: .asciz ", staged"
.Larea_unstaged: .asciz ", not staged"
.Lfile: .asciz " file"
.Lb_open: .asciz "Open file"
.Lp_none: .asciz "changes none\n"
.Lp_head: .asciz "changes "
.Lp_area: .asciz "area="
.Lp_mode: .asciz " mode="
.Lp_all: .asciz "all"
.Lp_one: .asciz "one"
.Lp_layout: .asciz " layout=unified"
.Lp_split: .asciz " layout=split"
.Lp_sel: .asciz " sel="
.Lp_busy: .asciz " busy="
.Lp_side: .asciz " side="
.Lp_top: .asciz " top="
.Lp_file: .asciz "file="
.Lp_bar: .asciz " | "
.Lp_unified: .asciz "unified\n"
.Lp_kinds: .ascii " +-@iF."
.Lp_plus: .asciz " +"
.Lp_minus: .asciz " -"
.Lp_line: .asciz " line="
.Lp_row: .asciz " row="
.Lp_folded: .asciz " folded="
.La_all: .asciz "all"
.La_one: .asciz "one"
.La_prev: .asciz "prev"
.La_next: .asciz "next"
.La_fold: .asciz "fold"
.La_open: .asciz "open"
.La_unified: .asciz "unified"
.La_split: .asciz "split"
.La_hstage: .asciz "stage-hunk"
.La_hunstage: .asciz "unstage-hunk"
.La_hrestore: .asciz "restore-hunk"
.La_fstage: .asciz "stage"
.La_funstage: .asciz "unstage"
.La_stage_all: .asciz "stage-all"
.La_unstage_all: .asciz "unstage-all"
.La_area: .asciz "area"
.La_bad: .asciz "changes-act: all | one | prev | next | fold N | open N | unified | split | stage-hunk N | unstage-hunk N | restore-hunk N | stage N | unstage N | stage-all | unstage-all | area 0|1|2\n"
.Lt_open: .asciz "Open file"
.Lb_commit: .asciz "Commit"
.Lb_unstage_all2: .asciz "Unstage All"
.Lb_stage_all2: .asciz "Stage All"
.Lt_stage_all: .asciz "Stage all changes"
.Lt_unstage_all: .asciz "Unstage all changes"
.Lt_fstage: .asciz "Stage file"
.Lt_funstage: .asciz "Unstage file"
.Lt_frestore: .asciz "Discard the file's changes"
.Lt_hstage: .asciz "Stage hunk"
.Lt_hunstage: .asciz "Unstage hunk"
.Lt_hrestore: .asciz "Discard hunk"
.Lb_stage: .asciz "Stage"
.Lb_unstage: .asciz "Unstage"
.Lb_restore: .asciz "Restore"
.Lb_stage_all: .asciz "Stage all"
.Lb_unstage_all: .asciz "Unstage all"
.Lf_stage: .asciz "Could not stage the change"
.Lf_unstage: .asciz "Could not unstage the change"
.Lf_restore: .asciz "Could not restore the change"
.Lu0: .asciz "-U0"
.Lg_apply: .asciz "apply"
.Lg_cached: .asciz "--cached"
.Lg_zero: .asciz "--unidiff-zero"
.Lg_rev: .asciz "-R"
.Lg_index: .asciz "--index"
.Lg_ws: .asciz "--whitespace=nowarn"
.Lg_stdin: .asciz "-"
.Lp_hunks: .asciz " hunks="
.Lbk_old: .asciz "@@ -"
.Lbk_new: .asciz " +"
.Lbk_end: .asciz " @@\n"
.p2align 3
.Ltb_labels: .quad .Lb_commit, .Lb_unstage_all2, .Lb_stage_all2
.La_names: .quad .La_all, .La_one, .La_prev, .La_next, .La_fold, .La_open, .La_unified, .La_split
           .quad .La_hstage, .La_hunstage, .La_hrestore, .La_fstage, .La_funstage
           .quad .La_stage_all, .La_unstage_all, .La_area, 0
.Lap_stage: .quad .Lg_apply, .Lg_cached, .Lg_zero, .Lg_ws, .Lg_stdin, 0
.Lap_unstage: .quad .Lg_apply, .Lg_cached, .Lg_rev, .Lg_zero, .Lg_ws, .Lg_stdin, 0
.Lap_restore_index: .quad .Lg_apply, .Lg_rev, .Lg_index, .Lg_zero, .Lg_ws, .Lg_stdin, 0
.Lap_restore: .quad .Lg_apply, .Lg_rev, .Lg_zero, .Lg_ws, .Lg_stdin, 0
# per name: the action, and its argument (-1: the number after it)
.La_acts: .long ACT_MODE, 0, ACT_MODE, 1, ACT_PREV, 0, ACT_NEXT, 0, ACT_FOLD, -1, ACT_OPEN, -1
          .long ACT_LAYOUT, 0, ACT_LAYOUT, 1
          .long ACT_HSTAGE, -1, ACT_HUNSTAGE, -1, ACT_HRESTORE, -1, ACT_FSTAGE, -1, ACT_FUNSTAGE, -1
          .long ACT_ALL, 0, ACT_ALL, 1, ACT_AREA, -1
