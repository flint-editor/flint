# notebooks: the tab (nbdoc.s keeps the model). A toolbar (Run All, Interrupt, Restart, Clear
# Outputs, + Code, + Markdown; at the right what runs and the kernel button with its language's
# tile), then the cells one under the other: a code cell's execution count ([12], [*] while it
# runs) left of its source with how long its run took under it, the source drawn by the editor
# itself (editor_draw_cell), and its outputs under it (nbout.s). A cell's frame has the editor's
# ground; the selected cell's border is the accent colour (fainter in command mode; in edit mode it
# has the keyboard, so g_doc is its document) and it has a strip of buttons in its top right
# corner; a queued cell's border is dashed. Under the last cell, + Code and + Markdown. Only cells
# on screen are drawn; heights are kept per cell until its text, outputs or the width change.
.include "flint.inc"

.equ ID_NB_TB, 0x7b00           # + toolbar button
.equ ID_NB_SCROLL, 0x7b20
.equ ID_NB_TEXT, 0x7b21         # a failed notebook's Open as Text
.equ ID_NB_RUN, 0x7c00          # + visible cell: its run button (the count column)
.equ TB_RUNALL, 0
.equ TB_INTERRUPT, 1
.equ TB_RESTART, 2
.equ TB_CLEAR, 3
.equ TB_KERNEL, 4
.equ TB_ADDCODE, 5
.equ TB_ADDMD, 6
.equ TB_NBTN, 6                 # buttons at the toolbar's left (tb_table)
.equ ID_NB_STRIP, 0x7b30        # + the selected cell's strip button (SK_*)
.equ ID_NB_ADD, 0x7b40          # + 0 Code, 1 Markdown under the last cell
.equ SK_RUN, 0
.equ SK_BELOW, 1
.equ SK_SPLIT, 2
.equ SK_UP, 3
.equ SK_DOWN, 4
.equ SK_DELETE, 5
# where the buttons were drawn (print-nb-toolbar): the toolbar's by their TB_*, then these
.equ NR_CELL, 7                 # + SK_*
.equ NR_CELL_INTERRUPT, 13
.equ NR_END_CODE, 14
.equ NR_END_MD, 15
.equ NV_RECTS, 16

.bss
.p2align 3
nv_boxoff: .long 0              # px from the tab's left to a cell's frame
nv_boxw: .long 0                # the frame's width
nv_prompt: .long 0              # the count column's width
nv_pady: .long 0                # above and below a cell's lines, in its frame
nv_gap: .long 0                 # under a cell
nv_ogap: .long 0                # between a cell's frame and its outputs
nv_top: .long 0                 # above the first cell
nv_sbw: .long 0                 # the scrollbar
nv_scroll32: .long 0            # NB_scroll for ui_scrollbar
nv_slot: .long 0                # cells drawn this frame (ids of their buttons)
nv_oslot: .long 0               # outputs drawn this frame
nv_compact: .long 0             # the toolbar's buttons with an icon show only it (a narrow tab)
nv_status_on: .long 0           # the toolbar's status text had room
nv_strip_on: .long 0            # the selected cell's strip is drawn this frame
nv_sx: .long 0                  # its place and size, and how many buttons it has
nv_sy: .long 0
nv_sw: .long 0
nv_sh: .long 0
nv_sn: .long 0
nv_rects: .zero 16 * NV_RECTS   # x, y, w, h of each button drawn this frame (w 0: not drawn)
.p2align 3
nv_text: .quad 0                # a notebook that opens as text after the frame
nv_ex: .long 0                  # the keyboard cell's editor, drawn after the others
nv_ey: .long 0
nv_ew: .long 0
nv_eh: .long 0
.p2align 3
nv_edoc: .quad 0
nv_ecl: .quad 0                 # its cell
nv_strip_cl: .quad 0            # the cell the strip belongs to
nv_status: .zero SB_SIZE        # the toolbar's status text
nv_tile: .zero 8                # a language tile's two letters
tmp: .zero SB_SIZE
numbuf: .zero 32

.text

# nb_metrics(w): the cells' geometry for a tab w px wide
nb_metrics:
    M eax, MI_16
    mov ecx, [rip + g_cw]
    imul ecx, ecx, 6
    add ecx, [rip + g_mt + 4*MI_8]
    mov [rip + nv_prompt], ecx
    add eax, ecx
    mov [rip + nv_boxoff], eax
    M ecx, MI_12
    mov [rip + nv_sbw], ecx
    mov edx, edi
    sub edx, eax
    sub edx, ecx
    sub edx, [rip + g_mt + 4*MI_16]
    cmp edx, [rip + g_mt + 4*MI_40]
    jge 1f
    M edx, MI_40
1:  mov [rip + nv_boxw], edx
    M eax, MI_6
    mov [rip + nv_pady], eax
    M eax, MI_12
    mov [rip + nv_gap], eax
    M eax, MI_4
    mov [rip + nv_ogap], eax
    M eax, MI_12
    mov [rip + nv_top], eax
    ret

# cell_box_h(cl) -> eax px of the cell's frame: its lines (or its rendered Markdown, nbmd.s) and
#   the padding
cell_box_h:
    push rbx
    mov rbx, rdi
    call nb_cell_rendered
    test eax, eax
    jz 1f
    mov rdi, [rbx + NBC_md]
    call nv_md_w
    mov esi, eax
    call md_layout
    jmp 2f
1:  mov rax, [rbx + NBC_doc]
    mov rax, [rax + DOC_nlines]
    imul eax, [rip + g_lh]
2:  add eax, [rip + nv_pady]
    add eax, [rip + nv_pady]
    pop rbx
    ret

# nv_md_w() -> eax px a rendered Markdown cell's text is wide (rdi kept)
nv_md_w:
    mov eax, [rip + nv_boxw]
    sub eax, [rip + g_mt + 4*MI_12]
    sub eax, [rip + g_mt + 4*MI_12]
    cmp eax, 1
    jge 1f
    mov eax, 1
1:  ret

# nb_cell_height(cl) -> rax px the cell takes, the gap under it included (kept in NBC_h)
FN nb_cell_height
    PROLOGUE
    mov rbx, rdi
    # what the height depends on
    mov rax, [rbx + NBC_doc]
    mov rax, [rax + DOC_version]
    imul rax, rax, 1000003
    mov rcx, [rbx + NBC_outrev]
    shl rcx, 40
    xor rax, rcx
    mov ecx, [rip + nv_boxw]
    xor rax, rcx
    mov ecx, [rip + g_lh]
    shl rcx, 24
    xor rax, rcx
    mov ecx, [rbx + NBC_collapsed]
    shl rcx, 62
    xor rax, rcx
    mov ecx, [rbx + NBC_edit]   # a markup cell shows its source in edit mode, else rendered
    shl rcx, 61
    xor rax, rcx
    mov ecx, [rbx + NBC_kind]   # and code or markup (m, y)
    shl rcx, 59
    xor rax, rcx
    mov ecx, [rip + g_face_gen]
    shl rcx, 48
    xor rax, rcx
    mov ecx, [rip + g_cw]
    shl rcx, 32
    xor rax, rcx
    mov r12, rax
    cmp rax, [rbx + NBC_hkey]
    jne 1f
    cmp qword ptr [rbx + NBC_h], 0
    jne 8f
1:  mov rdi, rbx
    call cell_box_h
    mov r13d, eax
    cmp qword ptr [rbx + NBC_outs + VEC_len], 0
    je 4f
    add r13d, [rip + nv_ogap]
    cmp dword ptr [rbx + NBC_collapsed], 0
    je 2f
    add r13d, [rip + g_lh]
    add r13d, [rip + g_mt + 4*MI_8]
    jmp 4f
2:  xor r14d, r14d
3:  cmp r14, [rbx + NBC_outs + VEC_len]
    jae 4f
    mov rax, [rbx + NBC_outs + VEC_ptr]
    mov rdi, [rax + r14*8]
    inc r14
    mov esi, [rip + nv_boxw]
    call nb_ou_height
    add r13d, eax
    jmp 3b
4:  add r13d, [rip + nv_gap]
    mov [rbx + NBC_h], r13
    mov [rbx + NBC_hkey], r12
8:  mov rax, [rbx + NBC_h]
    EPILOGUE

# nb_cell_top(nb, i) -> rax px from the top of the cells to cell i's top
FN nb_cell_top
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    call nb_mark_edit
    mov r13d, [rip + nv_top]
    xor r14d, r14d
1:  cmp r14, r12
    jae 9f
    cmp r14, [rbx + NB_cells + VEC_len]
    jae 9f
    mov rax, [rbx + NB_cells + VEC_ptr]
    mov rdi, [rax + r14*8]
    inc r14
    call nb_cell_height
    add r13, rax
    jmp 1b
9:  mov rax, r13
    EPILOGUE

# ---------------- drawing ----------------

# nb_draw(x, y, w, h): the active notebook tab
FN nb_draw
    PROLOGUE 96
    mov [rsp], edi              # x
    mov [rsp + 4], esi          # y
    mov [rsp + 8], edx          # w
    mov [rsp + 12], ecx         # h
    call nb_active
    mov rbx, rax
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    COLOR r8d, T_BG
    call gfx_fill
    test rbx, rbx
    jz .Lnd_ret
    mov rdi, rbx
    call nb_sync_dirty
    mov rdi, rbx                # which markup cell shows its source (nbmd.s)
    call nb_mark_edit
    # the toolbar
    M eax, MI_40
    mov [rsp + 16], eax         # its height
    mov rdi, rbx
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 8]
    mov r8d, eax
    call nb_toolbar
    mov eax, [rsp + 4]
    add eax, [rsp + 16]
    mov [rsp + 20], eax         # cells' top
    mov eax, [rsp + 12]
    sub eax, [rsp + 16]
    mov [rsp + 24], eax         # their height
    # the file changed on disk while the notebook had changes
    mov rax, [rbx + NB_host]
    test dword ptr [rax + DOC_flags], DF_DISK_CHANGED
    jz 1f
    M r12d, MI_28
    mov edi, [rsp]
    mov esi, [rsp + 20]
    mov edx, [rsp + 8]
    mov ecx, r12d
    COLOR r8d, T_PANEL
    call gfx_fill
    lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rsp + 20]
    mov ecx, r12d
    lea r8, [rip + .Ldisk]
    COLOR r9d, T_WARNING
    call ui_text_c
    add [rsp + 20], r12d
    sub [rsp + 24], r12d
1:  cmp dword ptr [rsp + 24], 0
    jle .Lnd_ret
    cmp dword ptr [rbx + NB_state], NBS_READY
    je 2f
    mov rdi, rbx
    mov esi, [rsp]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 24]
    call nb_draw_state
    jmp .Lnd_ret
2:  mov edi, [rsp + 8]
    call nb_metrics
    # every cell's height (kept), and all of them
    xor r12d, r12d
    mov r13d, [rip + nv_top]
