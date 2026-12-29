# The ACP driver (agent_drv.s's table for AS_kind AG_ACP): flint as a client of the Agent Client Protocol
# (agentclientprotocol.com, version 1). An agent is a program the config names ([agents] acp.NAME =
# command line, acp_store.s) that speaks JSON-RPC 2.0 on its standard input and output, a message a line;
# flint runs one a conversation on agent_conn.s's pipes, in the conversation's folder.
#
# A start: initialize {protocolVersion 1, clientCapabilities {fs {readTextFile, writeTextFile}}, clientInfo},
# then the session: session/new {cwd, mcpServers: []} for a new conversation; for one flint showed before,
# session/resume when the agent offers it, else session/load (the agent replays its history: those updates
# are not rows, flint's transcript has them), else a new session with a notice. Its answer is the handshake's
# end (ev_ready): the prompts that waited go. An error answer fails the start with the agent's words.
#
# A prompt is session/prompt {sessionId, prompt: [text, context...]}; until its answer the agent's
# session/update notifications are the turn's rows (acp_rows.s), each kept in the transcript (acp_store.s).
# The answer's stopReason ends the turn (cancelled: "Interrupted"). Stop is the session/cancel notification;
# the permission requests that wait are answered cancelled first, as the protocol asks.
#
# The agent's requests: session/request_permission is a card with a button per option, one at a time, the
# oldest first (AL_reqs); the answer is the option's id. elicitation/create (Claude's AskUserQuestion) is a
# question card (h_elicit). fs/read_text_file and fs/write_text_file read and
# write the project's files (an absolute path; a written file's text before the session's first change is
# kept: acp_changes.s). Any other request gets -32601, so the agent never waits for flint.
.include "flint.inc"

.equ LINE_VALUES, 1000000       # json_parse_lim's limits for one message
.equ LINE_DEPTH, 200
.equ TRIM_AT, 1 << 20           # a message above this gives the arena's big block back
.equ ARGV_MAX, 32
.equ OPTS_MAX, 16               # a permission card's buttons at most
.equ OA_INIT, 1                 # what an answer flint waits for answers (AL_out's act)
.equ OA_NEW, 2
.equ OA_LOAD, 3                 # session/load or session/resume
.equ OA_PROMPT, 4
.equ OA_OTHER, 5                # session/set_mode: nothing follows its answer
.equ OA_CFG, 6                  # session/set_config_option: its answer is the options again
.equ OA_AUTH, 7                 # authenticate: the session follows its answer
.equ OA_LIST, 8                 # session/list: the agent's own sessions (the Agent sessions tab, acp_list.s)
.equ ERR_AUTH, -32000

.bss
.p2align 3
cw: .zero SB_SIZE               # the message being written
tsb: .zero SB_SIZE              # a request's id as JSON text
asb: .zero SB_SIZE              # the command line, split in place
rsb: .zero SB_SIZE              # a text read for the agent, a report
model_tr: .zero 96               # shows_model's "NAME ›"
snb: .zero SB_SIZE              # a permission request's diff, as its card shows it
ksb: .zero SB_SIZE              # the Skills row's count (rsb holds the MCP row's)
dsb: .zero SB_SIZE              # a folder
czb: .zero 768                  # cz's three texts
noctx_now: .quad 0              # parts: the conversation is not about the project
eff_opts: .quad 0               # the thought levels' options while the lists are made (a parsed value)
mkey: .quad 0                   # the member that is a model's value ("value", or "modelId")
effort_sfx: .zero 48            # shows_effort's "(Level)"

.bss
.p2align 3
au_opts: .zero 8 * 8          # the sign-in card's options (ask_auth)
.text

# ---- small things ----

acp_none:
    xor eax, eax
    ret

acp_held:
    mov eax, HOLDER_NONE
    ret

acp_auth:
    mov eax, AUTH_IN
    ret

# FN acp_mode_auto(id cstr) -> eax 1 when the mode acts by itself (auto, bypass, yolo, dont ask): the mode menu
#   shows flint's one Auto in its place (agentpop.s, acp_auto.s)
FN acp_mode_auto
    sub rsp, 8
    call mode_hue
    add rsp, 8
    cmp eax, T_WARNING
    sete al
    movzx eax, al
    ret

# mode_hue(id cstr) -> eax the theme slot of a mode's dot: one that acts by itself (auto, bypass, yolo, dont
#   ask) the warning hue, one that only reads or plans (plan, ask, read) the info hue, one that edits (code,
#   edit, accept, write) the success hue, else the accent
mode_hue:
    PROLOGUE
    mov rbx, rdi
    lea r12, [rip + hue_tbl]
1:  mov rsi, [r12]
    test rsi, rsi
    jz 8f
    mov rdi, rbx
    call has_word
    test eax, eax
    jnz 2f
    add r12, 16
    jmp 1b
2:  mov eax, [r12 + 8]
    EPILOGUE
8:  mov eax, T_ACCENT
    EPILOGUE

# has_word(text cstr, word cstr lowercase) -> eax 1 when word is in text, case aside
has_word:
1:  xor ecx, ecx
2:  movzx eax, byte ptr [rsi + rcx]
    test eax, eax
    jz 7f                       # the whole word matched
    movzx edx, byte ptr [rdi + rcx]
    test edx, edx
    jz 8f                       # the text ended
    cmp edx, 'A'
    jb 3f
    cmp edx, 'Z'
    ja 3f
    or edx, 0x20
3:  cmp eax, edx
    jne 4f
    inc ecx
    jmp 2b
4:  cmp byte ptr [rdi], 0
    je 8f
    inc rdi
    jmp 1b
7:  mov eax, 1
    ret
8:  xor eax, eax
    ret

# jstr(obj, key) -> rax ptr, rdx len of a string member (0, 0 otherwise)
jstr:
    push rbx
    call json_get
    mov rdi, rax
    call json_str
    pop rbx
    ret

# w_kc(key cstr, value cstr): a string member into cw
w_kc:
    PROLOGUE
    mov r12, rsi
    mov rsi, rdi
    lea rdi, [rip + cw]
    call jw_key
    lea rdi, [rip + cw]
    mov rsi, r12
    call jw_cstr
    EPILOGUE

# w_kb(key cstr, value): a boolean member into cw
w_kb:
    PROLOGUE
    mov r12d, esi
    mov rsi, rdi
    lea rdi, [rip + cw]
    call jw_key
    lea rdi, [rip + cw]
    mov esi, r12d
    call jw_bool
    EPILOGUE

# w_ko(key cstr): a member that is an object, opened
w_ko:
    PROLOGUE
    mov rsi, rdi
    lea rdi, [rip + cw]
    call jw_key
    lea rdi, [rip + cw]
    call jw_obj
    EPILOGUE

# w_end(): an object closed
w_end:
    lea rdi, [rip + cw]
    jmp jw_end_obj

# out_add(AL*, act) -> rax the number of flint's next request, kept with what its answer is for
out_add:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13, [rbx + AL_next]
    inc qword ptr [rbx + AL_next]
    lea rdi, [rbx + AL_out]
    mov esi, 16
    call vec_push
    mov [rax], r13
    mov [rax + 8], r12
    mov rax, r13
    EPILOGUE

# out_take(AL*, n) -> eax what the answer to request n is for (OA_*), 0 when flint waits for none
out_take:
    xor eax, eax
    xor ecx, ecx
1:  cmp rcx, [rdi + AL_out + VEC_len]
    jae 9f
    mov rdx, rcx
    shl rdx, 4
    add rdx, [rdi + AL_out + VEC_ptr]
    cmp [rdx], rsi
    je 2f
    inc rcx
    jmp 1b
2:  mov eax, [rdx + 8]
    mov rcx, [rdi + AL_out + VEC_len]   # the last slot takes its place
    dec rcx
    mov [rdi + AL_out + VEC_len], rcx
    shl rcx, 4
    add rcx, [rdi + AL_out + VEC_ptr]
    mov r8, [rcx]
    mov [rdx], r8
    mov r8, [rcx + 8]
    mov [rdx + 8], r8
9:  ret

# head(method cstr): cw is {"jsonrpc":"2.0", then (rsi != 0) "id":N, then "method":M,"params":{
head:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    lea rdi, [rip + cw]
    call jw_begin
    lea rdi, [rip + cw]
    call jw_obj
    lea rdi, [rip + .Lk_jsonrpc]
    lea rsi, [rip + .Lv_two]
    call w_kc
    test r13, r13
    jz 1f
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_id]
    call jw_key
    lea rdi, [rip + cw]
    mov rsi, r13
    call jw_u64
1:  lea rdi, [rip + .Lk_method]
    mov rsi, r12
    call w_kc
    lea rdi, [rip + .Lk_params]
    call w_ko
    EPILOGUE

# req(AL*, method cstr, act): a request of flint's begun (its number in AL_out)
req:
    PROLOGUE
    mov r12, rsi
    mov esi, edx
    call out_add
    mov rdi, r12
    mov rsi, rax
    call head
    EPILOGUE

# send(AL*) -> eax 1 written: the open member and the message closed, as one line
send:
    PROLOGUE
    mov rbx, rdi
    call w_end
    call w_end
    lea rdi, [rip + cw]
    call jw_line
    lea rdi, [rbx + AL_cn]
    mov rsi, [rip + cw + SB_ptr]
    mov rdx, [rip + cw + SB_len]
    call conn_write
    mov r12d, eax
    cmp qword ptr [rip + cw + SB_cap], 1 << 20
    jbe 1f
    lea rdi, [rip + cw]
    call sb_free
1:  mov eax, r12d
    EPILOGUE

# req_send(AL*) -> eax 1 written; one the connection refused takes its number back out of AL_out
req_send:
    PROLOGUE
    mov rbx, rdi
    call send
    test eax, eax
    jnz 9f
    cmp qword ptr [rbx + AL_out + VEC_len], 0
    je 9f
    dec qword ptr [rbx + AL_out + VEC_len]
9:  EPILOGUE

# id_keep(id jv): tsb is the request's id as it came
id_keep:
    PROLOGUE
    mov r12, rdi
    lea rdi, [rip + tsb]
    call jw_begin
    lea rdi, [rip + tsb]
    mov rsi, r12
    call jw_jv
    EPILOGUE

# answer(member cstr): cw is {"jsonrpc":"2.0","id":ID (tsb),MEMBER:{  ("result" or "error")
answer:
    PROLOGUE
    mov r12, rdi
    lea rdi, [rip + cw]
    call jw_begin
    lea rdi, [rip + cw]
    call jw_obj
    lea rdi, [rip + .Lk_jsonrpc]
    lea rsi, [rip + .Lv_two]
    call w_kc
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_id]
    call jw_key
    lea rdi, [rip + cw]
    mov rsi, [rip + tsb + SB_ptr]
    mov rdx, [rip + tsb + SB_len]
    call jw_rawn
    mov rdi, r12
    call w_ko
    EPILOGUE

# refuse(AL*, code, message cstr): an error answer to the request whose id tsb holds
refuse:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rdi, [rip + .Lk_error]
    call answer
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_code]
    call jw_key
    lea rdi, [rip + cw]
    mov rsi, r12
    call jw_int
    lea rdi, [rip + .Lk_message]
    mov rsi, r13
    call w_kc
    mov rdi, rbx
    call send
    EPILOGUE

# w_sid(AL*): "sessionId":ID into cw
w_sid:
    mov rax, [rdi + AL_as]
    mov rax, [rax + AS_acp]
    mov rsi, [rax + ACS_sid]
    test rsi, rsi
    jnz 1f
    lea rsi, [rip + .Lempty]
1:  lea rdi, [rip + .Lk_session_id]
    jmp w_kc

# w_cwd(AL*): "cwd":FOLDER,"mcpServers":[...] into cw: the conversation's folder, else the project, else "/"
#   (a conversation that is not about the project: an empty folder of flint's state); the MCP servers that
#   are on for it (acp_mcp.s): a command line as a stdio server, an http(s) URL as an http one when the
#   agent takes those
w_cwd:
    PROLOGUE
    mov rbx, rdi
    mov r12, [rbx + AL_as]
    mov r13, [r12 + AS_acp]
    mov rdi, r12
    lea rsi, [rip + .Lo_noctx]
    call acp_opt_has
    test eax, eax
    jz 0f
    lea rdi, [rip + dsb]
    call sb_clear
    lea rdi, [rip + .Lchat_suffix]
    call session_project_file
    test rax, rax
    jz 0f
    lea rdi, [rip + dsb]
    mov rsi, rax
    call sb_push_cstr
    lea rdi, [rip + dsb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + dsb + SB_ptr]
    call mkdir_p
    mov rsi, [rip + dsb + SB_ptr]
    jmp 1f
0:  mov rsi, [r12 + AS_cwd]
    test rsi, rsi
    jnz 1f
    mov rsi, [rip + g_project]
    test rsi, rsi
    jnz 1f
    lea rsi, [rip + .Lslash]
1:  lea rdi, [rip + .Lk_cwd]
    call w_kc
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_mcp]
    call jw_key
    lea rdi, [rip + cw]
    call jw_arr
    call w_editor               # the editor's own tools first (edmcp.s)
    xor r14d, r14d
2:  call acp_mcp_count
    cmp r14, rax
    jae 8f
    mov rdi, r12
    mov rsi, r14
    call acp_mcp_on
    mov rdi, r14
    inc r14
    test eax, eax
    jz 2b
    call acp_mcp_at
    mov r15, rax
    mov rax, [r15 + MCS_env]
    mov [rip + w_env], rax
    mov rdi, [r15 + MCS_cmd]
    call strlen
    mov rdi, [r15 + MCS_cmd]
    mov rsi, rax
    lea rdx, [rip + .Lhttp]
    mov ecx, 4
    call str_starts
    test eax, eax
    jz 4f
    test dword ptr [r13 + ACS_caps], ACC_MCP_HTTP
    jz 2b                       # the agent takes no http servers: left out
    lea rdi, [rip + cw]
    call jw_obj
    lea rdi, [rip + .Lk_type]
    lea rsi, [rip + .Lhttp]
    call w_kc
    lea rdi, [rip + .Lk_name]
    mov rsi, [r15 + MCS_name]
    call w_kc
    lea rdi, [rip + .Lk_url]
    mov rsi, [r15 + MCS_cmd]
    call w_kc
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_headers]
    call jw_key
    lea rdi, [rip + cw]
    call jw_arr
    call w_pairs                # its variables, as headers
    lea rdi, [rip + cw]
    call jw_end_arr
    call w_end
    jmp 2b
4:  lea rdi, [rip + cw]         # a command line: its first word the command, the rest its arguments
    call jw_obj
    lea rdi, [rip + .Lk_name]
    mov rsi, [r15 + MCS_name]
    call w_kc
    mov r15, [r15 + MCS_cmd]
    mov rdi, r15
    call word_end
    push rax
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_command]
    call jw_key
    pop rdx
    push rdx
    sub rdx, r15
    lea rdi, [rip + cw]
    mov rsi, r15
    call jw_str
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_args]
    call jw_key
    lea rdi, [rip + cw]
    call jw_arr
    pop r15
5:  cmp byte ptr [r15], ' '
    jne 6f
    inc r15
    jmp 5b
6:  cmp byte ptr [r15], 0
    je 7f
    mov rdi, r15
    call word_end
    push rax
    mov rdx, rax
    sub rdx, r15
    lea rdi, [rip + cw]
    mov rsi, r15
    call jw_str
    pop r15
    jmp 5b
7:  lea rdi, [rip + cw]
    call jw_end_arr
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_env]
    call jw_key
    lea rdi, [rip + cw]
    call jw_arr
    call w_pairs
    lea rdi, [rip + cw]
    call jw_end_arr
    call w_end
    jmp 2b
8:  lea rdi, [rip + cw]
    call jw_end_arr
    EPILOGUE

# w_editor(): (r13 ACS*) the editor's MCP server, {"type":"http","name":"flint","url":…,"headers":[{"name":
#   "Authorization","value":"Bearer …"}]}, into cw when the agent takes http servers and it listens
w_editor:
    PROLOGUE
    test dword ptr [r13 + ACS_caps], ACC_MCP_HTTP
    jz 9f
    lea rdi, [rip + esb]
    call sb_clear
    lea rdi, [rip + esb]
    call edmcp_url
    test eax, eax
    jz 9f
    lea rdi, [rip + esb]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + cw]
    call jw_obj
    lea rdi, [rip + .Lk_type]
    lea rsi, [rip + .Lhttp]
    call w_kc
    lea rdi, [rip + .Lk_name]
    lea rsi, [rip + .Lv_flint]
    call w_kc
    lea rdi, [rip + .Lk_url]
    mov rsi, [rip + esb + SB_ptr]
    call w_kc
    lea rdi, [rip + esb]
    call sb_clear
    lea rdi, [rip + esb]
    call edmcp_auth
    lea rdi, [rip + esb]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_headers]
    call jw_key
    lea rdi, [rip + cw]
    call jw_arr
    lea rdi, [rip + cw]
    call jw_obj
    lea rdi, [rip + .Lk_name]
    lea rsi, [rip + .Lv_authorization]
    call w_kc
    lea rdi, [rip + .Lk_value]
    mov rsi, [rip + esb + SB_ptr]
    call w_kc
    call w_end
    lea rdi, [rip + cw]
    call jw_end_arr
    call w_end
9:  EPILOGUE

