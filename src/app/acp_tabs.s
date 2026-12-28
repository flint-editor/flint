# The thread list's tabs: Threads | Search | MCP servers | Skills (Search is tab 3, drawn second: agsearch.s); a panel
# too narrow for them shows one dropdown with the open tab's name, which lists them. Threads is the list (agentlist.s) and what the panel
# opens on; the other two are pages of every MCP server and every skill, each with the switch that sets it
# for all threads (a thread's own switches are in its menu: acp_mcp.s, acp_skills.s).
#
#   acp_tabs_cur() -> eax 0 Threads, 1 MCP servers, 2 Skills
#   acp_tabs_set(n)
#   acp_tabs_strip(x, y, w) -> eax its height: the three tabs, the open one filled; a click switches
#   acp_tabs_page(x, y, w, h)  the open tab's page (1 or 2): a row an entry (its name, a line under it, its
#                              switch; a server's "more" button opens its menu), a note, and for servers the
#                              Add server button. The wheel scrolls a page taller than its room
.include "flint.inc"

.equ ID_ACPT, 0x7b4000          # + 0..2 the tabs, + 8 Add server, + 0x100 + 2i a row's switch, + 1 its more

.data
.p2align 3
t_handlers: .quad t_0, t_1, t_2, t_3
labels: .quad .Lt_threads, .Lt_mcp, .Lt_skills, .Lt_search
order: .long 0, 3, 1, 2          # drawn: Threads, Search, MCP servers, Skills
tab_items: .zero 16 * 5          # the dropdown's menu (a narrow panel)
tab_hints: .zero 8 * 5

.bss
.p2align 3
tab: .long 0
scanned: .long 0                # the skills' folders were read for the page shown
pg_x: .long 0
pg_w: .long 0
pg_y: .long 0                   # where the next row goes
pg_scroll: .long 0
pg_content: .long 0             # the page's height as it was drawn last

.text
FN acp_tabs_cur
    mov eax, [rip + tab]
    ret

FN acp_tabs_set
    cmp edi, 3
    ja 1f
    mov [rip + tab], edi
    mov dword ptr [rip + scanned], 0
    mov dword ptr [rip + pg_scroll], 0
    mov dword ptr [rip + g_dirty], 1
1:  ret

t_0:
    xor edi, edi
    jmp acp_tabs_set
t_1:
    mov edi, 1
    jmp acp_tabs_set
t_2:
    mov edi, 2
    jmp acp_tabs_set
t_3:
    mov edi, 3
    jmp acp_tabs_set

FN acp_tabs_strip
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    PM r15d, MI_28
    xor ebx, ebx                # the tabs' room: too wide for the panel, one dropdown instead
    xor r12d, r12d
0:  cmp ebx, 4
    jae 61f
    lea rax, [rip + labels]
    mov r14, [rax + rbx*8]
    mov rdi, r14
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    mov rsi, r14
    call text_width
    add r12d, eax
    add r12d, [rip + g_pmt + 4*MI_10]
    add r12d, [rip + g_pmt + 4*MI_10]
    add r12d, [rip + g_pmt + 4*MI_4]
    inc ebx
    jmp 0b
61: add r12d, [rip + g_pmt + 4*MI_12]
    add r12d, [rip + g_pmt + 4*MI_12]
    cmp r12d, [rsp + 8]
    jle 62f
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    call dropdown
    EPILOGUE
62:
    mov r12d, [rsp]
    add r12d, [rip + g_pmt + 4*MI_12]
    xor ebx, ebx                # the place drawn; r13d the tab there (order)
1:  cmp ebx, 4
    jae 8f
    lea rax, [rip + order]
    mov r13d, [rax + rbx*4]
    lea rax, [rip + labels]
    mov r14, [rax + r13*8]
    mov rdi, r14
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    mov rsi, r14
    call text_width
    add eax, [rip + g_pmt + 4*MI_10]
    add eax, [rip + g_pmt + 4*MI_10]
    mov [rsp + 12], eax         # its width
    mov edi, ID_ACPT
    add edi, r13d
    mov esi, r12d
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8d, r15d
    call ui_hbtn
    mov [rsp + 16], eax
    cmp r13d, [rip + tab]
    jne 2f
    COLOR r9d, T_ACTIVE
    jmp 3f