3:  cmp r12, [rbx + NB_cells + VEC_len]
    jae 4f
    mov rax, [rbx + NB_cells + VEC_ptr]
    mov rdi, [rax + r12*8]
    inc r12
    call nb_cell_height
    add r13, rax
    jmp 3b
4:  add r13d, [rip + g_mt + 4*MI_48]
    mov [rbx + NB_total], r13
    # the wheel over the cells
    mov edi, [rsp]
    mov esi, [rsp + 20]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 24]
    call ui_in
    test eax, eax
    jz 5f
    call wheel_xy
    movsxd rdx, edx
    test rdx, rdx
    jz 5f
    add [rbx + NB_scroll], rdx
    mov dword ptr [rip + g_dirty], 1
5:  mov rdi, rbx
    mov esi, [rsp + 24]
    call nb_reveal
    # in range
    mov rax, [rbx + NB_total]
    movsxd rcx, dword ptr [rsp + 24]
    sub rax, rcx
    jns 51f
    xor eax, eax
51: cmp [rbx + NB_scroll], rax
    jle 52f
    mov [rbx + NB_scroll], rax
52: cmp qword ptr [rbx + NB_scroll], 0
    jge 53f
    mov qword ptr [rbx + NB_scroll], 0
53: mov eax, [rsp + 20]
    mov [rbx + NB_vy], eax
    mov eax, [rsp + 24]
    mov [rbx + NB_vh], eax
    # a press picks the cell under it first: in its text, edit mode with the keyboard there
    mov rdi, rbx
    mov esi, [rsp]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 24]
    call nb_press
    # the cells on screen
    mov edi, [rsp]
    mov esi, [rsp + 20]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 24]
    call gfx_clip_push
    mov dword ptr [rip + nv_slot], 0
    mov dword ptr [rip + nv_oslot], 0
    mov dword ptr [rip + nv_strip_on], 0
    call nb_md_frame
    mov qword ptr [rip + nv_edoc], 0
    movsxd r14, dword ptr [rsp + 20]
    mov eax, [rip + nv_top]
    add r14, rax
    sub r14, [rbx + NB_scroll]  # y of the cell
    movsxd r15, dword ptr [rsp + 20]
    movsxd rax, dword ptr [rsp + 24]
    add r15, rax                # the view's bottom
    xor r12d, r12d
6:  cmp r12, [rbx + NB_cells + VEC_len]
    jae 7f
    cmp r14, r15
    jge 7f
    mov rax, [rbx + NB_cells + VEC_ptr]
    mov r13, [rax + r12*8]
    mov rdi, r13
    call nb_cell_height
    mov [rsp + 32], rax
    mov dword ptr [r13 + NBC_y], -1
    movsxd rcx, dword ptr [rsp + 20]
    lea rdx, [r14 + rax]
    cmp rdx, rcx
    jle 61f                     # above the view
    mov [r13 + NBC_y], r14d
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r12
    mov ecx, [rsp]
    mov r8d, r14d
    call nb_draw_cell
61: add r14, [rsp + 32]
    inc r12
    jmp 6b
7:  xor eax, eax                # the last cell's end is in view: the buttons under it
    cmp r12, [rbx + NB_cells + VEC_len]
    setae al
    mov [rsp + 40], eax
    mov [rsp + 44], r14d
70: # cells below the view are not on screen
    cmp r12, [rbx + NB_cells + VEC_len]
    jae 71f
    mov rax, [rbx + NB_cells + VEC_ptr]
    mov rax, [rax + r12*8]
    mov dword ptr [rax + NBC_y], -1
    inc r12
    jmp 70b
71: # the cell with the keyboard last: the completion list and the caret follow the last editor drawn
    mov rdi, [rip + nv_edoc]
    test rdi, rdi
    jz 72f
    call nv_strip_hole          # its strip's buttons take the pointer themselves
    mov [rsp + 48], eax
    mov rdi, [rip + nv_edoc]
    mov esi, [rip + nv_ex]
    mov edx, [rip + nv_ey]
    mov ecx, [rip + nv_ew]
    mov r8d, [rip + nv_eh]
    mov r9d, 1
    call editor_draw_cell
    cmp dword ptr [rsp + 48], 0
    je 711f
    mov dword ptr [rip + g_hole2 + 12], 0
711: mov rax, [rip + nv_ecl]
    mov ecx, [rip + g_ed_tx]
    mov [rax + NBC_tx], ecx
72: mov rdi, rbx                # the selected cell's strip, over its text
    call nb_draw_strip
    cmp dword ptr [rsp + 40], 0
    je 73f
    mov rdi, rbx
    mov esi, [rsp]
    mov edx, [rsp + 44]
    call nb_draw_adders
73: call gfx_clip_pop
    # the scrollbar
    mov rax, [rbx + NB_scroll]
    mov ecx, 0x7fffffff
    cmp rax, rcx
    cmova rax, rcx
    mov [rip + nv_scroll32], eax
    mov eax, [rsp + 24]
    push rax
    mov rax, [rbx + NB_total]
    mov ecx, 0x7fffffff
    cmp rax, rcx
    cmova rax, rcx
    push rax
    mov edi, ID_NB_SCROLL
    mov esi, [rsp + 16]
    add esi, [rsp + 16 + 8]
    sub esi, [rip + nv_sbw]
    mov edx, [rsp + 16 + 20]
    mov ecx, [rip + nv_sbw]
    mov r8d, [rsp + 16 + 24]
    lea r9, [rip + nv_scroll32]
    call ui_scrollbar
    add rsp, 16
    cmp dword ptr [rip + g_active], ID_NB_SCROLL
    jne .Lnd_after
    movsxd rax, dword ptr [rip + nv_scroll32]
    mov [rbx + NB_scroll], rax
.Lnd_after:
    # what a click asked for that changes the tabs: after the frame's drawing
    mov rdi, [rip + g_nb_more_ou]
    test rdi, rdi
    jz 8f
    mov qword ptr [rip + g_nb_more_ou], 0
    call nb_output_tab
8:  call nb_md_link_after       # a link clicked: last, it may close the notebook (nbmd.s)
.Lnd_ret:
    mov rdi, [rip + nv_text]
    test rdi, rdi
    jz 9f
    mov qword ptr [rip + nv_text], 0
    call nb_open_as_text
9:  EPILOGUE

# nb_reveal(nb, view h): the selected cell into view after it changed, and the cursor's line while
#   it is edited
nb_reveal:
    PROLOGUE 16
    mov rbx, rdi
    movsxd r12, esi
    cmp dword ptr [rbx + NB_reveal], 0
    je 2f
    mov dword ptr [rbx + NB_reveal], 0
    mov rdi, rbx
    mov rsi, [rbx + NB_sel]
    call nb_cell_top
    mov r13, rax                # top
    mov rdi, rbx
    call nb_sel_cell
    test rax, rax
    jz 2f
    mov rdi, rax
    call nb_cell_height
    lea r14, [r13 + rax]        # bottom
    mov eax, [rip + nv_top]
    mov rcx, r13
    sub rcx, rax
    cmp rcx, [rbx + NB_scroll]
    jge 1f
    mov [rbx + NB_scroll], rcx
    jmp 2f
1:  mov rax, r14
    sub rax, r12
    cmp rax, [rbx + NB_scroll]
    jle 2f
    cmp rax, rcx                # a cell taller than the view shows its top
    cmovg rax, rcx
    mov [rbx + NB_scroll], rax
2:  # the line with the cursor
    cmp dword ptr [rbx + NB_editing], 0
    je 9f
    mov rdi, rbx
    call nb_sel_cell
    test rax, rax
    jz 9f
    mov r13, [rax + NBC_doc]
    test dword ptr [r13 + DOC_flags], DF_REVEAL
    jnz 3f
    cmp dword ptr [rip + g_reveal], 0
    je 9f
3:  mov rdi, rbx
    mov rsi, [rbx + NB_sel]
    call nb_cell_top
    mov r14, rax
    mov rdi, r13
    mov rsi, [r13 + DOC_cur]
    call doc_line_of
    movsxd rcx, dword ptr [rip + g_lh]
    imul rax, rcx
    add r14, rax
    mov eax, [rip + nv_pady]
    add r14, rax                # the line's top
    mov rax, r14
    sub rax, rcx
    cmp rax, [rbx + NB_scroll]
    jge 4f
    mov [rbx + NB_scroll], rax
    jmp 9f
4:  lea rax, [r14 + rcx*2]
    sub rax, r12
    cmp rax, [rbx + NB_scroll]
    jle 9f
    mov [rbx + NB_scroll], rax
9:  EPILOGUE

# nb_press(nb, x, y, w, h): a left press over the cells selects the cell under it; one in a cell's
#   text gives it the keyboard (edit mode), which its editor then places
nb_press:
    PROLOGUE 32
    mov rbx, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    mov [rsp + 12], r8d
    test dword ptr [rip + g_pressed], (1 << BTN_LEFT) | (1 << BTN_RIGHT)
    jz 9f
    mov edi, esi
    mov esi, edx
    mov edx, ecx
    sub edx, [rip + nv_sbw]
    mov ecx, r8d
    call ui_in
    test eax, eax
    jz 9f
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
    # the cell under the pointer
    movsxd r14, dword ptr [rsp + 4]
    mov eax, [rip + nv_top]
    add r14, rax
    sub r14, [rbx + NB_scroll]
    movsxd r15, dword ptr [rip + g_my]
    xor r12d, r12d
1:  cmp r12, [rbx + NB_cells + VEC_len]
    jae 9f
    mov rax, [rbx + NB_cells + VEC_ptr]
    mov r13, [rax + r12*8]
    mov rdi, r13
    call nb_cell_height
    lea rcx, [r14 + rax]
    cmp r15, rcx
    jl 2f
    mov r14, rcx
    inc r12
    jmp 1b
2:  # the selected cell's strip takes its presses itself
    cmp r12, [rbx + NB_sel]
    jne 20f
    mov rdi, rbx
    mov rsi, r13
    mov edx, [rsp]
    add edx, [rip + nv_boxoff]
    mov ecx, r14d
    call nb_strip_rect
    test eax, eax
    jz 20f
    mov edi, [rip + nv_sx]
    mov esi, [rip + nv_sy]
    mov edx, [rip + nv_sw]
    mov ecx, [rip + nv_sh]
    call ui_in
    test eax, eax
    jnz 9f
20: # in its frame's text?
    xor ecx, ecx
    mov eax, [rsp]
    add eax, [rip + nv_boxoff]
    cmp [rip + g_mx], eax
    jl 3f
    add eax, [rip + nv_boxw]
    cmp [rip + g_mx], eax
    jge 3f
    mov rdi, r13
    call cell_box_h
    add rax, r14
    xor ecx, ecx
    cmp r15, rax
    jge 3f
    mov rdi, r13                # rendered Markdown: a click selects the cell, a double click edits
    call nb_cell_rendered
    mov ecx, 1
    test eax, eax
    jz 3f
    xor ecx, ecx
    cmp dword ptr [rip + g_clicks], 2
    jb 3f
    mov ecx, 1
