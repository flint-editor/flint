# Search over what was said in every ACP thread of the project (the agents panel's Search tab, acp_tabs.s).
# Its field is the thread list's own search field (aglist_search_field), so the keys reach it as they reach
# the list's. Each thread's transcript (acp_store.s: ".acp-SID.jsonl") is read when the text changes: your
# messages, and the agent's replies with their streamed pieces joined (a reply ends at the next update that is
# not a piece of it). Results are grouped by thread, a row each: who said it, the line around the match with
# the match marked; a click opens the thread at that message, and a band over the box (agsearch_band_*) steps
# through the thread's other matches. Letters are matched without case (ASCII).
#
#   agsearch_page(x, y, w, h)          acp_tabs_page's, for the Search tab
#   agsearch_band_h(AS*, w) -> eax     bands_h's; agsearch_band_draw(AS*, x, y, w) -> eax  bands_draw's
#   agsearch_open(i) -> eax 1          result i opened (a click, agent-search open I)
#   agsearch_step(dir)                 the band's ↑ (-1) and ↓ (1)
#   agsearch_dump(sb)                  print-agent-search: "search QUERY hits=N threads=M" then
#                                      "hit I ROLE K TITLE|SNIPPET" a line each, then "band K/N" when it shows
.include "flint.inc"

.equ HITS_MAX, 300
.equ PER_THREAD, 5              # rows shown per thread (then "N more in this thread")
.equ SNIP, 48                   # characters either side of the match
.equ QMAX, 255
.equ ID_AGS, 0x780000
.equ ID_AGS_ROW, ID_AGS + 0x1000        # + hit
.equ ID_AGS_UP, ID_AGS + 1
.equ ID_AGS_DOWN, ID_AGS + 2
.equ ID_AGS_CLOSE, ID_AGS + 3

STRUCT
F HT_as, 8
F HT_snip, 8            # owned text
F HT_slen, 8
F HT_mpos, 4            # the match in it
F HT_role, 4            # 0 you, 1 the agent
F HT_k, 4               # its order among the thread's matching messages
F HT_pad, 4
ENDSTRUCT HT_SIZE

.bss
.p2align 3
hits: .zero VEC_SIZE
q_buf: .zero QMAX + 1
q_len: .quad 0
n_threads: .quad 0
cur_as: .quad 0                 # scanning: the thread, its matches so far
cur_k: .long 0
cur_pad: .long 0
a_sb: .zero SB_SIZE             # the agent's reply being joined
s_sb: .zero SB_SIZE
pg_scroll: .long 0
pg_content: .long 0
f_as: .quad 0                   # the band: its thread, the match shown, how many
f_k: .long 0
f_n: .long 0
f_q: .zero QMAX + 1
f_qlen: .quad 0

.data
.p2align 3
q_rev: .quad -1                 # the field's revision the results are for

.text

# ci_find(hay, hlen, needle, nlen) -> rax the first place of needle in hay without case (ASCII), -1 none
ci_find:
    test rcx, rcx
    jz 8f
    xor r8d, r8d                # where it is tried
1:  mov rax, rsi
    sub rax, r8
    cmp rax, rcx
    jb 8f
    xor r9d, r9d
2:  cmp r9, rcx
    jae 7f
    lea rax, [r8 + r9]
    movzx eax, byte ptr [rdi + rax]
    lea r10d, [rax - 'A']
    cmp r10d, 25
    ja 3f
    or eax, 0x20
3:  movzx r11d, byte ptr [rdx + r9]
    lea r10d, [r11 - 'A']
    cmp r10d, 25
    ja 4f
    or r11d, 0x20
4:  cmp eax, r11d
    jne 5f
    inc r9
    jmp 2b
5:  inc r8
    jmp 1b
7:  mov rax, r8
    ret
8:  mov rax, -1
    ret

# hits_free(): the results go
hits_free:
    PROLOGUE
    xor ebx, ebx
1:  cmp rbx, [rip + hits + VEC_len]
    jae 2f
    imul rax, rbx, HT_SIZE
    add rax, [rip + hits + VEC_ptr]
    mov rdi, [rax + HT_snip]
    call mem_free
    inc rbx
    jmp 1b
