# the Language Servers page (a tab): the servers an extension lists (feature lsp-servers, lspsrv.s)
# with their state, an on/off switch and Update available; a server's own page with Update; Browse,
# the catalog the extension can install from; Updates. Every choice goes to the extension as
# "0 lsp-action ACTION ID" and the page shows the list it sends back. The Debug Adapters page
# (LSK_ADAPTERS) and the Formatters & Linters page (LSK_TOOLS) are the same page over their own
# lists; the latter has a fourth tab, Registries: the rows in the state "registry", each of the
# user's own with Remove, and Add registry, which goes to the extension as "add-registry -".
.include "flint.inc"
.equ ID_LP, 0x8f0000            # + 0 back, + 1..3 the tabs, + 4 update all, + 5 search, + 6 update,
                                #   + 7 the switch, + 8 restart, + 9 show log; + 0x1000 + i a row,
                                #   + 0x2000 + i its switch, + 0x3000 + i Use, + 0x4000 + i Ignore,
                                #   + 0x6000 + i Install, + 0x7000 + i Open, + 0x8000 + i a row's arrow;
                                #   + 10 the Registries tab, + 11 Add registry, + 0x9000 + i Remove
.equ LP_SHOWN, 100              # Browse entries drawn (the search narrows the rest)
.equ LP_MEM_MS, 2000            # memory figures are measured again this often while the page shows
.equ LP_MEMS, 32                # processes measured per round
.equ LP_ID_MAX, 128

.bss
.p2align 3
# the page's own state, one of each page's (switch_kind keeps the other's in lp_banks)
lp_state:
lp_search: .zero TF_SIZE
lp_detail: .zero LP_ID_MAX + 8  # the id of the server whose page shows
lp_detail_len: .quad 0          #   0: the list
lp_tab: .long 0                 # 0 Installed, 1 Browse, 2 Updates, 3 Registries (tools only)
lp_scroll: .long 0
lp_content_h: .long 0
lp_state_pad: .long 0
.equ LP_STATE, TF_SIZE + LP_ID_MAX + 8 + 8 + 16     # the five above, in this order
lp_banks: .zero LSK_COUNT * LP_STATE
lp_kind: .quad 0                # LSK_*: the page shown (Language Servers or Debug Adapters)
lp_dump: .zero SB_SIZE          # what the last frame drew where (print-lsp-page)
lp_sb: .zero SB_SIZE            # a label being built
lp_out: .quad 0
lp_x: .long 0                   # the column
lp_w: .long 0
lp_y: .long 0                   # the running y
lp_bx: .long 0                  # a row of buttons: the next x
lp_rx: .long 0                  # log_at's rectangle
lp_ry: .long 0
lp_rw: .long 0
lp_rh: .long 0
lp_letters: .zero 8
lp_st_x: .long 0                # where the status bar's item was drawn last, and for which server
lp_st_y: .long 0
lp_st_w: .long 0                #   0: none
lp_st_h: .long 0
lp_st_idlen: .quad 0
lp_st_id: .zero LP_ID_MAX + 8
lp_seen_t: .quad 0              # time_ms the page was last drawn
lp_mem_shown: .quad 0           #   and whether that frame showed a memory figure
lp_mem_t: .quad 0               # when this round of measurements started
lp_mem_n: .quad 0
lp_mems: .zero 16 * LP_MEMS     # (pid, resident bytes) measured this round
lp_usage: .zero 32              # proc_usage's answer
lp_logsb: .zero SB_SIZE         # row_log's path

# KTEXT reg, table: the entry of a table by LSK_* (servers, adapters, tools) for the page shown
.macro KTEXT reg, table
    mov r11, [rip + lp_kind]
    shl r11, 3
    lea \reg, [rip + \table]
    mov \reg, [\reg + r11]
.endm

.text

# switch_kind(LSK_*): the page's state becomes that page's, and the row store's list that one
switch_kind:
    PROLOGUE
    mov rbx, rdi
    cmp rbx, [rip + lp_kind]
    je 1f
    imul rdi, [rip + lp_kind], LP_STATE
    lea rax, [rip + lp_banks]
    add rdi, rax
    lea rsi, [rip + lp_state]
    mov edx, LP_STATE
    call memcpy
    imul rsi, rbx, LP_STATE
    lea rax, [rip + lp_banks]
    add rsi, rax
    lea rdi, [rip + lp_state]
    mov edx, LP_STATE
    call memcpy
    mov [rip + lp_kind], rbx
1:  mov rdi, rbx
    call lspsrv_kind
    EPILOGUE

# FN cmd_dap_adapters(): the Debug Adapters page, in its tab (focused if it is open)
FN cmd_dap_adapters
    PROLOGUE
    mov edi, LSK_ADAPTERS
    call switch_kind
    mov r12d, TAB_DAP
    jmp .Lcmd_open

# FN cmd_code_tools(): the Formatters & Linters page, in its tab (focused if it is open)
FN cmd_code_tools
    PROLOGUE
    mov edi, LSK_TOOLS
    call switch_kind
    mov r12d, TAB_TOOLS
    jmp .Lcmd_open

# FN cmd_lsp_servers(): the Language Servers page, in its tab (focused if it is open)
FN cmd_lsp_servers
    PROLOGUE
    mov edi, LSK_SERVERS
    call switch_kind
    mov r12d, TAB_LSP
.Lcmd_open:
    call lspsrv_wake            # the extensions that list this page's rows start if they are idle
    xor ebx, ebx
1:  cmp rbx, [rip + g_tabs + VEC_len]
    jae 2f
    mov rdi, rbx
    call tab_at
    cmp [rax + TAB_kind], r12
    je 3f
    inc rbx
    jmp 1b
2:  mov dword ptr [rip + lp_scroll], 0
    xor edi, edi
    mov esi, r12d
    call app_add_tab
    jmp 9f
3:  mov rdi, rbx
    call app_activate_tab
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# ---------------- small pieces ----------------

# push_int(sb, int): a signed decimal
push_int:
    PROLOGUE
    mov rbx, rdi
    movsxd r12, esi
    test r12, r12
    jns 1f
    mov esi, '-'
    call sb_push_byte
    neg r12
1:  mov rdi, rbx
    mov rsi, r12
    call sb_push_u64
    EPILOGUE

# log_at(prefix cstr, ptr, len): "PREFIX[ STR] at=X,Y,W,H" for lp_rx.. into the frame's dump
log_at:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rdi, [rip + lp_dump]
    mov rsi, rbx
    call sb_push_cstr
    test r13, r13
    jz 1f
    lea rdi, [rip + lp_dump]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + lp_dump]
    mov rsi, r12
    mov rdx, r13
    call sb_push
1:  lea rdi, [rip + lp_dump]
    lea rsi, [rip + .Ls_at]
    call sb_push_cstr
    lea rdi, [rip + lp_dump]
    mov esi, [rip + lp_rx]
    call push_int
    lea rdi, [rip + lp_dump]
    mov esi, ','
    call sb_push_byte
    lea rdi, [rip + lp_dump]
    mov esi, [rip + lp_ry]
    call push_int
    lea rdi, [rip + lp_dump]
    mov esi, ','
    call sb_push_byte
    lea rdi, [rip + lp_dump]
    mov esi, [rip + lp_rw]
    call push_int
    lea rdi, [rip + lp_dump]
    mov esi, ','
    call sb_push_byte
    lea rdi, [rip + lp_dump]
    mov esi, [rip + lp_rh]
    call push_int
    lea rdi, [rip + lp_dump]
    mov esi, 10
    call sb_push_byte
    EPILOGUE

# rect(x, y, w, h): log_at's rectangle
rect:
    mov [rip + lp_rx], edi
    mov [rip + lp_ry], esi
    mov [rip + lp_rw], edx
    mov [rip + lp_rh], ecx
    ret

# dump_line(cstr, ptr, len): "CSTR STR" as a line of the dump (no rectangle)
dump_line:
    PROLOGUE
    mov r12, rsi
    mov r13, rdx
    mov rsi, rdi
    lea rdi, [rip + lp_dump]
    call sb_push_cstr
    test r13, r13
    jz 1f
    lea rdi, [rip + lp_dump]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + lp_dump]
    mov rsi, r12
    mov rdx, r13
    call sb_push
1:  lea rdi, [rip + lp_dump]
    mov esi, 10
    call sb_push_byte
    EPILOGUE

# sbz() -> cstr: lp_sb's bytes with a NUL after them
sbz:
    PROLOGUE
    lea rdi, [rip + lp_sb]
    xor esi, esi
    call sb_push_byte
    dec qword ptr [rip + lp_sb + SB_len]
    mov rax, [rip + lp_sb + SB_ptr]
    EPILOGUE

# label_w(cstr) -> its width in the ui face plus a button's padding
label_w:
    PROLOGUE
    mov rbx, rdi
    call strlen
    lea rdi, [rip + g_face_ui]
    mov rsi, rbx
    mov rdx, rax
    call text_width
    add eax, [rip + g_mt + 4*MI_24]
    EPILOGUE

# text_pl(face, x, y, h, ptr, len, argb) -> eax the x after it
text_pl:
    PROLOGUE
    mov eax, [rbp + 16]
    push rax
    push rax
    call ui_text_v
    add rsp, 16
    EPILOGUE

# text_cs(face, x, y, h, cstr, argb) -> eax the x after it
text_cs:
    jmp ui_text_c

# btn(id, x, y, label, style) -> eax UB bits, edx its width: a framed button 32 high, style 0 plain,
#   1 the accent, 3 chosen
btn:
    PROLOGUE 32
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    mov r14, rcx
    mov [rsp], r8d
    mov rdi, rcx
    call label_w
    mov r15d, eax
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    mov ecx, r15d
    M r8d, MI_32
    call ui_btn
    mov [rsp + 4], eax
    COLOR eax, T_PANEL
    COLOR r9d, T_BORDER
    cmp dword ptr [rsp], 1
    jne 1f
    COLOR eax, T_ACCENT
    mov r9d, eax
1:  cmp dword ptr [rsp], 3
    jne 2f
    COLOR eax, T_ACTIVE
2:  test dword ptr [rsp + 4], UB_HOVER
    jz 3f
    cmp dword ptr [rsp], 1
    je 3f
    COLOR eax, T_HOVER
3:  push rax
    push rax
    mov edi, r12d
    mov esi, r13d
    mov edx, r15d
    M ecx, MI_32
    M r8d, MI_RADIUS
    call gfx_frame
    add rsp, 16
    COLOR eax, T_FG
    cmp dword ptr [rsp], 1
    jne 4f
    COLOR eax, T_ACCENT_FG
4:  push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r15d
    M r8d, MI_32
    mov r9, r14
    call ui_text_center
    add rsp, 16
    mov edi, r12d
    mov esi, r13d
    mov edx, r15d
    M ecx, MI_32
    call rect
    mov rdi, r14
    call strlen
    mov rdx, rax
    lea rdi, [rip + .Ls_button]
    mov rsi, r14
    call log_at
    test dword ptr [rsp + 4], UB_CLICK
    jz 6f
    mov dword ptr [rip + g_dirty], 1
6:  mov eax, [rsp + 4]
    mov edx, r15d
    EPILOGUE

# row_btn(id, label, style) -> UB bits: a button at lp_bx, lp_y; lp_bx moves right
row_btn:
    PROLOGUE
    mov r12d, edi
    mov r13, rsi
    mov r14d, edx
    mov edi, r12d
    mov esi, [rip + lp_bx]
    mov edx, [rip + lp_y]
    mov rcx, r13
    mov r8d, r14d
    call btn
    add edx, [rip + g_mt + 4*MI_6]
    add [rip + lp_bx], edx
    EPILOGUE

# badge_at(x, y, size, ptr, len): a rounded square in a color the text picks, with its first two
#   letters (the first in capitals)
badge_at:
    PROLOGUE 16
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    mov rbx, rcx
    mov r15, r8
    xor eax, eax
    xor ecx, ecx
1:  cmp rcx, r15
    jae 2f
    movzx edx, byte ptr [rbx + rcx]
    imul eax, eax, 31
    add eax, edx
    inc rcx
    jmp 1b
2:  and eax, 7
    lea rcx, [rip + badge_colors]
    mov r9d, [rcx + rax*4]
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, r14d
    mov r8d, r14d
    shr r8d, 2
    call gfx_round_rect
    xor eax, eax
    mov [rip + lp_letters], rax
    test r15, r15
    jz 4f
    movzx eax, byte ptr [rbx]
    cmp al, 'a'
    jb 3f
    cmp al, 'z'
    ja 3f
    sub al, 32
3:  mov [rip + lp_letters], al
    cmp r15, 2
    jb 4f
    movzx eax, byte ptr [rbx + 1]
    cmp al, 0x21
    jb 4f
    cmp al, 0x7e
    ja 4f
    cmp al, ','
    je 4f
    mov [rip + lp_letters + 1], al
4:  lea rdi, [rip + g_face_small]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    mov r8d, r14d
    lea r9, [rip + lp_letters]
    mov eax, 0xff141518
    push rax
    push rax
    call ui_text_center
    add rsp, 16
    EPILOGUE

# state_color(LSS_*) -> eax the color its word is drawn in
state_color:
    cmp edi, LSS_RUNNING
    jne 1f
    COLOR eax, T_SUCCESS
    ret
1:  cmp edi, LSS_FAILED
    jne 2f
    COLOR eax, T_ERROR
    ret
2:  cmp edi, LSS_STARTING
    je 3f
    cmp edi, LSS_INSTALLING
    je 3f
    cmp edi, LSS_MISSING
    jne 4f
