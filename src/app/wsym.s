# Go to Symbol in Project (docs/extensions/v1.1.md, "workspace-symbols"): the palette's symbol mode
# (ctrl+t, or "#" typed first in Go to File). 120 ms after each change of the query flint asks every
# running provider that agreed workspace-symbols (withdrawing the requests before); answers and
# parts fill the list, which the palette filters and ranks as it does any list; the older results
# stay until the new query's first answer. Choosing one opens its file at its range.
#
#   cmd_workspace_symbols, wsym_changed(query ptr, len) (palette.s, symbol mode), wsym_chosen(i),
#   wsym_tick(), wsym_timeout() -> ms, wsym_reply(ext, id, ok, body, len) -> eax 1 when it answered,
#   wsym_part(ext, id, body, len) -> rax records, -1 broken, -2 not one of its requests,
#   wsym_ext_gone(ext); wsym_mcp(args, out, token): the MCP tool searchSymbols (edmcp.s)
.include "flint.inc"

.equ WS_DEBOUNCE, 120
.equ WS_MAX_HINT, 500           # MAX in the request
.equ WS_KEEP, 5000              # symbols kept for the list
.equ WS_REQS, 16
.equ WS_QUERY_MAX, 256

# a symbol
STRUCT
F WSY_path, 8                   # offsets in ws_bytes, cstrs
F WSY_name, 8
F WSY_detail, 8                 # "container  folder/file:line"
F WSY_l1, 4
F WSY_c1, 4
F WSY_l2, 4
F WSY_c2, 4
ENDSTRUCT WSY_SIZE

.bss
.p2align 3
ws_open: .long 0                # the palette is in symbol mode
ws_fresh: .long 0               # the list holds the current query's answers (else the older ones)
ws_due: .quad 0                 # when to ask (time_ms), 0: not due
ws_reqs: .zero 16 * WS_REQS     # ext, id
ws_nreqs: .quad 0
ws_syms: .zero VEC_SIZE         # WSY
ws_bytes: .zero SB_SIZE
ws_query: .zero SB_SIZE
ws_line: .zero SB_SIZE
ws_tmp: .zero SB_SIZE
mq_token: .quad 0               # the MCP tool's query (wsym_mcp): its token while it waits, else 0
mq_due: .quad 0                 #   when it is given up
mq_reqs: .zero 16 * WS_REQS     #   ext, id
mq_n: .quad 0
mq_count: .quad 0               #   symbols written, at most mq_max
mq_max: .quad 0
mq_out: .zero SB_SIZE
mq_line: .zero SB_SIZE

.text

# FN cmd_workspace_symbols(): ctrl+t
FN cmd_workspace_symbols
    PROLOGUE
    call ed_single
    lea rdi, [rip + .Llabel]
    call palette_wsym_open
    mov dword ptr [rip + ws_open], 1
    mov dword ptr [rip + ws_fresh], 0
    mov qword ptr [rip + ws_syms + VEC_len], 0
    lea rdi, [rip + ws_bytes]
    call sb_clear
    xor edi, edi
    xor esi, esi
    call wsym_changed
    call time_ms                # the empty query: asked at once
    mov [rip + ws_due], rax
    EPILOGUE

# FN wsym_changed(ptr, len): the symbol mode's query changed (palette.s): asked 120 ms later
FN wsym_changed
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov dword ptr [rip + ws_open], 1
    cmp r12, WS_QUERY_MAX
    jbe 1f
    mov r12d, WS_QUERY_MAX
1:  lea rdi, [rip + ws_query]
    call sb_clear
    test r12, r12
    jz 2f
    lea rdi, [rip + ws_query]
    mov rsi, rbx
    mov rdx, r12
    call sb_push
2:  call time_ms
    add rax, WS_DEBOUNCE
    mov [rip + ws_due], rax
    EPILOGUE

# withdraw(): the requests out are not wanted
withdraw:
    PROLOGUE
    xor ebx, ebx
1:  cmp rbx, [rip + ws_nreqs]
    jae 2f
    mov rax, rbx
    shl rax, 4
    lea rcx, [rip + ws_reqs]
    mov rdi, [rcx + rax]
    mov rsi, [rcx + rax + 8]
    call query_withdraw
    inc rbx
    jmp 1b
2:  mov qword ptr [rip + ws_nreqs], 0
    EPILOGUE