2:  test dword ptr [rsp + 16], UB_HOVER
    jz 4f
    COLOR r9d, T_HOVER
3:  mov edi, r12d
    mov esi, [rsp + 4]
    mov edx, [rsp + 12]
    mov ecx, r15d
    PM r8d, MI_RADIUS
    call gfx_round_rect
4:  COLOR eax, T_MUTED
    cmp r13d, [rip + tab]
    jne 5f
    COLOR eax, T_FG
5:  push rax
    push rax
    mov rdi, [rip + ag_fsmall]
    mov esi, r12d
    mov edx, [rsp + 16 + 4]
    mov ecx, [rsp + 16 + 12]
    mov r8d, r15d
    mov r9, r14
    call ui_text_center
    add rsp, 16
    test dword ptr [rsp + 16], UB_CLICK
    jz 6f
    mov edi, r13d
    call acp_tabs_set
6:  add r12d, [rsp + 12]
    add r12d, [rip + g_pmt + 4*MI_4]
    inc ebx
    jmp 1b
8:  mov eax, r15d
    add eax, [rip + g_pmt + 4*MI_8]
    EPILOGUE

# dropdown(x, y, w) -> eax its height: the open tab's name and a chevron; a click lists the tabs (a narrow panel)
dropdown:
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    PM r15d, MI_28
    mov eax, [rip + tab]
    lea rcx, [rip + labels]
    mov r14, [rcx + rax*8]
    mov rdi, r14
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    mov rsi, r14
    call text_width
    add eax, [rip + g_pmt + 4*MI_10]
    add eax, [rip + g_pmt + 4*MI_20]
    add eax, [rip + g_pmt + 4*MI_6]
    mov [rsp + 12], eax
    mov r12d, [rsp]
    add r12d, [rip + g_pmt + 4*MI_12]
    mov edi, ID_ACPT + 4
    mov esi, r12d
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8d, r15d
    call ui_hbtn
    mov [rsp + 16], eax
    COLOR r9d, T_ACTIVE
    test dword ptr [rsp + 16], UB_HOVER
    jz 1f
    COLOR r9d, T_HOVER
1:  mov edi, r12d
    mov esi, [rsp + 4]
    mov edx, [rsp + 12]
    mov ecx, r15d
    PM r8d, MI_RADIUS
    call gfx_round_rect
    mov rdi, [rip + ag_fsmall]
    mov esi, r12d
    add esi, [rip + g_pmt + 4*MI_10]
    mov edx, [rsp + 4]
    mov ecx, r15d
    mov r8, r14
    COLOR r9d, T_FG
    call ui_text_c
    add eax, [rip + g_pmt + 4*MI_4]
    mov esi, eax
    PM ecx, MI_12
    mov edx, r15d
    sub edx, ecx
    sar edx, 1
    add edx, [rsp + 4]
    mov edi, IC_CHEV_D
    COLOR r8d, T_MUTED
    call icon_draw
    test dword ptr [rsp + 16], UB_CLICK
    jz 9f
    xor ebx, ebx                # the menu: the tabs in their order, a check at the open one
2:  cmp ebx, 4
    jae 3f
    lea rax, [rip + order]
    mov ecx, [rax + rbx*4]
    lea rax, [rip + labels]
    mov rdx, [rax + rcx*8]
    mov rax, rbx
    shl rax, 4
    lea r8, [rip + tab_items]
    mov [r8 + rax], rdx
    lea rdx, [rip + t_handlers]
    mov rdx, [rdx + rcx*8]
    mov [r8 + rax + 8], rdx
    lea r8, [rip + tab_hints]
    xor edx, edx
    cmp ecx, [rip + tab]
    jne 21f
    lea rdx, [rip + .Lcheck]
21: mov [r8 + rbx*8], rdx
    inc ebx
    jmp 2b
3:  lea rax, [rip + tab_items]
    mov qword ptr [rax + 64], 0
    mov qword ptr [rax + 72], 0
    lea rdi, [rip + tab_items]
    mov esi, r12d
    mov edx, [rsp + 4]
    add edx, r15d
    add edx, [rip + g_pmt + 4*MI_4]
    call ctx_menu_open
    lea rdi, [rip + tab_hints]
    call ctx_menu_hints