3:  COLOR eax, T_WARNING
    ret
4:  COLOR eax, T_MUTED
    ret

# state_word(LSS_*) -> cstr
state_word:
    KTEXT rax, kt_state_words
    mov rax, [rax + rdi*8]
    ret

# field(LSR*, index) -> rax ptr, rdx len
.macro FIELD row, idx
    mov rax, [\row + LSR_str + 16 * (\idx)]
    mov rdx, [\row + LSR_str + 16 * (\idx) + 8]
.endm

# open_detail(LSR*): that server's page
open_detail:
    mov rcx, [rdi + LSR_str + LSF_ID * 16 + 8]
    cmp rcx, LP_ID_MAX
    ja 9f
    mov [rip + lp_detail_len], rcx
    mov rsi, [rdi + LSR_str + LSF_ID * 16]
    lea rdi, [rip + lp_detail]
    mov rdx, rcx
    mov dword ptr [rip + lp_scroll], 0
    mov dword ptr [rip + g_dirty], 1
    jmp memcpy
9:  ret

# card(x, y, w, h, fill slot): a framed card
card:
    PROLOGUE
    COLOR eax, T_PANEL
    cmp r8d, T_BG
    jne 1f
    COLOR eax, T_BG
1:  push rax
    push rax
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    EPILOGUE

# ---------------- processes: pid, memory, log ----------------

# mem_of(pid) -> rax its resident bytes and its descendants' (proc_usage), 0 when unknown; each
#   process is measured once a round (LP_MEM_MS)
mem_of:
    PROLOGUE
    mov ebx, edi
    mov qword ptr [rip + lp_mem_shown], 1
    call time_ms
    mov rcx, rax
    sub rcx, [rip + lp_mem_t]
    cmp rcx, LP_MEM_MS
    jb 1f
    mov [rip + lp_mem_t], rax
    mov qword ptr [rip + lp_mem_n], 0
1:  lea rdx, [rip + lp_mems]
    xor ecx, ecx
2:  cmp rcx, [rip + lp_mem_n]
    jae 3f
    mov rax, rcx
    shl rax, 4
    cmp [rdx + rax], rbx
    je 21f
    inc rcx
    jmp 2b
21: mov rax, [rdx + rax + 8]
    EPILOGUE
3:  mov edi, ebx
    lea rsi, [rip + lp_usage]
    call proc_usage
    xor r12d, r12d
    test rax, rax
    js 4f
    mov r12, [rip + lp_usage + 8]
4:  mov rcx, [rip + lp_mem_n]
    cmp rcx, LP_MEMS
    jae 5f
    shl rcx, 4
    lea rdx, [rip + lp_mems]
    mov [rdx + rcx], rbx
    mov [rdx + rcx + 8], r12
    inc qword ptr [rip + lp_mem_n]
5:  mov rax, r12
    EPILOGUE

# row_pid(LSR*) -> eax the process to show, 0 none: only a running or starting row's
row_pid:
    xor eax, eax
    mov rcx, [rdi + LSR_state]
    cmp rcx, LSS_RUNNING
    je 1f
    cmp rcx, LSS_STARTING
    jne 9f
1:  mov eax, [rdi + LSR_pid]
9:  ret

# proc_text(LSR*) -> rax ptr, rdx len of "pid N · 120 MB" in lp_sb (rdx 0: nothing to show)
proc_text:
    PROLOGUE
    mov rbx, rdi
    lea rdi, [rip + lp_sb]
    call sb_clear
    mov rdi, rbx
    call row_pid
    test eax, eax
    jz 9f
    mov r12d, eax
    lea rdi, [rip + lp_sb]
    lea rsi, [rip + .Ls_pid]
    call sb_push_cstr
    lea rdi, [rip + lp_sb]
    mov esi, r12d
    call sb_push_u64
    mov edi, r12d
    call mem_of
    test rax, rax
    jz 9f
    mov r13, rax
    lea rdi, [rip + lp_sb]
    lea rsi, [rip + .Ls_sep]
    call sb_push_cstr
    lea rdi, [rip + lp_sb]
    mov rsi, r13
    call extres_push_bytes
9:  mov rax, [rip + lp_sb + SB_ptr]
    mov rdx, [rip + lp_sb + SB_len]
    EPILOGUE

# row_log(LSR*) -> rax ptr, rdx len of the row's log file in lp_logsb (rdx 0: none): an adapter's
#   while flint runs it (dap_adapter_log), else the one the extension names
row_log:
    PROLOGUE
    mov rbx, rdi
    lea rdi, [rip + lp_logsb]
    call sb_clear
    cmp qword ptr [rbx + LSR_kind], LSK_ADAPTERS
    jne 2f
    cmp qword ptr [rbx + LSR_str + 16 * LSF_TYPES + 8], 0
    je 2f
    mov rdi, [rbx + LSR_ext]
    mov rsi, [rbx + LSR_str + 16 * LSF_TYPES]
    mov rdx, [rbx + LSR_str + 16 * LSF_TYPES + 8]
    call dap_adapter_find
    test rax, rax
    jz 2f
    mov rdi, rax
    lea rsi, [rip + lp_logsb]
    call dap_adapter_log
    test eax, eax
    jnz 8f
2:  FIELD rbx, LSF_LOG
    test rdx, rdx
    jz 8f
    lea rdi, [rip + lp_logsb]
    mov rsi, rax
    call sb_push
8:  mov rax, [rip + lp_logsb + SB_ptr]
    mov rdx, [rip + lp_logsb + SB_len]
    EPILOGUE

# open_log(LSR*) -> eax 1 when the row's log opened in a tab, 0 when it has none
open_log:
    PROLOGUE
    call row_log
    test rdx, rdx
    jz 8f
    lea rdi, [rip + lp_logsb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + lp_logsb + SB_ptr]
    call app_open_file
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN lsppage_timeout() -> rax when (time_ms) a page that shows memory figures must be drawn again to
#   measure them anew, or -1 (none drawn in the last 3 s)
FN lsppage_timeout
    PROLOGUE
    mov rbx, -1
    cmp qword ptr [rip + lp_mem_shown], 0
    je 9f
    call time_ms
    sub rax, [rip + lp_seen_t]
    cmp rax, 3000
    jae 9f
    mov rbx, [rip + lp_mem_t]
    add rbx, LP_MEM_MS
9:  mov rax, rbx
    EPILOGUE

# FN lsppage_tick(): once per frame: the page is drawn again when its memory figures are due
FN lsppage_tick
    PROLOGUE
    call lsppage_timeout
    cmp rax, -1
    je 9f
    mov rbx, rax
    call time_ms
    cmp rax, rbx
    jb 9f
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# ---------------- the page ----------------

# FN dappage_draw(x, y, w, h): the Debug Adapters page
FN dappage_draw
    PROLOGUE 32
    mov ebx, LSK_ADAPTERS
    jmp .Lpage_draw

# FN toolspage_draw(x, y, w, h): the Formatters & Linters page
FN toolspage_draw
    PROLOGUE 32
    mov ebx, LSK_TOOLS
    jmp .Lpage_draw

# FN lsppage_draw(x, y, w, h): the Language Servers page
FN lsppage_draw
    PROLOGUE 32
    mov ebx, LSK_SERVERS
.Lpage_draw:
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov edi, ebx
    call switch_kind
    call lspsrv_live            # adapters a debug session runs say so, with their pid
    call time_ms
    mov [rip + lp_seen_t], rax
    mov qword ptr [rip + lp_mem_shown], 0
    lea rdi, [rip + lp_dump]
    call sb_clear
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    COLOR r8d, T_BG
    call gfx_fill
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call gfx_clip_push
    # the wheel scrolls; the scroll stays within the content
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call ui_in
    test eax, eax
    jz 1f
    mov eax, [rip + g_scroll_y]
    add [rip + lp_scroll], eax
1:  mov eax, [rip + lp_content_h]
    sub eax, [rsp + 12]
    jns 2f
    xor eax, eax
2:  cmp [rip + lp_scroll], eax
    jle 3f
    mov [rip + lp_scroll], eax
3:  cmp dword ptr [rip + lp_scroll], 0
    jge 4f
    mov dword ptr [rip + lp_scroll], 0
4:  # the column: 760 wide at most, centered
    mov edi, 760
    call sc
    mov ecx, [rsp + 8]
    sub ecx, [rip + g_mt + 4*MI_32]
    sub ecx, [rip + g_mt + 4*MI_32]
    cmp eax, ecx
    cmovg eax, ecx
    mov ecx, 1
    cmp eax, ecx
    cmovl eax, ecx
    mov [rip + lp_w], eax
    mov ecx, [rsp + 8]
    sub ecx, eax
    sar ecx, 1
    add ecx, [rsp]
    mov [rip + lp_x], ecx
    mov eax, [rsp + 4]
    add eax, [rip + g_mt + 4*MI_32]
    sub eax, [rip + lp_scroll]
    mov [rip + lp_y], eax
    mov [rsp + 16], eax
    cmp qword ptr [rip + lp_detail_len], 0
    je 5f
    call draw_detail
    jmp 6f
5:  call draw_list
6:  mov eax, [rip + lp_y]
    add eax, [rip + g_mt + 4*MI_48]
    sub eax, [rsp + 16]
    mov [rip + lp_content_h], eax
    call gfx_clip_pop
    EPILOGUE

# draw_list(): the title, the tabs, and the chosen tab
draw_list:
    PROLOGUE 16
    lea rdi, [rip + .Ls_view_list]
    xor esi, esi
    xor edx, edx
    call dump_line
    lea rdi, [rip + g_face_big]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_40
    KTEXT r8, kt_title
    COLOR r9d, T_FG
    call text_cs
    M eax, MI_40
    add [rip + lp_y], eax
    # "N servers · M running", or what to do without an extension that lists them
    call lspsrv_count
    mov r12, rax
    call lspsrv_cat_count
    or rax, r12
    jnz 1f
    lea rdi, [rip + g_face_ui]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_28
    KTEXT r8, kt_none
    COLOR r9d, T_MUTED
    call text_cs
    M eax, MI_28
    add [rip + lp_y], eax
    EPILOGUE
1:  lea rdi, [rip + lp_sb]
    call sb_clear
    call count_servers          # eax servers, edx running
    mov [rsp], edx
    mov [rsp + 4], eax
    lea rdi, [rip + lp_sb]
    mov esi, eax
    call push_int
    KTEXT rsi, kt_many
    cmp dword ptr [rsp + 4], 1
    jne 11f
    KTEXT rsi, kt_one
11: lea rdi, [rip + lp_sb]
    call sb_push_cstr
    lea rdi, [rip + lp_sb]
    mov esi, [rsp]
    call push_int
    lea rdi, [rip + lp_sb]
    KTEXT rsi, kt_running_tail
    call sb_push_cstr
    call sbz
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_24
    COLOR r9d, T_MUTED
    call text_cs
    M eax, MI_24
    add eax, [rip + g_mt + 4*MI_16]
    add [rip + lp_y], eax
    # the tabs
    mov eax, [rip + lp_x]
    mov [rip + lp_bx], eax
    xor r12d, r12d
2:  call tab_n
    cmp r12d, eax
    jae 4f
    lea rdi, [rip + lp_sb]
    call sb_clear
    lea rcx, [rip + tab_names]
    mov rsi, [rcx + r12*8]
    lea rdi, [rip + lp_sb]
    call sb_push_cstr
    cmp r12d, 1
    je 21f
    mov edi, r12d
    call tab_count
    test eax, eax
    jz 21f
    mov [rsp], eax
    lea rdi, [rip + lp_sb]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + lp_sb]
    mov esi, [rsp]
    call push_int
21: call sbz
    mov rsi, rax
    xor edx, edx
    cmp r12d, [rip + lp_tab]
    jne 22f
    mov edx, 3
22: lea edi, [r12 + ID_LP + 1]
    cmp r12d, 3
    jne 23f
    mov edi, ID_LP + 10         # (+ 4 is Update all)
23: call row_btn
    test eax, UB_CLICK
    jz 3f
    mov [rip + lp_tab], r12d
    mov dword ptr [rip + lp_scroll], 0
3:  inc r12d
    jmp 2b
4:  M eax, MI_32
    add eax, [rip + g_mt + 4*MI_16]
    add [rip + lp_y], eax
    call tab_n                  # (a tab the other page had: this one's first)
    cmp [rip + lp_tab], eax
    jb 41f
    mov dword ptr [rip + lp_tab], 0
41: mov eax, [rip + lp_tab]
    cmp eax, 1
    je 5f
    cmp eax, 2
    je 6f
    cmp eax, 3
    je 7f
    call draw_installed
    EPILOGUE
5:  call draw_browse
    EPILOGUE
6:  call draw_updates
    EPILOGUE
7:  call draw_registries
    EPILOGUE

# tab_n() -> eax the page's tabs: three, and Registries on the Formatters & Linters page
tab_n:
    mov eax, 3
    cmp qword ptr [rip + lp_kind], LSK_TOOLS
    jne 1f
    inc eax
1:  ret

# count_servers() -> eax the rows that are not found ones, edx those running
count_servers:
    PROLOGUE
    xor ebx, ebx
    xor r12d, r12d
    xor r13d, r13d
