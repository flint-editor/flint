# The hover card (docs/extensions/v1.1.md, "hover-query"): when the pointer rests half a second on
# text, or for Show Hover (ctrl+i) at the cursor, flint asks the providers that agreed hover-query
# and shows a card under the word (above it without room): the diagnostics at the position, each
# provider's text in rank order (identical ones once), a decoration's tip and a v1 hover answer,
# separated by rules, wrapped at 80 columns or 60% of the window, at most half the window high,
# scrolled with the wheel. It shows when every provider answered, or 1 s after asking with what
# came (later answers are added). A pointer card stays while the pointer is on the answered range,
# on the card, or crossing between them (400 ms of grace); ctrl+i again gives an invoked card the
# keyboard (Up/Down, PageUp/PageDown scroll; Escape closes). Typing, edits, another document and the
# completion list close it. Without an answer with text, the tooltip of extmarks.s stays as it was.
# Texts are drawn as plain text until the views group's Markdown renderer lands.
#
#   hovercard_tick(), hovercard_timeout() -> ms, hovercard_reply(ext, id, ok, body, len) -> eax 1
#   when it answered a hover-query (the pump), hovercard_draw(), hovercard_key(keysym, cp, mods)
#   -> eax taken, hovercard_covers() -> eax 1 while the card takes the tooltip's place,
#   hovercard_blocks_editor(), hovercard_asks(ext, doc) -> eax 1 when the extension gets
#   hover-query (not v1's "0 hover") for the document, hovercard_ext_gone(ext), hovercard_point(line,
#   col) (hover-at), hovercard_dump(sb), cmd_show_hover
.include "flint.inc"

.equ HC_SHOW, 1000              # ms: show what came
.equ HC_GRACE, 400
.equ HC_TEXT_MAX, 65536         # one answer's text
.equ HC_ALL_MAX, 262144         # all of them
.equ HC_COLS, 80
.equ HC_DIAGS, 16               # diagnostics shown
.equ ID_HC_AREA, 0x6c5000       # the card's text (selecting it)
.equ ID_HC_LINKS, 0x6c6000      # + n: its links
.equ ID_HC_COPY, 0x6c5001       # a card with diagnostics: their Copy button
.equ ID_HC_BACK, 0x6c5002       # the header's Back and Go to Definition buttons
.equ ID_HC_GOTO, 0x6c5003
.equ ID_HC_CRUMB, 0x6c5010      # + level: a name of the trail
.equ HC_LINES, 200              # lines of an answer (name, at, link)
.equ HC_LINKS, 64               # links of a card
.equ HC_DEPTH, 16               # cards followed into
.equ HCA_BACK, 1                # what a click in the card asked for (done after it is drawn)
.equ HCA_GOTO, 2
.equ HCA_LEVEL, 0x10            # + level
.equ HCA_LINK, 0x100            # + link, HCA_OPEN to open its definition instead
.equ HCA_OPEN, 0x1000
.equ HCS_EXT, 1
.equ HCS_DIAG, 2
.equ HCS_DECO, 3
.equ HCS_V1, 4

# a request out
STRUCT
F HCR_ext, 8
F HCR_id, 8
ENDSTRUCT HCR_SIZE

# a card followed into (hover-links)
STRUCT
F HCL_ext, 8
F HCL_meta, 8                   # its lines, owned
F HCL_mlen, 8
F HCL_text, 8                   # its text, owned, normalized
F HCL_len, 8
ENDSTRUCT HCL_SIZE

# a provider's section
STRUCT
F HCX_ext, 8
F HCX_rank, 8                   # its place in g_exts
F HCX_text, 8                   # owned, line feeds only, tabs as spaces
F HCX_len, 8
ENDSTRUCT HCX_SIZE

.bss
.p2align 3
hc_state: .long 0               # 0 none, 1 asking, 2 shown
hc_kind: .long 0                # 0 pointer, 1 invoked
hc_focus: .long 0               # an invoked card has the keyboard
hc_scroll: .long 0              # its text's first pixel row shown
hc_hscroll: .long 0             # and first pixel column (code lines do not wrap)
hc_tw: .long 0                  # the text's width shown
hc_cw: .long 0                  # the text's widest line (a code line may pass the width)
hc_doc: .quad 0                 # the position: DOC*, its id and version, byte offset
hc_docid: .quad 0
hc_version: .quad 0
hc_pos: .quad 0
hc_line: .quad 0                # 1-based line and byte column
hc_col: .quad 0
hc_start: .quad 0               # when it asked
hc_leave: .quad 0               # when the pointer left it (grace), 0 while it is in
hc_rs: .quad 0                  # the answered range, rs == re for the position alone
hc_re: .quad 0
hc_ax: .long 0                  # the anchor: x, the word's row top and bottom
hc_ay0: .long 0
hc_ay: .long 0
hc_th: .long 0                  # its text's height laid out
hc_mmax: .long 0                # the width measure ran at (0: measure again)
hc_mw: .long 0                  # and the text width it gave
hc_mgen: .long 0                # at that face generation
hc_copy_x: .long 0              # the diagnostics' Copy button's middle as last drawn, x 0 without one
hc_copy_y: .long 0
hc_asked_doc: .quad 0           # the rest position last looked at
hc_asked_pos: .quad 0
hc_asked_since: .quad 0         # and when that rest began (g_hover_since)
hc_gen: .quad 0                 # changes when the sections do
hc_md: .quad 0                  # the card's document (markdown.s), made from hc_src
hc_bytes: .quad 0
hc_rect: .zero 16
hc_depth: .long 0               # cards followed into from the hover itself (hover-links)
hc_pin: .long 0                 # a card followed into stays without the pointer on it
hc_fgoto: .long 0               # the follow asked opens the definition instead of a card
hc_hh: .long 0                  # its header's height (0 without one)
hc_act: .long 0                 # HCA_*: what a click asked for
hc_hen: .long 0                 # hbtn: the button can be pressed
hc_fext: .quad 0                # the hover-follow out: its extension (0 none) and token
hc_ftoklen: .quad 0
hc_ftok: .zero 64
hc_m0: .quad 0                  # the hover's own lines (owned), from the best ranked provider that sent any
hc_m0len: .quad 0
hc_m0ext: .quad 0
hc_m0rank: .quad 0
hc_tm: .quad 0                  # take_answer: the lines of the answer being read
hc_tmlen: .quad 0
hc_lv: .zero VEC_SIZE           # HCL
hc_reqs: .zero VEC_SIZE         # HCR
hc_secs: .zero VEC_SIZE         # HCX, in rank order
hc_src: .zero SB_SIZE           # the card's Markdown, and the next frame's (re-parsed when it differs)
hc_new: .zero SB_SIZE
hc_parts: .zero 8 * 4 * (HC_DIAGS + 4)   # the layout's texts: offset in hc_dbuf, length, color, kind
hc_nparts: .quad 0
hc_dbuf: .zero SB_SIZE          # the diagnostics', the tip's and the v1 answer's texts, copied
hc_buf: .zero SB_SIZE           # a request line; a normalized text

.text

# ---------------- asking ----------------

# FN hovercard_asks(ext, doc) -> eax 1 when the running extension agreed hover-query and its hover
# patterns match the document
FN hovercard_asks
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    call ext_is_visible
    test eax, eax
    jz 8f
    cmp dword ptr [rbx + EXT_status], ES_RUNNING
    jne 8f
    mov rdi, rbx
    mov esi, FEAT_HOVER_QUERY
    call ext_feature
    test eax, eax
    jz 8f
    mov rdi, rbx
    mov esi, EXT_pv_hover
    call ext_pv
    test rax, rax
    jz 8f
    mov rdi, rax
    mov rsi, r12
    call extproto_matches
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# any_asks(doc) -> eax 1 when some extension gets hover-query for the document
any_asks:
    PROLOGUE
    mov r12, rdi
    xor ebx, ebx
1:  cmp rbx, [rip + g_exts + VEC_len]
    jae 8f
    imul rdi, rbx, EXT_SIZE
    add rdi, [rip + g_exts + VEC_ptr]
    inc rbx
    mov rsi, r12
    call hovercard_asks
    test eax, eax
    jz 1b
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# close(): no card, nothing asked
close:
    PROLOGUE
    call withdraw_all
    call free_secs
    call free_levels
    mov dword ptr [rip + hc_state], 0
    mov dword ptr [rip + hc_focus], 0
    mov dword ptr [rip + hc_scroll], 0
    mov dword ptr [rip + hc_hscroll], 0
    mov qword ptr [rip + hc_leave], 0
    mov rdi, [rip + hc_md]      # the next card is made anew
    test rdi, rdi
    jz 1f
    call md_free
    mov qword ptr [rip + hc_md], 0
1:  mov qword ptr [rip + hc_src + SB_len], 0
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

withdraw_all:
    PROLOGUE
    xor ebx, ebx
1:  cmp rbx, [rip + hc_reqs + VEC_len]
    jae 2f
    imul rax, rbx, HCR_SIZE
    add rax, [rip + hc_reqs + VEC_ptr]
    inc rbx
    mov rdi, [rax + HCR_ext]
    mov rsi, [rax + HCR_id]
    call query_withdraw
    jmp 1b
2:  mov qword ptr [rip + hc_reqs + VEC_len], 0
    EPILOGUE

free_secs:
    PROLOGUE
    xor ebx, ebx
1:  cmp rbx, [rip + hc_secs + VEC_len]
    jae 2f
    imul rax, rbx, HCX_SIZE
    add rax, [rip + hc_secs + VEC_ptr]
    inc rbx
    mov rdi, [rax + HCX_text]
    call mem_free
    jmp 1b
2:  mov qword ptr [rip + hc_secs + VEC_len], 0
    mov qword ptr [rip + hc_bytes], 0
    inc qword ptr [rip + hc_gen]
    EPILOGUE

# start(doc, pos, kind): ask every provider about the position (what was asked before goes)
start:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov [rsp], edx
    call close
    mov eax, [rsp]
    mov [rip + hc_kind], eax
    mov [rip + hc_doc], rbx
    mov rax, [rbx + DOC_id]
    mov [rip + hc_docid], rax
    mov rax, [rbx + DOC_version]
    mov [rip + hc_version], rax
    mov [rip + hc_pos], r12
    mov [rip + hc_rs], r12
    mov [rip + hc_re], r12
    mov rdi, rbx
    mov rsi, r12
    call lf_line_col
    mov [rip + hc_line], rax
    mov [rip + hc_col], rdx
    call time_ms
    mov [rip + hc_start], rax
    call anchor
    # the request: "hover-query DOC VERSION LINE COL KIND -"
    lea rdi, [rip + hc_buf]
    call sb_clear
    lea rdi, [rip + hc_buf]
    lea rsi, [rip + .Lv_hover]
    call sb_push_cstr
    lea rdi, [rip + hc_buf]
    mov rsi, [rbx + DOC_id]
    call sb_push_u64
    lea rdi, [rip + hc_buf]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + hc_buf]
    mov rsi, [rbx + DOC_version]
    call sb_push_u64
    lea rdi, [rip + hc_buf]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + hc_buf]
    mov rsi, [rip + hc_line]
    call sb_push_u64
    lea rdi, [rip + hc_buf]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + hc_buf]
    mov rsi, [rip + hc_col]
    call sb_push_u64
    lea rsi, [rip + .Lk_pointer]
    cmp dword ptr [rsp], 0
    je 1f
    lea rsi, [rip + .Lk_invoked]
1:  lea rdi, [rip + hc_buf]
    call sb_push_cstr
    xor r13d, r13d
2:  cmp r13, [rip + g_exts + VEC_len]
    jae 5f
    imul r14, r13, EXT_SIZE
    add r14, [rip + g_exts + VEC_ptr]
    inc r13
    mov rdi, r14
    mov rsi, rbx
    call hovercard_asks
    test eax, eax
    jz 2b
    cmp dword ptr [rsp], 0
    jne 3f
    mov edi, 1                  # the pointer's: an automatic kind
    call query_room
    test eax, eax
    jz 5f
3:  mov rdi, r14
    mov rsi, rbx
    mov rdx, [rip + hc_buf + SB_ptr]
    mov rcx, [rip + hc_buf + SB_len]
    call extproto_host_send
    test rax, rax
    jz 2b
    mov r15, rax
    mov rdi, r14
    mov rsi, rax
    mov edx, PK_HOVER
    mov ecx, QO_LANGFEAT
    call query_track
    lea rdi, [rip + hc_reqs]
    mov esi, HCR_SIZE
    call vec_push
    mov [rax + HCR_ext], r14
    mov [rax + HCR_id], r15
    jmp 2b
