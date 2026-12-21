# A file's history and some lines' (Git: Show History for File, Git: Show History for Selection; the editor
#   menu's Git row): a tab "History: NAME", a diff of git's (unified or side by side, diffsplit.s) with what the
#   selected commit changed in the file, or in those lines alone (git log -L gives each commit's changes to
#   them), and under it the commits, newest first: version, date, author and message. A click on one shows
#   what that one changed. One such tab at a time: asking again shows the other history in it.
.include "flint.inc"

.equ ID_FH_ROW, 0x5f2900        # + row
.equ ID_FH_SCROLL, 0x5f29ff
.equ FH_SHOW, 8                 # commits the table shows at a time

STRUCT
F FC_hash, 8                    # cstrs in fh_log
F FC_short, 8
F FC_date, 8
F FC_author, 8
F FC_subject, 8
F FC_rest, 8                    # what git put after the record: the patch (some lines' history), or the name
F FC_restlen, 8                 # the file had in that commit, a cstr (a file's)
ENDSTRUCT FC_SIZE

.bss
.p2align 3
fh_doc: .quad 0                 # the tab's document, or 0
fh_dv: .quad 0                  # and its DV
fh_path: .quad 0                # the file, in the work tree (owned)
fh_spec: .quad 0                # some lines' history: "L1,L2:PATH" for git log -L (owned); 0: the file's
fh_log: .zero SB_SIZE           # git's answer, the rows point into it
fh_rows: .zero VEC_SIZE         # FC
fh_label: .zero SB_SIZE         # "PATH" or "PATH, lines L1-L2" and a NUL (print-filehist)
fh_tmp: .zero SB_SIZE
fh_sel: .long 0
fh_scroll: .long 0              # of the table, in pixels
fh_state: .long 0               # 0 the log is on its way, 1 shown
fh_seq: .long 0                 # the log asked for last: an older answer is dropped
fh_dseq: .long 0                # and the commit's diff

.text

# FN cmd_git_file_history(): Git: Show History for File: the commits that changed the active file (renames
#   followed)
FN cmd_git_file_history
    xor edi, edi
    jmp fh_open
# FN cmd_git_selection_history(): Git: Show History for Selection: those that changed the selection's lines as
#   they are at HEAD; the caret's line without a selection
FN cmd_git_selection_history
    mov edi, 1
fh_open:
    PROLOGUE 32
    mov r15d, edi
    cmp dword ptr [rip + g_git_on], 0
    jne 1f
    lea rdi, [rip + .Lno_repo]
    cmp dword ptr [rip + g_git_paused], 0
    je 11f
    lea rdi, [rip + g_git_paused_text]
11: call app_toast
    EPILOGUE
1:  mov rbx, [rip + g_doc]
    test rbx, rbx
    jz 8f
    mov rdi, [rbx + DOC_path]
    test rdi, rdi
    jz 8f
    call git_rel
    test rax, rax
    jz 8f
    mov r12, rax                # the path in the work tree
    mov r13, rdx
    xor r14d, r14d              # the lines, from 1; 0: the whole file
    test r15d, r15d
    jz 3f
    mov rdi, rbx
    call ed_sel
    mov [rsp], rax
    mov [rsp + 8], rdx
    mov rdi, rbx
    mov rsi, rax
    call doc_line_of
    mov r14, rax
    mov rdi, rbx
    mov rsi, [rsp + 8]
    call doc_line_of
    mov r15, rax
    cmp r15, r14
    jbe 2f
    mov rdi, rbx                # a selection that ends where a line starts does not take that line
    mov rsi, r15
    call doc_line_start
    cmp rax, [rsp + 8]
    jne 2f
    dec r15
2:  inc r14
    inc r15
