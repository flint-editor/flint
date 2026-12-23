# git diff tabs side by side: a diff of git's in a tab of its own (a commit's file from the history, a
#   file's changes, two revisions) gets a toolbar with the changes tab's two layouts, Unified and Side
#   by side ([git] diff_layout, the one setting for both). Side by side, the diff is two read-only
#   documents of their own, scrolled together: each run of deleted lines on the left beside the added
#   lines that follow it on the right, the shorter side padded; context and header lines on both. The
#   sides are built again when the diff's text changes, and from the top for another diff.
.include "flint.inc"

.equ ID_DS, 0x5f2800            # + 0..1: the layouts, 2..3: the file before and after

.bss
.p2align 3
ds_doc: .quad 0                 # the diff the sides show, or 0
ds_dv: .quad 0
ds_ver: .quad 0                 # its DOC_version and DV_lines when they were built
ds_lines: .quad 0
ds_left: .quad 0                # the old and new sides
ds_right: .quad 0
ds_lsb: .zero SB_SIZE
ds_rsb: .zero SB_SIZE
ds_ldl: .zero VEC_SIZE
ds_rdl: .zero VEC_SIZE
ds_sync: .quad 0                # the sides' scroll when last made the same
ds_syncx: .quad 0
ds_lmax: .long 0                # each side's largest line number
ds_rmax: .long 0
ds_lcur: .quad 0                # diff-notes: each side's caret when last drawn, and the side it moved on last
ds_rcur: .quad 0
ds_fleft: .long 0                # 1 when it was the old side
ds_fpad: .long 0

.text

# FN diffsplit_active() -> eax 1 when the tab shown is a diff of git's (not the changes tab, the merge
#   view, a Review tab or a diff of wsdiff.s)
FN diffsplit_active
    xor eax, eax
    mov rcx, [rip + g_doc]
    test rcx, rcx
    jz 9f
    mov rdx, [rcx + DOC_diff]
    test rdx, rdx
    jz 9f
    test dword ptr [rdx + DV_flags], DVF_AGENT | DVF_HISTORY  # the Agent changes tab has the layouts too, and a
                                # file's history (filehist.s)
    jnz 1f
    test dword ptr [rdx + DV_flags], DVF_OWN | DVF_CHANGES | DVF_SIDE | DVF_MERGE
    jnz 9f
1:
    cmp qword ptr [rdx + DV_review], 0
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

# FN diffsplit_gone(dv): a diff freed: the sides no longer show it
FN diffsplit_gone
    cmp rdi, [rip + ds_dv]
    jne 9f
    mov qword ptr [rip + ds_dv], 0
    mov qword ptr [rip + ds_doc], 0
9:  ret

# FN diffsplit_shown() -> eax 1 when the diff shown is drawn side by side (print-diff-split)
FN diffsplit_shown
    xor eax, eax
    cmp dword ptr [rip + cfg_diff_layout], 0
    je 9f
    mov rcx, [rip + g_doc]
    test rcx, rcx
    jz 9f
    cmp rcx, [rip + ds_doc]
    jne 9f
    mov eax, 1
9:  ret

# FN diffsplit_side(side) -> rax the side's document (0 the old, 1 the new), or 0
FN diffsplit_side
    mov rax, [rip + ds_left]
    test edi, edi
    jz 9f
    mov rax, [rip + ds_right]
9:  ret

# FN diffsplit_owner(doc) -> rax the diff's DV a side document shows (0 when it is not a side of the diff
#   shown), edx 0 the old side, 1 the new (diffnotes.s)
FN diffsplit_owner
    xor edx, edx
    cmp rdi, [rip + ds_left]
    je 1f
    inc edx
    cmp rdi, [rip + ds_right]
    je 1f
    xor eax, eax
    ret
1:  mov rax, [rip + ds_dv]
    test rdi, rdi
    jnz 9f
    xor eax, eax
9:  ret

# FN diffsplit_touch(): both sides are laid out again (diffnotes.s: the comment box's rows came or went)
FN diffsplit_touch
    sub rsp, 8
    mov rdi, [rip + ds_left]
    test rdi, rdi
    jz 1f
    call pres_touch
