# editor split: two panes side by side or one above the other, as Sublime Text's layouts. Split
#   Left/Right/Up/Down (Ctrl+K and an arrow in [keys]) works where the keyboard is: in the terminal
#   it splits the terminal (termview.s), else the editor.
#
#   The editor: the first split shows the file in a second pane on that side, which takes the keyboard;
#   the pane left shows what it showed. Then an arrow toward the other pane moves the keyboard there,
#   an arrow along the other axis turns the layout, the keyboard's pane going to that side. One pane
#   has the keyboard and the tab strip: switching tabs changes it; the other keeps its file and its own
#   scroll (the same file in both scrolls apart) and is drawn without taking the pointer, except the
#   wheel; a press in it gives it the keyboard. Close Split keeps the keyboard's pane. The other pane
#   goes when its file's tab closes.
#
#   edsplit_begin()                 center_draw's, before a text file's editor: draws the other pane
#                                   and narrows g_editor_rect to the keyboard's
#   cmd_split_left / right / up / down, cmd_split_close
#   edsplit_dump(sb)                headless: print-split
.include "flint.inc"

.equ SD_LEFT, 0
.equ SD_RIGHT, 1
.equ SD_UP, 2
.equ SD_DOWN, 3

.bss
.p2align 3
es_on: .long 0
es_vert: .long 0                # 0 side by side, 1 one above the other
es_first: .long 0               # the other pane is the first (left or top)
es_pad: .long 0
es_doc: .quad 0                 # DOC* the other pane shows
es_docid: .quad 0               # its DOC_id (a freed document's memory may be another's)
es_sy: .quad 0                  # the other pane's own scroll (DOC_scrolly, DOC_scrollx, DOC_wtop,
es_sx: .quad 0                  #   DOC_woff while it is drawn)
es_wtop: .quad 0
es_woff: .quad 0
es_rect: .zero 16               # the other pane as drawn last

.text

# es_text_active() -> eax 1 when the tab shown is a text file's (TAB_DOC, no image, no diff)
es_text_active:
    sub rsp, 8
    xor eax, eax
    mov rdi, [rip + g_tab_cur]
    test rdi, rdi
    js 9f
    cmp rdi, [rip + g_tabs + VEC_len]
    jae 9f
    call tab_at
    cmp qword ptr [rax + TAB_kind], TAB_DOC
    jne 8f
    mov rdi, [rip + g_doc]
    test rdi, rdi
    jz 8f
    cmp [rax + TAB_doc], rdi
    jne 8f
    cmp qword ptr [rdi + DOC_img], 0
    jne 8f
    cmp qword ptr [rdi + DOC_diff], 0
    jne 8f
    mov eax, 1
    jmp 9f
8:  xor eax, eax
9:  add rsp, 8
    ret

# es_valid() -> eax 1 while there is a split whose other file still has a tab (else the split goes)
es_valid:
    sub rsp, 8
    xor eax, eax
    cmp dword ptr [rip + es_on], 0
    je 9f
    mov rdi, [rip + es_doc]
    call doc_tab
    test rax, rax
    js 8f
    mov rdi, [rip + es_doc]
    mov rax, [rdi + DOC_id]
    cmp rax, [rip + es_docid]
    jne 8f
    mov eax, 1
    jmp 9f
8:  mov dword ptr [rip + es_on], 0
    mov dword ptr [rip + g_dirty], 1
    xor eax, eax
9:  add rsp, 8
    ret

# es_scroll_swap(doc): DOC's scroll and the other pane's change places
es_scroll_swap:
    mov rax, [rdi + DOC_scrolly]
    mov rcx, [rip + es_sy]
    mov [rdi + DOC_scrolly], rcx
    mov [rip + es_sy], rax
    mov rax, [rdi + DOC_scrollx]
    mov rcx, [rip + es_sx]
    mov [rdi + DOC_scrollx], rcx
    mov [rip + es_sx], rax
    mov rax, [rdi + DOC_wtop]
    mov rcx, [rip + es_wtop]
    mov [rdi + DOC_wtop], rcx
    mov [rip + es_wtop], rax
    mov rax, [rdi + DOC_woff]
    mov rcx, [rip + es_woff]
    mov [rdi + DOC_woff], rcx
    mov [rip + es_woff], rax
    ret