3:  mov rdi, r12
    mov rsi, r13
    call mem_dup
    mov r12, rax
    mov rdi, [rip + fh_path]
    call mem_free
    mov [rip + fh_path], r12
    mov rdi, [rip + fh_spec]
    call mem_free
    mov qword ptr [rip + fh_spec], 0
    lea rdi, [rip + fh_label]
    call sb_clear
    lea rdi, [rip + fh_label]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    test r14, r14
    jz 5f
    lea rdi, [rip + fh_label]
    lea rsi, [rip + .Lline]
    call sb_push_cstr
    cmp r14, r15
    je 4f
    lea rdi, [rip + fh_label]
    mov esi, 's'
    call sb_push_byte
4:  lea rdi, [rip + fh_label]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + fh_label]
    mov rsi, r14
    call sb_push_u64
    cmp r14, r15
    je 41f
    lea rdi, [rip + fh_label]
    mov esi, '-'
    call sb_push_byte
    lea rdi, [rip + fh_label]
    mov rsi, r15
    call sb_push_u64
41: lea rdi, [rip + fh_tmp]     # "L1,L2:PATH"
    call sb_clear
    lea rdi, [rip + fh_tmp]
    mov rsi, r14
    call sb_push_u64
    lea rdi, [rip + fh_tmp]
    mov esi, ','
    call sb_push_byte
    lea rdi, [rip + fh_tmp]
    mov rsi, r15
    call sb_push_u64
    lea rdi, [rip + fh_tmp]
    mov esi, ':'
    call sb_push_byte
    lea rdi, [rip + fh_tmp]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    mov rdi, [rip + fh_tmp + SB_ptr]
    mov rsi, [rip + fh_tmp + SB_len]
    call mem_dup
    mov [rip + fh_spec], rax
5:  lea rdi, [rip + fh_label]
    xor esi, esi
    call sb_push_byte
    mov qword ptr [rip + fh_rows + VEC_len], 0
    mov dword ptr [rip + fh_state], 0
    mov dword ptr [rip + fh_sel], 0
    mov dword ptr [rip + fh_scroll], 0
    inc dword ptr [rip + fh_dseq]
    # the tab's name: "History: NAME"
    lea rdi, [rip + fh_tmp]
    call sb_clear
    lea rdi, [rip + fh_tmp]
    lea rsi, [rip + .Ltitle]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, r13
    call path_basename
    lea rdi, [rip + fh_tmp]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + fh_tmp]
    xor esi, esi
    call sb_push_byte
    # the tab: the one open, or a new one
    mov rbx, [rip + fh_doc]
    test rbx, rbx
    jz 6f
    call fh_tab
    test rax, rax
    js 6f
    mov rdi, rax
    call app_activate_tab
    mov r14, [rbx + DOC_diff]
    mov rdi, [r14 + DV_name]
    call mem_free
    mov rdi, [rip + fh_tmp + SB_ptr]
    mov rsi, [rip + fh_tmp + SB_len]
    dec rsi
    call mem_dup
    mov [r14 + DV_name], rax
    mov [rbx + DOC_name], rax
    mov rdi, rbx
    lea rsi, [rip + .Lempty]
    xor edx, edx
    call wsdiff_show
    jmp 7f
6:  mov rdi, [rip + fh_tmp + SB_ptr]
    lea rsi, [rip + .Lempty]
    xor edx, edx
    mov ecx, 1
    call wsdiff_tab
    mov rbx, rax
    mov [rip + fh_doc], rbx
    mov r14, [rbx + DOC_diff]
    mov [rip + fh_dv], r14
    or dword ptr [r14 + DV_flags], DVF_HISTORY
7:  mov rdi, [r14 + DV_path]    # the file's name: its language colours the diff
    call mem_free
    mov rdi, r12
    mov rsi, r13
    call mem_dup
    mov [r14 + DV_path], rax
    mov rdi, rbx
    call doc_language_refresh
    call fh_top
    call app_update_title
    call fh_log_start
    EPILOGUE
8:  lea rdi, [rip + .Lnot_in_repo]
    call app_toast
    EPILOGUE

# fh_tab() -> rax the index of the history's tab, or -1
fh_tab:
    xor ecx, ecx
    mov rdx, [rip + fh_doc]
