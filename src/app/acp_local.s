# flint's own agent for a model behind an OpenAI-compatible API: the chat completions endpoint that Ollama,
# LM Studio, llama.cpp's server and vLLM serve. The config names it: [agents] local_url (the API's base, such
# as http://localhost:11434/v1), local_model, and local_key when the server wants one. While both of the first
# two are set the agents hold one more, "local" (acp_store.s local_sync; its command is ":local"), and the
# picker offers it with the others.
#
# It is an ACP agent inside flint, not a program: its connection has no child (agent_conn.s conn_open_local,
# CNF_LOCAL), and every message the ACP driver writes to it (agent_acp.s) comes here (acplocal_write) and is
# answered as an agent would answer, through the connection's on_line at the next tick. So a thread with a
# local model is an ACP thread in every way: its rows, transcript, list, queue, Retry and Stop are the
# driver's, and nothing of the panel knows the difference.
#
# A prompt is one request: POST BASE/chat/completions {model, stream: true, messages}, sent by curl (as flint's
# other requests are: it is on every system flint runs on, and speaks https where the server is not local).
# The messages are a short system message, the thread's earlier prompts and replies as its rows have them (the
# agent keeps nothing itself, so a thread goes on after a restart), and the prompt with its context blocks as
# text. The request's body and curl's arguments (the URL, the key) are files only the user can read, in the
# project's state folder, removed when the request ends: the key is never on a command line. The answer's
# events ("data: {choices: [{delta}]}") become agent_message_chunk updates, a delta's reasoning_content (or
# reasoning) agent_thought_chunk; a server that answers without streaming is read whole. session/cancel ends
# curl; the turn answers cancelled. A failure (no server, an HTTP error with the server's words) answers the
# prompt with an error, which the thread shows with Retry.
#
#   acplocal_open(CN*) -> eax 1         conn_open_local: a record for the connection (0: LC_MAX are in use)
#   acplocal_write(CN*, ptr, len) -> 1  conn_write: a message of the driver's
#   acplocal_stop(CN*)                  conn_end_input, conn_stop: on_close at the next tick
#   acplocal_gone(CN*)                  conn_close, conn_break: the record goes, a request ends
#   acplocal_tick(), acplocal_timeout() -> eax ms or -1
.include "flint.inc"

.equ LC_MAX, 8
.equ LCF_STOP, 1                # the driver ended the connection: on_close at the tick
.equ LCF_TURN, 2                # a prompt waits for its answer (LC_id)
.equ LCF_GOT, 4                 # its answer brought text
.equ ERR_KEEP, 4096             # of an answer that is no event stream, kept for the error
.equ HIST_MAX, 400              # earlier rows sent at most (the newest)

STRUCT
F LC_cn, 8              # the driver's connection, 0: the record is free
F LC_id, 8              # the prompt request's id
F LC_flags, 4
F LC_http, 4            # the answer's status, 0 unknown
F LC_outq, SB_SIZE      # messages for the driver, a line each
F LC_inq, SB_SIZE       # the driver's messages, a line each, until the tick
F LC_sid, SB_SIZE       # the session's id
F LC_cwd, SB_SIZE       # its folder
F LC_err, SB_SIZE       # the answer's lines that are not events
F LC_curl, CN_SIZE      # the request
ENDSTRUCT LC_SIZE

.bss
.p2align 3
lcs: .zero LC_SIZE * LC_MAX
ob: .zero SB_SIZE               # a message being written
bb: .zero SB_SIZE               # a request's body
tb: .zero SB_SIZE               # a text: the prompt, the system message, an error
pb: .zero SB_SIZE               # a path
cb: .zero SB_SIZE               # curl's arguments
dlb: .zero SB_SIZE               # the line being delivered
il: .zero SB_SIZE               # the driver's message being read
uu: .zero 40                    # a session's id

.text

.macro OK key
    lea rdi, [rip + ob]
    lea rsi, [rip + \key]
    call jw_key
.endm
.macro OC str
    lea rdi, [rip + ob]
    lea rsi, [rip + \str]
    call jw_cstr
.endm
.macro OKC key, str
    OK \key
    OC \str
.endm
.macro OO
    lea rdi, [rip + ob]
    call jw_obj
.endm
.macro OE
    lea rdi, [rip + ob]
    call jw_end_obj
.endm

# lc_of(CN*) -> rax its record, or 0
lc_of:
    lea rax, [rip + lcs]
    mov ecx, LC_MAX
1:  cmp [rax + LC_cn], rdi
    je 9f
    add rax, LC_SIZE
    dec ecx
    jnz 1b
    xor eax, eax
9:  ret

# lc_n(LC*) -> rax its number
lc_n:
    lea rax, [rip + lcs]
    sub rdi, rax
    mov rax, rdi
    xor edx, edx
    mov ecx, LC_SIZE
    div rcx
    ret

# FN acplocal_open(CN*) -> eax 1
FN acplocal_open
    PROLOGUE
    mov rbx, rdi
    xor edi, edi
    call lc_of
    test rax, rax
    jz 9f
    mov [rax + LC_cn], rbx
    mov dword ptr [rax + LC_flags], 0
    mov dword ptr [rax + LC_http], 0
    mov eax, 1
9:  EPILOGUE

# files_remove(LC* in rbx): the request's two files
files_remove:
    PROLOGUE
    lea rdi, [rip + .Lx_json]
    call req_path
    test rax, rax
    jz 9f
    mov rdi, rax
    call file_remove_tree
    lea rdi, [rip + .Lx_cfg]
    call req_path
    mov rdi, rax
    call file_remove_tree
9:  EPILOGUE

# req_path(ext cstr; LC* in rbx) -> rax pb's text: the project's state file ".local-N" + ext, or 0 without a
#   project
req_path:
    PROLOGUE
    mov r12, rdi
    lea rdi, [rip + cb]
    call sb_clear
    lea rdi, [rip + cb]
    lea rsi, [rip + .Lx_base]
    call sb_push_cstr
    mov rdi, rbx
    call lc_n
    lea rdi, [rip + cb]
    mov rsi, rax
    call sb_push_u64
    lea rdi, [rip + cb]
    mov rsi, r12
    call sb_push_cstr
    lea rdi, [rip + cb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + cb + SB_ptr]
    call session_project_file
    test rax, rax
    jz 9f
    mov r13, rax
    lea rdi, [rip + pb]
    call sb_clear
    lea rdi, [rip + pb]
    mov rsi, r13
    call sb_push_cstr
    lea rdi, [rip + pb]
    xor esi, esi
    call sb_push_byte
    mov rax, [rip + pb + SB_ptr]
