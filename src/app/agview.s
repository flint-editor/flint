# The Agents view: the window laid out around agent sessions instead of files. The session list on the left
# (the agents panel, which shows its list while a conversation tab hosts the view), the hosting conversation
# tab in the centre (its thread, or a new draft: the Home composer), and on the right what the agent changed
# (the files, the chosen one's diff, Keep all and Reject all). The IDE view is the window as it always was;
# the titlebar's switcher (Agents | IDE) and View: Toggle Agents View move between them. Nothing is closed
# when the view changes: the conversation the centre showed is an editor tab in the IDE view.
#
# The Agents view reuses the window's slots: the sidebar's place shows the list, the agents panel's place the
# changes, the editor column the conversation (no tab strip), so the dividers, Toggle Sidebar and Toggle
# Agents Panel act on them as before. The panel bar is not drawn.
#
#   g_agview                         1 while the window shows the Agents view
#   agview_set(on)                   into the Agents view (a conversation tab hosts: the latest, or a draft) or out
#   cmd_toggle_agents_view()         View: Toggle Agents View
#   agview_frame()                   app_render, before the layout: [ui] agents_view at the first frame (unless
#                                    a page such as Settings was asked for before it); a tab
#                                    that is not a conversation's becoming active ends the view (a file opened
#                                    from the thread shows in the IDE view), the hosting tab closed brings
#                                    another conversation or a draft
#   agview_page() -> eax             1 while a tab that is not a conversation's is open (a file opened from
#                                    the thread or the Files pane, Show log's page, a plan): the view stays
#                                    and its centre shows the tabs under their strip, the thread one of them;
#                                    the last of them closed, the conversation alone is back
#   agview_center(x, y, w, h)        the editor column's place: the active conversation tab
#   agview_changes(x, y, w, h)       the agents panel's place: what the viewed conversation's agent changed
#   agview_switch(x, y, h) -> eax    the titlebar's switcher, its width
#   agview_pane(n)                   the right pane's tab: 0 Changes, 1 Files (the project's tree)
#   agview_dump(sb)                  print-agview: "agview on|off agenttab=N changes=N sel=N side=N hosting=N
#                                    files=N thread=W" (files: the pane shows the files; thread: its width)
.include "flint.inc"

.equ ID_AV, 0x7e0000          # (0x7a0000 is ID_SP's)
.equ ID_AV_SWITCH, ID_AV + 1
.equ ID_AV_REVIEW, ID_AV + 2
.equ ID_AV_KEEP, ID_AV + 3
.equ ID_AV_REJECT, ID_AV + 4
.equ ID_AV_ROW, ID_AV + 0x100   # + change
.equ ID_AV_LINE, ID_AV + 0x1000 # + diff line (& 0xfff)
.equ ID_AV_SEND, ID_AV + 5
.equ ID_AV_TAB_CH, ID_AV + 6    # the pane's two tabs
.equ ID_AV_TAB_FILES, ID_AV + 7
.equ ROWS_MAX, 10               # file rows the pane lists at most (then "N more")
.equ REBUILD_MS, 1000           # the chosen file's diff is read again at most this often

.bss
.globl g_agview
g_agview: .long 0
av_started: .long 0             # the first frame applied [ui] agents_view
av_side: .long 0                # g_show_side and g_show_agents before the view, put back after it
av_agents: .long 0
av_files: .long 0               # the right pane shows the project's files (1), not the changes
av_fail: .long 0                # no conversation tab could be opened: not asked again until the view is
.p2align 3
av_made: .quad 0                # the TAB_flags of the conversation tab the view opened itself (closed when it
                                #   ends), 0: it hosts one that was there before
.p2align 3
av_ntabs: .quad 0               # the tabs at the last frame (one closed: the hosting tab went)
av_sel: .quad 0                 # the change whose diff shows
av_scroll: .long 0
av_pad: .long 0
av_key_as: .quad 0              # what the diff in av_dsb was made from
av_key_t: .quad 0
av_dsb: .zero SB_SIZE
av_tsb: .zero SB_SIZE
av_items: .zero 16 * 4
av_hints: .zero 8 * 4
av_icons: .zero 4 * 4

.data
.p2align 3
av_prev: .quad -1               # the tab active before the view
av_key_i: .quad -1
av_key_n: .quad -1

.text

# FN cmd_toggle_agents_view()
FN cmd_toggle_agents_view
    sub rsp, 8
    xor edi, edi
    cmp dword ptr [rip + g_agview], 0
    sete dil
    call agview_set
    add rsp, 8
    ret

# menu handlers
av_on:
    sub rsp, 8
    mov edi, 1
    call agview_set
    add rsp, 8
    ret
av_off:
    sub rsp, 8
    xor edi, edi
    call agview_set
    add rsp, 8
    ret

# cur_agent() -> eax 1 when the active tab is a conversation tab
cur_agent:
    xor eax, eax
    mov rcx, [rip + g_tab_cur]
    test rcx, rcx
    js 9f
    cmp rcx, [rip + g_tabs + VEC_len]
    jae 9f
    imul rcx, rcx, TAB_SIZE
    add rcx, [rip + g_tabs + VEC_ptr]
    cmp qword ptr [rcx + TAB_kind], TAB_AGENT
    jne 9f
    mov eax, 1
9:  ret

# FN agview_page() -> eax 1 when a tab that is not a conversation's is open (a file, the log, a page): the
#   centre then shows the tabs with their strip, the thread one of them (keeps rdi, rsi, rdx, rcx)
FN agview_page
    xor eax, eax
    mov r8, [rip + g_tabs + VEC_ptr]
    mov r9, [rip + g_tabs + VEC_len]
1:  test r9, r9
    jz 9f
    cmp qword ptr [r8 + TAB_kind], TAB_AGENT
    jne 2f
    add r8, TAB_SIZE
    dec r9
    jmp 1b
2:  mov eax, 1
9:  ret

# host(): a conversation tab hosts: the active one, else the last in the strip, else the panel's
#   conversation, else a new draft
host:
    PROLOGUE
    call cur_agent
    test eax, eax
    jnz 9f
    mov rbx, [rip + g_tabs + VEC_len]