2:  mov qword ptr [rip + hits + VEC_len], 0
    EPILOGUE

# check(role, ptr, len): a message of cur_as: a result when it holds the query
check:
    PROLOGUE 16
    mov [rsp], edi
    mov r12, rsi
    mov r13, rdx
    mov rdi, r12
    mov rsi, r13
    lea rdx, [rip + q_buf]
    mov rcx, [rip + q_len]
    call ci_find
    test rax, rax
    js 9f
    mov r14, rax                # the match
    mov eax, [rip + cur_k]
    mov [rsp + 4], eax
    inc dword ptr [rip + cur_k]
    cmp qword ptr [rip + hits + VEC_len], HITS_MAX
    jae 9f
    mov rbx, r14                # the window: SNIP either side, on character starts
    sub rbx, SNIP
    jns 1f
    xor ebx, ebx
1:  test rbx, rbx
    jz 2f
    movzx eax, byte ptr [r12 + rbx]
    and eax, 0xc0
    cmp eax, 0x80
    jne 2f
    inc rbx
    jmp 1b
2:  mov r15, r14
    add r15, [rip + q_len]
    add r15, SNIP
    cmp r15, r13
    jbe 3f
    mov r15, r13
3:  cmp r15, r13
    jae 4f
    movzx eax, byte ptr [r12 + r15]
    and eax, 0xc0
    cmp eax, 0x80
    jne 4f
    dec r15
    jmp 3b
4:  lea rdi, [rip + s_sb]       # the snippet, lines joined by spaces
    call sb_clear
    mov rcx, rbx
5:  cmp rcx, r15
    jae 6f
    movzx esi, byte ptr [r12 + rcx]
    cmp esi, 10
    je 51f
    cmp esi, 13
    je 51f
    cmp esi, 9
    jne 52f
51: mov esi, ' '
52: push rcx
    push rcx
    lea rdi, [rip + s_sb]
    call sb_push_byte
    pop rcx
    pop rcx
    inc rcx
    jmp 5b
6:  lea rdi, [rip + hits]
    mov esi, HT_SIZE
    call vec_push
    mov r15, rax
    mov rax, [rip + cur_as]
    mov [r15 + HT_as], rax
    mov eax, [rsp]
    mov [r15 + HT_role], eax
    mov eax, [rsp + 4]
    mov [r15 + HT_k], eax
    mov rax, r14
    sub rax, rbx
    mov [r15 + HT_mpos], eax
    mov rdi, [rip + s_sb + SB_ptr]
    mov rsi, [rip + s_sb + SB_len]
    mov [r15 + HT_slen], rsi
    test rsi, rsi
    jz 9f
    call mem_dup
    mov [r15 + HT_snip], rax
9:  EPILOGUE

# flush(): the agent's reply joined so far is checked, then it starts again
flush:
    sub rsp, 8
    mov rdx, [rip + a_sb + SB_len]
    test rdx, rdx
    jz 1f
    mov edi, 1
    mov rsi, [rip + a_sb + SB_ptr]
    call check
    lea rdi, [rip + a_sb]
    call sb_clear
1:  add rsp, 8
    ret

# line(ptr, len): a transcript line
line:
    PROLOGUE
    mov edx, 1000000
    mov ecx, 200
    call json_parse_lim
    test rax, rax
    jz 9f
    mov rbx, rax
    mov rdi, rbx
    lea rsi, [rip + .Lk_u]
    call json_get
    test rax, rax
    jz 3f
    mov r12, rax                # an update: a piece of the agent's reply joins it, any other ends it
    mov rdi, r12
    lea rsi, [rip + .Lk_su]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lv_chunk]
    call json_is
    test eax, eax
    jz 2f
    mov rdi, r12
    lea rsi, [rip + .Lk_content]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_text]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 9f
    lea rdi, [rip + a_sb]
    mov rsi, rax
    call sb_push
    jmp 9f
2:  call flush
    jmp 9f