# FN wsym_tick(): the query is asked when due; the mode ending withdraws it
FN wsym_tick
    PROLOGUE
    mov rax, [rip + mq_token]   # the MCP tool's query: given up when its time is up
    test rax, rax
    jz 0f
    call time_ms
    cmp rax, [rip + mq_due]
    jb 0f
    call mq_withdraw
    call mq_finish
0:  cmp dword ptr [rip + ws_open], 0
    je 9f
    call palette_wsym_showing
    test eax, eax
    jnz 1f
    mov dword ptr [rip + ws_open], 0
    mov qword ptr [rip + ws_due], 0
    call withdraw
    jmp 9f
1:  mov rax, [rip + ws_due]
    test rax, rax
    jz 9f
    call time_ms
    cmp rax, [rip + ws_due]
    jb 9f
    mov qword ptr [rip + ws_due], 0
    call ask
9:  EPILOGUE

# FN wsym_timeout() -> ms until the query is due, or -1
FN wsym_timeout
    mov rax, [rip + ws_due]
    mov rcx, [rip + mq_due]
    cmp qword ptr [rip + mq_token], 0
    je 0f
    test rax, rax
    jz 1f
    cmp rcx, rax
    jae 0f
1:  mov rax, rcx
0:  test rax, rax
    jz 8f
    push rax
    push rax
    call time_ms
    pop rcx
    pop rcx
    sub rcx, rax
    jns 1f
    xor ecx, ecx
1:  mov eax, ecx
    ret
8:  mov eax, -1
    ret

# ask(): "workspace-symbols MAX LEN" + the query to every running provider of the feature
ask:
    PROLOGUE
    call withdraw
    mov dword ptr [rip + ws_fresh], 0
    lea rdi, [rip + ws_line]
    call sb_clear
    lea rdi, [rip + ws_line]
    lea rsi, [rip + .Lv_wsym]
    call sb_push_cstr
    lea rdi, [rip + ws_line]
    mov rsi, [rip + ws_query + SB_len]
    call sb_push_u64
    xor ebx, ebx
1:  cmp rbx, [rip + g_exts + VEC_len]
    jae 9f
    imul r12, rbx, EXT_SIZE
    add r12, [rip + g_exts + VEC_ptr]
    inc rbx
    cmp qword ptr [rip + ws_nreqs], WS_REQS
    jae 9f
    mov rdi, r12
    call ext_is_visible
    test eax, eax
    jz 1b
    cmp dword ptr [r12 + EXT_status], ES_RUNNING
    jne 1b
    mov rdi, r12
    mov esi, FEAT_WORKSPACE_SYMBOLS
    call ext_feature
    test eax, eax
    jz 1b
    mov rdi, r12
    mov esi, EXT_pv_workspace_symbols
    call ext_pv
    test rax, rax
    jz 1b
    cmp byte ptr [rax], 0
    je 1b
    mov rdi, r12
    xor esi, esi
    mov rdx, [rip + ws_line + SB_ptr]
    mov rcx, [rip + ws_line + SB_len]
    mov r8, [rip + ws_query + SB_ptr]
    mov r9, [rip + ws_query + SB_len]
    call extproto_host_send_body
    test rax, rax
    jz 1b
    mov r13, rax
    mov rdi, r12
    mov rsi, rax
    mov edx, PK_WSYMBOLS
    mov ecx, QO_LANGFEAT
    call query_track
    mov rax, [rip + ws_nreqs]
    shl rax, 4
    lea rcx, [rip + ws_reqs]
    mov [rcx + rax], r12
    mov [rcx + rax + 8], r13
    inc qword ptr [rip + ws_nreqs]
    jmp 1b
9:  EPILOGUE

# req_index(ext, id) -> rax its index among the requests out, or -1
req_index:
    xor eax, eax
1:  cmp rax, [rip + ws_nreqs]
    jae 8f
    mov rcx, rax
    shl rcx, 4
    lea rdx, [rip + ws_reqs]
    cmp [rdx + rcx], rdi
    jne 2f
    cmp [rdx + rcx + 8], rsi
    je 9f
2:  inc rax
    jmp 1b
8:  mov rax, -1
9:  ret

