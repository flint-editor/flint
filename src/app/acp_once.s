# One request to the default agent with no thread: the commit message's draft (scm.s) and the editor's
# inline suggestions (ghostai.s) ask here. [ai] default_agent names the agent (acp_store.s's
# acp.NAME; none of that name: the first the config names). The request is the whole of an ACP
# conversation (agent_acp.s has the protocol): the program is started on agent_conn.s's pipes,
# initialize, session/new, one session/prompt; the agent_message_chunk updates of that session are
# the answer's text, the prompt's answer its end. Nothing of it is a row, a transcript or a listed
# session, and the agent may do nothing but write: flint offers no file or terminal capability, a
# permission request is answered cancelled, any other request -32601.
#
# A slot holds one request at a time (ONS_COMMIT, ONS_GHOST): a new one cancels the one that runs
# (session/cancel; its late answer and chunks are of another id and another session, and are
# dropped). A slot started with keep leaves its program running for the next request, each a session
# of its own, until ON_IDLE_MS without one; the others stop it with the answer.
#
# A program that is not installed is the ACP registry's to download (acpreg_auto), as a thread's
# start does: the slot says so (OS_DOWNLOAD, acp_once_label) and goes on when it is there.
#
#   acp_once_start(slot, ptr, len, cwd cstr or 0, keep) -> eax 1 under way, 0 failed (acp_once_text)
#   acp_once_state(slot) -> eax OS_*          acp_once_text(slot) -> rax ptr, rdx len (answer or why not)
#   acp_once_label(slot) -> rax cstr          acp_once_cancel(slot)
#   acp_once_title() -> rax cstr the default agent's name as the panel shows it
#   acp_once_tick(), acp_once_timeout()       acp_once_ctl: control.s (acp-once, print-acp-once)
.include "flint.inc"

.equ ON_ARGV, 32
.equ ON_TEXT_MAX, 1 << 18       # an answer longer than this is cut
.equ ON_WAIT_MS, 90000          # an answer that takes longer fails
.equ ON_IDLE_MS, 120000         # a kept program without a request stops
.equ ON_LINE_VALUES, 100000
.equ ON_LINE_DEPTH, 100

STRUCT
F ON_cn, CN_SIZE
F ON_state, 4
F ON_keep, 4
F ON_inited, 4                  # initialize was answered
F ON_tried, 4                   # the registry's download was asked for once for this request
F ON_id, 8                      # the last request's number
F ON_new_id, 8                  # the session/new this request waits for, 0 none
F ON_prompt_id, 8               # its session/prompt
F ON_deadline, 8
F ON_idle_at, 8
F ON_lseq, 8                    # acpreg_auto_label's count when the frame was asked for
F ON_prompt, SB_SIZE
F ON_text, SB_SIZE              # the answer; why there is none (OS_FAILED)
F ON_sid, SB_SIZE               # the session, a cstr
F ON_cwd, SB_SIZE               # a cstr
F ON_cmd, SB_SIZE               # the command line, split in place
F ON_agent, 64                  # the agent's name in the config
ENDSTRUCT ON_SIZE

.bss
.p2align 3
slots: .zero ON_SIZE * ONS_COUNT
ow: .zero SB_SIZE               # the message being written
.text

# slot(i) -> rax
slot:
    imul rax, rdi, ON_SIZE
    lea rcx, [rip + slots]
    add rax, rcx
    ret

# up(ON*) -> eax 1 while its program runs and takes messages
up:
    xor eax, eax
    cmp dword ptr [rdi + ON_cn + CN_state], CN_UP
    sete al
    ret

# agent() -> rax ACA* of the default agent, or 0 with none in the config
agent:
    push rbx
    mov rdi, [rip + cfg_default_agent]
    call acp_agent_named
    test rax, rax
    jnz 1f
    xor edi, edi
    call acp_agent_at
1:  pop rbx
    ret

# FN acp_once_title() -> rax cstr: the default agent as the panel names it ("Claude Agent")
FN acp_once_title
    push rbx
    call agent
    test rax, rax
    jz 1f
    mov rdi, [rax + ACA_name]
    call acp_agent_title
    pop rbx
    ret
1:  lea rax, [rip + .Lt_agent]
    pop rbx
    ret

# ---- writing ----

