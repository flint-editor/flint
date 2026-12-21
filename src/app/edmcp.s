# The editor's MCP server for ACP agents: the tools of flint's editor (its diagnostics, its open files, the
# selection, and the language providers' navigation: edmcp_tools below) offered to every ACP
# conversation as an http MCP server in session/new's mcpServers (agent_acp.s: when the agent takes http
# servers), named "flint".
#
# MCP's streamable HTTP transport, the plain part of it: an HTTP/1.1 server on 127.0.0.1 only, on a random
# port, started the first time a conversation asks for its address. A client POSTs one JSON-RPC message; the
# answer is the response as application/json (200), or 202 for a notification or a response; a tool that
# answers later (MCP_LATER) keeps its connection open until it does. No event stream (GET: 405), no
# sessions; every request needs "Authorization: Bearer TOKEN" (16 random bytes as hex, made at start; 401
# without). Each connection carries one request and closes after its answer (Connection: close). At most
# HC_MAX connections; past that a new one is closed at once. A request's head is at most 64 KiB and its body
# 16 MiB (413 above).
#
#   edmcp_url(sb) -> eax 1 with "http://127.0.0.1:PORT/mcp" onto sb (listening from now on), 0 when it cannot
#   edmcp_auth(sb)                    "Bearer TOKEN" onto sb (after edmcp_url)
#   edmcp_tick(), edmcp_timeout()     app.s's loop: closed connections are freed
#   edmcp_later_done(token, sb, flags)   mcpsrv.s: a tool's late answer to its connection
#   edmcp_dump(sb)                    print-edmcp: "port=N requests=N calls=N"
#   edmcp_ctl                         control.s: edmcp-call NAME [ARGS], print-edmcp-last, print-edmcp
.include "flint.inc"

.equ HC_MAX, 16
.equ HEAD_MAX, 65536
.equ BODY_MAX, 16777216
.equ HCS_FREE, 0
.equ HCS_READ, 1                # reading the request
.equ HCS_LATER, 2               # a tool answers later
.equ HCS_WRITE, 3               # writing the answer
.equ HCS_DEAD, 4                # closed in edmcp_tick

STRUCT
F HC_fd, 4
F HC_state, 4
F HC_gen, 8
F HC_in, SB_SIZE
F HC_out, SB_SIZE
F HC_woff, 8
F HC_id, SB_SIZE        # a later answer's request id, as JSON text
F HC_events, 4
F HC_pad, 4
ENDSTRUCT HC_SIZE

.data
.p2align 2
lfd: .long -1

.bss
.p2align 3
lport: .long 0
tried: .long 0                  # a start failed: not again
gen_next: .quad 0
n_req: .quad 0
n_calls: .quad 0
conns: .zero HC_SIZE * HC_MAX
token: .zero 40                 # 32 hex digits, NUL
rnd: .zero 16
resp: .zero SB_SIZE             # an answer's body
hdr: .zero SB_SIZE

.text

# ---------------- listening ----------------

# start() -> eax 1 listening
start:
    PROLOGUE
    cmp dword ptr [rip + lfd], 0
    jge 7f
    cmp dword ptr [rip + tried], 0
    jne 8f
    mov dword ptr [rip + tried], 1
    lea rdi, [rip + rnd]        # the token
    mov esi, 16
    call wasi_os_random
    test rax, rax
    js 8f
    lea rbx, [rip + rnd]
    lea r12, [rip + token]
    lea r13, [rip + .Lhex]
    xor ecx, ecx
1:  movzx eax, byte ptr [rbx + rcx]
    mov edx, eax
    shr eax, 4
    and edx, 15
    movzx eax, byte ptr [r13 + rax]
    mov [r12 + rcx*2], al
    movzx edx, byte ptr [r13 + rdx]
    mov [r12 + rcx*2 + 1], dl
    inc ecx
    cmp ecx, 16
    jb 1b
    mov byte ptr [r12 + 32], 0
    mov r14d, 32                # a random port from 20000 to 60000, 32 tries