# word_end(cstr) -> rax the first blank or the end
# w_pairs(): w_env's NAME=value lines as {"name":NAME,"value":VALUE} objects into cw (an env's, or headers)
w_pairs:
    PROLOGUE
    mov rbx, [rip + w_env]
    test rbx, rbx
    jz 9f
    mov rdi, rbx
    call strlen
    lea r12, [rbx + rax]
1:  mov rdi, rbx
    mov rsi, r12
    call acp_env_line
    test rax, rax
    jz 9f
    mov rbx, rax
    lea rdi, [rip + cw]
    call jw_obj
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_name]
    call jw_key
    lea rdi, [rip + cw]
    mov rsi, [rip + acp_env_k]
    mov rdx, [rip + acp_env_kl]
    call jw_str
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_value]
    call jw_key
    lea rdi, [rip + cw]
    mov rsi, [rip + acp_env_v]
    mov rdx, [rip + acp_env_vl]
    call jw_str
    call w_end
    jmp 1b
9:  EPILOGUE

.bss
.p2align 3
w_env: .quad 0                  # w_cwd: the server's variables (MCS_env)
esb: .zero SB_SIZE              # w_editor: the editor server's address, its token
.text

word_end:
    mov rax, rdi
1:  movzx ecx, byte ptr [rax]
    test ecx, ecx
    jz 2f
    cmp ecx, ' '
    je 2f
    inc rax
    jmp 1b
2:  ret

# ---- start ----

# acp_start(AL*) -> eax 1 with the agent started and initialize written, 0 with AL_report saying why. Locals:
#   [rsp] argv (ARGV_MAX + 2 slots), [rsp + 272] envp, [rsp + 280] the program's path, [rsp + 288] the agent
acp_start:
    PROLOGUE 304
    mov rbx, rdi
    mov r12, [rbx + AL_as]
    lea rdi, [rbx + AL_report]
    call sb_clear
    mov r13, [r12 + AS_acp]
    test r13, r13
    jz .Ls_noagent
    mov rdi, [r13 + ACS_agent]
    call acp_agent_named
    test rax, rax
    jz .Ls_noagent
    mov [rsp + 288], rax
    mov rcx, [rax + ACA_cmd]    # flint's own agent for a local model (":local", acp_local.s): no program
    cmp byte ptr [rcx], ':'
    jne 0f
    lea rax, [rip + acp_line]
    mov [rbx + AL_cn + CN_on_line], rax
    lea rax, [rip + acp_close]
    mov [rbx + AL_cn + CN_on_close], rax
    mov [rbx + AL_cn + CN_ctx], rbx
    lea rdi, [rbx + AL_cn]
    call conn_open_local
    test eax, eax
    jz .Ls_spawn
    jmp .Ls_opened
0:  lea rdi, [rip + asb]        # the command line, split at blanks; "..." keeps them
    call sb_clear
    mov rax, [rsp + 288]
    lea rdi, [rip + asb]
    mov rsi, [rax + ACA_cmd]
    call sb_push_cstr
    lea rdi, [rip + asb]
    xor esi, esi
    call sb_push_byte
    mov r14, [rip + asb + SB_ptr]
    xor r15d, r15d              # words
1:  movzx eax, byte ptr [r14]
    test eax, eax
    jz 5f
    cmp eax, ' '
    ja 2f
    inc r14
    jmp 1b
2:  cmp r15d, ARGV_MAX
    jae 5f
    mov ecx, ' '                # what ends the word
    cmp eax, '"'
    jne 3f
    mov ecx, '"'
    inc r14
3:  mov [rsp + r15*8], r14
    inc r15d
4:  movzx eax, byte ptr [r14]
    test eax, eax
    jz 5f
    cmp eax, ecx
    je 41f
    cmp ecx, ' '                # a tab ends a word too
    jne 42f
    cmp eax, 9
    je 41f
42: inc r14
    jmp 4b
41: mov byte ptr [r14], 0
    inc r14
    jmp 1b
5:  mov qword ptr [rsp + r15*8], 0
    test r15d, r15d
    jz .Ls_noagent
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
    jz .Ls_missing
    mov [rsp], rax
    lea rax, [rip + acp_line]
    mov [rbx + AL_cn + CN_on_line], rax
    lea rax, [rip + acp_close]
    mov [rbx + AL_cn + CN_on_close], rax
    mov [rbx + AL_cn + CN_ctx], rbx
    mov rcx, [r12 + AS_cwd]
    test rcx, rcx
    jnz 6f
    mov rcx, [rip + g_project]
6:  lea rdi, [rbx + AL_cn]
    lea rsi, [rsp]
    mov rdx, [rsp + 272]
    call conn_open
    mov r14d, eax
    mov rdi, [rsp + 272]
    call mem_free
    mov rdi, [rsp + 280]
    call mem_free
    test r14d, r14d
    jz .Ls_spawn
.Ls_opened:
    mov qword ptr [rbx + AL_turns], 0
    mov qword ptr [rbx + AL_out + VEC_len], 0
    mov qword ptr [rbx + AL_next], 1
    and dword ptr [r13 + ACS_flags], ~ACSF_REPLAY
    mov dword ptr [r13 + ACS_caps], 0
    mov rdi, rbx                # initialize; nothing else goes until it is answered
    lea rsi, [rip + .Lm_initialize]
    mov edx, OA_INIT
    call req
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_version]
    call jw_key
    lea rdi, [rip + cw]
    mov esi, 1
    call jw_u64
    lea rdi, [rip + .Lk_client_caps]
    call w_ko
    lea rdi, [rip + .Lk_fs]
    call w_ko
    lea rdi, [rip + .Lk_read_text]
    mov esi, 1
    call w_kb
    lea rdi, [rip + .Lk_write_text]
    mov esi, 1
    call w_kb
    call w_end                  # fs
    lea rdi, [rip + .Lk_terminal]
    xor esi, esi
    call w_kb
    lea rdi, [rip + .Lk_cmeta]  # a command's output as it runs (acp_rows.s's term_meta)
    call w_ko
    lea rdi, [rip + .Lk_tout]
    mov esi, 1
    call w_kb
    lea rdi, [rip + .Lk_tdelta]
    mov esi, 1
    call w_kb
    call w_end                  # _meta
    lea rdi, [rip + .Lk_elicitation]    # the agent's questions (h_elicit)
    call w_ko
    lea rdi, [rip + .Lv_form]
    call w_ko
    call w_end
    call w_end
    lea rdi, [rip + .Lk_session]        # notices (acp_rows.s)
    call w_ko
    lea rdi, [rip + .Lk_notices]
    call w_ko
    call w_end
    call w_end
    call w_end                  # clientCapabilities
    lea rdi, [rip + .Lk_client_info]
    call w_ko
    lea rdi, [rip + .Lk_name]
    lea rsi, [rip + .Lv_flint]
    call w_kc
    lea rdi, [rip + .Lk_title]
    lea rsi, [rip + .Lv_flint]
    call w_kc
    lea rdi, [rip + .Lk_cversion]
    lea rsi, [rip + flint_version]
    call w_kc
    call w_end                  # clientInfo
    mov rdi, rbx
    call req_send
    mov eax, 1
    EPILOGUE
.Ls_spawn:
    lea rsi, [rip + .Lr_spawn]
    cmp dword ptr [rbx + AL_cn + CN_err], CN_E_GUARD
    jne 7f
    lea rsi, [rip + .Lr_busy]
7:  lea rdi, [rbx + AL_report]
    call sb_push_cstr
    xor eax, eax
    EPILOGUE
.Ls_missing:
    mov rdi, [rsp + 272]
    call mem_free
    cmp dword ptr [rip + g_remote], 0   # (a remote window's agent runs on its host: nothing to download here)
    jne 1f
    mov rax, [rsp + 288]        # the ACP registry's download of it, when it has one: the start waits for
    mov rdi, [rax + ACA_name]   #   it (the tick: agent_drv.s's dl_tick), and goes again with the command
    mov rsi, [rsp]              #   the download's
    call acpreg_auto
    test eax, eax
    jz 1f
    or dword ptr [rbx + AL_flags], ALF_DLWAIT
    mov eax, 1
    EPILOGUE
1:  lea rdi, [rbx + AL_report]
    mov rsi, [rsp]
    call sb_push_cstr
    lea rdi, [rbx + AL_report]
    lea rsi, [rip + .Lt_missing]
    call sb_push_cstr
    mov rax, [rsp + 288]
    lea rdi, [rbx + AL_report]
    mov rsi, [rax + ACA_name]
    call sb_push_cstr
    lea rdi, [rbx + AL_report]
    lea rsi, [rip + .Lr_missing2]
    call sb_push_cstr
    xor eax, eax
    EPILOGUE
.Ls_noagent:
    lea rdi, [rbx + AL_report]
    lea rsi, [rip + .Lr_noagent]
    call sb_push_cstr
    xor eax, eax
    EPILOGUE

# session(AL*): after initialize's answer: the session is made, resumed or loaded
session:
    PROLOGUE
    mov rbx, rdi
    mov r12, [rbx + AL_as]
    mov r13, [r12 + AS_acp]
    cmp qword ptr [r13 + ACS_sid], 0
    je 3f
    lea r14, [rip + .Lm_resume]
    test dword ptr [r13 + ACS_caps], ACC_RESUME
    jnz 1f
    test dword ptr [r13 + ACS_caps], ACC_LOAD
    jz 2f
    lea r14, [rip + .Lm_load]
    test dword ptr [r13 + ACS_flags], ACSF_IMPORT   # an imported one: its history is new to flint, rows
    jnz 1f
    or dword ptr [r13 + ACS_flags], ACSF_REPLAY
1:  mov rdi, rbx
    mov rsi, r14
    mov edx, OA_LOAD
    call req
    mov rdi, rbx
    call w_sid
    mov rdi, rbx
    call w_cwd
    mov rdi, rbx
    call req_send
    EPILOGUE
2:  lea rdi, [rip + .Ln_fresh]  # it cannot go on with a session: a new one, said so
    call strlen
    mov rdi, r12
    mov esi, R_INFO
    lea rdx, [rip + .Ln_fresh]
    mov rcx, rax
    xor r8d, r8d
    call agents_msg_add
3:  mov rdi, rbx
    lea rsi, [rip + .Lm_new]
    mov edx, OA_NEW
    call req
    mov rdi, rbx
    call w_cwd
    mov rdi, rbx
    call req_send
    EPILOGUE

# ---- prompts ----

# tblock(ptr, len): {"type":"text","text":T} into cw
tblock:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    lea rdi, [rip + cw]
    call jw_obj
    lea rdi, [rip + .Lk_type]
    lea rsi, [rip + .Lv_text]
    call w_kc
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lv_text]
    call jw_key
    lea rdi, [rip + cw]
    mov rsi, r12
    mov rdx, r13
    call jw_str
    call w_end
    EPILOGUE

# fenced(MP*): its text after what rsb holds, in a code fence (nothing without text)
fenced:
    PROLOGUE
    mov rbx, rdi
    cmp qword ptr [rbx + MP_data], 0
    je 9f
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Lp_fence]
    call sb_push_cstr
    lea rdi, [rip + rsb]
    mov rsi, [rbx + MP_data]
    mov rdx, [rbx + MP_len]
    call sb_push
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Lp_fence_end]
    call sb_push_cstr
9:  EPILOGUE

# parts(AL*, AP* or 0): a message's parts (agentatt.s) as content blocks before the prompt's text, in their
#   order: a comment left in the editor (agentcomment.s), the editor's selection, a text file, a terminal's
#   text and a long paste as text blocks; the open file as a resource_link; an image as an image block when
#   the agent takes images (promptCapabilities.image). A PDF is not sent: the protocol has no block for it
parts:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    test r12, r12
    jz 9f
    mov rax, [rbx + AL_as]
    mov r15, [rax + AS_acp]
    mov rdi, rax                # a conversation that is not about the project sends nothing of the editor's
    lea rsi, [rip + .Lo_noctx]
    call acp_opt_has
    mov [rip + noctx_now], eax
    xor r13d, r13d
1:  cmp r13, [r12 + AP_parts + VEC_len]
    jae 9f
    imul r14, r13, MP_SIZE
    add r14, [r12 + AP_parts + VEC_ptr]
    inc r13
    lea rdi, [rip + rsb]
    call sb_clear
    mov eax, [r14 + MP_kind]
    cmp dword ptr [rip + noctx_now], 0
    je 11f
    cmp eax, MPK_OPENFILE
    je 1b
    cmp eax, MPK_SELECTION
    je 1b
11: cmp eax, MPK_OPENFILE
    je .Lpt_link
    cmp eax, MPK_IMAGE
    je .Lpt_image
    cmp eax, MPK_PDF
    je 1b
    cmp eax, MPK_PASTE          # a long paste: the prompt's text holds it already
    je 1b
    cmp eax, MPK_COMMENT
    jne 2f
    lea rdi, [rip + rsb]
    mov rsi, r14
    call agcomment_text
    jmp 8f
2:  cmp eax, MPK_SELECTION
    jne 3f
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Lp_sel]
    call sb_push_cstr
    lea rdi, [rip + rsb]
    mov esi, [r14 + MP_l0]
    call sb_push_u64
    lea rdi, [rip + rsb]
    mov esi, '-'
    call sb_push_byte
    lea rdi, [rip + rsb]
    mov esi, [r14 + MP_l1]
    call sb_push_u64
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Lp_of]
    call sb_push_cstr
    jmp 5f
3:  cmp eax, MPK_TERMINAL
    jne 4f
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Lp_term]
    call sb_push_cstr
    lea rdi, [rip + rsb]
    mov rsi, [r14 + MP_name]
    call sb_push_cstr
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Lp_term2]
    call sb_push_cstr
    mov rsi, [r14 + MP_data]
    test rsi, rsi
    jz 31f
    lea rdi, [rip + rsb]
    mov rdx, [r14 + MP_len]
    call sb_push
31: lea rdi, [rip + rsb]
    lea rsi, [rip + .Lp_term3]
    call sb_push_cstr
    jmp 8f
4:  lea rdi, [rip + rsb]        # a text file, a paste: its name, its path, its text
    mov rsi, [r14 + MP_name]
    call sb_push_cstr
    cmp qword ptr [r14 + MP_path], 0
    je 6f
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Lp_at]
    call sb_push_cstr
5:  mov rsi, [r14 + MP_path]
    test rsi, rsi
    jz 6f
    lea rdi, [rip + rsb]
    call sb_push_cstr
6:  lea rdi, [rip + rsb]
    mov esi, ':'
    call sb_push_byte
    mov rdi, r14
    call fenced
8:  mov rdi, [rip + rsb + SB_ptr]
    mov rsi, [rip + rsb + SB_len]
    call tblock
    jmp 1b
.Lpt_link:
    cmp qword ptr [r14 + MP_path], 0
    je 1b
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Lp_file]
    call sb_push_cstr
    lea rdi, [rip + rsb]
    mov rsi, [r14 + MP_path]
    call sb_push_cstr
    lea rdi, [rip + rsb]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + cw]
    call jw_obj
    lea rdi, [rip + .Lk_type]
    lea rsi, [rip + .Lv_link]
    call w_kc
    lea rdi, [rip + .Lk_uri]
    mov rsi, [rip + rsb + SB_ptr]
    call w_kc
    lea rdi, [rip + .Lk_name]
    mov rsi, [r14 + MP_name]
    call w_kc
    call w_end
    jmp 1b
.Lpt_image:
    test dword ptr [r15 + ACS_caps], ACC_IMAGE
    jz 1b
    cmp qword ptr [r14 + MP_data], 0
    je 1b
    cmp qword ptr [r14 + MP_mime], 0
    je 1b
    lea rdi, [rip + cw]
    call jw_obj
    lea rdi, [rip + .Lk_type]
    lea rsi, [rip + .Lv_image]
    call w_kc
    lea rdi, [rip + .Lk_mime]
    mov rsi, [r14 + MP_mime]
    call w_kc
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_data]
    call jw_key
    lea rdi, [rip + cw]         # base64 needs no escaping
    lea rsi, [rip + .Lquote]
    mov edx, 1
    call jw_rawn
    lea rdi, [rip + cw]
    mov rsi, [r14 + MP_data]
    mov rdx, [r14 + MP_len]
    call b64_encode
    lea rdi, [rip + cw]
    mov esi, '"'
    call sb_push_byte
    call w_end
    jmp 1b
9:  EPILOGUE

# acp_send(AL*, ptr, len, uuid cstr or 0, AP* or 0) -> eax 1 written: session/prompt with the message's parts
#   (parts) and its text; the prompt is in the transcript with its parts' chips, the conversation has its
#   title from its first one
acp_send:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r15, r8
    mov r14, [rbx + AL_as]
    mov rdi, rbx
    lea rsi, [rip + .Lm_prompt]
    mov edx, OA_PROMPT
    call req
    mov rdi, rbx
    call w_sid
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_prompt]
    call jw_key
    lea rdi, [rip + cw]
    call jw_arr
    mov rdi, rbx
    mov rsi, r15
    call parts
    mov rdi, r14                # the skills that are off for it (acp_skills.s)
    call acp_skills_note
    test rdx, rdx
    jz 1f
    mov rdi, rax
    mov rsi, rdx
    call tblock
1:  test r13, r13              # no text (only parts: comments, files): no empty block after them
    jz 2f
    mov rdi, r12
    mov rsi, r13
    call tblock