# FN wsym_part(ext, id, body, len) -> rax records taken, -1 when the part breaks the rules, -2 when
# the request is not one of the symbol mode's
FN wsym_part
    PROLOGUE
    mov r12, rdx
    mov r13, rcx
    call req_index
    test rax, rax
    js 7f
    mov rdi, r12
    mov rsi, r13
    call take
    EPILOGUE
7:  call mq_index               # (rdi, rsi kept by req_index) the MCP tool's?
    test rax, rax
    js 8f
    mov rdi, r12
    mov rsi, r13
    call mtake
    EPILOGUE
8:  mov rax, -2
    EPILOGUE

# FN wsym_reply(ext, id, ok, body, len) -> eax 1 when it answered one of the symbol mode's requests
FN wsym_reply
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14, rcx
    mov r15, r8
    call req_index
    test rax, rax
    js .Lwr_mcp
    mov rcx, [rip + ws_nreqs]   # its record goes (the last takes its place)
    dec rcx
    mov [rip + ws_nreqs], rcx
    shl rcx, 4
    shl rax, 4
    lea rdx, [rip + ws_reqs]
    mov rsi, [rdx + rcx]
    mov [rdx + rax], rsi
    mov rsi, [rdx + rcx + 8]
    mov [rdx + rax + 8], rsi
    test r13d, r13d
    jz 7f
    mov rdi, r14
    mov rsi, r15
    call take
    test rax, rax
    jns 7f
    mov rdi, rbx
    mov esi, PK_WSYMBOLS
    call query_dropped
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE
.Lwr_mcp:                       # the MCP tool's request?
    mov rdi, rbx
    mov rsi, r12
    call mq_index
    test rax, rax
    js 8b
    mov rdi, rax
    call mq_drop
    test r13d, r13d
    jz 1f
    mov rdi, r14
    mov rsi, r15
    call mtake
1:  cmp qword ptr [rip + mq_n], 0
    jne 7b
    call mq_finish
    jmp 7b

# take(body, len) -> rax the symbols taken into the list (the first answer of a query replaces the
# older ones), -1 when the body breaks the rules (nothing taken)
take:
    PROLOGUE 64
    mov [rsp], rdi
    mov [rsp + 8], rsi
    mov edx, 10000
    call lf_head
    test rax, rax
    js 8f
    mov r15, rax
    cmp dword ptr [rip + ws_fresh], 0
    jne 1f
    mov dword ptr [rip + ws_fresh], 1     # the older results go now
    mov qword ptr [rip + ws_syms + VEC_len], 0
    lea rdi, [rip + ws_bytes]
    call sb_clear
1:  mov rax, [rip + ws_syms + VEC_len]
    mov [rsp + 16], rax
    mov rax, [rip + ws_bytes + SB_len]
    mov [rsp + 24], rax
2:  test r15, r15
    jz 6f
    dec r15
    call ps_line
    test eax, eax
    jz 7f
    call lf_four
    test eax, eax
    jz 7f
    call ps_word                # KIND (not kept)
    test rdx, rdx
    jz 7f
    call ps_num                 # PATH_LEN
    test edx, edx
    jz 7f
    test rax, rax
    jz 7f
    cmp rax, 4096
    ja 7f
    mov r12, rax
    call ps_num                 # NAME_LEN
    test edx, edx
    jz 7f
    test rax, rax
    jz 7f
    cmp rax, 1000
    ja 7f
    mov r13, rax
    call ps_num                 # DETAIL_LEN
    test edx, edx
    jz 7f
    cmp rax, 1000
    ja 7f
    mov r14, rax
    call ps_eol
    test eax, eax
    jz 7f
    mov rdi, r12
    call lf_take
    test rax, rax
    jz 7f
    mov [rsp + 32], rax         # the path
    mov rdi, rax
    mov rsi, r12
    call lf_path_ok
    test eax, eax
    jz 7f
    mov rdi, r13
    call lf_take
    test rax, rax
    jz 7f
    mov [rsp + 40], rax         # the name
    mov rdi, r14
    call lf_take
    test rax, rax
    jz 7f
    mov [rsp + 48], rax         # the detail
    cmp qword ptr [rip + ws_syms + VEC_len], WS_KEEP
    jae 2b                      # enough to choose from: read and left out
    mov rdi, [rsp + 32]
    mov rsi, r12
    call str_in
    mov [rsp + 56], rax
    mov rdi, [rsp + 40]
    mov rsi, r13
    call str_in
    push rax
    push rax
    mov rdi, [rsp + 48 + 16]    # "container  folder/file:line"
    mov rsi, r14
    mov rdx, [rsp + 56 + 16]
    call detail_in
    mov rcx, rax
    pop rdx
    pop rdx
    push rcx
    push rdx
    lea rdi, [rip + ws_syms]
    mov esi, WSY_SIZE
    call vec_push
    pop rdx
    pop rcx
    mov [rax + WSY_name], rdx
    mov [rax + WSY_detail], rcx
    mov rcx, [rsp + 56]
    mov [rax + WSY_path], rcx
    lea rcx, [rip + lf_tmp4]
    mov edx, [rcx]
    mov [rax + WSY_l1], edx
    mov edx, [rcx + 4]
    mov [rax + WSY_c1], edx
    mov edx, [rcx + 8]
    mov [rax + WSY_l2], edx
    mov edx, [rcx + 12]
    mov [rax + WSY_c2], edx
    jmp 2b