2:  lea rdi, [rip + rnd]
    mov esi, 2
    call wasi_os_random
    test rax, rax
    js 8f
    movzx eax, word ptr [rip + rnd]
    xor edx, edx
    mov ecx, 40000
    div ecx
    lea edi, [rdx + 20000]
    call listen_on
    test eax, eax
    jnz 3f
    dec r14d
    jnz 2b
    jmp 8f
3:  mov [rip + lport], eax
    mov edi, [rip + lfd]
    mov esi, POLLIN
    lea rdx, [rip + on_accept]
    xor ecx, ecx
    call watch_try_add
    test eax, eax
    jz 6f
7:  mov eax, 1
    EPILOGUE
6:  mov edi, [rip + lfd]
    SYS SYS_close
    mov dword ptr [rip + lfd], -1
    mov dword ptr [rip + lport], 0
8:  xor eax, eax
    EPILOGUE

# listen_on(port) -> eax the port when 127.0.0.1:port is bound and listened on (lfd), else 0
listen_on:
    PROLOGUE 16
    mov r12d, edi
    mov edi, AF_INET
    mov esi, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK
    xor edx, edx
    SYS SYS_socket
    test rax, rax
    js 8f
    mov ebx, eax
    mov qword ptr [rsp], 0
    mov qword ptr [rsp + 8], 0
    mov word ptr [rsp], AF_INET
    mov eax, r12d               # the port in network order
    shr eax, 8
    mov ecx, r12d
    shl ecx, 8
    or eax, ecx
    mov [rsp + 2], ax
    mov dword ptr [rsp + 4], 0x0100007f     # 127.0.0.1
    mov edi, ebx
    lea rsi, [rsp]
    mov edx, 16
    SYS SYS_bind
    test rax, rax
    js 7f
    mov edi, ebx
    mov esi, 16
    SYS SYS_listen
    test rax, rax
    js 7f
    mov [rip + lfd], ebx
    mov eax, r12d
    EPILOGUE
7:  mov edi, ebx
    SYS SYS_close
8:  xor eax, eax
    EPILOGUE

# FN edmcp_url(sb) -> eax 1 with its address onto sb
FN edmcp_url
    PROLOGUE
    mov rbx, rdi
    call start
    test eax, eax
    jz 9f
    mov rdi, rbx
    lea rsi, [rip + .Lurl1]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + lport]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lurl2]
    call sb_push_cstr
    mov eax, 1
9:  EPILOGUE

# FN edmcp_auth(sb): "Bearer TOKEN"
FN edmcp_auth
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + .Lbearer]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + token]
    call sb_push_cstr
    EPILOGUE

# ---------------- connections ----------------

# on_accept(fd, revents, ctx): each connection waiting gets a free entry (none: closed at once)
on_accept:
    PROLOGUE
1:  mov edi, [rip + lfd]
    test edi, edi
    js 9f
    xor esi, esi
    xor edx, edx
    mov r10d, SOCK_CLOEXEC | SOCK_NONBLOCK
    SYS SYS_accept4
    cmp rax, -EINTR
    je 1b
    test rax, rax
    js 9f
    mov r12d, eax
    lea rbx, [rip + conns]
    xor ecx, ecx
2:  cmp dword ptr [rbx + HC_state], HCS_FREE
    je 3f
    add rbx, HC_SIZE
    inc ecx
    cmp ecx, HC_MAX
    jb 2b
    mov edi, r12d
    SYS SYS_close
    jmp 1b
3:  mov [rbx + HC_fd], r12d
    mov dword ptr [rbx + HC_state], HCS_READ
    inc qword ptr [rip + gen_next]
    mov rax, [rip + gen_next]
    mov [rbx + HC_gen], rax
    xor eax, eax
    mov [rbx + HC_in + SB_len], rax
    mov [rbx + HC_out + SB_len], rax
    mov [rbx + HC_id + SB_len], rax
    mov [rbx + HC_woff], rax
    mov dword ptr [rbx + HC_events], POLLIN
    mov edi, r12d
    mov esi, POLLIN
    lea rdx, [rip + on_conn]
    mov rcx, rbx
    call watch_try_add
    test eax, eax
    jnz 1b
    mov edi, r12d
    SYS SYS_close
    mov dword ptr [rbx + HC_state], HCS_FREE
    jmp 1b