9:  EPILOGUE

# turn_end(LC* in rbx): the request ends without an answer of its own (a cancel, the connection going)
turn_end:
    PROLOGUE
    lea rdi, [rbx + LC_curl]
    call conn_close
    test dword ptr [rbx + LC_flags], LCF_TURN
    jz 9f
    and dword ptr [rbx + LC_flags], ~LCF_TURN
    call files_remove
9:  EPILOGUE

# FN acplocal_stop(CN*)
FN acplocal_stop
    PROLOGUE
    call lc_of
    test rax, rax
    jz 9f
    mov rbx, rax
    call turn_end
    or dword ptr [rbx + LC_flags], LCF_STOP
9:  EPILOGUE

# FN acplocal_gone(CN*)
FN acplocal_gone
    PROLOGUE
    call lc_of
    test rax, rax
    jz 9f
    mov rbx, rax
    call turn_end
    lea rdi, [rbx + LC_outq]
    call sb_free
    lea rdi, [rbx + LC_inq]
    call sb_free
    lea rdi, [rbx + LC_sid]
    call sb_free
    lea rdi, [rbx + LC_cwd]
    call sb_free
    lea rdi, [rbx + LC_err]
    call sb_free
    mov qword ptr [rbx + LC_cn], 0
    mov dword ptr [rbx + LC_flags], 0
9:  EPILOGUE

# FN acplocal_timeout() -> eax 0 while a message or an end waits for the tick, else -1
FN acplocal_timeout
    lea rcx, [rip + lcs]
    mov edx, LC_MAX
1:  cmp qword ptr [rcx + LC_cn], 0
    je 2f
    cmp qword ptr [rcx + LC_outq + SB_len], 0
    jne 8f
    cmp qword ptr [rcx + LC_inq + SB_len], 0
    jne 8f
    test dword ptr [rcx + LC_flags], LCF_STOP
    jnz 8f
2:  add rcx, LC_SIZE
    dec edx
    jnz 1b
    mov eax, -1
    ret
8:  xor eax, eax
    ret

# FN acplocal_tick(): the messages that wait go to their drivers, a line each, as a program's output would;
#   a connection the driver ended closes (on_close, as a child that left)
FN acplocal_tick
    PROLOGUE
    xor r15d, r15d
1:  cmp r15d, LC_MAX
    jae 9f
    imul rbx, r15, LC_SIZE
    lea rax, [rip + lcs]
    add rbx, rax
    inc r15d
    mov r12, [rbx + LC_cn]
    test r12, r12
    jz 1b
    mov r13d, [r12 + CN_gen]
20: mov rcx, [rbx + LC_inq + SB_len]    # the driver's messages first: each is read and answered
    test rcx, rcx
    jz 2f
    mov rsi, [rbx + LC_inq + SB_ptr]
    xor eax, eax
21: cmp rax, rcx
    jae 22f
    cmp byte ptr [rsi + rax], 10
    je 22f
    inc rax
    jmp 21b
22: mov r14, rax
    lea rdi, [rip + il]
    call sb_clear
    lea rdi, [rip + il]
    mov rsi, [rbx + LC_inq + SB_ptr]
    mov rdx, r14
    call sb_push
    mov rdx, [rbx + LC_inq + SB_len]
    lea rax, [r14 + 1]
    cmp rax, rdx
    jbe 23f
    mov rax, rdx
23: sub rdx, rax
    mov [rbx + LC_inq + SB_len], rdx
    mov rdi, [rbx + LC_inq + SB_ptr]
    lea rsi, [rdi + rax]
    call memmove
    mov rsi, [rip + il + SB_ptr]
    mov rdx, [rip + il + SB_len]
    call lc_handle
    cmp [rbx + LC_cn], r12
    jne 1b
    jmp 20b
2:  mov rcx, [rbx + LC_outq + SB_len]
    test rcx, rcx
    jz 5f
    mov rsi, [rbx + LC_outq + SB_ptr]
    xor eax, eax                # the first line's length
3:  cmp rax, rcx
    jae 4f
    cmp byte ptr [rsi + rax], 10
    je 4f
    inc rax
    jmp 3b
4:  mov r14, rax
    lea rdi, [rip + dlb]
    call sb_clear
    lea rdi, [rip + dlb]
    mov rsi, [rbx + LC_outq + SB_ptr]
    mov rdx, r14
    call sb_push
    mov rdx, [rbx + LC_outq + SB_len]   # off the queue, with its line end
    lea rax, [r14 + 1]
    cmp rax, rdx
    jbe 41f
    mov rax, rdx
41: sub rdx, rax
    mov [rbx + LC_outq + SB_len], rdx
    mov rdi, [rbx + LC_outq + SB_ptr]
    lea rsi, [rdi + rax]
    call memmove
    mov eax, [r12 + CN_state]
    cmp eax, CN_UP
    je 42f
    cmp eax, CN_STOPPING
    jne 2b                      # nobody listens: dropped
42: mov rdi, r12
    mov rsi, [rip + dlb + SB_ptr]
    mov rdx, [rip + dlb + SB_len]
    call [r12 + CN_on_line]
    cmp [rbx + LC_cn], r12      # the driver may have closed or reopened it
    jne 1b
    cmp r13d, [r12 + CN_gen]
    jne 1b
    jmp 2b
5:  test dword ptr [rbx + LC_flags], LCF_STOP
    jz 1b
    and dword ptr [rbx + LC_flags], ~LCF_STOP
    cmp dword ptr [r12 + CN_state], CN_STOPPING
    jne 1b
    mov dword ptr [r12 + CN_exit], 0
    mov dword ptr [r12 + CN_err], CN_E_EXIT
    mov dword ptr [r12 + CN_state], CN_DEAD
    mov rdi, r12
    mov esi, CN_E_EXIT
    call [r12 + CN_on_close]
    jmp 1b