1:  cmp rcx, [rip + g_tabs + VEC_len]
    jae 2f
    imul rax, rcx, TAB_SIZE
    add rax, [rip + g_tabs + VEC_ptr]
    cmp qword ptr [rax + TAB_kind], TAB_DOC
    jne 3f
    cmp [rax + TAB_doc], rdx
    je 4f
3:  inc rcx
    jmp 1b
2:  mov rax, -1
    ret
4:  mov rax, rcx
    ret

# fh_top(): the diff from its top
fh_top:
    mov rax, [rip + fh_doc]
    test rax, rax
    jz 9f
    mov qword ptr [rax + DOC_cur], 0
    mov qword ptr [rax + DOC_anchor], 0
    mov qword ptr [rax + DOC_scrolly], 0
    mov qword ptr [rax + DOC_scrollx], 0
    mov dword ptr [rip + g_dirty], 1
9:  ret

# fh_log_start(): git log -n200 --no-color --no-ext-diff --date=... --format=... and --follow --name-only --
#   PATH, or -L L1,L2:PATH
fh_log_start:
    push rbx
    inc dword ptr [rip + fh_seq]
    mov edi, 8
    call mem_alloc
    mov rbx, rax
    mov eax, [rip + fh_seq]
    mov [rbx], rax
    lea rdi, [rip + args_log]
    mov rcx, [rip + fh_spec]
    test rcx, rcx
    jnz 1f
    lea rax, [rip + .Lfollow]
    mov [rdi + 48], rax
    lea rax, [rip + .Lname_only]
    mov [rdi + 56], rax
    lea rax, [rip + .Ldashdash]
    mov [rdi + 64], rax
    mov rax, [rip + fh_path]
    mov [rdi + 72], rax
    mov qword ptr [rdi + 80], 0
    jmp 2f
1:  lea rax, [rip + .Ldash_l]
    mov [rdi + 48], rax
    mov [rdi + 56], rcx
    mov qword ptr [rdi + 64], 0
2:  lea rsi, [rip + on_log]
    mov rdx, rbx
    xor ecx, ecx
    xor r8d, r8d
    call git_run
    pop rbx
    ret

# on_log(ctx, ptr, len, status): records "\x01HASH\x1fSHORT\x1fDATE\x1fAUTHOR\x1fSUBJECT\x1d", each followed by
#   its patch or the file's name then, into the rows; the newest one is shown
on_log:
    PROLOGUE
    mov eax, [rdi]
    cmp eax, [rip + fh_seq]
    jne 9f
    cmp qword ptr [rip + fh_doc], 0
    je 9f
    mov rbx, rsi
    mov r12, rdx
    lea rdi, [rip + fh_log]
    call sb_clear
    lea rdi, [rip + fh_log]
    mov rsi, rbx
    mov rdx, r12
    call sb_push
    lea rdi, [rip + fh_log]
    xor esi, esi
    call sb_push_byte
    mov qword ptr [rip + fh_rows + VEC_len], 0
    mov rbx, [rip + fh_log + SB_ptr]
    mov r12, [rip + fh_log + SB_len]
    lea r12, [rbx + r12 - 1]    # the end: the NUL
.Lol_rec:
    cmp rbx, r12
    jae .Lol_done
    inc rbx
    cmp byte ptr [rbx - 1], 1
    jne .Lol_rec
    lea rdi, [rip + fh_rows]
    mov esi, FC_SIZE
    call vec_push
    mov r14, rax
    xor r13d, r13d              # the five fields
2:  mov [r14 + r13*8], rbx
3:  cmp rbx, r12
    jae .Lol_cut
    mov al, [rbx]
    cmp al, 0x1f
    je 4f
    cmp al, 0x1d
    je 4f
    inc rbx
    jmp 3b
4:  mov byte ptr [rbx], 0
    inc rbx
    inc r13d
    cmp r13d, 5
    jb 2b
5:  cmp rbx, r12                # what follows, up to the next record
    jae 6f
    cmp byte ptr [rbx], 10
    jne 6f
    inc rbx
    jmp 5b
6:  mov [r14 + FC_rest], rbx
    mov rcx, rbx