9:  EPILOGUE

# on_conn(fd, revents, HC*)
on_conn:
    PROLOGUE
    mov rbx, rdx
    mov eax, [rbx + HC_state]
    cmp eax, HCS_WRITE
    je 5f
    cmp eax, HCS_READ
    jne 6f                      # waiting for a tool: a close shows as a read of nothing
1:  lea rdi, [rbx + HC_in]
    mov esi, 65536
    call sb_reserve
    mov rsi, rax
    mov edi, [rbx + HC_fd]
    mov edx, 65536
    SYS SYS_read
    cmp rax, -EINTR
    je 1b
    cmp rax, -EAGAIN
    je 2f
    test rax, rax
    jle 8f
    add [rbx + HC_in + SB_len], rax
    cmp qword ptr [rbx + HC_in + SB_len], HEAD_MAX + BODY_MAX
    ja 8f
    jmp 1b
2:  mov rdi, rbx
    call request
    EPILOGUE
5:  mov rdi, rbx
    call flush
    EPILOGUE
6:  lea rdi, [rbx + HC_in]      # (HCS_LATER) waiting: a read of nothing is its peer gone
    mov esi, 4096
    call sb_reserve
    mov rsi, rax
    mov edi, [rbx + HC_fd]
    mov edx, 4096
    SYS SYS_read
    cmp rax, -EAGAIN
    je 9f
    cmp rax, -EINTR
    je 9f
    test rax, rax
    jg 9f
8:  mov dword ptr [rbx + HC_state], HCS_DEAD
9:  EPILOGUE

# hdr_val(HC*, name cstr) -> rax the value of that header (case ignored), rdx its length; rax 0 without
#   (the head is head_len bytes of HC_in)
hdr_val:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rsi
    call strlen
    mov r13, rax                # the name's length
    mov r14, [rbx + HC_in + SB_ptr]
    mov r15, [rip + head_len]
    lea r15, [r14 + r15]        # the head's end
1:  mov rdi, r14                # the next line
    mov rsi, r15
    sub rsi, r14
    lea rdx, [rip + .Lcrlf]
    mov ecx, 2
    call str_find
    test rax, rax
    js 8f
    lea r14, [r14 + rax + 2]    # its start
    mov rax, r15
    sub rax, r14
    lea rcx, [r13 + 1]
    cmp rax, rcx
    jb 8f
    mov rdi, r14
    mov rsi, r13
    mov rdx, r12
    mov rcx, r13
    call str_ifind
    test rax, rax
    jnz 1b                      # not at its start
    cmp byte ptr [r14 + r13], ':'
    jne 1b
    lea rax, [r14 + r13 + 1]
2:  cmp byte ptr [rax], ' '
    jne 3f
    inc rax
    jmp 2b
3:  mov [rsp], rax
    mov rdi, rax
    mov rsi, r15
    sub rsi, rax
    lea rdx, [rip + .Lcrlf]
    mov ecx, 2
    call str_find
    test rax, rax
    jns 4f
    mov rax, r15
    sub rax, [rsp]
4:  mov rdx, rax
    mov rax, [rsp]
    EPILOGUE
8:  xor eax, eax
    xor edx, edx
    EPILOGUE

# request(HC*): a whole request is in: it is answered (or waits for a tool); half of one waits for more
request:
    PROLOGUE 16
    mov rbx, rdi
    mov rdi, [rbx + HC_in + SB_ptr]
    mov rsi, [rbx + HC_in + SB_len]
    lea rdx, [rip + .Lcrlf2]
    mov ecx, 4
    call str_find
    test rax, rax
    jns 1f
    cmp qword ptr [rbx + HC_in + SB_len], HEAD_MAX
    ja .Lr_413
    EPILOGUE
1:  mov [rip + head_len], rax
    lea r12, [rax + 4]          # where the body starts
    xor r13d, r13d              # its length
    mov rdi, rbx
    lea rsi, [rip + .Lh_len]
    call hdr_val
    test rax, rax
    jz 2f
    mov rdi, rax
    mov rsi, rdx
    call parse_u64
    mov r13, rax
    cmp r13, BODY_MAX
    ja .Lr_413