1:  test rbx, rbx
    jz 3f
    dec rbx
    imul rax, rbx, TAB_SIZE
    add rax, [rip + g_tabs + VEC_ptr]
    cmp qword ptr [rax + TAB_kind], TAB_AGENT
    jne 1b
    mov rdi, rbx
    call app_activate_tab
    call agtab_sync
    jmp 9f
3:  cmp dword ptr [rip + av_fail], 0
    jne 9f
    call agents_viewed          # the conversation the panel shows, else a new draft
    test rax, rax
    jz 4f
    mov rdi, rax
    mov esi, [rax + AS_kind]
    call agtab_open
    test rax, rax
    jns 5f
4:  call agtab_open_draft
    test rax, rax
    jns 5f
    mov dword ptr [rip + av_fail], 1
    jmp 9f
5:  imul rax, rax, TAB_SIZE     # the view's own: it goes when the view ends
    add rax, [rip + g_tabs + VEC_ptr]
    mov rax, [rax + TAB_flags]
    mov [rip + av_made], rax
9:  mov rax, [rip + g_tabs + VEC_len]
    mov [rip + av_ntabs], rax
    EPILOGUE

# close_made(): the conversation tab the view opened itself closes (its conversation goes back to the panel)
close_made:
    PROLOGUE
    mov r12, [rip + av_made]
    mov qword ptr [rip + av_made], 0
    test r12, r12
    jz 9f
    xor ebx, ebx
1:  cmp rbx, [rip + g_tabs + VEC_len]
    jae 9f
    imul rax, rbx, TAB_SIZE
    add rax, [rip + g_tabs + VEC_ptr]
    cmp qword ptr [rax + TAB_kind], TAB_AGENT
    jne 2f
    cmp [rax + TAB_flags], r12
    jne 2f
    mov rdi, rbx
    call app_close_tab_now
    jmp 9f
2:  inc rbx
    jmp 1b
9:  EPILOGUE

# leave(): out of the view, the panels as they were; the active tab stays
leave:
    mov dword ptr [rip + g_agview], 0
    mov eax, [rip + av_side]
    mov [rip + g_show_side], eax
    mov eax, [rip + av_agents]
    mov [rip + g_show_agents], eax
    mov dword ptr [rip + g_dirty], 1
    ret

# FN agview_set(on)
FN agview_set
    PROLOGUE
    mov eax, edi
    test eax, eax
    jz 77f
    cmp dword ptr [rip + cfg_ai], 0     # [ai] enabled off: no Agents view
    je 9f
77:
    cmp eax, [rip + g_agview]
    je 9f
    test eax, eax
    jz 5f
    mov dword ptr [rip + g_agview], 1
    mov dword ptr [rip + av_fail], 0
    mov qword ptr [rip + av_made], 0
    mov eax, [rip + g_show_side]
    mov [rip + av_side], eax
    mov eax, [rip + g_show_agents]
    mov [rip + av_agents], eax
    mov dword ptr [rip + g_show_side], 1
    mov dword ptr [rip + g_show_agents], 1
    mov rax, [rip + g_tab_cur]
    mov [rip + av_prev], rax
    mov qword ptr [rip + av_sel], 0
    mov dword ptr [rip + av_scroll], 0
    call host
    jmp 8f
5:  call leave
    mov rdi, [rip + av_prev]    # the tab that was active before, when it is still there
    test rdi, rdi
    js 7f
    cmp rdi, [rip + g_tabs + VEC_len]
    jae 7f
    call app_activate_tab
7:  call close_made             # and the conversation tab the view opened goes
8:  mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# ai_off_tabs(): the conversation tabs close
ai_off_tabs:
    PROLOGUE
    mov rbx, [rip + g_tabs + VEC_len]
1:  test rbx, rbx
    jz 9f
    dec rbx
    imul rax, rbx, TAB_SIZE
    add rax, [rip + g_tabs + VEC_ptr]
    cmp qword ptr [rax + TAB_kind], TAB_AGENT
    jne 1b
    mov rdi, rbx
    call app_close_tab_now
    jmp 1b
9:  EPILOGUE

# FN agview_frame()
FN agview_frame
    PROLOGUE
    cmp dword ptr [rip + cfg_ai], 0     # [ai] enabled off: the view and the conversation tabs go
    jne 77f
    xor edi, edi
    call agview_set
    call ai_off_tabs
    EPILOGUE
77:
    cmp dword ptr [rip + av_started], 0
    jne 1f
    mov dword ptr [rip + av_started], 1
    cmp dword ptr [rip + cfg_agview], 0
    je 1f
    mov rcx, [rip + g_tab_cur]  # a page asked for before the first frame (Settings, Extensions...) stays
    test rcx, rcx
    js 0f
    cmp rcx, [rip + g_tabs + VEC_len]
    jae 0f
    imul rcx, rcx, TAB_SIZE
    add rcx, [rip + g_tabs + VEC_ptr]
    mov rax, [rcx + TAB_kind]
    cmp rax, TAB_DOC
    je 0f
    cmp rax, TAB_AGENT
    jne 1f
0:  mov edi, 1
    call agview_set
1:  cmp dword ptr [rip + g_agview], 0
    je 9f
    call cur_agent
    test eax, eax
    jnz 8f
    call agview_page            # a file, the log, a page: a tab in the view's centre
    test eax, eax
    jnz 8f
    mov rax, [rip + g_tabs + VEC_len]
    cmp rax, [rip + av_ntabs]
    jb 2f                       # a tab closed (the hosting one): another conversation, or a draft
    cmp dword ptr [rip + av_fail], 0
    jne 8f                      # (no draft could be opened: the centre says so)
    call leave                  # another tab came forward (a file opened): it shows in the IDE view, and the
    call close_made             #   conversation tab the view opened goes
    jmp 8f
2:  call host
8:  mov rax, [rip + g_tabs + VEC_len]
    mov [rip + av_ntabs], rax
9:  EPILOGUE