7:  cmp rcx, r12
    jae 8f
    cmp byte ptr [rcx], 1
    je 8f
    inc rcx
    jmp 7b
8:  mov rax, rcx
    sub rax, rbx
    mov [r14 + FC_restlen], rax
    mov rdi, rbx
    mov rbx, rcx
    cmp qword ptr [rip + fh_spec], 0
    jne .Lol_rec
    # a file's history: the name the file had then, a line: a cstr
81: cmp rdi, rcx
    jae 83f
    cmp byte ptr [rdi], 10
    je 82f
    inc rdi
    jmp 81b
82: mov byte ptr [rdi], 0
    jmp .Lol_rec
83: cmp rcx, r12
    je .Lol_rec
    mov qword ptr [r14 + FC_restlen], 0
    jmp .Lol_rec
.Lol_cut:
    dec qword ptr [rip + fh_rows + VEC_len]
.Lol_done:
    mov dword ptr [rip + fh_state], 1
    mov dword ptr [rip + g_dirty], 1
    cmp qword ptr [rip + fh_rows + VEC_len], 0
    je 9f
    xor edi, edi
    call fh_select
9:  EPILOGUE

# fh_select(row): the diff shows what that commit changed
fh_select:
    PROLOGUE
    mov [rip + fh_sel], edi
    mov dword ptr [rip + g_dirty], 1
    mov eax, edi
    imul rax, rax, FC_SIZE
    add rax, [rip + fh_rows + VEC_ptr]
    mov r12, rax
    mov rbx, [rip + fh_doc]
    test rbx, rbx
    jz 9f
    inc dword ptr [rip + fh_dseq]
    cmp qword ptr [rip + fh_spec], 0
    je 2f
    mov rdi, rbx                # some lines: the patch git log -L gave with the commit
    mov rsi, [r12 + FC_rest]
    mov rdx, [r12 + FC_restlen]
    call wsdiff_show
    call fh_top
    EPILOGUE
2:  # the file: git show --format= --no-color --no-ext-diff -m --first-parent HASH -- NAME
    mov edi, 8
    call mem_alloc
    mov r13, rax
    mov eax, [rip + fh_dseq]
    mov [r13], rax
    lea rdi, [rip + args_show]
    mov rax, [r12 + FC_hash]
    mov [rdi + 48], rax
    mov rax, [rip + fh_path]
    cmp qword ptr [r12 + FC_restlen], 0
    je 3f
    mov rcx, [r12 + FC_rest]
    cmp byte ptr [rcx], 0
    je 3f
    mov rax, rcx
3:  mov [rdi + 64], rax
    lea rsi, [rip + on_show]
    mov rdx, r13
    xor ecx, ecx
    xor r8d, r8d
    call git_run
9:  EPILOGUE

# on_show(ctx, ptr, len, status): the commit's diff of the file
on_show:
    PROLOGUE
    mov eax, [rdi]
    cmp eax, [rip + fh_dseq]
    jne 9f
    mov rdi, [rip + fh_doc]
    test rdi, rdi
    jz 9f
    call wsdiff_show
    call fh_top
9:  EPILOGUE

# FN filehist_gone(dv): a diff freed: the history's tab is closed
FN filehist_gone
    cmp rdi, [rip + fh_dv]
    jne 9f
    mov qword ptr [rip + fh_doc], 0
    mov qword ptr [rip + fh_dv], 0
    inc dword ptr [rip + fh_seq]
    inc dword ptr [rip + fh_dseq]
9:  ret

# FN filehist_is() -> eax 1 when the document shown is the history's
FN filehist_is
    xor eax, eax
    mov rcx, [rip + fh_doc]
    test rcx, rcx
    jz 9f
    cmp rcx, [rip + g_doc]
    sete al
9:  ret

# FN filehist_active() -> eax 1 when the tab shown is the history's
FN filehist_active
    xor eax, eax
    mov rcx, [rip + fh_doc]
    test rcx, rcx
    jz 9f
    cmp rcx, [rip + g_doc]
    jne 9f
    jmp diffsplit_active