9:  EPILOGUE

# ---- messages for the driver ----

# out_push(LC* in rbx): ob, a line of the queue
out_push:
    PROLOGUE
    lea rdi, [rbx + LC_outq]
    mov rsi, [rip + ob + SB_ptr]
    mov rdx, [rip + ob + SB_len]
    call sb_push
    lea rdi, [rbx + LC_outq]
    mov esi, 10
    call sb_push_byte
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# msg_begin(): {"jsonrpc": "2.0"
msg_begin:
    PROLOGUE
    lea rdi, [rip + ob]
    call jw_begin
    OO
    OKC .Lk_jsonrpc, .Lv_20
    EPILOGUE

# res_begin(id): an answer's start: ..., "id": N, "result": {
res_begin:
    PROLOGUE
    mov r12, rdi
    call msg_begin
    OK .Lk_id
    lea rdi, [rip + ob]
    mov rsi, r12
    call jw_u64
    OK .Lk_result
    OO
    EPILOGUE

# res_end(LC* in rbx): the result and the message closed, queued
res_end:
    PROLOGUE
    OE
    OE
    call out_push
    EPILOGUE

# err_send(id, code, text ptr, len; LC* in rbx): an error answer
err_send:
    PROLOGUE 16
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    call msg_begin
    OK .Lk_id
    lea rdi, [rip + ob]
    mov rsi, r12
    call jw_u64
    OK .Lk_error
    OO
    OK .Lk_code
    lea rdi, [rip + ob]
    mov rsi, r13
    call jw_int
    OK .Lk_message
    lea rdi, [rip + ob]
    mov rsi, r14
    mov rdx, r15
    call jw_str
    OE
    OE
    call out_push
    EPILOGUE

# models_put(): "models": {"currentModelId": M, "availableModels": [{"modelId": M, "name": M}]}: the one model
#   the config names, so the box shows which it is
models_put:
    PROLOGUE
    OK .Lk_models
    OO
    OK .Lk_current
    lea rdi, [rip + ob]
    mov rsi, [rip + cfg_local_model]
    call jw_cstr
    OK .Lk_available
    lea rdi, [rip + ob]
    call jw_arr
    OO
    OK .Lk_model_id
    lea rdi, [rip + ob]
    mov rsi, [rip + cfg_local_model]
    call jw_cstr
    OK .Lk_name
    lea rdi, [rip + ob]
    mov rsi, [rip + cfg_local_model]
    call jw_cstr
    OE
    lea rdi, [rip + ob]
    call jw_end_arr
    OE
    EPILOGUE

# update_send(kind cstr, ptr, len; LC* in rbx): session/update {sessionId, update: {sessionUpdate: kind,
#   content: {type: text, text}}}
update_send:
    PROLOGUE 16
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    call msg_begin
    OKC .Lk_method, .Lm_update
    OK .Lk_params
    OO
    OK .Lk_session_id
    lea rdi, [rip + ob]
    mov rsi, [rbx + LC_sid + SB_ptr]
    mov rdx, [rbx + LC_sid + SB_len]
    call jw_str
    OK .Lk_update
    OO
    OK .Lk_session_update
    lea rdi, [rip + ob]
    mov rsi, r12
    call jw_cstr
    OK .Lk_content
    OO
    OKC .Lk_type, .Lv_text
    OK .Lk_text
    lea rdi, [rip + ob]
    mov rsi, r13
    mov rdx, r14
    call jw_str
    OE
    OE
    OE
    OE
    call out_push
    EPILOGUE

# sb_set(sb, jv): the buffer holds that string (empty for none)
sb_set:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    call sb_clear
    mov rdi, r12
    call json_str
    test rdx, rdx
    jz 9f
    mov rdi, rbx
    mov rsi, rax
    call sb_push
9:  EPILOGUE

# ---- the driver's messages ----

# FN acplocal_write(CN*, ptr, len) -> eax 1: the driver's message waits for the tick (the driver may be in
#   the middle of a message of its own, which reading this one would take from under it: json.s's arena)
FN acplocal_write
    PROLOGUE
    mov r12, rsi
    mov r13, rdx
    call lc_of
    test rax, rax
    jz 9f
    mov rbx, rax
    test r13, r13
    jz 9f
    lea rdi, [rbx + LC_inq]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    cmp byte ptr [r12 + r13 - 1], 10
    je 1f
    lea rdi, [rbx + LC_inq]
    mov esi, 10
    call sb_push_byte
1:  mov dword ptr [rip + g_dirty], 1
9:  mov eax, 1
    EPILOGUE

# lc_handle(ptr, len; LC* in rbx): one message of the driver. r15 the request's id (-1: a notification), r14
#   its params
lc_handle:
    PROLOGUE 16
    mov r12, rsi
    mov r13, rdx
    mov rdi, r12
    mov rsi, r13
    call json_parse
    test rax, rax
    jz .Lw_ret
    mov r14, rax
    mov r15, -1
    mov rdi, r14
    lea rsi, [rip + .Lk_id]
    call json_get
    test rax, rax
    jz 1f
    mov rdi, rax
    call json_int
    test edx, edx
    jz 1f
    mov r15, rax
1:  mov rdi, r14
    lea rsi, [rip + .Lk_method]
    call json_get
    test rax, rax
    jz .Lw_ret                  # an answer: this agent asks nothing
    mov r13, rax
    mov rdi, r14
    lea rsi, [rip + .Lk_params]
    call json_get
    mov r14, rax
    mov rdi, r13
    lea rsi, [rip + .Lm_initialize]
    call json_is
    test eax, eax
    jnz .Lw_init
    mov rdi, r13
    lea rsi, [rip + .Lm_new]
    call json_is
    test eax, eax
    jnz .Lw_new
    mov rdi, r13
    lea rsi, [rip + .Lm_load]
    call json_is
    test eax, eax
    jnz .Lw_load
    mov rdi, r13
    lea rsi, [rip + .Lm_resume]
    call json_is
    test eax, eax
    jnz .Lw_load
    mov rdi, r13
    lea rsi, [rip + .Lm_prompt]
    call json_is
    test eax, eax
    jnz .Lw_prompt
    mov rdi, r13
    lea rsi, [rip + .Lm_cancel]
    call json_is
    test eax, eax
    jnz .Lw_cancel
    mov rdi, r13
    lea rsi, [rip + .Lm_set_model]
    call json_is
    test eax, eax
    jnz .Lw_empty
    cmp r15, -1                 # anything else: not this agent's
    je .Lw_ret
    mov rdi, r15
    mov rsi, -32601
    lea rdx, [rip + .Le_method]
    mov ecx, 16
    call err_send