2:  lea rax, [r12 + r13]
    cmp [rbx + HC_in + SB_len], rax
    jb 9f                       # more to come
    inc qword ptr [rip + n_req]
    mov rdi, rbx                # the token
    lea rsi, [rip + .Lh_auth]
    call hdr_val
    test rax, rax
    jz .Lr_401
    mov r14, rax
    mov r15, rdx
    lea rdi, [rip + .Lbearer]
    call strlen
    lea rcx, [rax + 32]
    cmp r15, rcx
    jne .Lr_401
    lea r14, [r14 + rax]        # the token's place: compared whole, not stopping at a difference
    lea rsi, [rip + token]
    xor eax, eax
    xor ecx, ecx
3:  movzx edx, byte ptr [r14 + rcx]
    xor dl, [rsi + rcx]
    or eax, edx
    inc ecx
    cmp ecx, 32
    jb 3b
    test eax, eax
    jnz .Lr_401
    mov rax, [rbx + HC_in + SB_ptr]  # POST only
    cmp dword ptr [rax], 0x54534f50     # "POST"
    jne .Lr_405
    mov rdi, [rbx + HC_in + SB_ptr]
    add rdi, r12
    mov rsi, r13
    mov edx, 200000
    mov ecx, 64
    call json_parse_lim
    test rax, rax
    jz .Lr_400
    mov r14, rax
    mov rdi, rax
    call json_type
    cmp eax, JT_OBJ
    jne .Lr_400                 # (a batch: not taken)
    mov rax, MCPT_HTTP          # its token: the transport, the connection's generation and slot
    shl rax, 56
    mov rcx, [rbx + HC_gen]
    shl rcx, 8
    shl rcx, 8                  # (bits 8 to 55: the generation; 0 to 7: the slot)
    shr rcx, 8
    or rax, rcx
    mov rcx, rbx
    lea rdx, [rip + conns]
    sub rcx, rdx
    mov [rsp], rax
    mov rax, rcx
    xor edx, edx
    mov ecx, HC_SIZE
    div rcx
    or [rsp], rax
    lea rdi, [rip + resp]
    call sb_clear
    lea rdi, [rip + edmcp_ms]
    mov rsi, r14
    lea rdx, [rip + resp]
    mov rcx, [rsp]
    call mcp_handle
    cmp eax, 1
    je 5f
    cmp eax, 2
    je 6f
    mov rdi, rbx                # a notification or a response: nothing to say
    mov esi, 202
    xor edx, edx
    xor ecx, ecx
    call reply
    EPILOGUE
5:  mov rdi, rbx
    mov esi, 200
    mov rdx, [rip + resp + SB_ptr]
    mov rcx, [rip + resp + SB_len]
    call reply
    EPILOGUE
6:  inc qword ptr [rip + n_calls]
    lea rdi, [rbx + HC_id]      # a tool answers later: its id kept
    call sb_clear
    lea rdi, [rbx + HC_id]
    mov rsi, [rip + resp + SB_ptr]
    mov rdx, [rip + resp + SB_len]
    call sb_push
    mov dword ptr [rbx + HC_state], HCS_LATER
9:  EPILOGUE
.Lr_413:
    mov esi, 413
    jmp .Lr_err
.Lr_401:
    mov esi, 401
    jmp .Lr_err
.Lr_405:
    mov esi, 405
    jmp .Lr_err
.Lr_400:
    mov esi, 400
.Lr_err:
    mov rdi, rbx
    xor edx, edx
    xor ecx, ecx
    call reply
    EPILOGUE

# reply(HC*, status, body ptr, len): the answer, then the connection closes
reply:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13, rdx
    mov r14, rcx
    lea rdi, [rbx + HC_out]
    call sb_clear
    lea rdi, [rbx + HC_out]
    lea rsi, [rip + .Lhttp]
    call sb_push_cstr
    lea rdi, [rbx + HC_out]
    mov esi, r12d
    call sb_push_u64
    lea rsi, [rip + .Ls_ok]
    cmp r12d, 200
    je 1f
    lea rsi, [rip + .Ls_accepted]
    cmp r12d, 202
    je 1f
    lea rsi, [rip + .Ls_unauth]
    cmp r12d, 401
    je 1f
    lea rsi, [rip + .Ls_method]
    cmp r12d, 405
    je 1f
    lea rsi, [rip + .Ls_large]
    cmp r12d, 413
    je 1f
    lea rsi, [rip + .Ls_bad]