9:  mov eax, r15d
    add eax, [rip + g_pmt + 4*MI_8]
    EPILOGUE

# row(name cstr, sub cstr, on, i, more) -> eax 0, 1 its switch was clicked, 2 its "more" button: a row at pg_y,
#   which moves down by its height
row:
    PROLOGUE 48
    mov [rsp], rdi
    mov [rsp + 8], rsi
    mov [rsp + 16], edx
    mov [rsp + 20], ecx
    mov [rsp + 24], r8d
    mov dword ptr [rsp + 28], 0 # the answer
    PM r15d, MI_20              # the band of its name, which the switch is centred in
    add r15d, [rip + g_pmt + 4*MI_8]
    add r15d, [rip + g_pmt + 4*MI_8]
    mov r12d, [rip + pg_x]
    add r12d, [rip + pg_w]
    sub r12d, [rip + g_pmt + 4*MI_16]   # the right edge of what is drawn
    # the switch (the interface's: 34 by 20)
    M eax, MI_20
    add eax, [rip + g_mt + 4*MI_14]
    sub r12d, eax
    mov edi, [rsp + 20]
    add edi, edi
    add edi, ID_ACPT + 0x100
    mov esi, r12d
    M eax, MI_20
    mov edx, r15d
    sub edx, eax
    sar edx, 1
    add edx, [rip + pg_y]
    mov ecx, [rsp + 16]
    call ui_toggle
    test eax, eax
    jz 1f
    mov dword ptr [rsp + 28], 1
1:  cmp dword ptr [rsp + 24], 0 # its "more" button, left of the switch
    je 2f
    PM r13d, MI_28
    sub r12d, r13d
    sub r12d, [rip + g_pmt + 4*MI_6]
    mov edi, [rsp + 20]
    add edi, edi
    add edi, ID_ACPT + 0x101
    mov esi, r12d
    mov edx, r15d
    sub edx, r13d
    sar edx, 1
    add edx, [rip + pg_y]
    mov ecx, r13d
    mov r8d, r13d
    mov r9d, IC_MORE
    call ag_icon_btn
    test eax, UB_CLICK
    jz 2f
    mov dword ptr [rsp + 28], 2
2:  sub r12d, [rip + g_pmt + 4*MI_8]
    sub r12d, [rip + pg_x]
    sub r12d, [rip + g_pmt + 4*MI_16]   # the room of its words
    mov rdi, [rsp]              # its name: muted while it is off
    call strlen
    mov r9, rax
    COLOR r10d, T_FG
    cmp dword ptr [rsp + 16], 0
    jne 3f
    COLOR r10d, T_MUTED
3:  push r12
    push r10
    mov rdi, [rip + ag_fui]
    mov esi, [rip + pg_x]
    add esi, [rip + g_pmt + 4*MI_16]
    mov edx, [rip + pg_y]
    add edx, [rip + g_pmt + 4*MI_8]
    PM ecx, MI_20
    mov r8, [rsp + 16]
    call ui_text_v_fit
    add rsp, 16
    PM r13d, MI_8               # the row's height: the name, the lines under it, room below
    add r13d, [rip + g_pmt + 4*MI_20]
    mov rdi, [rsp + 8]          # what it is for, under the name: wrapped to the room, four lines at most
    test rdi, rdi
    jz 4f
    cmp byte ptr [rdi], 0
    je 4f
    mov rdi, [rip + ag_fsmall]
    mov eax, [rdi + FACE_lineh]
    add eax, [rip + g_pmt + 4*MI_3]
    mov [rsp + 32], eax
    push rax
    push rax
    mov esi, [rip + pg_x]
    add esi, [rip + g_pmt + 4*MI_16]
    mov edx, [rip + pg_y]
    add edx, r13d
    add edx, [rip + g_pmt + 4*MI_2]
    mov ecx, r12d
    mov r8, [rsp + 16 + 8]
    COLOR r9d, T_MUTED
    call para
    add rsp, 16
    imul eax, [rsp + 32]
    add r13d, eax
    add r13d, [rip + g_pmt + 4*MI_2]
4:  add r13d, [rip + g_pmt + 4*MI_10]
    add [rip + pg_y], r13d
    mov eax, [rsp + 28]
    EPILOGUE