5:  mov dword ptr [rip + hc_state], 1
    EPILOGUE

# anchor(): where the card goes: under the word the pointer rests on, or under the caret
anchor:
    PROLOGUE
    cmp dword ptr [rip + hc_kind], 0
    jne 2f
    mov rbx, [rip + hc_doc]
    mov eax, [rip + g_mx]
    mov [rip + hc_ax], eax
    mov rax, [rbx + DOC_scrolly]    # the row under the pointer: rows are a line high from the top
    and eax, 255
    imul eax, [rip + g_lh]
    shr eax, 8
    mov ecx, eax                # the first row's hidden part
    mov eax, [rip + g_my]
    sub eax, [rip + g_ed_y]
    add eax, ecx
    jns 1f
    xor eax, eax
1:  xor edx, edx
    div dword ptr [rip + g_lh]
    imul eax, [rip + g_lh]
    add eax, [rip + g_ed_y]
    sub eax, ecx
    mov [rip + hc_ay0], eax
    add eax, [rip + g_lh]
    mov [rip + hc_ay], eax
    EPILOGUE
2:  mov eax, [rip + g_ed_tx]
    mov ecx, [rip + g_ed_y]
    cmp dword ptr [rip + g_caret_ok], 0
    je 3f
    mov eax, [rip + g_caret_x]
    mov ecx, [rip + g_caret_y]
3:  mov [rip + hc_ax], eax
    mov [rip + hc_ay0], ecx
    add ecx, [rip + g_lh]
    mov [rip + hc_ay], ecx
    EPILOGUE

# FN cmd_show_hover(): the card at the cursor; with a card showing, the keyboard goes to it
FN cmd_show_hover
    PROLOGUE
    cmp dword ptr [rip + hc_state], 2
    jne 1f
    mov dword ptr [rip + hc_focus], 1
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE
1:  call ed_single
    call lf_focused_doc
    test rax, rax
    jz 9f
    mov rdi, rax
    mov rsi, [rax + DOC_cur]
    mov edx, 1
    call start
    call settle                 # nobody to ask: what there is shows at once
9:  EPILOGUE

# FN hovercard_at_cursor(): an invoked card at the cursor, whatever showed (Next Problem)
FN hovercard_at_cursor
    PROLOGUE
    call lf_focused_doc
    test rax, rax
    jz 9f
    mov rdi, rax
    mov rsi, [rax + DOC_cur]
    mov edx, 1
    call start
    call settle
9:  EPILOGUE

# ---------------- answers ----------------

# FN hovercard_reply(ext, id, ok, body, len) -> eax 1 when it answered one of the card's requests
FN hovercard_reply
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14, rcx
    mov r15, r8
    xor ecx, ecx
1:  cmp rcx, [rip + hc_reqs + VEC_len]
    jae 8f
    imul rax, rcx, HCR_SIZE
    add rax, [rip + hc_reqs + VEC_ptr]
    inc rcx
    cmp [rax + HCR_ext], rbx
    jne 1b
    cmp [rax + HCR_id], r12
    jne 1b
    # its record goes (the last takes its place)
    mov rdx, [rip + hc_reqs + VEC_len]
    dec rdx
    mov [rip + hc_reqs + VEC_len], rdx
    imul rdx, rdx, HCR_SIZE
    add rdx, [rip + hc_reqs + VEC_ptr]
    mov rsi, [rdx]
    mov [rax], rsi
    mov rsi, [rdx + 8]
    mov [rax + 8], rsi
    test r13d, r13d
    jz 7f
    test r15, r15
    jz 7f                       # nothing to say
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r15
    call take_answer
    test eax, eax
    jnz 7f
    mov rdi, rbx
    mov esi, PK_HOVER
    call query_dropped
7:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# take_answer(ext, body, len) -> eax 1 when "L1 C1 L2 C2" LF + text was taken (an empty text too),
# 0 when it breaks the rules
take_answer:
    PROLOGUE 16
    mov rbx, rdi
    mov [rip + ps_ptr], rsi
    lea rax, [rsi + rdx]
    mov [rip + ps_end], rax
    call ps_line
    test eax, eax
    jz 8f
    call lf_four
    test eax, eax
    jz 8f
    call ps_eol
    test eax, eax
    jz 8f
    mov r12, [rip + ps_ptr]
    mov r13, [rip + ps_end]
    sub r13, r12                # the text
    cmp r13, HC_TEXT_MAX
    ja 8f
    mov qword ptr [rip + hc_tm], 0      # hover-links: its lines, at the text's start
    mov qword ptr [rip + hc_tmlen], 0
    mov rdi, rbx
    mov esi, FEAT_HOVER_LINKS
    call ext_feature
    test eax, eax
    jz 14f
    mov rdi, r12
    mov rsi, r13
    call split_lines
    mov r12, rax
    mov r13, rdx
14:
    # the range, when it is one in the text as asked
    lea rax, [rip + lf_tmp4]
    mov ecx, [rax]
    or ecx, [rax + 4]
    or ecx, [rax + 8]
    or ecx, [rax + 12]
    jz 3f
    mov rdi, [rip + hc_doc]
    mov esi, [rax]
    mov edx, [rax + 4]
    call lf_pos
    test rax, rax
    js 3f
    mov r14, rax
    lea rax, [rip + lf_tmp4]
    mov rdi, [rip + hc_doc]
    mov esi, [rax + 8]
    mov edx, [rax + 12]
    call lf_pos
    test rax, rax
    js 3f
    cmp rax, r14
    jb 3f
    mov rcx, [rip + hc_rs]
    cmp rcx, [rip + hc_re]
    jne 2f
    mov [rip + hc_rs], r14      # the first range
    mov [rip + hc_re], rax
    jmp 3f
2:  cmp r14, [rip + hc_rs]
    jae 21f
    mov [rip + hc_rs], r14
21: cmp rax, [rip + hc_re]
    jbe 3f
    mov [rip + hc_re], rax
3:  # the text, normalized, unless the same text came already or all of them are too many
    mov rdi, r12
    mov rsi, r13
    call normalize
    mov r13, [rip + hc_buf + SB_len]
    test r13, r13
    jz 9f
    mov rax, [rip + hc_bytes]
    add rax, r13
    cmp rax, HC_ALL_MAX
    ja 9f
    mov rdi, rbx
    call rank_of
    mov [rsp], rax
    xor r14d, r14d
4:  cmp r14, [rip + hc_secs + VEC_len]
    jae 5f
    imul r15, r14, HCX_SIZE
    add r15, [rip + hc_secs + VEC_ptr]
    inc r14
    cmp [r15 + HCX_len], r13
    jne 4b
    mov rdi, [r15 + HCX_text]
    mov rsi, [rip + hc_buf + SB_ptr]
    mov rdx, r13
    call mem_eq
    test eax, eax
    jz 4b
    # identical: once, from the better ranked provider
    mov rax, [rsp]
    cmp rax, [r15 + HCX_rank]
    jae 9f
    mov rdi, [r15 + HCX_text]
    call mem_free
    mov rax, [r15 + HCX_len]
    sub [rip + hc_bytes], rax
    mov rdi, r15
    lea rsi, [r15 + HCX_SIZE]
    mov rdx, [rip + hc_secs + VEC_len]
    sub rdx, r14
    imul rdx, rdx, HCX_SIZE
    call memmove
    dec qword ptr [rip + hc_secs + VEC_len]
5:  add [rip + hc_bytes], r13
    mov rdi, r13
    call mem_alloc
    mov r12, rax
    mov rdi, rax
    mov rsi, [rip + hc_buf + SB_ptr]
    mov rdx, r13
    call memcpy
    # its place: by rank
    mov r14, [rsp]
    lea rdi, [rip + hc_secs]
    mov esi, HCX_SIZE
    call vec_push
    mov r15, [rip + hc_secs + VEC_len]
    dec r15                     # moved down past higher ranks
6:  test r15, r15
    jz 7f
    imul rax, r15, HCX_SIZE
    add rax, [rip + hc_secs + VEC_ptr]
    cmp [rax - HCX_SIZE + HCX_rank], r14
    jbe 7f
    mov rcx, [rax - HCX_SIZE]
    mov [rax], rcx
    mov rcx, [rax - HCX_SIZE + 8]
    mov [rax + 8], rcx
    mov rcx, [rax - HCX_SIZE + 16]
    mov [rax + 16], rcx
    mov rcx, [rax - HCX_SIZE + 24]
    mov [rax + 24], rcx
    dec r15
    jmp 6b
7:  imul rax, r15, HCX_SIZE
    add rax, [rip + hc_secs + VEC_ptr]
    mov [rax + HCX_ext], rbx
    mov [rax + HCX_rank], r14
    mov [rax + HCX_text], r12
    mov [rax + HCX_len], r13
    cmp qword ptr [rip + hc_tmlen], 0   # its lines: the best ranked provider's are the card's
    je 72f
    cmp qword ptr [rip + hc_m0], 0
    je 71f
    cmp r14, [rip + hc_m0rank]
    jae 72f
    mov rdi, [rip + hc_m0]
    call mem_free
71: mov rdi, [rip + hc_tmlen]
    call mem_alloc
    mov [rip + hc_m0], rax
    mov rdi, rax
    mov rsi, [rip + hc_tm]
    mov rdx, [rip + hc_tmlen]
    call memcpy
    mov rax, [rip + hc_tmlen]
    mov [rip + hc_m0len], rax
    mov [rip + hc_m0ext], rbx
    mov [rip + hc_m0rank], r14
72: inc qword ptr [rip + hc_gen]
9:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# rank_of(ext) -> rax its rank, lower first: how exact its hover patterns are (a file name, then
# *.ext, then the rest), then owner/name (by its first 7 bytes)
rank_of:
    PROLOGUE
    mov rbx, rdi
    mov esi, EXT_pv_hover
    call ext_pv
    mov r12d, 2
    test rax, rax
    jz 5f
    mov rcx, rax                # each word: no wildcard 0, "*." 1
1:  movzx edx, byte ptr [rcx]
    test edx, edx
    jz 5f
    cmp edx, ' '
    jne 2f
    inc rcx
    jmp 1b
2:  xor r8d, r8d                # a wildcard in the word
    mov r9, rcx
3:  movzx edx, byte ptr [rcx]
    test edx, edx
    jz 4f
    cmp edx, ' '
    je 4f
    cmp edx, '*'
    je 31f
    cmp edx, '?'
    jne 32f
31: mov r8d, 1
32: inc rcx
    jmp 3b
4:  test r8d, r8d
    jnz 41f
    xor r12d, r12d
    jmp 1b
41: cmp byte ptr [r9], '*'
    jne 1b
    cmp byte ptr [r9 + 1], '.'
    jne 1b
    cmp r12d, 1
    jbe 1b
    mov r12d, 1
    jmp 1b
5:  mov rdi, rbx
    call ext_full_name
    xor r13d, r13d              # the name's first 7 bytes in the low 56 bits
    xor ecx, ecx
6:  cmp ecx, 7
    jae 7f
    shl r13, 8
    movzx edx, byte ptr [rax]
    test edx, edx
    jz 61f
    inc rax
61: or r13, rdx
    inc ecx
    jmp 6b
7:  shl r12, 56                 # the patterns' exactness above them
    or r13, r12
    mov rax, r13
    EPILOGUE

# mem_eq(a, b, n) -> eax 1 when the n bytes are equal
mem_eq:
    xor ecx, ecx
1:  cmp rcx, rdx
    jae 2f
    movzx eax, byte ptr [rdi + rcx]
    cmp al, [rsi + rcx]
    jne 3f
    inc rcx
    jmp 1b
2:  mov eax, 1
    ret
3:  xor eax, eax
    ret

# normalize(ptr, len): hc_buf = the text with tabs as four spaces, CRs and other controls gone or
# spaces, and no blank lines at its end
normalize:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rip + hc_buf]
    call sb_clear
    xor r13d, r13d
1:  cmp r13, r12
    jae 3f
    movzx esi, byte ptr [rbx + r13]
    inc r13
    cmp esi, 13
    je 1b
    cmp esi, 9
    jne 11f
    lea rdi, [rip + hc_buf]
    lea rsi, [rip + .Lfour]
    mov edx, 4
    call sb_push
    jmp 1b
11: cmp esi, 10
    je 2f
    cmp esi, ' '
    jae 2f
    mov esi, ' '