1:  lea rdi, [rbx + HC_out]
    call sb_push_cstr
    test r14, r14
    jz 2f
    lea rdi, [rbx + HC_out]
    lea rsi, [rip + .Lh_json]
    call sb_push_cstr
2:  lea rdi, [rbx + HC_out]
    lea rsi, [rip + .Lh_clen]
    call sb_push_cstr
    lea rdi, [rbx + HC_out]
    mov rsi, r14
    call sb_push_u64
    lea rdi, [rbx + HC_out]
    lea rsi, [rip + .Lh_close]
    call sb_push_cstr
    test r14, r14
    jz 3f
    lea rdi, [rbx + HC_out]
    mov rsi, r13
    mov rdx, r14
    call sb_push
3:  mov qword ptr [rbx + HC_woff], 0
    mov dword ptr [rbx + HC_state], HCS_WRITE
    mov rdi, rbx
    call flush
    EPILOGUE

# flush(HC*): as much of the answer as the socket takes; all of it: closed (edmcp_tick)
flush:
    PROLOGUE
    mov rbx, rdi
1:  mov rsi, [rbx + HC_out + SB_ptr]
    add rsi, [rbx + HC_woff]
    mov rdx, [rbx + HC_out + SB_len]
    sub rdx, [rbx + HC_woff]
    jz 5f
    mov edi, [rbx + HC_fd]
    SYS SYS_write
    cmp rax, -EINTR
    je 1b
    cmp rax, -EAGAIN
    je 4f
    test rax, rax
    js 8f
    add [rbx + HC_woff], rax
    jmp 1b
4:  cmp dword ptr [rbx + HC_events], POLLOUT
    je 9f
    mov dword ptr [rbx + HC_events], POLLOUT
    mov edi, [rbx + HC_fd]
    mov esi, POLLOUT
    call watch_set_events
    jmp 9f
5:
8:  mov dword ptr [rbx + HC_state], HCS_DEAD
9:  EPILOGUE

# FN edmcp_tick(): connections done are closed
FN edmcp_tick
    PROLOGUE
    lea rbx, [rip + conns]
    xor r12d, r12d
1:  cmp dword ptr [rbx + HC_state], HCS_DEAD
    jne 2f
    mov edi, [rbx + HC_fd]
    call watch_remove
    mov edi, [rbx + HC_fd]
    SYS SYS_close
    mov dword ptr [rbx + HC_fd], -1
    mov dword ptr [rbx + HC_state], HCS_FREE
    cmp qword ptr [rbx + HC_in + SB_cap], 1048576   # a big request's memory goes
    jbe 2f
    lea rdi, [rbx + HC_in]
    call sb_free
2:  add rbx, HC_SIZE
    inc r12d
    cmp r12d, HC_MAX
    jb 1b
    EPILOGUE

# FN edmcp_timeout() -> eax 0 while a connection waits to be closed, else -1
FN edmcp_timeout
    lea rcx, [rip + conns]
    xor edx, edx
1:  cmp dword ptr [rcx + HC_state], HCS_DEAD
    je 2f
    add rcx, HC_SIZE
    inc edx
    cmp edx, HC_MAX
    jb 1b
    mov eax, -1
    ret
2:  xor eax, eax
    ret

# FN edmcp_later_done(token, sb text, flags): the late answer to its connection, when it still waits
FN edmcp_later_done
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    movzx eax, r12b             # the slot
    cmp eax, HC_MAX
    jae 9f
    imul eax, eax, HC_SIZE
    lea rbx, [rip + conns]
    add rbx, rax
    cmp dword ptr [rbx + HC_state], HCS_LATER
    jne 9f
    mov rax, r12                # its generation
    shl rax, 8
    shr rax, 16
    mov rcx, [rbx + HC_gen]
    shl rcx, 16
    shr rcx, 16
    cmp rax, rcx
    jne 9f
    lea rdi, [rip + resp]
    mov rsi, [rbx + HC_id + SB_ptr]
    mov rdx, [rbx + HC_id + SB_len]
    mov rcx, r13
    mov r8d, r14d
    call mcp_result
    mov rdi, rbx
    mov esi, 200
    mov rdx, [rip + resp + SB_ptr]
    mov rcx, [rip + resp + SB_len]
    call reply