# es_focus_other(): the other pane takes the keyboard (its file the tab shown); the pane left keeps
#   its file and scroll
es_focus_other:
    PROLOGUE
    call es_valid
    test eax, eax
    jz 9f
    mov rbx, [rip + g_doc]      # the keyboard's file now
    mov r12, [rip + es_doc]
    mov rdi, r12
    call doc_tab
    test rax, rax
    js 9f
    mov r13, rax
    # the other pane's view goes to the file it shows; the keyboard's view is kept for the pane left
    mov r14, [rip + es_sy]
    mov r15, [rip + es_sx]
    mov rax, [rbx + DOC_scrolly]
    mov [rip + es_sy], rax
    mov rax, [rbx + DOC_scrollx]
    mov [rip + es_sx], rax
    mov rax, [rip + es_wtop]
    mov [rsp], rax
    mov rax, [rbx + DOC_wtop]
    mov [rip + es_wtop], rax
    mov rax, [rip + es_woff]
    mov [rsp + 8], rax
    mov rax, [rbx + DOC_woff]
    mov [rip + es_woff], rax
    cmp r13, [rip + g_tab_cur]
    je 1f
    mov rdi, r13
    call app_activate_tab
1:  mov [r12 + DOC_scrolly], r14
    mov [r12 + DOC_scrollx], r15
    mov rax, [rsp]
    mov [r12 + DOC_wtop], rax
    mov rax, [rsp + 8]
    mov [r12 + DOC_woff], rax
    mov [rip + es_doc], rbx
    mov rax, [rbx + DOC_id]
    mov [rip + es_docid], rax
    xor dword ptr [rip + es_first], 1
    mov dword ptr [rip + g_reveal], 0
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# es_halves(rect*, out first*, out second*): the two panes of RECT and the divider between them
es_halves:
    M eax, MI_1
    mov r8d, eax                # the divider
    mov eax, [rdi]
    mov [rsi], eax
    mov eax, [rdi + 4]
    mov [rsi + 4], eax
    mov eax, [rdi + 8]
    mov [rsi + 8], eax
    mov eax, [rdi + 12]
    mov [rsi + 12], eax
    mov eax, [rdi]
    mov [rdx], eax
    mov eax, [rdi + 4]
    mov [rdx + 4], eax
    mov eax, [rdi + 8]
    mov [rdx + 8], eax
    mov eax, [rdi + 12]
    mov [rdx + 12], eax
    cmp dword ptr [rip + es_vert], 0
    jne 1f
    mov eax, [rdi + 8]
    sub eax, r8d
    sar eax, 1
    mov [rsi + 8], eax          # first: the left half
    add eax, r8d
    add [rdx], eax              # second: after it and the divider
    sub [rdx + 8], eax
    ret
1:  mov eax, [rdi + 12]
    sub eax, r8d
    sar eax, 1
    mov [rsi + 12], eax
    add eax, r8d
    add [rdx + 4], eax
    sub [rdx + 12], eax
    ret

# es_in(rect*) -> eax 1 when the pointer is in RECT
es_in:
    xor eax, eax
    mov ecx, [rip + g_mx]
    sub ecx, [rdi]
    js 9f
    cmp ecx, [rdi + 8]
    jge 9f
    mov ecx, [rip + g_my]
    sub ecx, [rdi + 4]
    js 9f
    cmp ecx, [rdi + 12]
    jge 9f
    mov eax, 1
9:  ret