3:  test dword ptr [rip + g_pressed], 1 << BTN_RIGHT
    jz 31f
    test ecx, ecx
    jz 31f
    cmp r12, [rbx + NB_sel]     # a right press in the edited cell's text is its editor's menu
    jne 31f
    cmp dword ptr [rbx + NB_editing], 0
    jne 9f
31: mov rdi, rbx
    mov rsi, r12
    mov edx, ecx
    call nb_select_mode
9:  EPILOGUE

# nb_draw_state(nb, x, y, w, h): a notebook that is not open yet, or could not be
nb_draw_state:
    PROLOGUE 32
    mov rbx, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    mov [rsp + 12], r8d
    lea rdi, [rip + tmp]
    call sb_clear
    cmp dword ptr [rbx + NB_state], NBS_FAILED
    je 2f
    lea rdi, [rip + tmp]
    lea rsi, [rip + .Lopening]
    call sb_push_cstr
    mov rax, [rbx + NB_host]
    lea rdi, [rip + tmp]
    mov rsi, [rax + DOC_name]
    call sb_push_cstr
    lea rdi, [rip + tmp]
    lea rsi, [rip + .Lellipsis]
    call sb_push_cstr
    mov r12d, [rsp + 12]
    shr r12d, 1
    sub r12d, [rip + g_mt + 4*MI_20]
    add r12d, [rsp + 4]
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, [rsp + 16]
    mov edx, r12d
    mov ecx, [rsp + 16 + 8]
    M r8d, MI_40
    mov r9, [rip + tmp + SB_ptr]
    call ui_text_center
    add rsp, 16
    EPILOGUE
2:  # why, and a way to the file as text
    lea rdi, [rip + tmp]
    lea rsi, [rbx + NB_err]
    mov rsi, [rsi + SB_ptr]
    test rsi, rsi
    jnz 21f
    lea rsi, [rip + .Lcannot]
21: call sb_push_cstr
    mov eax, [rsp + 12]
    shr eax, 1
    sub eax, [rip + g_mt + 4*MI_40]
    add eax, [rsp + 4]
    mov [rsp + 16], eax
    COLOR eax, T_ERROR
    push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, [rsp + 16]
    mov edx, [rsp + 16 + 16]
    mov ecx, [rsp + 16 + 8]
    M r8d, MI_32
    mov r9, [rip + tmp + SB_ptr]
    call ui_text_center
    add rsp, 16
    # the button
    lea rdi, [rip + g_face_ui]
    lea rsi, [rip + .Lopen_text]
    mov rdx, 12
    call text_width
    add eax, [rip + g_mt + 4*MI_24]
    mov r12d, eax               # its width
    mov esi, [rsp + 8]
    sub esi, r12d
    shr esi, 1
    add esi, [rsp]
    mov r13d, esi
    mov edx, [rsp + 16]
    add edx, [rip + g_mt + 4*MI_40]
    mov r14d, edx
    mov edi, ID_NB_TEXT
    mov ecx, r12d
    M r8d, MI_32
    call ui_btn
    mov r15d, eax
    test eax, UB_CLICK
    jz 3f
    mov [rip + nv_text], rbx
3:  mov edi, r13d
    mov esi, r14d
    mov edx, r12d
    M ecx, MI_32
    M r8d, MI_RADIUS
    COLOR r9d, T_PANEL
    test r15d, UB_HOVER
    jz 4f
    COLOR r9d, T_HOVER
4:  call gfx_round_rect
    COLOR eax, T_FG
    push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, r13d
    mov edx, r14d
    mov ecx, r12d
    M r8d, MI_32
    lea r9, [rip + .Lopen_text]
    call ui_text_center
    add rsp, 16
    EPILOGUE

# nb_toolbar(nb, x, y, w, h): Run All, Interrupt, Restart, Clear Outputs, + Code, + Markdown; at the
#   right what runs ("Running cell 3 · 2 queued") and the kernel button: its state's dot, its
#   language's tile, its label and a chevron. A tab too narrow for all of it loses the status text
#   first, then the labels of the buttons that have an icon, then part of the kernel's label
nb_toolbar:
    PROLOGUE 64
    mov rbx, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    mov [rsp + 12], r8d
    mov edi, esi
    mov esi, edx
    mov edx, ecx
    mov ecx, r8d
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
    lea rdi, [rip + nv_rects]
    xor esi, esi
    mov edx, 16 * NV_RECTS
    call memset
    mov dword ptr [rip + nv_status_on], 0
    mov dword ptr [rip + nv_compact], 0
    cmp dword ptr [rbx + NB_state], NBS_READY
    jne 9f
    # what runs
    mov rdi, rbx
    lea rsi, [rip + nv_status]
    call nb_status_text
    mov dword ptr [rsp + 20], 0
    cmp qword ptr [rip + nv_status + SB_len], 0
    je 1f
    lea rdi, [rip + g_face_small]
    mov rsi, [rip + nv_status + SB_ptr]
    mov rdx, [rip + nv_status + SB_len]
    call text_width
    mov [rsp + 20], eax         # its width
1:  # the kernel's label
    lea rdi, [rip + tmp]
    call sb_clear
    lea rsi, [rbx + NB_kernel]
    cmp qword ptr [rsi + SB_len], 0
    je 21f
    mov rsi, [rsi + SB_ptr]
    jmp 22f
21: lea rsi, [rip + .Lno_kernel]
    push rsi
    push rsi
    mov rdi, [rbx + NB_ext]
    mov esi, EXT_pv_nbkernel
    call ext_pv
    pop rsi
    pop rsi
    test rax, rax
    jz 22f
    cmp byte ptr [rax], 'n'
    jne 22f
    lea rsi, [rip + .Lviewer]
22: lea rdi, [rip + tmp]
    call sb_push_cstr
    lea rdi, [rip + g_face_small]
    mov rsi, [rip + tmp + SB_ptr]
    mov rdx, [rip + tmp + SB_len]
    call text_width
    mov [rsp + 40], eax         # the label's width
    mov rdi, rbx
    call nb_tile
    mov [rsp + 48], rax         # the tile's letters, 0 none
    mov [rsp + 44], edx         # and its colour
    # the button: 10, the dot 8, 6, (the tile 20, 6,) the label, 6, the chevron 10, 8
    mov eax, [rsp + 40]
    add eax, [rip + g_mt + 4*MI_48]
    cmp qword ptr [rsp + 48], 0
    je 23f
    add eax, [rip + g_mt + 4*MI_20]
    add eax, [rip + g_mt + 4*MI_6]
23: mov [rsp + 24], eax         # its width
    # what has room
    call tb_left_w
    mov [rsp + 28], eax         # the buttons at the left
    mov ecx, [rsp + 8]
    sub ecx, [rip + g_mt + 4*MI_16]
    mov [rsp + 32], ecx         # the room there is
    add eax, [rsp + 24]
    add eax, [rip + g_mt + 4*MI_12]
    cmp eax, ecx
    jg 24f
    cmp dword ptr [rsp + 20], 0
    je 3f
    add eax, [rsp + 20]
    add eax, [rip + g_mt + 4*MI_16]
    cmp eax, ecx
    jg 3f
    mov dword ptr [rip + nv_status_on], 1
    jmp 3f
24: mov dword ptr [rip + nv_compact], 1
    call tb_left_w
    mov [rsp + 28], eax
    mov eax, [rsp + 32]         # the kernel button takes what is left
    sub eax, [rsp + 28]
    sub eax, [rip + g_mt + 4*MI_12]
    cmp eax, [rsp + 24]
    jge 3f
    M ecx, MI_48
    cmp qword ptr [rsp + 48], 0
    je 25f
    add ecx, [rip + g_mt + 4*MI_24]
25: cmp eax, ecx
    cmovl eax, ecx
    mov [rsp + 24], eax
3:  # the buttons at the left, a line before + Code; never under the kernel button
    mov edx, [rsp + 8]
    sub edx, [rsp + 24]
    sub edx, [rip + g_mt + 4*MI_12]
    jns 31f
    xor edx, edx
31: mov edi, [rsp]
    mov esi, [rsp + 4]
    mov ecx, [rsp + 12]
    call gfx_clip_push
    mov r12d, [rsp]
    add r12d, [rip + g_mt + 4*MI_8]
    xor r13d, r13d
4:  cmp r13d, TB_NBTN
    jae 5f
    cmp r13d, 4
    jne 41f
    add r12d, [rip + g_mt + 4*MI_4]
    M ecx, MI_16
    mov esi, [rsp + 12]
    sub esi, ecx
    shr esi, 1
    add esi, [rsp + 4]
    mov edi, r12d
    M edx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    add r12d, [rip + g_mt + 4*MI_1]
    add r12d, [rip + g_mt + 4*MI_6]
41: mov eax, r13d
    shl eax, 5
    lea rdi, [rip + tb_table]
    add rdi, rax
    mov [rsp + 56], rdi
    mov esi, r12d
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    call tb_button
    add r12d, edx
    test eax, UB_CLICK
    jz 42f
    mov rax, [rsp + 56]
    mov esi, [rax + 12]
    mov rdi, rbx
    call nb_toolbar_click
42: inc r13d
    jmp 4b
5:  call gfx_clip_pop
    # the kernel button
    mov r14d, [rsp + 24]
    mov r12d, [rsp]
    add r12d, [rsp + 8]
    sub r12d, r14d
    sub r12d, [rip + g_mt + 4*MI_8]
    M eax, MI_28
    mov r15d, [rsp + 12]
    sub r15d, eax
    shr r15d, 1
    add r15d, [rsp + 4]         # its y
    mov edi, ID_NB_TB + TB_KERNEL
    mov esi, r12d
    mov edx, r15d
    mov ecx, r14d
    M r8d, MI_28
    call ui_btn
    mov [rsp + 16], eax
    mov edi, TB_KERNEL
    mov esi, r12d
    mov edx, r15d
    mov ecx, r14d
    M r8d, MI_28
    call nv_rect_note
    test dword ptr [rsp + 16], UB_HOVER
    jz 51f
    mov edi, CUR_POINTER
    call ui_set_cursor
    mov edi, r12d               # as the toolbar's other buttons: no box, a ground under the pointer
    mov esi, r15d
    mov edx, r14d
    M ecx, MI_28
    M r8d, MI_RADIUS
    COLOR r9d, T_HOVER
    call gfx_round_rect
51:
    test dword ptr [rsp + 16], UB_CLICK
    jz 52f
    mov rdi, rbx
    mov esi, TB_KERNEL
    call nb_toolbar_click
52: mov edi, r12d
    mov esi, r15d
    mov edx, r14d
    M ecx, MI_28
    call gfx_clip_push
    # the dot
    mov eax, [rbx + NB_kstate]
    COLOR r9d, T_MUTED
    cmp eax, NBK_IDLE
    jne 53f
    COLOR r9d, T_GIT_ADD