.Lw_ret:
    mov eax, 1
    EPILOGUE
.Lw_init:
    mov rdi, r15
    call res_begin
    OK .Lk_version
    lea rdi, [rip + ob]
    mov esi, 1
    call jw_u64
    OK .Lk_caps
    OO
    OK .Lk_load_session
    lea rdi, [rip + ob]
    mov esi, 1
    call jw_bool
    OK .Lk_prompt_caps
    OO
    OK .Lk_embedded
    lea rdi, [rip + ob]
    mov esi, 1
    call jw_bool
    OE
    OE
    OK .Lk_agent_info
    OO
    OKC .Lk_name, .Lv_name
    OKC .Lk_title, .Lv_title
    OK .Lk_cversion
    lea rdi, [rip + ob]
    lea rsi, [rip + flint_version]
    call jw_cstr
    OE
    OK .Lk_auth_methods
    lea rdi, [rip + ob]
    call jw_arr
    lea rdi, [rip + ob]
    call jw_end_arr
    call res_end
    jmp .Lw_ret
.Lw_new:
    lea rdi, [rip + uu]
    call agent_uuid
    lea rdi, [rbx + LC_sid]
    call sb_clear
    lea rdi, [rbx + LC_sid]
    lea rsi, [rip + uu]
    call sb_push_cstr
    mov rdi, r14
    lea rsi, [rip + .Lk_cwd]
    call json_get
    lea rdi, [rbx + LC_cwd]
    mov rsi, rax
    call sb_set
    mov rdi, r15
    call res_begin
    OK .Lk_session_id
    lea rdi, [rip + ob]
    lea rsi, [rip + uu]
    call jw_cstr
    call models_put
    call res_end
    jmp .Lw_ret
.Lw_load:                       # a thread flint showed before: its rows are its history, nothing to replay
    mov rdi, r14
    lea rsi, [rip + .Lk_session_id]
    call json_get
    lea rdi, [rbx + LC_sid]
    mov rsi, rax
    call sb_set
    mov rdi, r14
    lea rsi, [rip + .Lk_cwd]
    call json_get
    lea rdi, [rbx + LC_cwd]
    mov rsi, rax
    call sb_set
    mov rdi, r15
    call res_begin
    call models_put
    call res_end
    jmp .Lw_ret
.Lw_empty:
    cmp r15, -1
    je .Lw_ret
    mov rdi, r15
    call res_begin
    call res_end
    jmp .Lw_ret
.Lw_cancel:
    test dword ptr [rbx + LC_flags], LCF_TURN
    jz .Lw_ret
    call turn_end
    mov rdi, [rbx + LC_id]
    call res_begin
    OKC .Lk_stop_reason, .Lv_cancelled
    call res_end
    jmp .Lw_ret
.Lw_prompt:
    cmp r15, -1
    je .Lw_ret
    test dword ptr [rbx + LC_flags], LCF_TURN
    jz 2f
    mov rdi, r15
    mov rsi, -32603
    lea rdx, [rip + .Le_busy]
    mov ecx, 30
    call err_send
    jmp .Lw_ret
2:  mov [rbx + LC_id], r15
    mov rdi, r14
    call request
    test rax, rax
    jz .Lw_ret
    mov r12, rax                # why not: a cstr
    mov rdi, rax
    call strlen
    mov rdi, r15
    mov rsi, -32603
    mov rdx, r12
    mov rcx, rax
    call err_send
    jmp .Lw_ret

# ---- a request ----

# msg_put(role cstr, ptr, len): {"role": R, "content": T} into the body
msg_put:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    lea rdi, [rip + bb]
    call jw_obj
    lea rdi, [rip + bb]
    lea rsi, [rip + .Lk_role]
    call jw_key
    lea rdi, [rip + bb]
    mov rsi, r12
    call jw_cstr
    lea rdi, [rip + bb]
    lea rsi, [rip + .Lk_content]
    call jw_key
    lea rdi, [rip + bb]
    mov rsi, r13
    mov rdx, r14
    call jw_str
    lea rdi, [rip + bb]
    call jw_end_obj
    EPILOGUE

# prompt_text(params): tb holds the prompt's blocks as one text: a text block as it is; a resource (a file or
#   a selection sent with the prompt) as its URI on a line and its text in a fence; a link as its URI
prompt_text:
    PROLOGUE 16
    lea rsi, [rip + .Lk_prompt]
    call json_get
    mov r12, rax
    lea rdi, [rip + tb]
    call sb_clear
    mov rdi, r12
    call json_len
    mov r13, rax
    xor r14d, r14d
1:  cmp r14, r13
    jae 9f
    mov rdi, r12
    mov rsi, r14
    call json_at
    inc r14
    mov r15, rax
    mov rdi, r15
    lea rsi, [rip + .Lk_type]
    call json_get
    mov [rsp], rax
    mov rdi, rax
    lea rsi, [rip + .Lv_text]
    call json_is
    test eax, eax
    jz 2f
    mov rdi, r15
    lea rsi, [rip + .Lk_text]
    call json_get
    mov rdi, rax
    call json_str
    lea rdi, [rip + tb]
    mov rsi, rax
    call sb_push
    jmp 1b