# head(ON*, method cstr, numbered) : ow is {"jsonrpc":"2.0",["id":N,]"method":M,"params":{
head:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    lea rdi, [rip + ow]
    call jw_begin
    lea rdi, [rip + ow]
    call jw_obj
    lea rdi, [rip + .Lk_jsonrpc]
    lea rsi, [rip + .Lv_two]
    call kc
    test r13d, r13d
    jz 1f
    inc qword ptr [rbx + ON_id]
    lea rdi, [rip + ow]
    lea rsi, [rip + .Lk_id]
    call jw_key
    lea rdi, [rip + ow]
    mov rsi, [rbx + ON_id]
    call jw_u64
1:  lea rdi, [rip + .Lk_method]
    mov rsi, r12
    call kc
    lea rdi, [rip + .Lk_params]
    call ko
    EPILOGUE

# kc(key cstr, value cstr), ko(key cstr): a string member; an object member, opened
kc:
    PROLOGUE
    mov r12, rsi
    mov rsi, rdi
    lea rdi, [rip + ow]
    call jw_key
    lea rdi, [rip + ow]
    mov rsi, r12
    call jw_cstr
    EPILOGUE
ko:
    PROLOGUE
    mov rsi, rdi
    lea rdi, [rip + ow]
    call jw_key
    lea rdi, [rip + ow]
    call jw_obj
    EPILOGUE

# send(ON*, closes) -> eax 1 written: that many objects closed, the line ended
send:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
1:  test r12d, r12d
    jz 2f
    lea rdi, [rip + ow]
    call jw_end_obj
    dec r12d
    jmp 1b
2:  lea rdi, [rip + ow]
    call jw_line
    lea rdi, [rbx + ON_cn]
    mov rsi, [rip + ow + SB_ptr]
    mov rdx, [rip + ow + SB_len]
    call conn_write
    EPILOGUE

# send_new(ON*): session/new for the request that waits
send_new:
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + .Lm_new]
    mov edx, 1
    call head
    mov rax, [rbx + ON_id]
    mov [rbx + ON_new_id], rax
    lea rdi, [rip + .Lk_cwd]
    mov rsi, [rbx + ON_cwd + SB_ptr]
    call kc
    lea rdi, [rip + ow]
    lea rsi, [rip + .Lk_mcp]
    call jw_key
    lea rdi, [rip + ow]
    call jw_arr
    lea rdi, [rip + ow]
    call jw_end_arr
    mov rdi, rbx
    mov esi, 2
    call send
    EPILOGUE

# send_prompt(ON*): session/prompt with the request's text
send_prompt:
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + .Lm_prompt]
    mov edx, 1
    call head
    mov rax, [rbx + ON_id]
    mov [rbx + ON_prompt_id], rax
    lea rdi, [rip + .Lk_sid]
    mov rsi, [rbx + ON_sid + SB_ptr]
    call kc
    lea rdi, [rip + ow]
    lea rsi, [rip + .Lk_prompt]
    call jw_key
    lea rdi, [rip + ow]
    call jw_arr
    lea rdi, [rip + ow]
    call jw_obj
    lea rdi, [rip + .Lk_type]
    lea rsi, [rip + .Lv_text]
    call kc
    lea rdi, [rip + ow]
    lea rsi, [rip + .Lv_text]
    call jw_key
    lea rdi, [rip + ow]
    mov rsi, [rbx + ON_prompt + SB_ptr]
    mov rdx, [rbx + ON_prompt + SB_len]
    call jw_str
    lea rdi, [rip + ow]
    call jw_end_obj
    lea rdi, [rip + ow]
    call jw_end_arr
    mov rdi, rbx
    mov esi, 2
    call send
    EPILOGUE

# drop(ON*): the request that runs is withdrawn: session/cancel when its prompt is out; a program
#   that is not kept stops
drop:
    PROLOGUE
    mov rbx, rdi
    cmp qword ptr [rbx + ON_prompt_id], 0
    je 1f
    mov rdi, rbx
    call up
    test eax, eax
    jz 1f
    mov rdi, rbx
    lea rsi, [rip + .Lm_cancel]
    xor edx, edx
    call head
    lea rdi, [rip + .Lk_sid]
    mov rsi, [rbx + ON_sid + SB_ptr]
    call kc
    mov rdi, rbx
    mov esi, 2
    call send
1:  mov qword ptr [rbx + ON_prompt_id], 0
    mov qword ptr [rbx + ON_new_id], 0
    lea rdi, [rbx + ON_sid]
    call sb_clear
    lea rdi, [rbx + ON_sid]
    xor esi, esi
    call sb_push_byte
    cmp dword ptr [rbx + ON_keep], 0
    jne 9f
    mov rdi, rbx
    call up
    test eax, eax
    jz 9f
    lea rdi, [rbx + ON_cn]
    call conn_stop