# FN agview_center(x, y, w, h)
FN agview_center
    PROLOGUE 16
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    call cur_agent
    test eax, eax
    jz 5f
    mov rdi, [rip + g_tab_cur]
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 12]
    call agtab_draw
    EPILOGUE
5:  mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    COLOR r8d, T_BG
    call gfx_fill
    lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 12]
    COLOR eax, T_MUTED
    push rax
    push rax
    lea r9, [rip + .Lno_tab]
    call ui_text_center
    add rsp, 16
    EPILOGUE

# num(prefix cstr or 0, n) -> rax cstr in av_tsb: the prefix then n
num:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rip + av_tsb]
    call sb_clear
    test rbx, rbx
    jz 1f
    lea rdi, [rip + av_tsb]
    mov rsi, rbx
    call sb_push_cstr
1:  lea rdi, [rip + av_tsb]
    mov rsi, r12
    call sb_push_u64
    lea rdi, [rip + av_tsb]
    xor esi, esi
    call sb_push_byte
    mov rax, [rip + av_tsb + SB_ptr]
    EPILOGUE

# sb_pop_nul_push(sb=av_tsb, cstr): the cstr after av_tsb's text (its NUL moved past it)
sb_pop_nul_push:
    PROLOGUE
    mov rbx, rsi
    dec qword ptr [rip + av_tsb + SB_len]
    lea rdi, [rip + av_tsb]
    mov rsi, rbx
    call sb_push_cstr
    lea rdi, [rip + av_tsb]
    xor esi, esi
    call sb_push_byte
    EPILOGUE

# build(AS*, i): av_dsb holds change i's diff (read again when the change or its counts moved, or a second on)
build:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rbx
    mov rsi, r12
    call acp_change_at
    test rax, rax
    jz 8f
    mov rdi, rax
    call acp_change_counts
    shl rax, 32
    or rax, rdx
    mov r13, rax
    call time_ms
    mov r14, rax
    cmp rbx, [rip + av_key_as]
    jne 1f
    cmp r12, [rip + av_key_i]
    jne 1f
    cmp r13, [rip + av_key_n]
    jne 1f
    mov rax, r14
    sub rax, [rip + av_key_t]
    cmp rax, REBUILD_MS
    jb 9f
1:  cmp rbx, [rip + av_key_as]  # another file: from its top
    jne 2f
    cmp r12, [rip + av_key_i]
    je 3f
2:  mov dword ptr [rip + av_scroll], 0
3:  mov [rip + av_key_as], rbx
    mov [rip + av_key_i], r12
    mov [rip + av_key_n], r13
    mov [rip + av_key_t], r14
    mov rdi, rbx
    mov rsi, r12
    lea rdx, [rip + av_dsb]
    call acp_change_unified
    jmp 9f
8:  lea rdi, [rip + av_dsb]
    call sb_clear
    mov qword ptr [rip + av_key_as], 0
9:  EPILOGUE

# FN agview_pane(n): the right pane's tab: 0 Changes, 1 Files
FN agview_pane
    xor eax, eax
    test edi, edi
    setnz al
    mov [rip + av_files], eax
    mov dword ptr [rip + g_dirty], 1
    ret

# htab(id, x, y, h, label, chosen) -> eax its right edge, edx 1 when it was clicked: a word of the pane's
#   header that is a tab: the chosen one in the text's colour with the accent's line under it, the other muted
htab:
    PROLOGUE 48
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov rbx, r8
    mov [rsp + 16], r9d
    mov rdi, rbx
    call strlen
    mov rdx, rax
    lea rdi, [rip + g_face_ui]
    mov rsi, rbx
    call text_width
    mov [rsp + 20], eax
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 20]
    mov r8d, [rsp + 12]
    call ui_btn
    mov [rsp + 24], eax
    COLOR r9d, T_FG
    cmp dword ptr [rsp + 16], 0
    jne 2f
    test dword ptr [rsp + 24], UB_HOVER
    jnz 2f
    COLOR r9d, T_MUTED
2:  lea rdi, [rip + g_face_ui]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    mov r8, rbx
    call ui_text_c
    cmp dword ptr [rsp + 16], 0
    je 3f
    mov edi, [rsp + 4]
    mov esi, [rsp + 8]
    add esi, [rsp + 12]
    sub esi, [rip + g_mt + 4*MI_2]
    mov edx, [rsp + 20]
    M ecx, MI_2
    COLOR r8d, T_ACCENT
    call gfx_fill
3:  mov eax, [rsp + 4]
    add eax, [rsp + 20]
    xor edx, edx
    test dword ptr [rsp + 24], UB_CLICK
    setnz dl
    EPILOGUE

# btn(id, x, y, w, h, label, filled) -> eax UB bits: a rounded button, the accent's when filled
btn:
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov [rsp + 16], r8d
    mov rbx, r9
    mov eax, [rbp + 16]
    mov [rsp + 20], eax
    call ui_btn
    mov [rsp + 24], eax
    COLOR r9d, T_INPUT
    cmp dword ptr [rsp + 20], 0
    je 1f
    COLOR r9d, T_ACCENT
    jmp 2f
1:  test dword ptr [rsp + 24], UB_HOVER
    jz 2f
    COLOR r9d, T_HOVER
2:  mov edi, [rsp + 4]
    mov esi, [rsp + 8]
    mov edx, [rsp + 12]
    mov ecx, [rsp + 16]
    M r8d, MI_6
    call gfx_round_rect
    cmp dword ptr [rsp + 20], 0
    jne 3f
    mov edi, [rsp + 4]          # an outline round the plain one
    mov esi, [rsp + 8]
    mov edx, [rsp + 12]
    mov ecx, [rsp + 16]
    COLOR r8d, T_BORDER
    call av_frame
3:  COLOR eax, T_FG
    cmp dword ptr [rsp + 20], 0
    je 4f
    COLOR eax, T_ACCENT_FG
4:  lea rdi, [rip + g_face_small]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    mov r8d, [rsp + 16]
    push rax
    push rax
    mov r9, rbx
    call ui_text_center
    add rsp, 16
    mov eax, [rsp + 24]
    EPILOGUE

