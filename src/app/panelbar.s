# panel bar: a column down the window's left side, as JetBrains IDEs have, that picks what the bottom
# panel's tab strip lists: Debug (the Debugger tab with the sessions run under the debugger), Run (the
# Debugger tab with the runs without it, and the tasks' tabs), Terminal (the shells and the programs
# extensions open), then each other view tab (Problems, Git ...) on its own. What it has chosen
# follows what the panel shows, so a tab revealed anywhere else (a task started, a session begun, a
# view shown) chooses its entry too. It stays while the panel is hidden: an entry opens the panel on
# what is under it, and the lit one (what the open panel shows) hides it again.
#
#   pb_draw(x, y, h) -> eax its width: the column, its clicks (app_render, beside the body)
#   pb_kind_shown(kind) -> eax 1 when a terminal tab of that kind is in the strip now (header_draw)
#   pb_place_shown(id) -> eax 1 when the view tab is in the strip now (places.s)
#   pb_title(PL*) -> rax the title its tab shows: the Debugger tab is Run while it shows runs
#   g_tw_run: the Debugger tab shows the runs without the debugger rather than the debug sessions
#   g_pb_w: its width as last drawn (the sidebar's divider counts from it)
#   pb_dump(sb): "pbar N GROUP x y w h [active]" for each entry as last drawn, then "pbtop N VIEW x y w
#     h [active]" for the top ones (print-debug-toolbar)
#
# At the column's top, as the bottom's entries pick the panel's, entries pick the sidebar's view:
# Explorer, Git (source control, gitview_side_draw), then each extension view declared with
# place = rail (flint-personal), its icon and title from the manifest; the one lit is the sidebar's,
# and it hides the sidebar (side_pick, places.s).

.include "flint.inc"

.equ PB_DEBUG, 0
.equ PB_RUN, 1
.equ PB_TERM, 2
.equ PB_VIEW, 16                # + a view tab's place id
.equ PB_MAX, 3 + PL_MAX
.equ ID_PB, 0x5d4000            # + entry: its button
.equ ID_PB_TOP, 0x5d4f00        # + top entry: Explorer 0, Git 1, then the rail views
.equ PB_TOP_MAX, 2 + 16

.data
.p2align 2
.globl g_tw_run
g_tw_run: .long 0
.globl g_pb_w
g_pb_w: .long 0

.bss
.p2align 3
pb_groups: .zero 4 * PB_MAX     # each entry's group as last drawn
pb_rects: .zero 16 * PB_MAX     # and where: x, y, w, h
pb_n: .long 0
pb_ex: .long 0                  # an entry's x, w and h this frame (pb_button)
pb_ew: .long 0
pb_eh: .long 0
pb_top_rects: .zero 16 * PB_TOP_MAX # the top entries as last drawn: x, y, w, h
pb_top_views: .zero 4 * PB_TOP_MAX  # each one's view: 0 Explorer, 1 Git, 2 + place id a rail view
pb_top_n: .long 0
pb_rail: .zero 4 * PL_MAX           # scratch: the rail views' place ids
pb_ids: .zero 4 * PL_MAX        # scratch: the panel's view tabs

.text

# pb_is_debugger(id) -> eax 1 when the place is the Debugger tab or the Debug Console's (both show the
#   sessions: Debug and Run share them)
pb_is_debugger:
    xor eax, eax
    test edi, edi
    js 9f
    cmp edi, [rip + g_dv_places + 16]
    je 1f
    cmp edi, [rip + g_dv_places + 20]
    jne 9f
1:  mov eax, 1
9:  ret

# pb_lit() -> eax the entry lit: the one chosen while the panel is open, -1 while it is hidden
pb_lit:
    mov eax, -1
    cmp dword ptr [rip + g_term_open], 0
    je 1f
    jmp pb_group
1:  ret

# pb_kind_group(kind) -> eax the entry a terminal tab of that kind is under: a task's is Run's
pb_kind_group:
    mov eax, PB_TERM
    cmp edi, TK_TASK
    jne 1f
    mov eax, PB_RUN
1:  ret