53: cmp eax, NBK_BUSY
    jne 54f
    COLOR r9d, T_WARNING
54: cmp eax, NBK_DEAD
    jne 55f
    COLOR r9d, T_ERROR
55: M eax, MI_8
    mov edi, r12d
    add edi, [rip + g_mt + 4*MI_10]
    M ecx, MI_28
    sub ecx, eax
    shr ecx, 1
    lea esi, [r15 + rcx]
    mov edx, eax
    mov ecx, eax
    mov r8d, eax
    shr r8d, 1
    call gfx_round_rect
    mov r13d, r12d
    add r13d, [rip + g_mt + 4*MI_24]    # past the dot
    # the language's tile
    cmp qword ptr [rsp + 48], 0
    je 6f
    mov edi, r13d
    mov esi, r15d
    mov rdx, [rsp + 48]
    mov ecx, [rsp + 44]
    call nv_tile_draw
    add r13d, [rip + g_mt + 4*MI_20]
    add r13d, [rip + g_mt + 4*MI_6]
6:  # the label, up to the chevron
    mov eax, r12d
    add eax, r14d
    sub eax, [rip + g_mt + 4*MI_8]
    sub eax, [rip + g_mt + 4*MI_10]
    mov [rsp + 36], eax         # the chevron's x
    sub eax, [rip + g_mt + 4*MI_4]
    sub eax, r13d
    jle 61f
    push rax                    # the room it has: a longer label is cut with an ellipsis
    push rax
    M edx, MI_28
    sub edx, [rip + g_face_small + FACE_ascent]
    sub edx, [rip + g_face_small + FACE_descent]
    sar edx, 1
    add edx, [rip + g_face_small + FACE_ascent]
    add edx, r15d
    lea rdi, [rip + g_face_small]
    mov esi, r13d
    mov rcx, [rip + tmp + SB_ptr]
    mov r8, [rip + tmp + SB_len]
    COLOR r9d, T_FG
    call text_draw_fit
    add rsp, 16
61: M ecx, MI_10
    M eax, MI_28
    sub eax, ecx
    shr eax, 1
    lea edx, [r15 + rax]
    mov edi, IC_CHEV_D
    mov esi, [rsp + 36]
    COLOR r8d, T_MUTED
    call icon_draw
    call gfx_clip_pop
    # what runs, left of it
    cmp dword ptr [rip + nv_status_on], 0
    je 9f
    lea rdi, [rip + g_face_small]
    mov esi, r12d
    sub esi, [rip + g_mt + 4*MI_16]
    sub esi, [rsp + 20]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8, [rip + nv_status + SB_ptr]
    COLOR r9d, T_MUTED
    call ui_text_c
9:  EPILOGUE

# nv_tile_draw(x, y, letters cstr, argb): a language's tile, a rounded square with two white bold
#   letters, in the middle of a row MI_28 tall at y
nv_tile_draw:
    PROLOGUE 16
    mov r12d, edi
    mov r13d, esi
    mov r14, rdx
    mov r15d, ecx
    M eax, MI_28
    sub eax, [rip + g_mt + 4*MI_16]
    shr eax, 1
    add r13d, eax
    mov edi, r12d
    mov esi, r13d
    M edx, MI_20
    M ecx, MI_16
    M r8d, MI_3
    mov r9d, r15d
    call gfx_round_rect
    lea rdi, [rip + g_face_small]
    call face_bold
    test rax, rax
    jnz 1f
    lea rax, [rip + g_face_small]
1:  mov rdi, rax
    mov eax, 0xffffffff
    push rax
    push rax
    mov esi, r12d
    mov edx, r13d
    M ecx, MI_20
    M r8d, MI_16
    mov r9, r14
    call ui_text_center
    add rsp, 16
    EPILOGUE

# nb_tile(nb) -> rax the two letters of the language of its code cells (a cstr), edx the tile's
#   colour; rax 0 when they name none
nb_tile:
    PROLOGUE
    call nb_default_lang
    test rax, rax
    jz 8f
    mov rbx, rax
    mov rdi, rax
    call strlen
    mov r12, rax
    test r12, r12
    jz 8f
    lea r13, [rip + tile_table]
1:  mov rdx, [r13]
    test rdx, rdx
    jz 3f
    mov rdi, rdx
    call strlen
    mov rcx, rax
    mov rdx, [r13]
    mov rdi, rbx
    mov rsi, r12
    call str_ieq
    test eax, eax
    jnz 2f
    add r13, 24
    jmp 1b
2:  mov rax, [r13 + 8]
    mov edx, [r13 + 16]
    EPILOGUE
3:  # another language: its first two letters on the muted colour
    lea rdi, [rip + nv_tile]
    movzx eax, byte ptr [rbx]
    lea ecx, [rax - 'a']
    cmp ecx, 25
    ja 31f
    sub eax, 32
31: mov [rdi], al
    mov byte ptr [rdi + 1], 0
    cmp r12, 2
    jb 33f
    movzx eax, byte ptr [rbx + 1]
    cmp eax, 0x80               # letters of one byte only
    jae 33f
    lea ecx, [rax - 'A']
    cmp ecx, 25
    ja 32f
    add eax, 32
32: mov [rdi + 1], al
    mov byte ptr [rdi + 2], 0
33: lea rax, [rip + nv_tile]
    COLOR edx, T_MUTED
    EPILOGUE
8:  xor eax, eax
    xor edx, edx
    EPILOGUE

# nb_status_text(nb, sb): "Running cell N", " · M queued" after it while cells wait, "M queued" when
#   none runs yet, nothing when the notebook is idle
nb_status_text:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, r12
    call sb_clear
    mov rdi, rbx
    call nb_running
    mov r13, rax
    mov r14, rdx
    test r13, r13
    js 1f
    mov rdi, r12
    lea rsi, [rip + .Lst_running]
    call sb_push_cstr
    mov rdi, r12
    lea rsi, [r13 + 1]
    call sb_push_u64
    test r14, r14
    jz 9f
    mov rdi, r12
    lea rsi, [rip + .Lst_dot]
    call sb_push_cstr
    jmp 2f
1:  test r14, r14
    jz 9f
2:  mov rdi, r12
    mov rsi, r14
    call sb_push_u64
    mov rdi, r12
    lea rsi, [rip + .Lst_queued]
    call sb_push_cstr
9:  EPILOGUE

# nv_rect_note(button, x, y, w, h): where a button was drawn this frame (print-nb-toolbar)
nv_rect_note:
    lea rax, [rip + nv_rects]
    shl edi, 4
    add rax, rdi
    mov [rax], esi
    mov [rax + 4], edx
    mov [rax + 8], ecx
    mov [rax + 12], r8d
    ret

# tb_left_w() -> eax px the toolbar's buttons at the left take, the line before + Code included
tb_left_w:
    PROLOGUE
    xor r12d, r12d
    xor r13d, r13d
1:  cmp r13d, TB_NBTN
    jae 2f
    mov eax, r13d
    shl eax, 5
    lea rdi, [rip + tb_table]
    add rdi, rax
    call tb_w
    add r12d, eax
    add r12d, [rip + g_mt + 4*MI_2]
    inc r13d
    jmp 1b
2:  add r12d, [rip + g_mt + 4*MI_4]
    add r12d, [rip + g_mt + 4*MI_1]
    add r12d, [rip + g_mt + 4*MI_6]
    mov eax, r12d
    EPILOGUE

# tb_w(entry) -> eax px a toolbar button is wide: its icon, then its label; the icon alone in a
#   narrow tab (nv_compact)
tb_w:
    push rbx
    mov rbx, rdi
    cmp dword ptr [rbx + 8], 0
    je 1f
    cmp dword ptr [rip + nv_compact], 0
    je 1f
    M eax, MI_28
    pop rbx
    ret
1:  mov rdi, [rbx]
    call strlen
    mov rdx, rax
    lea rdi, [rip + g_face_small]
    mov rsi, [rbx]
    call text_width
    add eax, [rip + g_mt + 4*MI_16]
    cmp dword ptr [rbx + 8], 0
    je 2f
    add eax, [rip + g_mt + 4*MI_12]
    add eax, [rip + g_mt + 4*MI_6]
2:  pop rbx
    ret

# tb_button(entry, x, y, bar h) -> eax UB bits, edx the width it took: a toolbar button; entry: its
#   label, icon (TI_*, 0 none), TB_* and tooltip
tb_button:
    PROLOGUE 32
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov [rsp + 4], ecx
    call tb_w
    mov r15d, eax               # width
    M eax, MI_28
    mov r14d, [rsp + 4]
    sub r14d, eax
    shr r14d, 1
    add r14d, r13d              # y
    mov edi, [rbx + 12]
    add edi, ID_NB_TB
    mov esi, r12d
    mov edx, r14d
    mov ecx, r15d
    M r8d, MI_28
    call ui_btn
    mov [rsp + 8], eax
    mov edi, [rbx + 12]
    mov esi, r12d
    mov edx, r14d
    mov ecx, r15d
    M r8d, MI_28
    call nv_rect_note
    test dword ptr [rsp + 8], UB_HOVER
    jz 1f
    mov edi, r12d
    mov esi, r14d
    mov edx, r15d
    M ecx, MI_28
    M r8d, MI_RADIUS
    COLOR r9d, T_HOVER
    test dword ptr [rsp + 8], UB_HELD
    jz 11f
    COLOR r9d, T_ACTIVE
11: call gfx_round_rect
    mov edi, CUR_POINTER
    call ui_set_cursor
1:  mov eax, r12d
    add eax, [rip + g_mt + 4*MI_8]
    mov [rsp + 12], eax         # where its content begins
    cmp dword ptr [rbx + 8], 0
    je 3f
    cmp dword ptr [rip + nv_compact], 0
    je 2f
    M eax, MI_28                # the icon alone, in the middle
    sub eax, [rip + g_mt + 4*MI_12]
    shr eax, 1
    add eax, r12d
    mov [rsp + 12], eax
2:  M eax, MI_28
    sub eax, [rip + g_mt + 4*MI_12]
    shr eax, 1
    lea edx, [r14 + rax]
    mov edi, [rbx + 8]
    mov esi, [rsp + 12]
    call tb_icon
    cmp dword ptr [rip + nv_compact], 0
    jne 4f
    mov eax, [rsp + 12]
    add eax, [rip + g_mt + 4*MI_12]
    add eax, [rip + g_mt + 4*MI_6]
    mov [rsp + 12], eax
3:  lea rdi, [rip + g_face_small]
    mov esi, [rsp + 12]
    mov edx, r14d
    M ecx, MI_28
    mov r8, [rbx]
    COLOR r9d, T_FG
    call ui_text_c