# av_frame(x, y, w, h, argb): a one-pixel frame
av_frame:
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov [rsp + 16], r8d
    M ecx, MI_1
    call gfx_fill               # top
    mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, [rsp + 12]
    sub esi, [rip + g_mt + 4*MI_1]
    mov edx, [rsp + 8]
    M ecx, MI_1
    mov r8d, [rsp + 16]
    call gfx_fill               # bottom
    mov edi, [rsp]
    mov esi, [rsp + 4]
    M edx, MI_1
    mov ecx, [rsp + 12]
    mov r8d, [rsp + 16]
    call gfx_fill               # left
    mov edi, [rsp]
    add edi, [rsp + 8]
    sub edi, [rip + g_mt + 4*MI_1]
    mov esi, [rsp + 4]
    M edx, MI_1
    mov ecx, [rsp + 12]
    mov r8d, [rsp + 16]
    call gfx_fill               # right
    EPILOGUE

# vscmp(a, b) -> eax 1 when the cstrs are equal
vscmp:
1:  movzx eax, byte ptr [rdi]
    cmp al, [rsi]
    jne 8f
    inc rdi
    inc rsi
    test eax, eax
    jnz 1b
    mov eax, 1
    ret
8:  xor eax, eax
    ret

# comments(path or 0) -> eax the box's comments for the agent (on that file, or all): what Send takes
comments:
    PROLOGUE
    mov rbx, rdi
    xor r15d, r15d
    call agatt_box
    test rax, rax
    jz 9f
    mov r12, rax
    mov rdi, rax
    call agatt_count
    mov r13, rax
    xor r14d, r14d
1:  cmp r14, r13
    jae 9f
    mov rdi, r12
    mov rsi, r14
    inc r14
    call agatt_part
    cmp dword ptr [rax + MP_kind], MPK_COMMENT
    jne 1b
    test rbx, rbx
    jz 2f
    mov rdi, [rax + MP_path]
    test rdi, rdi
    jz 1b
    mov rsi, rbx
    call vscmp
    test eax, eax
    jz 1b
2:  inc r15d
    jmp 1b
9:  mov eax, r15d
    EPILOGUE

# FN agview_changes(x, y, w, h). Locals: [rsp] x, +4 y, +8 w, +12 h, +16 header h, +20 row y, +24 row h,
#   +28 footer y, +32 rows shown, +36 i, +40 line h, +44 the diff's top, +48 scratch, +52 bits, +56 scratch
FN agview_changes
    PROLOGUE 96
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    COLOR r8d, T_PANEL
    call gfx_fill
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call gfx_clip_push
    call agents_viewed
    mov r15, rax                # the conversation, or 0
    xor r14d, r14d              # its changes
    test r15, r15
    jz 1f
    mov rdi, r15
    call acp_changes_count
    mov r14, rax
1:  M eax, MI_48
    mov [rsp + 16], eax
    # header: the pane's tabs, "Changes" with the count and "Files"; Review
    mov edi, ID_AV_TAB_CH
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 16]
    lea r8, [rip + .Ltitle]
    xor r9d, r9d
    cmp dword ptr [rip + av_files], 0
    sete r9b
    call htab
    mov [rsp + 48], eax
    test edx, edx
    jz 81f
    xor edi, edi
    call agview_pane
81: test r14, r14
    jz 82f
    xor edi, edi
    mov rsi, r14
    call num
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 48]
    add esi, [rip + g_mt + 4*MI_6]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 16]
    COLOR r9d, T_MUTED
    call ui_text_c
    mov [rsp + 48], eax
82: mov edi, ID_AV_TAB_FILES
    mov esi, [rsp + 48]
    add esi, [rip + g_mt + 4*MI_20]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 16]
    lea r8, [rip + .Lfiles]
    mov r9d, [rip + av_files]
    call htab
    test edx, edx
    jz 83f
    mov edi, 1
    call agview_pane
83: cmp dword ptr [rip + av_files], 0
    je 84f
    mov edi, [rsp]              # Files: the project's tree under the header (a file opens in the IDE view)
    mov esi, [rsp + 4]
    add esi, [rsp + 16]
    sub esi, [rip + g_mt + 4*MI_1]
    mov edx, [rsp + 8]
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    xor edi, edi
    mov esi, [rsp]
    mov edx, [rsp + 4]
    add edx, [rsp + 16]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 12]
    sub r8d, [rsp + 16]
    call explorer_body_draw
    jmp 99f
84: test r14, r14
    jz 2f
    lea rdi, [rip + .Lreview]   # Review: the Git Changes (or Agent changes) tab, in the IDE view
    call strlen
    mov rdx, rax
    lea rdi, [rip + g_face_small]
    lea rsi, [rip + .Lreview]
    call text_width
    add eax, [rip + g_mt + 4*MI_20]
    mov ecx, eax
    mov esi, [rsp]
    add esi, [rsp + 8]
    sub esi, [rip + g_mt + 4*MI_12]
    sub esi, ecx
    M r8d, MI_28
    mov edx, [rsp + 16]
    sub edx, r8d
    sar edx, 1
    add edx, [rsp + 4]
    mov edi, ID_AV_REVIEW
    lea r9, [rip + .Lreview]
    push 0
    push 0
    call btn
    add rsp, 16
    test eax, UB_CLICK
    jz 2f
    xor edi, edi
    call agview_set
    mov rdi, r15
    mov rsi, [rip + av_sel]
    call acp_change_open
    jmp 99f
2:  mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, [rsp + 16]
    sub esi, [rip + g_mt + 4*MI_1]
    mov edx, [rsp + 8]
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    test r14, r14
    jnz 3f
    lea rdi, [rip + g_face_small]   # nothing changed (yet)
    mov esi, [rsp]
    mov edx, [rsp + 4]
    add edx, [rsp + 16]
    mov ecx, [rsp + 8]
    M r8d, MI_64
    COLOR eax, T_MUTED
    push rax
    push rax
    lea r9, [rip + .Lnone]
    test r15, r15
    jnz 21f
    lea r9, [rip + .Lnoconv]