3:  call flush                  # flint's own line: your message is checked
    mov rdi, rbx
    lea rsi, [rip + .Lk_flint]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lv_user]
    call json_is
    test eax, eax
    jz 9f
    mov rdi, rbx
    lea rsi, [rip + .Lk_text]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 9f
    xor edi, edi
    mov rsi, rax
    call check
9:  EPILOGUE

# scan_as(AS*): acp_rows's callback: one thread's transcript
scan_as:
    PROLOGUE 16
    mov [rip + cur_as], rdi
    mov dword ptr [rip + cur_k], 0
    mov rax, [rip + hits + VEC_len]
    mov [rsp + 8], rax
    lea rdi, [rip + a_sb]
    call sb_clear
    mov rdi, [rip + cur_as]
    call acp_log_path
    test rax, rax
    jz 9f
    mov rdi, rax
    call file_read_all
    test rax, rax
    jz 9f
    mov [rsp], rax
    mov r12, rax
    lea r13, [rax + rdx]
1:  cmp r12, r13
    jae 7f
    mov r14, r12
2:  cmp r14, r13
    jae 3f
    cmp byte ptr [r14], 10
    je 3f
    inc r14
    jmp 2b
3:  mov rdi, r12
    mov rsi, r14
    sub rsi, r12
    call line
    lea r12, [r14 + 1]
    jmp 1b
7:  call flush
    mov rdi, [rsp]
    call mem_free
    call json_trim
    mov rax, [rip + hits + VEC_len]
    cmp rax, [rsp + 8]
    je 9f
    inc qword ptr [rip + n_threads]
9:  EPILOGUE

# refresh(): the results again when the field's text changed
refresh:
    PROLOGUE
    call aglist_query
    cmp rcx, [rip + q_rev]
    je 9f
    mov [rip + q_rev], rcx
    mov r12, rax
    mov r13, rdx
    call hits_free
    mov qword ptr [rip + n_threads], 0
    mov dword ptr [rip + pg_scroll], 0
    cmp r13, QMAX
    jbe 1f
    mov r13d, QMAX
1:  lea rdi, [rip + q_buf]
    mov rsi, r12
    mov rdx, r13
    call memcpy
    lea rax, [rip + q_buf]
    mov byte ptr [rax + r13], 0
    mov [rip + q_len], r13
    cmp r13, 2                  # two characters at least
    jb 9f
    lea rdi, [rip + scan_as]
    call acp_rows
9:  EPILOGUE

# FN agsearch_page(x, y, w, h). Locals: [rsp] x, +4 y, +8 w, +12 h, +16 row y, +20 i, +24 shown in this thread,
#   +28 row h, +32 the group's AS low, +40 scratch, +48 bits
FN agsearch_page
    PROLOGUE 80
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    call refresh
    # the field
    PM eax, MI_32               # the field, laid out as the list's search row (agentlist.s search_row)
    mov [rsp + 28], eax
    mov edi, [rsp]
    add edi, [rip + g_pmt + 4*MI_12]
    mov esi, [rsp + 4]
    add esi, [rip + g_pmt + 4*MI_4]
    mov edx, [rsp + 8]
    sub edx, [rip + g_pmt + 4*MI_12]
    sub edx, [rip + g_pmt + 4*MI_12]
    mov ecx, [rsp + 28]
    call aglist_search_field
    mov eax, [rsp + 4]
    add eax, [rsp + 28]
    add eax, [rip + g_pmt + 4*MI_4]
    add eax, [rip + g_pmt + 4*MI_8]
    mov [rsp + 16], eax
    # what was found
    lea rdi, [rip + s_sb]
    call sb_clear
    cmp qword ptr [rip + q_len], 2
    jae 1f
    lea rdi, [rip + s_sb]
    lea rsi, [rip + .Lhint]
    call sb_push_cstr
    jmp 2f
1:  lea rdi, [rip + s_sb]
    mov rsi, [rip + hits + VEC_len]
    call sb_push_u64
    lea rdi, [rip + s_sb]
    lea rsi, [rip + .Lin]
    call sb_push_cstr
    lea rdi, [rip + s_sb]
    mov rsi, [rip + n_threads]
    call sb_push_u64
    lea rsi, [rip + .Lthreads]
    cmp qword ptr [rip + n_threads], 1
    jne 11f
    lea rsi, [rip + .Lthread1]