4:  mov edi, [rbx + 12]
    add edi, ID_NB_TB
    mov esi, r12d
    mov edx, r14d
    add edx, [rip + g_mt + 4*MI_28]
    mov ecx, r15d
    mov r8d, [rsp + 8]
    mov r9, [rbx + 16]
    call tip_note_text
    mov eax, [rsp + 8]
    mov edx, r15d
    add edx, [rip + g_mt + 4*MI_2]
    EPILOGUE

# tb_icon(icon, x, y): a toolbar button's icon in a box MI_12 a side: two triangles in the success
#   colour (Run All), a square in the error colour (Interrupt), an arrow round (Restart)
.equ TI_RUNALL, 1
.equ TI_STOP, 2
.equ TI_RESTART, 3
tb_icon:
    PROLOGUE
    mov r12d, esi
    mov r13d, edx
    cmp edi, TI_RUNALL
    jne 1f
    mov edi, r12d
    mov esi, r13d
    add esi, [rip + g_mt + 4*MI_1]
    M edx, MI_10
    COLOR ecx, T_FG
    call nv_tri
    mov edi, r12d
    add edi, [rip + g_mt + 4*MI_6]
    mov esi, r13d
    add esi, [rip + g_mt + 4*MI_1]
    M edx, MI_10
    COLOR ecx, T_FG
    call nv_tri
    jmp 9f
1:  cmp edi, TI_STOP
    jne 2f
    mov edi, r12d
    add edi, [rip + g_mt + 4*MI_1]
    mov esi, r13d
    add esi, [rip + g_mt + 4*MI_1]
    M edx, MI_10
    M ecx, MI_10
    M r8d, MI_2
    COLOR r9d, T_FG
    call gfx_round_rect
    jmp 9f
2:  mov edi, IC_REFRESH
    mov esi, r12d
    sub esi, [rip + g_mt + 4*MI_1]
    mov edx, r13d
    sub edx, [rip + g_mt + 4*MI_1]
    M ecx, MI_14
    COLOR r8d, T_FG
    call icon_draw
9:  EPILOGUE

# nv_tri(x, y, h, argb): a filled triangle pointing right, h tall and half as wide
nv_tri:
    PROLOGUE
    mov r12d, edi
    mov r13d, esi
    mov r15d, edx
    mov ebx, ecx
    xor r14d, r14d
1:  cmp r14d, r15d
    jae 9f
    # row r14: from the left, as wide as its distance from the nearer end
    mov eax, r14d
    mov ecx, r15d
    sub ecx, r14d
    dec ecx
    cmp eax, ecx
    cmova eax, ecx
    inc eax
    mov edx, eax
    mov edi, r12d
    lea esi, [r13 + r14]
    M ecx, MI_1
    mov r8d, ebx
    call gfx_fill
    inc r14d
    jmp 1b
9:  EPILOGUE

# nb_toolbar_click(nb, button)
nb_toolbar_click:
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
    cmp esi, TB_RUNALL
    je nb_run_all
    cmp esi, TB_INTERRUPT
    je nb_interrupt
    cmp esi, TB_RESTART
    je nb_restart_ask
    cmp esi, TB_CLEAR
    je nb_clear_all
    cmp esi, TB_ADDCODE
    je 1f
    cmp esi, TB_ADDMD
    je 2f
    jmp nb_kernel_pick
1:  mov esi, NBCK_CODE
    jmp nb_add_below
2:  mov esi, NBCK_MARKUP
    jmp nb_add_below

# nb_add_below(nb, kind): a new cell of the kind under the selected one, edited
FN nb_add_below
    push rbx
    mov rbx, rdi
    mov edx, esi
    mov rsi, [rbx + NB_sel]
    inc rsi
    call nb_insert_cell
    test rax, rax
    jz 9f
    mov rdi, rbx
    call nb_edit
9:  pop rbx
    ret

# nb_add_end(nb, kind): a new cell of the kind after the last one, edited
FN nb_add_end
    push rbx
    mov rbx, rdi
    mov edx, esi
    mov rsi, [rbx + NB_cells + VEC_len]
    call nb_insert_cell
    test rax, rax
    jz 9f
    mov rdi, rbx
    call nb_edit
9:  pop rbx
    ret

# ---------------- the selected cell's strip, and the buttons under the last cell ----------------

# nb_strip_rect(nb, cl, frame x, frame y) -> eax 1 when the selected cell's strip has room right of
#   its first line's text (a rendered cell's widest line): its place in nv_sx, nv_sy, nv_sw, nv_sh,
#   its buttons in nv_sn (Split only while the cell is edited)
nb_strip_rect:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14d, ecx
    mov eax, 5
    cmp dword ptr [rbx + NB_editing], 0
    je 1f
    inc eax
1:  mov [rip + nv_sn], eax
    imul eax, [rip + g_mt + 4*MI_24]
    add eax, [rip + g_border]
    add eax, [rip + g_border]
    mov [rip + nv_sw], eax
    M ecx, MI_20
    add ecx, [rip + g_border]
    add ecx, [rip + g_border]
    mov [rip + nv_sh], ecx
    mov ecx, r13d
    add ecx, [rip + nv_boxw]
    sub ecx, eax
    sub ecx, [rip + g_mt + 4*MI_5]
    mov [rip + nv_sx], ecx
    mov r15d, ecx
    mov eax, r14d
    add eax, [rip + g_mt + 4*MI_5]
    mov [rip + nv_sy], eax
    mov eax, r13d
    add eax, [rip + g_mt + 4*MI_40]
    cmp eax, r15d
    jg 8f
    mov rdi, r12
    call nb_cell_rendered
    test eax, eax
    jz 2f
    mov rdi, [r12 + NBC_md]
    call nv_md_w
    mov esi, eax
    call md_measure
    add eax, r13d
    add eax, [rip + g_mt + 4*MI_20]
    cmp eax, r15d
    jg 8f
    jmp 7f
2:  mov rdi, [r12 + NBC_doc]
    xor esi, esi
    call doc_line_text
    cmp rdx, 400
    ja 8f
    lea rdi, [rip + g_face_code]
    mov rsi, rax
    call text_width
    mov ecx, [r12 + NBC_tx]
    test ecx, ecx
    jg 3f
    mov ecx, r13d               # not drawn yet: about where its text will be
    add ecx, [rip + g_mt + 4*MI_48]
3:  add eax, ecx
    add eax, [rip + g_mt + 4*MI_12]
    cmp eax, r15d
    jg 8f
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# nv_strip_hole() -> eax 1 when what is drawn next leaves the pointer over the strip alone (g_hole2,
#   which the caller gives back; 0 when there is no strip or a popup has claimed it)
nv_strip_hole:
    cmp dword ptr [rip + nv_strip_on], 0
    je 8f
    cmp dword ptr [rip + g_hole2 + 12], 0
    jne 8f
    mov eax, [rip + nv_sx]
    mov [rip + g_hole2], eax
    mov eax, [rip + nv_sy]
    mov [rip + g_hole2 + 4], eax
    mov eax, [rip + nv_sw]
    mov [rip + g_hole2 + 8], eax
    mov eax, [rip + nv_sh]
    mov [rip + g_hole2 + 12], eax
    mov eax, 1
    ret
8:  xor eax, eax
    ret

# nb_draw_strip(nb): the selected cell's strip: Run (Interrupt while the cell runs), Run this cell
#   and all below, Split at the cursor (edit mode), Move up, Move down, Delete
nb_draw_strip:
    PROLOGUE 32
    mov rbx, rdi
    cmp dword ptr [rip + nv_strip_on], 0
    je 9f
    COLOR eax, T_BG
    push rax
    push rax
    mov edi, [rip + nv_sx]
    mov esi, [rip + nv_sy]
    mov edx, [rip + nv_sw]
    mov ecx, [rip + nv_sh]
    M r8d, MI_RADIUS
    COLOR r9d, T_BG             # (no outline: it sits on the cell, whose ground it has)
    call gfx_frame
    add rsp, 16
    xor r13d, r13d              # the place
    xor r14d, r14d              # SK_*
1:  cmp r14d, SK_DELETE
    ja 9f
    cmp r14d, SK_SPLIT
    jne 2f
    cmp dword ptr [rbx + NB_editing], 0
    je 8f
2:  mov r15d, r13d
    imul r15d, [rip + g_mt + 4*MI_24]
    add r15d, [rip + nv_sx]
    add r15d, [rip + g_border]  # x
    mov r12d, [rip + nv_sy]
    add r12d, [rip + g_border]  # y
    lea edi, [r14 + ID_NB_STRIP]
    mov esi, r15d
    mov edx, r12d
    M ecx, MI_24
    M r8d, MI_20
    call ui_btn
    mov [rsp], eax
    test eax, UB_HOVER
    jz 3f
    mov edi, r15d
    mov esi, r12d
    M edx, MI_24
    M ecx, MI_20
    M r8d, MI_RADIUS
    sub r8d, [rip + g_border]
    COLOR r9d, T_HOVER
    test dword ptr [rsp], UB_HELD
    jz 21f
    COLOR r9d, T_ACTIVE
21: call gfx_round_rect
    mov edi, CUR_POINTER
    call ui_set_cursor
3:  # its icon, colour, tooltip and name
    mov eax, r14d
    shl eax, 4
    lea rcx, [rip + strip_table]
    add rcx, rax
    mov eax, [rcx]
    mov [rsp + 4], eax          # icon
    mov rax, [rcx + 8]
    mov [rsp + 8], rax          # tooltip
    lea eax, [r14 + NR_CELL]
    mov [rsp + 16], eax         # name
    COLOR eax, T_MUTED
    test dword ptr [rsp], UB_HOVER
    jz 31f
    COLOR eax, T_FG
31: mov [rsp + 20], eax
    cmp r14d, SK_RUN
    jne 4f
    mov rcx, [rip + nv_strip_cl]
    cmp dword ptr [rcx + NBC_state], NBRUN_RUNNING
    jne 4f
    mov dword ptr [rsp + 4], IC_STOP
    lea rax, [rip + .Ltip_interrupt]
    mov [rsp + 8], rax
    mov dword ptr [rsp + 16], NR_CELL_INTERRUPT
    COLOR eax, T_FG
    mov [rsp + 20], eax
4:  M ecx, MI_14
    M eax, MI_24
    sub eax, ecx
    shr eax, 1
    lea esi, [r15 + rax]
    M eax, MI_20
    sub eax, ecx
    shr eax, 1
    lea edx, [r12 + rax]
    mov edi, [rsp + 4]
    mov r8d, [rsp + 20]
    call icon_draw
    mov edi, [rsp + 16]
    mov esi, r15d
    mov edx, r12d
    M ecx, MI_24
    M r8d, MI_20
    call nv_rect_note
    lea edi, [r14 + ID_NB_STRIP]
    mov esi, r15d
    mov edx, r12d
    add edx, [rip + g_mt + 4*MI_20]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_24
    mov r8d, [rsp]
    mov r9, [rsp + 8]
    call tip_note_text
    test dword ptr [rsp], UB_CLICK
    jz 7f
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
    mov rdi, rbx
    mov rsi, [rbx + NB_sel]
    cmp r14d, SK_RUN
    jne 51f
    cmp dword ptr [rsp + 16], NR_CELL_INTERRUPT
    je 50f
    call nb_run_stay
    jmp 9f