# line(cstr): small muted text at pg_y, wrapped to the page's width; pg_y moves down by it
line:
    PROLOGUE 16
    mov rbx, rdi
    mov eax, [rip + g_pmt + 4*MI_6]
    add [rip + pg_y], eax
    mov rdi, [rip + ag_fsmall]
    mov eax, [rdi + FACE_lineh]
    add eax, [rip + g_pmt + 4*MI_3]
    mov [rsp], eax
    push rax
    push rax
    mov esi, [rip + pg_x]
    add esi, [rip + g_pmt + 4*MI_16]
    mov edx, [rip + pg_y]
    mov ecx, [rip + pg_w]
    sub ecx, [rip + g_pmt + 4*MI_32]
    mov r8, rbx
    COLOR r9d, T_MUTED
    call para
    add rsp, 16
    imul eax, [rsp]
    add eax, [rip + g_pmt + 4*MI_8]
    add [rip + pg_y], eax
    EPILOGUE

# para(face, x, y, w, cstr, argb, line height) -> eax its lines (0 without text): the text at x, y broken
#   after words into lines that far apart, four at most (the fourth is cut with "…")
para:
    PROLOGUE 48
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    mov r15, r8
    mov [rsp], r9d
    mov eax, [rbp + 16]
    mov [rsp + 4], eax
    mov dword ptr [rsp + 8], 0
    cmp r14d, 1
    jge 0f
    mov r14d, 1
0:  mov rdi, r15
    call strlen
    mov [rsp + 16], rax         # bytes left
1:  cmp qword ptr [rsp + 16], 0
    je 9f
    inc dword ptr [rsp + 8]
    mov rax, [rsp + 16]         # the last line allowed takes the rest
    mov [rsp + 24], rax
    mov [rsp + 32], rax
    cmp dword ptr [rsp + 8], 4
    jae 2f
    mov rdi, rbx
    mov rsi, r15
    mov rdx, [rsp + 16]
    mov ecx, r14d
    call wrap_one
    mov [rsp + 24], rax
    mov [rsp + 32], rdx
2:  mov r9, [rsp + 24]
    mov ecx, [rsp + 4]
    mov eax, [rsp]
    push r14
    push rax
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    mov r8, r15
    call ui_text_v_fit
    add rsp, 16
    mov rax, [rsp + 32]
    test rax, rax
    jz 9f
    cmp rax, [rsp + 16]
    jae 9f
    add r15, rax
    sub [rsp + 16], rax
    add r13d, [rsp + 4]
    jmp 1b
9:  mov eax, [rsp + 8]
    EPILOGUE

FN acp_tabs_page
    cmp dword ptr [rip + tab], 3     # Search: its own page (agsearch.s)
    je agsearch_page
    PROLOGUE 48
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    call gfx_clip_push
    mov edi, [rsp]              # the wheel, over the page
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call ui_in
    test eax, eax
    jz 1f
    mov eax, [rip + g_scroll_y]
    test eax, eax
    jz 1f
    add [rip + pg_scroll], eax
    mov dword ptr [rip + g_scroll_y], 0
    mov dword ptr [rip + g_dirty], 1
1:  mov eax, [rip + pg_content]
    sub eax, [rsp + 12]
    jns 2f
    xor eax, eax
2:  cmp [rip + pg_scroll], eax
    jle 3f
    mov [rip + pg_scroll], eax
3:  cmp dword ptr [rip + pg_scroll], 0
    jge 4f
    mov dword ptr [rip + pg_scroll], 0
4:  mov eax, [rsp]
    mov [rip + pg_x], eax
    mov eax, [rsp + 8]
    mov [rip + pg_w], eax
    mov eax, [rsp + 4]
    sub eax, [rip + pg_scroll]
    mov [rip + pg_y], eax
    mov [rsp + 16], eax         # where the page begins
    cmp dword ptr [rip + tab], 2
    je .Lpg_skills
    # ---- MCP servers
    xor r12d, r12d
10: call acp_mcp_count
    cmp r12, rax
    jae 13f
    mov rdi, r12
    call acp_mcp_at
    mov r14, rax
    xor r13d, r13d
    cmp dword ptr [r14 + MCS_off], 0
    sete r13b
    mov rdi, [r14 + MCS_name]
    mov rsi, [r14 + MCS_cmd]
    mov edx, r13d
    mov ecx, r12d
    mov r8d, 1
    call row
    cmp eax, 1
    jne 11f
    mov rdi, r12                # its switch: on or off for every thread
    mov esi, r13d
    xor esi, 1
    call acp_mcp_global
    mov dword ptr [rip + g_dirty], 1
    jmp 12f