11: lea rdi, [rip + s_sb]
    call sb_push_cstr
2:  mov rax, [rip + ag_fsmall]   # cut with "…" at the panel's right
    PM edx, MI_20
    sub edx, [rax + FACE_lineh]
    sar edx, 1
    add edx, [rsp + 16]
    add edx, [rax + FACE_ascent]
    mov rdi, rax
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_16]
    mov rcx, [rip + s_sb + SB_ptr]
    mov r8, [rip + s_sb + SB_len]
    COLOR r9d, T_MUTED
    mov eax, [rsp + 8]
    sub eax, [rip + g_pmt + 4*MI_16]
    sub eax, [rip + g_pmt + 4*MI_16]
    push rax
    push rax
    call text_draw_fit
    add rsp, 16
    PM eax, MI_24
    add [rsp + 16], eax
    # the results, under it, scrolled by the wheel
    mov edi, [rsp]
    mov esi, [rsp + 16]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 4]
    add ecx, [rsp + 12]
    sub ecx, esi
    jle 99f
    mov [rsp + 40], ecx         # the area's height
    call gfx_clip_push
    mov edi, [rsp]
    mov esi, [rsp + 16]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 40]
    call ui_in
    test eax, eax
    jz 3f
    mov eax, [rip + g_scroll_y]
    test eax, eax
    jz 3f
    add [rip + pg_scroll], eax
    mov dword ptr [rip + g_scroll_y], 0
    mov dword ptr [rip + g_dirty], 1
3:  mov eax, [rip + pg_content]
    sub eax, [rsp + 40]
    jns 31f
    xor eax, eax
31: cmp [rip + pg_scroll], eax
    jle 32f
    mov [rip + pg_scroll], eax
32: cmp dword ptr [rip + pg_scroll], 0
    jge 33f
    mov dword ptr [rip + pg_scroll], 0
33: mov eax, [rsp + 16]
    mov [rsp + 44], eax         # the results' top, for their height
    sub eax, [rip + pg_scroll]
    mov [rsp + 16], eax
    PM eax, MI_28
    mov [rsp + 28], eax
    mov dword ptr [rsp + 20], 0
    mov qword ptr [rsp + 32], 0
.Lpg_hit:
    movsxd rax, dword ptr [rsp + 20]
    cmp rax, [rip + hits + VEC_len]
    jae .Lpg_done
    imul rbx, rax, HT_SIZE
    add rbx, [rip + hits + VEC_ptr]
    mov rax, [rbx + HT_as]
    cmp rax, [rsp + 32]
    je 5f
    mov [rsp + 32], rax         # a new thread: its title
    mov dword ptr [rsp + 24], 0
    mov eax, [rsp + 16]
    add eax, [rip + g_pmt + 4*MI_6]
    mov [rsp + 16], eax
    mov edi, IC_SPARK
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_12]
    mov edx, [rsp + 16]
    PM ecx, MI_16
    mov r8d, [rsp + 28]
    COLOR r9d, T_ACCENT
    call ui_icon_center
    mov rax, [rsp + 32]
    mov r8, [rax + AS_title]
    test r8, r8
    jz 41f
    cmp byte ptr [r8], 0
    jne 42f
41: lea r8, [rip + .Luntitled]
42: mov rdi, r8                 # cut with "…" at the panel's right
    push r8
    push r8
    call strlen
    pop rcx
    pop rcx
    mov r8, rax
    mov rax, [rip + ag_fui]
    mov edx, [rsp + 28]
    sub edx, [rax + FACE_lineh]
    sar edx, 1
    add edx, [rsp + 16]
    add edx, [rax + FACE_ascent]
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_12]
    add esi, [rip + g_pmt + 4*MI_20]
    mov eax, [rsp + 8]
    sub eax, [rip + g_pmt + 4*MI_12]
    sub eax, [rip + g_pmt + 4*MI_20]
    sub eax, [rip + g_pmt + 4*MI_16]
    mov rdi, [rip + ag_fui]
    COLOR r9d, T_FG
    push rax
    push rax
    call text_draw_fit
    add rsp, 16
    mov eax, [rsp + 28]
    add [rsp + 16], eax