50: call nb_interrupt
    jmp 9f
51: cmp r14d, SK_BELOW
    jne 52f
    call nb_run_below
    jmp 9f
52: cmp r14d, SK_SPLIT
    jne 53f
    call nb_split_cell
    jmp 9f
53: cmp r14d, SK_UP
    jne 54f
    mov rdx, -1
    call nb_move_cell
    jmp 9f
54: cmp r14d, SK_DOWN
    jne 55f
    mov edx, 1
    call nb_move_cell
    jmp 9f
55: call nb_delete_cell
    jmp 9f
7:  inc r13d
8:  inc r14d
    jmp 1b
9:  EPILOGUE

# nb_draw_adders(nb, x, y): + Code and + Markdown in the middle under the last cell, which ends at y:
#   a cell of that kind after the last one, edited
nb_draw_adders:
    PROLOGUE 32
    mov rbx, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    lea rdi, [rip + .Ltb_code]
    call nv_add_w
    mov r12d, eax
    lea rdi, [rip + .Ltb_md]
    call nv_add_w
    mov r13d, eax
    mov eax, [rip + nv_boxw]
    sub eax, r12d
    sub eax, r13d
    sub eax, [rip + g_mt + 4*MI_8]
    sar eax, 1
    add eax, [rsp]
    add eax, [rip + nv_boxoff]
    mov r14d, eax               # x
    mov r15d, [rsp + 4]
    add r15d, [rip + g_mt + 4*MI_2]     # y
    mov edi, ID_NB_ADD
    mov esi, r14d
    mov edx, r15d
    mov ecx, r12d
    lea r8, [rip + .Ltb_code]
    mov r9d, NR_END_CODE
    call nv_add_btn
    test eax, UB_CLICK
    jz 1f
    mov rdi, rbx
    mov esi, NBCK_CODE
    call nb_add_end
    jmp 9f
1:  mov edi, ID_NB_ADD + 1
    lea esi, [r14 + r12]
    add esi, [rip + g_mt + 4*MI_8]
    mov edx, r15d
    mov ecx, r13d
    lea r8, [rip + .Ltb_md]
    mov r9d, NR_END_MD
    call nv_add_btn
    test eax, UB_CLICK
    jz 9f
    mov rdi, rbx
    mov esi, NBCK_MARKUP
    call nb_add_end
9:  EPILOGUE

# nv_add_w(cstr) -> eax px a button under the last cell is wide
nv_add_w:
    push rbx
    mov rbx, rdi
    call strlen
    mov rdx, rax
    lea rdi, [rip + g_face_small]
    mov rsi, rbx
    call text_width
    add eax, [rip + g_mt + 4*MI_24]
    pop rbx
    ret

# nv_add_btn(id, x, y, w, cstr, name) -> eax UB bits: a bordered button MI_28 tall
nv_add_btn:
    PROLOGUE 32
    mov [rsp], edi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    mov r15, r8
    mov [rsp + 4], r9d
    M r8d, MI_28
    call ui_btn
    mov [rsp + 8], eax
    mov edi, [rsp + 4]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    M r8d, MI_28
    call nv_rect_note
    COLOR eax, T_BG
    test dword ptr [rsp + 8], UB_HOVER
    jz 1f
    mov edi, CUR_POINTER
    call ui_set_cursor
    COLOR eax, T_HOVER
1:  push rax
    push rax
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    M ecx, MI_28
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    COLOR eax, T_MUTED
    test dword ptr [rsp + 8], UB_HOVER
    jz 2f
    COLOR eax, T_FG
2:  push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    M r8d, MI_28
    mov r9, r15
    call ui_text_center
    add rsp, 16
    mov eax, [rsp + 8]
    EPILOGUE

# nv_dash(x, y, w, h, argb): a frame's border dashed: gaps of the ground's colour over its straight
#   edges (a queued cell)
nv_dash:
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov ebx, r8d
    M r12d, MI_4                # a gap
    mov r13d, r12d
    add r13d, [rip + g_mt + 4*MI_5]     # a dash and a gap
    # along the top and the bottom
    mov r14d, [rsp]
    add r14d, [rip + g_mt + 4*MI_8]
    mov r15d, [rsp]
    add r15d, [rsp + 8]
    sub r15d, [rip + g_mt + 4*MI_8]
    sub r15d, r12d
1:  cmp r14d, r15d
    jg 2f
    mov edi, r14d
    mov esi, [rsp + 4]
    mov edx, r12d
    mov ecx, [rip + g_border]
    mov r8d, ebx
    call gfx_fill
    mov edi, r14d
    mov esi, [rsp + 4]
    add esi, [rsp + 12]
    sub esi, [rip + g_border]
    mov edx, r12d
    mov ecx, [rip + g_border]
    mov r8d, ebx
    call gfx_fill
    add r14d, r13d
    jmp 1b
2:  # down the sides
    mov r14d, [rsp + 4]
    add r14d, [rip + g_mt + 4*MI_8]
    mov r15d, [rsp + 4]
    add r15d, [rsp + 12]
    sub r15d, [rip + g_mt + 4*MI_8]
    sub r15d, r12d
3:  cmp r14d, r15d
    jg 9f
    mov edi, [rsp]
    mov esi, r14d
    mov edx, [rip + g_border]
    mov ecx, r12d
    mov r8d, ebx
    call gfx_fill
    mov edi, [rsp]
    add edi, [rsp + 8]
    sub edi, [rip + g_border]
    mov esi, r14d
    mov edx, [rip + g_border]
    mov ecx, r12d
    mov r8d, ebx
    call gfx_fill
    add r14d, r13d
    jmp 3b
9:  EPILOGUE

# nb_fmt_ms(sb, ms): how long a run took, appended: "12 ms", "0.3 s", "4.2 s", "1 m 04 s", "2 h 05 m"
FN nb_fmt_ms
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    cmp r12, 100
    jae 1f
    mov rdi, rbx
    mov rsi, r12
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lt_ms]
    call sb_push_cstr
    jmp 9f
1:  lea rax, [r12 + 50]         # tenths of a second
    xor edx, edx
    mov ecx, 100
    div rcx
    cmp rax, 600
    jae 2f
    xor edx, edx
    mov ecx, 10
    div rcx
    mov r13, rdx
    mov rdi, rbx
    mov rsi, rax
    call sb_push_u64
    mov rdi, rbx
    mov esi, '.'
    call sb_push_byte
    mov rdi, rbx
    mov rsi, r13
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lt_s]
    call sb_push_cstr
    jmp 9f
2:  lea rax, [r12 + 500]        # seconds
    xor edx, edx
    mov ecx, 1000
    div rcx
    cmp rax, 3600
    jae 3f
    xor edx, edx
    mov ecx, 60
    div rcx
    mov r13, rdx
    mov rdi, rbx
    mov rsi, rax
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lt_m]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, r13
    call nv_push_2
    mov rdi, rbx
    lea rsi, [rip + .Lt_s]
    call sb_push_cstr
    jmp 9f
3:  xor edx, edx
    mov ecx, 60
    div rcx                     # minutes
    xor edx, edx
    div rcx
    mov r13, rdx
    mov rdi, rbx
    mov rsi, rax
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lt_h]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, r13
    call nv_push_2
    mov rdi, rbx
    lea rsi, [rip + .Lt_m1]
    call sb_push_cstr
9:  EPILOGUE

# nv_push_2(sb, n): n in two digits
nv_push_2:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov rax, rsi
    xor edx, edx
    mov ecx, 10
    div rcx
    mov r12, rdx
    lea esi, [rax + '0']
    mov rdi, rbx
    call sb_push_byte
    lea esi, [r12 + '0']
    mov rdi, rbx
    call sb_push_byte
    pop r13
    pop r12
    pop rbx
    ret

# nb_dump_toolbar(sb): print-nb-toolbar: "toolbar tile=Py|- compact=0|1 shown=0|1 status=TEXT|-"
#   (the tile's letters, whether the buttons with an icon lost their labels, whether the status
#   text had room, and the text), then "button NAME at=X,Y,W,H" for every button drawn last
FN nb_dump_toolbar
    PROLOGUE
    mov r12, rdi
    call nb_active
    test rax, rax
    jz 8f
    mov rbx, rax
    cmp dword ptr [rbx + NB_state], NBS_READY
    jne 8f
    mov rdi, r12
    lea rsi, [rip + .Ldt_tile]
    call sb_push_cstr
    mov rdi, rbx
    call nb_tile
    mov rsi, rax
    test rsi, rsi
    jnz 1f
    lea rsi, [rip + .Ldt_dash]
1:  mov rdi, r12
    call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Ldt_compact]
    call sb_push_cstr
    mov esi, [rip + nv_compact]
    add esi, '0'
    mov rdi, r12
    call sb_push_byte
    mov rdi, r12
    lea rsi, [rip + .Ldt_shown]
    call sb_push_cstr
    mov esi, [rip + nv_status_on]
    add esi, '0'
    mov rdi, r12
    call sb_push_byte
    mov rdi, r12
    lea rsi, [rip + .Ldt_status]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + nv_status]
    call nb_status_text
    cmp qword ptr [rip + nv_status + SB_len], 0
    jne 2f
    mov rdi, r12
    lea rsi, [rip + .Ldt_dash]
    call sb_push_cstr
    jmp 3f
2:  mov rdi, r12
    mov rsi, [rip + nv_status + SB_ptr]
    mov rdx, [rip + nv_status + SB_len]
    call sb_push
3:  mov rdi, r12
    mov esi, 10
    call sb_push_byte
    xor r13d, r13d
4:  cmp r13d, NV_RECTS
    jae 9f
    mov eax, r13d
    shl eax, 4
    lea r14, [rip + nv_rects]
    add r14, rax
    cmp dword ptr [r14 + 8], 0
    je 5f
    mov rdi, r12
    lea rsi, [rip + .Ldt_button]
    call sb_push_cstr
    lea rax, [rip + rect_names]
    mov rsi, [rax + r13*8]
    mov rdi, r12
    call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Ldt_at]
    call sb_push_cstr
    xor r15d, r15d
41: mov rdi, r12
    mov esi, [r14 + r15*4]
    call sb_push_u64
    inc r15d
    cmp r15d, 4
    jae 42f
    mov rdi, r12
    mov esi, ','
    call sb_push_byte
    jmp 41b
42: mov rdi, r12
    mov esi, 10
    call sb_push_byte
5:  inc r13d
    jmp 4b
8:  mov rdi, r12
    lea rsi, [rip + .Ldt_none]
    call sb_push_cstr
9:  EPILOGUE