# pb_group() -> eax the entry chosen: the one of what the panel shows
FN pb_group
    PROLOGUE
    mov ebx, [rip + g_panel_cur]
    cmp ebx, -1
    je 2f
    mov edi, ebx
    call pb_is_debugger
    test eax, eax
    jz 1f
    mov eax, [rip + g_tw_run]   # PB_DEBUG or PB_RUN
    EPILOGUE
1:  lea eax, [rbx + PB_VIEW]
    EPILOGUE
2:  call term_cur_kind
    cmp eax, -1
    je 3f
    mov edi, eax
    call pb_kind_group
    EPILOGUE
3:  mov eax, PB_TERM
    EPILOGUE

# pb_strip_run() -> eax 1 when the strip's session tabs are the runs without the debugger, 0 the debug
#   sessions: as the entry chosen says. Under Run that is so whatever the Debugger tab last showed (a
#   task's tab chosen while it showed a debug session: that session is Debug's, not listed with the task)
FN pb_strip_run
    PROLOGUE
    call pb_group
    cmp eax, PB_RUN
    ja 1f
    EPILOGUE                    # PB_DEBUG 0, PB_RUN 1
1:  mov eax, [rip + g_tw_run]
    EPILOGUE

# pb_kind_shown(kind) -> eax 1 when a terminal tab of that kind is in the strip now
FN pb_kind_shown
    PROLOGUE
    call pb_kind_group
    mov ebx, eax
    call pb_group
    cmp eax, ebx
    sete al
    movzx eax, al
    EPILOGUE

# pb_place_shown(id) -> eax 1 when the view tab is in the strip now: the Debugger tab under Debug and
#   Run, any other one under its own entry
FN pb_place_shown
    PROLOGUE
    mov ebx, edi
    call pb_group
    mov r12d, eax
    mov edi, ebx
    call pb_is_debugger
    test eax, eax
    jz 1f
    xor eax, eax
    cmp r12d, PB_RUN
    setbe al
    EPILOGUE
1:  lea ecx, [rbx + PB_VIEW]
    xor eax, eax
    cmp r12d, ecx
    sete al
    EPILOGUE

# pb_title(PL*) -> rax the title its tab shows
FN pb_title
    PROLOGUE
    mov rbx, rdi
    cmp dword ptr [rip + g_tw_run], 0
    je 8f
    mov edi, [rip + g_dv_places + 20]
    call place_at
    cmp rax, rbx
    jne 8f
    lea rax, [rip + .Lt_run]
    EPILOGUE
8:  mov rax, [rbx + PL_title]
    EPILOGUE

# pb_set_run(run): the Debugger tab shows the runs (1) or the debug sessions (0); the session it is on
#   becomes one of those when it is not
FN pb_set_run
    PROLOGUE
    mov [rip + g_tw_run], edi
    mov dword ptr [rip + g_dirty], 1
    call dap_focused
    test rax, rax
    jz 1f
    xor ecx, ecx
    cmp dword ptr [rax + DS_nodebug], 0
    setne cl
    cmp ecx, [rip + g_tw_run]
    je 9f
1:  mov r12d, -1                # one that has not ended first, else one that has
    xor ebx, ebx
2:  cmp ebx, DS_MAX
    jae 4f
    mov edi, ebx
    call dap_slot
    mov ecx, [rax + DS_state]
    cmp ecx, DSS_FREE
    je 3f
    xor edx, edx
    cmp dword ptr [rax + DS_nodebug], 0
    setne dl
    cmp edx, [rip + g_tw_run]
    jne 3f
    cmp ecx, DSS_ENDED
    je 21f
    mov edi, ebx
    call dap_focus_slot
    jmp 9f
21: test r12d, r12d
    jns 3f
    mov r12d, ebx
3:  inc ebx
    jmp 2b
4:  test r12d, r12d
    js 9f
    mov edi, r12d
    call dap_focus_slot
9:  EPILOGUE

# pb_has_runs(run) -> eax 1 when a session of that kind is there (living or over, not freed)
pb_has_runs:
    PROLOGUE
    mov r12d, edi
    xor ebx, ebx