2:  lea rdi, [rip + hc_buf]
    call sb_push_byte
    jmp 1b
3:  mov rax, [rip + hc_buf + SB_len]
    test rax, rax
    jz 9f
    mov rcx, [rip + hc_buf + SB_ptr]
    movzx edx, byte ptr [rcx + rax - 1]
    cmp edx, 10
    je 4f
    cmp edx, ' '
    jne 9f
4:  dec qword ptr [rip + hc_buf + SB_len]
    jmp 3b
9:  EPILOGUE

# ---------------- the tick ----------------

# FN hovercard_tick(): the pointer's rest asks; a query whose answers are in (or whose time is up)
# shows; a card whose document changed goes
FN hovercard_tick
    PROLOGUE
    cmp dword ptr [rip + hc_state], 0
    je 1f
    mov rdi, [rip + hc_docid]
    call extproto_doc
    cmp rax, [rip + hc_doc]
    jne 0f
    mov rcx, [rax + DOC_version]
    cmp rcx, [rip + hc_version]
    jne 0f
    cmp dword ptr [rip + hc_kind], 0
    je 1f
    cmp rax, [rip + g_doc]      # an invoked card belongs to the editor's document
    je 1f
0:  call close
1:  # the pointer came to rest somewhere new
    cmp dword ptr [rip + hc_pin], 0
    jne 3f
    mov rbx, [rip + g_hover_doc]
    test rbx, rbx
    jz 3f
    mov r12, [rip + g_hover_pos]
    cmp rbx, [rip + hc_asked_doc]
    jne 2f
    cmp r12, [rip + hc_asked_pos]
    jne 2f
    mov rax, [rip + g_hover_since]
    cmp rax, [rip + hc_asked_since]
    je 3f
2:  call time_ms
    sub rax, [rip + g_hover_since]
    cmp rax, HOVER_REST_MS
    jl 3f
    mov [rip + hc_asked_doc], rbx
    mov [rip + hc_asked_pos], r12
    mov rax, [rip + g_hover_since]
    mov [rip + hc_asked_since], rax
    cmp dword ptr [rip + hc_state], 2
    jne 21f
    cmp dword ptr [rip + hc_kind], 0
    jne 21f
    mov rdi, rbx                # still on the shown card's range: it stays
    mov rsi, r12
    call on_range
    test eax, eax
    jnz 3f
21: mov rdi, rbx
    call any_asks
    test eax, eax
    jz 3f
    mov rdi, rbx
    mov rsi, r12
    xor edx, edx
    call start
3:  cmp dword ptr [rip + hc_state], 1
    jne 4f
    call settle
4:  mov rax, [rip + hc_leave]   # the pointer left a pointer card: gone after the grace
    test rax, rax
    jz 9f
    call time_ms
    sub rax, [rip + hc_leave]
    cmp rax, HC_GRACE
    jl 9f
    call close
9:  EPILOGUE

# settle(): an asking card shows when every provider answered (with something to show, the
# diagnostics and tips at the position alone included), or at 1 s with what came; with nothing it
# goes (an invoked card says so)
settle:
    PROLOGUE
    cmp qword ptr [rip + hc_reqs + VEC_len], 0
    je 2f
    cmp qword ptr [rip + hc_secs + VEC_len], 0
    je 9f
    call time_ms
    sub rax, [rip + hc_start]
    cmp rax, HC_SHOW
    jl 9f
    jmp 5f
2:  cmp qword ptr [rip + hc_secs + VEC_len], 0
    jne 5f
    call collect                # diagnostics and tips show alone too (a card, not the tooltip)
    cmp qword ptr [rip + hc_nparts], 0
    jne 5f
    cmp dword ptr [rip + hc_kind], 0
    je 4f                       # a pointer card with nothing: the tooltip stays as it was
    call close
    lea rdi, [rip + .Lnothing]
    call app_toast
    jmp 9f
4:  call close
    jmp 9f
5:  mov dword ptr [rip + hc_state], 2
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# on_range(doc, pos) -> eax 1 when the position is on the card's answered range (its own position
# when the answers named none)
on_range:
    xor eax, eax
    cmp rdi, [rip + hc_doc]
    jne 9f
    mov rcx, [rip + hc_rs]
    cmp rcx, [rip + hc_re]
    jne 1f
    cmp rsi, [rip + hc_pos]
    sete al
    ret
1:  cmp rsi, rcx
    jb 9f
    cmp rsi, [rip + hc_re]
    jae 9f
    mov eax, 1
9:  ret

# FN hovercard_timeout() -> ms until the card wants a tick, or -1
FN hovercard_timeout
    PROLOGUE
    mov rbx, -1
    cmp dword ptr [rip + hc_state], 1
    jne 1f
    call time_ms
    mov rcx, [rip + hc_start]
    add rcx, HC_SHOW
    sub rcx, rax
    js 1f                       # past it: answers (or their expiry) wake the loop, not this
    mov rbx, rcx
1:  mov rax, [rip + hc_leave]
    test rax, rax
    jz 2f
    call time_ms
    mov rcx, [rip + hc_leave]
    add rcx, HC_GRACE
    sub rcx, rax
    jns 12f
    xor ecx, ecx
12: cmp rbx, -1
    je 13f
    cmp rcx, rbx
    jae 2f
13: mov rbx, rcx
2:  # a rest position not looked at yet, on a document a provider serves
    mov r12, [rip + g_hover_doc]
    test r12, r12
    jz 9f
    cmp r12, [rip + hc_asked_doc]
    jne 3f
    mov rax, [rip + g_hover_pos]
    cmp rax, [rip + hc_asked_pos]
    jne 3f
    mov rax, [rip + g_hover_since]
    cmp rax, [rip + hc_asked_since]
    je 9f
3:  mov rdi, r12
    call any_asks
    test eax, eax
    jz 9f
    call time_ms
    mov rcx, [rip + g_hover_since]
    add rcx, HOVER_REST_MS
    sub rcx, rax
    jns 31f
    xor ecx, ecx
31: cmp rbx, -1
    je 32f
    cmp rcx, rbx
    jae 9f
32: mov rbx, rcx
9:  mov eax, ebx
    EPILOGUE

# FN hovercard_covers() -> eax 1 while a pointer card asks or shows (the tooltip stays away)
FN hovercard_covers
    xor eax, eax
    cmp dword ptr [rip + hc_state], 0
    je 1f
    cmp dword ptr [rip + hc_kind], 0
    jne 1f
    mov eax, 1
1:  ret

# FN hovercard_ext_gone(ext): its requests are not waited for, its sections go
FN hovercard_ext_gone
    PROLOGUE
    mov rbx, rdi
    call links_ext_gone
    xor r12d, r12d
1:  cmp r12, [rip + hc_reqs + VEC_len]
    jae 3f
    imul rax, r12, HCR_SIZE
    add rax, [rip + hc_reqs + VEC_ptr]
    cmp [rax + HCR_ext], rbx
    je 2f
    inc r12
    jmp 1b
2:  mov rdx, [rip + hc_reqs + VEC_len]
    dec rdx
    mov [rip + hc_reqs + VEC_len], rdx
    imul rdx, rdx, HCR_SIZE
    add rdx, [rip + hc_reqs + VEC_ptr]
    mov rcx, [rdx]
    mov [rax], rcx
    mov rcx, [rdx + 8]
    mov [rax + 8], rcx
    jmp 1b
3:  xor r12d, r12d
4:  cmp r12, [rip + hc_secs + VEC_len]
    jae 9f
    imul r13, r12, HCX_SIZE
    add r13, [rip + hc_secs + VEC_ptr]
    cmp [r13 + HCX_ext], rbx
    je 5f
    inc r12
    jmp 4b
5:  mov rdi, [r13 + HCX_text]
    call mem_free
    mov rax, [r13 + HCX_len]
    sub [rip + hc_bytes], rax
    mov rdi, r13                # the ones after move up
    lea rsi, [r13 + HCX_SIZE]
    mov rdx, [rip + hc_secs + VEC_len]
    sub rdx, r12
    dec rdx
    imul rdx, rdx, HCX_SIZE
    call memmove
    dec qword ptr [rip + hc_secs + VEC_len]
    inc qword ptr [rip + hc_gen]
    jmp 4b
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# ---------------- the layout ----------------

# part(offset, len, color, kind): one text of the layout, in hc_dbuf
part:
    mov rax, [rip + hc_nparts]
    cmp rax, HC_DIAGS + 4
    jae 1f
    shl rax, 5
    lea r8, [rip + hc_parts]
    mov [r8 + rax], rdi
    mov [r8 + rax + 8], rsi
    mov [r8 + rax + 16], rdx
    mov [r8 + rax + 24], rcx
    inc qword ptr [rip + hc_nparts]
1:  ret

# dbuf_add(cstr or 0, prefix cstr or 0) -> rax offset, rdx length of the copy (0 for none)
dbuf_add:
    PROLOGUE
    mov rbx, rdi
    mov r13, rsi
    mov r12, [rip + hc_dbuf + SB_len]
    test rbx, rbx
    jz 8f
    cmp byte ptr [rbx], 0
    je 8f
    test r13, r13
    jz 1f
    lea rdi, [rip + hc_dbuf]
    mov rsi, r13
    call sb_push_cstr
1:  mov rdi, rbx
    call strlen
    mov rdi, rbx
    mov rsi, rax
    call normalize
    lea rdi, [rip + hc_dbuf]
    mov rsi, [rip + hc_buf + SB_ptr]
    mov rdx, [rip + hc_buf + SB_len]
    call sb_push
    mov rax, r12
    mov rdx, [rip + hc_dbuf + SB_len]
    sub rdx, r12
    EPILOGUE
8:  mov rax, r12
    xor edx, edx
    EPILOGUE

# collect(): the layout's texts in order: the diagnostics at the position, the providers' texts, a
# decoration's tip, the v1 answer (for the pointer's position)
collect:
    PROLOGUE
    mov qword ptr [rip + hc_nparts], 0
    lea rdi, [rip + hc_dbuf]
    call sb_clear
    mov rdi, [rip + hc_docid]
    call extproto_doc
    cmp rax, [rip + hc_doc]
    jne 9f
    mov rbx, rax
    xor r12d, r12d
1:  cmp r12, HC_DIAGS
    jae 2f
    mov rdi, rbx
    mov rsi, [rip + hc_pos]
    mov rdx, r12
    call extmarks_nth_at
    test rax, rax
    jz 2f
    inc r12
    mov r13, rax
    mov eax, [r13 + MK_sev]
    and eax, 3
    lea rcx, [rip + sev_words]
    mov rsi, [rcx + rax*8]
    mov rdi, [r13 + MK_msg]
    push rsi                    # the message as shown: cut at MARK_MSG_MAX (phase 4 task 9: marks keep it whole)
    push rsi
    call extmarks_shown
    pop rsi
    pop rsi
    mov rdi, rax
    call dbuf_add
    test rdx, rdx
    jz 1b
    mov rdi, rax
    mov rsi, rdx
    mov eax, [r13 + MK_sev]
    and eax, 3
    lea rcx, [rip + sev_colors]
    mov edx, [rcx + rax*4]
    mov ecx, HCS_DIAG
    call part
    jmp 1b
2:  # the providers' texts are in hc_secs (marked by kind HCS_EXT with offset -1 - index)
    xor r12d, r12d
3:  cmp r12, [rip + hc_secs + VEC_len]
    jae 4f
    mov rdi, r12
    not rdi                     # -1 - index: a section, not hc_dbuf
    xor esi, esi
    mov edx, T_FG
    mov ecx, HCS_EXT
    call part
    inc r12
    jmp 3b
4:  mov rdi, rbx
    mov rsi, [rip + hc_pos]
    call deco_tip_at
    mov rdi, rax
    xor esi, esi
    call dbuf_add
    test rdx, rdx
    jz 5f
    mov rdi, rax
    mov rsi, rdx
    mov edx, T_FG
    mov ecx, HCS_DECO
    call part
5:  cmp dword ptr [rip + hc_kind], 0
    jne 9f
    cmp rbx, [rip + g_hover_doc]
    jne 9f
    mov rax, [rip + g_hover_pos]
    cmp rax, [rip + hc_pos]
    jne 9f
    lea rdi, [rip + g_hover_text]
    xor esi, esi
    call dbuf_add
    test rdx, rdx
    jz 9f
    mov rdi, rax
    mov rsi, rdx
    mov edx, T_FG
    mov ecx, HCS_V1
    call part
9:  EPILOGUE