2:  lea rdi, [rip + cw]
    call jw_end_arr
    mov rdi, rbx
    call req_send
    test eax, eax
    jz 9f
    xor eax, eax                # the write broke the connection (its close ran): not sent
    cmp dword ptr [rbx + AL_cn + CN_state], CN_UP
    jne 9f
    inc qword ptr [rbx + AL_turns]
    and dword ptr [rbx + AL_flags], ~ALF_TURNERR
    mov rdi, r14                # what git calls changed as the turn begins (acp_changes.s)
    call acp_changes_turn_start
    mov rdi, r14                # the changed files' text as the turn begins (acp_turns.s)
    call acp_turns_start
    mov rax, [r14 + AS_acp]     # kept: the error block's Retry sends it again
    push rax
    mov rdi, [rax + ACS_last]
    call mem_free
    mov rdi, r12
    mov rsi, r13
    call mem_dup
    pop rcx
    mov [rcx + ACS_last], rax
    mov [rcx + ACS_lastlen], r13
    mov rdi, r14
    mov rsi, r12
    mov rdx, r13
    call acp_title
    xor ebx, ebx                # its parts' chips, for the transcript
    test r15, r15
    jz 1f
    mov rdi, r15
    call agatt_chips_dup
    mov rbx, rax
1:  mov rdi, r14
    mov rsi, r12
    mov rdx, r13
    mov rcx, rbx
    call acp_log_user
    mov rdi, rbx
    call mem_free
    mov eax, 1
9:  EPILOGUE

# acp_stop(AL*): Stop: the permission requests that wait are answered cancelled, then session/cancel; the
#   prompt's answer (stopReason cancelled) ends the turn
acp_stop:
    PROLOGUE
    mov rbx, rdi
    test dword ptr [rbx + AL_flags], ALF_STOP_ASKED
    jnz 9f
    cmp dword ptr [rbx + AL_cn + CN_state], CN_UP
    jne 9f
    or dword ptr [rbx + AL_flags], ALF_STOP_ASKED
1:  cmp qword ptr [rbx + AL_reqs + VEC_len], 0
    je 2f
    mov rax, [rbx + AL_reqs + VEC_ptr]
    mov r12, [rax]
    mov rdi, rbx
    mov rsi, r12
    xor edx, edx
    call perm_answer
    cmp dword ptr [rbx + AL_cn + CN_state], CN_UP
    jne 9f                      # the write's close took the requests
    mov rdi, rbx
    mov rsi, r12
    call ev_request_gone
    jmp 1b
2:  cmp dword ptr [rbx + AL_state], ALS_WAITING
    jne 3f
    mov rdi, rbx
    mov esi, ALS_WORKING
    call agent_state_set
3:  lea rdi, [rip + .Lm_cancel]
    xor esi, esi
    call head
    mov rdi, rbx
    call w_sid
    mov rdi, rbx
    call send
9:  EPILOGUE

# acp_release(AL*): the agent's input ends; it exits by itself, the stop sequence follows (agent_conn.s)
acp_release:
    lea rdi, [rdi + AL_cn]
    jmp conn_end_input

# ---- the agent's lines ----

# acp_line(CN*, ptr, len): one message: a request of the agent's (method and id), a notification (method), or
#   an answer to a request of flint's (id). Locals: [rsp] the conversation
acp_line:
    PROLOGUE 16
    mov rbx, [rdi + CN_ctx]
    mov r13, rdx
    mov rdi, rsi
    mov rsi, rdx
    mov edx, LINE_VALUES
    mov ecx, LINE_DEPTH
    call json_parse_lim
    test rax, rax
    jz 8f                       # not JSON (a log line): ignored
    mov r14, rax
    mov rax, [rbx + AL_as]
    mov [rsp], rax
    call agtime_now
    mov rdi, [rsp]
    mov rsi, rax
    call agents_stamp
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
    jne 3f
    mov rdi, r15
    call json_type
    cmp eax, JT_NUM
    je 2f
    cmp eax, JT_STR
    je 2f
    mov rdi, rbx                # a notification
    mov rsi, r14
    mov rdx, r12
    call h_note
    jmp 7f
2:  mov rdi, r15                # a request
    call id_keep
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r12
    call h_request
    jmp 7f
3:  mov rdi, r15
    call json_type
    cmp eax, JT_NUM
    jne 7f
    mov rdi, r15
    call json_int
    mov rdi, rbx
    mov rsi, rax
    call out_take
    test eax, eax
    jz 7f
    mov rdi, rbx
    mov rsi, r14
    mov edx, eax
    call h_answer
7:  mov rdi, [rsp]              # (a handler may free the live record, never the conversation)
    xor esi, esi
    call agents_stamp
8:  cmp r13, TRIM_AT
    jbe 9f
    call json_trim
9:  EPILOGUE

# h_note(AL*, message, method jv): session/update is the turn's rows, kept in the transcript; while the agent
#   replays a loaded session's history they are neither
h_note:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rdx
    lea rsi, [rip + .Lm_update]
    call json_is
    test eax, eax
    jz 9f
    mov r13, [rbx + AL_as]
    mov rax, [r13 + AS_acp]
    test dword ptr [rax + ACS_flags], ACSF_REPLAY
    jnz 9f
    mov rdi, r12
    lea rsi, [rip + .Lk_params]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_update]
    call json_get
    test rax, rax
    jz 9f
    mov r14, rax
    mov rdi, r13
    mov rsi, r14
    call acp_log_u
    mov rdi, r13
    mov rsi, r14
    mov rdx, rbx
    call acp_update
    call time_ms
    mov [rbx + AL_used], rax
9:  EPILOGUE

# err_text(message) -> rax ptr, rdx len: its error's words, or the generic ones
err_text:
    PROLOGUE
    lea rsi, [rip + .Lk_error]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_message]
    call jstr
    test rdx, rdx
    jnz 9f
    lea rdi, [rip + .Lr_error]
    call strlen
    mov rdx, rax
    lea rax, [rip + .Lr_error]
9:  EPILOGUE

# fail(AL*, message): a start's request was answered with an error: the start failed with the agent's words
#   (ERR_AUTH: how to sign in); the agent's input ends
fail:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rip + rsb]
    call sb_clear
    mov rax, [rbx + AL_as]
    mov rax, [rax + AS_acp]
    lea rdi, [rip + rsb]
    mov rsi, [rax + ACS_agent]
    call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Lk_error]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_code]
    call json_get
    mov rdi, rax
    call json_int
    cmp rax, ERR_AUTH
    jne 1f
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Lr_auth]
    call sb_push_cstr
    jmp 2f
1:  lea rdi, [rip + rsb]
    lea rsi, [rip + .Lr_colon]
    call sb_push_cstr
    mov rdi, r12
    call err_text
    lea rdi, [rip + rsb]
    mov rsi, rax
    call sb_push
2:  mov rdi, rbx
    mov rsi, [rip + rsb + SB_ptr]
    mov rdx, [rip + rsb + SB_len]
    call ev_failed
    lea rdi, [rbx + AL_cn]
    call conn_end_input
    EPILOGUE

# has(obj, key) -> eax 1 when the member is there and neither null nor false (a capability)
has:
    push rbx
    call json_get
    mov rdi, rax
    call json_type
    xor ecx, ecx
    cmp eax, JT_TRUE
    sete cl
    cmp eax, JT_OBJ
    jne 1f
    mov ecx, 1
1:  mov eax, ecx
    pop rbx
    ret

# h_answer(AL*, message, act): an answer to a request of flint's
h_answer:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14, [rbx + AL_as]
    mov r15, [r14 + AS_acp]
    mov rdi, r12
    lea rsi, [rip + .Lk_error]
    call json_get
    mov rdi, rax
    call json_type
    cmp eax, JT_OBJ
    je .La_error
    mov rdi, r12
    lea rsi, [rip + .Lk_result]
    call json_get
    mov r12, rax
    cmp r13d, OA_INIT
    je .La_init
    cmp r13d, OA_NEW
    je .La_new
    cmp r13d, OA_LOAD
    je .La_load
    cmp r13d, OA_PROMPT
    je .La_prompt
    cmp r13d, OA_AUTH           # signed in: the session now
    jne .La_nauth
    mov rdi, rbx
    call session
    EPILOGUE
.La_nauth:
    cmp r13d, OA_LIST
    jne .La_nlist
    mov rdi, rbx
    mov rsi, r12
    call acp_list_take
    EPILOGUE
.La_nlist:
    cmp r13d, OA_CFG
    jne 1f
    mov rdi, r12                # the options as they are now
    lea rsi, [rip + .Lk_config_options]
    call json_get
    mov rdi, rbx
    mov rsi, rax
    call acp_config_take
1:  EPILOGUE
.La_init:                       # what the agent can do, then the session
    mov rdi, r12
    lea rsi, [rip + .Lk_agent_caps]
    call json_get
    mov r13, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_load_session]
    call has
    test eax, eax
    jz 1f
    or dword ptr [r15 + ACS_caps], ACC_LOAD
1:  mov rdi, r13
    lea rsi, [rip + .Lk_session_caps]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_resume]
    call has
    test eax, eax
    jz 2f
    or dword ptr [r15 + ACS_caps], ACC_RESUME
2:  mov rdi, r13
    lea rsi, [rip + .Lk_prompt_caps]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_embedded]
    call has
    test eax, eax
    jz 3f
    or dword ptr [r15 + ACS_caps], ACC_EMBED
3:  mov rdi, r13
    lea rsi, [rip + .Lk_prompt_caps]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_image]
    call has
    test eax, eax
    jz 4f
    or dword ptr [r15 + ACS_caps], ACC_IMAGE
4:  mov rdi, r13
    lea rsi, [rip + .Lk_mcp_caps]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lhttp]
    call has
    test eax, eax
    jz 5f
    or dword ptr [r15 + ACS_caps], ACC_MCP_HTTP
5:  mov rdi, r13                # session/list (acp_list.s)
    lea rsi, [rip + .Lk_session_caps]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_list]
    call has
    test eax, eax
    jz 51f
    or dword ptr [r15 + ACS_caps], ACC_LIST
51: mov rdi, rbx                # how it signs in, should it ask
    mov rsi, r12
    call auth_take
    mov rdi, rbx
    call session
    EPILOGUE
.La_new:                        # the session's id; its modes; the handshake is done
    mov rdi, r12
    lea rsi, [rip + .Lk_session_id]
    call jstr
    test rdx, rdx
    jz .La_noid
    mov rdi, r14
    mov rsi, rax
    call acp_sid_set
    and dword ptr [rbx + AL_flags], ~ALF_NEW
.La_modes:
    mov rdi, rbx
    mov rsi, r12
    call acp_modes_take
    mov rdi, rbx                # its config options, or its models; the project's own choices
    mov rsi, r12
    call opts_take
    mov rdi, rbx
    call ev_ready
    EPILOGUE
.La_load:                       # resumed, or loaded (its replay is over)
    and dword ptr [r15 + ACS_flags], ~(ACSF_REPLAY | ACSF_IMPORT)
    jmp .La_modes
.La_noid:
    lea rdi, [rip + .Lr_noid]
    call strlen
    mov rdi, rbx
    lea rsi, [rip + .Lr_noid]
    mov rdx, rax
    call ev_failed
    lea rdi, [rbx + AL_cn]
    call conn_end_input
    EPILOGUE
.La_prompt:                     # the turn's end
    mov rdi, r14
    call acp_stream_end
    mov rdi, r14                # what the agent changed, counted against the files now
    call acp_changes_tally
    mov rdi, r14                # and what its commands changed (git)
    call acp_changes_turn_end
    mov rdi, r12
    lea rsi, [rip + .Lk_stop_reason]
    call json_get
    mov r12, rax
    mov rdi, rax
    lea rsi, [rip + .Lv_cancelled]
    call json_is
    test eax, eax
    jz 1f
    mov rdi, r14
    lea rsi, [rip + .Lv_cancelled]
    xor edx, edx
    xor ecx, ecx
    call acp_log_end
    mov rdi, rbx
    mov esi, TE_INTERRUPTED
    xor edx, edx
    xor ecx, ecx
    call ev_turn_end
    EPILOGUE
1:  lea r13, [rip + stops]      # a reason that is an error's row
2:  mov rsi, [r13]
    test rsi, rsi
    jz 3f
    mov rdi, r12
    call json_is
    test eax, eax
    jnz 4f
    add r13, 16
    jmp 2b
3:  mov rdi, r14
    lea rsi, [rip + .Lv_end_turn]
    xor edx, edx
    xor ecx, ecx
    call acp_log_end
    mov rdi, rbx
    mov esi, TE_DONE
    xor edx, edx
    xor ecx, ecx
    call ev_turn_end
    EPILOGUE
4:  mov r13, [r13 + 8]
    mov rdi, r13
    call strlen
    mov r12, rax
    mov rdi, r14
    lea rsi, [rip + .Lv_error]
    mov rdx, r13
    mov rcx, r12
    call acp_log_end
    mov rdi, rbx
    mov esi, TE_ERROR
    mov rdx, r13
    mov rcx, r12
    call ev_turn_end
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r12
    call turn_err
    EPILOGUE
.La_error:
    cmp r13d, OA_PROMPT
    je 1f
    cmp r13d, OA_LOAD
    je 2f
    cmp r13d, OA_OTHER
    je 9f
    cmp r13d, OA_CFG
    je 9f
    cmp r13d, OA_LIST           # no list: the tab says so
    je 9f
    cmp r13d, OA_NEW            # not signed in, and the agent says how: its card
    jne 0f
    mov rdi, r12
    lea rsi, [rip + .Lk_error]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_code]
    call json_get
    mov rdi, rax
    call json_int
    cmp rax, ERR_AUTH
    jne 0f
    cmp qword ptr [r15 + ACS_nauth], 0
    je 0f
    mov rdi, rbx
    call ask_auth
    EPILOGUE
0:  mov rdi, rbx                # initialize, session/new or authenticate: the start failed
    mov rsi, r12
    call fail
    EPILOGUE
1:  mov rdi, r14                # the prompt: the turn failed with the agent's words
    call acp_stream_end
    mov rdi, r14
    call acp_changes_tally
    mov rdi, r14                # and what its commands changed (git)
    call acp_changes_turn_end
    mov rdi, r12
    call err_text
    mov r12, rax
    mov r13, rdx
    mov rdi, r14
    lea rsi, [rip + .Lv_error]
    mov rdx, r12
    mov rcx, r13
    call acp_log_end
    mov rdi, rbx
    mov esi, TE_ERROR
    mov rdx, r12
    mov rcx, r13
    call ev_turn_end
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call turn_err
    EPILOGUE
2:  and dword ptr [r15 + ACS_flags], ~ACSF_REPLAY   # the agent does not know the session any more: a new one
    mov rdi, [r15 + ACS_sid]
    call mem_free
    mov qword ptr [r15 + ACS_sid], 0
    and dword ptr [r15 + ACS_caps], ~(ACC_LOAD | ACC_RESUME)
    lea rdi, [rip + .Ln_fresh]
    call strlen
    mov rdi, r14
    mov esi, R_INFO
    lea rdx, [rip + .Ln_fresh]
    mov rcx, rax
    xor r8d, r8d
    call agents_msg_add
    mov rdi, rbx
    call session
9:  EPILOGUE

# ---- the agent's requests ----

# h_request(AL*, message, method jv): its id is in tsb
h_request:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, r12
    lea rsi, [rip + .Lk_params]
    call json_get
    mov r12, rax
    mov rdi, r13
    lea rsi, [rip + .Lm_permission]
    call json_is
    test eax, eax
    jz 1f
    mov rdi, rbx
    mov rsi, r12
    call h_permission
    EPILOGUE
1:  mov rdi, r13
    lea rsi, [rip + .Lm_read]
    call json_is
    test eax, eax
    jz 2f
    mov rdi, rbx
    mov rsi, r12
    call h_read
    EPILOGUE
2:  mov rdi, r13
    lea rsi, [rip + .Lm_write]
    call json_is
    test eax, eax
    jz 3f
    mov rdi, rbx
    mov rsi, r12
    call h_write
    EPILOGUE
3:  mov rdi, r13
    lea rsi, [rip + .Lm_elicit]
    call json_is
    test eax, eax
    jz 4f
    mov rdi, rbx
    mov rsi, r12
    call h_elicit
    EPILOGUE
4:  mov rdi, rbx
    mov rsi, -32601
    lea rdx, [rip + .Le_method]
    call refuse
    EPILOGUE

# h_permission(AL*, params): {toolCall, options: [{optionId, name, kind}]}: the call's row shows what is
#   asked; a request (AQ: the id as it came, the question, the options as "NAME\0ID\0" pairs in AQ_input,
#   their count in AQ_count) joins AL_reqs and the oldest one's card shows. Without options, with more than
#   OPTS_MAX waiting requests or while a Stop is asked it is answered cancelled at once
h_permission:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, [rbx + AL_as]
    mov rdi, r12
    lea rsi, [rip + .Lk_options]
    call json_get
    mov r14, rax
    mov rdi, rax
    call json_len
    test eax, eax
    jz .Lp_cancel
    test dword ptr [rbx + AL_flags], ALF_STOP_ASKED
    jnz .Lp_cancel
    cmp qword ptr [rbx + AL_reqs + VEC_len], AQ_MAX
    jae .Lp_cancel
    mov edi, AQ_SIZE
    call mem_alloc
    mov r15, rax
    mov rdi, rax
    xor esi, esi
    mov edx, AQ_SIZE
    call memset
    mov dword ptr [r15 + AQ_kind], AQK_PERMISSION
    mov rdi, [rip + tsb + SB_ptr]
    mov rsi, [rip + tsb + SB_len]
    call mem_dup
    mov [r15 + AQ_id], rax
    lea rdi, [rip + rsb]        # the options
    call sb_clear
    xor ecx, ecx
    mov [rsp], rcx