6:  mov rax, [rip + ps_ptr]
    cmp rax, [rip + ps_end]
    jne 7f
    call fill
    mov rax, [rip + ws_syms + VEC_len]
    sub rax, [rsp + 16]
    EPILOGUE
7:  mov rax, [rsp + 16]         # broken: what it added goes
    mov [rip + ws_syms + VEC_len], rax
    mov rax, [rsp + 24]
    mov [rip + ws_bytes + SB_len], rax
8:  mov rax, -1
    EPILOGUE

# str_in(ptr, len) -> rax the offset of a one-line copy in ws_bytes (line breaks as spaces)
str_in:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, [rip + ws_bytes + SB_len]
    xor r14d, r14d
1:  cmp r14, r12
    jae 2f
    movzx esi, byte ptr [rbx + r14]
    cmp esi, ' '
    jae 11f
    mov esi, ' '
11: lea rdi, [rip + ws_bytes]
    call sb_push_byte
    inc r14
    jmp 1b
2:  lea rdi, [rip + ws_bytes]
    xor esi, esi
    call sb_push_byte
    mov rax, r13
    EPILOGUE

# detail_in(container ptr, len, path offset) -> rax the offset of "container  folder/file:LINE" (the
# path relative to the project when inside it; LINE from lf_tmp4)
detail_in:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, [rip + ws_bytes + SB_len]
    lea rdi, [rip + ws_tmp]
    call sb_clear
    test r12, r12
    jz 1f
    lea rdi, [rip + ws_tmp]
    mov rsi, rbx
    mov rdx, r12
    call sb_push
    lea rdi, [rip + ws_tmp]
    lea rsi, [rip + .Lgap]
    call sb_push_cstr
1:  mov r15, r13
    add r15, [rip + ws_bytes + SB_ptr]   # the path, relative when inside the project
    mov rdi, [rip + g_project]
    test rdi, rdi
    jz 2f
    call strlen
    mov rbx, rax
    mov rdi, r15
    call strlen
    mov rdi, r15
    mov rsi, rax
    mov rdx, [rip + g_project]
    mov rcx, rbx
    call str_starts
    test eax, eax
    jz 2f
    movzx eax, byte ptr [r15 + rbx]
    cmp eax, '/'
    je 11f
    cmp eax, '\\'
    jne 2f
11: lea r15, [r15 + rbx + 1]
2:  lea rdi, [rip + ws_tmp]
    mov rsi, r15
    call sb_push_cstr
    lea rdi, [rip + ws_tmp]
    mov esi, ':'
    call sb_push_byte
    lea rdi, [rip + ws_tmp]
    mov esi, [rip + lf_tmp4]
    call sb_push_u64
    mov rdi, [rip + ws_tmp + SB_ptr]
    mov rsi, [rip + ws_tmp + SB_len]
    call str_in
    EPILOGUE

# fill(): the palette's list from the symbols (its strings move as ws_bytes grows: all again)
fill:
    PROLOGUE
    cmp dword ptr [rip + ws_open], 0
    je 9f
    call palette_wsym_showing
    test eax, eax
    jz 9f
    call palette_wsym_clear
    xor ebx, ebx