9:  EPILOGUE

# FN edmcp_dump(sb): print-edmcp
FN edmcp_dump
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + .Ld_port]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + lport]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_req]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + n_req]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_calls]
    call sb_push_cstr
    mov rdi, rbx
    call mcp_calls
    mov rsi, rax
    mov rdi, rbx
    call sb_push_u64
    mov rdi, rbx
    mov rdi, rbx
    call hdoc_dump
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    EPILOGUE

# ---------------- the tools ----------------

# t_selection(args, out, token): getCurrentSelection: {text, filePath, fileUrl, selection: {start, end,
#   isEmpty}} of the file shown, or a sentence when none is
t_selection:
    PROLOGUE
    mov rbx, rsi
    mov rdi, rbx
    call edtool_selection
    test eax, eax
    jnz 9f
    mov rdi, rbx
    lea rsi, [rip + .Lm_nofile]
    call sb_push_cstr
9:  xor eax, eax
    EPILOGUE

.section .rodata
.p2align 3
.globl edmcp_ms
edmcp_ms: .quad .Ls_name, flint_version, tools, 9
tools:
    .quad .Lt_diag, .Ld_diag, .Ls_diag
    .long MTF_READONLY, 0
    .quad .Lti_diag, edtool_get_diagnostics
    .quad .Lt_sel, .Ld_sel, .Ls_none
    .long MTF_READONLY, 0
    .quad .Lti_sel, t_selection
    .quad .Lt_syms, .Ld_syms, .Ls_syms
    .long MTF_READONLY, 0
    .quad .Lti_syms, wsym_mcp
    .quad .Lt_def, .Ld_def, .Ls_pos
    .long MTF_READONLY, 0
    .quad .Lti_def, t_def
    .quad .Lt_typedef, .Ld_typedef, .Ls_pos
    .long MTF_READONLY, 0
    .quad .Lti_typedef, t_typedef
    .quad .Lt_impl, .Ld_impl, .Ls_pos
    .long MTF_READONLY, 0
    .quad .Lti_impl, t_impl
    .quad .Lt_refs, .Ld_refs, .Ls_pos
    .long MTF_READONLY, 0
    .quad .Lti_refs, t_refs
    .quad .Lt_hover, .Ld_hover, .Ls_pos
    .long MTF_READONLY, 0
    .quad .Lti_hover, t_hover
    .quad .Lt_dsyms, .Ld_dsyms, .Ls_file
    .long MTF_READONLY, 0
    .quad .Lti_dsyms, t_symbols