1:  mov rdi, r14
    call json_len
    mov rcx, [rsp]
    cmp ecx, eax
    jae 2f
    cmp ecx, OPTS_MAX
    jae 2f
    mov rdi, r14
    mov esi, ecx
    call json_at
    mov [rsp + 8], rax
    mov rdi, rax
    lea rsi, [rip + .Lk_name]
    call jstr
    lea rdi, [rip + rsb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + rsb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rsp + 8]
    lea rsi, [rip + .Lk_option_id]
    call jstr
    lea rdi, [rip + rsb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + rsb]
    xor esi, esi
    call sb_push_byte
    inc qword ptr [rsp]
    jmp 1b
2:  mov rax, [rsp]
    mov [r15 + AQ_count], rax
    mov rdi, [rip + rsb + SB_ptr]
    mov rsi, [rip + rsb + SB_len]
    call mem_dup
    mov [r15 + AQ_input], rax
    mov rax, [rip + rsb + SB_len]
    mov [r15 + AQ_inlen], rax
    mov rdi, r12                # the call: its row, and the question from its title
    lea rsi, [rip + .Lk_tool_call]
    call json_get
    mov r14, rax
    mov rdi, r13
    call acp_stream_end
    mov rdi, r13
    mov rsi, r14
    mov edx, 1
    call acp_tool
    lea rdi, [rip + rsb]
    call sb_clear
    mov rdi, r14                # (the design: the call's own words and "?": "Edit src/main.rs?")
    lea rsi, [rip + .Lk_title]
    call jstr
    test rdx, rdx
    jnz 3f
    lea rdi, [rip + .Lq_this]
    call strlen
    mov rdx, rax
    lea rax, [rip + .Lq_this]
3:  lea rdi, [rip + rsb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + rsb]
    mov esi, '?'
    call sb_push_byte
    mov rdi, [rip + rsb + SB_ptr]
    mov rsi, [rip + rsb + SB_len]
    call mem_dup
    mov [r15 + AQ_q], rax
    lea rdi, [rip + snb]        # its diff, for the card (AQ_sugg is the ACP driver's to keep it in)
    call sb_clear
    mov rdi, r14
    lea rsi, [rip + snb]
    call acp_diff_snippet
    cmp qword ptr [rip + snb + SB_len], 0
    je 31f
    mov rdi, [rip + snb + SB_ptr]
    mov rsi, [rip + snb + SB_len]
    call mem_dup
    mov [r15 + AQ_sugg], rax
    mov rax, [rip + snb + SB_len]
    mov [r15 + AQ_sugglen], rax
31: mov rdi, r13                # Auto: flint answers it, unless a rule holds it (acp_auto.s)
    call acp_auto_on
    test eax, eax
    jz .Lp_queue
    mov rdi, r13
    mov rsi, r14
    call acp_auto_check
    test rax, rax
    jz 32f
    mov rdi, r13
    mov rsi, rax
    call acp_auto_held
    jmp .Lp_queue
32: mov rdi, r12
    call acp_auto_option
    test rax, rax
    jz .Lp_queue
    mov rdi, rbx
    mov rsi, r15
    mov rdx, rax
    call perm_answer
    mov rdi, r15
    call agent_aq_free
    mov rdi, r13
    call acp_auto_allowed
    EPILOGUE
.Lp_queue:
    lea rdi, [rbx + AL_reqs]
    mov esi, 8
    call vec_push
    mov [rax], r15
    cmp qword ptr [rbx + AL_reqs + VEC_len], 1
    jne 9f
    mov rdi, rbx                # nothing else waits: its card shows
    call perm_show
9:  EPILOGUE
.Lp_cancel:
    lea rdi, [rip + .Lk_result]
    call answer
    lea rdi, [rip + .Lk_outcome]
    call w_ko
    lea rdi, [rip + .Lk_outcome]
    lea rsi, [rip + .Lv_cancelled]
    call w_kc
    call w_end
    mov rdi, rbx
    call send
    EPILOGUE

# h_elicit(AL*, params): elicitation/create {mode: "form", message, requestedSchema: {properties}}: a
#   question card (agentcard.s's CDK_QUESTIONS), a question a property: a string with oneOf (or enum) a
#   single choice, an array whose items have anyOf (or enum) a multiple one, a boolean Yes or No, another a
#   free answer (its Other); a property NAME_custom after NAME is that question's Other (the card has one
#   for every question). The request (AQK_QUESTION: AQ_input "KIND NAME\0" a question, KIND s, m, b or t)
#   joins AL_reqs as a permission does. Another mode (url) is declined; nothing to ask, or more waiting
#   than AQ_MAX, is declined too. Claude's AskUserQuestion comes this way. Locals: [rsp] the card,
#   [rsp + 8] the properties, [rsp + 16] i, [rsp + 24] the property, [rsp + 32] the message, [rsp + 40] the
#   question, [rsp + 48] the options, [rsp + 56] kind
h_elicit:
    PROLOGUE 64
    mov rbx, rdi
    mov r12, rsi
    mov rdi, r12
    lea rsi, [rip + .Lk_mode]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lv_form]
    call json_is
    test eax, eax
    jz .Le_decline
    test dword ptr [rbx + AL_flags], ALF_STOP_ASKED
    jnz .Le_decline
    cmp qword ptr [rbx + AL_reqs + VEC_len], AQ_MAX
    jae .Le_decline
    mov rdi, r12
    lea rsi, [rip + .Lk_message]
    call jstr
    test rax, rax
    jnz 0f
    lea rax, [rip + .Lempty]
0:  mov [rsp + 32], rax
    mov rdi, r12
    lea rsi, [rip + .Lk_schema]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_properties]
    call json_get
    mov [rsp + 8], rax
    mov rdi, rax
    call json_npairs
    test rax, rax
    jz .Le_decline
    mov edi, CDK_QUESTIONS
    call agentcard_new
    mov [rsp], rax
    mov rdi, [rsp + 32]
    call strlen
    mov rdi, [rsp]
    mov esi, CDT_TITLE
    mov rdx, [rsp + 32]
    mov rcx, rax
    call agentcard_text
    mov rdi, [rsp]              # its one button (the card's layout has it)
    lea rsi, [rip + .Lq_submit]
    mov edx, CBA_SUBMIT
    xor ecx, ecx
    call agentcard_btn
    lea rdi, [rip + rsb]
    call sb_clear
    xor r15d, r15d              # questions
    mov qword ptr [rsp + 16], 0
1:  mov rdi, [rsp + 8]
    call json_npairs
    cmp [rsp + 16], rax
    jae 7f
    mov rdi, [rsp + 8]
    mov rsi, [rsp + 16]
    inc qword ptr [rsp + 16]
    call json_pair
    mov [rsp + 24], rdx
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 1b
    mov r13, rax                # its name
    mov r14, rdx
    lea rcx, [rip + .Ls_custom] # NAME_custom: the Other of the question before it
    cmp r14, 7
    jbe 2f
    test r15d, r15d
    jz 2f
    mov eax, [r13 + r14 - 7]
    cmp eax, [rcx]
    jne 2f
    mov eax, [r13 + r14 - 4]
    cmp eax, [rcx + 3]
    je 1b
2:  mov dword ptr [rsp + 56], 't'
    mov qword ptr [rsp + 48], 0
    mov rdi, [rsp + 24]
    lea rsi, [rip + .Lk_oneof]
    call json_get
    test rax, rax
    jnz 21f
    mov rdi, [rsp + 24]
    lea rsi, [rip + .Lk_enum]
    call json_get
    test rax, rax
    jz 22f
21: mov [rsp + 48], rax
    mov dword ptr [rsp + 56], 's'
    jmp 3f
22: mov rdi, [rsp + 24]
    lea rsi, [rip + .Lk_type]
    call json_get
    mov [rsp + 40], rax
    mov rdi, rax
    lea rsi, [rip + .Lv_boolean]
    call json_is
    test eax, eax
    jz 23f
    mov dword ptr [rsp + 56], 'b'
    jmp 3f
23: mov rdi, [rsp + 40]
    lea rsi, [rip + .Lv_array]
    call json_is
    test eax, eax
    jz 3f
    mov rdi, [rsp + 24]
    lea rsi, [rip + .Lk_items]
    call json_get
    mov [rsp + 40], rax
    mov rdi, rax
    lea rsi, [rip + .Lk_anyof]
    call json_get
    test rax, rax
    jnz 24f
    mov rdi, [rsp + 40]
    lea rsi, [rip + .Lk_enum]
    call json_get
24: mov [rsp + 48], rax
    mov dword ptr [rsp + 56], 'm'
3:  mov rdi, [rsp + 24]         # header: its title, else its name; the question: its description, else the message
    lea rsi, [rip + .Lk_title]
    call jstr
    mov rsi, rax
    test rax, rax
    jnz 31f
    mov rsi, r13
31: push rsi
    push rsi
    mov rdi, [rsp + 24 + 16]
    lea rsi, [rip + .Lk_description]
    call jstr
    mov rdx, rax
    test rax, rax
    jnz 32f
    mov rdx, [rsp + 32 + 16]
32: pop rsi
    pop rsi
    mov rdi, [rsp]
    xor ecx, ecx
    cmp dword ptr [rsp + 56], 'm'
    sete cl
    call agentcard_question
    test rax, rax
    jz 7f
    mov [rsp + 40], rax
    lea rdi, [rip + rsb]        # "KIND NAME\0"
    mov esi, [rsp + 56]
    call sb_push_byte
    lea rdi, [rip + rsb]
    mov rsi, r13
    mov rdx, r14
    call sb_push
    lea rdi, [rip + rsb]
    xor esi, esi
    call sb_push_byte
    inc r15d
    cmp dword ptr [rsp + 56], 'b'
    jne 4f
    mov rdi, [rsp + 40]
    lea rsi, [rip + .Lo_yes]
    lea rdx, [rip + .Lempty]
    xor ecx, ecx
    xor r8d, r8d
    call agentcard_option
    mov rdi, [rsp + 40]
    lea rsi, [rip + .Lo_no]
    lea rdx, [rip + .Lempty]
    xor ecx, ecx
    xor r8d, r8d
    call agentcard_option
    jmp 1b
4:  xor r13d, r13d              # the options: {const, title, description} or plain strings
5:  mov rdi, [rsp + 48]
    call json_len
    cmp r13, rax
    jae 1b
    mov rdi, [rsp + 48]
    mov esi, r13d
    inc r13
    call json_at
    mov r14, rax
    mov rdi, rax
    call json_str
    test rax, rax
    jnz 51f
    mov rdi, r14
    lea rsi, [rip + .Lk_const]
    call jstr
    test rax, rax
    jz 5b
51: push rax
    push rax
    mov rdi, r14
    lea rsi, [rip + .Lk_description]
    call jstr
    mov rdx, rax
    test rax, rax
    jnz 52f
    lea rdx, [rip + .Lempty]
52: pop rsi
    pop rsi
    mov rdi, [rsp + 40]
    xor ecx, ecx
    xor r8d, r8d
    call agentcard_option
    jmp 5b
7:  test r15d, r15d
    jz .Le_nothing
    mov edi, AQ_SIZE            # the request
    call mem_alloc
    mov r14, rax
    mov rdi, rax
    xor esi, esi
    mov edx, AQ_SIZE
    call memset
    mov dword ptr [r14 + AQ_kind], AQK_QUESTION
    mov rdi, [rip + tsb + SB_ptr]
    mov rsi, [rip + tsb + SB_len]
    call mem_dup
    mov [r14 + AQ_id], rax
    mov rdi, [rip + rsb + SB_ptr]
    mov rsi, [rip + rsb + SB_len]
    call mem_dup
    mov [r14 + AQ_input], rax
    mov rax, [rip + rsb + SB_len]
    mov [r14 + AQ_inlen], rax
    mov [r14 + AQ_count], r15
    mov rax, [rsp]
    mov [r14 + AQ_card], rax
    mov rdi, [rsp + 32]
    call dup_cstr
    mov [r14 + AQ_q], rax
    mov rdi, [rbx + AL_as]
    call acp_stream_end
    lea rdi, [rbx + AL_reqs]
    mov esi, 8
    call vec_push
    mov [rax], r14
    cmp qword ptr [rbx + AL_reqs + VEC_len], 1
    jne 9f
    mov rdi, rbx
    call perm_show
9:  EPILOGUE
.Le_nothing:
    mov rdi, [rsp]
    call agentcard_free
.Le_decline:
    lea rdi, [rip + .Lk_result]
    call answer
    lea rdi, [rip + .Lk_action]
    lea rsi, [rip + .Lv_decline]
    call w_kc
    mov rdi, rbx
    call send
    EPILOGUE

# acp_reply(AL*, AQ*, CD*) -> eax 1 written: the question card's answer: Submit is {action: "accept",
#   content: {NAME: answer}} (a single choice: the label picked, else Other's text; a multiple one: the
#   labels and Other's text as an array; a boolean: true for Yes; a free answer: Other's text; an unanswered
#   question is left out), its × or Escape {action: "decline"}; then the next request's card
acp_reply:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    xor eax, eax
    cmp dword ptr [r12 + AQ_kind], AQK_QUESTION
    jne 9f
    lea rdi, [rip + tsb]
    call sb_clear
    lea rdi, [rip + tsb]
    mov rsi, [r12 + AQ_id]
    call sb_push_cstr
    lea rdi, [rip + .Lk_result]
    call answer
    cmp dword ptr [r13 + CD_chosen], CBA_SUBMIT
    je 1f
    lea rdi, [rip + .Lk_action]
    lea rsi, [rip + .Lv_decline]
    call w_kc
    jmp 8f
1:  lea rdi, [rip + .Lk_action]
    lea rsi, [rip + .Lv_accept]
    call w_kc
    lea rdi, [rip + .Lk_content]
    call w_ko
    mov r14, [r12 + AQ_input]   # "KIND NAME\0" a question
    xor r15d, r15d
2:  cmp r15, [r12 + AQ_count]
    jae 7f
    cmp r15, [r13 + CD_qs + VEC_len]
    jae 7f
    mov rax, [r13 + CD_qs + VEC_ptr]
    mov rax, [rax + r15*8]
    mov [rsp], rax
    mov rdi, rax
    lea rsi, [r14 + 1]
    movzx edx, byte ptr [r14]
    call q_value
    mov rdi, r14
    call strlen
    lea r14, [r14 + rax + 1]
    inc r15
    jmp 2b
7:  call w_end                  # content
8:  mov rdi, rbx
    call send
    test eax, eax
    jz 9f
    cmp dword ptr [rbx + AL_cn + CN_state], CN_UP
    jne 81f
    mov rdi, rbx
    mov rsi, r12
    call ev_request_gone
    mov rdi, rbx
    call perm_show
81: mov eax, 1
9:  EPILOGUE

# q_value(CDQ*, name cstr, kind): its answer as the member NAME into cw, when it has one
q_value:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov rax, [rbx + CDQ_other + TF_sb + SB_ptr]
    mov [rsp], rax              # Other's text, when picked and not blank
    mov rax, [rbx + CDQ_other + TF_sb + SB_len]
    mov [rsp + 8], rax
    cmp dword ptr [rbx + CDQ_otheron], 0
    jne 0f
    mov qword ptr [rsp + 8], 0
0:  cmp r13d, 'm'
    je .Lq_multi
    cmp r13d, 'b'
    je .Lq_bool
    cmp r13d, 't'
    je .Lq_text
    xor r14d, r14d              # a single choice: the first label picked
1:  cmp r14, [rbx + CDQ_opts + VEC_len]
    jae .Lq_text
    mov eax, [rbx + CDQ_picks]
    bt eax, r14d
    jc 2f
    inc r14
    jmp 1b
2:  call q_key
    imul rcx, r14, CDO_SIZE
    add rcx, [rbx + CDQ_opts + VEC_ptr]
    mov rsi, [rcx + CDO_label]
    lea rdi, [rip + cw]
    call jw_cstr
    EPILOGUE
.Lq_text:
    cmp qword ptr [rsp + 8], 0
    je 9f
    call q_key
    lea rdi, [rip + cw]
    mov rsi, [rsp]
    mov rdx, [rsp + 8]
    call jw_str
    EPILOGUE
.Lq_bool:
    mov eax, [rbx + CDQ_picks]
    and eax, 3
    jz 9f
    push rax
    push rax
    call q_key
    pop rax
    pop rax
    xor esi, esi
    test eax, 1
    setnz sil
    lea rdi, [rip + cw]
    call jw_bool
    EPILOGUE
.Lq_multi:
    mov eax, [rbx + CDQ_picks]
    or rax, [rsp + 8]
    jz 9f
    call q_key
    lea rdi, [rip + cw]
    call jw_arr
    xor r14d, r14d
3:  cmp r14, [rbx + CDQ_opts + VEC_len]
    jae 4f
    mov eax, [rbx + CDQ_picks]
    bt eax, r14d
    jnc 31f
    imul rcx, r14, CDO_SIZE
    add rcx, [rbx + CDQ_opts + VEC_ptr]
    mov rsi, [rcx + CDO_label]
    lea rdi, [rip + cw]
    call jw_cstr
31: inc r14
    jmp 3b