# part_text(i) -> rax ptr, rdx len, ecx color of part i
part_text:
    mov rax, rdi
    shl rax, 5
    lea r8, [rip + hc_parts]
    add r8, rax
    mov ecx, [r8 + 16]
    mov rax, [r8]
    test rax, rax
    js 1f
    add rax, [rip + hc_dbuf + SB_ptr]
    mov rdx, [r8 + 8]
    ret
1:  not rax
    imul rax, rax, HCX_SIZE
    add rax, [rip + hc_secs + VEC_ptr]
    mov rdx, [rax + HCX_len]
    mov rax, [rax + HCX_text]
    ret

# compose(): hc_new = the card's Markdown from the parts, separated by rules: a diagnostic as
# "**error:** message", a provider's text as it is when it agreed markdown, other texts escaped
# (their line breaks kept, leading spaces as no-break spaces)
compose:
    PROLOGUE 16
    call collect
    lea rdi, [rip + hc_new]
    call sb_clear
    xor ebx, ebx
1:  cmp rbx, [rip + hc_nparts]
    jae 9f
    test rbx, rbx
    jz 2f
    lea rdi, [rip + hc_new]
    lea rsi, [rip + .Lrule]
    call sb_push_cstr
2:  mov rax, rbx
    shl rax, 5
    lea rcx, [rip + hc_parts]
    mov r14, [rcx + rax + 24]   # its kind
    mov r15, [rcx + rax]        # its offset (a section: -1 - index)
    mov rdi, rbx
    call part_text
    mov r12, rax
    mov r13, rdx
    cmp r14, HCS_DIAG
    jne 3f
    xor ecx, ecx                # "word: " bold
4:  cmp rcx, r13
    jae 5f
    cmp rcx, 12
    jae 5f
    cmp byte ptr [r12 + rcx], ':'
    je 41f
    inc rcx
    jmp 4b
41: inc rcx
    mov [rsp], rcx
    lea rdi, [rip + hc_new]
    lea rsi, [rip + .Lstrong]
    call sb_push_cstr
    lea rdi, [rip + hc_new]
    mov rsi, r12
    mov rdx, [rsp]
    call push_plain
    lea rdi, [rip + hc_new]
    lea rsi, [rip + .Lstrong]
    call sb_push_cstr
    mov rcx, [rsp]
    add r12, rcx
    sub r13, rcx
    jmp 5f
3:  cmp r14, HCS_EXT
    jne 5f
    mov rax, r15
    not rax
    imul rax, rax, HCX_SIZE
    add rax, [rip + hc_secs + VEC_ptr]
    mov rdi, [rax + HCX_ext]
    mov esi, FEAT_MARKDOWN
    call ext_feature
    test eax, eax
    jz 5f
    lea rdi, [rip + hc_new]     # Markdown as it came
    mov rsi, r12
    mov rdx, r13
    call sb_push
    jmp 6f
5:  lea rdi, [rip + hc_new]
    mov rsi, r12
    mov rdx, r13
    call push_plain
6:  inc rbx
    jmp 1b
9:  EPILOGUE

# push_plain(sb, ptr, len): text as Markdown that shows it as it is: punctuation escaped, a line
# break kept (a hard break inside a paragraph), leading spaces as no-break spaces
push_plain:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
    mov r14d, 1                 # at a line's start
1:  cmp r12, r13
    jae 9f
    movzx r15d, byte ptr [r12]
    inc r12
    cmp r15d, 10
    jne 3f
    test r14d, r14d             # a line with text, followed by one: a hard break
    jnz 2f
    cmp r12, r13
    jae 2f
    cmp byte ptr [r12], 10
    je 2f
    mov rdi, rbx
    mov esi, '\\'
    call sb_push_byte
2:  mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    mov r14d, 1
    jmp 1b
3:  test r14d, r14d
    jz 4f
    cmp r15d, ' '
    jne 4f
    mov rdi, rbx
    lea rsi, [rip + .Lnbsp]
    call sb_push_cstr
    jmp 1b
4:  xor r14d, r14d
    lea rdi, [rip + .Lescaped]
    mov esi, r15d
    call strchr_byte
    test eax, eax
    jz 5f
    mov rdi, rbx
    mov esi, '\\'
    call sb_push_byte
5:  mov rdi, rbx
    mov esi, r15d
    call sb_push_byte
    jmp 1b
9:  EPILOGUE

# strchr_byte(cstr, byte) -> eax 1 when the byte is in the cstr
strchr_byte:
1:  movzx eax, byte ptr [rdi]
    test eax, eax
    jz 8f
    cmp eax, esi
    je 2f
    inc rdi
    jmp 1b
2:  mov eax, 1
    ret
8:  xor eax, eax
    ret

# build() -> eax 1 with hc_md the card's document (parsed again only when its Markdown changed),
# 0 when there is nothing to show
build:
    PROLOGUE
    cmp dword ptr [rip + hc_depth], 0
    je 0f
    lea rdi, [rip + hc_new]     # a card followed into: its text alone
    call sb_clear
    mov eax, [rip + hc_depth]
    dec eax
    imul rax, rax, HCL_SIZE
    add rax, [rip + hc_lv + VEC_ptr]
    lea rdi, [rip + hc_new]
    mov rsi, [rax + HCL_text]
    mov rdx, [rax + HCL_len]
    call sb_push
    jmp 01f
0:  call compose
    cmp qword ptr [rip + hc_nparts], 0
    je 8f
01: mov rdi, [rip + hc_md]
    test rdi, rdi
    jz 1f
    mov rdx, [rip + hc_new + SB_len]
    cmp rdx, [rip + hc_src + SB_len]
    jne 1f
    mov rdi, [rip + hc_new + SB_ptr]
    mov rsi, [rip + hc_src + SB_ptr]
    call mem_eq
    test eax, eax
    jnz 7f
1:  lea rdi, [rip + hc_src]
    call sb_clear
    lea rdi, [rip + hc_src]
    mov rsi, [rip + hc_new + SB_ptr]
    mov rdx, [rip + hc_new + SB_len]
    call sb_push
    mov rdi, [rip + hc_md]
    test rdi, rdi
    jz 2f
    call md_free
2:  mov rdi, [rip + hc_src + SB_ptr]
    mov rsi, [rip + hc_src + SB_len]
    call md_new
    mov [rip + hc_md], rax
    mov rdi, rax                # its text reads as the editor's: code face, syntax text color
    call md_set_editor_text
    mov rdi, [rip + hc_md]      # and its code blocks sit on the card itself
    call md_set_flat
    mov rdi, [rip + hc_md]      # their lines wrap: the card grows downward, nothing is cut
    call md_set_code_wrap
    mov rdi, [rip + hc_md]      # and they are their lines alone: no language and Copy row, no empty line
    call md_set_plain_code
    mov rdi, [rip + hc_md]      # and are [editor] hover_line_height apart
    mov esi, [rip + cfg_hover_line_height]
    sub esi, 100
    call md_set_lead
    call add_links              # hover-links: the words of its code that open another card
    mov dword ptr [rip + hc_mmax], 0    # a new document: measure it again
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE


# ---------------- hover-links: cards followed into ----------------
# With hover-links agreed a hover-query answer's text, and a hover-card request's body, may start
# with lines between "<!--flint-hover" and "-->", each alone on a line: "name TEXT" the card's name
# in the trail, "at LINE COL PATH" where what it shows is defined, "link K TOKEN NAME" the K-th
# word NAME of its code opens another card: flint sends "0 hover-follow TOKEN" and the extension
# asks "ID hover-card TOKEN LEN" with that card.

# split_lines(text, len) -> rax, rdx the text after its lines; hc_tm, hc_tmlen the lines (0 none)
split_lines:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov qword ptr [rip + hc_tm], 0
    mov qword ptr [rip + hc_tmlen], 0
    cmp r12, 20
    jb 8f
    lea rsi, [rip + .Lhl_open]
    mov edx, 16
    call mem_eq
    test eax, eax
    jz 8f
    lea r13, [rbx + 16]
    mov r14, r13
    lea r15, [rbx + r12]
1:  mov rax, r15
    sub rax, r14
    cmp rax, 4
    jb 8f
    cmp dword ptr [r14], 0x0a3e2d2d     # "-->" LF
    je 3f
2:  cmp r14, r15
    jae 8f
    cmp byte ptr [r14], 10
    lea r14, [r14 + 1]
    jne 2b
    jmp 1b
3:  mov rax, r14
    sub rax, r13
    cmp rax, 16384
    ja 4f
    mov [rip + hc_tm], r13
    mov [rip + hc_tmlen], rax
4:  lea rax, [r14 + 4]
    mov rdx, r15
    sub rdx, rax
    EPILOGUE
8:  mov rax, rbx
    mov rdx, r12
    EPILOGUE

# meta_of(level) -> rax its lines, rdx their length, rcx its provider (level 0: the hover itself)
meta_of:
    test edi, edi
    jnz 1f
    mov rax, [rip + hc_m0]
    mov rdx, [rip + hc_m0len]
    mov rcx, [rip + hc_m0ext]
    ret
1:  lea eax, [rdi - 1]
    imul rax, rax, HCL_SIZE
    add rax, [rip + hc_lv + VEC_ptr]
    mov rcx, [rax + HCL_ext]
    mov rdx, [rax + HCL_mlen]
    mov rax, [rax + HCL_meta]
    ret

# meta_line(lines, len, word cstr, n) -> eax 1 at the n-th (from 0) line that starts with the word:
#   ps_ptr after it, ps_lend at the line's end
meta_line:
    PROLOGUE
    mov r12, rdx
    mov r13d, ecx
    test rdi, rdi
    jz 8f
    mov [rip + ps_ptr], rdi
    add rsi, rdi
    mov [rip + ps_end], rsi
    mov rdi, r12
    call strlen
    mov r14, rax
1:  call ps_line
    test eax, eax
    jz 8f
    mov rbx, [rip + ps_lend]
    call ps_word
    cmp rdx, r14
    jne 2f
    mov rdi, rax
    mov rsi, r12
    mov rdx, r14
    call mem_eq
    test eax, eax
    jz 2f
    test r13d, r13d
    jz 7f
    dec r13d
2:  lea rax, [rbx + 1]
    mov [rip + ps_ptr], rax
    jmp 1b
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# crumb_name(level) -> rax, rdx its name in the trail
crumb_name:
    PROLOGUE
    call meta_of
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [rip + .Lm_name]
    xor ecx, ecx
    call meta_line
    test eax, eax
    jz 1f
    mov rax, [rip + ps_ptr]
    mov rdx, [rip + ps_lend]
    sub rdx, rax
    jbe 1f
    EPILOGUE
1:  lea rax, [rip + .Lm_none]
    mov edx, 3
    EPILOGUE

# free_levels(): no card followed into, no lines, nothing asked
free_levels:
    PROLOGUE
    xor ebx, ebx
1:  cmp rbx, [rip + hc_lv + VEC_len]
    jae 2f
    imul r12, rbx, HCL_SIZE
    add r12, [rip + hc_lv + VEC_ptr]
    inc rbx
    mov rdi, [r12 + HCL_meta]
    call mem_free
    mov rdi, [r12 + HCL_text]
    call mem_free
    jmp 1b
2:  mov qword ptr [rip + hc_lv + VEC_len], 0
    mov dword ptr [rip + hc_depth], 0
    mov dword ptr [rip + hc_pin], 0
    mov dword ptr [rip + hc_act], 0
    mov dword ptr [rip + hc_hh], 0
    mov rdi, [rip + hc_m0]
    call mem_free
    mov qword ptr [rip + hc_m0], 0
    mov qword ptr [rip + hc_m0len], 0
    mov qword ptr [rip + hc_fext], 0
    EPILOGUE

# links_ext_gone(rbx ext): its cards and lines go (the hover's own texts stay)
links_ext_gone:
    cmp rbx, [rip + hc_fext]
    jne 1f
    mov qword ptr [rip + hc_fext], 0
1:  cmp qword ptr [rip + hc_lv + VEC_len], 0
    jne 2f
    cmp rbx, [rip + hc_m0ext]
    jne 9f
    cmp qword ptr [rip + hc_m0], 0
    je 9f
2:  push rbx
    call free_levels
    pop rbx
    inc qword ptr [rip + hc_gen]
    mov qword ptr [rip + hc_src + SB_len], 0
9:  ret

# add_links(): the shown card's "link" lines as word links of its document, targets "flint-hover:N"
add_links:
    PROLOGUE
    xor ebx, ebx