21: call ui_text_center_wrap    # the pane can be narrower than the sentence
    add rsp, 16
    jmp 99f
3:  cmp [rip + av_sel], r14     # the chosen change, within the list
    jb 31f
    mov qword ptr [rip + av_sel], 0
31: # the files: a row each
    M eax, MI_28
    mov [rsp + 24], eax
    mov eax, [rsp + 4]
    add eax, [rsp + 16]
    add eax, [rip + g_mt + 4*MI_6]
    mov [rsp + 20], eax
    mov eax, r14d
    cmp eax, ROWS_MAX
    jbe 32f
    mov eax, ROWS_MAX
32: mov [rsp + 32], eax
    mov dword ptr [rsp + 36], 0
.Lrow:
    mov eax, [rsp + 36]
    cmp eax, [rsp + 32]
    jae .Lrows_done
    mov rdi, r15
    movsxd rsi, dword ptr [rsp + 36]
    call acp_change_at
    test rax, rax
    jz .Lrows_done
    mov rbx, rax                # ACH
    mov r12, rdx                # its path as shown
    mov edi, [rsp + 36]
    add edi, ID_AV_ROW
    mov esi, [rsp]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 24]
    call ui_btn
    mov [rsp + 52], eax
    test eax, UB_CLICK
    jz 4f
    movsxd rax, dword ptr [rsp + 36]
    mov [rip + av_sel], rax
    mov dword ptr [rip + g_dirty], 1
4:  movsxd rax, dword ptr [rsp + 36]
    COLOR r8d, T_ACTIVE
    cmp rax, [rip + av_sel]
    je 41f
    test dword ptr [rsp + 52], UB_HOVER
    jz 42f
    COLOR r8d, T_HOVER
41: mov edi, [rsp]
    add edi, [rip + g_mt + 4*MI_6]
    mov esi, [rsp + 20]
    mov edx, [rsp + 8]
    sub edx, [rip + g_mt + 4*MI_12]
    mov ecx, [rsp + 24]
    mov r9d, r8d
    M r8d, MI_4
    call gfx_round_rect
42: mov rdi, rbx                # A (made) or M, in the git colours
    call acp_change_is_new
    lea r8, [rip + .Lmod]
    COLOR r9d, T_GIT_MOD
    test eax, eax
    jz 43f
    lea r8, [rip + .Lnew]
    COLOR r9d, T_GIT_ADD
43: lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    call ui_text_c
    # the counts at the right: "+A" then "-D"
    mov rdi, rbx
    call acp_change_counts
    mov [rsp + 48], eax
    mov [rsp + 56], edx
    mov eax, [rsp]
    add eax, [rsp + 8]
    sub eax, [rip + g_mt + 4*MI_16]
    mov r13d, eax               # the right edge left of what is drawn
    cmp dword ptr [rsp + 56], 0
    je 44f
    lea rdi, [rip + .Lminus]
    movsxd rsi, dword ptr [rsp + 56]
    call num
    mov rbx, rax
    mov rdi, rax
    call strlen
    mov rdx, rax
    lea rdi, [rip + g_face_small]
    mov rsi, rbx
    call text_width
    sub r13d, eax
    lea rdi, [rip + g_face_small]
    mov esi, r13d
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    mov r8, rbx
    COLOR r9d, T_GIT_DEL
    call ui_text_c
    sub r13d, [rip + g_mt + 4*MI_6]
44: cmp dword ptr [rsp + 48], 0
    je 45f
    lea rdi, [rip + .Lplus]
    movsxd rsi, dword ptr [rsp + 48]
    call num
    mov rbx, rax
    mov rdi, rax
    call strlen
    mov rdx, rax
    lea rdi, [rip + g_face_small]
    mov rsi, rbx
    call text_width
    sub r13d, eax
    lea rdi, [rip + g_face_small]
    mov esi, r13d
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    mov r8, rbx
    COLOR r9d, T_GIT_ADD
    call ui_text_c
45: mov rdi, r15                # comments left on this file (agentcomment.s chips): a pencil and how many
    movsxd rsi, dword ptr [rsp + 36]
    call acp_change_at
    test rax, rax
    jz 451f
    mov rdi, [rax + ACH_path]
    call comments
    test eax, eax
    jz 451f
    xor edi, edi
    mov esi, eax
    call num
    mov rbx, rax
    mov rdi, rax
    call strlen
    mov rdx, rax
    lea rdi, [rip + g_face_small]
    mov rsi, rbx
    call text_width
    sub r13d, eax
    lea rdi, [rip + g_face_small]
    mov esi, r13d
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    mov r8, rbx
    COLOR r9d, T_ACCENT
    call ui_text_c
    M eax, MI_16
    sub r13d, eax
    mov edi, IC_EDIT
    mov esi, r13d
    mov edx, [rsp + 20]
    M ecx, MI_14
    mov r8d, [rsp + 24]
    COLOR r9d, T_ACCENT
    call ui_icon_center
    sub r13d, [rip + g_mt + 4*MI_8]
451: # the path, cut with "…" before the counts
    mov rdi, r12
    call strlen
    mov r8, rax
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    add esi, [rip + g_mt + 4*MI_20]
    mov eax, r13d
    sub eax, esi
    sub eax, [rip + g_mt + 4*MI_8]
    jle 46f
    mov [rsp + 48], eax
    mov edx, [rsp + 24]         # the baseline, centred in the row
    sub edx, [rip + g_face_small + FACE_lineh]
    sar edx, 1
    add edx, [rsp + 20]
    add edx, [rip + g_face_small + FACE_ascent]
    lea rdi, [rip + g_face_small]
    mov rcx, r12
    COLOR r9d, T_FG
    mov eax, [rsp + 48]
    push rax
    push rax
    call text_draw_fit
    add rsp, 16
46: mov eax, [rsp + 24]
    add [rsp + 20], eax
    inc dword ptr [rsp + 36]
    jmp .Lrow