5:  mov eax, [rsp + 24]
    inc dword ptr [rsp + 24]
    cmp eax, PER_THREAD
    jb 6f
    jne .Lpg_next               # "N more" said once, after the shown ones
    mov rdi, [rsp + 32]         # how many more in this thread
    call more_of
    mov rsi, rax
    sub rsi, PER_THREAD
    lea rdi, [rip + s_sb]
    push rsi
    push rsi
    call sb_clear
    pop rsi
    pop rsi
    lea rdi, [rip + s_sb]
    call sb_push_u64
    lea rdi, [rip + s_sb]
    lea rsi, [rip + .Lmore]
    call sb_push_cstr
    lea rdi, [rip + s_sb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + ag_fsmall]
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_40]
    mov edx, [rsp + 16]
    PM ecx, MI_20
    mov r8, [rip + s_sb + SB_ptr]
    COLOR r9d, T_ACCENT
    call ui_text_c
    PM eax, MI_20
    add [rsp + 16], eax
    jmp .Lpg_next
6:  mov edi, [rsp + 20]         # a result: who, the line around the match
    add edi, ID_AGS_ROW
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_6]
    mov edx, [rsp + 16]
    mov ecx, [rsp + 8]
    sub ecx, [rip + g_pmt + 4*MI_12]
    mov r8d, [rsp + 28]
    call ui_btn
    mov [rsp + 48], eax
    test eax, UB_HOVER
    jz 61f
    mov edi, [rsp]
    add edi, [rip + g_pmt + 4*MI_6]
    mov esi, [rsp + 16]
    mov edx, [rsp + 8]
    sub edx, [rip + g_pmt + 4*MI_12]
    mov ecx, [rsp + 28]
    PM r8d, MI_RADIUS
    COLOR r9d, T_HOVER
    call gfx_round_rect
61: lea r8, [rip + .Lyou]
    cmp dword ptr [rbx + HT_role], 0
    je 62f
    lea r8, [rip + .Lagent]
62: mov rdi, [rip + ag_fsmall]
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_40]
    mov edx, [rsp + 16]
    mov ecx, [rsp + 28]
    COLOR r9d, T_MUTED
    call ui_text_c
    mov edi, [rsp]              # the snippet: before, the match (marked), after, cut at the right
    add edi, [rip + g_pmt + 4*MI_40]
    add edi, [rip + g_pmt + 4*MI_48]
    mov esi, [rsp + 16]
    mov edx, [rsp]
    add edx, [rsp + 8]
    sub edx, [rip + g_pmt + 4*MI_16]
    mov ecx, [rsp + 28]
    mov r8, rbx
    call snippet
    test dword ptr [rsp + 48], UB_CLICK
    jz 63f
    mov edi, [rsp + 20]
    call agsearch_open
    jmp .Lpg_done
63: mov eax, [rsp + 28]
    add [rsp + 16], eax
.Lpg_next:
    inc dword ptr [rsp + 20]
    jmp .Lpg_hit
.Lpg_done:
    mov eax, [rsp + 16]
    add eax, [rip + pg_scroll]
    sub eax, [rsp + 44]
    add eax, [rip + g_pmt + 4*MI_16]
    mov [rip + pg_content], eax
    call gfx_clip_pop
99: EPILOGUE

# more_of(AS*) -> rax its results
more_of:
    xor eax, eax
    xor ecx, ecx
1:  cmp rcx, [rip + hits + VEC_len]
    jae 9f
    imul rdx, rcx, HT_SIZE
    add rdx, [rip + hits + VEC_ptr]
    inc rcx
    cmp [rdx + HT_as], rdi
    jne 1b
    inc rax
    jmp 1b
9:  ret