1:  mov edi, [rip + hc_depth]
    call meta_of
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [rip + .Lm_link]
    mov ecx, ebx
    call meta_line
    test eax, eax
    jz 9f
    call ps_num
    test edx, edx
    jz 8f
    mov r12, rax
    call ps_word
    test rdx, rdx
    jz 8f
    call ps_word
    test rdx, rdx
    jz 8f
    mov r13, rax
    mov r14, rdx
    lea rdi, [rip + hc_buf]
    call sb_clear
    lea rdi, [rip + hc_buf]
    lea rsi, [rip + .Lhl]
    call sb_push_cstr
    lea rdi, [rip + hc_buf]
    mov rsi, rbx
    call sb_push_u64
    mov rdi, [rip + hc_md]
    mov rsi, r13
    mov edx, r14d
    mov ecx, r12d
    mov r8, [rip + hc_buf + SB_ptr]
    mov r9, [rip + hc_buf + SB_len]
    call md_word_link
8:  inc ebx
    cmp ebx, HC_LINKS
    jb 1b
9:  EPILOGUE

# link_click(i): a link of the card's document was clicked: a word link asks for its card (with
#   ctrl or cmd: for its definition), any other is followed as before
link_click:
    PROLOGUE
    mov ebx, edi
    mov rdi, [rip + hc_md]
    mov esi, ebx
    call md_link
    cmp rdx, 13
    jb 5f
    mov r12, rax
    mov r13, rdx
    mov rdi, rax
    lea rsi, [rip + .Lhl]
    mov edx, 12
    call mem_eq
    test eax, eax
    jz 5f
    lea rdi, [r12 + 12]
    lea rsi, [r13 - 12]
    call parse_u64
    cmp rax, HC_LINKS
    jae 9f
    add eax, HCA_LINK
    test dword ptr [rip + g_mods], MOD_CTRL | MOD_SUPER
    jz 1f
    or eax, HCA_OPEN
1:  mov [rip + hc_act], eax
    jmp 9f
5:  mov rdi, [rip + hc_md]
    mov esi, ebx
    call md_open_link
9:  EPILOGUE

# do_act(): what a click in the card asked for, once the card is drawn
do_act:
    mov eax, [rip + hc_act]
    test eax, eax
    jz 9f
    mov dword ptr [rip + hc_act], 0
    cmp dword ptr [rip + hc_state], 2
    jne 9f
    cmp eax, HCA_BACK
    je back
    cmp eax, HCA_GOTO
    je goto_cur
    cmp eax, HCA_LINK
    jae 1f
    lea edi, [rax - HCA_LEVEL]
    jmp to_level
1:  mov esi, eax
    shr esi, 12
    and esi, 1
    lea edi, [rax - HCA_LINK]
    and edi, 0xff
    jmp follow
9:  ret

# back(): the card before this one; to_level(n): the trail's card n
back:
    mov edi, [rip + hc_depth]
    test edi, edi
    jz 9f
    dec edi
to_level:
    cmp edi, [rip + hc_depth]
    jae 9f
    mov [rip + hc_depth], edi
    mov dword ptr [rip + hc_scroll], 0
    mov dword ptr [rip + hc_hscroll], 0
    mov dword ptr [rip + g_dirty], 1
9:  ret

# follow(n, open): tell the shown card's provider its link n was chosen: "0 hover-follow TOKEN".
#   The card stays from now without the pointer, and has the keyboard
follow:
    PROLOGUE 16
    mov ebx, edi
    mov [rsp], esi
    mov edi, [rip + hc_depth]
    call meta_of
    mov r12, rcx
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [rip + .Lm_link]
    mov ecx, ebx
    call meta_line
    test eax, eax
    jz 9f
    call ps_num
    call ps_word
    test rdx, rdx
    jz 9f
    cmp rdx, 64
    ja 9f
    mov r13, rax
    mov r14, rdx
    lea rdi, [rip + hc_ftok]
    mov rsi, r13
    mov rdx, r14
    call memcpy
    mov [rip + hc_ftoklen], r14
    mov [rip + hc_fext], r12
    mov eax, [rsp]
    mov [rip + hc_fgoto], eax
    lea rdi, [rip + hc_buf]
    call sb_clear
    lea rdi, [rip + hc_buf]
    lea rsi, [rip + .Lv_follow]
    call sb_push_cstr
    lea rdi, [rip + hc_buf]
    mov rsi, r13
    mov rdx, r14
    call sb_push
    lea rdi, [rip + hc_buf]
    mov esi, 10
    call sb_push_byte
    mov rdi, r12
    mov rsi, [rip + hc_buf + SB_ptr]
    mov rdx, [rip + hc_buf + SB_len]
    call ext_send
    mov dword ptr [rip + hc_pin], 1
    mov dword ptr [rip + hc_focus], 1
9:  EPILOGUE

# FN hovercard_h_card(): ID hover-card TOKEN LEN + a card (feature hover-links): the card the
#   link last chosen opens; one for any other token is taken and dropped
FN hovercard_h_card
    PROLOGUE
    call extproto_cur
    mov rbx, rax
    mov rdi, rbx
    mov esi, FEAT_HOVER_LINKS
    call ext_feature
    test eax, eax
    jz 7f
    call extproto_nfields
    cmp rax, 4
    jne 8f
    mov edi, 2
    call extproto_field_at
    mov r12, rax
    mov r13, rdx
    call extproto_body
    mov r14, rax
    mov r15, rdx
    cmp rbx, [rip + hc_fext]
    jne 5f
    cmp r13, [rip + hc_ftoklen]
    jne 5f
    mov rdi, r12
    lea rsi, [rip + hc_ftok]
    mov rdx, r13
    call mem_eq
    test eax, eax
    jz 5f
    mov qword ptr [rip + hc_fext], 0
    cmp dword ptr [rip + hc_state], 2
    jne 5f
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r15
    call take_follow
    mov dword ptr [rip + g_dirty], 1
5:  call extproto_req_id
    mov rdi, rax
    call extproto_ok
    EPILOGUE
7:  call extproto_req_id
    mov rdi, rax
    lea rsi, [rip + .Le_card_unknown]
    call extproto_error
    EPILOGUE
8:  call extproto_req_id
    mov rdi, rax
    lea rsi, [rip + .Le_card_syntax]
    call extproto_error
    EPILOGUE

# take_follow(ext, body, len): a card, its lines first: the next card of the trail (the cards
#   after the shown one go), or with hc_fgoto the editor at its "at" line
take_follow:
    PROLOGUE 16
    mov rbx, rdi
    mov rdi, rsi
    mov rsi, rdx
    call split_lines
    mov r14, rax
    mov r15, rdx
    mov r13, [rip + hc_tm]
    mov rax, [rip + hc_tmlen]
    mov [rsp], rax
    cmp r15, HC_TEXT_MAX
    ja 9f
    cmp dword ptr [rip + hc_fgoto], 0
    je 3f
    mov rdi, r13
    mov rsi, [rsp]
    call goto_meta
    jmp 9f
3:  test r15, r15
    jz 9f
    mov eax, [rip + hc_depth]   # the cards after the shown one go
4:  cmp rax, [rip + hc_lv + VEC_len]
    jae 5f
    mov rcx, [rip + hc_lv + VEC_len]
    dec rcx
    mov [rip + hc_lv + VEC_len], rcx
    imul r12, rcx, HCL_SIZE
    add r12, [rip + hc_lv + VEC_ptr]
    mov rdi, [r12 + HCL_meta]
    call mem_free
    mov rdi, [r12 + HCL_text]
    call mem_free
    mov eax, [rip + hc_depth]
    jmp 4b
5:  cmp rax, HC_DEPTH
    jae 9f
    mov rdi, r14
    mov rsi, r15
    call normalize
    cmp qword ptr [rip + hc_buf + SB_len], 0
    je 9f
    lea rdi, [rip + hc_lv]
    mov esi, HCL_SIZE
    call vec_push
    mov r12, rax
    mov [r12 + HCL_ext], rbx
    mov rdi, [rsp]
    mov [r12 + HCL_mlen], rdi
    inc rdi
    call mem_alloc
    mov [r12 + HCL_meta], rax
    mov rdi, rax
    mov rsi, r13
    mov rdx, [r12 + HCL_mlen]
    call memcpy
    mov rdi, [rip + hc_buf + SB_len]
    mov [r12 + HCL_len], rdi
    call mem_alloc
    mov [r12 + HCL_text], rax
    mov rdi, rax
    mov rsi, [rip + hc_buf + SB_ptr]
    mov rdx, [r12 + HCL_len]
    call memcpy
    inc dword ptr [rip + hc_depth]
    mov dword ptr [rip + hc_scroll], 0
    mov dword ptr [rip + hc_hscroll], 0
    inc qword ptr [rip + hc_gen]
9:  EPILOGUE

# goto_cur() -> eax 1 when the editor went where the shown card's "at" line says (the card closes)
goto_cur:
    mov edi, [rip + hc_depth]
    call meta_of
    mov rdi, rax
    mov rsi, rdx
# goto_meta(lines, len) -> eax 1 when the editor went to their "at LINE COL PATH"
goto_meta:
    PROLOGUE
    lea rdx, [rip + .Lm_at]
    xor ecx, ecx
    call meta_line
    test eax, eax
    jz 8f
    call ps_num
    test edx, edx
    jz 8f
    mov r12, rax
    call ps_num
    test edx, edx
    jz 8f
    mov r13, rax
    mov r14, [rip + ps_ptr]
    mov r15, [rip + ps_lend]
    sub r15, r14
    jbe 8f
    cmp r15, 4000
    ja 8f
    lea rdi, [rip + hc_buf]
    call sb_clear
    lea rdi, [rip + hc_buf]
    mov rsi, r14
    mov rdx, r15
    call sb_push
    lea rdi, [rip + hc_buf]
    xor esi, esi
    call sb_push_byte
    call close
    mov rdi, [rip + hc_buf + SB_ptr]
    call lf_open_path
    test rax, rax
    jz 8f
    mov rbx, rax
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    call lf_pos_near
    mov [rbx + DOC_anchor], rax
    mov [rbx + DOC_cur], rax
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
    call ed_touch
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# head_h() -> eax the header's height, kept in hc_hh: a card followed into, or a hover whose
#   lines name it, has one
head_h:
    PROLOGUE
    xor ebx, ebx
    cmp dword ptr [rip + hc_depth], 0
    jne 1f
    mov rdi, [rip + hc_m0]
    mov rsi, [rip + hc_m0len]
    lea rdx, [rip + .Lm_name]
    xor ecx, ecx
    call meta_line
    test eax, eax
    jz 2f
1:  mov ebx, [rip + g_face_small + FACE_lineh]
    add ebx, [rip + g_mt + 4*MI_8]
    add ebx, [rip + g_mt + 4*MI_4]
2:  mov [rip + hc_hh], ebx
    mov eax, ebx
    EPILOGUE

# head_w() -> eax the text width a card needs for its header (0 without one)
head_w:
    PROLOGUE
    xor eax, eax
    cmp dword ptr [rip + hc_hh], 0
    je 9f
    xor ebx, ebx
    xor r12d, r12d
1:  mov edi, ebx
    call crumb_name
    lea rdi, [rip + g_face_small]
    mov rsi, rax
    call text_width
    add r12d, eax
    inc ebx
    cmp ebx, [rip + hc_depth]
    jbe 1b
    lea rdi, [rip + g_face_small]
    lea rsi, [rip + .Lm_sep]
    mov edx, 5
    call text_width
    imul eax, [rip + hc_depth]
    add eax, r12d
    mov ecx, [rip + hc_hh]
    lea eax, [rax + rcx*2]
    add eax, [rip + g_mt + 4*MI_8]
9:  EPILOGUE

# hbtn(id, x, y, size, icon, tip cstr) -> eax 1 when clicked: a square icon button of the header
#   (hc_hen 0: drawn dim, never pressed)
hbtn:
    PROLOGUE 32
    mov ebx, esi
    mov r12d, edx
    mov r13d, ecx
    mov [rsp], edi
    mov [rsp + 4], r8d
    mov [rsp + 8], r9
    xor r14d, r14d
    cmp dword ptr [rip + hc_hen], 0
    je 2f
    mov esi, ebx
    mov edx, r12d
    mov ecx, r13d
    mov r8d, r13d
    call ui_btn
    mov r14d, eax
    test eax, UB_HOVER
    jz 1f
    mov dword ptr [rip + g_cursor], CUR_POINTER