4:  cmp qword ptr [rsp + 8], 0
    je 5f
    lea rdi, [rip + cw]
    mov rsi, [rsp]
    mov rdx, [rsp + 8]
    call jw_str
5:  lea rdi, [rip + cw]
    call jw_end_arr
9:  EPILOGUE

# q_key(): (r12 the name) its key into cw
q_key:
    PROLOGUE
    lea rdi, [rip + cw]
    mov rsi, r12
    call jw_key
    EPILOGUE

# perm_show(AL*): the oldest waiting request's card (a button per option); one whose card cannot show is
#   answered cancelled and the next one tried. With none left the turn goes on (WORKING), or is over (READY).
#   Locals: [rsp] the labels (OPTS_MAX slots)
perm_show:
    PROLOGUE 8*OPTS_MAX
    mov rbx, rdi
1:  cmp qword ptr [rbx + AL_reqs + VEC_len], 0
    je 8f
    mov rax, [rbx + AL_reqs + VEC_ptr]
    mov r12, [rax]
    cmp dword ptr [r12 + AQ_kind], AQK_QUESTION
    jne 0f
    mov rdi, rbx                # the agent's questions: their card (made by h_elicit)
    mov rsi, r12
    mov rdx, [r12 + AQ_card]
    call ev_card
    EPILOGUE
0:  mov r13, [r12 + AQ_input]
    xor r14d, r14d
2:  cmp r14, [r12 + AQ_count]
    jae 3f
    mov [rsp + r14*8], r13
    inc r14
    mov rdi, r13                # past the name and the id
    call strlen
    lea r13, [r13 + rax + 1]
    mov rdi, r13
    call strlen
    lea r13, [r13 + rax + 1]
    jmp 2b
3:  mov rdi, [r12 + AQ_q]
    call strlen
    mov rdi, rbx
    mov rsi, r12
    mov rdx, [r12 + AQ_q]
    mov rcx, rax
    lea r8, [rsp]
    mov r9, r14
    call ev_request
    push rax                    # its diff under its prompt (agentext.s), when it has one
    push rax
    mov rdi, [rbx + AL_as]
    mov rsi, [r12 + AQ_sugg]
    call agentext_card_detail
    pop rax
    pop rax
    test eax, eax
    jnz 9f
    mov rdi, rbx
    mov rsi, r12
    xor edx, edx
    call perm_answer
    cmp dword ptr [rbx + AL_cn + CN_state], CN_UP
    jne 9f
    mov rdi, rbx
    mov rsi, r12
    call ev_request_gone
    jmp 1b
8:  cmp dword ptr [rbx + AL_state], ALS_WAITING
    jne 9f
    mov esi, ALS_WORKING
    cmp qword ptr [rbx + AL_turns], 0
    jne 81f
    mov esi, ALS_READY
81: mov rdi, rbx
    call agent_state_set
9:  EPILOGUE

# perm_answer(AL*, AQ*, option id cstr or 0) -> eax 1 written: {"outcome":{"outcome":"selected","optionId":ID}},
#   or cancelled without an id
perm_answer:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rdi, [rip + tsb]
    call sb_clear
    lea rdi, [rip + tsb]
    mov rsi, [r12 + AQ_id]
    call sb_push_cstr
    lea rdi, [rip + .Lk_result]
    call answer
    lea rdi, [rip + .Lk_outcome]
    call w_ko
    test r13, r13
    jz 1f
    lea rdi, [rip + .Lk_outcome]
    lea rsi, [rip + .Lv_selected]
    call w_kc
    lea rdi, [rip + .Lk_option_id]
    mov rsi, r13
    call w_kc
    jmp 2f
1:  lea rdi, [rip + .Lk_outcome]
    lea rsi, [rip + .Lv_cancelled]
    call w_kc
2:  call w_end
    mov rdi, rbx
    call send
    EPILOGUE

# acp_answer(AL*, AQ*, n) -> eax 1: the user picked option n (from 0) of the head request's card: its id is
#   the answer; then the next request's card. An answer the connection refuses is not sent: the card shows
#   again, with a toast
acp_answer:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    xor eax, eax
    cmp qword ptr [rbx + AL_reqs + VEC_len], 0
    je 9f
    mov rcx, [rbx + AL_reqs + VEC_ptr]
    cmp [rcx], r12
    jne 9f
    cmp r13, [r12 + AQ_count]
    jae 9f
    mov r14, [r12 + AQ_input]   # the n-th pair's id
1:  mov rdi, r14
    call strlen
    lea r14, [r14 + rax + 1]
    test r13, r13
    jz 2f
    dec r13
    mov rdi, r14
    call strlen
    lea r14, [r14 + rax + 1]
    jmp 1b
2:  mov rdi, rbx
    mov rsi, r12
    mov rdx, r14
    call perm_answer
    test eax, eax
    jnz 3f
    mov rdi, rbx
    call perm_show
    lea rdi, [rip + .Lr_unsent]
    call app_toast
    xor eax, eax
    EPILOGUE
3:  cmp dword ptr [rbx + AL_cn + CN_state], CN_UP
    jne 8f                      # the write's close took the requests
    mov rdi, rbx
    mov rsi, r12
    call ev_request_gone
    mov rdi, rbx
    call perm_show
8:  mov eax, 1
9:  EPILOGUE

# path_arg(params) -> rax an owned copy of its "path" (a cstr), or 0 when it is not an absolute path
path_arg:
    PROLOGUE
    lea rsi, [rip + .Lk_path]
    call jstr
    xor ecx, ecx
    test rdx, rdx
    jz 8f
    cmp byte ptr [rax], '/'
    jne 8f
    mov rdi, rax
    mov rsi, rdx
    call mem_dup
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# h_read(AL*, params): fs/read_text_file {path, line?, limit?}: the file's text (the lines from `line`, from 1,
#   `limit` of them at most), as the editor has it when it is open with changes, else from disk; -32002 when
#   there is none. Locals: [rsp] the path, [rsp + 8] the text, [rsp + 16] its length, [rsp + 24] 1 when the
#   text is to be freed
h_read:
    PROLOGUE 32
    mov rbx, rdi
    mov r12, rsi
    mov rdi, [rbx + AL_as]
    lea rsi, [rip + .Lo_noctx]
    call acp_opt_has
    test eax, eax
    jnz .Lr_noctx
    mov rdi, r12
    call path_arg
    test rax, rax
    jz .Lr_bad
    mov [rsp], rax
    mov rdi, r12
    lea rsi, [rip + .Lk_line]
    call json_get
    mov rdi, rax
    call json_int
    mov r13, rax
    mov rdi, r12
    lea rsi, [rip + .Lk_limit]
    call json_get
    mov rdi, rax
    call json_int
    mov r14, rax
    mov rdi, [rsp]
    call file_read_all
    test rax, rax
    jz .Lr_missing
    mov [rsp + 8], rax
    mov [rsp + 16], rdx
    mov r12, rax                # the part asked for: r12 its start, r15 its end
    lea r15, [rax + rdx]
    cmp r13, 1
    jle 2f
    dec r13
1:  cmp r12, r15                # past line - 1 lines
    jae 2f
    movzx eax, byte ptr [r12]
    inc r12
    cmp eax, 10
    jne 1b
    dec r13
    jnz 1b
2:  test r14, r14
    jle 4f
    mov rcx, r12
3:  cmp rcx, r15
    jae 4f
    movzx eax, byte ptr [rcx]
    inc rcx
    cmp eax, 10
    jne 3b
    dec r14
    jnz 3b
    mov r15, rcx
4:  lea rdi, [rip + .Lk_result]
    call answer
    lea rdi, [rip + cw]
    lea rsi, [rip + .Lk_content]
    call jw_key
    lea rdi, [rip + cw]
    mov rsi, r12
    mov rdx, r15
    sub rdx, r12
    call jw_str
    mov rdi, rbx
    call send
    mov rdi, [rsp + 8]
    call mem_free
    mov rdi, [rsp]
    call mem_free
    EPILOGUE
.Lr_missing:
    mov rdi, [rsp]
    call mem_free
    mov rdi, rbx
    mov rsi, -32002
    lea rdx, [rip + .Le_missing]
    call refuse
    EPILOGUE
.Lr_bad:
    mov rdi, rbx
    mov rsi, -32602
    lea rdx, [rip + .Le_path]
    call refuse
    EPILOGUE
.Lr_noctx:
    mov rdi, rbx
    mov rsi, -32002
    lea rdx, [rip + .Le_noctx]
    call refuse
    EPILOGUE

# h_write(AL*, params): fs/write_text_file {path, content}: the file is written (made with its folders when
#   it is not there); what it held before the session's first change is kept (acp_changes.s), and flint
#   reloads an open document as for any change on disk. Locals: [rsp] the path
h_write:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov rdi, [rbx + AL_as]
    lea rsi, [rip + .Lo_noctx]
    call acp_opt_has
    test eax, eax
    jnz .Lw_noctx
    mov rdi, r12
    call path_arg
    test rax, rax
    jz .Lw_bad
    mov [rsp], rax
    mov rdi, [rbx + AL_as]      # its text before, the first time
    mov rsi, rax
    call acp_change_file
    mov rdi, r12
    lea rsi, [rip + .Lk_content]
    call jstr
    mov r13, rax
    mov r14, rdx
    mov rdi, [rsp]
    call mkdir_parent
    mov rdi, [rsp]
    mov rsi, r13
    mov rdx, r14
    call file_write_all
    mov r15, rax
    mov rdi, [rsp]
    call mem_free
    test r15, r15
    jnz .Lw_fail
    lea rdi, [rip + .Lk_result]
    call answer
    mov rdi, rbx
    call send
    EPILOGUE
.Lw_fail:
    mov rdi, rbx
    mov rsi, -32603
    lea rdx, [rip + .Le_write]
    call refuse
    EPILOGUE
.Lw_bad:
    mov rdi, rbx
    mov rsi, -32602
    lea rdx, [rip + .Le_path]
    call refuse
    EPILOGUE
.Lw_noctx:
    mov rdi, rbx
    mov rsi, -32002
    lea rdx, [rip + .Le_noctx]
    call refuse
    EPILOGUE

# ---- the end ----

# acp_close(CN*, err): the process is gone (or the connection broke). While it started or a turn ran that is
#   a failure: the reason and the end of its stderr as an error row; then ev_closed. An end flint asked for
#   (ALF_ENDING) is none
acp_close:
    PROLOGUE
    mov rbx, [rdi + CN_ctx]
    mov r12d, esi
    mov rdi, [rbx + AL_as]
    call acp_stream_end
    test dword ptr [rbx + AL_flags], ALF_ENDING
    jnz 8f
    mov eax, [rbx + AL_state]
    cmp eax, ALS_STARTING
    je 1f
    cmp eax, ALS_WORKING
    je 1f
    cmp eax, ALS_WAITING
    jne 8f
1:  lea rdi, [rbx + AL_report]
    call sb_clear
    mov rax, [rbx + AL_as]
    mov rax, [rax + AS_acp]
    lea rdi, [rbx + AL_report]
    mov rsi, [rax + ACS_agent]
    call sb_push_cstr
    lea rsi, [rip + .Lr_broke]
    cmp r12d, CN_E_EXIT
    jne 2f
    lea rsi, [rip + .Lr_ended]
2:  lea rdi, [rbx + AL_report]
    call sb_push_cstr
    mov r13, [rbx + AL_cn + CN_ebuf + SB_ptr]   # the end of what it wrote to stderr
    mov r14, [rbx + AL_cn + CN_ebuf + SB_len]
    test r14, r14
    jz 4f
    cmp r14, 1500
    jbe 3f
    lea r13, [r13 + r14 - 1500]
    mov r14d, 1500
3:  lea rdi, [rbx + AL_report]
    lea rsi, [rip + .Lr_said]
    call sb_push_cstr
    lea rdi, [rbx + AL_report]
    mov rsi, r13
    mov rdx, r14
    call sb_push
4:  mov rdi, [rbx + AL_as]
    lea rsi, [rip + .Lv_error]
    mov rdx, [rbx + AL_report + SB_ptr]
    mov rcx, [rbx + AL_report + SB_len]
    call acp_log_end
    mov rdi, rbx
    mov rsi, [rbx + AL_report + SB_ptr]
    mov rdx, [rbx + AL_report + SB_len]
    call ev_failed
8:  mov rdi, rbx
    mov esi, r12d
    call ev_closed
    EPILOGUE

# ---- modes ----

# FN acp_modes_take(AL*, result): a session answer's "modes" {currentModeId, availableModes: [{id, name,
#   description}]}: kept with the session ("ID\0NAME\0DESC\0" each), the current one the live record's
FN acp_modes_take
    PROLOGUE 16
    mov rbx, rdi
    mov rdi, rsi
    lea rsi, [rip + .Lk_modes]
    call json_get
    mov r12, rax
    mov rdi, rax
    call json_type
    cmp eax, JT_OBJ
    jne 9f
    mov rax, [rbx + AL_as]
    mov r15, [rax + AS_acp]
    lea rdi, [rip + rsb]
    call sb_clear
    mov rdi, r12
    lea rsi, [rip + .Lk_available]
    call json_get
    mov r13, rax
    xor r14d, r14d
1:  mov rdi, r13
    call json_len
    cmp r14d, eax
    jae 3f
    cmp r14d, 16
    jae 3f
    mov rdi, r13
    mov esi, r14d
    inc r14d
    call json_at
    mov [rsp], rax
    lea rax, [rip + mode_keys]
    mov [rsp + 8], rax
2:  mov rax, [rsp + 8]
    mov rsi, [rax]
    test rsi, rsi
    jz 1b
    add qword ptr [rsp + 8], 8
    mov rdi, [rsp]
    call jstr
    lea rdi, [rip + rsb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + rsb]
    xor esi, esi
    call sb_push_byte
    jmp 2b
3:  mov rdi, [r15 + ACS_modes]
    call mem_free
    mov rdi, [rip + rsb + SB_ptr]
    mov rsi, [rip + rsb + SB_len]
    call mem_dup
    mov [r15 + ACS_modes], rax
    mov [r15 + ACS_nmodes], r14
    mov rdi, r12
    lea rsi, [rip + .Lk_current_mode]
    call jstr
    test rdx, rdx
    jz 9f
    mov rdi, rbx
    mov rsi, rax
    call ev_mode
9:  EPILOGUE

# acp_modes(AS* or 0, AMD** out) -> eax n: the modes its agent offers (a static table filled for this call),
#   rdx the current one's entry or 0. Locals: [rsp] out, [rsp + 8] the current entry
acp_modes:
    PROLOGUE 16
    mov rbx, rdi
    mov [rsp], rsi
    mov qword ptr [rsp + 8], 0
    test rbx, rbx
    jz 8f
    mov r13, [rbx + AS_acp]
    test r13, r13
    jz 8f
    mov r14, [r13 + ACS_modes]
    test r14, r14
    jz 8f
    xor r15d, r15d
1:  cmp r15, [r13 + ACS_nmodes]
    jae 5f
    imul r12, r15, AMD_SIZE
    lea rax, [rip + mode_tbl]
    add r12, rax
    mov [r12 + AMD_id], r14
    mov rdi, r14                # its dot: a hue for the kind of mode its id names
    call mode_hue
    mov [r12 + AMD_color], eax
    mov dword ptr [r12 + AMD_flags], 0
    mov rax, [rbx + AS_live]    # the one in effect
    test rax, rax
    jz 2f
    lea rdi, [rax + AL_mode]
    mov rsi, r14
    call strcmp_eq
    test eax, eax
    jz 2f
    mov dword ptr [r12 + AMD_flags], AMDF_CURRENT
    mov [rsp + 8], r12
2:  mov rdi, r14
    call strlen
    lea r14, [r14 + rax + 1]
    mov [r12 + AMD_label], r14
    mov rdi, r14
    call strlen
    lea r14, [r14 + rax + 1]
    mov [r12 + AMD_desc], r14
    mov rdi, r14
    call strlen
    lea r14, [r14 + rax + 1]
    inc r15
    jmp 1b
5:  lea rax, [rip + mode_tbl]
    mov rcx, [rsp]
    mov [rcx], rax
    mov eax, r15d
    mov rdx, [rsp + 8]
    EPILOGUE
8:  xor eax, eax
    xor edx, edx
    EPILOGUE

# acp_set_mode(AL*, id cstr) -> eax 1 asked: session/set_mode {sessionId, modeId}; the mode shows at once (the
#   agent says so again with current_mode_update when it changes it itself)
acp_set_mode:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    xor eax, eax
    cmp dword ptr [rbx + AL_cn + CN_state], CN_UP
    jne 9f
    mov rax, [rbx + AL_as]
    mov rax, [rax + AS_acp]
    mov rsi, [rax + ACS_cfg_mode]
    test rsi, rsi
    jz 0f
    mov rdi, rbx                # the mode is a config option of its agent's
    mov rdx, r12
    call set_cfg
    test eax, eax
    jz 9f
    jmp 1f
0:  mov rdi, rbx
    lea rsi, [rip + .Lm_set_mode]
    mov edx, OA_OTHER
    call req
    mov rdi, rbx
    call w_sid
    lea rdi, [rip + .Lk_mode_id]
    mov rsi, r12
    call w_kc
    mov rdi, rbx
    call req_send
    test eax, eax
    jz 9f
1:  mov rdi, r12
    call strlen
    mov rdi, rbx
    mov rsi, r12
    mov rdx, rax
    call ev_mode
    mov eax, 1
9:  EPILOGUE