1:  cmp ebx, DS_MAX
    jae 8f
    mov edi, ebx
    inc ebx
    call dap_slot
    cmp dword ptr [rax + DS_state], DSS_FREE
    je 1b
    xor ecx, ecx
    cmp dword ptr [rax + DS_nodebug], 0
    setne cl
    cmp ecx, r12d
    jne 1b
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN pb_toggle_debug(): Debug's entry as clicked (Debug: Show or Hide with the tool window)
FN pb_toggle_debug
    xor edi, edi                # PB_DEBUG
    jmp pb_pick

# pb_pick(group): an entry clicked: the panel shows what is under it; the lit one hides the panel
pb_pick:
    PROLOGUE
    mov ebx, edi
    call pb_lit
    cmp eax, ebx
    jne 0f
    call cmd_toggle_panel
    jmp 9f
0:  cmp ebx, PB_TERM
    je 3f
    ja 4f
    # Debug, Run: the Debugger tab on those sessions; Run without any shows its last task's tab
    cmp ebx, PB_RUN
    jne 1f
    mov edi, 1
    call pb_has_runs
    test eax, eax
    jnz 1f
    mov edi, TK_TASK
    call term_last_of_kind
    test rax, rax
    jz 1f
    mov rdi, rax
    mov esi, 1
    call term_reveal
    jmp 9f
1:  mov edi, ebx
    call pb_set_run
    call dview_reveal
    jmp 9f
3:  # Terminal: the last shell, else the last program an extension opened, else a new shell
    mov edi, TK_SHELL
    call term_last_of_kind
    test rax, rax
    jnz 31f
    mov edi, TK_TERMINAL
    call term_last_of_kind
    test rax, rax
    jnz 31f
    xor edi, edi                # one of Terminal's own, though Run's tabs show now
    call term_new_shell
    jmp 9f
31: mov rdi, rax
    mov esi, 1
    call term_reveal
    jmp 9f
4:  lea edi, [rbx - PB_VIEW]     # a view tab
    mov esi, 1
    call place_show
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# pb_top_list(): pb_top_views and pb_top_n: Explorer, Git, then the rail views as many as fit
pb_top_list:
    PROLOGUE
    mov dword ptr [rip + pb_top_views], 0
    mov dword ptr [rip + pb_top_views + 4], 1
    lea rdi, [rip + pb_rail]
    call places_rail_list
    mov r12d, eax
    mov r13d, 2
    xor ebx, ebx
1:  cmp ebx, r12d
    jae 2f
    cmp r13d, PB_TOP_MAX
    jae 2f
    lea rax, [rip + pb_rail]
    mov eax, [rax + rbx*4]
    add eax, 2
    lea rcx, [rip + pb_top_views]
    mov [rcx + r13*4], eax
    inc r13d
    inc ebx
    jmp 1b
2:  mov [rip + pb_top_n], r13d
    EPILOGUE

# pb_width() -> eax the column's width
FN pb_width
    mov edi, 40
    jmp sc

# pb_draw(x, y, h) -> eax its width: Debug, Run, Terminal, then the other view tabs, each an icon with
#   its name as the tooltip, stacked at the bottom of the column as JetBrains IDEs keep the bottom
#   panel's tool windows, the lit one on the selection's ground
FN pb_draw
    PROLOGUE 64
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    call pb_width
    mov [rsp + 12], eax         # w
    COLOR r8d, T_PANEL
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 12]
    mov ecx, [rsp + 8]
    call gfx_fill
    mov edi, [rsp]              # its edge
    add edi, [rsp + 12]
    M eax, MI_1
    sub edi, eax
    mov esi, [rsp + 4]
    mov edx, eax
    mov ecx, [rsp + 8]
    COLOR r8d, T_BORDER
    call gfx_fill
    # an entry's place in the column: inset MI_4 either side, 32 points high
    M eax, MI_4
    mov ecx, [rsp]
    add ecx, eax
    mov [rip + pb_ex], ecx
    mov edx, [rsp + 12]
    sub edx, eax
    sub edx, eax
    mov [rip + pb_ew], edx
    mov edi, 32
    call sc
    mov [rip + pb_eh], eax
    # the top entries: Explorer, Git, the rail views
    call pb_top_list
    call side_lit
    mov [rsp + 16], eax
    mov r15d, [rsp + 4]
    add r15d, [rip + g_mt + 4*MI_4]
    xor r12d, r12d