.Ls_name: .asciz "flint"
.Lt_diag: .asciz "getDiagnostics"
.Lti_diag: .asciz "Get diagnostics"
.Ld_diag: .asciz "The problems flint's language servers report (errors, warnings), for one file or every file of the project. Positions count from 0."
.Ls_diag: .asciz "{\"type\":\"object\",\"properties\":{\"uri\":{\"type\":\"string\",\"description\":\"A file (an absolute path or a file:// URI); every file when left out\"},\"minSeverity\":{\"type\":\"string\",\"enum\":[\"error\",\"warning\",\"info\",\"hint\"]}}}"
.Ls_none: .asciz "{\"type\":\"object\",\"properties\":{}}"
.Lt_sel: .asciz "getCurrentSelection"
.Lti_sel: .asciz "Get current selection"
.Ld_sel: .asciz "The file shown in flint's editor and the selected text in it, with its range (lines and characters from 0)."
.Lt_syms: .asciz "searchSymbols"
.Lti_syms: .asciz "Search symbols"
.Ld_syms: .asciz "Finds classes, functions, methods, variables and other symbols across the project by name, through flint's language servers: where each is defined (path, line and column from 1). Faster and more exact than text search for finding a definition."
.Ls_syms: .asciz "{\"type\":\"object\",\"properties\":{\"query\":{\"type\":\"string\",\"description\":\"A symbol name or part of one\"},\"limit\":{\"type\":\"integer\",\"description\":\"Most results (default 50, at most 500)\"}},\"required\":[\"query\"]}"
.Lt_def: .asciz "goToDefinition"
.Lti_def: .asciz "Go to definition"
.Ld_def: .asciz "Where the symbol at a place in a file is defined, from flint's language servers: PATH:LINE:COL and the line's text, one per line."
.Lt_typedef: .asciz "goToTypeDefinition"
.Lti_typedef: .asciz "Go to type definition"
.Ld_typedef: .asciz "Where the type of the symbol at a place in a file is defined, from flint's language servers."
.Lt_impl: .asciz "findImplementations"
.Lti_impl: .asciz "Find implementations"
.Ld_impl: .asciz "The implementations of the interface, trait, abstract method or type at a place in a file, from flint's language servers."
.Lt_refs: .asciz "findReferences"
.Lti_refs: .asciz "Find references"
.Ld_refs: .asciz "Every place the symbol at a place in a file is used, across the project, from flint's language servers: PATH:LINE:COL and the line's text, one per line. More exact than text search: it knows which name is which."
.Lt_hover: .asciz "hover"
.Lti_hover: .asciz "Hover"
.Ld_hover: .asciz "What flint's language servers say about the symbol at a place in a file: its type or signature and its documentation."
.Lt_dsyms: .asciz "documentSymbols"
.Lti_dsyms: .asciz "Document symbols"
.Ld_dsyms: .asciz "The outline of a file from flint's language servers: its classes, functions, methods and fields, nested, with where each starts (LINE:COL)."
.Ls_pos: .asciz "{\"type\":\"object\",\"properties\":{\"filePath\":{\"type\":\"string\",\"description\":\"Absolute path\"},\"line\":{\"type\":\"integer\",\"description\":\"Line, from 1\"},\"character\":{\"type\":\"integer\",\"description\":\"Column in characters, from 1: on the symbol\"}},\"required\":[\"filePath\",\"line\",\"character\"]}"
.Ls_file: .asciz "{\"type\":\"object\",\"properties\":{\"filePath\":{\"type\":\"string\",\"description\":\"Absolute path\"}},\"required\":[\"filePath\"]}"
.Lk_path: .asciz "filePath"
.Lm_nofile: .asciz "No file is open in the editor."
.text

# ---------------- control (control.s): a tool called in-process ----------------

# c_call(out, rest, len): edmcp-call NAME [ARGS JSON]: the tool's answer (a tools/call response) is kept for
#   print-edmcp-last, at once or when a late tool answers
c_call:
    PROLOGUE
    mov rbx, rsi
    mov r12, rdx
    lea rdi, [rip + ctl_msg]
    call sb_clear
    lea rdi, [rip + ctl_msg]
    lea rsi, [rip + .Lc_pre]
    call sb_push_cstr
    xor r13d, r13d              # the name's end
1:  cmp r13, r12
    jae 2f
    cmp byte ptr [rbx + r13], ' '
    je 2f
    inc r13
    jmp 1b
2:  lea rdi, [rip + ctl_msg]
    mov rsi, rbx
    mov rdx, r13
    call sb_push
    lea rdi, [rip + ctl_msg]
    lea rsi, [rip + .Lc_mid]
    call sb_push_cstr
    lea rsi, [rbx + r13]
    mov rdx, r12
    sub rdx, r13
3:  test rdx, rdx
    jz 4f
    cmp byte ptr [rsi], ' '
    jne 5f
    inc rsi
    dec rdx
    jmp 3b
4:  lea rsi, [rip + .Lc_empty]
    mov edx, 2