# snippet(x, y, right, h, HT*): its text from x, the match marked behind it, cut with "…" at right
snippet:
    PROLOGUE 48
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov rbx, r8
    mov r12, [rbx + HT_snip]
    test r12, r12
    jz 9f
    mov rax, [rip + ag_fsmall]  # the baseline
    mov ecx, [rsp + 12]
    sub ecx, [rax + FACE_lineh]
    sar ecx, 1
    add ecx, [rsp + 4]
    add ecx, [rax + FACE_ascent]
    mov [rsp + 16], ecx
    mov rdi, [rip + ag_fsmall]  # the mark: from the match's x, its width
    mov rsi, r12
    mov edx, [rbx + HT_mpos]
    call text_width
    mov r13d, eax
    add r13d, [rsp]
    mov rdi, [rip + ag_fsmall]
    mov esi, [rbx + HT_mpos]
    lea rsi, [r12 + rsi]
    mov rdx, [rip + q_len]
    call text_width
    mov r14d, eax
    mov eax, r13d
    add eax, r14d
    cmp eax, [rsp + 8]
    jg 1f                       # past the right: not marked
    COLOR edi, T_PANEL
    COLOR esi, T_WARNING
    mov edx, 90
    call color_mix
    mov r9d, eax
    mov edi, r13d
    sub edi, [rip + g_mt + 4*MI_1]
    mov rax, [rip + ag_fsmall]
    mov esi, [rsp + 16]
    sub esi, [rax + FACE_ascent]
    mov edx, r14d
    add edx, [rip + g_mt + 4*MI_2]
    mov ecx, [rax + FACE_lineh]
    PM r8d, MI_3
    call gfx_round_rect
1:  mov eax, [rsp + 8]
    sub eax, [rsp]
    jle 9f
    mov rdi, [rip + ag_fsmall]
    mov esi, [rsp]
    mov edx, [rsp + 16]
    mov rcx, r12
    mov r8, [rbx + HT_slen]
    COLOR r9d, T_FG
    push rax
    push rax
    call text_draw_fit
    add rsp, 16
9:  EPILOGUE

# matches(AS*) -> eax the conversation's rows (yours and the agent's) that hold f_q; with esi = k >= 0: rax that
#   match's row, -1 none
row_match:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    xor r13d, r13d              # matches seen
    xor r14d, r14d
1:  cmp r14, [rbx + AS_msgs + VEC_len]
    jae 8f
    imul r15, r14, AM_SIZE
    add r15, [rbx + AS_msgs + VEC_ptr]
    inc r14
    mov eax, [r15 + AM_role]
    cmp eax, R_USER
    je 2f
    cmp eax, R_ASSIST
    jne 1b
2:  mov rdi, [r15 + AM_text]
    mov rsi, [r15 + AM_len]
    test rdi, rdi
    jz 1b
    lea rdx, [rip + f_q]
    mov rcx, [rip + f_qlen]
    call ci_find
    test rax, rax
    js 1b
    cmp r13d, r12d
    jne 3f
    lea rax, [r14 - 1]
    EPILOGUE
3:  inc r13d
    jmp 1b
8:  test r12d, r12d
    js 9f
    mov rax, -1
    EPILOGUE
9:  mov eax, r13d
    EPILOGUE

# show(): the band's match in view: its row under the thread's top
show:
    PROLOGUE 16
    mov rdi, [rip + f_as]
    mov esi, [rip + f_k]
    call row_match
    test rax, rax
    js 9f
    mov dword ptr [rsp], 0      # not following the end
    mov [rsp + 4], eax
    PM eax, MI_12
    neg eax
    mov [rsp + 8], eax
    mov dword ptr [rsp + 12], -1
    lea rdi, [rsp]
    mov rsi, [rip + f_as]
    call agents_anchor_set
9:  EPILOGUE