# FN edsplit_begin(): see the top
FN edsplit_begin
    PROLOGUE 64
    call es_valid
    test eax, eax
    jz 9f
    call es_text_active
    test eax, eax
    jz 9f
    # [rsp] the editor's area, [rsp + 16] the first pane, [rsp + 32] the second
    lea rsi, [rip + g_editor_rect]
    mov rax, [rsi]
    mov [rsp], rax
    mov rax, [rsi + 8]
    mov [rsp + 8], rax
    mov rdi, rsp
    lea rsi, [rsp + 16]
    lea rdx, [rsp + 32]
    call es_halves
    lea r12, [rsp + 32]         # the other pane
    lea r13, [rsp + 16]         # the keyboard's
    cmp dword ptr [rip + es_first], 0
    je 1f
    xchg r12, r13
1:  # a press in the other pane gives it the keyboard first, so the press is the editor's there
    test dword ptr [rip + g_pressed], (1 << BTN_LEFT) | (1 << BTN_RIGHT)
    jz 2f
    cmp dword ptr [rip + g_active], 0
    jne 2f
    mov rdi, r12
    call es_in
    test eax, eax
    jz 2f
    call es_focus_other
    xchg r12, r13
2:  mov rax, [r12]
    mov [rip + es_rect], rax
    mov rax, [r12 + 8]
    mov [rip + es_rect + 8], rax
    # the other pane: its file and scroll, without the pointer's buttons or a reveal
    mov r14, [rip + g_doc]
    mov rbx, [rip + es_doc]
    mov [rip + g_doc], rbx
    mov rdi, rbx
    call es_scroll_swap
    mov eax, [rip + g_active]
    mov [rsp + 48], eax
    mov eax, [rip + g_mdown]
    mov [rsp + 52], eax
    mov eax, [rip + g_pressed]
    mov [rsp + 56], eax
    mov eax, [rip + g_reveal]
    mov [rsp + 60], eax
    mov dword ptr [rip + g_active], 0
    mov dword ptr [rip + g_mdown], 0
    mov dword ptr [rip + g_pressed], 0
    mov dword ptr [rip + g_reveal], 0
    mov eax, [r12 + 12]
    xor edx, edx
    div dword ptr [rip + g_lh]
    mov rsi, [rbx + DOC_scrolly]
    shr rsi, 8
    lea rsi, [rsi + rax + 2]
    mov rdi, rbx
    call syntax_prepare
    mov edi, [r12]
    mov esi, [r12 + 4]
    mov edx, [r12 + 8]
    mov ecx, [r12 + 12]
    call editor_draw
    mov eax, [rsp + 48]
    mov [rip + g_active], eax
    mov eax, [rsp + 52]
    mov [rip + g_mdown], eax
    mov eax, [rsp + 56]
    mov [rip + g_pressed], eax
    mov eax, [rsp + 60]
    mov [rip + g_reveal], eax
    mov rdi, rbx
    call es_scroll_swap
    mov [rip + g_doc], r14
    # the divider
    mov edi, [rsp + 16]
    mov esi, [rsp + 16 + 4]
    M edx, MI_1
    mov ecx, [rsp + 16 + 12]
    cmp dword ptr [rip + es_vert], 0
    jne 3f
    add edi, [rsp + 16 + 8]
    jmp 4f
3:  add esi, [rsp + 16 + 12]
    mov edx, [rsp + 16 + 8]
    M ecx, MI_1
4:  COLOR r8d, T_BORDER
    call gfx_fill
    # the keyboard's pane is the editor's area from here on
    mov rax, [r13]
    mov [rip + g_editor_rect], rax
    mov rax, [r13 + 8]
    mov [rip + g_editor_rect + 8], rax
9:  EPILOGUE

# split_dir(dir): see the top
split_dir:
    PROLOGUE
    mov ebx, edi
    cmp dword ptr [rip + g_focus], FOCUS_TERMINAL
    jne 1f
    mov edi, ebx
    call term_split
    jmp 9f
1:  call es_text_active
    test eax, eax
    jnz 2f
    lea rdi, [rip + .Lnot_text]
    call app_toast
    jmp 9f