.Lrows_done:
    cmp r14, ROWS_MAX           # "N more"
    jbe 5f
    lea rdi, [rip + .Lmore]
    mov rsi, r14
    sub rsi, ROWS_MAX
    call num
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    COLOR r9d, T_MUTED
    call ui_text_c
    mov eax, [rsp + 24]
    add [rsp + 20], eax
5:  mov eax, [rip + g_mt + 4*MI_6]
    add [rsp + 20], eax
    mov edi, [rsp]
    mov esi, [rsp + 20]
    mov edx, [rsp + 8]
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    # the footer: Send N comments (when the box has some), then Reject all, Keep all
    xor edi, edi
    call comments
    mov [rsp + 76], eax
    M eax, MI_32
    add eax, [rip + g_mt + 4*MI_12]
    add eax, [rip + g_mt + 4*MI_12]
    cmp dword ptr [rsp + 76], 0
    je 59f
    add eax, [rip + g_mt + 4*MI_32]
    add eax, [rip + g_mt + 4*MI_8]
59: mov ecx, [rsp + 4]
    add ecx, [rsp + 12]
    sub ecx, eax
    mov [rsp + 28], ecx
    mov edi, [rsp]
    mov esi, ecx
    mov edx, [rsp + 8]
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    cmp dword ptr [rsp + 76], 0
    je 58f
    lea rdi, [rip + .Lsend1]    # "Send N comments to the agent", the whole width
    movsxd rsi, dword ptr [rsp + 76]
    call num
    lea rdi, [rip + av_tsb]
    lea rsi, [rip + .Lsend2]
    cmp dword ptr [rsp + 76], 1
    jne 57f
    lea rsi, [rip + .Lsend2one]
57: call sb_pop_nul_push
    mov edi, ID_AV_SEND
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rsp + 28]
    add edx, [rip + g_mt + 4*MI_12]
    mov ecx, [rsp + 8]
    sub ecx, [rip + g_mt + 4*MI_16]
    sub ecx, [rip + g_mt + 4*MI_16]
    M r8d, MI_32
    mov r9, [rip + av_tsb + SB_ptr]
    push 1
    push 1
    call btn
    add rsp, 16
    test eax, UB_CLICK
    jz 56f
    call agentext_send
    jmp 99f
56: mov eax, [rip + g_mt + 4*MI_32]
    add eax, [rip + g_mt + 4*MI_8]
    add [rsp + 28], eax
58: mov eax, [rsp + 8]          # two buttons, the room shared
    sub eax, [rip + g_mt + 4*MI_16]
    sub eax, [rip + g_mt + 4*MI_16]
    sub eax, [rip + g_mt + 4*MI_8]
    sar eax, 1
    mov [rsp + 48], eax
    mov edi, ID_AV_REJECT
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rsp + 28]
    add edx, [rip + g_mt + 4*MI_12]
    mov ecx, [rsp + 48]
    M r8d, MI_32
    lea r9, [rip + .Lreject]
    push 0
    push 0
    call btn
    add rsp, 16
    test eax, UB_CLICK
    jz 51f
    mov rdi, r15
    xor esi, esi
    call acp_changes_all
    jmp 99f
51: mov edi, ID_AV_KEEP
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    add esi, [rsp + 48]
    add esi, [rip + g_mt + 4*MI_8]
    mov edx, [rsp + 28]
    add edx, [rip + g_mt + 4*MI_12]
    mov ecx, [rsp + 48]
    M r8d, MI_32
    lea r9, [rip + .Lkeep]
    push 1
    push 1
    call btn
    add rsp, 16
    test eax, UB_CLICK
    jz 52f
    mov rdi, r15
    mov esi, 1
    call acp_changes_all
    jmp 99f
52: # the chosen file's diff, between the list and the footer
    mov rdi, r15
    mov rsi, [rip + av_sel]
    call build
    mov eax, [rsp + 20]
    add eax, [rip + g_mt + 4*MI_1]
    mov [rsp + 44], eax
    mov ecx, [rsp + 28]
    sub ecx, eax
    jle 99f
    mov [rsp + 56], ecx         # its height
    mov eax, [rip + g_face_code + FACE_lineh]
    add eax, [rip + g_mt + 4*MI_2]
    mov [rsp + 40], eax
    mov edi, [rsp]
    mov esi, [rsp + 44]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 56]
    call gfx_clip_push
    mov edi, [rsp]              # the wheel scrolls it
    mov esi, [rsp + 44]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 56]
    call ui_in
    test eax, eax
    jz 6f
    mov eax, [rip + g_scroll_y]
    test eax, eax
    jz 6f
    add [rip + av_scroll], eax
    mov dword ptr [rip + g_scroll_y], 0
    mov dword ptr [rip + g_dirty], 1
6:  cmp dword ptr [rip + av_scroll], 0
    jge 61f
    mov dword ptr [rip + av_scroll], 0
61: # each line: skip the ---/+++ headers; + and - lines tinted; a line of the file now (+ or context) takes
    #   a comment for the agent (its + on hover, agcomment_ask)
    mov rdi, r15
    mov rsi, [rip + av_sel]
    call acp_change_at
    xor ecx, ecx
    test rax, rax
    jz 611f
    mov rcx, [rax + ACH_path]
611: mov [rsp + 64], rcx        # the file
    mov dword ptr [rsp + 60], 1 # the file's line the next + or context line is
    mov rbx, [rip + av_dsb + SB_ptr]
    mov r12, [rip + av_dsb + SB_len]
    xor r13d, r13d              # offset in it
    mov eax, [rsp + 44]
    add eax, [rip + g_mt + 4*MI_6]
    sub eax, [rip + av_scroll]
    mov [rsp + 20], eax         # the line's y
    mov dword ptr [rsp + 36], 0 # lines drawn (for the scroll's end)
.Lline:
    cmp r13, r12
    jae .Llines_done
    mov rax, r13                # its end
7:  cmp rax, r12
    jae 71f
    cmp byte ptr [rbx + rax], 10
    je 71f
    inc rax
    jmp 7b