1:  mov rdi, rbx
    call lspsrv_row
    test rax, rax
    jz 9f
    inc rbx
    cmp qword ptr [rax + LSR_state], LSS_FOUND
    je 1b
    cmp qword ptr [rax + LSR_state], LSS_REGISTRY
    je 1b
    cmp qword ptr [rax + LSR_state], LSS_LANGUAGE
    je 1b
    inc r12d
    cmp qword ptr [rax + LSR_state], LSS_RUNNING
    jne 1b
    inc r13d
    jmp 1b
9:  mov eax, r12d
    mov edx, r13d
    EPILOGUE

# tab_count(tab) -> eax the number its label shows: Installed the servers, Updates those with one,
#   Registries the registries
tab_count:
    PROLOGUE
    mov r14d, edi
    xor ebx, ebx
    xor r12d, r12d
1:  mov rdi, rbx
    call lspsrv_row
    test rax, rax
    jz 9f
    inc rbx
    cmp qword ptr [rax + LSR_state], LSS_FOUND
    je 1b
    cmp r14d, 3
    jne 11f
    cmp qword ptr [rax + LSR_state], LSS_REGISTRY
    jne 1b
    jmp 2f
11: cmp qword ptr [rax + LSR_state], LSS_REGISTRY
    je 1b
    cmp qword ptr [rax + LSR_state], LSS_LANGUAGE
    je 1b
    cmp r14d, 2
    jne 2f
    mov rdi, rax
    call is_update
    test eax, eax
    jz 1b
2:  inc r12d
    jmp 1b
9:  mov eax, r12d
    EPILOGUE

# ---------------- By language (Formatters & Linters) ----------------

.bss
.p2align 3
lm_items: .zero 16 * 16         # the open menu's (label, handler) pairs
lm_text: .zero 1024             # its labels
lm_id: .zero 128                # the language row it is for (its id), found again when an item is picked
lm_label: .zero 160             # a button's label
lm_kind: .long 0                # 0 the formatter's menu, 1 the linters'
lm_icons: .zero 4 * 16          # a tick before the ones in use
.section .rodata
.p2align 3
lm_handlers: .quad lmh0, lmh1, lmh2, lmh3, lmh4, lmh5, lmh6, lmh7, lmh8, lmh9, lmh10, lmh11, lmh12, lmh13
.Ll_head: .asciz "BY LANGUAGE"
.Ll_none: .asciz "none"
.Ll_none_item: .asciz "None"
.Ll_arrow: .asciz " \342\226\276"
.Ll_fmt: .asciz "Formatter"
.Ll_lint: .asciz "Linters"
.Ll_a_fmt: .asciz "format-"
.Ll_a_lint: .asciz "lint-"
.text
lmh0: mov edi, 0
    jmp lang_pick
lmh1: mov edi, 1
    jmp lang_pick
lmh2: mov edi, 2
    jmp lang_pick
lmh3: mov edi, 3
    jmp lang_pick
lmh4: mov edi, 4
    jmp lang_pick
lmh5: mov edi, 5
    jmp lang_pick
lmh6: mov edi, 6
    jmp lang_pick
lmh7: mov edi, 7
    jmp lang_pick
lmh8: mov edi, 8
    jmp lang_pick
lmh9: mov edi, 9
    jmp lang_pick
lmh10: mov edi, 10
    jmp lang_pick
lmh11: mov edi, 11
    jmp lang_pick
lmh12: mov edi, 12
    jmp lang_pick
lmh13: mov edi, 13
    jmp lang_pick

# copy_field(dst, ptr, len, cap) -> rax dst's end, a NUL there: at most cap bytes of the text
copy_field:
    cmp rdx, rcx
    jbe 1f
    mov rdx, rcx
1:  test rdx, rdx
    jz 2f
    mov al, [rsi]
    mov [rdi], al
    inc rsi
    inc rdi
    dec rdx
    jmp 1b
2:  mov byte ptr [rdi], 0
    mov rax, rdi
    ret

# lang_pick(n): the open menu's item n: "format-N" or "lint-N" goes to the language row's extension (0 is
#   None; N the Nth of the row's options, which the extension reads the same way)
lang_pick:
    PROLOGUE 48
    mov ebx, edi
    mov edi, LSK_TOOLS          # (a menu's item runs outside the page's drawing)
    call lspsrv_kind
    lea rdi, [rip + lm_id]
    call strlen
    mov rsi, rax
    lea rdi, [rip + lm_id]
    call lspsrv_find
    test rax, rax
    jz 9f
    mov r12, rax
    lea rsi, [rip + .Ll_a_fmt]
    cmp dword ptr [rip + lm_kind], 0
    je 1f
    lea rsi, [rip + .Ll_a_lint]
1:  lea rdi, [rsp]
    call cstr_copy
    cmp ebx, 10
    jb 2f
    mov byte ptr [rax], '1'
    inc rax
    sub ebx, 10
2:  add ebx, '0'
    mov [rax], bl
    mov byte ptr [rax + 1], 0
    mov rdi, r12
    lea rsi, [rsp]
    call lspsrv_action_cstr
9:  EPILOGUE

# lang_menu(kind, LSR*, x, y): the menu of what could format (kind 0) or lint (1) the row's language: None,
#   then its options, the chosen ones marked
lang_menu:
    PROLOGUE 32
    mov [rip + lm_kind], edi
    mov rbx, rsi
    mov [rsp], edx
    mov [rsp + 4], ecx
    lea rdi, [rip + lm_id]
    FIELD rbx, LSF_ID
    mov rsi, rax
    mov ecx, 120
    call copy_field
    FIELD rbx, LSF_SOURCE
    cmp dword ptr [rip + lm_kind], 0
    je 1f
    FIELD rbx, LSF_PATH
1:  mov r12, rax                # the options, to their end
    lea r13, [rax + rdx]
    lea r14, [rip + lm_text]
    lea r15, [rip + lm_items]
    lea rax, [rip + .Ll_none_item]
    mov [r15], rax
    lea rax, [rip + lmh0]
    mov [r15 + 8], rax
    add r15, 16
    mov ebx, 1                  # the next item's number
2:  cmp r12, r13
    jae 8f
    cmp ebx, 14
    jae 8f
    movzx eax, byte ptr [r12]   # blanks and commas between them
    cmp eax, ','
    je 3f
    cmp eax, ' '
    jne 4f
3:  inc r12
    jmp 2b
4:  lea rax, [rip + lm_text + 960]
    cmp r14, rax
    jae 8f
    mov [r15], r14
    lea rcx, [rip + lm_icons]
    mov dword ptr [rcx + rbx*4], 0
    cmp byte ptr [r12], '*'
    jne 6f
    inc r12
    mov dword ptr [rcx + rbx*4], IC_CHECK + 1
6:  cmp r12, r13                # the name, to the comma
    jae 7f
    movzx eax, byte ptr [r12]
    cmp eax, ','
    je 7f
    lea rcx, [rip + lm_text + 1000]
    cmp r14, rcx
    jae 61f
    mov [r14], al
    inc r14
61: inc r12
    jmp 6b
7:  mov byte ptr [r14], 0
    inc r14
    lea rax, [rip + lm_handlers]
    mov rax, [rax + rbx*8]
    mov [r15 + 8], rax
    add r15, 16
    inc ebx
    jmp 2b
8:  mov qword ptr [r15], 0
    mov qword ptr [r15 + 8], 0
    mov dword ptr [rip + lm_icons], 0
    lea rdi, [rip + lm_items]
    mov esi, [rsp]
    mov edx, [rsp + 4]
    call ctx_menu_open
    lea rdi, [rip + lm_icons]
    call ctx_menu_icons
    EPILOGUE

# lang_button(id, LSR*, kind, x, y): the button that names the row's formatter (kind 0) or linters (1), or
#   "none", and opens their menu
lang_button:
    PROLOGUE 32
    mov [rsp], edi
    mov rbx, rsi
    mov r12d, edx
    mov r13d, ecx
    mov r14d, r8d
    FIELD rbx, LSF_VERSION
    test r12d, r12d
    jz 1f
    FIELD rbx, LSF_LATEST
1:  test rdx, rdx
    jnz 2f
    lea rax, [rip + .Ll_none]
    mov edx, 4
2:  lea rdi, [rip + lm_label]
    mov rsi, rax
    mov ecx, 120
    call copy_field
    mov rdi, rax
    lea rsi, [rip + .Ll_arrow]
    call cstr_copy
    mov edi, [rsp]
    mov esi, r13d
    mov edx, r14d
    lea rcx, [rip + lm_label]
    xor r8d, r8d
    call btn
    test eax, UB_CLICK
    jz 9f
    mov edi, r12d
    mov rsi, rbx
    mov edx, r13d
    mov ecx, r14d
    add ecx, [rip + g_mt + 4*MI_32]
    add ecx, [rip + g_mt + 4*MI_2]
    call lang_menu
9:  EPILOGUE

# lang_cols() -> eax the formatter column's x, edx the linters'
lang_cols:
    mov eax, [rip + lp_w]
    imul eax, eax, 28
    mov ecx, 100
    cdq
    idiv ecx
    add eax, [rip + lp_x]
    push rax
    mov eax, [rip + lp_w]
    imul eax, eax, 60
    cdq
    idiv ecx
    add eax, [rip + lp_x]
    mov edx, eax
    pop rax
    ret

# draw_languages(): the By language table over the tools: a row for each language the extension sent
#   (state "language"), with its formatter and its linters to choose
draw_languages:
    PROLOGUE 16
    xor r12d, r12d
    xor ebx, ebx
1:  mov rdi, r12
    call lspsrv_row
    test rax, rax
    jz 8f
    inc r12
    cmp qword ptr [rax + LSR_state], LSS_LANGUAGE
    jne 1b
    mov r13, rax
    test ebx, ebx
    jnz 2f
    lea rdi, [rip + g_face_small]       # the heading and the columns' names
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_20
    lea r8, [rip + .Ll_head]
    COLOR r9d, T_MUTED
    call text_cs
    call lang_cols
    mov [rsp], edx
    lea rdi, [rip + g_face_small]
    mov esi, eax
    mov edx, [rip + lp_y]
    M ecx, MI_20
    lea r8, [rip + .Ll_fmt]
    COLOR r9d, T_MUTED
    call text_cs
    lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    mov edx, [rip + lp_y]
    M ecx, MI_20
    lea r8, [rip + .Ll_lint]
    COLOR r9d, T_MUTED
    call text_cs
    mov eax, [rip + g_mt + 4*MI_24]
    add [rip + lp_y], eax
2:  inc ebx
    # the row: its name, the two buttons
    mov edi, [rip + lp_x]
    mov esi, [rip + lp_y]
    mov edx, [rip + lp_w]
    M ecx, MI_40
    mov r8d, T_PANEL
    call card
    FIELD r13, LSF_NAME
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_FG
    push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, [rip + lp_x]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rip + lp_y]
    M ecx, MI_40
    call ui_text_v
    add rsp, 16
    call lang_cols
    mov [rsp], edx
    lea edi, [r12 + ID_LP + 0xa000]
    mov rsi, r13
    xor edx, edx
    mov ecx, eax
    mov r8d, [rip + lp_y]
    add r8d, [rip + g_mt + 4*MI_4]
    call lang_button
    lea edi, [r12 + ID_LP + 0xb000]
    mov rsi, r13
    mov edx, 1
    mov ecx, [rsp]
    mov r8d, [rip + lp_y]
    add r8d, [rip + g_mt + 4*MI_4]
    call lang_button
    mov eax, [rip + g_mt + 4*MI_40]
    add eax, [rip + g_mt + 4*MI_6]
    add [rip + lp_y], eax
    jmp 1b
8:  test ebx, ebx
    jz 9f
    mov eax, [rip + g_mt + 4*MI_16]
    add [rip + lp_y], eax
9:  EPILOGUE

# ---------------- Installed ----------------

draw_installed:
    PROLOGUE
    cmp qword ptr [rip + lp_kind], LSK_TOOLS
    jne 0f
    call draw_languages
0:
    xor ebx, ebx                # rows drawn
    xor r12d, r12d
1:  mov rdi, r12
    call lspsrv_row
    test rax, rax
    jz 2f
    inc r12
    cmp qword ptr [rax + LSR_state], LSS_FOUND
    je 1b
    cmp qword ptr [rax + LSR_state], LSS_REGISTRY
    je 1b
    cmp qword ptr [rax + LSR_state], LSS_LANGUAGE
    je 1b
    inc ebx
    mov rsi, rax
    lea edi, [r12 - 1]
    call draw_server
    jmp 1b
2:  test ebx, ebx
    jnz 3f
    lea rdi, [rip + g_face_ui]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_28
    KTEXT r8, kt_no_rows
    COLOR r9d, T_MUTED
    call text_cs
    M eax, MI_40
    add [rip + lp_y], eax
3:  # Found on your PATH
    xor ebx, ebx
    xor r12d, r12d
4:  mov rdi, r12
    call lspsrv_row
    test rax, rax
    jz 9f
    inc r12
    cmp qword ptr [rax + LSR_state], LSS_FOUND
    jne 4b
    mov r13, rax
    test ebx, ebx
    jnz 5f
    M eax, MI_16
    add [rip + lp_y], eax
    lea rdi, [rip + g_face_small]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_24
    KTEXT r8, kt_found
    COLOR r9d, T_ACCENT
    call text_cs
    M eax, MI_28
    add [rip + lp_y], eax
5:  inc ebx
    lea edi, [r12 - 1]
    mov rsi, r13
    call draw_found
    jmp 4b
9:  EPILOGUE