1:  mov rdi, [rip + ds_right]
    test rdi, rdi
    jz 2f
    call pres_touch
2:  add rsp, 8
    ret

# FN diffsplit_focus() -> rax the side document the caret moved on last (the new side until one did), edx
#   its side (diffnotes.s: Alt+C side by side)
FN diffsplit_focus
    mov edx, 1
    mov rax, [rip + ds_right]
    cmp dword ptr [rip + ds_fleft], 0
    je 9f
    xor edx, edx
    mov rax, [rip + ds_left]
9:  ret

# FN diffsplit_draw(x, y, w, h): the toolbar, then the diff in the layout chosen
FN diffsplit_draw
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    M eax, MI_32
    add eax, [rip + g_mt + 4*MI_4]
    mov [rsp + 16], eax         # the toolbar's height
    mov ecx, eax
    call toolbar
    mov eax, [rsp + 12]
    sub eax, [rsp + 16]
    mov [rsp + 20], eax         # the diff's height
    mov eax, [rsp + 4]
    add eax, [rsp + 16]
    mov [rsp + 24], eax         # and top
    cmp dword ptr [rip + cfg_diff_layout], 0
    je 3f
    call build
    mov edi, [rsp]
    mov esi, [rsp + 24]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 20]
    call draw_split
    EPILOGUE
3:  mov rbx, [rip + g_doc]
    mov eax, [rsp + 20]
    xor edx, edx
    div dword ptr [rip + g_lh]
    mov rsi, [rbx + DOC_scrolly]
    shr rsi, 8
    lea rsi, [rsi + rax + 2]
    mov rdi, rbx
    call syntax_prepare
    mov edi, [rsp]
    mov esi, [rsp + 24]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 20]
    call editor_draw
    EPILOGUE

# toolbar(x, y, w, h): Unified and Side by side
toolbar:
    PROLOGUE 32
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
    xor ebx, ebx
1:  cmp ebx, 2
    jae 5f
    cmp ebx, [rip + cfg_diff_layout]
    jne 2f
    mov edi, r14d
    mov esi, [rsp + 16]
    mov edx, r15d
    mov ecx, r15d
    M r8d, MI_RADIUS
    COLOR r9d, T_ACTIVE
    call gfx_round_rect
2:  lea edi, [rbx + ID_DS]
    mov esi, r14d
    mov edx, [rsp + 16]
    mov ecx, r15d
    mov r8d, r15d
    mov r9d, IC_DIFF_UNIFIED
    test ebx, ebx
    jz 21f
    mov r9d, IC_DIFF_SPLIT
21: call ui_icon_btn
    mov r8d, eax
    lea edi, [rbx + ID_DS]
    mov esi, r14d
    mov edx, [rsp + 16]
    add edx, r15d
    mov ecx, r15d
    lea r9, [rip + .Lt_unified]
    test ebx, ebx
    jz 22f
    lea r9, [rip + .Lt_split]
22: call tip_note_text
    test eax, UB_CLICK
    jz 3f
    cmp ebx, [rip + cfg_diff_layout]
    je 3f
    mov [rip + cfg_diff_layout], ebx
    call config_save
    call changes_relayout       # the changes tab takes the layout too (gitchanges.s)
    mov dword ptr [rip + g_dirty], 1
3:  add r14d, r15d
    add r14d, [rip + g_mt + 4*MI_2]
    inc ebx
    jmp 1b
5:  # the file before and after this one in the same change (diffview.s diff_step_file)
    add r14d, [rip + g_mt + 4*MI_8]
    call acp_changes_is_tab     # the Agent changes tab: its own buttons (acp_changes.s)
    test eax, eax
    jz 6f
    mov edi, r14d
    mov esi, [rsp + 16]
    mov edx, r15d
    mov ecx, [rsp]
    add ecx, [rsp + 8]
    call acp_changes_tools
    jmp 9f