1:  cmp rbx, [rip + ws_syms + VEC_len]
    jae 2f
    imul r12, rbx, WSY_SIZE
    add r12, [rip + ws_syms + VEC_ptr]
    mov r13, [r12 + WSY_name]
    add r13, [rip + ws_bytes + SB_ptr]
    mov rdi, r13
    call strlen
    mov rsi, rax
    mov rdi, r13
    mov rdx, [r12 + WSY_detail]
    add rdx, [rip + ws_bytes + SB_ptr]
    mov rcx, rbx
    call palette_wsym_add
    inc rbx
    jmp 1b
2:  call palette_wsym_ready
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# FN wsym_chosen(i): symbol i's file opens at its start
FN wsym_chosen
    PROLOGUE
    cmp rdi, [rip + ws_syms + VEC_len]
    jae 9f
    imul rbx, rdi, WSY_SIZE
    add rbx, [rip + ws_syms + VEC_ptr]
    mov dword ptr [rip + ws_open], 0
    call withdraw
    mov rdi, [rbx + WSY_path]
    add rdi, [rip + ws_bytes + SB_ptr]
    call lf_open_path
    test rax, rax
    jz 9f
    mov r12, rax
    mov rdi, r12
    mov esi, [rbx + WSY_l1]
    mov edx, [rbx + WSY_c1]
    call lf_pos_near
    mov [r12 + DOC_cur], rax
    mov [r12 + DOC_anchor], rax
    call ed_touch
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# FN wsym_ext_gone(ext): its requests are not waited for
FN wsym_ext_gone
    push rdi
    call mq_ext_gone
    pop rdi
    xor ecx, ecx
1:  cmp rcx, [rip + ws_nreqs]
    jae 9f
    mov rax, rcx
    shl rax, 4
    lea rdx, [rip + ws_reqs]
    add rax, rdx
    cmp [rax], rdi
    je 2f
    inc rcx
    jmp 1b
2:  mov rdx, [rip + ws_nreqs]
    dec rdx
    mov [rip + ws_nreqs], rdx
    shl rdx, 4
    lea r8, [rip + ws_reqs]
    mov rsi, [r8 + rdx]
    mov [rax], rsi
    mov rsi, [r8 + rdx + 8]
    mov [rax + 8], rsi
    jmp 1b
9:  ret

# ---------------- the MCP tool (edmcp.s): searchSymbols ----------------

# FN wsym_mcp(args, out, token) -> eax MCP_LATER (answered when every provider did, or after 3 s), MCP_OK
#   when no provider runs, MCP_ERROR without a query: searchSymbols {query, limit?}: the symbols of the
#   project whose names match, a line each: "NAME  KIND  PATH:LINE:COL  DETAIL" (lines and byte columns from 1, as the protocol has them)
FN wsym_mcp
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    test rbx, rbx
    jz .Lwm_query
    mov rdi, rbx
    lea rsi, [rip + .Lk_query]
    call json_get
    mov rdi, rax
    call json_str
    test rax, rax
    jz .Lwm_query
    test rdx, rdx
    jz .Lwm_query
    cmp rdx, WS_QUERY_MAX
    jbe 1f
    mov edx, WS_QUERY_MAX
1:  mov r14, rax
    mov r15, rdx
    mov qword ptr [rip + mq_max], 50
    mov rdi, rbx
    lea rsi, [rip + .Lk_limit]
    call json_get
    test rax, rax
    jz 2f
    mov rdi, rax
    call json_int
    test rax, rax
    jle 2f
    cmp rax, 500
    jbe 11f
    mov eax, 500
11: mov [rip + mq_max], rax
2:  cmp qword ptr [rip + mq_token], 0   # one query at a time: an older one answers with what came
    je 3f
    call mq_withdraw
    call mq_finish
3:  lea rdi, [rip + mq_out]
    call sb_clear
    mov qword ptr [rip + mq_count], 0
    lea rdi, [rip + mq_line]
    call sb_clear
    lea rdi, [rip + mq_line]
    lea rsi, [rip + .Lv_wsym]
    call sb_push_cstr
    lea rdi, [rip + mq_line]
    mov rsi, r15
    call sb_push_u64
    xor ebx, ebx