# row_head(x, y, LSR*, right): badge, status dot, name, version and, with an update, → the newest; returns eax
#   the text's x. right: where the text must end.
row_head:
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov rbx, rdx
    mov [rsp + 8], ecx
    # the badge, by language (else name)
    FIELD rbx, LSF_LANG
    test rdx, rdx
    jnz 1f
    FIELD rbx, LSF_NAME
1:  mov rcx, rax
    mov r8, rdx
    mov edi, [rsp]
    add edi, [rip + g_mt + 4*MI_16]
    mov esi, [rsp + 4]
    M eax, MI_64
    sub eax, [rip + g_mt + 4*MI_32]
    sar eax, 1
    add esi, eax
    mov [rsp + 12], esi         # the badge's y
    M edx, MI_32
    call badge_at
    # the status dot at its corner, on a ring of the card's color
    mov edi, [rsp]
    add edi, [rip + g_mt + 4*MI_16]
    add edi, [rip + g_mt + 4*MI_32]
    sub edi, [rip + g_mt + 4*MI_8]
    mov [rsp + 16], edi
    mov esi, [rsp + 12]
    add esi, [rip + g_mt + 4*MI_32]
    sub esi, [rip + g_mt + 4*MI_8]
    mov [rsp + 20], esi
    M edx, MI_12
    M ecx, MI_12
    M r8d, MI_6
    COLOR r9d, T_PANEL
    cmp qword ptr [rbx + LSR_state], LSS_FOUND
    jne 11f
    COLOR r9d, T_BG
11: call gfx_round_rect
    mov rdi, [rbx + LSR_state]
    call state_color
    mov r9d, eax
    mov edi, [rsp + 16]
    add edi, [rip + g_mt + 4*MI_2]
    mov esi, [rsp + 20]
    add esi, [rip + g_mt + 4*MI_2]
    M edx, MI_8
    M ecx, MI_8
    M r8d, MI_4
    call gfx_round_rect
    # name, version, Update available
    mov eax, [rsp]
    add eax, [rip + g_mt + 4*MI_16]
    add eax, [rip + g_mt + 4*MI_32]
    add eax, [rip + g_mt + 4*MI_14]
    mov [rsp + 24], eax         # the text's x
    mov edi, eax
    mov esi, [rsp + 4]
    add esi, [rip + g_mt + 4*MI_12]
    mov edx, [rsp + 8]
    sub edx, eax
    M ecx, MI_20
    call gfx_clip_push
    FIELD rbx, LSF_NAME
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_FG
    push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, [rsp + 24 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_12]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    add eax, [rip + g_mt + 4*MI_8]
    mov [rsp + 28], eax
    FIELD rbx, LSF_VERSION
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 28 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_12]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    add eax, [rip + g_mt + 4*MI_8]
    mov [rsp + 28], eax
    # an update: an arrow to the newest version, in the accent
    cmp qword ptr [rbx + LSR_str + LSF_LATEST * 16 + 8], 0
    je 2f
    cmp qword ptr [rbx + LSR_state], LSS_FOUND
    je 2f
    COLOR eax, T_ACCENT
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 28 + 16]
    sub esi, [rip + g_mt + 4*MI_2]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_12]
    M ecx, MI_20
    lea r8, [rip + .Ls_upd_arrow]
    mov r9d, 4
    call ui_text_v
    add rsp, 16
    mov [rsp + 28], eax
    FIELD rbx, LSF_LATEST
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_ACCENT
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 28 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_12]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
2:  call gfx_clip_pop
    mov eax, [rsp + 24]
    EPILOGUE

# draw_server(index, LSR*): a row of Installed
draw_server:
    PROLOGUE 48
    mov r12d, edi
    mov rbx, rsi
    mov eax, [rip + lp_x]
    mov [rsp], eax
    mov eax, [rip + lp_y]
    mov [rsp + 4], eax
    mov eax, [rip + lp_w]
    mov [rsp + 8], eax
    M eax, MI_64
    cmp qword ptr [rbx + LSR_state], LSS_FAILED
    jne 1f
    cmp qword ptr [rbx + LSR_str + LSF_ERROR * 16 + 8], 0
    je 1f
    add eax, [rip + g_mt + 4*MI_20]
1:  mov [rsp + 12], eax         # the height
    # the switch's x: the arrow, a gap and the switch at the right
    mov eax, [rsp]
    add eax, [rsp + 8]
    sub eax, [rip + g_mt + 4*MI_12]
    sub eax, [rip + g_mt + 4*MI_28]
    mov [rsp + 20], eax         # the arrow's x
    sub eax, [rip + g_mt + 4*MI_8]
    sub eax, [rip + g_mt + 4*MI_20]
    sub eax, [rip + g_mt + 4*MI_14]
    mov [rsp + 16], eax         # the switch's x
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    mov r8d, T_PANEL
    call card
    # the row opens the server's page
    lea edi, [r12 + ID_LP + 0x1000]
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 16]
    sub ecx, [rip + g_mt + 4*MI_8]
    sub ecx, [rsp]
    mov r8d, [rsp + 12]
    call ui_btn
    test eax, UB_CLICK
    jz 2f
    mov rdi, rbx
    call open_detail
2:  mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 16]
    sub edx, [rip + g_mt + 4*MI_8]
    sub edx, [rsp]
    mov ecx, [rsp + 12]
    call rect
    lea rdi, [rip + .Ls_row]
    FIELD rbx, LSF_ID
    mov rsi, rax
    call log_at
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov rdx, rbx
    mov ecx, [rsp + 16]
    sub ecx, [rip + g_mt + 4*MI_8]
    call row_head
    mov [rsp + 24], eax         # the text's x
    # STATE · languages · source
    mov edi, eax
    mov esi, [rsp + 4]
    add esi, [rip + g_mt + 4*MI_32]
    add esi, [rip + g_mt + 4*MI_2]
    mov edx, [rsp + 16]
    sub edx, [rip + g_mt + 4*MI_8]
    sub edx, eax
    M ecx, MI_20
    call gfx_clip_push
    mov rdi, [rbx + LSR_state]
    call state_color
    mov r14d, eax
    mov rdi, [rbx + LSR_state]
    call state_word
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 24]
    mov edx, [rsp + 4]
    add edx, [rip + g_mt + 4*MI_32]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_20
    mov r9d, r14d
    call text_cs
    mov [rsp + 28], eax
    # a running one's process: pid N · 120 MB
    mov rdi, rbx
    call proc_text
    test rdx, rdx
    jz 30f
    lea rdi, [rip + .Ls_proc]
    mov rsi, rax
    call dump_line
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 28]
    mov edx, [rsp + 4]
    add edx, [rip + g_mt + 4*MI_32]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_20
    lea r8, [rip + .Ls_sep]
    COLOR r9d, T_MUTED
    call text_cs
    mov [rsp + 28], eax
    mov r8, [rip + lp_sb + SB_ptr]
    mov r9, [rip + lp_sb + SB_len]
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 28 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_32]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    mov [rsp + 28], eax
30: mov r13d, LSF_LANG
3:  mov rax, r13
    shl rax, 4
    cmp qword ptr [rbx + rax + LSR_str + 8], 0
    je 4f
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 28]
    mov edx, [rsp + 4]
    add edx, [rip + g_mt + 4*MI_32]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_20
    lea r8, [rip + .Ls_sep]
    COLOR r9d, T_MUTED
    call text_cs
    mov [rsp + 28], eax
    mov rax, r13
    shl rax, 4
    mov r8, [rbx + rax + LSR_str]
    mov r9, [rbx + rax + LSR_str + 8]
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 28 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_32]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    mov [rsp + 28], eax
4:  cmp r13d, LSF_LANG
    jne 5f
    mov r13d, LSF_SOURCE
    jmp 3b
5:  call gfx_clip_pop
    # a failed server's reason, in red
    M eax, MI_64
    cmp [rsp + 12], eax
    je 6f
    mov edi, [rsp + 24]
    mov esi, [rsp + 4]
    add esi, [rip + g_mt + 4*MI_32]
    add esi, [rip + g_mt + 4*MI_20]
    add esi, [rip + g_mt + 4*MI_2]
    mov edx, [rsp + 16]
    sub edx, [rsp + 24]
    sub edx, [rip + g_mt + 4*MI_8]
    M ecx, MI_20
    call gfx_clip_push
    FIELD rbx, LSF_ERROR
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_ERROR
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 24 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_32]
    add edx, [rip + g_mt + 4*MI_20]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    call gfx_clip_pop
6:  # the switch: on unless turned off
    xor ecx, ecx
    cmp qword ptr [rbx + LSR_state], LSS_OFF
    setne cl
    mov [rsp + 32], ecx
    lea edi, [r12 + ID_LP + 0x2000]
    mov esi, [rsp + 16]
    mov edx, [rsp + 4]
    M eax, MI_64
    sub eax, [rip + g_mt + 4*MI_20]
    sar eax, 1
    add edx, eax
    mov [rsp + 36], edx
    mov ecx, [rsp + 32]
    call ui_toggle
    test eax, eax
    jz 7f
    mov rdi, rbx
    lea rsi, [rip + .La_disable]
    cmp dword ptr [rsp + 32], 0
    jne 61f
    lea rsi, [rip + .La_enable]
61: call lspsrv_action_cstr
    mov dword ptr [rip + g_dirty], 1
7:  mov edi, [rsp + 16]
    mov esi, [rsp + 36]
    M edx, MI_20
    add edx, [rip + g_mt + 4*MI_14]
    M ecx, MI_20
    call rect
    lea rdi, [rip + .Ls_switch_on]
    cmp dword ptr [rsp + 32], 0
    jne 71f
    lea rdi, [rip + .Ls_switch_off]
71: FIELD rbx, LSF_ID
    mov rsi, rax
    call log_at
    # the arrow to its page
    lea edi, [r12 + ID_LP + 0x8000]
    mov esi, [rsp + 20]
    mov edx, [rsp + 4]
    M eax, MI_64
    sub eax, [rip + g_mt + 4*MI_28]
    sar eax, 1
    add edx, eax
    M ecx, MI_28
    M r8d, MI_28
    mov r9d, IC_CHEV_R
    call ui_icon_btn
    test eax, UB_CLICK
    jz 8f
    mov rdi, rbx
    call open_detail
8:  mov eax, [rsp + 12]
    add eax, [rip + g_mt + 4*MI_8]
    add [rip + lp_y], eax
    EPILOGUE

# draw_found(index, LSR*): a server on the PATH no language uses, with Use and Ignore
draw_found:
    PROLOGUE 48
    mov r12d, edi
    mov rbx, rsi
    mov eax, [rip + lp_y]
    mov [rsp + 4], eax
    mov edi, [rip + lp_x]
    mov esi, eax
    mov edx, [rip + lp_w]
    M ecx, MI_64
    mov r8d, T_BG
    call card
    # Ignore at the right, Use before it
    lea rdi, [rip + .Lb_ignore]
    call label_w
    mov r13d, [rip + lp_x]
    add r13d, [rip + lp_w]
    sub r13d, [rip + g_mt + 4*MI_16]
    sub r13d, eax
    mov [rsp + 8], r13d         # Ignore's x
    lea rdi, [rip + .Lb_use]
    call label_w
    mov ecx, [rsp + 8]
    sub ecx, [rip + g_mt + 4*MI_6]
    sub ecx, eax
    mov [rsp + 12], ecx         # Use's x
    mov edi, [rip + lp_x]
    mov esi, [rsp + 4]
    mov rdx, rbx
    mov ecx, [rsp + 12]
    sub ecx, [rip + g_mt + 4*MI_8]
    call row_head
    mov [rsp + 16], eax
    # the command it would run
    mov edi, eax
    mov esi, [rsp + 4]
    add esi, [rip + g_mt + 4*MI_32]
    add esi, [rip + g_mt + 4*MI_2]
    mov edx, [rsp + 12]
    sub edx, [rip + g_mt + 4*MI_8]
    sub edx, eax
    M ecx, MI_20
    call gfx_clip_push
    FIELD rbx, LSF_PATH
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 16 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_32]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    call gfx_clip_pop
    mov edx, [rsp + 4]
    M eax, MI_64
    sub eax, [rip + g_mt + 4*MI_32]
    sar eax, 1
    add edx, eax
    mov [rsp + 20], edx         # the buttons' y
    lea edi, [r12 + ID_LP + 0x3000]
    mov esi, [rsp + 12]
    lea rcx, [rip + .Lb_use]
    mov r8d, 1
    call btn
    test eax, UB_CLICK
    jz 1f
    mov rdi, rbx
    lea rsi, [rip + .La_use]
    call lspsrv_action_cstr
1:  lea edi, [r12 + ID_LP + 0x4000]
    mov esi, [rsp + 8]
    mov edx, [rsp + 20]
    lea rcx, [rip + .Lb_ignore]
    xor r8d, r8d
    call btn
    test eax, UB_CLICK
    jz 2f
    mov rdi, rbx
    lea rsi, [rip + .La_ignore]
    call lspsrv_action_cstr
2:  M eax, MI_64
    add eax, [rip + g_mt + 4*MI_8]
    add [rip + lp_y], eax
    EPILOGUE

# ---------------- Registries ----------------

# draw_registries(): the registries tools install from, each of the user's own with Remove, then
#   Add registry
draw_registries:
    PROLOGUE
    xor r12d, r12d
1:  mov rdi, r12
    call lspsrv_row
    test rax, rax
    jz 2f
    inc r12
    cmp qword ptr [rax + LSR_state], LSS_REGISTRY
    jne 1b
    mov rsi, rax
    lea edi, [r12 - 1]
    call draw_registry
    jmp 1b