# nb_draw_cell(nb, cl, i, x, y): one cell at y (a frame of its lines, then its outputs)
nb_draw_cell:
    PROLOGUE 64
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov [rsp], ecx              # x
    mov [rsp + 4], r8d          # y
    mov rdi, r12
    call cell_box_h
    mov [rsp + 8], eax          # frame's height
    mov rdi, r12
    call nb_cell_height
    mov [rsp + 12], eax
    mov eax, [rsp]
    add eax, [rip + nv_boxoff]
    mov [rsp + 16], eax         # frame's x
    xor r14d, r14d              # selected: 1, with the keyboard: 2
    cmp r13, [rbx + NB_sel]
    jne 1f
    mov r14d, 1
    cmp dword ptr [rbx + NB_editing], 0
    je 1f
    cmp dword ptr [rip + g_focus], FOCUS_EDITOR
    jne 1f
    mov r14d, 2
1:  mov [rsp + 20], r14d
    # the frame, on the editor's ground: the selected cell's border is the accent colour, fainter
    # in command mode
    COLOR r9d, T_BORDER
    test r14d, r14d
    jz 21f
    COLOR r9d, T_ACCENT
    cmp r14d, 2
    je 21f
    mov edi, r9d
    mov esi, 150
    call color_alpha
    mov r9d, eax
21: COLOR eax, T_BG
    push rax
    push rax
    mov edi, [rsp + 16 + 16]
    mov esi, [rsp + 16 + 4]
    mov edx, [rip + nv_boxw]
    mov ecx, [rsp + 16 + 8]
    M r8d, MI_RADIUS
    call gfx_frame
    add rsp, 16
    # a queued cell's border is dashed
    cmp dword ptr [r12 + NBC_state], NBRUN_QUEUED
    jne 22f
    mov edi, [rsp + 16]
    mov esi, [rsp + 4]
    mov edx, [rip + nv_boxw]
    mov ecx, [rsp + 8]
    COLOR r8d, T_BG
    call nv_dash
22: # the selected cell's strip, drawn once the cells are (nb_draw_strip); what is drawn under it
    # leaves the pointer there alone
    mov dword ptr [rsp + 52], 0
    cmp dword ptr [rsp + 20], 0
    je 23f
    mov rdi, rbx
    mov rsi, r12
    mov edx, [rsp + 16]
    mov ecx, [rsp + 4]
    call nb_strip_rect
    test eax, eax
    jz 23f
    mov dword ptr [rip + nv_strip_on], 1
    mov [rip + nv_strip_cl], r12
    call nv_strip_hole
    mov [rsp + 52], eax
23:
    # the count column of a code cell, and its run button
    cmp dword ptr [r12 + NBC_kind], NBCK_CODE
    jne 3f
    mov rdi, rbx
    mov rsi, r12
    mov edx, [rsp]
    mov ecx, [rsp + 4]
    mov r8d, [rsp + 8]
    call nb_draw_prompt
3:  # rendered Markdown (nbmd.s)
    mov rdi, r12
    call nb_cell_rendered
    test eax, eax
    jz 30f
    mov eax, [rsp + 16]
    add eax, [rip + g_mt + 4*MI_12]
    mov [r12 + NBC_mdx], eax
    mov esi, eax
    mov edx, [rsp + 4]
    add edx, [rip + nv_pady]
    mov [r12 + NBC_mdy], edx
    call nv_md_w
    mov ecx, eax
    mov r8d, [rsp + 8]
    sub r8d, [rip + nv_pady]
    sub r8d, [rip + nv_pady]
    mov rdi, [r12 + NBC_md]
    call nb_md_draw
    jmp 4f
30: # its text: the part on screen, by the editor
    mov eax, [rsp + 16]
    add eax, [rip + g_border]
    mov [rsp + 24], eax         # editor x
    mov ecx, [rip + nv_boxw]
    sub ecx, [rip + g_border]
    sub ecx, [rip + g_border]
    mov [rsp + 28], ecx         # editor w
    mov eax, [rsp + 4]
    add eax, [rip + nv_pady]
    mov [rsp + 32], eax         # its lines' top
    mov eax, [rsp + 8]
    sub eax, [rip + nv_pady]
    sub eax, [rip + nv_pady]
    add eax, [rsp + 32]
    mov [rsp + 36], eax         # their bottom
    mov eax, [rsp + 32]
    cmp eax, [rip + g_cv + CV_cy0]
    jge 31f
    mov eax, [rip + g_cv + CV_cy0]
31: mov ecx, [rsp + 36]
    cmp ecx, [rip + g_cv + CV_cy1]
    jle 32f
    mov ecx, [rip + g_cv + CV_cy1]
32: cmp ecx, eax
    jle 4f
    mov [rsp + 40], eax         # visible top
    sub ecx, eax
    mov [rsp + 44], ecx         # visible height
    # how much of it is above the view, in 1/256 lines
    mov r15, [r12 + NBC_doc]
    sub eax, [rsp + 32]
    movsxd rax, eax
    shl rax, 8
    cqo
    movsxd rcx, dword ptr [rip + g_lh]
    idiv rcx
    mov [r15 + DOC_scrolly], rax
    cmp dword ptr [rsp + 20], 2
    jne 33f
    # the keyboard's cell is drawn after the others
    mov eax, [rsp + 32]
    mov [r12 + NBC_ty], eax
    mov [rip + nv_ecl], r12
    mov [rip + nv_edoc], r15
    mov eax, [rsp + 24]
    mov [rip + nv_ex], eax
    mov eax, [rsp + 40]
    mov [rip + nv_ey], eax
    mov eax, [rsp + 28]
    mov [rip + nv_ew], eax
    mov eax, [rsp + 44]
    mov [rip + nv_eh], eax
    jmp 4f
33: mov rdi, r15
    mov esi, [rsp + 24]
    mov edx, [rsp + 40]
    mov ecx, [rsp + 28]
    mov r8d, [rsp + 44]
    xor r9d, r9d
    call editor_draw_cell
    mov eax, [rip + g_ed_tx]    # where its text went, whatever lanes its gutter has (tests)
    mov [r12 + NBC_tx], eax
    mov eax, [rsp + 32]
    mov [r12 + NBC_ty], eax
4:  # its outputs
    cmp qword ptr [r12 + NBC_outs + VEC_len], 0
    je 9f
    mov eax, [rsp + 4]
    add eax, [rsp + 8]
    add eax, [rip + nv_ogap]
    mov r14d, eax               # y
    cmp dword ptr [r12 + NBC_collapsed], 0
    je 5f
    lea rdi, [rip + tmp]
    call sb_clear
    lea rdi, [rip + tmp]
    mov rsi, [r12 + NBC_outs + VEC_len]
    call sb_push_u64
    lea rdi, [rip + tmp]
    lea rsi, [rip + .Lhidden]
    call sb_push_cstr
    lea rdi, [rip + g_face_code]
    mov esi, [rsp + 16]
    add esi, [rip + g_mt + 4*MI_8]
    mov edx, r14d
    add edx, [rip + g_mt + 4*MI_4]
    add edx, [rip + g_base]
    mov rcx, [rip + tmp + SB_ptr]
    mov r8, [rip + tmp + SB_len]
    COLOR r9d, T_MUTED
    call text_draw
    jmp 9f
5:  xor r15d, r15d
6:  cmp r15, [r12 + NBC_outs + VEC_len]
    jae 9f
    cmp r14d, [rip + g_cv + CV_cy1]
    jge 9f
    mov rax, [r12 + NBC_outs + VEC_ptr]
    mov r13, [rax + r15*8]
    inc r15
    mov rdi, r13
    mov esi, [rip + nv_boxw]
    call nb_ou_height
    mov [rsp + 48], eax
    lea ecx, [r14 + rax]
    cmp ecx, [rip + g_cv + CV_cy0]
    jle 61f
    mov rdi, r13
    mov esi, [rsp + 16]
    mov edx, r14d
    mov ecx, [rip + nv_boxw]
    mov r8d, [rip + nv_oslot]
    call nb_ou_draw
    inc dword ptr [rip + nv_oslot]
61: add r14d, [rsp + 48]
    jmp 6b
9:  cmp dword ptr [rsp + 52], 0
    je 91f
    mov dword ptr [rip + g_hole2 + 12], 0
91: EPILOGUE

# nb_draw_prompt(nb, cl, x, y, frame h): "[12]", "[*]" while it waits or runs (in the warning colour
#   while it runs), "[ ]" before, and under it in small text "queued", the time it has run, the time
#   it ran, or "failed"; a run triangle while the pointer is over the column, which runs the cell
#   when clicked
nb_draw_prompt:
    PROLOGUE 32
    mov rbx, rdi
    mov r12, rsi
    mov [rsp], edx
    mov [rsp + 4], ecx
    mov [rsp + 8], r8d
    mov eax, [rip + nv_slot]
    inc dword ptr [rip + nv_slot]
    and eax, 255
    lea edi, [rax + ID_NB_RUN]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_8]
    mov edx, [rsp + 4]
    mov ecx, [rip + nv_prompt]
    mov r8d, [rsp + 8]
    call ui_btn
    mov [rsp + 12], eax
    test eax, UB_CLICK
    jz 1f
    # the run, after the press selected the cell
    mov rdi, rbx
    mov rsi, r12
    call nb_cell_index
    mov rdi, rbx
    mov rsi, rax
    call nb_run
1:  lea rdi, [rip + numbuf]
    mov byte ptr [rdi], '['
    inc rdi
    mov eax, [r12 + NBC_state]
    cmp eax, NBRUN_QUEUED
    je 2f
    cmp eax, NBRUN_RUNNING
    je 2f
    mov rsi, [r12 + NBC_count]
    test rsi, rsi
    js 3f
    call fmt_u64
    lea rdi, [rip + numbuf + 1]
    add rdi, rax
    jmp 4f
2:  mov byte ptr [rdi], '*'
    inc rdi
    jmp 4f
3:  mov byte ptr [rdi], ' '
    inc rdi
4:  mov byte ptr [rdi], ']'
    inc rdi
    lea rax, [rip + numbuf]
    sub rdi, rax
    mov r13, rdi                # bytes
    lea rdi, [rip + g_face_code]
    lea rsi, [rip + numbuf]
    mov rdx, r13
    call text_width
    mov esi, [rsp]
    add esi, [rip + nv_boxoff]
    sub esi, [rip + g_mt + 4*MI_8]
    sub esi, eax
    mov r14d, esi
    COLOR r9d, T_MUTED
    cmp dword ptr [r12 + NBC_state], NBRUN_RUNNING
    jne 42f
    COLOR r9d, T_WARNING
42: lea rdi, [rip + g_face_code]
    mov esi, r14d
    mov edx, [rsp + 4]
    add edx, [rip + nv_pady]
    add edx, [rip + g_base]
    lea rcx, [rip + numbuf]
    mov r8, r13
    call text_draw
    # under it, small: queued, how long it has run, how long it ran, failed
    lea rdi, [rip + tmp]
    call sb_clear
    mov eax, [r12 + NBC_state]
    cmp eax, NBRUN_QUEUED
    jne 43f
    lea rsi, [rip + .Lp_queued]
    COLOR eax, T_MUTED
    jmp 47f