9:  EPILOGUE

# fail(ON*, cstr, ptr, len): the request failed: ON_text is the cstr (when not 0), then the bytes
fail:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov dword ptr [rbx + ON_keep], 0    # the program goes: the next request starts a fresh one
    mov rdi, rbx
    call drop
    lea rdi, [rbx + ON_text]
    call sb_clear
    test r12, r12
    jz 1f
    lea rdi, [rbx + ON_text]
    mov rsi, r12
    call sb_push_cstr
1:  test r13, r13
    jz 2f
    lea rdi, [rbx + ON_text]
    mov rsi, r13
    mov rdx, r14
    call sb_push
2:  mov dword ptr [rbx + ON_state], OS_FAILED
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# fail_agent(ON*, cstr): "TITLE" and the words
fail_agent:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    call acp_once_title
    mov rdi, rax
    mov r13, rax
    call strlen
    mov rdi, rbx
    xor esi, esi
    mov rdx, r13
    mov rcx, rax
    call fail
    lea rdi, [rbx + ON_text]
    mov rsi, r12
    call sb_push_cstr
    EPILOGUE

# ---- start ----

# spawn(ON*) -> eax 1 with the program started and initialize written, or its download under way;
#   0 failed. Locals: [rsp] argv, [rsp + 272] envp, [rsp + 280] the program's path, [rsp + 288] ACA*
spawn:
    PROLOGUE 304
    mov rbx, rdi
    call agent
    test rax, rax
    jz .Lsp_none
    mov [rsp + 288], rax
    mov rsi, [rax + ACA_name]   # its name, for the download's poll
    lea rdi, [rbx + ON_agent]
    xor ecx, ecx
1:  movzx eax, byte ptr [rsi + rcx]
    mov [rdi + rcx], al
    test eax, eax
    jz 2f
    inc ecx
    cmp ecx, 63
    jb 1b
    mov byte ptr [rdi + rcx], 0
2:  mov rax, [rsp + 288]      # flint's own agent for a local model (":local", acp_local.s): no program
    mov rcx, [rax + ACA_cmd]
    cmp byte ptr [rcx], ':'
    jne 21f
    lea rax, [rip + on_line]
    mov [rbx + ON_cn + CN_on_line], rax
    lea rax, [rip + on_close]
    mov [rbx + ON_cn + CN_on_close], rax
    mov [rbx + ON_cn + CN_ctx], rbx
    lea rdi, [rbx + ON_cn]
    call conn_open_local
    test eax, eax
    jz .Lsp_spawn
    or dword ptr [rbx + ON_cn + CN_flags], CNF_NOTHREAD
    jmp .Lsp_opened
21: lea rdi, [rbx + ON_cmd]     # the command line, split at blanks; "..." keeps them
    call sb_clear
    mov rax, [rsp + 288]
    lea rdi, [rbx + ON_cmd]
    mov rsi, [rax + ACA_cmd]
    call sb_push_cstr
    lea rdi, [rbx + ON_cmd]
    xor esi, esi
    call sb_push_byte
    mov r14, [rbx + ON_cmd + SB_ptr]
    xor r15d, r15d
3:  movzx eax, byte ptr [r14]
    test eax, eax
    jz 7f
    cmp eax, ' '
    ja 4f
    inc r14
    jmp 3b
4:  cmp r15d, ON_ARGV
    jae 7f
    mov ecx, ' '
    cmp eax, '"'
    jne 5f
    mov ecx, '"'
    inc r14
5:  mov [rsp + r15*8], r14
    inc r15d
6:  movzx eax, byte ptr [r14]
    test eax, eax
    jz 7f
    cmp eax, ecx
    je 61f
    cmp ecx, ' '
    jne 62f
    cmp eax, 9
    je 61f
62: inc r14
    jmp 6b
61: mov byte ptr [r14], 0
    inc r14
    jmp 3b
7:  mov qword ptr [rsp + r15*8], 0
    test r15d, r15d
    jz .Lsp_none
    xor edi, edi
    xor esi, esi
    xor edx, edx
    call uproc_env_make
    mov [rsp + 272], rax
    mov rdi, [rsp]
    mov rsi, rax
    call uproc_which
    mov [rsp + 280], rax
    test rax, rax
    jz .Lsp_missing
    mov [rsp], rax
    lea rax, [rip + on_line]
    mov [rbx + ON_cn + CN_on_line], rax
    lea rax, [rip + on_close]
    mov [rbx + ON_cn + CN_on_close], rax
    mov [rbx + ON_cn + CN_ctx], rbx
    mov rcx, [rbx + ON_cwd + SB_ptr]
    cmp byte ptr [rcx], 0
    jne 8f
    mov rcx, [rip + g_project]