5:  lea rdi, [rip + ctl_msg]
    call sb_push
    lea rdi, [rip + ctl_msg]
    lea rsi, [rip + .Lc_post]
    call sb_push_cstr
    lea rdi, [rip + ctl_last]
    call sb_clear
    lea rdi, [rip + ctl_last]
    lea rsi, [rip + .Lc_pending]
    call sb_push_cstr
    mov rdi, [rip + ctl_msg + SB_ptr]
    mov rsi, [rip + ctl_msg + SB_len]
    call json_parse
    test rax, rax
    jz 8f
    mov r14, rax
    lea rdi, [rip + resp]
    call sb_clear
    lea rdi, [rip + edmcp_ms]
    mov rsi, r14
    lea rdx, [rip + resp]
    mov rcx, MCPT_CTL
    shl rcx, 56
    call mcp_handle
    cmp eax, 1
    jne 6f
    lea rdi, [rip + ctl_last]
    call sb_clear
    lea rdi, [rip + ctl_last]
    mov rsi, [rip + resp + SB_ptr]
    mov rdx, [rip + resp + SB_len]
    call sb_push
    jmp 7f
6:  lea rdi, [rip + ctl_id]     # later: its id kept
    call sb_clear
    lea rdi, [rip + ctl_id]
    mov rsi, [rip + resp + SB_ptr]
    mov rdx, [rip + resp + SB_len]
    call sb_push
7:  xor eax, eax
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# FN edmcp_ctl_done(token, sb, flags): a late answer of edmcp-call's
FN edmcp_ctl_done
    PROLOGUE
    mov r12, rsi
    mov r13d, edx
    lea rdi, [rip + ctl_last]
    call sb_clear
    lea rdi, [rip + ctl_last]
    mov rsi, [rip + ctl_id + SB_ptr]
    mov rdx, [rip + ctl_id + SB_len]
    mov rcx, r12
    mov r8d, r13d
    call mcp_result
    EPILOGUE

# c_last(out, rest, len): print-edmcp-last
c_last:
    PROLOGUE
    mov rbx, rdi
    mov rsi, [rip + ctl_last + SB_ptr]
    mov rdx, [rip + ctl_last + SB_len]
    call sb_push
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    xor eax, eax
    EPILOGUE

# c_dump(out, rest, len): print-edmcp
c_dump:
    PROLOGUE
    call edmcp_dump
    xor eax, eax
    EPILOGUE

.section .rodata
.p2align 3
.globl edmcp_ctl
edmcp_ctl:
    .quad .Lc_call, c_call
    .quad .Lc_last, c_last
    .quad .Lc_dump, c_dump
    .quad 0, 0
.Lc_call: .asciz "edmcp-call"
.Lc_last: .asciz "print-edmcp-last"
.Lc_dump: .asciz "print-edmcp"
.Lc_pre: .asciz "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"tools/call\",\"params\":{\"name\":\""
.Lc_mid: .asciz "\",\"arguments\":"
.Lc_post: .asciz "}}"
.Lc_empty: .asciz "{}"
.Lc_pending: .asciz "pending"
.text

.bss
.p2align 3
ctl_msg: .zero SB_SIZE
ctl_last: .zero SB_SIZE
ctl_id: .zero SB_SIZE
head_len: .quad 0               # request: the head's length (without its blank line)

.section .rodata
.Lhex: .ascii "0123456789abcdef"
.Lurl1: .asciz "http://127.0.0.1:"
.Lurl2: .asciz "/mcp"
.Lbearer: .asciz "Bearer "
.Lcrlf: .asciz "\r\n"
.Lcrlf2: .asciz "\r\n\r\n"
.Lh_len: .asciz "content-length"
.Lh_auth: .asciz "authorization"
.Lhttp: .asciz "HTTP/1.1 "
.Ls_ok: .asciz " OK\r\n"
.Ls_accepted: .asciz " Accepted\r\n"
.Ls_unauth: .asciz " Unauthorized\r\n"
.Ls_method: .asciz " Method Not Allowed\r\nAllow: POST\r\n"
.Ls_large: .asciz " Payload Too Large\r\n"
.Ls_bad: .asciz " Bad Request\r\n"
.Lh_json: .asciz "Content-Type: application/json\r\n"
.Lh_clen: .asciz "Content-Length: "
.Lh_close: .asciz "\r\nConnection: close\r\n\r\n"
.Ld_port: .asciz "port="
.Ld_req: .asciz " requests="
.Ld_calls: .asciz " calls="