2:  M eax, MI_8
    add [rip + lp_y], eax
    mov edi, ID_LP + 11
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    lea rcx, [rip + .Lb_add_registry]
    mov r8d, 1
    call btn
    test eax, UB_CLICK
    jz 3f
    lea rdi, [rip + .La_add_registry]
    call lspsrv_action_all
    mov dword ptr [rip + g_dirty], 1
3:  M eax, MI_40
    add [rip + lp_y], eax
    lea rdi, [rip + g_face_small]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_24
    lea r8, [rip + .Lt_registry_note]
    COLOR r9d, T_MUTED
    call text_cs
    M eax, MI_40
    add [rip + lp_y], eax
    EPILOGUE

# draw_registry(index, LSR*): a registry: its name and what it holds (the version field), where
#   it is, why it could not be read, and Remove when it is the user's (it has a path)
draw_registry:
    PROLOGUE 48
    mov r12d, edi
    mov rbx, rsi
    mov eax, [rip + lp_y]
    mov [rsp + 4], eax
    M eax, MI_64
    cmp qword ptr [rbx + LSR_str + LSF_ERROR * 16 + 8], 0
    je 1f
    add eax, [rip + g_mt + 4*MI_20]
1:  mov [rsp + 24], eax         # the height
    mov edi, [rip + lp_x]
    mov esi, [rsp + 4]
    mov edx, [rip + lp_w]
    mov ecx, eax
    mov r8d, T_PANEL
    call card
    lea rdi, [rip + .Lb_remove]
    call label_w
    mov r13d, [rip + lp_x]
    add r13d, [rip + lp_w]
    sub r13d, [rip + g_mt + 4*MI_16]
    sub r13d, eax
    mov [rsp + 8], r13d         # Remove's x
    mov edi, [rip + lp_x]
    mov esi, [rsp + 4]
    mov rdx, rbx
    mov ecx, [rsp + 8]
    sub ecx, [rip + g_mt + 4*MI_8]
    call row_head
    mov [rsp + 16], eax
    mov edi, [rip + lp_x]
    mov esi, [rsp + 4]
    mov edx, [rip + lp_w]
    mov ecx, [rsp + 24]
    call rect
    lea rdi, [rip + .Ls_registry]
    FIELD rbx, LSF_ID
    mov rsi, rax
    call log_at
    # where it is
    mov edi, [rsp + 16]
    mov esi, [rsp + 4]
    add esi, [rip + g_mt + 4*MI_32]
    add esi, [rip + g_mt + 4*MI_2]
    mov edx, [rsp + 8]
    sub edx, [rip + g_mt + 4*MI_8]
    sub edx, [rsp + 16]
    M ecx, MI_20
    call gfx_clip_push
    FIELD rbx, LSF_SOURCE
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 16 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_32]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    call gfx_clip_pop
    # why it could not be read, in red
    cmp qword ptr [rbx + LSR_str + LSF_ERROR * 16 + 8], 0
    je 2f
    mov edi, [rsp + 16]
    mov esi, [rsp + 4]
    add esi, [rip + g_mt + 4*MI_32]
    add esi, [rip + g_mt + 4*MI_20]
    add esi, [rip + g_mt + 4*MI_2]
    mov edx, [rsp + 8]
    sub edx, [rip + g_mt + 4*MI_8]
    sub edx, [rsp + 16]
    M ecx, MI_20
    call gfx_clip_push
    FIELD rbx, LSF_ERROR
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_ERROR
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 16 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_32]
    add edx, [rip + g_mt + 4*MI_20]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    call gfx_clip_pop
2:  cmp qword ptr [rbx + LSR_str + LSF_PATH * 16 + 8], 0
    je 3f                       # flint's own: it stays
    lea edi, [r12 + ID_LP + 0x9000]
    mov esi, [rsp + 8]
    mov edx, [rsp + 4]
    M eax, MI_64
    sub eax, [rip + g_mt + 4*MI_32]
    sar eax, 1
    add edx, eax
    lea rcx, [rip + .Lb_remove]
    xor r8d, r8d
    call btn
    test eax, UB_CLICK
    jz 3f
    mov rdi, rbx
    lea rsi, [rip + .La_remove]
    call lspsrv_action_cstr
    mov dword ptr [rip + g_dirty], 1
3:  mov eax, [rsp + 24]
    add eax, [rip + g_mt + 4*MI_8]
    add [rip + lp_y], eax
    EPILOGUE

# ---------------- a server's page ----------------

draw_detail:
    PROLOGUE 48
    lea rdi, [rip + lp_detail]
    mov rsi, [rip + lp_detail_len]
    call lspsrv_find
    test rax, rax
    jnz 1f
    mov qword ptr [rip + lp_detail_len], 0      # it went: back to the list
    call draw_list
    EPILOGUE
1:  mov rbx, rax
    lea rdi, [rip + .Ls_view_detail]
    FIELD rbx, LSF_ID
    mov rsi, rax
    call dump_line
    # "← Language Servers"
    KTEXT rdi, kt_title
    call label_w
    add eax, [rip + g_mt + 4*MI_28]
    mov r12d, eax
    mov edi, ID_LP
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    mov ecx, r12d
    M r8d, MI_28
    call ui_btn
    mov [rsp], eax
    mov edi, [rip + lp_x]
    mov esi, [rip + lp_y]
    mov edx, r12d
    M ecx, MI_28
    call rect
    lea rdi, [rip + .Ls_back]
    xor esi, esi
    xor edx, edx
    call log_at
    mov edi, IC_BACK
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_20
    M r8d, MI_28
    COLOR r9d, T_ACCENT
    call ui_icon_center
    lea rdi, [rip + g_face_ui]
    mov esi, [rip + lp_x]
    add esi, [rip + g_mt + 4*MI_24]
    mov edx, [rip + lp_y]
    M ecx, MI_28
    KTEXT r8, kt_title
    COLOR r9d, T_ACCENT
    call text_cs
    test dword ptr [rsp], UB_CLICK
    jz 2f
    mov qword ptr [rip + lp_detail_len], 0
    mov dword ptr [rip + lp_scroll], 0
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE
2:  M eax, MI_40
    add [rip + lp_y], eax
    # badge, name and version; the switch and Update on the right
    FIELD rbx, LSF_LANG
    test rdx, rdx
    jnz 3f
    FIELD rbx, LSF_NAME
3:  mov rcx, rax
    mov r8, rdx
    mov edi, [rip + lp_x]
    mov esi, [rip + lp_y]
    M edx, MI_48
    call badge_at
    FIELD rbx, LSF_NAME
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_FG
    push rax
    push rax
    lea rdi, [rip + g_face_big]
    mov esi, [rip + lp_x]
    add esi, [rip + g_mt + 4*MI_48]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rip + lp_y]
    M ecx, MI_48
    call ui_text_v
    add rsp, 16
    add eax, [rip + g_mt + 4*MI_12]
    mov r12d, eax
    FIELD rbx, LSF_VERSION
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, r12d
    mov edx, [rip + lp_y]
    M ecx, MI_48
    call ui_text_v
    add rsp, 16
    # the switch
    xor ecx, ecx
    cmp qword ptr [rbx + LSR_state], LSS_OFF
    setne cl
    mov [rsp + 8], ecx
    mov esi, [rip + lp_x]
    add esi, [rip + lp_w]
    sub esi, [rip + g_mt + 4*MI_20]
    sub esi, [rip + g_mt + 4*MI_14]
    mov [rsp + 12], esi
    mov edx, [rip + lp_y]
    M eax, MI_48
    sub eax, [rip + g_mt + 4*MI_20]
    sar eax, 1
    add edx, eax
    mov [rsp + 16], edx
    mov edi, ID_LP + 7
    mov ecx, [rsp + 8]
    call ui_toggle
    test eax, eax
    jz 4f
    mov rdi, rbx
    lea rsi, [rip + .La_disable]
    cmp dword ptr [rsp + 8], 0
    jne 31f
    lea rsi, [rip + .La_enable]
31: call lspsrv_action_cstr
4:  mov edi, [rsp + 12]
    mov esi, [rsp + 16]
    M edx, MI_20
    add edx, [rip + g_mt + 4*MI_14]
    M ecx, MI_20
    call rect
    lea rdi, [rip + .Ls_switch_on]
    cmp dword ptr [rsp + 8], 0
    jne 41f
    lea rdi, [rip + .Ls_switch_off]
41: FIELD rbx, LSF_ID
    mov rsi, rax
    call log_at
    # Update to VERSION, when there is one (not while it installs)
    cmp qword ptr [rbx + LSR_str + LSF_LATEST * 16 + 8], 0
    je 5f
    cmp qword ptr [rbx + LSR_state], LSS_INSTALLING
    je 5f
    lea rdi, [rip + lp_sb]
    call sb_clear
    lea rdi, [rip + lp_sb]
    lea rsi, [rip + .Lb_update_to]
    cmp qword ptr [rbx + LSR_state], LSS_MISSING    # nothing is here to update
    jne 41f
    lea rsi, [rip + .Lb_install_v]
41: call sb_push_cstr
    FIELD rbx, LSF_LATEST
    lea rdi, [rip + lp_sb]
    mov rsi, rax
    call sb_push
    call sbz
    mov r13, rax
    mov rdi, rax
    call label_w
    mov esi, [rsp + 12]
    sub esi, [rip + g_mt + 4*MI_16]
    sub esi, eax
    mov edx, [rip + lp_y]
    M eax, MI_48
    sub eax, [rip + g_mt + 4*MI_32]
    sar eax, 1
    add edx, eax
    mov edi, ID_LP + 6
    mov rcx, r13
    mov r8d, 1
    call btn
    test eax, UB_CLICK
    jz 5f
    mov rdi, rbx
    lea rsi, [rip + .La_update]
    call lspsrv_action_cstr
5:  M eax, MI_48
    add eax, [rip + g_mt + 4*MI_24]
    add [rip + lp_y], eax
    # the facts, a label and a value a line
    mov rdi, [rbx + LSR_state]
    call state_word
    mov r8, rax
    mov rdi, rax
    call strlen
    mov r9, rax
    mov rdi, [rbx + LSR_state]
    call state_color
    lea rdi, [rip + .Lf_status]
    mov rsi, r8
    mov rdx, r9
    mov ecx, eax
    call fact
    # a running one's process, its memory, and the log
    mov rdi, rbx
    call row_pid
    test eax, eax
    jz 52f
    mov r12d, eax
    lea rdi, [rip + lp_sb]
    call sb_clear
    lea rdi, [rip + lp_sb]
    mov esi, r12d
    call sb_push_u64
    lea rdi, [rip + .Lf_process]
    mov rsi, [rip + lp_sb + SB_ptr]
    mov rdx, [rip + lp_sb + SB_len]
    COLOR ecx, T_FG
    call fact
    lea rdi, [rip + lp_sb]
    call sb_clear
    mov edi, r12d
    call mem_of
    test rax, rax
    jz 51f
    lea rdi, [rip + lp_sb]
    mov rsi, rax
    call extres_push_bytes
51: lea rdi, [rip + .Lf_memory]
    mov rsi, [rip + lp_sb + SB_ptr]
    mov rdx, [rip + lp_sb + SB_len]
    COLOR ecx, T_FG
    call fact
52: mov rdi, rbx
    call row_log
    test rdx, rdx
    jz 53f
    lea rdi, [rip + .Lf_log]
    mov rsi, rax
    COLOR ecx, T_FG
    call fact
53: FIELD rbx, LSF_LANG
    lea rdi, [rip + .Lf_languages]
    mov rsi, rax
    COLOR ecx, T_FG
    call fact
    FIELD rbx, LSF_LATEST
    test rdx, rdx
    jz 6f
    lea rdi, [rip + .Lf_newer]
    mov rsi, rax
    COLOR ecx, T_ACCENT
    call fact
6:  FIELD rbx, LSF_SOURCE
    lea rdi, [rip + .Lf_source]
    mov rsi, rax
    COLOR ecx, T_FG
    call fact
    FIELD rbx, LSF_PATH
    lea rdi, [rip + .Lf_command]
    mov rsi, rax
    COLOR ecx, T_FG
    call fact
    FIELD rbx, LSF_ERROR
    test rdx, rdx
    jz 7f
    lea rdi, [rip + .Lf_error]
    mov rsi, rax
    COLOR ecx, T_ERROR
    call fact
7:  M eax, MI_16
    add [rip + lp_y], eax
    mov eax, [rip + lp_x]
    mov [rip + lp_bx], eax
    cmp qword ptr [rip + lp_kind], LSK_TOOLS    # a tool is not a process: nothing to restart or log
    je 9f
    mov edi, ID_LP + 8
    lea rsi, [rip + .Lb_restart]
    xor edx, edx
    call row_btn
    test eax, UB_CLICK
    jz 8f
    mov rdi, rbx
    lea rsi, [rip + .La_restart]
    call lspsrv_action_cstr
8:  mov edi, ID_LP + 9
    lea rsi, [rip + .Lb_log]
    xor edx, edx
    call row_btn
    test eax, UB_CLICK
    jz 9f
    mov rdi, rbx
    call open_log               # its log in a tab, else the extension is asked
    test eax, eax
    jnz 9f
    mov rdi, rbx
    lea rsi, [rip + .La_log]
    call lspsrv_action_cstr
9:  M eax, MI_40
    add [rip + lp_y], eax
    EPILOGUE

# fact(label cstr, ptr, len, argb): a line of the server's page ("-" for an empty value)
fact:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov [rsp], ecx
    test r13, r13
    jnz 1f
    lea r12, [rip + .Ls_dash]
    mov r13d, 1