8:  lea rdi, [rbx + ON_cn]
    lea rsi, [rsp]
    mov rdx, [rsp + 272]
    call conn_open
    mov r14d, eax
    mov rdi, [rsp + 272]
    call mem_free
    mov rdi, [rsp + 280]
    call mem_free
    test r14d, r14d
    jz .Lsp_spawn
.Lsp_opened:
    mov dword ptr [rbx + ON_inited], 0
    mov qword ptr [rbx + ON_id], 0
    mov rdi, rbx                # initialize: number 1
    lea rsi, [rip + .Lm_initialize]
    mov edx, 1
    call head
    lea rdi, [rip + ow]
    lea rsi, [rip + .Lk_version]
    call jw_key
    lea rdi, [rip + ow]
    mov esi, 1
    call jw_u64
    lea rdi, [rip + .Lk_client_caps]    # nothing: the agent only writes
    call ko
    lea rdi, [rip + ow]
    call jw_end_obj
    lea rdi, [rip + .Lk_client_info]
    call ko
    lea rdi, [rip + .Lk_name]
    lea rsi, [rip + .Lv_flint]
    call kc
    lea rdi, [rip + .Lk_title]
    lea rsi, [rip + .Lv_flint]
    call kc
    lea rdi, [rip + .Lk_cversion]
    lea rsi, [rip + flint_version]
    call kc
    mov rdi, rbx
    mov esi, 3
    call send
    mov eax, 1
    EPILOGUE
.Lsp_missing:
    mov rdi, [rsp + 272]
    call mem_free
    cmp dword ptr [rip + g_remote], 0
    jne 1f
    cmp dword ptr [rbx + ON_tried], 0
    jne 1f
    mov dword ptr [rbx + ON_tried], 1
    mov rax, [rsp + 288]
    mov rdi, [rax + ACA_name]
    mov rsi, [rsp]
    call acpreg_auto
    test eax, eax
    jz 1f
    mov dword ptr [rbx + ON_state], OS_DOWNLOAD
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
1:  mov rdi, [rsp]              # "PROGRAM is not installed."
    mov r12, rdi
    call strlen
    mov rdi, rbx
    xor esi, esi
    mov rdx, r12
    mov rcx, rax
    call fail
    lea rdi, [rbx + ON_text]
    lea rsi, [rip + .Lt_missing]
    call sb_push_cstr
    xor eax, eax
    EPILOGUE
.Lsp_spawn:
    mov rdi, rbx
    lea rsi, [rip + .Lt_spawn]
    call fail_agent
    xor eax, eax
    EPILOGUE
.Lsp_none:
    mov rdi, rbx
    lea rsi, [rip + .Lt_none]
    xor edx, edx
    xor ecx, ecx
    call fail
    xor eax, eax
    EPILOGUE

# FN acp_once_start(slot, ptr, len, cwd cstr or 0, keep) -> eax 1 under way, 0 failed
FN acp_once_start
    PROLOGUE 16
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15d, r8d
    call slot
    mov rbx, rax
    mov rdi, rbx
    call drop
    cmp dword ptr [rip + cfg_ai], 0     # [ai] enabled off: nothing is asked
    jne 77f
    lea rdi, [rbx + ON_text]
    call sb_clear
    mov rdi, rbx
    lea rsi, [rip + .Lai_off]
    xor edx, edx
    xor ecx, ecx
    call fail
    xor eax, eax
    jmp 9f
77: mov [rbx + ON_keep], r15d
    mov dword ptr [rbx + ON_tried], 0
    lea rdi, [rbx + ON_text]
    call sb_clear
    lea rdi, [rbx + ON_prompt]
    call sb_clear
    lea rdi, [rbx + ON_prompt]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rdi, [rbx + ON_cwd]
    call sb_clear
    test r14, r14
    jnz 1f
    mov r14, [rip + g_project]
    test r14, r14
    jz 2f
1:  lea rdi, [rbx + ON_cwd]
    mov rsi, r14
    call sb_push_cstr