2:  mov r12d, ebx
    shr r12d, 1                 # the axis: 0 left and right, 1 up and down
    mov r13d, ebx
    and r13d, 1                 # toward the second pane (right, down)
    call es_valid
    test eax, eax
    jnz 3f
    # a new split: the file in a second pane on that side, with the keyboard
    mov rax, [rip + g_doc]
    mov [rip + es_doc], rax
    mov rcx, [rax + DOC_id]
    mov [rip + es_docid], rcx
    mov rcx, [rax + DOC_scrolly]
    mov [rip + es_sy], rcx
    mov rcx, [rax + DOC_scrollx]
    mov [rip + es_sx], rcx
    mov rcx, [rax + DOC_wtop]
    mov [rip + es_wtop], rcx
    mov rcx, [rax + DOC_woff]
    mov [rip + es_woff], rcx
    mov [rip + es_vert], r12d
    mov [rip + es_first], r13d
    mov dword ptr [rip + es_on], 1
    jmp 8f
3:  cmp [rip + es_vert], r12d
    jne 4f
    cmp [rip + es_first], r13d
    je 9f                       # the keyboard's pane is on that side already
    call es_focus_other
    jmp 8f
4:  mov [rip + es_vert], r12d   # the other axis: the keyboard's pane goes to that side
    mov [rip + es_first], r13d
8:  mov dword ptr [rip + g_reveal], 1
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

FN cmd_split_left
    mov edi, SD_LEFT
    jmp split_dir
FN cmd_split_right
    mov edi, SD_RIGHT
    jmp split_dir
FN cmd_split_up
    mov edi, SD_UP
    jmp split_dir
FN cmd_split_down
    mov edi, SD_DOWN
    jmp split_dir

# cmd_split_close(): one pane again, the keyboard's (the terminal's, when it has the keyboard)
FN cmd_split_close
    cmp dword ptr [rip + g_focus], FOCUS_TERMINAL
    je term_split_close
    mov dword ptr [rip + es_on], 0
    mov dword ptr [rip + g_dirty], 1
    ret

# FN edsplit_dump(sb): "editor=none" or "editor=side|stacked other=first|second file=NAME", then the
#   terminal's (term_split_dump)
FN edsplit_dump
    PROLOGUE
    mov r15, rdi
    call es_valid
    test eax, eax
    jnz 1f
    mov rdi, r15
    lea rsi, [rip + .Ld_none]
    call sb_push_cstr
    jmp 5f
1:  mov rdi, r15
    lea rsi, [rip + .Ld_side]
    cmp dword ptr [rip + es_vert], 0
    je 2f
    lea rsi, [rip + .Ld_stacked]
2:  call sb_push_cstr
    mov rdi, r15
    lea rsi, [rip + .Ld_second]
    cmp dword ptr [rip + es_first], 0
    je 3f
    lea rsi, [rip + .Ld_first]
3:  call sb_push_cstr
    mov rax, [rip + es_doc]
    mov rsi, [rax + DOC_name]
    test rsi, rsi
    jz 5f
    mov rdi, r15
    call sb_push_cstr
5:  mov rdi, r15
    call term_split_dump
    mov rdi, r15
    mov esi, 10
    call sb_push_byte
    EPILOGUE


c_print_split:
    sub rsp, 8
    call edsplit_dump
    xor eax, eax
    add rsp, 8
    ret

c_print_history:
    sub rsp, 8
    call selhist_dump
    xor eax, eax
    add rsp, 8
    ret

.data
.p2align 3
.globl layout_ctl
layout_ctl:
    .quad .Lc_print_split, c_print_split, .Lc_print_history, c_print_history
    .quad 0, 0

.section .rodata.str, "aMS", @progbits, 1
.Lnot_text: .asciz "Split works on a text file's tab"
.Ld_none: .asciz "editor=none"
.Ld_side: .asciz "editor=side"
.Ld_stacked: .asciz "editor=stacked"
.Ld_first: .asciz " other=first file="
.Ld_second: .asciz " other=second file="
.Lc_print_split: .asciz "print-split"
.Lc_print_history: .asciz "print-history"