9:  ret

# FN filehist_draw(x, y, w, h): the diff, and under it the commits
FN filehist_draw
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    M eax, MI_24
    imul eax, eax, FH_SHOW + 1
    add eax, [rip + g_mt + 4*MI_8]
    mov ecx, [rsp + 12]
    sar ecx, 1
    cmp eax, ecx
    cmovg eax, ecx
    mov ebx, eax                # the table's height: at most half
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    sub ecx, ebx
    call diffsplit_draw
    mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, [rsp + 12]
    sub esi, ebx
    mov edx, [rsp + 8]
    mov ecx, ebx
    call panel
    EPILOGUE

# panel(x, y, w, h): Version, Date, Author, Commit Message, then a row a commit; the wheel and a bar scroll them
panel:
    PROLOGUE 64
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    COLOR r8d, T_PANEL
    call gfx_fill
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    M eax, MI_24
    mov [rsp + 16], eax         # a row's height
    mov eax, [rsp]
    add eax, [rip + g_mt + 4*MI_12]
    mov [rsp + 32], eax         # the columns' left edges
    mov edi, 92
    call sc
    add eax, [rsp + 32]
    mov [rsp + 36], eax
    mov edi, 150
    call sc
    add eax, [rsp + 36]
    mov [rsp + 40], eax
    mov edi, 180
    call sc
    add eax, [rsp + 40]
    mov [rsp + 44], eax
    mov eax, [rsp]
    add eax, [rsp + 8]
    sub eax, [rip + g_mt + 4*MI_12]
    sub eax, [rsp + 44]
    jns 1f
    xor eax, eax
1:  mov [rsp + 48], eax         # the message's width
    mov eax, [rsp + 4]
    add eax, [rip + g_mt + 4*MI_1]
    mov [rsp + 20], eax         # the heading's top, then the rows'
    mov edi, [rsp + 32]
    mov esi, [rsp + 20]
    mov edx, [rsp + 36]
    sub edx, edi
    mov ecx, [rsp + 16]
    lea r8, [rip + .Lh_version]
    COLOR r9d, T_MUTED
    call cell
    mov edi, [rsp + 36]
    mov esi, [rsp + 20]
    mov edx, [rsp + 40]
    sub edx, edi
    mov ecx, [rsp + 16]
    lea r8, [rip + .Lh_date]
    COLOR r9d, T_MUTED
    call cell
    mov edi, [rsp + 40]
    mov esi, [rsp + 20]
    mov edx, [rsp + 44]
    sub edx, edi
    mov ecx, [rsp + 16]
    lea r8, [rip + .Lh_author]
    COLOR r9d, T_MUTED
    call cell
    mov edi, [rsp + 44]
    mov esi, [rsp + 20]
    mov edx, [rsp + 48]
    mov ecx, [rsp + 16]
    lea r8, [rip + .Lh_message]
    COLOR r9d, T_MUTED
    call cell
    mov eax, [rsp + 16]
    add [rsp + 20], eax
    mov eax, [rsp + 4]
    add eax, [rsp + 12]
    sub eax, [rsp + 20]
    mov [rsp + 24], eax         # the rows' height
    mov rax, [rip + fh_rows + VEC_len]
    mov [rsp + 28], eax
    test eax, eax
    jnz 2f
    # none: why
    lea r8, [rip + .Lloading]
    cmp dword ptr [rip + fh_state], 0
    je 11f
    lea r8, [rip + .Lnone_file]
    cmp qword ptr [rip + fh_spec], 0
    je 11f
    lea r8, [rip + .Lnone_lines]
11: mov edi, [rsp + 32]
    mov esi, [rsp + 20]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 16]
    COLOR r9d, T_MUTED
    call cell
    EPILOGUE
2:  # the wheel
    mov edi, [rsp]
    mov esi, [rsp + 20]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 24]
    call ui_in
    test eax, eax
    jz 21f
    mov eax, [rip + g_scroll_y]
    add [rip + fh_scroll], eax