1:  test r14d, UB_HOVER | UB_HELD
    jz 2f
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    mov ecx, r13d
    M r8d, MI_3
    COLOR r9d, T_HOVER
    test r14d, UB_HELD
    jz 11f
    COLOR r9d, T_ACTIVE
11: call gfx_round_rect
2:  mov edi, [rsp + 4]
    mov esi, ebx
    mov edx, r12d
    mov ecx, r13d
    mov r8d, r13d
    COLOR r9d, T_BORDER
    cmp dword ptr [rip + hc_hen], 0
    je 3f
    COLOR r9d, T_MUTED
    test r14d, UB_HOVER
    jz 3f
    COLOR r9d, T_FG
3:  call ui_icon_center
    cmp dword ptr [rip + hc_hen], 0
    je 4f
    mov edi, [rsp]
    mov esi, ebx
    lea edx, [r12 + r13]
    mov ecx, r13d
    mov r8d, r14d
    mov r9, [rsp + 8]
    call tip_note_text
4:  xor eax, eax
    test r14d, UB_CLICK
    setnz al
    EPILOGUE

# head_draw(x, y, w): the card's header: Back, the trail (a name before the last goes back to its
#   card), Go to Definition where the card says where that is, a rule under it
head_draw:
    PROLOGUE 48
    cmp dword ptr [rip + hc_hh], 0
    je 9f
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov eax, [rip + hc_hh]
    sub eax, [rip + g_mt + 4*MI_4]
    mov [rsp + 12], eax         # a button's side
    mov eax, [rip + hc_hh]      # the text's baseline
    sub eax, [rip + g_face_small + FACE_lineh]
    sar eax, 1
    add eax, [rip + g_face_small + FACE_ascent]
    add eax, [rsp + 4]
    mov [rsp + 16], eax
    mov eax, [rip + hc_depth]
    mov [rip + hc_hen], eax
    mov edi, ID_HC_BACK
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_4]
    mov edx, [rsp + 4]
    add edx, [rip + g_mt + 4*MI_2]
    mov ecx, [rsp + 12]
    mov r8d, IC_BACK
    lea r9, [rip + .Ltip_back]
    call hbtn
    test eax, eax
    jz 1f
    mov dword ptr [rip + hc_act], HCA_BACK
1:  # the definition's button, at the right
    mov dword ptr [rsp + 24], 0 # the room it takes
    mov edi, [rip + hc_depth]
    call meta_of
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [rip + .Lm_at]
    xor ecx, ecx
    call meta_line
    test eax, eax
    jz 2f
    mov eax, [rsp + 12]
    add eax, [rip + g_mt + 4*MI_4]
    mov [rsp + 24], eax
    mov dword ptr [rip + hc_hen], 1
    mov edi, ID_HC_GOTO
    mov esi, [rsp]
    add esi, [rsp + 8]
    sub esi, eax
    mov edx, [rsp + 4]
    add edx, [rip + g_mt + 4*MI_2]
    mov ecx, [rsp + 12]
    mov r8d, IC_FILE
    lea r9, [rip + .Ltip_goto]
    call hbtn
    test eax, eax
    jz 2f
    mov dword ptr [rip + hc_act], HCA_GOTO
2:  # the trail, cut to its room
    mov r12d, [rsp]
    add r12d, [rip + g_mt + 4*MI_8]
    add r12d, [rsp + 12]        # x
    mov edi, r12d
    mov esi, [rsp + 4]
    mov edx, [rsp]
    add edx, [rsp + 8]
    sub edx, [rsp + 24]
    sub edx, r12d
    mov ecx, [rip + hc_hh]
    call gfx_clip_push
    xor ebx, ebx
3:  test ebx, ebx
    jz 4f
    lea rdi, [rip + g_face_small]
    mov esi, r12d
    mov edx, [rsp + 16]
    lea rcx, [rip + .Lm_sep]
    mov r8d, 5
    COLOR r9d, T_MUTED
    call text_draw
    mov r12d, eax
4:  mov edi, ebx
    call crumb_name
    mov r13, rax
    mov r14, rdx
    lea rdi, [rip + g_face_small]
    mov rsi, r13
    mov rdx, r14
    call text_width
    mov r15d, eax
    COLOR eax, T_ACCENT         # the shown card's own name stands out
    mov [rsp + 28], eax
    cmp ebx, [rip + hc_depth]
    jae 6f
    COLOR eax, T_MUTED          # a card before the shown one: back to it
    mov [rsp + 28], eax
    lea edi, [rbx + ID_HC_CRUMB]
    mov esi, r12d
    mov edx, [rsp + 4]
    mov ecx, r15d
    mov r8d, [rip + hc_hh]
    call ui_btn
    test eax, UB_HOVER
    jz 5f
    mov dword ptr [rip + g_cursor], CUR_POINTER
    COLOR ecx, T_FG
    mov [rsp + 28], ecx
5:  test eax, UB_CLICK
    jz 6f
    lea eax, [rbx + HCA_LEVEL]
    mov [rip + hc_act], eax
6:  lea rdi, [rip + g_face_small]
    mov esi, r12d
    mov edx, [rsp + 16]
    mov rcx, r13
    mov r8d, r14d
    mov r9d, [rsp + 28]
    call text_draw
    add r12d, r15d
    inc ebx
    cmp ebx, [rip + hc_depth]
    jbe 3b
    call gfx_clip_pop
    mov edi, [rsp]              # the rule under it
    mov esi, [rsp + 4]
    add esi, [rip + hc_hh]
    mov edx, [rsp + 8]
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
9:  EPILOGUE

# dump_levels(sb): print-hover-card: "trail: A > B" for a card with a header, "links: NAME ..."
#   for the shown card's links, "level N: TEXT" for a card followed into (line feeds as \n)
dump_levels:
    PROLOGUE
    mov r12, rdi
    cmp dword ptr [rip + hc_state], 2
    jne 9f
    call head_h
    test eax, eax
    jz 3f
    mov rdi, r12
    lea rsi, [rip + .Ld_trail]
    call sb_push_cstr
    xor ebx, ebx
1:  test ebx, ebx
    jz 2f
    mov rdi, r12
    lea rsi, [rip + .Ld_gt]
    call sb_push_cstr
2:  mov edi, ebx
    call crumb_name
    mov rdi, r12
    mov rsi, rax
    call sb_push
    inc ebx
    cmp ebx, [rip + hc_depth]
    jbe 1b
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
3:  xor ebx, ebx                # its links
4:  mov edi, [rip + hc_depth]
    call meta_of
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [rip + .Lm_link]
    mov ecx, ebx
    call meta_line
    test eax, eax
    jz 6f
    call ps_num
    call ps_word
    call ps_word
    mov r13, rax
    mov r14, rdx
    mov rdi, r12
    lea rsi, [rip + .Ld_links]
    test ebx, ebx
    jz 5f
    lea rsi, [rip + .Ld_sp]
5:  call sb_push_cstr
    mov rdi, r12
    mov rsi, r13
    mov rdx, r14
    call sb_push
    inc ebx
    cmp ebx, HC_LINKS
    jb 4b
6:  test ebx, ebx
    jz 7f
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
7:  mov ebx, [rip + hc_depth]
    test ebx, ebx
    jz 9f
    mov rdi, r12
    lea rsi, [rip + .Ld_level]
    call sb_push_cstr
    mov rdi, r12
    mov esi, ebx
    call sb_push_u64
    mov rdi, r12
    lea rsi, [rip + .Ld_colon]
    call sb_push_cstr
    dec ebx
    imul rbx, rbx, HCL_SIZE
    add rbx, [rip + hc_lv + VEC_ptr]
    mov r13, [rbx + HCL_text]
    mov r14, [rbx + HCL_len]
    add r14, r13
8:  cmp r13, r14
    jae 82f
    movzx esi, byte ptr [r13]
    inc r13
    cmp esi, 10
    jne 81f
    mov rdi, r12
    mov esi, 92
    call sb_push_byte
    mov esi, 'n'
81: mov rdi, r12
    call sb_push_byte
    jmp 8b
82: mov rdi, r12
    mov esi, 10
    call sb_push_byte
9:  EPILOGUE

# FN hovercard_follow(name, len, open) -> eax 1 when the shown card has a link of that name and
#   it was asked for (hover-follow in tests); hovercard_back(), hovercard_goto() -> eax
FN hovercard_follow
    PROLOGUE 16
    mov r12, rdi
    mov r13, rsi
    mov [rsp], edx
    cmp dword ptr [rip + hc_state], 2
    jne 8f
    xor ebx, ebx
1:  mov edi, [rip + hc_depth]
    call meta_of
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [rip + .Lm_link]
    mov ecx, ebx
    call meta_line
    test eax, eax
    jz 8f
    call ps_num
    call ps_word
    call ps_word
    cmp rdx, r13
    jne 2f
    mov rdi, rax
    mov rsi, r12
    mov rdx, r13
    call mem_eq
    test eax, eax
    jz 2f
    mov edi, ebx
    mov esi, [rsp]
    call follow
    mov eax, 1
    EPILOGUE
2:  inc ebx
    cmp ebx, HC_LINKS
    jb 1b
8:  xor eax, eax
    EPILOGUE

FN hovercard_back
    cmp dword ptr [rip + hc_state], 2
    jne 1f
    jmp back
1:  ret

FN hovercard_goto
    xor eax, eax
    cmp dword ptr [rip + hc_state], 2
    jne 1f
    jmp goto_cur
1:  ret

# ---------------- drawing and input ----------------

# FN hovercard_blocks_editor() -> eax 1 while the pointer is over the card
FN hovercard_blocks_editor
    xor eax, eax
    cmp dword ptr [rip + hc_state], 2
    jne 1f
    mov edi, [rip + hc_rect]
    mov esi, [rip + hc_rect + 4]
    mov edx, [rip + hc_rect + 8]
    mov ecx, [rip + hc_rect + 12]
    jmp ui_in
1:  ret

# FN hovercard_draw(): the card, on top of the editor (after the completion list's turn): its
# Markdown laid out at most 80 columns or 60% of the window wide and half the window high; dragging
# selects text, a link opens (http(s) in the browser, flint:// and files in flint)
FN hovercard_draw
    PROLOGUE 64
    cmp dword ptr [rip + hc_state], 2
    jne .Lhd_ret
    call dg_hover_card_ds       # while paused, the debugger's card of the value takes its place
    test rax, rax
    jnz .Lhd_ret
    cmp dword ptr [rip + cp_open], 0
    je 0f
    call close                  # the completion list hides it
    jmp .Lhd_ret
0:  cmp dword ptr [rip + hc_kind], 0
    je 91f
    call anchor                 # an invoked card follows the caret (it may have moved there)
91: call build                  # (a pointer card's v1 answer may come any time)
    test eax, eax
    jz .Lhd_close
    # a card that starts with diagnostics has a Copy button in its top right corner, beside the
    # text (the diagnostics come first)
    mov dword ptr [rsp + 44], 0
    mov dword ptr [rip + hc_copy_x], 0
    cmp dword ptr [rip + hc_depth], 0
    jne 10f
    cmp qword ptr [rip + hc_parts + 24], HCS_DIAG
    jne 10f
    mov eax, [rip + g_face_small + FACE_lineh]
    add eax, [rip + g_mt + 4*MI_8]
    mov [rsp + 44], eax
10: call head_h                 # hover-links: a header with the trail over the text
    mov [rsp + 48], eax
    # the size: the text's widest line, at most half the window high
    M ecx, MI_8
    mov eax, [rip + g_cv + CV_w]
    imul eax, eax, 60
    xor edx, edx
    mov r8d, 100
    div r8d
    mov edx, [rip + g_cw]
    imul edx, edx, HC_COLS
    cmp eax, edx
    jbe 1f
    mov eax, edx
1:  sub eax, ecx
    sub eax, ecx
    sub eax, [rsp + 44]         # the Copy button's column
    cmp eax, 80
    jge 11f
    mov eax, 80
11: mov [rsp + 40], eax         # the most it may take
    # measuring lays the text out at the most, which drops a selection: measure once per
    # document, size and faces, so the layout below keeps its width from frame to frame
    cmp [rip + hc_mmax], eax
    jne 13f
    mov ecx, [rip + g_face_gen]
    cmp ecx, [rip + hc_mgen]
    jne 13f
    mov eax, [rip + hc_mw]
    jmp 12f