# FN agsearch_open(i) -> eax 1: result i's thread opened at its message
FN agsearch_open
    PROLOGUE
    movsxd rax, edi
    cmp rax, [rip + hits + VEC_len]
    jae 8f
    imul rbx, rax, HT_SIZE
    add rbx, [rip + hits + VEC_ptr]
    mov r12, [rbx + HT_as]
    lea rdi, [rip + f_q]
    lea rsi, [rip + q_buf]
    mov rdx, [rip + q_len]
    inc rdx
    call memcpy
    mov rax, [rip + q_len]
    mov [rip + f_qlen], rax
    mov rdi, r12
    call agents_open_as
    call agents_viewed
    cmp rax, r12
    jne 8f
    mov [rip + f_as], r12
    mov rdi, r12
    mov esi, -1
    call row_match
    mov [rip + f_n], eax
    mov eax, [rbx + HT_k]
    cmp eax, [rip + f_n]
    jb 1f
    xor eax, eax
1:  mov [rip + f_k], eax
    call show
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN agsearch_step(dir)
FN agsearch_step
    PROLOGUE
    mov eax, [rip + f_n]
    test eax, eax
    jz 9f
    mov eax, [rip + f_k]
    add eax, edi
    jns 1f
    mov eax, [rip + f_n]
    dec eax
1:  cmp eax, [rip + f_n]
    jb 2f
    xor eax, eax
2:  mov [rip + f_k], eax
    call show
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# shown(AS*) -> eax 1 when the band is that conversation's
shown:
    xor eax, eax
    test rdi, rdi
    jz 9f
    cmp rdi, [rip + f_as]
    jne 9f
    cmp dword ptr [rip + f_n], 0
    setne al
9:  ret

# FN agsearch_band_h(AS*, w) -> eax
FN agsearch_band_h
    sub rsp, 8
    call shown
    add rsp, 8
    test eax, eax
    jz 9f
    PM eax, MI_28
    add eax, [rip + g_pmt + 4*MI_8]
9:  ret

# FN agsearch_band_draw(AS*, x, y, w) -> eax its height: "QUERY · K of N" with ↑, ↓ and Close
FN agsearch_band_draw
    PROLOGUE 48
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    call shown
    test eax, eax
    jz 98f
    mov eax, [rsp + 4]
    add eax, [rip + g_pmt + 4*MI_8]
    mov [rsp + 4], eax
    PM eax, MI_28
    mov [rsp + 12], eax
    mov edi, [rsp]
    add edi, [rip + g_pmt + 4*MI_12]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    sub edx, [rip + g_pmt + 4*MI_12]
    sub edx, [rip + g_pmt + 4*MI_12]
    mov ecx, [rsp + 12]
    PM r8d, MI_RADIUS
    COLOR r9d, T_INPUT
    call gfx_round_rect
    lea rdi, [rip + s_sb]
    call sb_clear
    lea rdi, [rip + s_sb]
    lea rsi, [rip + f_q]
    call sb_push_cstr
    lea rdi, [rip + s_sb]
    lea rsi, [rip + .Lsep]
    call sb_push_cstr
    lea rdi, [rip + s_sb]
    mov esi, [rip + f_k]
    inc esi
    call sb_push_u64
    lea rdi, [rip + s_sb]
    lea rsi, [rip + .Lof]
    call sb_push_cstr
    lea rdi, [rip + s_sb]
    mov esi, [rip + f_n]
    call sb_push_u64
    lea rdi, [rip + s_sb]
    xor esi, esi
    call sb_push_byte
    mov edi, IC_SEARCH
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_16]
    mov edx, [rsp + 4]
    PM ecx, MI_16
    mov r8d, [rsp + 12]
    COLOR r9d, T_MUTED
    call ui_icon_center
    mov rdi, [rip + ag_fsmall]
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_16]
    add esi, [rip + g_pmt + 4*MI_20]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8, [rip + s_sb + SB_ptr]
    COLOR r9d, T_FG
    call ui_text_c
    PM eax, MI_24               # the buttons from the right
    mov [rsp + 16], eax
    mov eax, [rsp + 12]
    sub eax, [rsp + 16]
    sar eax, 1
    add eax, [rsp + 4]
    mov [rsp + 20], eax
    mov eax, [rsp]
    add eax, [rsp + 8]
    sub eax, [rip + g_pmt + 4*MI_16]
    sub eax, [rsp + 16]
    mov [rsp + 24], eax
    mov edi, ID_AGS_CLOSE
    mov esi, eax
    mov edx, [rsp + 20]
    mov ecx, [rsp + 16]
    mov r8d, ecx
    mov r9d, IC_CLOSE
    call ui_icon_btn
    test eax, UB_CLICK
    jz 1f
    mov dword ptr [rip + f_n], 0
    mov qword ptr [rip + f_as], 0