2:  lea rdi, [rbx + ON_cwd]
    xor esi, esi
    call sb_push_byte
    call time_ms
    add rax, ON_WAIT_MS
    mov [rbx + ON_deadline], rax
    mov qword ptr [rbx + ON_idle_at], 0
    mov dword ptr [rbx + ON_state], OS_RUN
    mov dword ptr [rip + g_dirty], 1
    mov rdi, rbx
    call up
    test eax, eax
    jz 3f
    mov eax, 1
    cmp dword ptr [rbx + ON_inited], 0
    je 9f                       # initialize's answer sends it
    mov rdi, rbx
    call send_new
    mov eax, 1
    jmp 9f
3:  mov rdi, rbx
    call spawn
9:  EPILOGUE

# FN acp_once_cancel(slot): the request that runs is withdrawn; the slot is idle
FN acp_once_cancel
    PROLOGUE
    call slot
    mov rbx, rax
    cmp dword ptr [rbx + ON_state], OS_RUN
    jne 1f
    mov rdi, rbx
    call drop
    call time_ms
    add rax, ON_IDLE_MS
    mov [rbx + ON_idle_at], rax
1:  mov dword ptr [rbx + ON_state], OS_IDLE
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# FN acp_once_stop(): every request is withdrawn and the programs kept between requests end ([ai]
#   enabled turned off)
FN acp_once_stop
    PROLOGUE
    xor r12d, r12d
1:  mov edi, r12d
    call slot
    mov rbx, rax
    mov dword ptr [rbx + ON_keep], 0
    mov rdi, rbx
    call drop
    mov rdi, rbx
    call up
    test eax, eax
    jz 2f
    lea rdi, [rbx + ON_cn]
    call conn_stop
2:  mov dword ptr [rbx + ON_state], OS_IDLE
    inc r12d
    cmp r12d, ONS_COUNT
    jb 1b
    EPILOGUE

# FN acp_once_state(slot) -> eax OS_*
FN acp_once_state
    call slot
    mov eax, [rax + ON_state]
    ret

# FN acp_once_text(slot) -> rax ptr, rdx len: the answer (OS_DONE; what came so far, OS_RUN) or why
#   there is none (OS_FAILED)
FN acp_once_text
    call slot
    mov rdx, [rax + ON_text + SB_len]
    mov rax, [rax + ON_text + SB_ptr]
    ret

# FN acp_once_label(slot) -> rax cstr: what the wait is for while the agent's program is downloaded
FN acp_once_label
    push rbx
    call acpreg_auto_label
    pop rbx
    ret

# ---- the agent's lines ----

# done(ON*): the answer is whole
done:
    PROLOGUE
    mov rbx, rdi
    mov dword ptr [rbx + ON_state], OS_DONE
    mov dword ptr [rip + g_dirty], 1
    call time_ms
    add rax, ON_IDLE_MS
    mov [rbx + ON_idle_at], rax
    cmp dword ptr [rbx + ON_keep], 0
    jne 9f
    lea rdi, [rbx + ON_cn]
    call conn_stop
9:  EPILOGUE

# err_fail(ON*, error jv): an error answer: -32000 is a sign-in that is missing, else its message
err_fail:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, r12
    lea rsi, [rip + .Lk_code]
    call json_get
    mov rdi, rax
    call json_int
    cmp rax, -32000
    jne 1f
    mov rdi, rbx
    lea rsi, [rip + .Lt_signin]
    call fail_agent
    EPILOGUE
1:  mov rdi, r12
    lea rsi, [rip + .Lk_message]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jnz 2f
    mov rdi, rbx
    lea rsi, [rip + .Lt_refused]
    call fail_agent
    EPILOGUE
2:  mov rdi, rbx
    xor esi, esi
    mov rcx, rdx
    mov rdx, rax
    call fail
    EPILOGUE