# ---- config options, models, the thought level; the conversation's own switches ----
#
# An agent says what can be set with "configOptions" (session/new's, load's and resume's answer, the answer
# to session/set_config_option, a config_option_update): a list of {id, name, category, type "select",
# currentValue, options [{value, name, description}] or groups of them}. The one of category "mode" is the
# footer's modes, "model" the model list, "thought_level" the effort levels (every model gets them); one
# without a category is known by its id. An agent that sends "models" {availableModels [{modelId, name,
# description}], currentModelId} instead is asked with session/set_model. The lists are agentcfg's (the
# pickers read them), the choice the project's: a new session is asked for it when its agent starts with
# another.

# cz(obj, key cstr, n) -> rax the member as a cstr in czb's text n (0 to 2), cut at 250 bytes; empty without it
cz:
    PROLOGUE
    mov ebx, edx
    call jstr
    imul rbx, rbx, 256
    lea rcx, [rip + czb]
    add rbx, rcx
    cmp rdx, 250
    jbe 1f
    mov edx, 250
1:  mov byte ptr [rbx + rdx], 0
    test rdx, rdx
    jz 2f
    mov rdi, rbx
    mov rsi, rax
    call memmove
2:  mov rax, rbx
    EPILOGUE

# keep(slot, cstr or 0): the slot's owned copy is that text now
keep:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, [rbx]
    call mem_free
    mov qword ptr [rbx], 0
    test r12, r12
    jz 9f
    mov rdi, r12
    call strlen
    mov rdi, r12
    mov rsi, rax
    call mem_dup
    mov [rbx], rax
9:  EPILOGUE

# cfg_find(options, word cstr) -> rax the option of that category, else the one of that id, else 0
cfg_find:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    lea r15, [rip + .Lk_category]
0:  xor ebx, ebx
1:  mov rdi, r12
    call json_len
    cmp ebx, eax
    jae 3f
    mov rdi, r12
    mov esi, ebx
    inc ebx
    call json_at
    mov r14, rax
    mov rdi, rax
    mov rsi, r15
    call json_get
    mov rdi, rax
    mov rsi, r13
    call json_is
    test eax, eax
    jz 1b
    mov rax, r14
    EPILOGUE
3:  lea rax, [rip + .Lk_id]
    cmp r15, rax
    je 4f
    mov r15, rax
    jmp 0b
4:  xor eax, eax
    EPILOGUE

# optid_keep(slot, option or 0): the slot keeps the option's id (nothing without one)
optid_keep:
    PROLOGUE
    mov rbx, rdi
    xor eax, eax
    test rsi, rsi
    jz 1f
    mov rdi, rsi
    lea rsi, [rip + .Lk_id]
    xor edx, edx
    call cz
1:  mov rdi, rbx
    mov rsi, rax
    call keep
    EPILOGUE

# levels_add(AMO* or 0): the thought levels (eff_opts) as the model's effort levels
levels_add:
    PROLOGUE
    mov r12, rdi
    mov r13, [rip + eff_opts]
    test r13, r13
    jz 9f
    test r12, r12
    jz 9f
    xor ebx, ebx
1:  mov rdi, r13
    call json_len
    cmp ebx, eax
    jae 9f
    mov rdi, r13
    mov esi, ebx
    inc ebx
    call json_at
    mov r14, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_value]
    xor edx, edx
    call cz
    cmp byte ptr [rax], 0
    je 1b
    mov rdi, r14
    lea rsi, [rip + .Lk_name]
    mov edx, 1
    call cz
    mov rdi, r12
    lea rsi, [rip + czb]
    lea rdx, [rip + czb + 256]
    call agentcfg_level
    jmp 1b
9:  EPILOGUE

# models_add(AGC*, options): each option (a group's own options too) as a model of the list being made
models_add:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    xor ebx, ebx
1:  mov rdi, r13
    call json_len
    cmp ebx, eax
    jae 9f
    mov rdi, r13
    mov esi, ebx
    inc ebx
    call json_at
    mov r14, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_options]
    call json_get
    mov r15, rax
    mov rdi, rax
    call json_type
    cmp eax, JT_ARR
    jne 2f
    mov rdi, r12
    mov rsi, r15
    call models_add
    jmp 1b
2:  mov rdi, r14
    mov rsi, [rip + mkey]
    xor edx, edx
    call cz
    cmp byte ptr [rax], 0
    je 1b
    mov rdi, r14
    lea rsi, [rip + .Lk_name]
    mov edx, 1
    call cz
    mov rdi, r14
    lea rsi, [rip + .Lk_description]
    mov edx, 2
    call cz
    mov rdi, r12
    lea rsi, [rip + czb]
    lea rdx, [rip + czb + 256]
    lea rcx, [rip + czb + 512]
    xor r8d, r8d
    cmp qword ptr [rip + eff_opts], 0
    je 3f
    mov r8d, AMOF_EFFORT
3:  call agentcfg_model
    mov rdi, rax
    call levels_add
    jmp 1b
9:  EPILOGUE

# modes_from(AL*, option): the mode option's values as the modes offered, its current one in effect
modes_from:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx + AL_as]
    mov r15, [rax + AS_acp]
    lea rdi, [rip + rsb]
    call sb_clear
    mov rdi, r12
    lea rsi, [rip + .Lk_options]
    call json_get
    mov r13, rax
    xor r14d, r14d
1:  mov rdi, r13
    call json_len
    cmp r14d, eax
    jae 3f
    cmp r14d, 16
    jae 3f
    mov rdi, r13
    mov esi, r14d
    inc r14d
    call json_at
    mov [rsp], rax
    lea rax, [rip + opt_keys]
    mov [rsp + 8], rax
2:  mov rax, [rsp + 8]
    mov rsi, [rax]
    test rsi, rsi
    jz 1b
    add qword ptr [rsp + 8], 8
    mov rdi, [rsp]
    call jstr
    lea rdi, [rip + rsb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + rsb]
    xor esi, esi
    call sb_push_byte
    jmp 2b
3:  mov rdi, [r15 + ACS_modes]
    call mem_free
    mov rdi, [rip + rsb + SB_ptr]
    mov rsi, [rip + rsb + SB_len]
    call mem_dup
    mov [r15 + ACS_modes], rax
    mov [r15 + ACS_nmodes], r14
    mov rdi, r12
    lea rsi, [rip + .Lk_current_value]
    call jstr
    test rdx, rdx
    jz 9f
    mov rdi, rbx
    mov rsi, rax
    call ev_mode
9:  EPILOGUE

# FN acp_config_take(AL*, options): the agent's config options as they are now (nothing unless a list).
#   Locals: [rsp] the thought level's option, [rsp + 8] the model's
FN acp_config_take
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rsi
    call json_type
    cmp eax, JT_ARR
    jne 9f
    mov rax, [rbx + AL_as]
    mov r15, [rax + AS_acp]
    and dword ptr [r15 + ACS_flags], ~ACSF_LEGACY
    lea rax, [rip + .Lk_value]
    mov [rip + mkey], rax
    mov rdi, r12                # the mode
    lea rsi, [rip + .Lc_mode]
    call cfg_find
    mov r13, rax
    lea rdi, [r15 + ACS_cfg_mode]
    mov rsi, rax
    call optid_keep
    test r13, r13
    jz 1f
    mov rdi, rbx
    mov rsi, r13
    call modes_from
1:  mov rdi, r12                # the thought level
    lea rsi, [rip + .Lc_effort]
    call cfg_find
    mov [rsp], rax
    lea rdi, [r15 + ACS_cfg_effort]
    mov rsi, rax
    call optid_keep
    xor eax, eax
    mov rdi, [rsp]
    test rdi, rdi
    jz 2f
    lea rsi, [rip + .Lk_options]
    call json_get
2:  mov [rip + eff_opts], rax
    mov rdi, r12                # the model
    lea rsi, [rip + .Lc_model]
    call cfg_find
    mov [rsp + 8], rax
    lea rdi, [r15 + ACS_cfg_model]
    mov rsi, rax
    call optid_keep
    mov edi, AG_ACP             # the lists
    call agentcfg_get
    mov r13, rax
    mov rdi, rax
    call agentcfg_need
    mov rdi, r13
    mov esi, AGL_MODELS
    call agentcfg_lists_begin
    mov rdi, [rsp + 8]
    test rdi, rdi
    jz 3f
    lea rsi, [rip + .Lk_options]
    call json_get
    mov rdi, r13
    mov rsi, rax
    call models_add
    jmp 4f
3:  cmp qword ptr [rip + eff_opts], 0   # levels and no model list: one model stands for the agent's own
    je 4f
    mov rdi, r13
    lea rsi, [rip + .Lv_default]
    lea rdx, [rip + .Ll_default]
    lea rcx, [rip + .Lempty]
    mov r8d, AMOF_EFFORT
    call agentcfg_model
    mov rdi, rax
    call levels_add
4:  mov rdi, r13
    call agentcfg_lists_end
    mov qword ptr [rip + eff_opts], 0
    mov rdi, rbx
    call ev_config
    mov rdi, [rsp + 8]          # what is in effect
    test rdi, rdi
    jz 5f
    lea rsi, [rip + .Lk_current_value]
    call jstr
    test rdx, rdx
    jz 5f
    mov rdi, rbx
    mov rsi, rax
    call ev_model
5:  mov rdi, [rsp]
    test rdi, rdi
    jz 9f
    lea rsi, [rip + .Lk_current_value]
    call jstr
    test rdx, rdx
    jz 9f
    mov rdi, rbx
    mov rsi, rax
    call ev_effort
9:  EPILOGUE

# opts_take(AL*, result): a session's answer: its config options, else its models, else none (the lists of
#   another agent go); then the project's own model and effort where the agent started with others
opts_take:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx + AL_as]
    mov r15, [rax + AS_acp]
    mov rdi, rsi
    lea rsi, [rip + .Lk_config_options]
    call json_get
    mov r13, rax
    mov rdi, rax
    call json_type
    cmp eax, JT_ARR
    jne 1f
    mov rdi, rbx
    mov rsi, r13
    call acp_config_take
    jmp 5f
1:  lea rdi, [r15 + ACS_cfg_model]
    xor esi, esi
    call keep
    lea rdi, [r15 + ACS_cfg_effort]
    xor esi, esi
    call keep
    lea rdi, [r15 + ACS_cfg_mode]
    xor esi, esi
    call keep
    and dword ptr [r15 + ACS_flags], ~ACSF_LEGACY
    mov qword ptr [rip + eff_opts], 0
    lea rax, [rip + .Lk_model_id]
    mov [rip + mkey], rax
    mov edi, AG_ACP
    call agentcfg_get
    mov r14, rax
    mov rdi, rax
    call agentcfg_need
    mov rdi, r14
    mov esi, AGL_MODELS
    call agentcfg_lists_begin
    mov rdi, r12
    lea rsi, [rip + .Lk_models]
    call json_get
    mov r13, rax
    mov rdi, rax
    call json_type
    cmp eax, JT_OBJ
    jne 2f
    or dword ptr [r15 + ACS_flags], ACSF_LEGACY
    mov rdi, r13
    lea rsi, [rip + .Lk_available_models]
    call json_get
    mov rdi, r14
    mov rsi, rax
    call models_add
2:  mov rdi, r14
    call agentcfg_lists_end
    mov rdi, rbx
    call ev_config
    test dword ptr [r15 + ACS_flags], ACSF_LEGACY
    jz 5f
    mov rdi, r13
    lea rsi, [rip + .Lk_current_model]
    call jstr
    test rdx, rdx
    jz 5f
    mov rdi, rbx
    mov rsi, rax
    call ev_model
5:  mov edi, AG_ACP             # the project's choices
    call agentcfg_get
    mov r12, rax
    lea r13, [r12 + AGC_model]
    cmp byte ptr [r13], 0
    je 6f
    lea rdi, [rbx + AL_model]
    mov rsi, r13
    call strcmp_eq
    test eax, eax
    jnz 6f
    mov rdi, rbx
    mov rsi, r13
    call acp_set_model
6:  lea r13, [r12 + AGC_effort]
    cmp byte ptr [r13], 0
    je 9f
    lea rdi, [rbx + AL_effort]
    mov rsi, r13
    call strcmp_eq
    test eax, eax
    jnz 9f
    mov rdi, rbx
    mov rsi, r13
    call acp_set_effort
9:  EPILOGUE

# up(AL* or 0) -> eax 1 when its agent runs and its session has an id (something can be asked of it)
up:
    xor eax, eax
    test rdi, rdi
    jz 9f
    cmp dword ptr [rdi + AL_cn + CN_state], CN_UP
    jne 9f
    mov rcx, [rdi + AL_as]
    mov rcx, [rcx + AS_acp]
    cmp qword ptr [rcx + ACS_sid], 0
    je 9f
    mov eax, 1
9:  ret

# set_cfg(AL*, id cstr, value cstr) -> eax 1 written: session/set_config_option {sessionId, configId, value}
set_cfg:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, rbx
    lea rsi, [rip + .Lm_set_config]
    mov edx, OA_CFG
    call req
    mov rdi, rbx
    call w_sid
    lea rdi, [rip + .Lk_config_id]
    mov rsi, r12
    call w_kc
    lea rdi, [rip + .Lk_value]
    mov rsi, r13
    call w_kc
    mov rdi, rbx
    call req_send
    EPILOGUE

# acp_set_model(AL* or 0, value cstr) -> eax 1 when it is the project's model now (one of the listed): a
#   session that runs is asked at once and shows it
acp_set_model:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov edi, AG_ACP
    call agentcfg_get
    mov r13, rax
    mov rdi, rax
    call agentcfg_need
    mov rdi, r12
    call strlen
    mov r14, rax
    test rax, rax
    jz 8f
    cmp rax, 63
    ja 8f
    mov rdi, r13
    mov rsi, r12
    mov rdx, r14
    call agentcfg_find_model
    test rax, rax
    jz 8f
    mov rdi, r13
    mov esi, AGF_MODEL
    mov rdx, r12
    mov rcx, r14
    call agentcfg_set
    mov rdi, r13
    call agentcfg_save
    mov rdi, rbx
    call up
    test eax, eax
    jz 7f
    mov rax, [rbx + AL_as]
    mov r15, [rax + AS_acp]
    mov rsi, [r15 + ACS_cfg_model]
    test rsi, rsi
    jz 1f
    mov rdi, rbx
    mov rdx, r12
    call set_cfg
    jmp 2f
1:  test dword ptr [r15 + ACS_flags], ACSF_LEGACY
    jz 7f
    mov rdi, rbx
    lea rsi, [rip + .Lm_set_model]
    mov edx, OA_OTHER
    call req
    mov rdi, rbx
    call w_sid
    lea rdi, [rip + .Lk_model_id]
    mov rsi, r12
    call w_kc
    mov rdi, rbx
    call req_send
2:  cmp dword ptr [rbx + AL_cn + CN_state], CN_UP
    jne 7f
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r14
    call ev_model
7:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# acp_set_effort(AL* or 0, id cstr) -> eax 1 when it is the project's effort level now
acp_set_effort:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov edi, AG_ACP
    call agentcfg_get
    mov r13, rax
    mov rdi, rax
    call agentcfg_need
    mov rdi, r12
    call strlen
    mov r14, rax
    test rax, rax
    jz 8f
    cmp rax, 15
    ja 8f
    mov rdi, r13
    mov esi, AGF_EFFORT
    mov rdx, r12
    mov rcx, r14
    call agentcfg_set
    mov rdi, r13
    call agentcfg_save
    mov rdi, rbx
    call up
    test eax, eax
    jz 7f
    mov rax, [rbx + AL_as]
    mov r15, [rax + AS_acp]
    mov rsi, [r15 + ACS_cfg_effort]
    test rsi, rsi
    jz 7f
    mov rdi, rbx
    mov rdx, r12
    call set_cfg
    cmp dword ptr [rbx + AL_cn + CN_state], CN_UP
    jne 7f
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r14
    call ev_effort
7:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# cur_model(AS* or 0) -> rax the model the conversation uses (AMO*), else the first listed; 0 without a list
cur_model:
    PROLOGUE
    mov rbx, rdi
    mov edi, AG_ACP
    call agentcfg_get
    mov r12, rax
    mov rdi, rbx
    mov rsi, rax
    call agentcfg_current
    test rax, rax
    jnz 9f
    cmp qword ptr [r12 + AGC_models + VEC_len], 0
    je 9f
    mov rax, [r12 + AGC_models + VEC_ptr]
    mov rax, [rax]
9:  EPILOGUE

# effort_step(AL* or 0, how ptr, len): the effort row: "+" a level up, "-" down, "~" round, else that level
effort_step:
    PROLOGUE 32
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp r13, 1
    je 1f
    cmp r13, 15                 # an id
    ja 9f
    lea rdi, [rsp]
    mov rsi, r12
    mov rdx, r13
    mov byte ptr [rdi + rdx], 0
    call memmove
    mov rdi, rbx
    lea rsi, [rsp]
    call acp_set_effort
    EPILOGUE
1:  xor edi, edi                # (a draft's: AL* 0)
    test rbx, rbx
    jz 11f
    mov rdi, [rbx + AL_as]
11: call cur_model
    test rax, rax
    jz 9f
    mov r14, rax
    mov r15, [r14 + AMO_levels + VEC_len]
    test r15, r15
    jz 9f
    mov edi, AG_ACP
    call agentcfg_get
    xor edi, edi
    test rbx, rbx
    jz 12f
    mov rdi, [rbx + AL_as]