2:  mov rdi, [rsp]
    lea rsi, [rip + .Lv_resource]
    call json_is
    test eax, eax
    jz 3f
    mov rdi, r15
    lea rsi, [rip + .Lk_resource]
    call json_get
    mov r15, rax
    lea rdi, [rip + tb]
    lea rsi, [rip + .Lt_nl2]
    call sb_push_cstr
    mov rdi, r15
    lea rsi, [rip + .Lk_uri]
    call json_get
    mov rdi, rax
    call json_str
    lea rdi, [rip + tb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + tb]
    lea rsi, [rip + .Lt_fence_open]
    call sb_push_cstr
    mov rdi, r15
    lea rsi, [rip + .Lk_text]
    call json_get
    mov rdi, rax
    call json_str
    lea rdi, [rip + tb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + tb]
    lea rsi, [rip + .Lt_fence_close]
    call sb_push_cstr
    jmp 1b
3:  mov rdi, [rsp]
    lea rsi, [rip + .Lv_resource_link]
    call json_is
    test eax, eax
    jz 1b
    lea rdi, [rip + tb]
    lea rsi, [rip + .Lt_nl2]
    call sb_push_cstr
    mov rdi, r15
    lea rsi, [rip + .Lk_uri]
    call json_get
    mov rdi, rax
    call json_str
    lea rdi, [rip + tb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + tb]
    mov esi, 10
    call sb_push_byte
    jmp 1b
9:  EPILOGUE

# quoted(sb, cstr): the text in curl's quotes: a backslash before a backslash and a quote
quoted:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov esi, '"'
    call sb_push_byte
1:  movzx r13d, byte ptr [r12]
    test r13d, r13d
    jz 9f
    inc r12
    cmp r13d, '"'
    je 2f
    cmp r13d, 92
    jne 3f
2:  mov rdi, rbx
    mov esi, 92
    call sb_push_byte
3:  mov rdi, rbx
    mov esi, r13d
    call sb_push_byte
    jmp 1b
9:  mov rdi, rbx
    mov esi, '"'
    call sb_push_byte
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    EPILOGUE

# request(params; LC* in rbx) -> rax 0 with the request running (LCF_TURN), else why not (a cstr). Locals:
#   [rsp] argv (6), [rsp + 48] envp, [rsp + 56] curl's path, [rsp + 64] the session, [rsp + 72] the rows before
#   the prompt's, [rsp + 80] the first sent
request:
    PROLOGUE 96
    mov r14, rdi
    call acp_local_on
    test eax, eax
    lea rax, [rip + .Le_unset]
    jz .Lr_ret
    # the body
    lea rdi, [rip + bb]
    call jw_begin
    lea rdi, [rip + bb]
    call jw_obj
    lea rdi, [rip + bb]
    lea rsi, [rip + .Lk_model]
    call jw_key
    lea rdi, [rip + bb]
    mov rsi, [rip + cfg_local_model]
    call jw_cstr
    lea rdi, [rip + bb]
    lea rsi, [rip + .Lk_stream]
    call jw_key
    lea rdi, [rip + bb]
    mov esi, 1
    call jw_bool
    lea rdi, [rip + bb]
    lea rsi, [rip + .Lk_messages]
    call jw_key
    lea rdi, [rip + bb]
    call jw_arr
    lea rdi, [rip + tb]         # the system message
    call sb_clear
    lea rdi, [rip + tb]
    lea rsi, [rip + .Lt_system]
    call sb_push_cstr
    cmp qword ptr [rbx + LC_cwd + SB_len], 0
    je 1f
    lea rdi, [rip + tb]
    lea rsi, [rip + .Lt_system_cwd]
    call sb_push_cstr
    lea rdi, [rip + tb]
    mov rsi, [rbx + LC_cwd + SB_ptr]
    mov rdx, [rbx + LC_cwd + SB_len]
    call sb_push
    lea rdi, [rip + tb]
    mov esi, '.'
    call sb_push_byte
1:  lea rdi, [rip + .Lv_system]
    mov rsi, [rip + tb + SB_ptr]
    mov rdx, [rip + tb + SB_len]
    call msg_put
    # the thread so far: its prompts and replies before this prompt's row (the last prompt row there is)
    mov rax, [rbx + LC_cn]
    test dword ptr [rax + CN_flags], CNF_NOTHREAD
    jnz 6f                      # a request with no thread (acp_once.s): nothing came before
    mov rax, [rax + CN_ctx]
    mov rax, [rax + AL_as]
    mov [rsp + 64], rax
    mov r12, [rax + AS_msgs + VEC_ptr]
    mov r13, [rax + AS_msgs + VEC_len]
2:  test r13, r13               # r13: the rows before the prompt's
    jz 3f
    dec r13
    imul rax, r13, AM_SIZE
    cmp dword ptr [r12 + rax + AM_role], R_USER
    jne 2b
    test dword ptr [r12 + rax + AM_flags], AMF_QUEUED
    jnz 2b
3:  mov [rsp + 72], r13
    xor r15d, r15d
    cmp r13, HIST_MAX
    jbe 4f
    lea r15, [r13 - HIST_MAX]
4:  cmp r15, [rsp + 72]
    jae 6f
    imul r13, r15, AM_SIZE
    add r13, r12
    inc r15
    cmp qword ptr [r13 + AM_len], 0
    je 4b
    test dword ptr [r13 + AM_flags], AMF_QUEUED | AMF_PILL | AMF_ECHO
    jnz 4b
    lea rdi, [rip + .Lv_user]
    cmp dword ptr [r13 + AM_role], R_USER
    je 5f
    lea rdi, [rip + .Lv_assistant]
    cmp dword ptr [r13 + AM_role], R_ASSIST
    jne 4b
5:  mov rsi, [r13 + AM_text]
    mov rdx, [r13 + AM_len]
    call msg_put
    mov rax, [rsp + 64]         # (the rows are where they were: msg_put only writes the body)
    mov r12, [rax + AS_msgs + VEC_ptr]
    jmp 4b