# on_line(CN*, ptr, len): one message of the agent's
on_line:
    PROLOGUE 16
    mov rbx, [rdi + CN_ctx]
    mov rdi, rsi
    mov rsi, rdx
    mov edx, ON_LINE_VALUES
    mov ecx, ON_LINE_DEPTH
    call json_parse_lim
    test rax, rax
    jz 9f                       # not JSON (a log line)
    mov r14, rax
    mov rdi, r14
    lea rsi, [rip + .Lk_id]
    call json_get
    mov r15, rax
    mov rdi, r14
    lea rsi, [rip + .Lk_method]
    call json_get
    mov r12, rax
    mov rdi, rax
    call json_type
    cmp eax, JT_STR
    jne .Lol_answer
    mov rdi, r15
    call json_type
    cmp eax, JT_NUM
    je .Lol_request
    cmp eax, JT_STR
    je .Lol_request
    # a notification: the session's agent_message_chunk is the answer's next text
    cmp qword ptr [rbx + ON_prompt_id], 0
    je 9f
    mov rdi, r12
    lea rsi, [rip + .Lm_update]
    call json_is
    test eax, eax
    jz 9f
    mov rdi, r14
    lea rsi, [rip + .Lk_params]
    call json_get
    mov r13, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_sid]
    call json_get
    mov rdi, rax
    mov rsi, [rbx + ON_sid + SB_ptr]
    call json_is
    test eax, eax
    jz 9f
    mov rdi, r13
    lea rsi, [rip + .Lk_update]
    call json_get
    mov r13, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_supdate]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lv_chunk]
    call json_is
    test eax, eax
    jz 9f
    mov rdi, r13
    lea rsi, [rip + .Lk_content]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lv_text]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 9f
    mov rcx, [rbx + ON_text + SB_len]
    add rcx, rdx
    cmp rcx, ON_TEXT_MAX
    ja 9f
    lea rdi, [rbx + ON_text]
    mov rsi, rax
    call sb_push
    mov dword ptr [rip + g_dirty], 1
    jmp 9f
.Lol_request:
    # the agent asks: a permission is answered cancelled, anything else is not flint's here
    lea rdi, [rip + ow]
    call jw_begin
    lea rdi, [rip + ow]
    call jw_obj
    lea rdi, [rip + .Lk_jsonrpc]
    lea rsi, [rip + .Lv_two]
    call kc
    lea rdi, [rip + ow]
    lea rsi, [rip + .Lk_id]
    call jw_key
    lea rdi, [rip + ow]
    mov rsi, r15
    call jw_jv
    mov rdi, r12
    lea rsi, [rip + .Lm_permission]
    call json_is
    test eax, eax
    jz 1f
    lea rdi, [rip + .Lk_result]
    call ko
    lea rdi, [rip + .Lk_outcome]
    call ko
    lea rdi, [rip + .Lk_outcome]
    lea rsi, [rip + .Lv_cancelled]
    call kc
    mov rdi, rbx
    mov esi, 3
    call send
    jmp 9f
1:  lea rdi, [rip + .Lk_error]
    call ko
    lea rdi, [rip + ow]
    lea rsi, [rip + .Lk_code]
    call jw_key
    lea rdi, [rip + ow]
    mov rsi, -32601
    call jw_int
    lea rdi, [rip + .Lk_message]
    lea rsi, [rip + .Lv_nomethod]
    call kc
    mov rdi, rbx
    mov esi, 2
    call send
    jmp 9f
.Lol_answer:
    mov rdi, r15
    call json_type
    cmp eax, JT_NUM
    jne 9f
    mov rdi, r15
    call json_int
    mov r15, rax                # the request it answers
    mov rdi, r14
    lea rsi, [rip + .Lk_error]
    call json_get
    mov r13, rax                # its error, or 0
    cmp r15, 1
    jne 2f
    cmp dword ptr [rbx + ON_inited], 0
    jne 9f
    test r13, r13
    jnz .Lol_error
    mov dword ptr [rbx + ON_inited], 1
    cmp dword ptr [rbx + ON_state], OS_RUN
    jne 9f
    mov rdi, rbx
    call send_new
    jmp 9f
2:  cmp r15, [rbx + ON_new_id]
    jne 3f
    mov qword ptr [rbx + ON_new_id], 0
    test r13, r13
    jnz .Lol_error
    mov rdi, r14
    lea rsi, [rip + .Lk_result]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_sid]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz .Lol_nosid
    mov r12, rax
    mov r13, rdx
    lea rdi, [rbx + ON_sid]
    call sb_clear
    lea rdi, [rbx + ON_sid]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rdi, [rbx + ON_sid]
    xor esi, esi
    call sb_push_byte
    mov rdi, rbx
    call send_prompt
    jmp 9f
3:  cmp r15, [rbx + ON_prompt_id]
    jne 9f                      # a request that was withdrawn
    mov qword ptr [rbx + ON_prompt_id], 0
    test r13, r13
    jnz .Lol_error
    mov rdi, rbx
    call done
    jmp 9f
.Lol_nosid:
    mov rdi, rbx
    lea rsi, [rip + .Lt_refused]
    call fail_agent
    jmp 9f
.Lol_error:
    cmp dword ptr [rbx + ON_state], OS_RUN
    jne 9f
    mov rdi, rbx
    mov rsi, r13
    call err_fail
9:  EPILOGUE