12: mov rsi, rax
    mov rdx, r14
    call agentcfg_effort
    mov ecx, -1                 # its index, -1 none
    test rax, rax
    jz 2f
    sub rax, [r14 + AMO_levels + VEC_ptr]
    xor edx, edx
    mov ecx, AEL_SIZE
    div rcx
    mov ecx, eax
2:  movzx eax, byte ptr [r12]
    mov edx, ecx
    cmp eax, '+'
    jne 3f
    inc edx
    cmp edx, r15d
    jb 5f
    lea edx, [r15 - 1]
    jmp 5f
3:  cmp eax, '-'
    jne 4f
    dec edx
    jns 5f
    xor edx, edx
    jmp 5f
4:  inc edx                     # "~": round
    cmp edx, r15d
    jb 5f
    xor edx, edx
5:  cmp edx, ecx
    je 9f
    imul rax, rdx, AEL_SIZE
    add rax, [r14 + AMO_levels + VEC_ptr]
    mov rdi, rbx
    mov rsi, [rax + AEL_id]
    call acp_set_effort
9:  EPILOGUE

# shows_model(AS* or 0, kind) -> eax 1 with a model list, rdx the current model's name
shows_model:
    PROLOGUE
    mov rbx, rdi
    mov edi, AG_ACP
    call agentcfg_get
    mov r12, rax
    xor eax, eax
    cmp qword ptr [r12 + AGC_models + VEC_len], 0
    je 9f
    mov rdi, rbx
    mov rsi, r12
    call agentcfg_current
    test rdx, rdx
    jnz 8f
    mov rdi, rbx
    call cur_model
    xor edx, edx
    test rax, rax
    jz 8f
    mov rdx, [rax + AMO_label]
8:  test rdx, rdx               # "NAME ›": the row opens the models picker
    jz 81f
    mov rsi, rdx
    lea rdi, [rip + model_tr]
    xor ecx, ecx
82: mov al, [rsi + rcx]
    test al, al
    jz 83f
    cmp ecx, 80
    jae 83f
    mov [rdi + rcx], al
    inc ecx
    jmp 82b
83: lea rsi, [rip + .Ln_more]
84: mov al, [rsi]
    mov [rdi + rcx], al
    inc rsi
    inc ecx
    test al, al
    jnz 84b
    mov rdx, rdi
81: mov eax, 1
9:  xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
    EPILOGUE

# shows_modes(AS* or 0, kind) -> eax 1, rdx "⇧Tab": the key that cycles the modes in the box
shows_modes:
    mov eax, 1
    lea rdx, [rip + .Ln_shtab]
    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
    ret

# shows_effort(AS* or 0, kind) -> eax 1 when the model has effort levels; rdx "(Level)" of the one in effect,
#   r8 its id, r9 the model
shows_effort:
    PROLOGUE
    mov rbx, rdi
    call cur_model
    xor r12d, r12d
    xor r13d, r13d
    xor r14d, r14d
    mov r15, rax
    test rax, rax
    jz 9f
    cmp qword ptr [rax + AMO_levels + VEC_len], 0
    je 9f
    mov r12d, 1
    mov edi, AG_ACP
    call agentcfg_get
    mov rdi, rbx
    mov rsi, rax
    mov rdx, r15
    call agentcfg_effort
    test rax, rax
    jz 9f
    mov r14, [rax + AEL_id]
    mov r13, [rax + AEL_label]
    cmp byte ptr [r13], 0
    jne 5f
    mov r13, r14
5:  lea rdi, [rip + effort_sfx]
    mov byte ptr [rdi], '('
    inc rdi
    xor ecx, ecx
6:  movzx eax, byte ptr [r13 + rcx]
    test eax, eax
    jz 7f
    cmp ecx, 40
    jae 7f
    mov [rdi + rcx], al
    inc ecx
    jmp 6b
7:  mov byte ptr [rdi + rcx], ')'
    mov byte ptr [rdi + rcx + 1], 0
    lea r13, [rip + effort_sfx]
9:  mov rdx, r13
    mov r8, r14
    mov r9, r15
    xor ecx, ecx
    mov eax, r12d
    EPILOGUE

# FN acp_ctx_on() -> eax 1 while the thread shown (or the one being written) is about the project
FN acp_ctx_on
    sub rsp, 8
    call agents_viewed
    mov rdi, rax
    lea rsi, [rip + .Lo_noctx]
    call acp_opt_has
    test eax, eax
    setz al
    movzx eax, al
    add rsp, 8
    ret

# FN acp_ctx_toggle(): the "+" menu's Project context: on or off for the thread shown
FN acp_ctx_toggle
    xor edi, edi
    mov esi, ACX_NOCTX
    xor edx, edx
    xor ecx, ecx
    jmp acp_action

# shows_ctx(AS* or 0, kind) -> eax 1, ecx APRF_ON while the conversation is about the project
shows_ctx:
    PROLOGUE
    lea rsi, [rip + .Lo_noctx]
    call acp_opt_has
    xor ecx, ecx
    test eax, eax
    jnz 1f
    mov ecx, APRF_ON
1:  xor edx, edx
    xor r8d, r8d
    xor r9d, r9d
    mov eax, 1
    EPILOGUE

# shows_mcp(AS* or 0, kind) -> eax 1, rdx "(N on)"
shows_mcp:
    PROLOGUE
    mov rbx, rdi
    xor r12d, r12d
    xor r13d, r13d
1:  call acp_mcp_count
    cmp r12, rax
    jae 2f
    mov rdi, rbx
    mov rsi, r12
    inc r12
    call acp_mcp_on
    add r13d, eax
    jmp 1b
2:  lea rdi, [rip + rsb]        # "N of M on"
    call sb_clear
    lea rdi, [rip + rsb]
    mov rsi, r13
    call sb_push_u64
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Ln_of]
    call sb_push_cstr
    lea rdi, [rip + rsb]
    mov rsi, r12
    call sb_push_u64
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Ln_on]
    call sb_push_cstr
    lea rdi, [rip + rsb]
    xor esi, esi
    call sb_push_byte
    mov rdx, [rip + rsb + SB_ptr]
    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
    mov eax, 1
    EPILOGUE

# shows_skills(AS* or 0) -> eax 1, rdx "(N of M on)": the Skills row's note
shows_skills:
    PROLOGUE
    mov rbx, rdi
    call acp_skills_scan
    xor r12d, r12d
    xor r13d, r13d
1:  call acp_skill_count
    cmp r12, rax
    jae 2f
    mov rdi, rbx
    mov rsi, r12
    inc r12
    call acp_skill_on
    add r13d, eax
    jmp 1b
2:  lea rdi, [rip + ksb]
    call sb_clear
    lea rdi, [rip + ksb]
    mov rsi, r13
    call sb_push_u64
    lea rdi, [rip + ksb]
    lea rsi, [rip + .Ln_skills_on]
    call sb_push_cstr
    lea rdi, [rip + ksb]
    mov rsi, r12
    call sb_push_u64
    lea rdi, [rip + ksb]
    lea rsi, [rip + .Ln_skills_tail]
    call sb_push_cstr
    lea rdi, [rip + ksb]
    xor esi, esi
    call sb_push_byte
    mov rdx, [rip + ksb + SB_ptr]
    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
    mov eax, 1
    EPILOGUE

# shows_threads / shows_cfg / shows_plain(AS* or 0, kind) -> eax 1, rdx the shortcut of Toggle threads (the
#   agents panel) / of the settings file / none
shows_threads:
    lea rdi, [rip + cmd_toggle_agents]
    jmp shows_keys
shows_cfg:
    lea rdi, [rip + cmd_open_config]
shows_keys:
    PROLOGUE
    call cmd_for_fn
    xor edx, edx
    test rax, rax
    jz 1f
    mov rdi, rax
    call keys_for
    mov rdx, rax
1:  mov eax, 1
    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
    EPILOGUE
shows_plain:
    mov eax, 1
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
    ret

# acp_menu(AS* or 0, APM** out) -> eax n: the command menu's actions
acp_menu:
    lea rax, [rip + menu_tbl]
    mov [rsi], rax
    lea rax, [rip + menu_end]
    lea rcx, [rip + menu_tbl]
    sub rax, rcx
    xor edx, edx
    mov ecx, APM_SIZE
    div ecx
    ret

# ---- sign-in (authenticate) ----

# auth_take(AL*, initialize's result): its authMethods kept (ACS_auth: "ID\0NAME\0" each, at most 8)
auth_take:
    PROLOGUE 16
    mov rbx, rdi
    mov rax, [rbx + AL_as]
    mov r15, [rax + AS_acp]
    mov rdi, [r15 + ACS_auth]
    call mem_free
    mov qword ptr [r15 + ACS_auth], 0
    mov qword ptr [r15 + ACS_nauth], 0
    mov rdi, rsi
    lea rsi, [rip + .Lk_auth_methods]
    call json_get
    mov r12, rax
    lea rdi, [rip + rsb]
    call sb_clear
    xor r13d, r13d
    xor r14d, r14d              # kept
1:  mov rdi, r12
    call json_len
    cmp r13d, eax
    jae 3f
    cmp r14d, 8
    jae 3f
    mov rdi, r12
    mov esi, r13d
    inc r13d
    call json_at
    mov [rsp], rax
    mov rdi, rax
    lea rsi, [rip + .Lk_id]
    call jstr
    test rdx, rdx
    jz 1b
    mov [rsp + 8], rdx
    lea rdi, [rip + rsb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + rsb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rsp]              # its name, else its id
    lea rsi, [rip + .Lk_name]
    call jstr
    test rdx, rdx
    jnz 2f
    mov rdi, [rsp]
    lea rsi, [rip + .Lk_id]
    call jstr
2:  lea rdi, [rip + rsb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + rsb]
    xor esi, esi
    call sb_push_byte
    inc r14d
    jmp 1b
3:  test r14d, r14d
    jz 9f
    mov rdi, [rip + rsb + SB_ptr]
    mov rsi, [rip + rsb + SB_len]
    call mem_dup
    mov [r15 + ACS_auth], rax
    mov [r15 + ACS_nauth], r14
9:  EPILOGUE

# auth_at(ACS*, i) -> rax its id, rdx its name (cstrs), rax 0 none
auth_at:
    mov rax, [rdi + ACS_auth]
    test rax, rax
    jz 8f
    cmp rsi, [rdi + ACS_nauth]
    jae 8f
1:  mov rdx, rax                # past i pairs
    test rsi, rsi
    jz 4f
2:  cmp byte ptr [rax], 0
    je 3f
    inc rax
    jmp 2b
3:  inc rax
21: cmp byte ptr [rax], 0
    je 31f
    inc rax
    jmp 21b
31: inc rax
    dec rsi
    jmp 1b
4:  mov rdx, rax
5:  cmp byte ptr [rdx], 0
    je 6f
    inc rdx
    jmp 5b
6:  inc rdx
    ret
8:  xor eax, eax
    xor edx, edx
    ret

# ask_auth(AL*): session/new answered "not signed in": flint's card with the agent's methods (ALS_HELD: the
#   prompts wait); a pick sends authenticate (ACX_AUTHANS)
ask_auth:
    PROLOGUE
    mov rbx, rdi
    mov rax, [rbx + AL_as]
    mov r15, [rax + AS_acp]
    xor r12d, r12d
1:  mov rdi, r15
    mov rsi, r12
    call auth_at
    test rax, rax
    jz 2f
    lea rcx, [rip + au_opts]
    mov [rcx + r12*8], rdx
    inc r12
    jmp 1b
2:  lea rdi, [rip + rsb]
    call sb_clear
    mov rdi, [r15 + ACS_agent]
    call acp_agent_title
    lea rdi, [rip + rsb]
    mov rsi, rax
    call sb_push_cstr
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Lq_auth]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, ALS_HELD
    call agent_state_set
    mov rdi, rbx
    mov esi, AQK_AUTH
    mov rdx, [rip + rsb + SB_ptr]
    mov rcx, [rip + rsb + SB_len]
    lea r8, [rip + au_opts]
    mov r9, r12
    call agent_own_card
    EPILOGUE

# auth_pick(AL*, n): authenticate with method n; its answer starts the session
auth_pick:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    test rbx, rbx
    jz 9f
    mov rax, [rbx + AL_as]
    mov r15, [rax + AS_acp]
    mov rdi, r15
    mov rsi, r12
    call auth_at
    test rax, rax
    jz 9f
    mov r13, rax
    mov r14, rdx
    lea rdi, [rip + rsb]        # an info row: where the sign-in goes on
    call sb_clear
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Ln_auth]
    call sb_push_cstr
    lea rdi, [rip + rsb]
    mov rsi, r14
    call sb_push_cstr
    lea rdi, [rip + rsb]
    lea rsi, [rip + .Ln_auth2]
    call sb_push_cstr
    mov rdi, [rbx + AL_as]
    mov esi, R_INFO
    mov rdx, [rip + rsb + SB_ptr]
    mov rcx, [rip + rsb + SB_len]
    xor r8d, r8d
    call agents_msg_add
    mov rdi, rbx
    mov esi, ALS_STARTING
    call agent_state_set
    mov rdi, rbx
    lea rsi, [rip + .Lm_authenticate]
    mov edx, OA_AUTH
    call req
    lea rdi, [rip + .Lk_method_id]
    mov rsi, r13
    call w_kc
    mov rdi, rbx
    call req_send
9:  EPILOGUE

# FN acp_list_ask(AS*) -> eax 1 asked: session/list to its agent, when it runs and offers it (acp_list.s)
FN acp_list_ask
    PROLOGUE
    xor eax, eax
    mov r12, [rdi + AS_live]
    test r12, r12
    jz 9f
    mov rax, [rdi + AS_acp]
    test rax, rax
    jz 8f
    test dword ptr [rax + ACS_caps], ACC_LIST
    jz 8f
    cmp dword ptr [r12 + AL_cn + CN_state], CN_UP
    jne 8f
    mov rdi, r12
    lea rsi, [rip + .Lm_list]
    mov edx, OA_LIST
    call req
    mov rdi, r12
    call w_cwd_only
    mov rdi, r12
    call req_send
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
9:  EPILOGUE

# w_cwd_only(AL*): "cwd":FOLDER into cw: the project
w_cwd_only:
    PROLOGUE
    mov rsi, [rip + g_project]
    test rsi, rsi
    jnz 1f
    lea rsi, [rip + .Lslash]
1:  lea rdi, [rip + .Lk_cwd]
    call w_kc
    EPILOGUE

# acp_action(AL* or 0, act, ptr, len) -> eax 1 done: the effort row (ACT_EFFORT), the MCP servers' menu
#   (ACT_MCP), the project's context on or off for the conversation (ACX_NOCTX)
acp_action:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13, rdx
    mov r14, rcx
    cmp r12d, ACX_AUTHANS       # a sign-in method picked
    jne 0f
    mov rdi, rbx
    mov rsi, r13
    call auth_pick
    mov eax, 1
    EPILOGUE
0:  cmp r12d, ACT_EFFORT
    jne 1f
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r14
    call effort_step
    mov eax, 1
    EPILOGUE
1:  cmp r12d, ACT_MCP
    jne 11f
    call acp_mcp_menu
    mov eax, 1
    EPILOGUE
11: cmp r12d, ACT_PLUGINS       # Skills (acp_skills.s)
    jne 12f
    call acp_skills_menu
    mov eax, 1
    EPILOGUE
12: cmp r12d, ACT_HOOKS         # Toggle threads: the panel
    jne 13f
    call cmd_toggle_agents
    mov eax, 1
    EPILOGUE
13: cmp r12d, ACT_PERMS         # Reload agent: its program starts again (at the next message)
    jne 14f
    mov rdi, rbx
    test rdi, rdi
    jz 131f
    mov rdi, [rbx + AL_as]
    jmp 132f
131: call agents_viewed
    mov rdi, rax
132: test rdi, rdi
    jz 133f
    call acp_restart
133: mov eax, 1
    EPILOGUE
14: cmp r12d, ACT_SANDBOX       # Agent settings: Settings, at its Agents section
    jne 2f
    call acp_open_settings
    mov eax, 1
    EPILOGUE
2:  cmp r12d, ACX_NOCTX
    jne 8f
    test rbx, rbx
    jz 3f
    mov rax, [rbx + AL_as]
    jmp 4f
3:  call agents_viewed
4:  mov r15, rax                # (0: a conversation being written, nothing typed yet)
    mov rdi, rax
    lea rsi, [rip + .Lo_noctx]
    call acp_opt_has
    xor r12d, r12d
    test eax, eax
    setz r12b                   # 1: without the project from now on
    mov rdi, r15
    lea rsi, [rip + .Lo_noctx]
    mov edx, r12d
    call acp_opt_set
    lea r13, [rip + .Ln_ctx_on]
    test r12d, r12d
    jz 5f
    lea r13, [rip + .Ln_ctx_off]
    test r15, r15
    jz 5f
    mov rax, [r15 + AS_acp]
    cmp qword ptr [rax + ACS_sid], 0
    je 5f
    lea r13, [rip + .Ln_ctx_off_kept]
5:  test r15, r15
    jnz 51f
    mov rdi, r13
    call app_toast
    jmp 52f
51: mov rdi, r13
    call strlen
    mov rdi, r15
    mov esi, R_INFO
    mov rdx, r13
    mov rcx, rax
    xor r8d, r8d
    call agents_msg_add