1:  lea rdi, [rip + g_face_small]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_28
    mov r8, rbx
    COLOR r9d, T_MUTED
    call text_cs
    mov edi, 120
    call sc
    add eax, [rip + lp_x]
    mov r14d, eax
    mov edi, eax
    mov esi, [rip + lp_y]
    mov edx, [rip + lp_x]
    add edx, [rip + lp_w]
    sub edx, eax
    M ecx, MI_28
    call gfx_clip_push
    mov eax, [rsp]
    push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, r14d
    mov edx, [rip + lp_y]
    M ecx, MI_28
    mov r8, r12
    mov r9, r13
    call ui_text_v
    add rsp, 16
    call gfx_clip_pop
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call dump_line
    M eax, MI_28
    add [rip + lp_y], eax
    EPILOGUE

# ---------------- Browse ----------------

# ci_contains(hay, hlen, needle, nlen) -> eax 1 when the needle is in the hay, ASCII case ignored
ci_contains:
    PROLOGUE
    mov eax, 1
    test rcx, rcx
    jz 9f
    xor eax, eax
    cmp rcx, rsi
    ja 9f
    mov r8, rsi
    sub r8, rcx                 # the last start
    xor r9d, r9d
1:  cmp r9, r8
    ja 8f
    xor r10d, r10d
2:  cmp r10, rcx
    jae 7f
    lea rsi, [rdi + r9]
    movzx eax, byte ptr [rsi + r10]
    movzx r11d, byte ptr [rdx + r10]
    or eax, 0x20
    or r11d, 0x20
    cmp eax, r11d
    jne 3f
    inc r10
    jmp 2b
3:  inc r9
    jmp 1b
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
9:  EPILOGUE

# matches(LSR*) -> eax 1 when the search is empty or names the entry (its name, description or
#   languages)
matches:
    PROLOGUE
    mov rbx, rdi
    lea rdi, [rip + lp_search]
    call tf_text
    mov r12, rax
    mov r13, rdx
    mov eax, 1
    test r13, r13
    jz 9f
    xor r14d, r14d
1:  cmp r14d, 3
    jae 8f
    lea rax, [rip + match_fields]
    mov eax, [rax + r14*4]
    shl rax, 4
    mov rdi, [rbx + rax + LSR_str]
    mov rsi, [rbx + rax + LSR_str + 8]
    mov rdx, r12
    mov rcx, r13
    call ci_contains
    test eax, eax
    jnz 9f
    inc r14d
    jmp 1b
8:  xor eax, eax
9:  EPILOGUE

draw_browse:
    PROLOGUE 16
    mov dword ptr [rip + lp_search + TF_id], ID_LP + 5
    xor r9d, r9d
    cmp dword ptr [rip + g_focus], FOCUS_LSP_SEARCH
    jne 1f
    mov r9d, 1
1:  KTEXT rax, kt_search
    push rax
    push rax
    lea rdi, [rip + lp_search]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    mov ecx, [rip + lp_w]
    M r8d, MI_32
    call ui_textfield
    add rsp, 16
    test eax, UB_PRESS
    jz 2f
    mov dword ptr [rip + g_focus], FOCUS_LSP_SEARCH
    mov dword ptr [rip + g_dirty], 1
2:  mov edi, [rip + lp_x]
    mov esi, [rip + lp_y]
    mov edx, [rip + lp_w]
    M ecx, MI_32
    call rect
    lea rdi, [rip + .Ls_search]
    xor esi, esi
    xor edx, edx
    call log_at
    M eax, MI_40
    add [rip + lp_y], eax
    # where the catalog comes from
    lea rdi, [rip + lp_sb]
    call sb_clear
    call lspsrv_cat_tag
    test rdx, rdx
    jz 3f
    lea rdi, [rip + lp_sb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + lp_sb]
    lea rsi, [rip + .Ls_sep]
    call sb_push_cstr
3:  call lspsrv_cat_count
    lea rdi, [rip + lp_sb]
    mov esi, eax
    call push_int
    lea rdi, [rip + lp_sb]
    KTEXT rsi, kt_cat_tail
    call sb_push_cstr
    call sbz
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_24
    COLOR r9d, T_MUTED
    call text_cs
    M eax, MI_32
    add [rip + lp_y], eax
    # the entries the search leaves
    xor ebx, ebx                # matching
    xor r12d, r12d
4:  mov rdi, r12
    call lspsrv_cat_row
    test rax, rax
    jz 6f
    inc r12
    mov r13, rax
    mov rdi, rax
    call matches
    test eax, eax
    jz 4b
    inc ebx
    cmp ebx, LP_SHOWN
    ja 4b
    lea edi, [r12 - 1]
    mov rsi, r13
    call draw_entry
    jmp 4b
6:  KTEXT rsi, kt_no_match
    test ebx, ebx
    jz 7f
    cmp ebx, LP_SHOWN
    jbe 9f
    lea rdi, [rip + lp_sb]
    call sb_clear
    lea rdi, [rip + lp_sb]
    lea rsi, [rip + .Ls_and]
    call sb_push_cstr
    lea rdi, [rip + lp_sb]
    lea esi, [rbx - LP_SHOWN]
    call push_int
    lea rdi, [rip + lp_sb]
    lea rsi, [rip + .Ls_more]
    call sb_push_cstr
    call sbz
    mov rsi, rax
7:  mov r8, rsi
    lea rdi, [rip + g_face_small]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_28
    COLOR r9d, T_MUTED
    call text_cs
    M eax, MI_28
    add [rip + lp_y], eax
9:  EPILOGUE

.bss
dw_x: .long 0
dw_y: .long 0
dw_color: .long 0
.text
# fit_line(face, ptr, len, width) -> rax the bytes of the text that fit in the width, cut at a space
#   (len when all of it fits, or when no space comes soon enough)
fit_line:
    PROLOGUE 16
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15d, ecx
    call text_width
    cmp eax, r15d
    jle 8f
    xor ebx, ebx                # the last space that fits
    mov qword ptr [rsp], 1
1:  mov rcx, [rsp]
    cmp rcx, r14
    jae 2f
    cmp byte ptr [r13 + rcx], ' '
    jne 3f
    mov rdi, r12
    mov rsi, r13
    mov rdx, rcx
    call text_width
    cmp eax, r15d
    jg 2f
    mov rbx, [rsp]
3:  inc qword ptr [rsp]
    jmp 1b
2:  test rbx, rbx
    jz 8f
    mov rax, rbx
    jmp 9f
8:  mov rax, r14
9:  EPILOGUE

# desc_walk(ptr, len, width, draw) -> eax the lines the text takes wrapped to the width (1 to 4; what is
#   left after the fourth is cut by the clip); draw 1 draws them, MI_20 apart, at dw_x, dw_y in dw_color
desc_walk:
    PROLOGUE 16
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    mov r15d, ecx
    xor ebx, ebx
1:  lea rdi, [rip + g_face_small]
    mov rsi, r12
    mov rdx, r13
    mov ecx, r14d
    cmp ebx, 3                  # the last line allowed takes all that is left
    jne 2f
    mov ecx, 0x7fffffff
2:  call fit_line
    mov [rsp], rax
    test r15d, r15d
    jz 3f
    mov r8, r12
    mov r9, rax
    mov eax, [rip + dw_color]
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rip + dw_x]
    mov edx, [rip + g_mt + 4*MI_20]
    imul edx, ebx
    add edx, [rip + dw_y]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
3:  inc ebx
    mov rax, [rsp]
    add r12, rax
    sub r13, rax
    jbe 9f
    cmp byte ptr [r12], ' '
    jne 4f
    inc r12
    dec r13
    jz 9f
4:  cmp ebx, 4
    jb 1b
9:  mov eax, ebx
    EPILOGUE

# draw_entry(index, LSR*): a catalog entry, with Install, Installing, Installed or why it cannot be. Its
#   description (or that reason) wraps, and the card is as much higher as the lines it takes.
draw_entry:
    PROLOGUE 64
    mov r12d, edi
    mov rbx, rsi
    mov eax, [rip + lp_y]
    mov [rsp + 4], eax
    # the description and how much of it the first line holds
    FIELD rbx, LCF_DESC
    cmp qword ptr [rbx + LSR_state], LCS_UNSUPPORTED
    jne 0f
    FIELD rbx, LCF_NOTE
0:  mov [rsp + 24], rax
    mov [rsp + 32], rdx
    lea rdi, [rip + .Lb_install]
    call label_w
    mov ecx, [rip + lp_w]       # between the text's x and the room kept before the right side
    sub ecx, eax
    sub ecx, [rip + g_mt + 4*MI_16]
    sub ecx, [rip + g_mt + 4*MI_32]
    sub ecx, [rip + g_mt + 4*MI_16]
    sub ecx, [rip + g_mt + 4*MI_32]
    sub ecx, [rip + g_mt + 4*MI_14]
    mov [rsp + 40], ecx
    mov rdi, [rsp + 24]
    mov rsi, [rsp + 32]
    mov edx, ecx
    xor ecx, ecx
    call desc_walk
    dec eax
    imul eax, [rip + g_mt + 4*MI_20]
    add eax, [rip + g_mt + 4*MI_64]
    mov [rsp + 16], eax         # the card's height
    mov edi, [rip + lp_x]
    mov esi, [rsp + 4]
    mov edx, [rip + lp_w]
    mov ecx, [rsp + 16]
    mov r8d, T_PANEL
    call card
    mov edi, [rip + lp_x]
    mov esi, [rsp + 4]
    mov edx, [rip + lp_w]
    mov ecx, [rsp + 16]
    call rect
    FIELD rbx, LCF_NAME
    mov rsi, rax
    lea rdi, [rip + .Ls_entry]
    call log_at
    # the right side: Install, or a word
    lea rcx, [rip + .Lb_install]
    mov rdi, rcx
    call label_w
    mov r13d, [rip + lp_x]
    add r13d, [rip + lp_w]
    sub r13d, [rip + g_mt + 4*MI_16]
    sub r13d, eax
    mov [rsp + 8], r13d         # where the text ends
    # badge by languages, name and version
    FIELD rbx, LCF_LANGS
    test rdx, rdx
    jnz 1f
    FIELD rbx, LCF_NAME
1:  mov rcx, rax
    mov r8, rdx
    mov edi, [rip + lp_x]
    add edi, [rip + g_mt + 4*MI_16]
    mov esi, [rsp + 4]
    M eax, MI_64
    sub eax, [rip + g_mt + 4*MI_32]
    sar eax, 1
    add esi, eax
    M edx, MI_32
    call badge_at
    mov eax, [rip + lp_x]
    add eax, [rip + g_mt + 4*MI_16]
    add eax, [rip + g_mt + 4*MI_32]
    add eax, [rip + g_mt + 4*MI_14]
    mov [rsp + 12], eax         # the text's x
    mov edi, eax
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    sub edx, [rip + g_mt + 4*MI_32]
    sub edx, eax
    mov ecx, [rsp + 16]
    call gfx_clip_push
    FIELD rbx, LCF_NAME
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_FG
    push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, [rsp + 12 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_12]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    add eax, [rip + g_mt + 4*MI_8]
    mov r14d, eax
    FIELD rbx, LCF_VERSION
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, r14d
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_12]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    add eax, [rip + g_mt + 4*MI_8]
    mov r14d, eax
    FIELD rbx, LCF_LANGS
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, r14d
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_12]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    # the description, or why it cannot be installed: its first line, and the rest under it
    COLOR ecx, T_MUTED
    cmp qword ptr [rbx + LSR_state], LCS_UNSUPPORTED
    jne 2f
    COLOR ecx, T_WARNING
2:  mov [rip + dw_color], ecx
    mov eax, [rsp + 12]
    mov [rip + dw_x], eax
    mov eax, [rsp + 4]
    add eax, [rip + g_mt + 4*MI_32]
    add eax, [rip + g_mt + 4*MI_2]
    mov [rip + dw_y], eax
    mov rdi, [rsp + 24]
    mov rsi, [rsp + 32]
    mov edx, [rsp + 40]
    mov ecx, 1
    call desc_walk
    call gfx_clip_pop
    mov edx, [rsp + 4]
    M eax, MI_64
    sub eax, [rip + g_mt + 4*MI_32]
    sar eax, 1
    add edx, eax
    mov r15d, edx               # the right side's y
    # being installed (its row in the list says so): the word, where the button was
    FIELD rbx, LCF_NAME
    mov rdi, rax
    mov rsi, rdx
    call lspsrv_find
    test rax, rax
    jz 20f
    cmp qword ptr [rax + LSR_state], LSS_INSTALLING
    jne 20f
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 8]
    sub esi, [rip + g_mt + 4*MI_24]
    mov edx, r15d
    M ecx, MI_32
    lea r8, [rip + .Lw_installing]
    COLOR r9d, T_ACCENT
    call text_cs
    jmp 9f
20: mov rax, [rbx + LSR_state]
    cmp rax, LCS_AVAILABLE
    jne 3f
    lea edi, [r12 + ID_LP + 0x6000]
    mov esi, [rsp + 8]
    mov edx, r15d
    lea rcx, [rip + .Lb_install]
    mov r8d, 1
    call btn
    test eax, UB_CLICK
    jz 9f
    mov rdi, rbx
    lea rsi, [rip + .La_install]
    call lspsrv_action_cstr
    jmp 9f