6:  mov rdi, r14                # the prompt
    call prompt_text
    lea rdi, [rip + .Lv_user]
    mov rsi, [rip + tb + SB_ptr]
    mov rdx, [rip + tb + SB_len]
    call msg_put
    lea rdi, [rip + bb]
    call jw_end_arr
    lea rdi, [rip + bb]
    call jw_end_obj
    # the two files, the user's alone
    lea rdi, [rip + .Lx_json]
    call req_path
    test rax, rax
    lea rcx, [rip + .Le_project]
    jz .Lr_why
    mov rdi, rax
    mov rsi, [rip + bb + SB_ptr]
    mov rdx, [rip + bb + SB_len]
    call file_write_private
    test rax, rax
    lea rcx, [rip + .Le_file]
    jnz .Lr_why
    lea rdi, [rip + tb]         # tb: curl's arguments
    call sb_clear
    lea rdi, [rip + tb]
    lea rsi, [rip + .Lc_url]
    call sb_push_cstr
    lea rdi, [rip + cb]         # the URL: the base without its last slashes, /chat/completions unless it
    call sb_clear               #   ends so already
    lea rdi, [rip + cb]
    mov rsi, [rip + cfg_local_url]
    call sb_push_cstr
7:  mov rcx, [rip + cb + SB_len]
    test rcx, rcx
    jz 8f
    mov rax, [rip + cb + SB_ptr]
    cmp byte ptr [rax + rcx - 1], '/'
    jne 8f
    dec qword ptr [rip + cb + SB_len]
    jmp 7b
8:  mov rcx, [rip + cb + SB_len]
    cmp rcx, 17
    jb 81f
    mov rdi, [rip + cb + SB_ptr]
    lea rdi, [rdi + rcx - 17]
    mov esi, 17
    lea rdx, [rip + .Lc_path]
    call str_eq_cstr
    test eax, eax
    jnz 82f
81: lea rdi, [rip + cb]
    lea rsi, [rip + .Lc_path]
    call sb_push_cstr
82: lea rdi, [rip + cb]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + tb]
    mov rsi, [rip + cb + SB_ptr]
    call quoted
    lea rdi, [rip + tb]
    lea rsi, [rip + .Lc_fixed]
    call sb_push_cstr
    mov rax, [rip + cfg_local_key]
    cmp byte ptr [rax], 0
    je 83f
    lea rdi, [rip + cb]
    call sb_clear
    lea rdi, [rip + cb]
    lea rsi, [rip + .Lc_bearer]
    call sb_push_cstr
    lea rdi, [rip + cb]
    mov rsi, [rip + cfg_local_key]
    call sb_push_cstr
    lea rdi, [rip + cb]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + tb]
    lea rsi, [rip + .Lc_header]
    call sb_push_cstr
    lea rdi, [rip + tb]
    mov rsi, [rip + cb + SB_ptr]
    call quoted
83: lea rdi, [rip + .Lx_json]   # (req_path uses cb)
    call req_path
    lea rdi, [rip + cb]
    call sb_clear
    lea rdi, [rip + cb]
    mov esi, '@'
    call sb_push_byte
    lea rdi, [rip + cb]
    mov rsi, [rip + pb + SB_ptr]
    call sb_push_cstr
    lea rdi, [rip + cb]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + tb]
    lea rsi, [rip + .Lc_data]
    call sb_push_cstr
    lea rdi, [rip + tb]
    mov rsi, [rip + cb + SB_ptr]
    call quoted
    lea rdi, [rip + .Lx_cfg]
    call req_path
    mov rdi, rax
    mov rsi, [rip + tb + SB_ptr]
    mov rdx, [rip + tb + SB_len]
    call file_write_private
    test rax, rax
    lea rcx, [rip + .Le_file]
    jnz .Lr_why
    # curl -K FILE
    xor edi, edi
    xor esi, esi
    xor edx, edx
    call uproc_env_make
    mov [rsp + 48], rax
    lea rdi, [rip + .Lcurl]
    mov rsi, rax
    call uproc_which
    mov [rsp + 56], rax
    test rax, rax
    jnz 9f
    mov rdi, [rsp + 48]
    call mem_free
    call files_remove
    lea rax, [rip + .Le_curl]
    jmp .Lr_ret
9:  mov [rsp], rax
    lea rax, [rip + .Lc_k]
    mov [rsp + 8], rax
    mov rax, [rip + pb + SB_ptr]    # the arguments' file (req_path's last)
    mov [rsp + 16], rax
    mov qword ptr [rsp + 24], 0
    lea rax, [rip + curl_line]
    mov [rbx + LC_curl + CN_on_line], rax
    lea rax, [rip + curl_close]
    mov [rbx + LC_curl + CN_on_close], rax
    mov [rbx + LC_curl + CN_ctx], rbx
    lea rdi, [rbx + LC_err]
    call sb_clear
    mov dword ptr [rbx + LC_http], 0
    and dword ptr [rbx + LC_flags], ~LCF_GOT
    lea rdi, [rbx + LC_curl]
    lea rsi, [rsp]
    mov rdx, [rsp + 48]
    mov rcx, [rip + g_project]
    call conn_open
    mov r12d, eax
    mov rdi, [rsp + 48]
    call mem_free
    mov rdi, [rsp + 56]
    call mem_free
    test r12d, r12d
    jnz 10f
    call files_remove
    lea rax, [rip + .Le_spawn]
    jmp .Lr_ret
10: or dword ptr [rbx + LC_flags], LCF_TURN
    xor eax, eax
.Lr_ret:
    EPILOGUE
.Lr_why:
    mov r12, rcx
    call files_remove
    mov rax, r12
    EPILOGUE

# ---- the answer ----

# curl_line(CN*, ptr, len): a line of the answer: an event ("data: JSON", "data: [DONE]"), the status curl
#   writes after it ("HTTP N"), or a line of an answer that is no event stream (kept: the error's words, or
#   the whole answer of a server that does not stream)
curl_line:
    PROLOGUE
    mov rbx, [rdi + CN_ctx]
    mov r12, rsi
    mov r13, rdx
    test r13, r13
    jz .Lcl_ret
    cmp byte ptr [r12 + r13 - 1], 13
    jne 1f
    dec r13
    jz .Lcl_ret
1:  cmp r13, 5
    jb .Lcl_other
    cmp dword ptr [r12], 0x61746164     # "data"
    jne .Lcl_http
    cmp byte ptr [r12 + 4], ':'
    jne .Lcl_other
    add r12, 5
    sub r13, 5
    jz .Lcl_ret
    cmp byte ptr [r12], ' '
    jne 2f
    inc r12
    dec r13