43: cmp eax, NBRUN_FAILED
    jne 44f
    lea rsi, [rip + .Lp_failed]
    COLOR eax, T_ERROR
    jmp 47f
44: cmp eax, NBRUN_CANCELLED
    jne 45f
    lea rsi, [rip + .Lp_cancelled]
    COLOR eax, T_MUTED
    jmp 47f
45: cmp eax, NBRUN_RUNNING
    jne 46f
    COLOR eax, T_WARNING
    mov [rsp + 24], eax
    jmp 461f
46: cmp eax, NBRUN_DONE
    jne 49f
    COLOR eax, T_MUTED
    mov [rsp + 24], eax
461: mov rdi, r12
    call nb_cell_ms
    test rax, rax
    js 49f
    lea rdi, [rip + tmp]
    mov rsi, rax
    call nb_fmt_ms
    jmp 48f
47: mov [rsp + 24], eax
    lea rdi, [rip + tmp]
    call sb_push_cstr
48: lea rdi, [rip + g_face_small]
    mov rsi, [rip + tmp + SB_ptr]
    mov rdx, [rip + tmp + SB_len]
    call text_width
    mov esi, [rsp]
    add esi, [rip + nv_boxoff]
    sub esi, [rip + g_mt + 4*MI_8]
    sub esi, eax
    lea rdi, [rip + g_face_small]
    mov edx, [rsp + 4]
    add edx, [rip + nv_pady]
    add edx, [rip + g_lh]
    M ecx, MI_14
    mov r8, [rip + tmp + SB_ptr]
    mov r9d, [rsp + 24]
    call ui_text_c
49:
    test dword ptr [rsp + 12], UB_HOVER
    jz 9f
    mov edi, CUR_POINTER
    call ui_set_cursor
    # a triangle pointing right, left of the count
    M r15d, MI_10               # its height
    mov eax, [rsp + 4]
    add eax, [rip + nv_pady]
    mov ecx, [rip + g_lh]
    sub ecx, r15d
    sar ecx, 1
    add eax, ecx
    mov [rsp + 16], eax         # top
    mov eax, r14d
    sub eax, [rip + g_mt + 4*MI_6]
    sub eax, r15d
    mov [rsp + 20], eax         # left
    xor r13d, r13d
5:  cmp r13d, r15d
    jae 9f
    # row r13: from the left, as wide as its distance from the nearer end
    mov eax, r13d
    mov ecx, r15d
    sub ecx, r13d
    dec ecx
    cmp eax, ecx
    cmova eax, ecx
    inc eax
    mov edx, eax
    mov edi, [rsp + 20]
    mov esi, [rsp + 16]
    add esi, r13d
    M ecx, MI_1
    COLOR r8d, T_ACCENT
    call gfx_fill
    inc r13d
    jmp 5b
9:  EPILOGUE

# nb_frame_x() -> x of the cells' frames in the active notebook (print-notebook's at=)
FN nb_frame_x
    mov eax, [rip + g_editor_rect]
    add eax, [rip + nv_boxoff]
    ret

# nb_cell_index(nb, cl) -> its index, or -1
FN nb_cell_index
    xor ecx, ecx
1:  cmp rcx, [rdi + NB_cells + VEC_len]
    jae 8f
    mov rax, [rdi + NB_cells + VEC_ptr]
    cmp [rax + rcx*8], rsi
    je 2f
    inc rcx
    jmp 1b
2:  mov rax, rcx
    ret
8:  mov rax, -1
    ret

# nb_open_as_text(nb): the notebook's tab closes and the file opens as text (its extension could not
#   read it, or the user asked); a notebook with changes stays
FN nb_open_as_text
    PROLOGUE
    mov rbx, rdi
    mov rdi, rbx
    call nb_sync_dirty
    test eax, eax
    jz 1f
    lea rdi, [rip + .Lsave_first]
    call app_toast
    jmp 9f
1:  mov rax, [rbx + NB_host]
    mov rdi, [rax + DOC_path]
    call dup_cstr
    mov r12, rax
    mov rdi, [rbx + NB_host]
    call doc_tab
    test rax, rax
    js 8f
    mov rdi, rax
    call app_close_tab_now
    mov dword ptr [rip + g_nb_open_text], 1
    mov rdi, r12
    call app_open_file
    mov dword ptr [rip + g_nb_open_text], 0
8:  mov rdi, r12
    call mem_free
9:  EPILOGUE

.section .rodata
.p2align 3
# the toolbar's buttons at the left: label, icon (TI_*), TB_*, tooltip; 32 bytes each
tb_table:
    .quad .Ltb_runall
    .long TI_RUNALL, TB_RUNALL
    .quad .Ltip_runall, 0
    .quad .Ltb_interrupt
    .long TI_STOP, TB_INTERRUPT
    .quad .Ltip_tb_interrupt, 0
    .quad .Ltb_restart
    .long TI_RESTART, TB_RESTART
    .quad .Ltip_restart, 0
    .quad .Ltb_clear
    .long 0, TB_CLEAR
    .quad .Ltip_clear, 0
    .quad .Ltb_code
    .long 0, TB_ADDCODE
    .quad .Ltip_code, 0
    .quad .Ltb_md
    .long 0, TB_ADDMD
    .quad .Ltip_md, 0
# the strip's buttons by SK_*: icon, 0, tooltip
strip_table:
    .long IC_PLAY, 0
    .quad .Ltip_run
    .long IC_NB_RUN_BELOW, 0
    .quad .Ltip_below
    .long IC_DIFF_UNIFIED, 0
    .quad .Ltip_split
    .long IC_ARROW_UP, 0
    .quad .Ltip_up
    .long IC_ARROW_DN, 0
    .quad .Ltip_down
    .long IC_TRASH, 0
    .quad .Ltip_delete
# language tiles: the language's name, its two letters, the tile's colour
tile_table:
    .quad .Ll_python, .Ll_py, 0xff3f6f96
    .quad .Ll_typescript, .Ll_ts, 0xff3d6aa8
    .quad .Ll_javascript, .Ll_js, 0xff8a6d1a
    .quad .Ll_rust, .Ll_rs, 0xff9a5a3c
    .quad .Ll_go, .Ll_go2, 0xff2f7f8f
    .quad .Ll_mojo, .Ll_mj, 0xffb0532f
    .quad .Ll_julia, .Ll_jl, 0xff7a5aa0
    .quad 0
rect_names:
    .quad .Ln_run_all, .Ln_interrupt, .Ln_restart, .Ln_clear, .Ln_kernel, .Ln_add_code, .Ln_add_md
    .quad .Ln_cell_run, .Ln_cell_below, .Ln_cell_split, .Ln_cell_up, .Ln_cell_down, .Ln_cell_delete
    .quad .Ln_cell_interrupt, .Ln_end_code, .Ln_end_md
.Ll_python: .asciz "python"
.Ll_py: .asciz "Py"
.Ll_typescript: .asciz "typescript"
.Ll_ts: .asciz "TS"
.Ll_javascript: .asciz "javascript"
.Ll_js: .asciz "JS"
.Ll_rust: .asciz "rust"
.Ll_rs: .asciz "Rs"
.Ll_go: .asciz "go"
.Ll_go2: .asciz "Go"
.Ll_mojo: .asciz "mojo"
.Ll_mj: .asciz "Mj"
.Ll_julia: .asciz "julia"
.Ll_jl: .asciz "Jl"
.Ln_run_all: .asciz "run_all"
.Ln_interrupt: .asciz "interrupt"
.Ln_restart: .asciz "restart"
.Ln_clear: .asciz "clear_outputs"
.Ln_kernel: .asciz "kernel"
.Ln_add_code: .asciz "add_code"
.Ln_add_md: .asciz "add_markdown"
.Ln_cell_run: .asciz "cell_run"
.Ln_cell_below: .asciz "cell_run_below"
.Ln_cell_split: .asciz "cell_split"
.Ln_cell_up: .asciz "cell_up"
.Ln_cell_down: .asciz "cell_down"
.Ln_cell_delete: .asciz "cell_delete"
.Ln_cell_interrupt: .asciz "cell_interrupt"
.Ln_end_code: .asciz "end_code"
.Ln_end_md: .asciz "end_markdown"
.Ltb_code: .asciz "+ Code"
.Ltb_md: .asciz "+ Markdown"
.Ltip_runall: .asciz "Run every code cell"
.Ltip_tb_interrupt: .asciz "Interrupt the kernel (i i)"
.Ltip_restart: .asciz "Restart the kernel (0 0)"
.Ltip_clear: .asciz "Clear every cell's outputs"
.Ltip_code: .asciz "Insert a code cell below (b)"
.Ltip_md: .asciz "Insert a Markdown cell below"
.Ltip_run: .asciz "Run Cell (Ctrl+Enter)"
.Ltip_interrupt: .asciz "Interrupt"
.Ltip_below: .asciz "Run Cell and All Below"
.Ltip_split: .asciz "Split Cell at the Cursor"
.Ltip_up: .asciz "Move Up (Alt+Up)"
.Ltip_down: .asciz "Move Down (Alt+Down)"
.Ltip_delete: .asciz "Delete (d d)"
.Lst_running: .asciz "Running cell "
.Lst_dot: .asciz " \302\267 "
.Lst_queued: .asciz " queued"
.Lp_queued: .asciz "queued"
.Lp_failed: .asciz "failed"
.Lp_cancelled: .asciz "cancelled"
.Lt_ms: .asciz " ms"
.Lt_s: .asciz " s"
.Lt_m: .asciz " m "
.Lt_m1: .asciz " m"
.Lt_h: .asciz " h "
.Ldt_tile: .asciz "toolbar tile="
.Ldt_compact: .asciz " compact="
.Ldt_shown: .asciz " shown="
.Ldt_status: .asciz " status="
.Ldt_dash: .asciz "-"
.Ldt_button: .asciz "button "
.Ldt_at: .asciz " at="
.Ldt_none: .asciz "toolbar=none\n"
.Ltb_runall: .asciz "Run All"
.Ltb_interrupt: .asciz "Interrupt"
.Ltb_restart: .asciz "Restart"
.Ltb_clear: .asciz "Clear Outputs"
.Lno_kernel: .asciz "Select Kernel"
.Lviewer: .asciz "Viewer"
.Lopening: .asciz "Opening "
.Lellipsis: .asciz "\342\200\246"
.Lcannot: .asciz "The notebook cannot be opened"
.Lopen_text: .asciz "Open as Text"
.Lhidden: .asciz " outputs hidden (o shows them)"
.Ldisk: .asciz "The file changed on disk. Save keeps these cells; Revert File reads it again."
.Lsave_first: .asciz "Save or revert the notebook's changes first"