5:  cmp r12d, [rip + pb_top_n]
    jae 6f
    mov eax, r12d
    shl eax, 4
    lea rcx, [rip + pb_top_rects]
    add rcx, rax
    mov eax, [rip + pb_ex]
    mov [rcx], eax
    mov [rcx + 4], r15d
    mov eax, [rip + pb_ew]
    mov [rcx + 8], eax
    mov eax, [rip + pb_eh]
    mov [rcx + 12], eax
    lea rax, [rip + pb_top_views]
    mov ebx, [rax + r12*4]      # its view
    cmp ebx, 2
    jae 50f
    lea rax, [rip + pb_top_icons]
    mov edx, [rax + rbx*4]
    lea rax, [rip + pb_top_names]
    mov rcx, [rax + rbx*8]
    jmp 53f
50: lea edi, [rbx - 2]          # a rail view: its place's icon and title
    call place_at
    mov edx, [rax + PL_icon]
    test edx, edx
    jns 54f
    mov edx, IC_PANEL_WIDE
54: mov rcx, [rax + PL_title]
53: xor r8d, r8d
    cmp ebx, [rsp + 16]
    jne 51f
    mov r8d, 1
51: lea edi, [r12 + ID_PB_TOP]
    mov esi, r15d
    call pb_button
    test eax, UB_CLICK
    jz 52f
    mov edi, ebx
    call side_pick
52: add r15d, [rip + pb_eh]
    add r15d, [rip + g_mt + 4*MI_4]
    inc r12d
    jmp 5b
6:  mov [rsp + 56], r15d        # the bottom's entries start under them at the highest
    # the entries: Debug, Run, Terminal, then the view tabs but the debugger's
    mov dword ptr [rip + pb_groups], PB_DEBUG
    mov dword ptr [rip + pb_groups + 4], PB_RUN
    mov dword ptr [rip + pb_groups + 8], PB_TERM
    mov r13d, 3
    call places_panel_count
    mov r14d, eax
    xor ebx, ebx
11: cmp ebx, r14d               # their ids, before anything else lists into the same scratch
    jae 12f
    mov edi, ebx
    call places_panel_nth
    lea rcx, [rip + pb_ids]
    mov [rcx + rbx*4], eax
    inc ebx
    jmp 11b
12: xor ebx, ebx
1:  cmp ebx, r14d
    jae 2f
    cmp r13d, PB_MAX
    jae 2f
    lea rax, [rip + pb_ids]
    mov edi, [rax + rbx*4]
    inc ebx
    push rdi
    push rdi
    call pb_is_debugger
    pop rdi
    pop rdi
    test eax, eax
    jnz 1b
    lea eax, [rdi + PB_VIEW]
    lea rcx, [rip + pb_groups]
    mov [rcx + r13*4], eax
    inc r13d
    jmp 1b
2:  mov [rip + pb_n], r13d
    call pb_lit
    mov [rsp + 16], eax         # the lit one
    mov edi, 32
    call sc
    mov [rsp + 20], eax         # an entry's height
    M ecx, MI_4                 # y: the entries end MI_4 over the bottom, each MI_4 after the one before
    mov eax, [rsp + 20]
    add eax, ecx
    imul eax, [rip + pb_n]
    mov r15d, [rsp + 4]
    add r15d, [rsp + 8]
    sub r15d, eax
    mov eax, [rsp + 56]
    cmp r15d, eax
    cmovl r15d, eax             # no room for all: under the top ones, as many as fit
    xor r12d, r12d
.Lpb_entry:
    cmp r12d, [rip + pb_n]
    jae .Lpb_done
    mov eax, r15d
    add eax, [rsp + 20]
    mov ecx, [rsp + 4]
    add ecx, [rsp + 8]
    cmp eax, ecx
    jg .Lpb_done                # no room left
    lea rax, [rip + pb_groups]
    mov ebx, [rax + r12*4]
    # icon and name
    cmp ebx, PB_DEBUG
    jne 31f
    mov dword ptr [rsp + 24], IC_DBG_BUG
    lea rax, [rip + .Lt_debug]
    jmp 34f
31: cmp ebx, PB_RUN
    jne 32f
    mov dword ptr [rsp + 24], IC_RUN_OUTLINE
    lea rax, [rip + .Lt_run]
    jmp 34f