# on_close(CN*, err): the program is gone: a request that waited for it failed
on_close:
    PROLOGUE
    mov rbx, [rdi + CN_ctx]
    mov dword ptr [rbx + ON_inited], 0
    mov qword ptr [rbx + ON_new_id], 0
    mov qword ptr [rbx + ON_prompt_id], 0
    cmp dword ptr [rbx + ON_state], OS_RUN
    jne 9f
    mov rdi, rbx
    lea rsi, [rip + .Lt_gone]
    call fail_agent
9:  EPILOGUE

# ---- the tick ----

# FN acp_once_tick(): a download that is over starts its request; a request past its time fails; a kept
#   program without a request stops
FN acp_once_tick
    PROLOGUE
    xor r12d, r12d
1:  cmp r12d, ONS_COUNT
    jae 9f
    mov edi, r12d
    call slot
    mov rbx, rax
    inc r12d
    mov eax, [rbx + ON_state]
    cmp eax, OS_DOWNLOAD
    jne 3f
    lea rdi, [rbx + ON_agent]
    call acpreg_auto_poll
    test eax, eax
    jnz 2f
    call acpreg_auto_label      # its words moved: a frame
    mov eax, edx
    cmp rax, [rbx + ON_lseq]
    je 1b
    mov [rbx + ON_lseq], rax
    mov dword ptr [rip + g_dirty], 1
    jmp 1b
2:  cmp eax, 2
    je 21f
    mov dword ptr [rbx + ON_state], OS_RUN
    mov rdi, rbx
    call spawn
    jmp 1b
21: call acpreg_auto_err
    mov rdi, rbx
    mov rsi, rax
    xor edx, edx
    xor ecx, ecx
    call fail
    jmp 1b
3:  cmp eax, OS_RUN
    jne 4f
    call time_ms
    cmp rax, [rbx + ON_deadline]
    jb 1b
    mov rdi, rbx
    lea rsi, [rip + .Lt_slow]
    call fail_agent
    jmp 1b
4:  cmp qword ptr [rbx + ON_idle_at], 0
    je 1b
    call time_ms
    cmp rax, [rbx + ON_idle_at]
    jb 1b
    mov qword ptr [rbx + ON_idle_at], 0
    mov rdi, rbx
    call up
    test eax, eax
    jz 1b
    lea rdi, [rbx + ON_cn]
    call conn_stop
    jmp 1b
9:  EPILOGUE

# FN acp_once_timeout() -> eax ms until a slot's next step, or -1
FN acp_once_timeout
    PROLOGUE
    mov r13, -1                 # the nearest time
    xor r12d, r12d
1:  cmp r12d, ONS_COUNT
    jae 5f
    mov edi, r12d
    call slot
    mov rbx, rax
    inc r12d
    xor ecx, ecx
    mov eax, [rbx + ON_state]
    cmp eax, OS_DOWNLOAD
    jne 2f
    call time_ms
    lea rcx, [rax + 200]
    jmp 4f
2:  cmp eax, OS_RUN
    jne 3f
    mov rcx, [rbx + ON_deadline]
    jmp 4f
3:  mov rcx, [rbx + ON_idle_at]
4:  test rcx, rcx
    jz 1b
    cmp rcx, r13
    jae 1b
    mov r13, rcx
    jmp 1b
5:  mov eax, -1
    cmp r13, -1
    je 9f
    call time_ms
    sub r13, rax
    jns 6f
    xor r13d, r13d
6:  mov eax, r13d
9:  EPILOGUE

# ---- control (control.s) ----

# c_start(out, rest, len): acp-once SLOT TEXT (\n in TEXT is a line break)
c_start:
    PROLOGUE
    mov r12, rsi
    mov r13, rdx
    test r13, r13
    jz 9f
    movzx ebx, byte ptr [r12]
    sub ebx, '0'
    cmp ebx, ONS_COUNT
    jae 9f
    add r12, 2
    sub r13, 2
    jns 1f
    xor r13d, r13d
1:  mov edi, ebx
    mov rsi, r12
    mov rdx, r13
    xor ecx, ecx
    xor r8d, r8d
    cmp ebx, ONS_GHOST
    sete r8b
    call acp_once_start
9:  xor eax, eax
    EPILOGUE

# c_cancel(out, rest, len): acp-once-cancel SLOT
c_cancel:
    PROLOGUE
    test rdx, rdx
    jz 9f
    movzx edi, byte ptr [rsi]
    sub edi, '0'
    cmp edi, ONS_COUNT
    jae 9f
    call acp_once_cancel
9:  xor eax, eax
    EPILOGUE