52: mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# turn_err(AL*, ptr, len): a turn failed with these words: the error block shows them with Retry
turn_err:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rdi, [rbx + AL_report]
    call sb_clear
    lea rdi, [rbx + AL_report]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    or dword ptr [rbx + AL_flags], ALF_TURNERR
    and dword ptr [rbx + AL_flags], ~ALF_ERRGONE
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# FN acp_retry(AS*) -> eax 1 sent: the error block's Retry after a failed turn: the prompt sent last goes again
FN acp_retry
    PROLOGUE
    mov rbx, rdi
    xor eax, eax
    mov r12, [rbx + AS_acp]
    test r12, r12
    jz 9f
    mov rax, [rbx + AS_live]
    test rax, rax
    jz 1f
    and dword ptr [rax + AL_flags], ~ALF_TURNERR
1:  xor eax, eax
    cmp qword ptr [r12 + ACS_last], 0
    je 9f
    mov rdi, [r12 + ACS_last]   # (a copy: sending replaces ACS_last)
    mov rsi, [r12 + ACS_lastlen]
    call mem_dup
    mov r13, rax
    mov rdi, rbx
    mov rsi, rax
    mov rdx, [r12 + ACS_lastlen]
    call agent_send
    mov rdi, r13
    call mem_free
    mov eax, 1
9:  EPILOGUE

# FN acp_restart(AS*): what its agent is started with changed (its MCP servers): a program that runs and has
#   nothing to do ends, and starts again with the next prompt; a note says so
FN acp_restart
    PROLOGUE
    mov rbx, rdi
    cmp dword ptr [rbx + AS_kind], AG_ACP
    jne 9f
    mov r12, [rbx + AS_live]
    test r12, r12
    jz 9f
    cmp dword ptr [r12 + AL_cn + CN_state], CN_UP
    jne 9f
    lea r13, [rip + .Ln_mcp_later]
    cmp dword ptr [r12 + AL_state], ALS_READY
    jne 1f
    or dword ptr [r12 + AL_flags], ALF_ENDING
    lea rdi, [r12 + AL_cn]
    call conn_end_input
    lea r13, [rip + .Ln_mcp_next]
1:  mov rdi, r13
    call strlen
    mov rdi, rbx
    mov esi, R_INFO
    mov rdx, r13
    mov rcx, rax
    xor r8d, r8d
    call agents_msg_add
9:  EPILOGUE

.bss
.p2align 3
mode_tbl: .zero AMD_SIZE * 16

.section .rodata
.p2align 3
.globl acp_drv
acp_drv:
    .long AG_ACP, DRVC_NEW | DRVC_RESUME | DRVC_MODES | DRVC_MODELS | DRVC_EFFORT | DRVC_PARTS | DRVC_CONTEXT | DRVC_MENTIONS
    .quad .Lname, acp_start, acp_send, acp_stop, acp_answer, acp_release, acp_held, acp_auth, acp_none
    .quad acp_modes, acp_set_mode, acp_set_model, acp_set_effort, acp_none
    .quad acp_none, acp_reply, acp_action
    .quad acp_menu              # DRV_menu
    .quad .Lhint                # DRV_hint
    .quad acp_none              # DRV_ended
    .quad 0                     # DRV_brand
    .quad verbs                 # DRV_verbs
    .quad 0                     # DRV_tips
    .quad acp_none              # DRV_task
    .quad 0                     # DRV_words
    .long 0, 0                  # DRV_glyph
    .long SRCF_PUSHED, 0        # DRV_src: flint keeps its sessions itself (acp_store.s)
    .quad acp_open, acp_src_name, acp_key, acp_loading, acp_rows, 0
    .quad 0                     # DRV_list_top
verbs: .quad .Lverb, 0
hue_tbl:
    .quad .Lh_auto
    .long T_WARNING, 0
    .quad .Lh_bypass
    .long T_WARNING, 0
    .quad .Lh_yolo
    .long T_WARNING, 0
    .quad .Lh_dont
    .long T_WARNING, 0
    .quad .Lh_plan
    .long T_INFO, 0
    .quad .Lh_ask
    .long T_INFO, 0
    .quad .Lh_read
    .long T_INFO, 0
    .quad .Lh_code
    .long T_SUCCESS, 0
    .quad .Lh_edit
    .long T_SUCCESS, 0
    .quad .Lh_accept
    .long T_SUCCESS, 0
    .quad .Lh_write
    .long T_SUCCESS, 0
    .quad 0
.Lh_auto: .asciz "auto"
.Lh_bypass: .asciz "bypass"
.Lh_yolo: .asciz "yolo"
.Lh_dont: .asciz "dont"
.Lh_plan: .asciz "plan"
.Lh_ask: .asciz "ask"
.Lh_read: .asciz "read"
.Lh_code: .asciz "code"
.Lh_edit: .asciz "edit"
.Lh_accept: .asciz "accept"
.Lh_write: .asciz "write"
mode_keys: .quad .Lk_id, .Lk_name, .Lk_description, 0
opt_keys: .quad .Lk_value, .Lk_name, .Lk_description, 0
# the command menu's actions: section, act, label, description, kind, flags, rule
menu_tbl:
    .long APS_CONTEXT, ACT_ATTACH
    .quad .Lm_attach, .Lm_attach_d
    .long APK_ROW, 0
    .quad 0
    .long APS_CONTEXT, ACT_MENTION
    .quad .Lm_mention, .Lm_mention_d
    .long APK_ROW, 0
    .quad 0
    .long APS_CONTEXT, ACX_NOCTX
    .quad .Lm_ctx, .Lm_ctx_d
    .long APK_SWITCH, 0
    .quad shows_ctx
    .long APS_MODEL, ACT_MODEL
    .quad .Lm_model, .Lm_model_d
    .long APK_ROW, 0
    .quad shows_model
    .long APS_MODEL, ACT_MODES
    .quad .Lm_modes, .Lm_modes_d
    .long APK_ROW, 0
    .quad shows_modes
    .long APS_MODEL, ACT_EFFORT
    .quad .Lm_effort, .Lm_effort_d
    .long APK_LEVELS, 0
    .quad shows_effort
    .long APS_CUSTOMIZE, ACT_MCP
    .quad .Lm_mcp, .Lm_mcp_d
    .long APK_ROW, 0
    .quad shows_mcp
    .long APS_CUSTOMIZE, ACT_PLUGINS
    .quad .Lm_skills, .Lm_skills_d
    .long APK_ROW, 0
    .quad shows_skills
    .long APS_SETTINGS, ACT_HOOKS       # (the acts the ACP driver lends these rows: acp_action)
    .quad .Lm_threads, .Lm_threads_d
    .long APK_ROW, 0
    .quad shows_threads
    .long APS_SETTINGS, ACT_PERMS
    .quad .Lm_reload, .Lm_reload_d
    .long APK_ROW, 0
    .quad shows_plain
    .long APS_SETTINGS, ACT_SANDBOX
    .quad .Lm_agset, .Lm_agset_d
    .long APK_ROW, 0
    .quad shows_cfg
menu_end:
.Lm_attach: .asciz "Attach file\342\200\246"
.Lm_attach_d: .asciz "Send a file or an image with your message"
.Lm_mention: .asciz "Mention a file\342\200\246"
.Lm_mention_d: .asciz "Put a file's @-mention in the box"
.Lm_ctx: .asciz "Project context"
.Lm_ctx_d: .asciz "Off: a conversation that is not about the open folder"
.Lm_model: .asciz "Model"
.Lm_model_d: .asciz "The model this agent answers with"
.Lm_modes: .asciz "Mode"
.Lm_modes_d: .asciz "How the agent works: ask first, write code, decide by itself"
.Lm_effort: .asciz "Effort"
.Lm_effort_d: .asciz "How hard the model thinks"
.Lm_mcp: .asciz "MCP servers"
.Lm_mcp_d: .asciz "Add, remove, switch on or off: in this thread or all threads"
.Lm_skills: .asciz "Skills"
.Lm_threads: .asciz "Toggle threads"
.Lm_threads_d: .asciz "Show or hide the agents panel"
.Lm_reload: .asciz "Reload agent"
.Lm_reload_d: .asciz "Its program starts again at your next message"
.Lm_agset: .asciz "Agent settings"
.Lm_agset_d: .asciz "Settings, at its Agents section"
.Lm_skills_d: .asciz "Switch skills on or off: in this thread or all threads"
.Ln_skills_on: .asciz " of "
.Ln_skills_tail: .asciz " on"
.Lo_noctx: .asciz "noctx"
.Le_noctx: .asciz "This conversation has no access to the project's files (project context is off)."
.Ln_on: .asciz " on"
.Ln_of: .asciz " of "
.Ln_more: .asciz " \342\200\272"
.Ln_shtab: .asciz "\342\207\247Tab"
.Ln_ctx_on: .asciz "Project context on."
.Ln_ctx_off: .asciz "Project context off: the agent starts in an empty folder, the selection and the open file are not sent, and its requests for files are refused."
.Ln_ctx_off_kept: .asciz "Project context off: the selection and the open file are not sent, and the agent's requests for files are refused. Its session keeps the folder it started in."
.Ln_mcp_next: .asciz "MCP servers changed: the agent starts again with them at your next message."
.Ln_mcp_later: .asciz "MCP servers changed: they apply when the agent next starts."
.Lchat_suffix: .asciz ".acp-chat"
.Lhttp: .asciz "http"
.Lk_type: .asciz "type"
.Lk_url: .asciz "url"
.Lk_headers: .asciz "headers"
.Lk_command: .asciz "command"
.Lk_args: .asciz "args"
.Lk_env: .asciz "env"
.Lk_mcp_caps: .asciz "mcpCapabilities"
.Lk_config_options: .asciz "configOptions"
.Lk_category: .asciz "category"
.Lk_options: .asciz "options"
.Lk_value: .asciz "value"
.Lv_authorization: .asciz "Authorization"
.Lk_current_value: .asciz "currentValue"
.Lk_config_id: .asciz "configId"
.Lk_models: .asciz "models"
.Lk_available_models: .asciz "availableModels"
.Lk_current_model: .asciz "currentModelId"
.Lk_model_id: .asciz "modelId"
.Lm_set_config: .asciz "session/set_config_option"
.Lm_set_model: .asciz "session/set_model"
.Lc_mode: .asciz "mode"
.Lc_model: .asciz "model"
.Lc_effort: .asciz "thought_level"
.Lv_default: .asciz "default"
.Ll_default: .asciz "Default"
stops:                          # a stop reason that is an error, and its row's words
    .quad .Lv_refusal, .Lr_refusal, .Lv_max_tokens, .Lr_max_tokens, .Lv_max_turns, .Lr_max_turns
    .quad 0, 0
.Lname: .asciz "ACP agent"
.Lhint: .asciz "Ask the agent"
.Lverb: .asciz "Working"
.Lempty: .asciz ""
.Lslash: .asciz "/"
.Lk_jsonrpc: .asciz "jsonrpc"
.Lv_two: .asciz "2.0"
.Lk_id: .asciz "id"
.Lk_method: .asciz "method"
.Lk_params: .asciz "params"
.Lk_result: .asciz "result"
.Lk_error: .asciz "error"
.Lk_code: .asciz "code"
.Lk_message: .asciz "message"
.Lk_session_id: .asciz "sessionId"
.Lk_cwd: .asciz "cwd"
.Lk_mcp: .asciz "mcpServers"
.Lk_version: .asciz "protocolVersion"
.Lk_client_caps: .asciz "clientCapabilities"
.Lk_fs: .asciz "fs"
.Lk_read_text: .asciz "readTextFile"
.Lk_write_text: .asciz "writeTextFile"
.Lk_terminal: .asciz "terminal"
.Lm_elicit: .asciz "elicitation/create"
.Lk_mode: .asciz "mode"
.Lv_form: .asciz "form"
.Lk_schema: .asciz "requestedSchema"
.Lk_properties: .asciz "properties"
.Lk_oneof: .asciz "oneOf"
.Lk_anyof: .asciz "anyOf"
.Lk_enum: .asciz "enum"
.Lk_items: .asciz "items"
.Lk_const: .asciz "const"
.Lv_boolean: .asciz "boolean"
.Lv_array: .asciz "array"
.Ls_custom: .ascii "_custom"
.Lo_yes: .asciz "Yes"
.Lq_submit: .asciz "Submit answers"
.Lo_no: .asciz "No"
.Lk_action: .asciz "action"
.Lv_accept: .asciz "accept"
.Lv_decline: .asciz "decline"
.Lk_elicitation: .asciz "elicitation"
.Lk_session: .asciz "session"
.Lk_notices: .asciz "notices"
.Lk_cmeta: .asciz "_meta"
.Lk_tout: .asciz "terminal_output"
.Lk_tdelta: .asciz "terminal_output_delta"
.Lk_client_info: .asciz "clientInfo"
.Lk_name: .asciz "name"
.Lk_title: .asciz "title"
.Lk_description: .asciz "description"
.Lk_cversion: .asciz "version"
.Lv_flint: .asciz "flint"
.Lk_agent_caps: .asciz "agentCapabilities"
.Lk_load_session: .asciz "loadSession"
.Lk_session_caps: .asciz "sessionCapabilities"
.Lk_resume: .asciz "resume"
.Lk_prompt_caps: .asciz "promptCapabilities"
.Lk_embedded: .asciz "embeddedContext"
.Lk_prompt: .asciz "prompt"
.Lv_text: .asciz "text"
.Lk_update: .asciz "update"
.Lk_image: .asciz "image"
.Lv_image: .asciz "image"
.Lv_link: .asciz "resource_link"
.Lk_uri: .asciz "uri"
.Lk_mime: .asciz "mimeType"
.Lk_data: .asciz "data"
.Lquote: .asciz "\""
.Lp_fence: .asciz "\n```\n"
.Lp_fence_end: .asciz "\n```\n"
.Lp_sel: .asciz "Selected lines "
.Lp_of: .asciz " of "
.Lp_at: .asciz " at "
.Lp_file: .asciz "file://"
.Lp_term: .asciz "<terminal name=\""
.Lp_term2: .asciz "\">\n"
.Lp_term3: .asciz "\n</terminal>"
.Lk_stop_reason: .asciz "stopReason"
.Lk_option_id: .asciz "optionId"
.Lk_tool_call: .asciz "toolCall"
.Lk_outcome: .asciz "outcome"
.Lk_path: .asciz "path"
.Lk_line: .asciz "line"
.Lk_limit: .asciz "limit"
.Lk_content: .asciz "content"
.Lk_modes: .asciz "modes"
.Lk_available: .asciz "availableModes"
.Lk_current_mode: .asciz "currentModeId"
.Lk_mode_id: .asciz "modeId"
.Lv_selected: .asciz "selected"
.Lv_cancelled: .asciz "cancelled"
.Lv_end_turn: .asciz "end_turn"
.Lv_error: .asciz "error"
.Lv_refusal: .asciz "refusal"
.Lv_max_tokens: .asciz "max_tokens"
.Lv_max_turns: .asciz "max_turn_requests"
.Lm_initialize: .asciz "initialize"
.Lm_new: .asciz "session/new"
.Lm_load: .asciz "session/load"
.Lm_authenticate: .asciz "authenticate"
.Lm_list: .asciz "session/list"
.Lk_auth_methods: .asciz "authMethods"
.Lk_method_id: .asciz "methodId"
.Lk_list: .asciz "list"
.Lq_auth: .asciz " needs you to sign in. Pick how; the agent signs in itself (it may open a browser). The message you sent waits until you are signed in."
.Ln_auth: .asciz "Signing in: "
.Ln_auth2: .asciz ". Finish it where the agent asks; the conversation starts once you are signed in."
.Lm_resume: .asciz "session/resume"
.Lm_prompt: .asciz "session/prompt"
.Lm_cancel: .asciz "session/cancel"
.Lm_update: .asciz "session/update"
.Lm_set_mode: .asciz "session/set_mode"
.Lm_permission: .asciz "session/request_permission"
.Lm_read: .asciz "fs/read_text_file"
.Lm_write: .asciz "fs/write_text_file"
.Le_method: .asciz "Method not found"
.Le_missing: .asciz "The file does not exist"
.Le_path: .asciz "An absolute path is needed"
.Le_write: .asciz "The file could not be written"
.Lq_allow: .asciz "Allow "
.Lq_this: .asciz "Allow this"
.Ln_fresh: .asciz "The agent could not continue the earlier session. This is a new one: it does not know what was said before."
.Lr_spawn: .asciz "The agent could not be started."
.Lr_busy: .asciz "Too many agents are running. Stop one and send again."
.Lt_missing: .asciz " was not found. Install it, or change the command of "
.Lr_missing2: .asciz " in the config file ([agents] acp.NAME = command)."
.Lr_noagent: .asciz "No ACP agent is set for this conversation. Name one in the config file: [agents] acp.NAME = command."
.Lr_noid: .asciz "The agent made a session without an id."
.Lr_error: .asciz "The agent answered with an error."
.Lr_auth: .asciz " is not signed in. Run it once in a terminal to sign in, then send again."
.Lr_colon: .asciz ": "
.Lr_broke: .asciz ": the connection to it broke."
.Lr_ended: .asciz " ended."
.Lr_said: .asciz " It wrote:\n"
.Lr_unsent: .asciz "The answer could not be sent."
.Lr_refusal: .asciz "The agent refused the request."
.Lr_max_tokens: .asciz "The agent reached its token limit."
.Lr_max_turns: .asciz "The agent reached its limit of requests for one turn."