71: mov r14, rax                # end
    mov rcx, r14
    sub rcx, r13                # len
    cmp rcx, 3
    jb 72f
    movzx edx, word ptr [rbx + r13]
    cmp edx, 0x2d2d             # "--"
    jne 711f
    cmp byte ptr [rbx + r13 + 2], '-'
    je .Lnext
711: cmp edx, 0x2b2b            # "++"
    jne 712f
    cmp byte ptr [rbx + r13 + 2], '+'
    je .Lnext
712: cmp edx, 0x6964            # "di(ff --git)"
    jne 72f
    cmp byte ptr [rbx + r13 + 2], 'f'
    je .Lnext
72: inc dword ptr [rsp + 36]
    mov dword ptr [rsp + 52], 0 # its line in the file (0: none)
    cmp r14, r13
    je 726f
    movzx eax, byte ptr [rbx + r13]
    cmp eax, '@'                # "@@ -a,b +c,d @@": the next line is c
    jne 723f
    mov rcx, r13
720: cmp rcx, r14
    jae 726f
    cmp byte ptr [rbx + rcx], '+'
    je 721f
    inc rcx
    jmp 720b
721: inc rcx
    xor eax, eax
722: cmp rcx, r14
    jae 7221f
    movzx edx, byte ptr [rbx + rcx]
    sub edx, '0'
    cmp edx, 9
    ja 7221f
    imul eax, eax, 10
    add eax, edx
    inc rcx
    jmp 722b
7221: mov [rsp + 60], eax
    jmp 726f
723: cmp eax, '-'
    je 726f
    cmp eax, '\\'              # "\ No newline at end of file"
    je 726f
    mov eax, [rsp + 60]
    mov [rsp + 52], eax
    inc dword ptr [rsp + 60]
726: mov eax, [rsp + 20]         # in view?
    add eax, [rsp + 40]
    cmp eax, [rsp + 44]
    jle .Ladvance
    mov eax, [rsp + 44]
    add eax, [rsp + 56]
    cmp [rsp + 20], eax
    jge .Ladvance
    COLOR eax, T_FG
    mov [rsp + 48], eax
    xor eax, eax
    cmp r14, r13
    je 73f
    movzx eax, byte ptr [rbx + r13]
73: cmp eax, '+'
    jne 74f
    COLOR edi, T_PANEL
    COLOR esi, T_GIT_ADD
    mov edx, 40
    call color_mix
    mov r8d, eax
    COLOR eax, T_GIT_ADD
    mov [rsp + 48], eax
    jmp 76f
74: cmp eax, '-'
    jne 75f
    COLOR edi, T_PANEL
    COLOR esi, T_GIT_DEL
    mov edx, 40
    call color_mix
    mov r8d, eax
    COLOR eax, T_GIT_DEL
    mov [rsp + 48], eax
    jmp 76f
75: cmp eax, '@'
    jne 77f
    COLOR eax, T_MUTED
    mov [rsp + 48], eax
    jmp 77f
76: mov edi, [rsp]
    mov esi, [rsp + 20]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 40]
    call gfx_fill
77: cmp dword ptr [rsp + 52], 0  # a line of the file: hover shows its +, a click comments on it
    je 779f
    cmp qword ptr [rsp + 64], 0
    je 779f
    mov edi, [rsp + 36]
    and edi, 0xfff
    add edi, ID_AV_LINE
    mov esi, [rsp]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 40]
    call ui_btn
    mov [rsp + 72], eax
    test eax, UB_HOVER
    jz 778f
    mov edi, [rsp]
    add edi, [rip + g_mt + 4*MI_2]
    mov esi, [rsp + 20]
    add esi, [rip + g_mt + 4*MI_2]
    mov edx, [rsp + 40]
    sub edx, [rip + g_mt + 4*MI_4]
    mov ecx, edx
    M r8d, MI_3
    COLOR r9d, T_ACCENT
    call gfx_round_rect
    mov edi, IC_PLUS
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_2]
    mov edx, [rsp + 20]
    add edx, [rip + g_mt + 4*MI_2]
    mov ecx, [rsp + 40]
    sub ecx, [rip + g_mt + 4*MI_4]
    mov r8d, ecx
    COLOR r9d, T_ACCENT_FG
    call ui_icon_center
778: test dword ptr [rsp + 72], UB_CLICK
    jz 779f
    mov rdi, [rsp + 64]
    mov esi, [rsp + 52]
    mov edx, esi
    lea rcx, [rbx + r13 + 1]
    mov r8, r14
    sub r8, r13
    dec r8
    call agcomment_ask
779: mov rcx, r14
    sub rcx, r13
    lea rdi, [rip + g_face_code]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_20]
    mov edx, [rsp + 20]
    mov r8, rbx
    add r8, r13
    mov r9, rcx
    mov ecx, [rsp + 40]
    mov eax, [rsp + 48]
    push rax
    push rax
    call ui_text_v
    add rsp, 16
.Ladvance:
    mov eax, [rsp + 40]
    add [rsp + 20], eax
.Lnext:
    lea r13, [r14 + 1]
    jmp .Lline
.Llines_done:
    mov eax, [rsp + 36]         # the scroll stops at the last line
    imul eax, [rsp + 40]
    add eax, [rip + g_mt + 4*MI_12]
    sub eax, [rsp + 56]
    jge 78f
    xor eax, eax
78: cmp [rip + av_scroll], eax
    jle 79f
    mov [rip + av_scroll], eax
79: call gfx_clip_pop
99: call gfx_clip_pop
    EPILOGUE

# FN agview_switch(x, y, h) -> eax its width: the view's name and a chevron; a click opens Agents view |
#   IDE view
FN agview_switch
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    lea rbx, [rip + .Lsw_ide]
    cmp dword ptr [rip + g_agview], 0
    je 1f
    lea rbx, [rip + .Lsw_agents]