2:  cmp r13, 6
    jne 3f
    cmp dword ptr [r12], 0x4e4f445b     # "[DON"
    je .Lcl_ret
3:  mov rdi, r12
    mov rsi, r13
    call json_parse
    test rax, rax
    jz .Lcl_ret
    mov r14, rax
    mov rdi, r14                # an error in the stream: its words
    lea rsi, [rip + .Lk_error]
    call json_get
    test rax, rax
    jz 4f
    mov rdi, rax                # ("error": null is no error)
    call json_type
    cmp eax, JT_NULL
    je 4f
    lea rdi, [rbx + LC_err]
    call sb_clear
    lea rdi, [rbx + LC_err]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    cmp dword ptr [rbx + LC_http], 0
    jne .Lcl_ret
    mov dword ptr [rbx + LC_http], 500
    jmp .Lcl_ret
4:  mov rdi, r14
    lea rsi, [rip + .Lk_choices]
    call json_get
    mov rdi, rax
    xor esi, esi
    call json_at
    mov rdi, rax
    lea rsi, [rip + .Lk_delta]
    call json_get
    test rax, rax
    jz .Lcl_ret
    mov r14, rax
    mov rdi, r14                # thinking, as the servers name it
    lea rsi, [rip + .Lk_reasoning_content]
    call json_get
    test rax, rax
    jnz 5f
    mov rdi, r14
    lea rsi, [rip + .Lk_reasoning]
    call json_get
5:  mov rdi, rax
    call json_str
    test rdx, rdx
    jz 6f
    lea rdi, [rip + .Lv_thought]
    mov rsi, rax
    call update_send
6:  mov rdi, r14
    lea rsi, [rip + .Lk_content]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz .Lcl_ret
    or dword ptr [rbx + LC_flags], LCF_GOT
    lea rdi, [rip + .Lv_message]
    mov rsi, rax
    call update_send
    jmp .Lcl_ret
.Lcl_http:
    cmp dword ptr [r12], 0x50545448     # "HTTP"
    jne .Lcl_other
    cmp byte ptr [r12 + 4], ' '
    jne .Lcl_other
    xor eax, eax
    mov ecx, 5
7:  cmp rcx, r13
    jae 8f
    movzx edx, byte ptr [r12 + rcx]
    sub edx, '0'
    cmp edx, 9
    ja 8f
    imul eax, eax, 10
    add eax, edx
    inc ecx
    jmp 7b
8:  mov [rbx + LC_http], eax
    jmp .Lcl_ret
.Lcl_other:
    cmp byte ptr [r12], ':'     # a comment of the stream
    je .Lcl_ret
    cmp qword ptr [rbx + LC_err + SB_len], ERR_KEEP * 64
    jae .Lcl_ret
    lea rdi, [rbx + LC_err]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rdi, [rbx + LC_err]
    mov esi, 10
    call sb_push_byte
.Lcl_ret:
    EPILOGUE

# err_words(LC* in rbx): tb gets what the answer said went wrong: its JSON's error.message (or error, or
#   message) when it is JSON, else its text, cut
err_words:
    PROLOGUE
    mov r12, [rbx + LC_err + SB_ptr]
    mov r13, [rbx + LC_err + SB_len]
    test r13, r13
    jz 9f
    mov rdi, r12
    mov rsi, r13
    call json_parse
    test rax, rax
    jz 5f
    mov r14, rax
    mov rdi, r14
    lea rsi, [rip + .Lk_error]
    call json_get
    test rax, rax
    jz 3f
    mov r15, rax
    mov rdi, r15
    call json_str
    test rdx, rdx
    jnz 6f
    mov rdi, r15
    lea rsi, [rip + .Lk_message]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jnz 6f
3:  mov rdi, r14
    lea rsi, [rip + .Lk_message]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jnz 6f
5:  mov rax, r12
    mov rdx, r13
6:  cmp rdx, 600
    jbe 7f
    mov edx, 600
7:  test rdx, rdx               # without its last line end
    jz 8f
    cmp byte ptr [rax + rdx - 1], 10
    jne 8f
    dec rdx
    jmp 7b
8:  lea rdi, [rip + tb]
    mov rsi, rax
    call sb_push
9:  EPILOGUE

# curl_close(CN*, err): the request ended: the turn's answer. A status of 400 or more, or curl failing, is an
#   error with the server's or curl's words; an answer that was no stream is read whole
curl_close:
    PROLOGUE
    mov rbx, [rdi + CN_ctx]
    mov r12d, esi
    test dword ptr [rbx + LC_flags], LCF_TURN
    jz .Lcc_ret
    and dword ptr [rbx + LC_flags], ~LCF_TURN
    call files_remove
    lea rdi, [rip + tb]
    call sb_clear
    cmp r12d, CN_E_EXIT
    jne .Lcc_curl
    cmp dword ptr [rbx + LC_curl + CN_exit], 0
    jne .Lcc_curl
    cmp dword ptr [rbx + LC_http], 400
    jae .Lcc_http
    test dword ptr [rbx + LC_flags], LCF_GOT
    jnz .Lcc_ok
    mov rdi, [rbx + LC_err + SB_ptr]    # no event came: the whole answer, when the server did not stream
    mov rsi, [rbx + LC_err + SB_len]
    test rsi, rsi
    jz .Lcc_ok
    call json_parse
    test rax, rax
    jz .Lcc_http
    mov r14, rax
    mov rdi, r14
    lea rsi, [rip + .Lk_choices]
    call json_get
    mov rdi, rax
    xor esi, esi
    call json_at
    mov rdi, rax
    lea rsi, [rip + .Lk_message]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_content]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz .Lcc_http
    lea rdi, [rip + .Lv_message]
    mov rsi, rax
    call update_send
.Lcc_ok:
    mov rdi, [rbx + LC_id]
    call res_begin
    OKC .Lk_stop_reason, .Lv_end_turn
    call res_end
    jmp .Lcc_ret