21: mov eax, [rsp + 28]
    imul eax, [rsp + 16]
    sub eax, [rsp + 24]
    jns 22f
    xor eax, eax
22: cmp [rip + fh_scroll], eax
    jle 23f
    mov [rip + fh_scroll], eax
23: cmp dword ptr [rip + fh_scroll], 0
    jge 24f
    mov dword ptr [rip + fh_scroll], 0
24: mov edi, [rsp]
    mov esi, [rsp + 20]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 24]
    call gfx_clip_push
    mov eax, [rip + fh_scroll]
    xor edx, edx
    div dword ptr [rsp + 16]
    mov ebx, eax                # the first row on screen
    imul eax, [rsp + 16]
    mov r13d, [rsp + 20]
    add r13d, eax
    sub r13d, [rip + fh_scroll]
.Lpn_row:
    cmp ebx, [rsp + 28]
    jae .Lpn_done
    mov eax, [rsp + 20]
    add eax, [rsp + 24]
    cmp r13d, eax
    jge .Lpn_done
    mov eax, ebx
    imul rax, rax, FC_SIZE
    add rax, [rip + fh_rows + VEC_ptr]
    mov r14, rax
    lea edi, [rbx + ID_FH_ROW]
    mov esi, [rsp]
    mov edx, r13d
    mov ecx, [rsp + 8]
    sub ecx, [rip + g_mt + 4*MI_12]
    mov r8d, [rsp + 16]
    call ui_btn
    mov [rsp + 52], eax
    test eax, UB_HOVER
    jz 3f
    call ui_hand
3:  test dword ptr [rsp + 52], UB_PRESS
    jz 4f
    cmp ebx, [rip + fh_sel]
    je 4f
    mov edi, ebx
    call fh_select
4:  COLOR r8d, T_ACTIVE
    cmp ebx, [rip + fh_sel]
    je 41f
    test dword ptr [rsp + 52], UB_HOVER
    jz 42f
    COLOR r8d, T_HOVER
41: mov edi, [rsp]
    mov esi, r13d
    mov edx, [rsp + 8]
    mov ecx, [rsp + 16]
    call gfx_fill
42: mov edi, [rsp + 32]
    mov esi, r13d
    mov edx, [rsp + 36]
    sub edx, edi
    mov ecx, [rsp + 16]
    mov r8, [r14 + FC_short]
    COLOR r9d, T_FG
    call cell
    mov edi, [rsp + 36]
    mov esi, r13d
    mov edx, [rsp + 40]
    sub edx, edi
    mov ecx, [rsp + 16]
    mov r8, [r14 + FC_date]
    COLOR r9d, T_FG
    call cell
    mov edi, [rsp + 40]
    mov esi, r13d
    mov edx, [rsp + 44]
    sub edx, edi
    mov ecx, [rsp + 16]
    mov r8, [r14 + FC_author]
    COLOR r9d, T_FG
    call cell
    mov edi, [rsp + 44]
    mov esi, r13d
    mov edx, [rsp + 48]
    mov ecx, [rsp + 16]
    mov r8, [r14 + FC_subject]
    COLOR r9d, T_FG
    call cell
    add r13d, [rsp + 16]
    inc ebx
    jmp .Lpn_row
.Lpn_done:
    call gfx_clip_pop
    mov eax, [rsp + 28]
    imul eax, [rsp + 16]
    mov ecx, [rsp + 24]
    mov r10d, [rsp]
    add r10d, [rsp + 8]
    sub r10d, [rip + g_mt + 4*MI_12]
    mov r11d, [rsp + 20]
    push rcx
    push rax
    mov edi, ID_FH_SCROLL
    mov esi, r10d
    mov edx, r11d
    M ecx, MI_12
    mov r8d, [rsp + 16 + 24]
    lea r9, [rip + fh_scroll]
    call ui_scrollbar
    add rsp, 16
    EPILOGUE

# cell(x, y, w, h, cstr, argb): the text, cut where its column ends
cell:
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], ecx
    mov r12, r8
    mov r13d, r9d
    sub edx, [rip + g_mt + 4*MI_8]
    jns 1f
    xor edx, edx