1:  mov eax, [rsp + 16]
    add eax, [rip + g_pmt + 4*MI_4]
    sub [rsp + 24], eax
    mov edi, ID_AGS_DOWN
    mov esi, [rsp + 24]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 16]
    mov r8d, ecx
    mov r9d, IC_CHEV_DN2
    call ui_icon_btn
    test eax, UB_CLICK
    jz 2f
    mov edi, 1
    call agsearch_step
2:  mov eax, [rsp + 16]
    add eax, [rip + g_pmt + 4*MI_4]
    sub [rsp + 24], eax
    mov edi, ID_AGS_UP
    mov esi, [rsp + 24]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 16]
    mov r8d, ecx
    mov r9d, IC_CHEV_UP
    call ui_icon_btn
    test eax, UB_CLICK
    jz 3f
    mov edi, -1
    call agsearch_step
3:  PM eax, MI_28
    add eax, [rip + g_pmt + 4*MI_8]
    EPILOGUE
98: xor eax, eax
    EPILOGUE

# FN agsearch_dump(sb)
FN agsearch_dump
    PROLOGUE
    mov rbx, rdi
    call refresh
    mov rdi, rbx
    lea rsi, [rip + .Ld_search]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + q_buf]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Ld_hits]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + hits + VEC_len]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_threads]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + n_threads]
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    xor r12d, r12d
1:  cmp r12, [rip + hits + VEC_len]
    jae 5f
    imul r13, r12, HT_SIZE
    add r13, [rip + hits + VEC_ptr]
    mov rdi, rbx
    lea rsi, [rip + .Ld_hit]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, r12
    call sb_push_u64
    lea rsi, [rip + .Ld_you]
    cmp dword ptr [r13 + HT_role], 0
    je 2f
    lea rsi, [rip + .Ld_agent]
2:  mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [r13 + HT_k]
    call sb_push_u64
    mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    mov rax, [r13 + HT_as]
    mov rsi, [rax + AS_title]
    test rsi, rsi
    jz 3f
    mov rdi, rbx
    call sb_push_cstr
3:  mov rdi, rbx
    mov esi, '|'
    call sb_push_byte
    mov rsi, [r13 + HT_snip]
    test rsi, rsi
    jz 4f
    mov rdi, rbx
    mov rdx, [r13 + HT_slen]
    call sb_push
4:  mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    inc r12
    jmp 1b
5:  call agents_viewed
    mov rdi, rax
    call shown
    test eax, eax
    jz 9f
    mov rdi, rbx
    lea rsi, [rip + .Ld_band]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + f_k]
    inc esi
    call sb_push_u64
    mov rdi, rbx
    mov esi, '/'
    call sb_push_byte
    mov rdi, rbx
    mov esi, [rip + f_n]
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
9:  EPILOGUE

.section .rodata
.Lk_u: .asciz "u"
.Lk_su: .asciz "sessionUpdate"
.Lk_content: .asciz "content"
.Lk_text: .asciz "text"
.Lk_flint: .asciz "flint"
.Lv_user: .asciz "user"
.Lv_chunk: .asciz "agent_message_chunk"
.Lhint: .asciz "Type two letters or more."
.Lin: .asciz " matches in "
.Lthreads: .asciz " threads"
.Lthread1: .asciz " thread"
.Lmore: .asciz " more in this thread"
.Luntitled: .asciz "Untitled session"
.Lyou: .asciz "you"
.Lagent: .asciz "agent"
.Lsep: .asciz "  \xc2\xb7  "
.Lof: .asciz " of "
.Ld_search: .asciz "search "
.Ld_hits: .asciz " hits="
.Ld_threads: .asciz " threads="
.Ld_hit: .asciz "hit "
.Ld_you: .asciz " you "
.Ld_agent: .asciz " agent "
.Ld_band: .asciz "band "