32: cmp ebx, PB_TERM
    jne 33f
    mov dword ptr [rsp + 24], IC_TERMINAL
    lea rax, [rip + .Lt_term]
    jmp 34f
33: lea edi, [rbx - PB_VIEW]
    call place_at
    mov ecx, [rax + PL_icon]
    test ecx, ecx
    jns 331f
    mov ecx, IC_PANEL_WIDE
331: mov [rsp + 24], ecx
    mov rax, [rax + PL_title]
34: mov [rsp + 32], rax         # its name
    # where (tests), the button, its ground
    M eax, MI_4
    mov ecx, [rsp]
    add ecx, eax
    mov [rsp + 40], ecx         # the entry's x, inset
    mov edx, [rsp + 12]
    sub edx, eax
    sub edx, eax
    mov [rsp + 44], edx         # its w
    mov eax, r12d
    shl eax, 4
    lea rcx, [rip + pb_rects]
    add rcx, rax
    mov edx, [rsp + 40]
    mov [rcx], edx
    mov [rcx + 4], r15d
    mov edx, [rsp + 44]
    mov [rcx + 8], edx
    mov edx, [rsp + 20]
    mov [rcx + 12], edx
    lea edi, [r12 + ID_PB]
    mov esi, r15d
    mov edx, [rsp + 24]
    mov rcx, [rsp + 32]
    xor r8d, r8d
    cmp ebx, [rsp + 16]
    jne 44f
    mov r8d, 1
44: call pb_button
    mov [rsp + 28], eax
    test dword ptr [rsp + 28], UB_CLICK
    jz 45f
    mov edi, ebx
    call pb_pick
45: add r15d, [rsp + 20]
    M eax, MI_4
    add r15d, eax
    inc r12d
    jmp .Lpb_entry
.Lpb_done:
    mov [rip + pb_n], r12d      # the ones drawn
    mov eax, [rsp + 12]
    mov [rip + g_pb_w], eax
    EPILOGUE

# pb_button(id, y, icon, name, lit) -> eax its UB bits: an entry at pb_ex, pb_ew, pb_eh, the lit one on
#   the ground popups give their chosen row (T_ACTIVE), a hovered one on the hover's, its name as the
#   tooltip
pb_button:
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], r8d
    mov [rsp + 16], rcx
    mov esi, [rip + pb_ex]
    mov edx, [rsp + 4]
    mov ecx, [rip + pb_ew]
    mov r8d, [rip + pb_eh]
    call ui_btn
    mov [rsp + 24], eax
    COLOR r9d, T_ACTIVE
    cmp dword ptr [rsp + 12], 0
    jne 1f
    test dword ptr [rsp + 24], UB_HOVER
    jz 2f
    COLOR r9d, T_HOVER
1:  mov edi, [rip + pb_ex]
    mov esi, [rsp + 4]
    mov edx, [rip + pb_ew]
    mov ecx, [rip + pb_eh]
    M r8d, MI_RADIUS
    call gfx_round_rect
2:  COLOR r8d, T_MUTED
    cmp dword ptr [rsp + 12], 0
    je 3f
    COLOR r8d, T_FG
3:  M ecx, MI_20                # the icon, centered
    mov edi, [rsp + 8]
    mov esi, [rip + pb_ew]
    sub esi, ecx
    sar esi, 1
    add esi, [rip + pb_ex]
    mov edx, [rip + pb_eh]
    sub edx, ecx
    sar edx, 1
    add edx, [rsp + 4]
    call icon_draw
    mov edi, [rsp]              # its name as the tooltip
    mov esi, [rip + pb_ex]
    mov edx, [rsp + 4]
    add edx, [rip + pb_eh]
    mov ecx, [rip + pb_ew]
    mov r8d, [rsp + 24]
    mov r9, [rsp + 16]
    call tip_note_text
    mov eax, [rsp + 24]
    EPILOGUE

# pb_dump(sb): "pbar N GROUP x y w h [active]" for each entry as last drawn (GROUP: debug, run,
#   terminal or the view's place name), then "pbtop N VIEW x y w h [active]" (VIEW: explorer, git)
FN pb_dump
    PROLOGUE
    mov r14, rdi
    call pb_lit
    mov r15d, eax
    xor r12d, r12d