11: cmp eax, 2
    jne 12f
    mov edi, r12d
    call acp_mcp_row_menu
12: inc r12
    jmp 10b
13: test r12, r12
    jnz 14f
    lea rdi, [rip + .Lno_mcp]
    call line
14: lea rdi, [rip + .Lnote_mcp]
    call line
    # Add server: a button across the page
    mov eax, [rip + g_pmt + 4*MI_4]
    add [rip + pg_y], eax
    mov edi, ID_ACPT + 8
    mov esi, [rip + pg_x]
    add esi, [rip + g_pmt + 4*MI_16]
    mov edx, [rip + pg_y]
    mov ecx, [rip + pg_w]
    sub ecx, [rip + g_pmt + 4*MI_32]
    PM r8d, MI_32
    call ui_hbtn
    mov r13d, eax
    COLOR edi, T_ACCENT
    COLOR esi, T_PANEL
    mov edx, 200
    test r13d, UB_HOVER
    jz 15f
    mov edx, 170
15: call color_mix
    mov r9d, eax
    mov edi, [rip + pg_x]
    add edi, [rip + g_pmt + 4*MI_16]
    mov esi, [rip + pg_y]
    mov edx, [rip + pg_w]
    sub edx, [rip + g_pmt + 4*MI_32]
    PM ecx, MI_32
    PM r8d, MI_RADIUS
    call gfx_round_rect
    COLOR eax, T_FG
    push rax
    push rax
    mov rdi, [rip + ag_fsmall]
    mov esi, [rip + pg_x]
    add esi, [rip + g_pmt + 4*MI_16]
    mov edx, [rip + pg_y]
    mov ecx, [rip + pg_w]
    sub ecx, [rip + g_pmt + 4*MI_32]
    PM r8d, MI_32
    lea r9, [rip + .Ladd]
    call ui_text_center
    add rsp, 16
    mov eax, [rip + g_pmt + 4*MI_40]
    add [rip + pg_y], eax
    test r13d, UB_CLICK
    jz .Lpg_done
    call acp_mcp_ask
    jmp .Lpg_done
    # ---- Skills
.Lpg_skills:
    cmp dword ptr [rip + scanned], 0
    jne 20f
    mov dword ptr [rip + scanned], 1
    call acp_skills_scan
20: xor r12d, r12d
21: call acp_skill_count
    cmp r12, rax
    jae 23f
    mov rdi, r12
    call acp_skill_default
    mov r13d, eax
    mov rdi, r12
    call acp_skill_desc
    mov r14, rax
    mov rdi, r12
    call acp_skill_name
    mov rdi, rax
    mov rsi, r14
    mov edx, r13d
    mov ecx, r12d
    xor r8d, r8d
    call row
    cmp eax, 1
    jne 22f
    mov rdi, r12
    mov esi, r13d
    xor esi, 1
    call acp_skill_global
    mov dword ptr [rip + g_dirty], 1
22: inc r12
    jmp 21b
23: test r12, r12
    jnz 24f
    lea rdi, [rip + .Lno_skills]
    call line
24: lea rdi, [rip + .Lnote_skills]
    call line
.Lpg_done:
    mov eax, [rip + pg_y]
    sub eax, [rsp + 16]
    mov [rip + pg_content], eax
    call gfx_clip_pop
    EPILOGUE

.section .rodata
.Lt_threads: .asciz "Threads"
.Lt_mcp: .asciz "MCP servers"
.Lt_skills: .asciz "Skills"
.Lt_search: .asciz "Search"
.Lcheck: .asciz "\xe2\x9c\x93"
.Ladd: .asciz "+ Add server"
.Lno_mcp: .asciz "No servers yet"
.Lno_skills: .asciz "No skills in ~/.claude/skills or .claude/skills"
.Lnote_mcp: .asciz "On or off for every thread. A thread's menu sets its own."
.Lnote_skills: .asciz "On or off for every thread. A thread's menu sets its own."