13: mov [rip + hc_mmax], eax
    mov ecx, [rip + g_face_gen]
    mov [rip + hc_mgen], ecx
    mov rdi, [rip + hc_md]
    mov esi, eax
    call md_measure
    add eax, [rip + g_mt + 4*MI_4]   # a little room: laid out at its own widest line, a line's
    mov [rip + hc_cw], eax           # last word could wrap
    cmp eax, [rsp + 40]
    jbe 14f
    mov eax, [rsp + 40]
14: mov [rip + hc_mw], eax
12: push rax                    # at least as wide as its header
    push rax
    call head_w
    mov ecx, eax
    pop rax
    pop rax
    cmp eax, ecx
    jge 121f
    mov eax, ecx
121:cmp eax, [rsp + 40]
    jle 122f
    mov eax, [rsp + 40]
122:mov [rsp + 20], eax         # the text's width
    mov [rip + hc_tw], eax
    mov rdi, [rip + hc_md]
    mov esi, eax
    call md_layout
    mov [rip + hc_th], eax
    M ecx, MI_8
    mov edx, [rip + g_cv + CV_h]
    shr edx, 1
    sub edx, ecx
    sub edx, ecx
    cmp eax, edx
    jbe 2f
    mov eax, edx
2:  test eax, eax
    jg 21f
    mov eax, 1
21: mov [rsp + 24], eax         # the text's height shown
    mov eax, [rsp + 20]
    lea eax, [rax + rcx*2]
    add eax, [rsp + 44]
    mov [rsp + 8], eax          # w
    mov eax, [rsp + 24]
    lea eax, [rax + rcx*2]
    add eax, [rsp + 48]
    mov [rsp + 12], eax         # h
    xor edi, edi                # the scroll within the text
    call scroll_px
    xor edi, edi
    call hscroll_px
    # the place: under the word, above it without room, inside the window
    mov eax, [rip + hc_ax]
    mov ecx, [rip + g_cv + CV_w]
    sub ecx, [rsp + 8]
    cmp eax, ecx
    jle 4f
    mov eax, ecx
4:  test eax, eax
    jns 41f
    xor eax, eax
41: mov [rsp], eax
    mov eax, [rip + hc_ay]
    mov ecx, eax
    add ecx, [rsp + 12]
    mov edx, [rip + g_cv + CV_h]
    sub edx, [rip + g_mt + 4*MI_STATUS]
    cmp ecx, edx
    jle 5f
    mov ecx, [rip + hc_ay0]
    sub ecx, [rsp + 12]
    js 5f
    mov eax, ecx
5:  mov [rsp + 4], eax
    lea rax, [rip + hc_rect]
    mov ecx, [rsp]
    mov [rax], ecx
    mov ecx, [rsp + 4]
    mov [rax + 4], ecx
    mov ecx, [rsp + 8]
    mov [rax + 8], ecx
    mov ecx, [rsp + 12]
    mov [rax + 12], ecx
    # a pointer card stays while the pointer is on it or on its range, and 400 ms after
    cmp dword ptr [rip + hc_kind], 0
    jne 6f
    cmp dword ptr [rip + hc_pin], 0
    je 50f
    mov qword ptr [rip + hc_leave], 0   # followed into: it stays until a press outside it
    cmp dword ptr [rip + g_pressed], 0
    je 6f
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call ui_in
    test eax, eax
    jnz 6f
    jmp .Lhd_close
50: call pointer_in
    test eax, eax
    jz 51f
    mov qword ptr [rip + hc_leave], 0
    jmp 6f
51: cmp qword ptr [rip + hc_leave], 0
    jne 52f
    call time_ms
    mov [rip + hc_leave], rax
    jmp 6f
52: call time_ms
    sub rax, [rip + hc_leave]
    cmp rax, HC_GRACE
    jge .Lhd_close
6:  # the wheel over it scrolls
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call ui_in
    test eax, eax
    jz 7f
    call wheel_xy               # (sideways with Shift, or a sideways wheel: a long code line)
    push rax
    push rax
    mov edi, edx
    test edi, edi
    jz 61f
    call scroll_px
61: pop rdi
    pop rax
    test edi, edi
    jz 7f
    call hscroll_px
7:  # the frame
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    cmp dword ptr [rip + hc_focus], 0
    je 71f
    cmp dword ptr [rip + hc_pin], 0     # a card that was followed has the keyboard, and no ring
    jne 71f
    COLOR r9d, T_ACCENT
71: COLOR eax, T_POPUP
    push rax
    push rax
    call gfx_frame
    add rsp, 16
    mov edx, [rsp + 44]         # the diagnostics' Copy button
    test edx, edx
    jz 72f
    mov edi, [rsp]
    add edi, [rsp + 8]
    sub edi, edx
    sub edi, [rip + g_mt + 4*MI_4]
    mov esi, [rsp + 4]
    add esi, [rip + g_mt + 4*MI_4]
    call copy_button
72: mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    call head_draw
    M ecx, MI_8
    mov eax, [rsp]
    add eax, ecx
    mov [rsp + 28], eax         # the text's x, y
    mov eax, [rsp + 4]
    add eax, ecx
    add eax, [rsp + 48]
    mov [rsp + 32], eax
    # dragging over the text selects it
    mov edi, ID_HC_AREA
    mov esi, [rsp + 28]
    mov edx, [rsp + 32]
    mov ecx, [rsp + 20]
    mov r8d, [rsp + 24]
    call ui_btn
    mov r8d, eax
    mov rdi, [rip + hc_md]
    mov esi, [rsp + 28]
    sub esi, [rip + hc_hscroll]
    mov edx, [rsp + 32]
    mov ecx, [rip + hc_scroll]
    call md_select_mouse
    mov edi, [rsp + 28]
    mov esi, [rsp + 32]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    call gfx_clip_push
    mov eax, ID_HC_LINKS
    push rax
    push rax
    mov rdi, [rip + hc_md]      # moved left by the sideways scroll (the clip keeps the card)
    mov esi, [rsp + 16 + 28]
    sub esi, [rip + hc_hscroll]
    mov edx, [rsp + 16 + 32]
    mov ecx, [rsp + 16 + 20]
    add ecx, [rip + hc_hscroll]
    mov r8d, [rsp + 16 + 24]
    mov r9d, [rip + hc_scroll]
    call md_draw
    add rsp, 16
    mov [rsp + 36], eax
    call gfx_clip_pop
    mov esi, [rsp + 36]
    test esi, esi
    js .Lhd_ret
    mov edi, esi                # a link: flint follows it (others are left alone in a card)
    call link_click
    jmp .Lhd_ret
.Lhd_close:
    call close
.Lhd_ret:
    call do_act
    EPILOGUE

# pointer_in() -> eax 1 when the pointer is over the card or rests on its range
pointer_in:
    mov edi, [rip + hc_rect]
    mov esi, [rip + hc_rect + 4]
    mov edx, [rip + hc_rect + 8]
    mov ecx, [rip + hc_rect + 12]
    push rbx
    call ui_in
    pop rbx
    test eax, eax
    jnz 1f
    mov rdi, [rip + g_hover_doc]
    mov rsi, [rip + g_hover_pos]
    jmp on_range
1:  ret

# scroll_px(n): the card's text moves by n pixels, within it (0: kept within after a new layout)
scroll_px:
    mov eax, [rip + hc_scroll]
    add eax, edi
    mov ecx, [rip + hc_th]      # at most its height less what shows (half the window, its padding)
    mov edx, [rip + g_cv + CV_h]
    shr edx, 1
    sub edx, [rip + g_mt + 4*MI_8]
    sub edx, [rip + g_mt + 4*MI_8]
    sub ecx, edx
    cmp eax, ecx
    jle 1f
    mov eax, ecx
1:  test eax, eax
    jns 2f
    xor eax, eax
2:  cmp eax, [rip + hc_scroll]
    je 3f
    mov [rip + hc_scroll], eax
    mov dword ptr [rip + g_dirty], 1
3:  ret

# hscroll_px(n): the card's text moves sideways by n pixels, within its widest line
hscroll_px:
    mov eax, [rip + hc_hscroll]
    add eax, edi
    mov ecx, [rip + hc_cw]
    sub ecx, [rip + hc_tw]
    cmp eax, ecx
    jle 1f
    mov eax, ecx
1:  test eax, eax
    jns 2f
    xor eax, eax
2:  cmp eax, [rip + hc_hscroll]
    je 3f
    mov [rip + hc_hscroll], eax
    mov dword ptr [rip + g_dirty], 1
3:  ret

# FN hovercard_key(keysym, cp, mods) -> eax 1 when the card took the key (the editor's keyboard):
# a focused card scrolls with the arrows and pages and closes with Escape; otherwise Escape closes
# it and any other key (but ctrl+i, which focuses it) closes it and goes on
FN hovercard_key
    cmp dword ptr [rip + hc_state], 0
    jne 1f
    xor eax, eax
    ret
1:  PROLOGUE
    mov r12d, edi
    mov r13d, edx
    cmp r12d, 0xffe1            # modifiers alone
    jb 2f
    cmp r12d, 0xffee
    jbe 8f
2:  cmp r12d, KEY_ESCAPE
    jne 3f
    call close
    jmp 7f
3:  cmp dword ptr [rip + hc_focus], 0
    je 5f
    cmp r12d, KEY_BACKSPACE     # hover-links: back a card, the definition of the one shown
    jne 301f
    cmp dword ptr [rip + hc_depth], 0
    je 301f
    call back
    jmp 7f
301:cmp r12d, KEY_RETURN
    jne 302f
    call goto_cur
    test eax, eax
    jnz 7f
302:test r13d, MOD_CTRL
    jz 31f
    cmp r12d, 'c'               # ctrl+c: the selected text to the clipboard
    jne 32f
    call copy_selection
    jmp 7f
32: cmp r12d, 'a'               # ctrl+a: all of it selected
    jne 31f
    mov rdi, [rip + hc_md]
    test rdi, rdi
    jz 7f
    call md_select_all
    jmp 7f
31: mov edi, [rip + g_lh]
    cmp r12d, KEY_DOWN
    je 4f
    neg edi
    cmp r12d, KEY_UP
    je 4f
    mov edi, [rip + g_cv + CV_h]
    shr edi, 2
    cmp r12d, KEY_PAGEDOWN
    je 4f
    neg edi
    cmp r12d, KEY_PAGEUP
    je 4f
    mov edi, [rip + g_cw]       # Left/Right: sideways, four columns at a time
    shl edi, 2
    cmp r12d, KEY_RIGHT
    je 41f
    neg edi
    cmp r12d, KEY_LEFT
    je 41f
    jmp 6f
41: call hscroll_px
    jmp 7f
4:  call scroll_px
    jmp 7f
5:  cmp r12d, 'i'               # ctrl+i: Show Hover again focuses the card
    jne 6f
    test r13d, MOD_CTRL
    jnz 8f
6:  call close
8:  xor eax, eax
    EPILOGUE
7:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE

# sel_text(sb) -> eax 1 with the card's selected text pushed to sb, as copied: the no-break spaces
#   that keep plain text's indentation (push_plain) are ordinary spaces again
sel_text:
    push rbx
    mov rbx, rdi
    mov rsi, rdi
    mov rdi, [rip + hc_md]
    call md_sel_text
    test eax, eax
    jz 9f
    mov rdi, [rbx + SB_ptr]     # in place: C2 A0 -> ' '
    mov rcx, [rbx + SB_len]
    xor esi, esi                # read
    xor edx, edx                # write
1:  cmp rsi, rcx
    jae 3f
    movzx eax, byte ptr [rdi + rsi]
    inc rsi
    cmp eax, 0xc2
    jne 2f
    cmp rsi, rcx
    jae 2f
    cmp byte ptr [rdi + rsi], 0xa0
    jne 2f
    inc rsi
    mov eax, ' '
2:  mov [rdi + rdx], al
    inc rdx
    jmp 1b
3:  mov [rbx + SB_len], rdx
    mov eax, 1
9:  pop rbx
    ret

# copy_button(x, y, size): the diagnostics' Copy icon button, drawn as a code block's is; a click
# copies them
copy_button:
    PROLOGUE
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    mov eax, r13d
    shr eax, 1
    lea ecx, [rbx + rax]
    mov [rip + hc_copy_x], ecx
    lea ecx, [r12 + rax]
    mov [rip + hc_copy_y], ecx
    mov edi, ID_HC_COPY
    mov esi, ebx
    mov edx, r12d
    mov ecx, r13d
    mov r8d, r13d
    call ui_btn
    mov r14d, eax
    test eax, UB_HOVER
    jz 1f
    mov dword ptr [rip + g_cursor], CUR_POINTER