1:  mov rdi, rbx
    call strlen
    mov rdx, rax
    lea rdi, [rip + g_face_small]
    mov rsi, rbx
    call text_width
    mov [rsp + 20], eax         # the label's width
    add eax, [rip + g_mt + 4*MI_16]     # the spark
    add eax, [rip + g_mt + 4*MI_16]     # the chevron
    add eax, [rip + g_mt + 4*MI_8]
    add eax, [rip + g_mt + 4*MI_12]
    mov [rsp + 12], eax         # w
    M eax, MI_28
    mov [rsp + 16], eax         # h
    mov edx, [rsp + 8]
    sub edx, eax
    sar edx, 1
    add edx, [rsp + 4]
    mov [rsp + 24], edx         # top
    mov edi, ID_AV_SWITCH
    mov esi, [rsp]
    mov ecx, [rsp + 12]
    mov r8d, [rsp + 16]
    call ui_btn
    mov r12d, eax
    COLOR r9d, T_HOVER
    test r12d, UB_HOVER
    jnz 2f
    cmp dword ptr [rip + g_agview], 0
    je 3f
    COLOR edi, T_TITLEBAR       # the Agents view: a step off the bar
    COLOR esi, T_FG
    mov edx, 22
    call color_mix
    mov r9d, eax
2:  mov edi, [rsp]
    mov esi, [rsp + 24]
    mov edx, [rsp + 12]
    mov ecx, [rsp + 16]
    M r8d, MI_6
    call gfx_round_rect
3:  COLOR r9d, T_MUTED
    cmp dword ptr [rip + g_agview], 0
    je 4f
    COLOR r9d, T_ACCENT
4:  mov edi, IC_SPARK
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_6]
    mov edx, [rsp + 24]
    M ecx, MI_16
    mov r8d, [rsp + 16]
    call ui_icon_center
    lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_6]
    add esi, [rip + g_mt + 4*MI_16]
    add esi, [rip + g_mt + 4*MI_4]
    mov edx, [rsp + 24]
    mov ecx, [rsp + 16]
    mov r8, rbx
    COLOR r9d, T_FG
    call ui_text_c
    mov esi, eax
    mov edi, IC_CHEV_D
    mov edx, [rsp + 24]
    M ecx, MI_16
    mov r8d, [rsp + 16]
    COLOR r9d, T_MUTED
    call ui_icon_center
    mov edi, ID_AV_SWITCH
    mov esi, [rsp]
    mov edx, [rsp + 24]
    add edx, [rsp + 16]
    mov ecx, [rsp + 12]
    mov r8d, r12d
    call tip_note
    test r12d, UB_CLICK
    jz 9f
    lea rax, [rip + .Lm_agents] # the menu: Agents view, IDE view; a check at the one shown
    mov [rip + av_items], rax
    lea rax, [rip + av_on]
    mov [rip + av_items + 8], rax
    lea rax, [rip + .Lm_ide]
    mov [rip + av_items + 16], rax
    lea rax, [rip + av_off]
    mov [rip + av_items + 24], rax
    mov qword ptr [rip + av_items + 32], 0
    lea rax, [rip + .Lcheck]
    xor ecx, ecx
    cmp dword ptr [rip + g_agview], 0
    je 5f
    mov [rip + av_hints], rax
    mov [rip + av_hints + 8], rcx
    jmp 6f
5:  mov [rip + av_hints], rcx
    mov [rip + av_hints + 8], rax
6:  mov dword ptr [rip + av_icons], (IC_SPARK + 1) | (T_ACCENT << 16)
    mov dword ptr [rip + av_icons + 4], (IC_FILE + 1) | (T_MUTED << 16)
    lea rdi, [rip + av_items]
    mov esi, [rsp]
    mov edx, [rsp + 24]
    add edx, [rsp + 16]
    add edx, [rip + g_mt + 4*MI_4]
    call ctx_menu_open
    lea rdi, [rip + av_icons]
    call ctx_menu_icons
    lea rdi, [rip + av_hints]
    call ctx_menu_hints
9:  mov eax, [rsp + 12]
    EPILOGUE

# FN agview_dump(sb): print-agview
FN agview_dump
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + .Ld_off]
    cmp dword ptr [rip + g_agview], 0
    je 1f
    lea rsi, [rip + .Ld_on]
1:  mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Ld_tab]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + g_tab_cur]
    call cur_agent
    mov rdi, rbx
    mov esi, eax
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_ch]
    call sb_push_cstr
    call agents_viewed
    xor esi, esi
    test rax, rax
    jz 2f
    mov rdi, rax
    call acp_changes_count
    mov rsi, rax
2:  mov rdi, rbx
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_sel]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + av_sel]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_side]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + g_show_side]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_hosting]
    call sb_push_cstr
    call agtab_hosting
    mov rdi, rbx
    mov esi, eax
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_files]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + av_files]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_thread]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + g_agtab_w]
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    EPILOGUE

.section .rodata
.Ltitle: .asciz "Changes"
.Lreview: .asciz "Review"
.Lnone: .asciz "The agent's file changes show here."
.Lnoconv: .asciz "Open or start a session."
.Lno_tab: .asciz "No conversation could be opened."
.Lnew: .asciz "A"
.Lmod: .asciz "M"
.Lplus: .asciz "+"
.Lminus: .asciz "-"
.Lmore: .asciz "more files: "
.Lreject: .asciz "Reject all"
.Lsend1: .asciz "Send "
.Lsend2: .asciz " comments to the agent"
.Lsend2one: .asciz " comment to the agent"
.Lkeep: .asciz "Keep all"
.Lsw_agents: .asciz "Agents"
.Lsw_ide: .asciz "IDE"
.Lm_agents: .asciz "Agents view"
.Lm_ide: .asciz "IDE view"
.Lcheck: .asciz "\xe2\x9c\x93"
.Ld_on: .asciz "agview on"
.Ld_off: .asciz "agview off"
.Ld_tab: .asciz " agenttab="
.Ld_ch: .asciz " changes="
.Ld_sel: .asciz " sel="
.Ld_side: .asciz " side="
.Ld_hosting: .asciz " hosting="
.Ld_files: .asciz " files="
.Ld_thread: .asciz " thread="
.Lfiles: .asciz "Files"