3:  cmp rax, LCS_INSTALLED
    jne 4f
    # installed: a tick and the word, ending where the button would
    lea rdi, [rip + .Lt_installed]
    call strlen
    mov rdx, rax
    lea rsi, [rip + .Lt_installed]
    lea rdi, [rip + g_face_ui]
    call text_width
    mov r13d, [rip + lp_x]
    add r13d, [rip + lp_w]
    sub r13d, [rip + g_mt + 4*MI_16]
    sub r13d, eax
    mov edi, IC_CHECK
    mov esi, r13d
    sub esi, [rip + g_mt + 4*MI_20]
    mov edx, r15d
    add edx, [rip + g_mt + 4*MI_8]
    M ecx, MI_16
    COLOR r8d, T_SUCCESS
    call icon_draw
    lea rdi, [rip + g_face_ui]
    mov esi, r13d
    mov edx, r15d
    M ecx, MI_32
    lea r8, [rip + .Lt_installed]
    COLOR r9d, T_SUCCESS
    call text_cs
    jmp 9f
4:  lea rdi, [rip + g_face_small]
    mov esi, [rsp + 8]
    mov edx, r15d
    M ecx, MI_32
    lea r8, [rip + .Lt_unsupported]
    COLOR r9d, T_MUTED
    call text_cs
9:  mov eax, [rsp + 16]
    add eax, [rip + g_mt + 4*MI_8]
    add [rip + lp_y], eax
    EPILOGUE

# ---------------- Updates ----------------

# is_update(LSR*) -> eax 1 when the row is an installed server with a newer version (Updates lists
#   it): not a found one, not one that is not installed (Browse and its own page install those)
is_update:
    xor eax, eax
    cmp qword ptr [rdi + LSR_state], LSS_FOUND
    je 9f
    cmp qword ptr [rdi + LSR_state], LSS_REGISTRY
    je 9f
    cmp qword ptr [rdi + LSR_state], LSS_LANGUAGE
    je 9f
    cmp qword ptr [rdi + LSR_state], LSS_MISSING
    je 9f
    cmp qword ptr [rdi + LSR_str + LSF_LATEST * 16 + 8], 0
    je 9f
    inc eax
9:  ret

draw_updates:
    PROLOGUE 16
    mov edi, 2
    call tab_count
    mov ebx, eax
    lea rdi, [rip + lp_sb]
    call sb_clear
    lea rdi, [rip + lp_sb]
    mov esi, ebx
    call push_int
    lea rsi, [rip + .Ls_updates_tail]
    cmp ebx, 1
    jne 11f
    lea rsi, [rip + .Ls_update_tail]
11: lea rdi, [rip + lp_sb]
    call sb_push_cstr
    call sbz
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_32
    COLOR r9d, T_MUTED
    call text_cs
    test ebx, ebx
    jz 5f
    lea rdi, [rip + .Lb_update_all]
    call label_w
    mov esi, [rip + lp_x]
    add esi, [rip + lp_w]
    sub esi, eax
    mov edi, ID_LP + 4
    mov edx, [rip + lp_y]
    lea rcx, [rip + .Lb_update_all]
    mov r8d, 1
    call btn
    test eax, UB_CLICK
    jz 2f
    xor r12d, r12d
1:  mov rdi, r12
    call lspsrv_row
    test rax, rax
    jz 2f
    inc r12
    mov r13, rax
    mov rdi, rax
    call is_update
    test eax, eax
    jz 1b
    cmp qword ptr [r13 + LSR_state], LSS_INSTALLING     # already on its way
    je 1b
    mov rdi, r13
    lea rsi, [rip + .La_update]
    call lspsrv_action_cstr
    jmp 1b
2:  M eax, MI_48
    add [rip + lp_y], eax
    xor r12d, r12d
3:  mov rdi, r12
    call lspsrv_row
    test rax, rax
    jz 9f
    inc r12
    mov r13, rax
    mov rdi, rax
    call is_update
    test eax, eax
    jz 3b
    lea edi, [r12 - 1]
    mov rsi, r13
    call draw_update_row
    jmp 3b
5:  M eax, MI_32
    add [rip + lp_y], eax
    lea rdi, [rip + g_face_ui]
    mov esi, [rip + lp_x]
    mov edx, [rip + lp_y]
    M ecx, MI_28
    KTEXT r8, kt_up_to_date
    COLOR r9d, T_SUCCESS
    call text_cs
    M eax, MI_40
    add [rip + lp_y], eax
9:  EPILOGUE

# draw_update_row(index, LSR*): VERSION → LATEST, Update and Open
draw_update_row:
    PROLOGUE 32
    mov r12d, edi
    mov rbx, rsi
    mov eax, [rip + lp_y]
    mov [rsp + 4], eax
    mov edi, [rip + lp_x]
    mov esi, eax
    mov edx, [rip + lp_w]
    M ecx, MI_64
    mov r8d, T_PANEL
    call card
    lea rdi, [rip + .Lb_open]
    call label_w
    mov r13d, [rip + lp_x]
    add r13d, [rip + lp_w]
    sub r13d, [rip + g_mt + 4*MI_16]
    sub r13d, eax
    mov [rsp + 8], r13d         # Open's x; Update is at its left
    lea rdi, [rip + .Lb_update]
    call label_w
    sub r13d, eax
    sub r13d, [rip + g_mt + 4*MI_8]
    mov [rsp + 16], r13d
    mov edi, [rip + lp_x]
    mov esi, [rsp + 4]
    mov rdx, rbx
    lea ecx, [r13 - 8]
    call row_head
    mov [rsp + 12], eax
    lea rdi, [rip + lp_sb]
    call sb_clear
    cmp qword ptr [rbx + LSR_state], LSS_INSTALLING     # "Installing… · " while it is
    jne 1f
    lea rdi, [rip + lp_sb]
    lea rsi, [rip + .Lw_installing]
    call sb_push_cstr
    lea rdi, [rip + lp_sb]
    lea rsi, [rip + .Ls_sep]
    call sb_push_cstr
    lea rdi, [rip + .Ls_installing_row]
    FIELD rbx, LSF_ID
    mov rsi, rax
    call dump_line
1:  FIELD rbx, LSF_VERSION
    lea rdi, [rip + lp_sb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + lp_sb]
    lea rsi, [rip + .Ls_arrow]
    call sb_push_cstr
    FIELD rbx, LSF_LATEST
    lea rdi, [rip + lp_sb]
    mov rsi, rax
    call sb_push
    FIELD rbx, LSF_SOURCE
    test rdx, rdx
    jz 1f
    push rax
    push rdx
    lea rdi, [rip + lp_sb]
    lea rsi, [rip + .Ls_sep]
    call sb_push_cstr
    pop rdx
    pop rsi
    lea rdi, [rip + lp_sb]
    call sb_push
1:  mov edi, [rsp + 12]         # the line ends before the buttons
    mov esi, [rsp + 4]
    mov edx, [rsp + 16]
    sub edx, [rip + g_mt + 4*MI_8]
    sub edx, edi
    M ecx, MI_64
    call gfx_clip_push
    call sbz
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 12]
    mov edx, [rsp + 4]
    add edx, [rip + g_mt + 4*MI_32]
    add edx, [rip + g_mt + 4*MI_2]
    M ecx, MI_20
    COLOR r9d, T_MUTED
    call text_cs
    call gfx_clip_pop
    mov edx, [rsp + 4]
    M eax, MI_64
    sub eax, [rip + g_mt + 4*MI_32]
    sar eax, 1
    add edx, eax
    mov [rsp + 20], edx
    cmp qword ptr [rbx + LSR_state], LSS_INSTALLING     # on its way: no Update
    je 15f
    lea edi, [r12 + ID_LP + 0xc000]
    mov esi, [rsp + 16]
    lea rcx, [rip + .Lb_update]
    mov r8d, 1
    call btn
    test eax, UB_CLICK
    jz 15f
    mov rdi, rbx
    lea rsi, [rip + .La_update]
    call lspsrv_action_cstr
15: lea edi, [r12 + ID_LP + 0x7000]
    mov esi, [rsp + 8]
    mov edx, [rsp + 20]
    lea rcx, [rip + .Lb_open]
    xor r8d, r8d
    call btn
    test eax, UB_CLICK
    jz 2f
    mov rdi, rbx
    call open_detail
2:  M eax, MI_64
    add eax, [rip + g_mt + 4*MI_8]
    add [rip + lp_y], eax
    EPILOGUE

# ---------------- the status bar ----------------

# lang_in(list ptr, len, name cstr) -> eax 1 when the name is one of the list's ", "-separated items
lang_in:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, rdx
    call strlen
    mov r14, rax
    xor r15d, r15d              # an item's start
1:  cmp r15, r12
    jae 8f
    mov rcx, r15                # its end: the comma or the list's end
2:  cmp rcx, r12
    jae 3f
    cmp byte ptr [rbx + rcx], ','
    je 3f
    inc rcx
    jmp 2b
3:  mov rdx, rcx
    sub rdx, r15
    cmp rdx, r14
    jne 4f
    push rcx
    push rcx
    lea rdi, [rbx + r15]
    mov rsi, r13
    mov rdx, r14
    call memeq
    pop rcx
    pop rcx
    test eax, eax
    jnz 9f
4:  lea r15, [rcx + 1]          # past ", "
5:  cmp r15, r12
    jae 8f
    cmp byte ptr [rbx + r15], ' '
    jne 1b
    inc r15
    jmp 5b
8:  xor eax, eax
9:  EPILOGUE

# status_row() -> rax the server row (not a found one) whose languages hold the language of the
#   document on screen, or 0
status_row:
    PROLOGUE
    mov rdi, [rip + g_doc]
    test rdi, rdi
    jz 8f
    mov rax, [rdi + DOC_lang]
    test rax, rax
    jz 8f
    mov r12, [rax + GR_name]
    test r12, r12
    jz 8f
    xor ebx, ebx
1:  mov rdi, rbx
    call lspsrv_row
    test rax, rax
    jz 9f
    inc rbx
    cmp qword ptr [rax + LSR_state], LSS_FOUND
    je 1b
    mov r13, rax
    mov rdi, [r13 + LSR_str + LSF_LANG * 16]
    mov rsi, [r13 + LSR_str + LSF_LANG * 16 + 8]
    mov rdx, r12
    call lang_in
    test eax, eax
    jz 1b
    mov rax, r13
    EPILOGUE
8:  xor eax, eax
9:  EPILOGUE

# FN lsppage_status(right, y, h) -> eax the right edge left of it: "● NAME" for the server of the
#   document on screen, in its state's color; a click opens its page
FN lsppage_status
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov edi, LSK_SERVERS        # the page shown sets its own list again when it draws
    call lspsrv_kind
    mov dword ptr [rip + lp_st_w], 0
    call status_row
    test rax, rax
    jz 8f
    mov rbx, rax
    lea rdi, [rip + g_face_small]
    mov rsi, [rbx + LSR_str + LSF_NAME * 16]
    mov rdx, [rbx + LSR_str + LSF_NAME * 16 + 8]
    call text_width
    add eax, [rip + g_mt + 4*MI_8]      # the dot and its gap
    add eax, [rip + g_mt + 4*MI_6]
    add eax, [rip + g_mt + 4*MI_16]     # padding
    mov r12d, eax                       # the item's width
    mov r13d, [rsp]
    sub r13d, eax                       # its x
    mov [rip + lp_st_x], r13d
    mov eax, [rsp + 4]
    mov [rip + lp_st_y], eax
    mov [rip + lp_st_w], r12d
    mov eax, [rsp + 8]
    mov [rip + lp_st_h], eax
    mov rax, [rbx + LSR_str + LSF_ID * 16 + 8]
    mov [rip + lp_st_idlen], rax
    cmp rax, LP_ID_MAX
    ja 1f
    lea rdi, [rip + lp_st_id]
    mov rsi, [rbx + LSR_str + LSF_ID * 16]
    mov rdx, rax
    call memcpy
1:  mov edi, ID_LP + 10
    mov esi, r13d
    mov edx, [rsp + 4]
    mov ecx, r12d
    mov r8d, [rsp + 8]
    call ui_hbtn
    mov [rsp + 12], eax
    test eax, UB_HOVER
    jz 2f
    mov edi, r13d
    mov esi, [rsp + 4]
    mov edx, r12d
    mov ecx, [rsp + 8]
    COLOR r8d, T_HOVER
    call gfx_fill
2:  mov rdi, [rbx + LSR_state]
    call state_color
    mov r9d, eax
    mov edi, r13d
    add edi, [rip + g_mt + 4*MI_8]
    mov esi, [rsp + 8]
    sub esi, [rip + g_mt + 4*MI_8]
    sar esi, 1
    add esi, [rsp + 4]
    M edx, MI_8
    M ecx, MI_8
    M r8d, MI_4
    call gfx_round_rect
    mov r8, [rbx + LSR_str + LSF_NAME * 16]
    mov r9, [rbx + LSR_str + LSF_NAME * 16 + 8]
    COLOR eax, T_FG
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, r13d
    add esi, [rip + g_mt + 4*MI_8]
    add esi, [rip + g_mt + 4*MI_8]
    add esi, [rip + g_mt + 4*MI_6]
    mov edx, [rsp + 4 + 16]
    mov ecx, [rsp + 8 + 16]
    call ui_text_v
    add rsp, 16
    test dword ptr [rsp + 12], UB_CLICK
    jz 3f
    mov rdi, rbx
    call open_detail
    call cmd_lsp_servers
3:  mov eax, r13d
    EPILOGUE
8:  mov eax, [rsp]
    EPILOGUE

# ---------------- the search's keys ----------------