1:  test r14d, UB_HOVER | UB_HELD
    jz 2f
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    mov ecx, r13d
    M r8d, MI_3
    COLOR r9d, T_HOVER
    test r14d, UB_HELD
    jz 11f
    COLOR r9d, T_ACTIVE
11: call gfx_round_rect
2:  mov edi, IC_COPY
    mov esi, ebx
    mov edx, r12d
    mov ecx, r13d
    mov r8d, r13d
    COLOR r9d, T_MUTED
    test r14d, UB_HOVER
    jz 3f
    COLOR r9d, T_FG
3:  call ui_icon_center
    mov edi, ID_HC_COPY
    mov esi, ebx
    lea edx, [r12 + r13]
    mov ecx, r13d
    mov r8d, r14d
    lea r9, [rip + .Lcopy_diag]
    call tip_note_text
    test r14d, UB_CLICK
    jz 9f
    call copy_diags
9:  EPILOGUE

# copy_diags(): the card's diagnostics to the clipboard, their messages without the "error: "
# word, a blank line between two
copy_diags:
    PROLOGUE 32
    lea rdi, [rsp]
    xor esi, esi
    mov edx, SB_SIZE
    call memset
    xor ebx, ebx
1:  cmp rbx, [rip + hc_nparts]
    jae 5f
    mov rax, rbx
    shl rax, 5
    lea rcx, [rip + hc_parts]
    cmp qword ptr [rcx + rax + 24], HCS_DIAG
    jne 4f
    mov rdi, rbx
    call part_text
    mov r12, rax
    mov r13, rdx
    xor ecx, ecx                # "word: " left off
2:  cmp rcx, r13
    jae 3f
    cmp rcx, 12
    jae 3f
    cmp byte ptr [r12 + rcx], ':'
    je 21f
    inc rcx
    jmp 2b
21: inc rcx
    cmp rcx, r13
    jae 22f
    cmp byte ptr [r12 + rcx], ' '
    jne 22f
    inc rcx
22: add r12, rcx
    sub r13, rcx
3:  cmp qword ptr [rsp + SB_len], 0
    je 31f
    lea rdi, [rsp]
    lea rsi, [rip + .Lblank]
    call sb_push_cstr
31: lea rdi, [rsp]
    mov rsi, r12
    mov rdx, r13
    call sb_push
4:  inc rbx
    jmp 1b
5:  cmp qword ptr [rsp + SB_len], 0
    je 8f
    mov rdi, [rsp + SB_ptr]
    mov rsi, [rsp + SB_len]
    xor edx, edx
    call ed_clip_set
    lea rdi, [rip + .Lcopied_diag]
    test eax, eax
    jnz 6f
    lea rdi, [rip + .Lcopy_failed]
6:  call app_toast
8:  lea rdi, [rsp]
    call sb_free
    EPILOGUE

# copy_selection(): the card's selected text to the clipboard
copy_selection:
    PROLOGUE 32
    mov rdi, [rip + hc_md]
    test rdi, rdi
    jz 9f
    lea rdi, [rsp]
    xor esi, esi
    mov edx, SB_SIZE
    call memset
    lea rdi, [rsp]
    call sel_text
    test eax, eax
    jz 8f
    mov rdi, [rsp + SB_ptr]
    mov rsi, [rsp + SB_len]
    xor edx, edx
    call ed_clip_set
8:  lea rdi, [rsp]
    call sb_free
9:  EPILOGUE

# FN hovercard_point(line, col): the pointer moves over that place of the editor's text (hover-at;
# columns as bytes on a line without tabs); hovercard_xy(line, col) -> eax x, edx y of it
FN hovercard_point
    PROLOGUE
    call hovercard_xy
    test eax, eax
    js 9f
    mov edi, eax
    mov esi, edx
    call app_on_motion
9:  EPILOGUE

FN hovercard_xy
    PROLOGUE
    mov rbx, [rip + g_doc]
    test rbx, rbx
    jz 9f
    mov r12, rdi
    mov r13, rsi
    mov rax, [rbx + DOC_scrolly]
    mov rcx, rax
    shr rax, 8                  # the first line shown
    and ecx, 255
    imul ecx, [rip + g_lh]
    shr ecx, 8
    lea rdx, [r12 - 1]
    sub rdx, rax
    imul edx, [rip + g_lh]
    add edx, [rip + g_ed_y]
    sub edx, ecx
    mov eax, [rip + g_lh]
    shr eax, 1
    add edx, eax
    mov r14d, edx               # y
    lea rax, [r13 - 1]
    imul eax, [rip + g_cw]
    add eax, [rip + g_ed_tx]
    sub eax, [rbx + DOC_scrollx]
    mov ecx, [rip + g_cw]
    shr ecx, 1
    add eax, ecx
    mov edx, r14d
    EPILOGUE
9:  mov eax, -1
    EPILOGUE

# FN hovercard_dump(sb): print-hover-card: "card=none", "card=asking ..." or "card=shown ..." and
# a line per text: "section diag|ext OWNER/NAME|deco|v1: TEXT" (line feeds as \n); "copy=X Y" where
# a card with diagnostics has its Copy button
FN hovercard_dump
    PROLOGUE
    mov r12, rdi
    cmp dword ptr [rip + hc_state], 0
    jne 1f
    mov rdi, r12
    lea rsi, [rip + .Ld_none]
    call sb_push_cstr
    EPILOGUE
1:  mov rdi, r12
    lea rsi, [rip + .Ld_asking]
    cmp dword ptr [rip + hc_state], 1
    je 2f
    lea rsi, [rip + .Ld_shown]
2:  call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Ld_pointer]
    cmp dword ptr [rip + hc_kind], 0
    je 3f
    lea rsi, [rip + .Ld_invoked]
3:  call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Ld_line]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [rip + hc_line]
    call sb_push_u64
    mov rdi, r12
    lea rsi, [rip + .Ld_col]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [rip + hc_col]
    call sb_push_u64
    mov rdi, r12
    lea rsi, [rip + .Ld_focused]
    call sb_push_cstr
    mov rdi, r12
    mov esi, [rip + hc_focus]
    call sb_push_u64
    mov rdi, r12
    lea rsi, [rip + .Ld_waiting]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [rip + hc_reqs + VEC_len]
    call sb_push_u64
    mov rdi, r12
    lea rsi, [rip + .Ld_range]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [rip + hc_re]
    sub rsi, [rip + hc_rs]
    call sb_push_u64
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
    mov eax, [rip + hc_cw]      # "sideways=N/MAX" while a line is wider than the card
    sub eax, [rip + hc_tw]
    jle 30f
    cmp dword ptr [rip + hc_state], 0
    je 30f
    mov [rsp], eax
    mov rdi, r12
    lea rsi, [rip + .Ld_sideways]
    call sb_push_cstr
    mov rdi, r12
    mov esi, [rip + hc_hscroll]
    call sb_push_u64
    mov rdi, r12
    mov esi, '/'
    call sb_push_byte
    mov rdi, r12
    mov esi, [rsp]
    call sb_push_u64
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
30: cmp dword ptr [rip + hc_state], 2  # "copy=X Y": the diagnostics' Copy button
    jne 32f
    cmp dword ptr [rip + hc_copy_x], 0
    jle 32f
    mov rdi, r12
    lea rsi, [rip + .Ld_copy]
    call sb_push_cstr
    mov rdi, r12
    mov esi, [rip + hc_copy_x]
    call sb_push_u64
    mov rdi, r12
    mov esi, ' '
    call sb_push_byte
    mov rdi, r12
    mov esi, [rip + hc_copy_y]
    call sb_push_u64
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
32: mov rdi, [rip + hc_md]      # the selected text, when there is one
    test rdi, rdi
    jz 31f
    lea rdi, [rip + hc_new]
    call sb_clear
    lea rdi, [rip + hc_new]
    call sel_text
    test eax, eax
    jz 31f
    mov rdi, r12
    lea rsi, [rip + .Ld_selected]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [rip + hc_new + SB_ptr]
    mov rdx, [rip + hc_new + SB_len]
    call sb_push
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
31: mov rdi, r12
    call dump_levels
    call collect
    xor ebx, ebx
4:  cmp rbx, [rip + hc_nparts]
    jae 9f
    mov rax, rbx
    shl rax, 5
    lea rcx, [rip + hc_parts]
    mov r13, [rcx + rax + 24]   # its kind
    mov r14, [rcx + rax]
    lea rax, [rip + part_words]
    mov rsi, [rax + r13*8]
    mov rdi, r12
    call sb_push_cstr
    cmp r13, HCS_EXT
    jne 5f
    mov rax, r14
    not rax
    imul rax, rax, HCX_SIZE
    add rax, [rip + hc_secs + VEC_ptr]
    mov rdi, [rax + HCX_ext]
    call ext_full_name
    mov r15, rax
    mov rdi, r12
    mov esi, ' '
    call sb_push_byte
    mov rdi, r12
    mov rsi, r15
    call sb_push_cstr
5:  mov rdi, r12
    lea rsi, [rip + .Ld_colon]
    call sb_push_cstr
    mov rdi, rbx
    call part_text
    mov r13, rax
    lea r14, [rax + rdx]
6:  cmp r13, r14
    jae 7f
    movzx esi, byte ptr [r13]
    inc r13
    cmp esi, 10
    jne 61f
    mov rdi, r12
    mov esi, '\\'
    call sb_push_byte
    mov esi, 'n'
61: mov rdi, r12
    call sb_push_byte
    jmp 6b
7:  mov rdi, r12
    mov esi, 10
    call sb_push_byte
    inc rbx
    jmp 4b
9:  EPILOGUE

.section .rodata
.p2align 3
sev_words: .quad .Ls_error, .Ls_warning, .Ls_info, .Ls_hint
part_words: .quad 0, .Lp_ext, .Lp_diag, .Lp_deco, .Lp_v1
.p2align 2
sev_colors: .long T_ERROR, T_WARNING, T_ACCENT, T_MUTED
.Ls_error: .asciz "error: "
.Ls_warning: .asciz "warning: "
.Ls_info: .asciz "info: "
.Ls_hint: .asciz "hint: "
.Lp_ext: .asciz "section ext"
.Lp_diag: .asciz "section diag"
.Lp_deco: .asciz "section deco"
.Lp_v1: .asciz "section v1"
.Lv_hover: .asciz "hover-query "
.Lk_pointer: .asciz " pointer -"
.Lk_invoked: .asciz " invoked -"
.Lfour: .ascii "    "
.Lnothing: .asciz "No hover information here"
.Ld_none: .asciz "card=none\n"
.Lm_name: .asciz "name"
.Lm_at: .asciz "at"
.Lm_link: .asciz "link"
.Lm_none: .asciz "\342\200\246"
.Lm_sep: .asciz " \342\200\272 "
.Lhl: .asciz "flint-hover:"
.Lv_follow: .asciz "0 hover-follow "
.Lhl_open: .asciz "<!--flint-hover\n"
.Le_card_unknown: .asciz "unknown"
.Le_card_syntax: .asciz "syntax ID hover-card TOKEN LEN"
.Ltip_back: .asciz "Back (Backspace)"
.Ltip_goto: .asciz "Go to Definition (Enter)"
.Ld_trail: .asciz "trail: "
.Ld_gt: .asciz " > "
.Ld_links: .asciz "links: "
.Ld_sp: .asciz " "
.Ld_level: .asciz "level "
.Ld_copy: .asciz "copy="
.Ld_selected: .asciz "selected: "
.Ld_sideways: .asciz "sideways="
.Lrule: .asciz "\n\n---\n\n"
.Lblank: .asciz "\n\n"
.Lcopy_diag: .asciz "Copy"
.Lcopied_diag: .asciz "Diagnostic copied"
.Lcopy_failed: .asciz "Could not copy the diagnostic"
.Lstrong: .asciz "**"
.Lnbsp: .asciz "&nbsp;"
.Lescaped: .asciz "\\`*_{}[]<>()#+-.!|~&:"   # (: as well: no bare URL link)

.Ld_asking: .asciz "card=asking"
.Ld_shown: .asciz "card=shown"
.Ld_pointer: .asciz " kind=pointer"
.Ld_invoked: .asciz " kind=invoked"
.Ld_line: .asciz " line="
.Ld_col: .asciz " col="
.Ld_focused: .asciz " focused="
.Ld_waiting: .asciz " waiting="
.Ld_range: .asciz " range="
.Ld_colon: .asciz ": "