6:  cmp ebx, 4
    jae 9f
    call filehist_is            # a file's history is of one file (filehist.s)
    test eax, eax
    jnz 9f
    lea edi, [rbx + ID_DS]
    mov esi, r14d
    mov edx, [rsp + 16]
    mov ecx, r15d
    mov r8d, r15d
    mov r9d, IC_ARROW_UP
    cmp ebx, 2
    je 61f
    mov r9d, IC_ARROW_DN
61: call ui_icon_btn
    mov r8d, eax
    lea edi, [rbx + ID_DS]
    mov esi, r14d
    mov edx, [rsp + 16]
    add edx, r15d
    mov ecx, r15d
    lea r9, [rip + .Lt_prevf]
    cmp ebx, 2
    je 62f
    lea r9, [rip + .Lt_nextf]
62: call tip_note_text
    test eax, UB_CLICK
    jz 7f
    mov edi, -1
    cmp ebx, 2
    je 63f
    mov edi, 1
63: call diff_step_file
7:  add r14d, r15d
    add r14d, [rip + g_mt + 4*MI_2]
    inc ebx
    jmp 6b
9:  EPILOGUE

# draw_split(x, y, w, h): the old side on the left, the new on the right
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
    mov rdi, [rip + ds_left]
    mov esi, [rsp + 12]
    call prep
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 16]
    mov ecx, [rsp + 12]
    call editor_draw
    mov rdi, [rip + ds_right]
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
    mov rcx, [rip + ds_left]    # diff-notes: the side whose caret moved
    mov rax, [rcx + DOC_cur]
    cmp rax, [rip + ds_lcur]
    je 1f
    mov [rip + ds_lcur], rax
    mov dword ptr [rip + ds_fleft], 1
1:  mov rcx, [rip + ds_right]
    mov rax, [rcx + DOC_cur]
    cmp rax, [rip + ds_rcur]
    je 2f
    mov [rip + ds_rcur], rax
    mov dword ptr [rip + ds_fleft], 0
2:  call sync_scroll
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
    mov rdi, [rip + ds_left]
    mov rsi, [rip + ds_right]
    mov rax, [rdi + DOC_scrolly]
    mov rcx, [rsi + DOC_scrolly]
    cmp rax, [rip + ds_sync]
    je 1f
    mov [rsi + DOC_scrolly], rax
    mov [rip + ds_sync], rax
    mov dword ptr [rip + g_dirty], 1
    jmp 2f
1:  cmp rcx, [rip + ds_sync]
    je 2f
    mov [rdi + DOC_scrolly], rcx
    mov [rip + ds_sync], rcx
    mov dword ptr [rip + g_dirty], 1
2:  mov rax, [rdi + DOC_scrollx]
    mov rcx, [rsi + DOC_scrollx]
    cmp rax, [rip + ds_syncx]
    je 3f
    mov [rsi + DOC_scrollx], rax
    mov [rip + ds_syncx], rax
    mov dword ptr [rip + g_dirty], 1
    ret
3:  cmp rcx, [rip + ds_syncx]
    je 4f
    mov [rdi + DOC_scrollx], rcx
    mov [rip + ds_syncx], rcx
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

# set_path(side doc, diff's DV): the side's language is the diff file's
set_path:
    push rbx
    push r12
    push r13
    mov rbx, [rdi + DOC_diff]
    mov r13, rsi
    mov rdi, [rbx + DV_path]
    call mem_free
    mov qword ptr [rbx + DV_path], 0
    mov r12, [r13 + DV_path]
    test r12, r12
    jz 9f
    mov rdi, r12
    call strlen
    mov rdi, r12
    mov rsi, rax
    call mem_dup
    mov [rbx + DV_path], rax
9:  pop r13
    pop r12
    pop rbx
    ret

# build(): the sides of the diff shown, when they are not already
build:
    PROLOGUE 48
    mov rbx, [rip + g_doc]
    mov r15, [rbx + DOC_diff]
    xor eax, eax                # 1: another diff, from the top
    cmp rbx, [rip + ds_doc]
    jne 1f
    cmp r15, [rip + ds_dv]
    jne 1f
    mov rcx, [rbx + DOC_version]
    cmp rcx, [rip + ds_ver]
    jne 11f
    mov rcx, [r15 + DV_lines]
    cmp rcx, [rip + ds_lines]
    jne 11f
    cmp qword ptr [rip + ds_left], 0
    jne 99f
    jmp 11f