# c_print(out, rest, len): print-acp-once SLOT: "acp-once slot=N state=S up=0|1 text=TEXT" (a line
#   break in TEXT as \n)
c_print:
    PROLOGUE
    mov r14, rdi
    xor r12d, r12d
    test rdx, rdx
    jz 1f
    movzx r12d, byte ptr [rsi]
    sub r12d, '0'
    cmp r12d, ONS_COUNT
    jb 1f
    xor r12d, r12d
1:  mov edi, r12d
    call slot
    mov rbx, rax
    mov rdi, r14
    lea rsi, [rip + .Ld_slot]
    call sb_push_cstr
    mov rdi, r14
    mov rsi, r12
    call sb_push_u64
    mov rdi, r14
    lea rsi, [rip + .Ld_state]
    call sb_push_cstr
    mov rdi, r14
    mov esi, [rbx + ON_state]
    call sb_push_u64
    mov rdi, r14
    lea rsi, [rip + .Ld_up]
    call sb_push_cstr
    mov rdi, rbx
    call up
    mov rdi, r14
    mov esi, eax
    call sb_push_u64
    mov rdi, r14
    lea rsi, [rip + .Ld_text]
    call sb_push_cstr
    xor r13d, r13d
2:  cmp r13, [rbx + ON_text + SB_len]
    jae 4f
    mov rax, [rbx + ON_text + SB_ptr]
    movzx esi, byte ptr [rax + r13]
    inc r13
    cmp esi, 10
    jne 3f
    mov rdi, r14
    lea rsi, [rip + .Ld_nl]
    call sb_push_cstr
    jmp 2b
3:  mov rdi, r14
    call sb_push_byte
    jmp 2b
4:  mov rdi, r14
    mov esi, 10
    call sb_push_byte
    xor eax, eax
    EPILOGUE

.section .rodata
.p2align 3
.globl acp_once_ctl
acp_once_ctl:
    .quad .Lc_start, c_start
    .quad .Lc_cancel, c_cancel
    .quad .Lc_print, c_print
    .quad 0, 0
.Lc_start: .asciz "acp-once"
.Lai_off: .asciz "AI is off in Settings."
.Lc_cancel: .asciz "acp-once-cancel"
.Lc_print: .asciz "print-acp-once"
.Ld_slot: .asciz "acp-once slot="
.Ld_state: .asciz " state="
.Ld_up: .asciz " up="
.Ld_text: .asciz " text="
.Ld_nl: .asciz "\\n"
.Lk_jsonrpc: .asciz "jsonrpc"
.Lv_two: .asciz "2.0"
.Lk_id: .asciz "id"
.Lk_method: .asciz "method"
.Lk_params: .asciz "params"
.Lk_result: .asciz "result"
.Lk_error: .asciz "error"
.Lk_code: .asciz "code"
.Lk_message: .asciz "message"
.Lk_version: .asciz "protocolVersion"
.Lk_client_caps: .asciz "clientCapabilities"
.Lk_client_info: .asciz "clientInfo"
.Lk_name: .asciz "name"
.Lk_title: .asciz "title"
.Lk_cversion: .asciz "version"
.Lv_flint: .asciz "flint"
.Lk_cwd: .asciz "cwd"
.Lk_mcp: .asciz "mcpServers"
.Lk_sid: .asciz "sessionId"
.Lk_prompt: .asciz "prompt"
.Lk_type: .asciz "type"
.Lv_text: .asciz "text"
.Lk_update: .asciz "update"
.Lk_supdate: .asciz "sessionUpdate"
.Lv_chunk: .asciz "agent_message_chunk"
.Lk_content: .asciz "content"
.Lk_outcome: .asciz "outcome"
.Lv_cancelled: .asciz "cancelled"
.Lv_nomethod: .asciz "Method not found"
.Lm_initialize: .asciz "initialize"
.Lm_new: .asciz "session/new"
.Lm_prompt: .asciz "session/prompt"
.Lm_cancel: .asciz "session/cancel"
.Lm_update: .asciz "session/update"
.Lm_permission: .asciz "session/request_permission"
.Lt_agent: .asciz "The agent"
.Lt_none: .asciz "No agent is set up. Add one in the agents panel."
.Lt_missing: .asciz " is not installed."
.Lt_spawn: .asciz " could not be started."
.Lt_signin: .asciz " is not signed in."
.Lt_refused: .asciz " refused the request."
.Lt_gone: .asciz " stopped before it answered."
.Lt_slow: .asciz " took too long to answer."