1:  call gfx_clip_push
    lea rdi, [rip + g_face_ui]
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 8]
    mov r8, r12
    mov r9d, r13d
    call ui_text_c
    call gfx_clip_pop
    EPILOGUE

# FN filehist_dump(sb): print-filehist: "History of PATH, lines L1-L2", then a line a commit, "* SUBJECT", " <"
#   after the one shown; "loading" or "none" without any
FN filehist_dump
    PROLOGUE
    mov rbx, rdi
    cmp qword ptr [rip + fh_doc], 0
    jne 1f
    lea rsi, [rip + .Ld_closed]
    call sb_push_cstr
    EPILOGUE
1:  lea rsi, [rip + .Ld_of]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + fh_label + SB_ptr]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    cmp qword ptr [rip + fh_rows + VEC_len], 0
    jne 2f
    lea rsi, [rip + .Ld_loading]
    cmp dword ptr [rip + fh_state], 0
    je 11f
    lea rsi, [rip + .Ld_none]
11: mov rdi, rbx
    call sb_push_cstr
    EPILOGUE
2:  xor r12d, r12d
3:  cmp r12, [rip + fh_rows + VEC_len]
    jae 9f
    imul r13, r12, FC_SIZE
    add r13, [rip + fh_rows + VEC_ptr]
    mov rdi, rbx
    lea rsi, [rip + .Ld_star]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [r13 + FC_subject]
    call sb_push_cstr
    cmp r12d, [rip + fh_sel]
    jne 4f
    mov rdi, rbx
    lea rsi, [rip + .Ld_sel]
    call sb_push_cstr
4:  mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    inc r12
    jmp 3b
9:  EPILOGUE

.section .rodata
.Lno_repo: .asciz "No git repository"
.Lnot_in_repo: .asciz "This file is not in the repository"
.Lempty: .asciz ""
.Ltitle: .asciz "History: "
.Lline: .asciz ", line"
.Lh_version: .asciz "Version"
.Lh_date: .asciz "Date"
.Lh_author: .asciz "Author"
.Lh_message: .asciz "Commit Message"
.Lloading: .asciz "Loading..."
.Lnone_file: .asciz "No commit changed this file."
.Lnone_lines: .asciz "No commit changed these lines."
.Ld_closed: .asciz "no history tab\n"
.Ld_of: .asciz "History of "
.Ld_loading: .asciz "loading\n"
.Ld_none: .asciz "none\n"
.Ld_star: .asciz "* "
.Ld_sel: .asciz " <"
.Lm_sel: .asciz "Show History for Selection"
.Lm_file: .asciz "Show History for File"
.Llog: .asciz "log"
.Lmax: .asciz "-n200"
.Lno_color: .asciz "--no-color"
.Lno_ext: .asciz "--no-ext-diff"
.Ldate: .asciz "--date=format:%d/%m/%y, %H:%M"
.Lformat: .asciz "--format=%x01%H%x1f%h%x1f%ad%x1f%an%x1f%s%x1d"
.Lfollow: .asciz "--follow"
.Lname_only: .asciz "--name-only"
.Ldashdash: .asciz "--"
.Ldash_l: .asciz "-L"
.Lshow: .asciz "show"
.Lno_format: .asciz "--format="
.Ldash_m: .asciz "-m"
.Lfirst_parent: .asciz "--first-parent"
.p2align 3
.globl filehist_menu
filehist_menu:                  # the editor menu's Git row (menu_editor_git)
    .quad .Lm_sel, cmd_git_selection_history, .Lm_file, cmd_git_file_history, 0, 0
.data
.p2align 3
args_log:
    .quad .Llog, .Lmax, .Lno_color, .Lno_ext, .Ldate, .Lformat, 0, 0, 0, 0, 0
args_show:
    .quad .Lshow, .Lno_format, .Lno_color, .Lno_ext, .Ldash_m, .Lfirst_parent, 0, .Ldashdash, 0, 0