1:  cmp r12d, [rip + pb_n]
    jae 9f
    mov rdi, r14
    lea rsi, [rip + .Ld_pbar]
    call sb_push_cstr
    mov rdi, r14
    mov esi, r12d
    call sb_push_u64
    mov rdi, r14
    mov esi, ' '
    call sb_push_byte
    lea rax, [rip + pb_groups]
    mov ebx, [rax + r12*4]
    lea rsi, [rip + .Ld_debug]
    cmp ebx, PB_DEBUG
    je 2f
    lea rsi, [rip + .Ld_run]
    cmp ebx, PB_RUN
    je 2f
    lea rsi, [rip + .Ld_term]
    cmp ebx, PB_TERM
    je 2f
    lea edi, [rbx - PB_VIEW]
    call place_at
    mov rsi, [rax + PL_name]
2:  mov rdi, r14
    call sb_push_cstr
    mov r13d, r12d
    shl r13d, 4
    lea rax, [rip + pb_rects]
    add r13, rax
    xor ecx, ecx
3:  push rcx
    push rcx
    mov rdi, r14
    mov esi, ' '
    call sb_push_byte
    pop rcx
    pop rcx
    push rcx
    push rcx
    mov rdi, r14
    mov esi, [r13 + rcx*4]
    call sb_push_u64
    pop rcx
    pop rcx
    inc ecx
    cmp ecx, 4
    jb 3b
    cmp ebx, r15d
    jne 4f
    mov rdi, r14
    lea rsi, [rip + .Ld_active]
    call sb_push_cstr
4:  mov rdi, r14
    mov esi, 10
    call sb_push_byte
    inc r12d
    jmp 1b
9:  call side_lit               # the top entries
    mov r15d, eax
    xor r12d, r12d
5:  cmp r12d, [rip + pb_top_n]
    jae 8f
    mov rdi, r14
    lea rsi, [rip + .Ld_pbtop]
    call sb_push_cstr
    mov rdi, r14
    mov esi, r12d
    call sb_push_u64
    mov rdi, r14
    mov esi, ' '
    call sb_push_byte
    lea rax, [rip + pb_top_views]
    mov ebx, [rax + r12*4]
    cmp ebx, 2
    jae 51f
    lea rax, [rip + pb_top_keys]
    mov rsi, [rax + rbx*8]
    jmp 52f
51: lea edi, [rbx - 2]          # a rail view: its place's name
    call place_at
    mov rsi, [rax + PL_name]
52: mov rdi, r14
    call sb_push_cstr
    mov r13d, r12d
    shl r13d, 4
    lea rax, [rip + pb_top_rects]
    add r13, rax
    xor ebx, ebx
6:  mov rdi, r14
    mov esi, ' '
    call sb_push_byte
    mov rdi, r14
    mov esi, [r13 + rbx*4]
    call sb_push_u64
    inc ebx
    cmp ebx, 4
    jb 6b
    lea rax, [rip + pb_top_views]
    cmp [rax + r12*4], r15d
    jne 7f
    mov rdi, r14
    lea rsi, [rip + .Ld_active]
    call sb_push_cstr
7:  mov rdi, r14
    mov esi, 10
    call sb_push_byte
    inc r12d
    jmp 5b
8:  EPILOGUE

.section .rodata
.p2align 3
pb_top_names: .quad .Lt_explorer, .Lt_git
pb_top_keys: .quad .Ld_explorer, .Ld_git
pb_top_icons: .long IC_RAIL_FILES, IC_RAIL_GIT
.Lt_explorer: .asciz "Explorer"
.Lt_git: .asciz "Source Control"
.Ld_pbtop: .asciz "pbtop "
.Ld_explorer: .asciz "explorer"
.Ld_git: .asciz "git"
.Lt_debug: .asciz "Debug"
.Lt_run: .asciz "Run"
.Lt_term: .asciz "Terminal"
.Ld_pbar: .asciz "pbar "
.Ld_debug: .asciz "debug"
.Ld_run: .asciz "run"
.Ld_term: .asciz "terminal"
.Ld_active: .asciz " active"