4:  cmp rbx, [rip + g_exts + VEC_len]
    jae 6f
    imul rax, rbx, EXT_SIZE
    add rax, [rip + g_exts + VEC_ptr]
    inc rbx
    cmp qword ptr [rip + mq_n], WS_REQS
    jae 6f
    push rax
    push rax
    mov rdi, rax
    call mq_provider
    pop rdi
    pop rdi
    test eax, eax
    jz 4b
    push rdi
    push rdi
    xor esi, esi
    mov rdx, [rip + mq_line + SB_ptr]
    mov rcx, [rip + mq_line + SB_len]
    mov r8, r14
    mov r9, r15
    call extproto_host_send_body
    pop rdi
    pop rdi
    test rax, rax
    jz 4b
    push rdi
    push rax
    mov rsi, rax
    mov edx, PK_WSYMBOLS
    mov ecx, QO_LANGFEAT
    call query_track
    pop rax
    pop rdi
    mov rcx, [rip + mq_n]
    shl rcx, 4
    lea rdx, [rip + mq_reqs]
    mov [rdx + rcx], rdi
    mov [rdx + rcx + 8], rax
    inc qword ptr [rip + mq_n]
    jmp 4b
6:  cmp qword ptr [rip + mq_n], 0
    je .Lwm_none
    mov [rip + mq_token], r13
    call time_ms
    add rax, 3000
    mov [rip + mq_due], rax
    mov eax, MCP_LATER
    EPILOGUE
.Lwm_none:
    mov rdi, r12
    lea rsi, [rip + .Lm_none]
    call sb_push_cstr
    mov eax, MCP_OK
    EPILOGUE
.Lwm_query:
    mov rdi, r12
    lea rsi, [rip + .Lm_query]
    call sb_push_cstr
    mov eax, MCP_ERROR
    EPILOGUE

# mq_provider(ext) -> eax 1 when it runs and offers workspace symbols (as ask asks it)
mq_provider:
    PROLOGUE
    mov r12, rdi
    call ext_is_visible
    test eax, eax
    jz 8f
    cmp dword ptr [r12 + EXT_status], ES_RUNNING
    jne 8f
    mov rdi, r12
    mov esi, FEAT_WORKSPACE_SYMBOLS
    call ext_feature
    test eax, eax
    jz 8f
    mov rdi, r12
    mov esi, EXT_pv_workspace_symbols
    call ext_pv
    test rax, rax
    jz 8f
    cmp byte ptr [rax], 0
    je 8f
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# mq_index(ext, id) -> rax its index among the MCP query's requests, or -1 (rdi, rsi kept)
mq_index:
    xor eax, eax
1:  cmp rax, [rip + mq_n]
    jae 8f
    mov rcx, rax
    shl rcx, 4
    lea rdx, [rip + mq_reqs]
    cmp [rdx + rcx], rdi
    jne 2f
    cmp [rdx + rcx + 8], rsi
    je 9f
2:  inc rax
    jmp 1b
8:  mov rax, -1
9:  ret

# mq_drop(i): that request's record goes (the last takes its place)
mq_drop:
    mov rcx, [rip + mq_n]
    dec rcx
    mov [rip + mq_n], rcx
    shl rcx, 4
    shl rdi, 4
    lea rdx, [rip + mq_reqs]
    mov rsi, [rdx + rcx]
    mov [rdx + rdi], rsi
    mov rsi, [rdx + rcx + 8]
    mov [rdx + rdi + 8], rsi
    ret

# mq_withdraw(): the requests still out are withdrawn
mq_withdraw:
    PROLOGUE
    xor ebx, ebx
1:  cmp rbx, [rip + mq_n]
    jae 2f
    mov rax, rbx
    shl rax, 4
    lea rcx, [rip + mq_reqs]
    mov rdi, [rcx + rax]
    mov rsi, [rcx + rax + 8]
    call query_withdraw
    inc rbx
    jmp 1b
2:  mov qword ptr [rip + mq_n], 0
    EPILOGUE

# mq_ext_gone(ext): its requests go; the last one gone answers
mq_ext_gone:
    PROLOGUE
    mov rbx, rdi
    cmp qword ptr [rip + mq_token], 0
    je 9f
1:  xor eax, eax
2:  cmp rax, [rip + mq_n]
    jae 3f
    mov rcx, rax
    shl rcx, 4
    lea rdx, [rip + mq_reqs]
    cmp [rdx + rcx], rbx
    je 21f
    inc rax
    jmp 2b
21: mov rdi, rax
    call mq_drop
    jmp 1b
3:  cmp qword ptr [rip + mq_n], 0
    jne 9f
    call mq_finish
9:  EPILOGUE