1:  mov eax, 1
11: mov [rsp + 40], eax
    mov [rip + ds_doc], rbx
    mov [rip + ds_dv], r15
    mov rax, [rbx + DOC_version]
    mov [rip + ds_ver], rax
    mov rax, [r15 + DV_lines]
    mov [rip + ds_lines], rax
    cmp qword ptr [rip + ds_left], 0
    jne 12f
    mov edi, DVF_SIDE | DVF_LEFT | DVF_OWN
    call side_doc
    mov [rip + ds_left], rax
    mov edi, DVF_SIDE | DVF_OWN
    call side_doc
    mov [rip + ds_right], rax
12: mov rdi, [rip + ds_left]
    mov rsi, r15
    call set_path
    mov rdi, [rip + ds_right]
    mov rsi, r15
    call set_path
    lea rdi, [rip + ds_lsb]
    call sb_clear
    lea rdi, [rip + ds_rsb]
    call sb_clear
    mov qword ptr [rip + ds_ldl + VEC_len], 0
    mov qword ptr [rip + ds_rdl + VEC_len], 0
    mov dword ptr [rip + ds_lmax], 0
    mov dword ptr [rip + ds_rmax], 0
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
    xor edi, edi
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
    cmp dword ptr [rsp + 40], 0
    je 99f
    xor eax, eax                # another diff: both sides from the top
    mov [rip + ds_sync], rax
    mov [rip + ds_syncx], rax
    mov rcx, [rip + ds_left]
    mov [rcx + DOC_scrolly], rax
    mov [rcx + DOC_scrollx], rax
    mov [rcx + DOC_cur], rax
    mov [rcx + DOC_anchor], rax
    mov rcx, [rip + ds_right]
    mov [rcx + DOC_scrolly], rax
    mov [rcx + DOC_scrollx], rax
    mov [rcx + DOC_cur], rax
    mov [rcx + DOC_anchor], rax
99: EPILOGUE

# side_emit(side, kind, unified line or -1, number): a row on one side
side_emit:
    PROLOGUE 16
    mov ebx, edi
    mov r12d, esi
    mov r13, rdx
    mov r14d, ecx
    lea r15, [rip + ds_lsb]
    lea rax, [rip + ds_ldl]
    test ebx, ebx
    jz 1f
    lea r15, [rip + ds_rsb]
    lea rax, [rip + ds_rdl]
1:  mov [rsp], rax
    cmp qword ptr [rax + VEC_len], 0
    je 2f
    mov rdi, r15
    mov esi, 10
    call sb_push_byte
2:  test r13, r13
    js 3f
    mov rdi, [rip + ds_doc]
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
    lea rcx, [rip + ds_lmax]
    test ebx, ebx
    jnz 4f
    mov [rax + DL_old], r14d
    jmp 5f
4:  mov [rax + DL_new], r14d
    lea rcx, [rip + ds_rmax]
5:  cmp r14d, [rcx]
    jbe 9f
    mov [rcx], r14d
9:  EPILOGUE

# side_finish(side): the side's rows into its document
side_finish:
    PROLOGUE
    mov rbx, [rip + ds_left]
    lea r12, [rip + ds_lsb]
    lea r13, [rip + ds_ldl]
    mov r14d, [rip + ds_lmax]
    test edi, edi
    jz 1f
    mov rbx, [rip + ds_right]
    lea r12, [rip + ds_rsb]
    lea r13, [rip + ds_rdl]
    mov r14d, [rip + ds_rmax]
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

.section .rodata
.Ltitle: .asciz "Diff"
.Lt_unified: .asciz "Unified"
.Lt_split: .asciz "Side by side"
.Lt_prevf: .asciz "Previous File"
.Lt_nextf: .asciz "Next File"