# FN lsppage_field() -> the search field while it has the keyboard
FN lsppage_field
    lea rax, [rip + lp_search]
    ret

# FN lsppage_key(keysym, char, mods) -> eax 1 when handled: Esc clears the search, then gives the
#   keys back; Enter gives them back; the rest edits it
FN lsppage_key
    PROLOGUE
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    cmp r12d, KEY_ESCAPE
    jne 1f
    lea rdi, [rip + lp_search]
    call tf_text
    test rdx, rdx
    jz 2f
    lea rdi, [rip + lp_search]
    call tf_clear
    jmp 8f
1:  cmp r12d, KEY_RETURN
    je 2f
    cmp r12d, KEY_KP_ENTER
    jne 3f
2:  mov dword ptr [rip + g_focus], FOCUS_EDITOR
    jmp 8f
3:  lea rdi, [rip + lp_search]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call tf_key
    test eax, eax
    jz 9f
    mov dword ptr [rip + lp_scroll], 0
8:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
9:  EPILOGUE

# ---------------- headless commands ----------------

# lsp-page: open the page (the list)
c_page:
    PROLOGUE
    call cmd_lsp_servers
    mov qword ptr [rip + lp_detail_len], 0
    xor eax, eax
    EPILOGUE

# tools-page: open the Formatters & Linters page (the list)
c_tools_page:
    PROLOGUE
    call cmd_code_tools
    mov qword ptr [rip + lp_detail_len], 0
    xor eax, eax
    EPILOGUE

# dap-page: open the Debug Adapters page (the list)
c_dap_page:
    PROLOGUE
    call cmd_dap_adapters
    mov qword ptr [rip + lp_detail_len], 0
    xor eax, eax
    EPILOGUE

# lsp-page-tab installed|browse|updates|registries
c_tab:
    PROLOGUE
    mov rbx, rsi
    mov r12, rdx
    xor r13d, r13d
1:  cmp r13d, 4
    jae 9f
    lea rax, [rip + tab_words]
    mov rdx, [rax + r13*8]
    mov rdi, rbx
    mov rsi, r12
    call str_eq_cstr
    test eax, eax
    jnz 2f
    inc r13d
    jmp 1b
2:  mov [rip + lp_tab], r13d
    mov qword ptr [rip + lp_detail_len], 0
    mov dword ptr [rip + lp_scroll], 0
    mov dword ptr [rip + g_dirty], 1
9:  xor eax, eax
    EPILOGUE

# lsp-page-search TEXT: Browse's search
c_search:
    PROLOGUE
    mov rbx, rsi
    mov r12, rdx
    lea rdi, [rip + lp_search]
    mov rsi, rbx
    mov rdx, r12
    call tf_set
    mov dword ptr [rip + g_dirty], 1
    xor eax, eax
    EPILOGUE

# print-lsp-status: "status ID at=X,Y,W,H" for the status bar's item, or "status none"
c_status:
    mov [rip + lp_out], rdi
    PROLOGUE
    cmp dword ptr [rip + lp_st_w], 0
    jne 1f
    mov rdi, [rip + lp_out]
    lea rsi, [rip + .Ls_status_none]
    call sb_push_cstr
    jmp 9f
1:  lea rdi, [rip + lp_sb]
    call sb_clear
    mov rax, [rip + lp_dump + SB_len]
    mov [rsp], rax
    mov edi, [rip + lp_st_x]
    mov esi, [rip + lp_st_y]
    mov edx, [rip + lp_st_w]
    mov ecx, [rip + lp_st_h]
    call rect
    lea rdi, [rip + .Ls_status]
    lea rsi, [rip + lp_st_id]
    mov rdx, [rip + lp_st_idlen]
    call log_at                 # onto the dump's end: copied out, then cut off again
    mov rax, [rsp]
    mov rsi, [rip + lp_dump + SB_ptr]
    add rsi, rax
    mov rdx, [rip + lp_dump + SB_len]
    sub rdx, rax
    mov rdi, [rip + lp_out]
    call sb_push
    mov rax, [rsp]
    mov [rip + lp_dump + SB_len], rax
9:  xor eax, eax
    EPILOGUE

# print-lsp-page: what the last frame drew ("tab=…", then a line per row, button and fact)
c_print:
    mov [rip + lp_out], rdi
    PROLOGUE
    mov rdi, [rip + lp_out]
    lea rsi, [rip + .Ls_tab_eq]
    call sb_push_cstr
    mov eax, [rip + lp_tab]
    lea rcx, [rip + tab_words]
    mov rsi, [rcx + rax*8]
    mov rdi, [rip + lp_out]
    call sb_push_cstr
    mov rdi, [rip + lp_out]
    mov esi, 10
    call sb_push_byte
    mov rdi, [rip + lp_out]
    mov rsi, [rip + lp_dump + SB_ptr]
    mov rdx, [rip + lp_dump + SB_len]
    call sb_push
    xor eax, eax
    EPILOGUE

.section .rodata
.Lt_title: .asciz "Language Servers"
.Lt_none: .asciz "No extension lists language servers: install flint-editor/lsp from the Extensions page."
.Lt_no_servers: .asciz "No language servers yet: Browse installs one."
.Lt_found: .asciz "Found on your PATH, not in lsp.ini"
.Lt_no_match: .asciz "No server matches the search."
.Lt_installed: .asciz "Installed"
.Lt_unsupported: .asciz "Unsupported"
.Lt_up_to_date: .asciz "Every language server is up to date."
.Lph_search: .asciz "Search language servers"
.Lb_use: .asciz "Use"
.Lb_ignore: .asciz "Ignore"
.Lb_install: .asciz "Install"
.Lb_open: .asciz "Open"
.Lb_update_to: .asciz "Update to "
.Lb_install_v: .asciz "Install "
.Lb_update: .asciz "Update"
.Lb_update_all: .asciz "Update all"
.Lb_restart: .asciz "Restart"
.Lb_log: .asciz "Show log"
.La_enable: .asciz "enable"
.La_disable: .asciz "disable"
.La_use: .asciz "use"
.La_ignore: .asciz "ignore"
.La_install: .asciz "install"
.La_update: .asciz "update"
.La_restart: .asciz "restart"
.La_log: .asciz "log"
.Lf_status: .asciz "Status"
.Lf_languages: .asciz "Languages"
.Lf_newer: .asciz "Newer version"
.Lf_source: .asciz "Source"
.Lf_command: .asciz "Command"
.Lf_error: .asciz "Error"
.Lf_process: .asciz "Process"
.Lf_memory: .asciz "Memory"
.Lf_log: .asciz "Log"
.Ls_pid: .asciz "pid "
.Ls_proc: .asciz "proc"
.Ls_installing_row: .asciz "installing"
.Ls_servers: .asciz " servers · "
.Ls_server: .asciz " server · "
.Ls_update_tail: .asciz " update · versions at least a week old"
.Ls_running_tail: .asciz " running"
.Ls_cat_tail: .asciz " servers · versions at least a week old"
.Ls_updates_tail: .asciz " updates · versions at least a week old"
.Ls_update_available: .asciz "Update available"
.Ls_upd_arrow: .ascii "\xe2\x86\x92 "    # 4 bytes (→ and a space), no NUL needed
.Ls_sep: .asciz " · "
.Ls_arrow: .asciz " -> "
.Ls_and: .asciz "and "
.Ls_more: .asciz " more: narrow the search"
.Ls_dash: .asciz "-"
.Ls_at: .asciz " at="
.Ls_button: .asciz "button"
.Ls_row: .asciz "row"
.Ls_entry: .asciz "entry"
.Ls_search: .asciz "search"
.Ls_back: .asciz "back"
.Ls_switch_on: .asciz "switch-on"
.Ls_switch_off: .asciz "switch-off"
.Ls_view_list: .asciz "view=list"
.Ls_view_detail: .asciz "view=detail"
.Ls_tab_eq: .asciz "tab="
.Ls_w_installed: .asciz "installed"
.Ls_w_browse: .asciz "browse"
.Ls_w_updates: .asciz "updates"
.Ls_tn_installed: .asciz "Installed"
.Ls_tn_browse: .asciz "Browse"
.Ls_tn_updates: .asciz "Updates"
.Lw_running: .asciz "Running"
.Lw_idle: .asciz "Idle"
.Lw_starting: .asciz "Starting"
.Lw_off: .asciz "Off"
.Lw_failed: .asciz "Failed to start"
.Lw_missing: .asciz "Not installed"
.Lw_found: .asciz "On the PATH"
.Lw_installing: .asciz "Installing\xe2\x80\xa6"
.Lc_page: .asciz "lsp-page"
.Lc_dap_page: .asciz "dap-page"
.Lc_tools_page: .asciz "tools-page"
.Ltd_no_match: .asciz "No adapter matches the search."
.Ltd_up_to_date: .asciz "Every debug adapter is up to date."
.Ltt_title: .asciz "Formatters & Linters"
.Ltt_none: .asciz "No extension lists formatters and linters: install flint-editor/format from the Extensions page."
.Ltt_no_rows: .asciz "No formatters or linters in use yet: Browse installs one."
.Ltt_found: .asciz "Found here, not in use"
.Ltt_no_match: .asciz "No tool matches the search."
.Ltt_up_to_date: .asciz "Every installed tool is up to date."
.Lpht_search: .asciz "Search formatters and linters"
.Lst_many: .asciz " tools · "
.Lst_one: .asciz " tool · "
.Lst_cat_tail: .asciz " tools · versions at least a week old"
.Lwt_off: .asciz "Not in use"
.Lwt_failed: .asciz "Failed to install"
.Lwt_found: .asciz "Found"
.Lwt_registry: .asciz "Registry"
.Ls_tn_registries: .asciz "Registries"
.Ls_w_registries: .asciz "registries"
.Ls_registry: .asciz "registry"
.Lb_remove: .asciz "Remove"
.Lb_add_registry: .asciz "Add registry\xe2\x80\xa6"
.La_remove: .asciz "remove"
.La_add_registry: .asciz "add-registry"
.Lt_registry_note: .asciz "A registry is an https URL or a folder with a registry.json. Yours win over mason-registry."
.Ltd_title: .asciz "Debug Adapters"
.Ltd_none: .asciz "No extension lists debug adapters: install flint-editor/debug from the Extensions page."
.Ltd_no_rows: .asciz "No debug adapters yet: Browse installs one."
.Ltd_found: .asciz "Found on your PATH, not in use"
.Lphd_search: .asciz "Search debug adapters"
.Lsd_many: .asciz " adapters · "
.Lsd_one: .asciz " adapter · "
.Lsd_cat_tail: .asciz " adapters · versions at least a week old"
.Lsd_running_tail: .asciz " in use"
.Lwd_running: .asciz "In use"
.Lwd_idle: .asciz "Ready"
.Lc_tab: .asciz "lsp-page-tab"
.Lc_search: .asciz "lsp-page-search"
.Lc_print: .asciz "print-lsp-page"
.Lc_status: .asciz "print-lsp-status"
.Ls_status: .asciz "status"
.Ls_status_none: .asciz "status none\n"
.p2align 3
state_words: .quad .Lw_running, .Lw_idle, .Lw_starting, .Lw_off, .Lw_failed, .Lw_missing, .Lw_found
    .quad .Lw_installing
state_words_dap: .quad .Lwd_running, .Lwd_idle, .Lw_starting, .Lw_off, .Lw_failed, .Lw_missing, .Lw_found
    .quad .Lw_installing
state_words_tool: .quad .Lwd_running, .Lwd_idle, .Lw_starting, .Lwt_off, .Lwt_failed, .Lw_missing, .Lwt_found
    .quad .Lw_installing, .Lwt_registry
kt_state_words: .quad state_words, state_words_dap, state_words_tool
kt_title: .quad .Lt_title, .Ltd_title, .Ltt_title
kt_none: .quad .Lt_none, .Ltd_none, .Ltt_none
kt_no_rows: .quad .Lt_no_servers, .Ltd_no_rows, .Ltt_no_rows
kt_found: .quad .Lt_found, .Ltd_found, .Ltt_found
kt_search: .quad .Lph_search, .Lphd_search, .Lpht_search
kt_many: .quad .Ls_servers, .Lsd_many, .Lst_many
kt_one: .quad .Ls_server, .Lsd_one, .Lst_one
kt_cat_tail: .quad .Ls_cat_tail, .Lsd_cat_tail, .Lst_cat_tail
kt_running_tail: .quad .Ls_running_tail, .Lsd_running_tail, .Lsd_running_tail
kt_no_match: .quad .Lt_no_match, .Ltd_no_match, .Ltt_no_match
kt_up_to_date: .quad .Lt_up_to_date, .Ltd_up_to_date, .Ltt_up_to_date
tab_names: .quad .Ls_tn_installed, .Ls_tn_browse, .Ls_tn_updates, .Ls_tn_registries
tab_words: .quad .Ls_w_installed, .Ls_w_browse, .Ls_w_updates, .Ls_w_registries
match_fields: .long LCF_NAME, LCF_DESC, LCF_LANGS
badge_colors: .long 0xff7fc8d8, 0xffe3c780, 0xffe0a07a, 0xffa7b4e8, 0xff8fb5f0, 0xffa8d08d, 0xffc9a7e8, 0xffe59190
.globl lsppage_ctl
lsppage_ctl:
    .quad .Lc_page, c_page, .Lc_tab, c_tab, .Lc_search, c_search, .Lc_print, c_print
    .quad .Lc_status, c_status, .Lc_dap_page, c_dap_page, .Lc_tools_page, c_tools_page
    .quad 0, 0