# mq_finish(): the MCP query answers with what came
mq_finish:
    PROLOGUE
    mov rbx, [rip + mq_token]
    test rbx, rbx
    jz 9f
    mov qword ptr [rip + mq_token], 0
    mov qword ptr [rip + mq_due], 0
    cmp qword ptr [rip + mq_out + SB_len], 0
    jne 1f
    lea rdi, [rip + mq_out]
    lea rsi, [rip + .Lm_nomatch]
    call sb_push_cstr
1:  mov rdi, rbx
    lea rsi, [rip + mq_out]
    xor edx, edx
    call mcp_later_done
9:  EPILOGUE

# mtake(body, len) -> rax records read, -1 broken: a part or answer of the MCP query's, as lines onto mq_out
mtake:
    PROLOGUE 64
    mov edx, 10000
    call lf_head
    test rax, rax
    js 8f
    mov r15, rax
    mov qword ptr [rsp + 56], 0
1:  test r15, r15
    jz 6f
    dec r15
    call ps_line
    test eax, eax
    jz 8f
    call lf_four
    test eax, eax
    jz 8f
    call ps_word                # KIND
    test rdx, rdx
    jz 8f
    mov [rsp], rax
    mov [rsp + 8], rdx
    call ps_num                 # PATH_LEN
    test edx, edx
    jz 8f
    test rax, rax
    jz 8f
    cmp rax, 4096
    ja 8f
    mov r12, rax
    call ps_num                 # NAME_LEN
    test edx, edx
    jz 8f
    cmp rax, 1000
    ja 8f
    mov r13, rax
    call ps_num                 # DETAIL_LEN
    test edx, edx
    jz 8f
    cmp rax, 1000
    ja 8f
    mov r14, rax
    call ps_eol
    test eax, eax
    jz 8f
    mov rdi, r12
    call lf_take
    test rax, rax
    jz 8f
    mov [rsp + 16], rax         # the path
    mov rdi, r13
    call lf_take
    mov [rsp + 24], rax         # the name
    mov rdi, r14
    call lf_take
    mov [rsp + 32], rax         # the detail
    inc qword ptr [rsp + 56]
    mov rax, [rip + mq_count]
    cmp rax, [rip + mq_max]
    jae 1b
    inc qword ptr [rip + mq_count]
    lea rdi, [rip + mq_out]     # NAME  KIND  PATH:LINE:COL  DETAIL
    mov rsi, [rsp + 24]
    mov rdx, r13
    call sb_push
    lea rdi, [rip + mq_out]
    lea rsi, [rip + .Lgap]
    call sb_push_cstr
    lea rdi, [rip + mq_out]
    mov rsi, [rsp]
    mov rdx, [rsp + 8]
    call sb_push
    lea rdi, [rip + mq_out]
    lea rsi, [rip + .Lgap]
    call sb_push_cstr
    lea rdi, [rip + mq_out]
    mov rsi, [rsp + 16]
    mov rdx, r12
    call sb_push
    lea rdi, [rip + mq_out]
    mov esi, ':'
    call sb_push_byte
    lea rcx, [rip + lf_tmp4]
    mov esi, [rcx]
    lea rdi, [rip + mq_out]
    call sb_push_u64
    lea rdi, [rip + mq_out]
    mov esi, ':'
    call sb_push_byte
    lea rcx, [rip + lf_tmp4]
    mov esi, [rcx + 4]
    lea rdi, [rip + mq_out]
    call sb_push_u64
    test r14, r14
    jz 2f
    lea rdi, [rip + mq_out]
    lea rsi, [rip + .Lgap]
    call sb_push_cstr
    lea rdi, [rip + mq_out]
    mov rsi, [rsp + 32]
    mov rdx, r14
    call sb_push
2:  lea rdi, [rip + mq_out]
    mov esi, 10
    call sb_push_byte
    jmp 1b
6:  mov rax, [rsp + 56]
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

.section .rodata
.Lk_query: .asciz "query"
.Lk_limit: .asciz "limit"
.Lm_none: .asciz "No running language extension offers symbol search for this project."
.Lm_query: .asciz "query must be a string that is not empty."
.Lm_nomatch: .asciz "No symbols match."
.Llabel: .asciz "Go to Symbol in Project"
.Lv_wsym: .asciz "workspace-symbols 500 "
.Lgap: .asciz "  "