.Lcc_http:                      # "The model's server answered HTTP N: WORDS"
    lea rdi, [rip + tb]
    lea rsi, [rip + .Le_http]
    call sb_push_cstr
    lea rdi, [rip + tb]
    mov esi, [rbx + LC_http]
    call sb_push_u64
    cmp qword ptr [rbx + LC_err + SB_len], 0
    je .Lcc_err
    lea rdi, [rip + tb]
    lea rsi, [rip + .Le_colon]
    call sb_push_cstr
    call err_words
    jmp .Lcc_err
.Lcc_curl:                      # "The model's server at URL did not answer: CURL'S WORDS"
    lea rdi, [rip + tb]
    lea rsi, [rip + .Le_noanswer]
    call sb_push_cstr
    lea rdi, [rip + tb]
    mov rsi, [rip + cfg_local_url]
    call sb_push_cstr
    lea rdi, [rip + tb]
    lea rsi, [rip + .Le_noanswer2]
    call sb_push_cstr
    mov rsi, [rbx + LC_curl + CN_ebuf + SB_ptr]
    mov rdx, [rbx + LC_curl + CN_ebuf + SB_len]
    cmp rdx, 600
    jbe 1f
    lea rsi, [rsi + rdx - 600]
    mov edx, 600
1:  test rdx, rdx
    jz 2f
    cmp byte ptr [rsi + rdx - 1], 10
    jne 2f
    dec rdx
    jmp 1b
2:  lea rdi, [rip + tb]
    call sb_push
.Lcc_err:
    mov rdi, [rbx + LC_id]
    mov rsi, -32603
    mov rdx, [rip + tb + SB_ptr]
    mov rcx, [rip + tb + SB_len]
    call err_send
.Lcc_ret:
    EPILOGUE

.section .rodata
.Lk_jsonrpc: .asciz "jsonrpc"
.Lv_20: .asciz "2.0"
.Lk_id: .asciz "id"
.Lk_result: .asciz "result"
.Lk_error: .asciz "error"
.Lk_code: .asciz "code"
.Lk_message: .asciz "message"
.Lk_method: .asciz "method"
.Lk_params: .asciz "params"
.Lk_models: .asciz "models"
.Lk_current: .asciz "currentModelId"
.Lk_available: .asciz "availableModels"
.Lk_model_id: .asciz "modelId"
.Lk_name: .asciz "name"
.Lk_title: .asciz "title"
.Lk_cversion: .asciz "version"
.Lk_session_id: .asciz "sessionId"
.Lk_update: .asciz "update"
.Lk_session_update: .asciz "sessionUpdate"
.Lk_content: .asciz "content"
.Lk_type: .asciz "type"
.Lk_text: .asciz "text"
.Lk_cwd: .asciz "cwd"
.Lk_version: .asciz "protocolVersion"
.Lk_caps: .asciz "agentCapabilities"
.Lk_load_session: .asciz "loadSession"
.Lk_prompt_caps: .asciz "promptCapabilities"
.Lk_embedded: .asciz "embeddedContext"
.Lk_agent_info: .asciz "agentInfo"
.Lk_auth_methods: .asciz "authMethods"
.Lk_stop_reason: .asciz "stopReason"
.Lk_prompt: .asciz "prompt"
.Lk_resource: .asciz "resource"
.Lk_uri: .asciz "uri"
.Lk_role: .asciz "role"
.Lk_model: .asciz "model"
.Lk_stream: .asciz "stream"
.Lk_messages: .asciz "messages"
.Lk_choices: .asciz "choices"
.Lk_delta: .asciz "delta"
.Lk_reasoning_content: .asciz "reasoning_content"
.Lk_reasoning: .asciz "reasoning"
.Lm_update: .asciz "session/update"
.Lm_initialize: .asciz "initialize"
.Lm_new: .asciz "session/new"
.Lm_load: .asciz "session/load"
.Lm_resume: .asciz "session/resume"
.Lm_prompt: .asciz "session/prompt"
.Lm_cancel: .asciz "session/cancel"
.Lm_set_model: .asciz "session/set_model"
.Lv_text: .asciz "text"
.Lv_resource: .asciz "resource"
.Lv_resource_link: .asciz "resource_link"
.Lv_name: .asciz "flint-local"
.Lv_title: .asciz "Local model"
.Lv_cancelled: .asciz "cancelled"
.Lv_end_turn: .asciz "end_turn"
.Lv_system: .asciz "system"
.Lv_user: .asciz "user"
.Lv_assistant: .asciz "assistant"
.Lv_message: .asciz "agent_message_chunk"
.Lv_thought: .asciz "agent_thought_chunk"
.Lt_system: .asciz "You are a coding assistant inside the flint code editor. Answer in Markdown, with code in fenced blocks that name their language. Files and selections the user sends come as their path and their text."
.Lt_system_cwd: .asciz " The project's folder is "
.Lt_nl2: .asciz "\n\n"
.Lt_fence_open: .asciz "\n```\n"
.Lt_fence_close: .asciz "\n```\n"
.Lx_base: .asciz ".local-"
.Lx_json: .asciz ".json"
.Lx_cfg: .asciz ".cfg"
.Lcurl: .asciz "curl"
.Lc_k: .asciz "-K"
.Lc_url: .asciz "url = "
.Lc_path: .asciz "/chat/completions"
.Lc_fixed: .asciz "silent\nshow-error\nno-buffer\nrequest = \"POST\"\nheader = \"Content-Type: application/json\"\nheader = \"Accept: text/event-stream\"\nwrite-out = \"\\nHTTP %{http_code}\\n\"\n"
.Lc_header: .asciz "header = "
.Lc_bearer: .asciz "Authorization: Bearer "
.Lc_data: .asciz "data-binary = "
.Le_method: .asciz "Method not found"
.Le_busy: .asciz "A turn of this thread is running"
.Le_unset: .asciz "No local model is set up: give [agents] local_url and local_model (Settings > Agents)."
.Le_project: .asciz "Open a folder to talk to the local model."
.Le_file: .asciz "The request could not be written to the project's state folder."
.Le_curl: .asciz "curl was not found: the local model is reached with it."
.Le_spawn: .asciz "curl could not be started."
.Le_http: .asciz "The model's server answered HTTP "
.Le_colon: .asciz ": "
.Le_noanswer: .asciz "The model's server at "
.Le_noanswer2: .asciz " did not answer. "
