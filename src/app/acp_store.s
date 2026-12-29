# ACP agents and their sessions, as flint keeps them (the driver is agent_acp.s, the rows acp_rows.s).
#
# The agents are the config's: [agents] acp.NAME = command line (a program that speaks the Agent Client
# Protocol on its standard input and output: "opencode acp", "gemini --acp", an adapter for Claude Code or
# Codex). The first one named is the default.
#
# A session is an AS of kind AG_ACP with a record of its own (ACS, AS_acp). ACP has no file flint could
# read, so flint keeps what it showed: per project, session_project_file(".acp") lists the sessions that
# got a prompt ("AGENT TAB SID TAB UNIX-SECONDS TAB TITLE", a line each), and next to it a transcript per
# session (".acp-SID.jsonl": {"t":MS,"flint":"user","text":T}, {"t":MS,"u":UPDATE} with the agent's
# session/update as it came, {"t":MS,"flint":"end","reason":R,"text":T}). Opening a session reads its
# transcript into rows (acp_open); nothing starts a program. The sessions are a pushed source of the
# agents panel (SRCF_PUSHED: agent_src_rows lists them through acp_rows).
#
#   acp_cfg_reset(), acp_cfg_key(sec, seclen, key, keylen, val, vallen) -> eax 1 taken, acp_cfg_save(sb)
#   acp_agent_count() -> rax, acp_agent_at(i) -> rax ACA* or 0, acp_agent_named(cstr) -> rax ACA* or 0
#   acp_project()                 another project: the sessions go, the new project's list is read
#   acp_rows(cb)                  cb(AS*) for each session
#   acp_session_gone(AS*)         agent_session_free's: its record goes, it leaves the list
#   acp_delete(AS*)               Delete thread: its transcript removed, it leaves the list file, it goes
#   acp_new(i) -> rax AS* or 0    a new conversation of agent i, listed and opened (a draft)
#   acp_sid_set(AS*, ptr, len)    its agent named the session
#   acp_title(AS*, ptr, len)      its title from a prompt (one line, cut), unless it has one
#   acp_list_save()               the list file is written again
#   acp_log_user(AS*, ptr, len), acp_log_u(AS*, update jv), acp_log_end(AS*, reason cstr, ptr, len)
#   acp_open(AS*)                 DRV_open: its transcript into rows, once
#   acp_key(AS*, sb) -> eax 1     DRV_key: "acp:AGENT:SID"
#   acp_src_name(AS*) -> rax      DRV_src_name: its agent's name
#   acp_loading(AS*) -> eax 0     DRV_loading
#   acp_sessions_dump(sb)         print-acp: "AGENT SID TITLE" a line each
.include "flint.inc"

.equ TITLE_MAX, 80
.equ LIST_MAX, 2000             # sessions read from a list file at most

.bss
.p2align 3
.globl acp_agents
acp_agents: .zero VEC_SIZE      # ACA
sess: .zero VEC_SIZE            # AS*
lsb: .zero SB_SIZE              # a transcript line, the list file
psb: .zero SB_SIZE              # a path
ksb: .zero SB_SIZE              # a key
new_n: .quad 0                  # new conversations made (their keys before they have an id)
.globl acp_pick
acp_pick: .quad 0               # the agent a new conversation is of (its index; the first until one is picked)

.text

# ---- the agents ----

# FN acp_cfg_reset(): the config is read again
FN acp_cfg_reset
    PROLOGUE
    xor ebx, ebx
1:  cmp rbx, [rip + acp_agents + VEC_len]
    jae 2f
    imul r12, rbx, ACA_SIZE
    add r12, [rip + acp_agents + VEC_ptr]
    mov rdi, [r12 + ACA_name]
    call mem_free
    mov rdi, [r12 + ACA_cmd]
    call mem_free
    inc rbx
    jmp 1b
2:  mov qword ptr [rip + acp_agents + VEC_len], 0
    call acp_mcp_reset
    call acp_skills_reset       # skill.NAME.disabled (acp_skills.s)
    EPILOGUE

# FN acp_cfg_key(sec, seclen, key, keylen, val, vallen) -> eax 1 when it is [agents] acp.NAME = COMMAND
FN acp_cfg_key
    PROLOGUE
    mov rbx, rdx
    mov r12, rcx
    mov r13, r8
    mov r14, r9
    lea rdx, [rip + .Ls_agents]
    call str_eq_cstr
    test eax, eax
    jz 8f
    mov rdi, rbx                # mcp.NAME: an MCP server (acp_mcp.s)
    mov rsi, r12
    mov rdx, r13
    mov rcx, r14
    call acp_mcp_cfg_key
    test eax, eax
    jnz 7f
    mov rdi, rbx                # skill.NAME.disabled: a skill off for every thread (acp_skills.s)
    mov rsi, r12
    mov rdx, r13
    mov rcx, r14
    call acp_skills_cfg_key
    test eax, eax
    jnz 7f
    mov rdi, rbx
    mov rsi, r12
    lea rdx, [rip + .Lacp_dot]
    mov ecx, 4
    call str_starts
    test eax, eax
    jz 8f
    add rbx, 4
    sub r12, 4
    jz 7f                       # no name: taken, dropped
    test r14, r14
    jz 7f                       # no command: dropped
    cmp qword ptr [rip + acp_agents + VEC_len], 32
    jae 7f
    lea rdi, [rip + acp_agents]
    mov esi, ACA_SIZE
    call vec_push
    mov r15, rax
    mov rdi, rbx
    mov rsi, r12
    call mem_dup
    mov [r15 + ACA_name], rax
    mov rdi, r13
    mov rsi, r14
    call mem_dup
    mov [r15 + ACA_cmd], rax
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN acp_cfg_save(sb): "acp.NAME = COMMAND" a line each
FN acp_cfg_save
    PROLOGUE
    mov r12, rdi
    xor ebx, ebx
1:  cmp rbx, [rip + acp_agents + VEC_len]
    jae 9f
    imul r13, rbx, ACA_SIZE
    add r13, [rip + acp_agents + VEC_ptr]
    mov rax, [r13 + ACA_cmd]    # (flint's own agent is not the config's to name: local_sync)
    cmp byte ptr [rax], ':'
    je 2f
    mov rdi, r12
    lea rsi, [rip + .Lacp_dot]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [r13 + ACA_name]
    call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Leq]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [r13 + ACA_cmd]
    call sb_push_cstr
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
2:  inc rbx
    jmp 1b
9:  mov rdi, r12
    call acp_mcp_cfg_save
    mov rdi, r12
    call acp_skills_cfg_save
    EPILOGUE

# FN acp_agent_count() -> rax
FN acp_agent_count
    sub rsp, 8
    call local_sync
    add rsp, 8
    mov rax, [rip + acp_agents + VEC_len]
    ret

# FN acp_local_on() -> eax 1 when the config names a local model: [agents] local_url and local_model
FN acp_local_on
    xor eax, eax
    mov rcx, [rip + cfg_local_url]
    cmp byte ptr [rcx], 0
    je 1f
    mov rcx, [rip + cfg_local_model]
    cmp byte ptr [rcx], 0
    je 1f
    mov eax, 1
1:  ret

# local_sync(): the agent "local" (command ":local": flint's own, acp_local.s) is among the agents while the
#   config names a local model, after the ones it names, and not when an acp.local of the user's is there; it
#   is never written to the config (acp_cfg_save)
local_sync:
    PROLOGUE
    mov r12, -1                 # where it is
    xor r13d, r13d              # 1: the user's own acp.local
    xor ebx, ebx
1:  cmp rbx, [rip + acp_agents + VEC_len]
    jae 3f
    imul r14, rbx, ACA_SIZE
    add r14, [rip + acp_agents + VEC_ptr]
    mov rax, [r14 + ACA_cmd]
    cmp byte ptr [rax], ':'
    jne 2f
    mov r12, rbx
    jmp 21f
2:  mov rdi, [r14 + ACA_name]
    lea rsi, [rip + acp_local_name]
    call strcmp_eq
    or r13d, eax
21: inc rbx
    jmp 1b
3:  call acp_local_on
    test r13d, r13d
    jz 4f
    xor eax, eax
4:  test eax, eax
    jz 6f
    test r12, r12               # wanted
    jns 9f
    cmp qword ptr [rip + acp_agents + VEC_len], 32
    jae 9f
    lea rdi, [rip + acp_agents]
    mov esi, ACA_SIZE
    call vec_push
    mov r14, rax
    lea rdi, [rip + acp_local_name]
    mov esi, 5
    call mem_dup
    mov [r14 + ACA_name], rax
    lea rdi, [rip + .Llocal_cmd]
    mov esi, 6
    call mem_dup
    mov [r14 + ACA_cmd], rax
    jmp 9f
6:  test r12, r12               # not wanted
    js 9f
    imul r14, r12, ACA_SIZE
    add r14, [rip + acp_agents + VEC_ptr]
    mov rdi, [r14 + ACA_name]
    call mem_free
    mov rdi, [r14 + ACA_cmd]
    call mem_free
    mov rdx, [rip + acp_agents + VEC_len]
    dec rdx
    mov [rip + acp_agents + VEC_len], rdx
    sub rdx, r12
    imul rdx, rdx, ACA_SIZE
    mov rdi, r14
    lea rsi, [r14 + ACA_SIZE]
    call memmove
    mov rax, [rip + acp_pick]   # the picked one keeps its place
    cmp rax, r12
    jb 9f
    ja 7f
    mov qword ptr [rip + acp_pick], 0
    jmp 9f
7:  dec qword ptr [rip + acp_pick]
9:  EPILOGUE

# FN acp_agents_stamp() -> rax a number of the agents' command lines, never 0: the lists an agent gave (its
#   models, its commands) are kept with it, and go when the commands that start the agents change (agentcfg.s)
FN acp_agents_stamp
    PROLOGUE
    mov ebx, 5381
    xor r12d, r12d
1:  cmp r12, [rip + acp_agents + VEC_len]
    jae 9f
    imul rax, r12, ACA_SIZE
    add rax, [rip + acp_agents + VEC_ptr]
    mov rsi, [rax + ACA_cmd]
    test rsi, rsi
    jz 3f
2:  movzx eax, byte ptr [rsi]
    test eax, eax
    jz 3f
    imul rbx, rbx, 31
    add rbx, rax
    and ebx, 0x3fffffff
    inc rsi
    jmp 2b
3:  inc r12
    jmp 1b
9:  mov rax, rbx
    or rax, 1
    EPILOGUE

# FN acp_agent_at(i) -> rax ACA* or 0
FN acp_agent_at
    xor eax, eax
    cmp rdi, [rip + acp_agents + VEC_len]
    jae 1f
    imul rax, rdi, ACA_SIZE
    add rax, [rip + acp_agents + VEC_ptr]
1:  ret

# FN acp_agent_named(cstr) -> rax ACA* or 0
FN acp_agent_named
    PROLOGUE
    mov rbx, rdi
    call local_sync
    mov rdi, rbx
    mov r12, rdi
    xor ebx, ebx
1:  xor eax, eax
    cmp rbx, [rip + acp_agents + VEC_len]
    jae 9f
    imul r13, rbx, ACA_SIZE
    add r13, [rip + acp_agents + VEC_ptr]
    inc rbx
    mov rdi, [r13 + ACA_name]
    mov rsi, r12
    call strcmp_eq
    test eax, eax
    jz 1b
    mov rax, r13
9:  EPILOGUE

# ---- the sessions ----

# as_new(agent cstr, sid ptr or 0, len, title ptr, len, unix seconds) -> rax a new AS of kind AG_ACP with
#   its ACS, in sess
as_new:
    PROLOGUE 32
    mov [rsp], rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    mov [rsp + 8], r9
    mov edi, AS_SIZE
    call mem_alloc
    mov rbx, rax
    mov rdi, rax
    xor esi, esi
    mov edx, AS_SIZE
    call memset
    mov dword ptr [rbx + AS_kind], AG_ACP
    mov dword ptr [rbx + AS_titled], 1
    mov qword ptr [rbx + AS_dirty], -1
    mov rdi, r14
    mov rsi, r15
    call mem_dup
    mov [rbx + AS_title], rax
    mov rax, [rsp + 8]
    mov [rbx + AS_mtime], rax
    imul rax, rax, 1000000000
    mov [rbx + AS_recency], rax
    mov rdi, [rip + g_project]
    test rdi, rdi
    jz 1f
    call strlen
    mov rdi, [rip + g_project]
    mov rsi, rax
    call mem_dup
    mov [rbx + AS_cwd], rax
1:  mov edi, ACS_SIZE
    call mem_alloc
    mov r14, rax
    mov rdi, rax
    xor esi, esi
    mov edx, ACS_SIZE
    call memset
    mov [rbx + AS_acp], r14
    mov [r14 + ACS_as], rbx
    mov qword ptr [r14 + ACS_row], -1
    mov rdi, [rsp]
    call strlen
    mov rdi, [rsp]
    mov rsi, rax
    call mem_dup
    mov [r14 + ACS_agent], rax
    test r12, r12
    jz 2f
    mov rdi, r12
    mov rsi, r13
    call mem_dup
    mov [r14 + ACS_sid], rax
    jmp 3f
2:  inc qword ptr [rip + new_n]
3:  mov rdi, rbx
    call path_set
    lea rdi, [rip + sess]
    mov esi, 8
    call vec_push
    mov [rax], rbx
    mov rax, rbx
    EPILOGUE

# path_set(AS*): AS_path, the key the panel's tables know it by: "acp:AGENT:SID", or "acp:AGENT:~N" before
#   its agent named it
path_set:
    PROLOGUE
    mov rbx, rdi
    mov r12, [rbx + AS_acp]
    lea rdi, [rip + ksb]
    call sb_clear
    lea rdi, [rip + ksb]
    lea rsi, [rip + .Lkey]
    call sb_push_cstr
    lea rdi, [rip + ksb]
    mov rsi, [r12 + ACS_agent]
    call sb_push_cstr
    lea rdi, [rip + ksb]
    mov esi, ':'
    call sb_push_byte
    mov rsi, [r12 + ACS_sid]
    test rsi, rsi
    jz 1f
    lea rdi, [rip + ksb]
    call sb_push_cstr
    jmp 2f
1:  lea rdi, [rip + ksb]
    mov esi, '~'
    call sb_push_byte
    lea rdi, [rip + ksb]
    mov rsi, [rip + new_n]
    call sb_push_u64
2:  mov rdi, [rbx + AS_path]
    call mem_free
    mov rdi, [rip + ksb + SB_ptr]
    mov rsi, [rip + ksb + SB_len]
    call mem_dup
    mov [rbx + AS_path], rax
    EPILOGUE

# FN acp_session_gone(AS*): agent_session_free's part for a session of this kind: its record is freed and it
#   leaves the list (the AS itself is the caller's to free)
FN acp_session_gone
    PROLOGUE
    mov rbx, rdi
    call term_agent_close       # a terminal thread's shell ends with it (termview.s)
    mov r12, [rbx + AS_acp]
    test r12, r12
    jz 9f
    mov qword ptr [rbx + AS_acp], 0
    mov rdi, r12
    call acp_changes_free
    mov rdi, [r12 + ACS_agent]
    call mem_free
    mov rdi, [r12 + ACS_sid]
    call mem_free
    mov rdi, [r12 + ACS_modes]
    call mem_free
    mov rdi, [r12 + ACS_opts]
    call mem_free
    mov rdi, [r12 + ACS_cfg_mode]
    call mem_free
    mov rdi, [r12 + ACS_cfg_model]
    call mem_free
    mov rdi, [r12 + ACS_cfg_effort]
    call mem_free
    mov rdi, [r12 + ACS_last]
    call mem_free
    mov rdi, r12
    call mem_free
    xor ecx, ecx
1:  cmp rcx, [rip + sess + VEC_len]
    jae 9f
    mov rax, [rip + sess + VEC_ptr]
    cmp [rax + rcx*8], rbx
    je 2f
    inc rcx
    jmp 1b
2:  mov rdx, [rip + sess + VEC_len]
    dec rdx
    mov [rip + sess + VEC_len], rdx
3:  cmp rcx, rdx
    jae 9f
    mov r8, [rax + rcx*8 + 8]
    mov [rax + rcx*8], r8
    inc rcx
    jmp 3b
9:  EPILOGUE

# FN acp_delete(AS*): Delete thread: its transcript is removed from disk, it leaves the list file, and the
#   session goes (agents_drop: its program ends, the open one closes, the AS is freed)
FN acp_delete
    PROLOGUE
    mov rbx, rdi
    cmp dword ptr [rbx + AS_kind], AG_ACP
    jne 9f
    mov rdi, rbx
    call log_path
    test rax, rax
    jz 1f
    mov rdi, rax
    call file_remove_tree
1:  mov rdi, rbx
    call agents_drop
    call acp_list_save
    call aglist_touch
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# FN acp_rows(cb): cb(AS*) for each session
FN acp_rows
    PROLOGUE
    mov r15, rdi
    xor r12d, r12d
1:  cmp r12, [rip + sess + VEC_len]
    jae 9f
    mov rax, [rip + sess + VEC_ptr]
    mov rdi, [rax + r12*8]
    inc r12
    call r15
    jmp 1b
9:  EPILOGUE

# base(suffix cstr or 0) -> eax 1 with psb the project's ".acp" state file and that suffix; 0 without a
#   project
base:
    PROLOGUE
    mov r12, rdi
    lea rdi, [rip + psb]
    call sb_clear
    lea rdi, [rip + .Lsuffix]
    call session_project_file
    test rax, rax
    jz 9f
    lea rdi, [rip + psb]
    mov rsi, rax
    call sb_push_cstr
    test r12, r12
    jz 1f
    lea rdi, [rip + psb]
    mov rsi, r12
    call sb_push_cstr
1:  mov eax, 1
9:  EPILOGUE

# log_path(AS*) -> rax its transcript's path (psb, a cstr), or 0: no project, or no id yet. The id's bytes
#   other than letters, digits, '.', '_' and '-' are written '_'
# FN acp_log_path(AS*) -> rax its transcript's path (cstr, valid until the next call), 0 none (agsearch.s)
FN acp_log_path
    jmp log_path

log_path:
    PROLOGUE
    mov rbx, [rdi + AS_acp]
    xor eax, eax
    test rbx, rbx
    jz 9f
    mov r12, [rbx + ACS_sid]
    test r12, r12
    jz 9f
    lea rdi, [rip + .Ldash]
    call base
    test eax, eax
    jz 9f
1:  movzx esi, byte ptr [r12]
    test esi, esi
    jz 3f
    inc r12
    cmp esi, '.'
    je 2f
    cmp esi, '_'
    je 2f
    cmp esi, '-'
    je 2f
    mov eax, esi
    sub eax, '0'
    cmp eax, 9
    jbe 2f
    mov eax, esi
    or eax, 0x20
    sub eax, 'a'
    cmp eax, 25
    jbe 2f
    mov esi, '_'
2:  lea rdi, [rip + psb]
    call sb_push_byte
    jmp 1b
3:  lea rdi, [rip + psb]
    lea rsi, [rip + .Ljsonl]
    call sb_push_cstr
    lea rdi, [rip + psb]
    xor esi, esi
    call sb_push_byte
    mov rax, [rip + psb + SB_ptr]
9:  EPILOGUE

# FN acp_project(): another project (or none): every session goes (their programs ended already:
#   agent_drv_shutdown), then the project's list file is read, the newest LIST_MAX lines of it
FN acp_project
    PROLOGUE 16
1:  mov rax, [rip + sess + VEC_len]     # (agent_session_free takes each out of sess: acp_session_gone)
    test rax, rax
    jz 2f
    mov rcx, [rip + sess + VEC_ptr]
    mov rdi, [rcx + rax*8 - 8]
    call agent_session_free
    jmp 1b
2:  xor edi, edi
    call base
    test eax, eax
    jz 9f
    lea rdi, [rip + psb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + psb + SB_ptr]
    call file_read_all
    test rax, rax
    jz 9f
    mov [rsp], rax
    mov r12, rax                # the line
    lea r13, [rax + rdx]        # the end
3:  cmp r12, r13
    jae 8f
    mov r14, r12
4:  cmp r14, r13
    jae 5f
    cmp byte ptr [r14], 10
    je 5f
    inc r14
    jmp 4b
5:  mov rdi, r12
    mov rsi, r14
    call list_line
    lea r12, [r14 + 1]
    jmp 3b
8:  mov rdi, [rsp]
    call mem_free
    call acp_opts_load          # each session's own options (acp_mcp.s)
9:  EPILOGUE

# list_line(ptr, end): "AGENT\tSID\tSECONDS\tTITLE" as a session (one malformed is skipped). Locals: [rsp]
#   the agent (a copy), [rsp + 8] the id, [rsp + 16] its length, [rsp + 24] the seconds
list_line:
    PROLOGUE 32
    mov r12, rdi
    mov r13, rsi
    cmp qword ptr [rip + sess + VEC_len], LIST_MAX
    jae 9f
    mov rdi, r12
    mov rsi, r13
    call field
    test rax, rax
    jz 9f
    mov r14, rax                # past the agent's tab
    lea rsi, [rax - 1]
    sub rsi, r12
    jz 9f
    mov rdi, r12
    call mem_dup
    mov [rsp], rax
    mov rdi, r14
    mov rsi, r13
    call field
    test rax, rax
    jz 8f
    mov [rsp + 8], r14
    lea rcx, [rax - 1]
    sub rcx, r14
    jz 8f
    mov [rsp + 16], rcx
    mov r14, rax
    mov rdi, r14
    mov rsi, r13
    call field
    test rax, rax
    jz 8f
    mov r15, rax
    mov rdi, r14
    lea rsi, [rax - 1]
    sub rsi, r14
    call parse_u64
    mov [rsp + 24], rax
    mov rdi, [rsp]
    mov rsi, [rsp + 8]
    mov rdx, [rsp + 16]
    mov rcx, r15
    mov r8, r13
    sub r8, r15
    mov r9, [rsp + 24]
    call as_new
    mov rax, [rax + AS_acp]
    or dword ptr [rax + ACS_flags], ACSF_LISTED
8:  mov rdi, [rsp]
    call mem_free
9:  EPILOGUE

# field(ptr, end) -> rax past the next tab, or 0 when the line has none
field:
1:  cmp rdi, rsi
    jae 8f
    cmp byte ptr [rdi], 9
    je 2f
    inc rdi
    jmp 1b
2:  lea rax, [rdi + 1]
    ret
8:  xor eax, eax
    ret

# FN acp_list_save(): the list file again: the sessions that got a prompt and have an id
FN acp_list_save
    PROLOGUE
    xor edi, edi
    call base
    test eax, eax
    jz 9f
    lea rdi, [rip + psb]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + lsb]
    call sb_clear
    xor ebx, ebx
1:  cmp rbx, [rip + sess + VEC_len]
    jae 5f
    mov rax, [rip + sess + VEC_ptr]
    mov r12, [rax + rbx*8]
    inc rbx
    mov r13, [r12 + AS_acp]
    test dword ptr [r13 + ACS_flags], ACSF_LISTED
    jz 1b
    cmp qword ptr [r13 + ACS_sid], 0
    je 1b
    lea rdi, [rip + lsb]
    mov rsi, [r13 + ACS_agent]
    call sb_push_cstr
    lea rdi, [rip + lsb]
    mov esi, 9
    call sb_push_byte
    lea rdi, [rip + lsb]
    mov rsi, [r13 + ACS_sid]
    call sb_push_cstr
    lea rdi, [rip + lsb]
    mov esi, 9
    call sb_push_byte
    lea rdi, [rip + lsb]
    mov rsi, [r12 + AS_mtime]
    call sb_push_u64
    lea rdi, [rip + lsb]
    mov esi, 9
    call sb_push_byte
    mov r14, [r12 + AS_title]
    test r14, r14
    jz 4f
2:  movzx esi, byte ptr [r14]
    test esi, esi
    jz 4f
    inc r14
    cmp esi, ' '
    jae 3f
    mov esi, ' '
3:  lea rdi, [rip + lsb]
    call sb_push_byte
    jmp 2b
4:  lea rdi, [rip + lsb]
    mov esi, 10
    call sb_push_byte
    jmp 1b
5:  mov rdi, [rip + psb + SB_ptr]
    call mkdir_parent
    mov rdi, [rip + psb + SB_ptr]
    mov rsi, [rip + lsb + SB_ptr]
    mov rdx, [rip + lsb + SB_len]
    call file_write_all
9:  EPILOGUE

# FN acp_new(i) -> rax AS* or 0: a new conversation of agent i ("New conversation"), listed, opened, a draft
#   with a live record (agent_new's part for this kind)
FN acp_new
    PROLOGUE 16
    call acp_agent_at
    test rax, rax
    jz 8f
    mov rbx, rax
    lea rdi, [rip + .Lnew_title]
    call strlen
    mov [rsp], rax
    call time_now
    mov r9, rax
    mov rdi, [rbx + ACA_name]
    xor esi, esi
    xor edx, edx
    lea rcx, [rip + .Lnew_title]
    mov r8, [rsp]
    call as_new
    mov r13, rax
    mov rdi, r13                # the options set while nothing was typed yet (acp_mcp.s)
    call acp_opts_draft_take
    mov rax, [r13 + AS_acp]
    or dword ptr [rax + ACS_flags], ACSF_READ   # it has no transcript to read
    mov dword ptr [r13 + AS_loaded], 1
    call agents_ext_rows        # the list has it now
    mov rdi, r13                # a draft a tab hosts is this conversation now (agenttab.s)
    call agtab_new_made
    mov rdi, r13
    call agents_open_as
    mov rdi, r13
    call agent_live
    test rax, rax
    jz 7f
    or dword ptr [rax + AL_flags], ALF_NEW | ALF_DRAFT
7:  mov rax, r13
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN acp_term_new() -> rax AS*: a terminal thread: a thread whose agent is "terminal" (no ACP agent: acp_is_term),
#   a UUID its id, titled with [agents] terminal_command or "Terminal"; listed at once (it needs no prompt),
#   opened, its terminal with the keyboard. Its shell starts when it is first drawn (acp_term.s, termview.s).
#   Locals: [rsp] the id (40 bytes)
FN acp_term_new
    PROLOGUE 64
    lea rdi, [rsp]
    call agent_uuid
    mov r14, [rip + cfg_agents_term_cmd]
    cmp byte ptr [r14], 0
    jne 1f
    lea r14, [rip + .Lterm_title]
1:  mov rdi, r14
    call strlen
    mov r15, rax
    cmp r15, 40
    jbe 2f
    mov r15, 40
2:  call time_now
    mov r9, rax
    lea rdi, [rip + acp_term_name]
    lea rsi, [rsp]
    mov edx, 36
    mov rcx, r14
    mov r8, r15
    call as_new
    mov rbx, rax
    mov rax, [rbx + AS_acp]
    or dword ptr [rax + ACS_flags], ACSF_READ | ACSF_LISTED
    mov dword ptr [rbx + AS_loaded], 1
    call acp_list_save
    call agents_ext_rows
    mov rdi, rbx
    call agtab_new_made
    call cmd_focus_agents
    mov rdi, rbx
    call agents_index_of
    test rax, rax
    js 3f
    mov rdi, rax
    call agents_open
3:  mov dword ptr [rip + g_focus], FOCUS_AGENT_TERM
    mov dword ptr [rip + g_dirty], 1
    mov rax, rbx
    EPILOGUE

# FN acp_is_term(AS*) -> eax 1 when it is a terminal thread
FN acp_is_term
    xor eax, eax
    test rdi, rdi
    jz 9f
    cmp dword ptr [rdi + AS_kind], AG_ACP
    jne 9f
    mov rdi, [rdi + AS_acp]
    test rdi, rdi
    jz 9f
    mov rdi, [rdi + ACS_agent]
    test rdi, rdi
    jz 9f
    lea rsi, [rip + acp_term_name]
    jmp strcmp_eq
9:  ret

# FN acp_term_ended(AS*): a terminal thread's shell exited: the thread goes, as Delete thread takes it
FN acp_term_ended
    push rbx
    mov rbx, rdi
    call acp_is_term
    mov rdi, rbx
    pop rbx
    test eax, eax
    jz 9f
    jmp acp_delete
9:  ret

# FN acp_import(agent cstr, sid ptr, len, title ptr, len) -> rax AS* or 0: a session its agent knows and flint does
#   not (session/list, acp_list.s): listed, opened, and its program started, which loads it (session/load or
#   resume); its history comes as rows (ACSF_IMPORT: not a replay of what flint showed already)
FN acp_import
    PROLOGUE 16
    mov [rsp], rcx
    mov [rsp + 8], r8
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    call time_now
    mov r9, rax
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    mov rcx, [rsp]
    mov r8, [rsp + 8]
    call as_new
    test rax, rax
    jz 9f
    mov r14, rax
    mov rax, [r14 + AS_acp]
    or dword ptr [rax + ACS_flags], ACSF_READ | ACSF_IMPORT | ACSF_LISTED
    mov dword ptr [r14 + AS_loaded], 1
    mov rdi, r14
    call path_set
    call acp_list_save
    call agents_ext_rows
    mov rdi, r14
    call agents_open_as
    mov rdi, r14
    call agent_run
    mov rax, r14
9:  EPILOGUE

# FN acp_pick_as(AS*): new conversations are of this session's agent from now on (nothing for another kind,
#   or an agent the config names no more)
FN acp_pick_as
    PROLOGUE
    test rdi, rdi
    jz 9f
    cmp dword ptr [rdi + AS_kind], AG_ACP
    jne 9f
    mov rax, [rdi + AS_acp]
    mov rbx, [rax + ACS_agent]
    mov rdi, rbx
    call strlen
    mov rdi, rbx
    mov rsi, rax
    call acp_pick_named
9:  EPILOGUE

# FN acp_pick_named(ptr, len) -> eax 1: new conversations are of the agent of that name from now on
FN acp_pick_named
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    xor ebx, ebx
1:  cmp rbx, [rip + acp_agents + VEC_len]
    jae 8f
    imul rax, rbx, ACA_SIZE
    add rax, [rip + acp_agents + VEC_ptr]
    mov rdi, r12
    mov rsi, r13
    mov rdx, [rax + ACA_name]
    call str_eq_cstr
    test eax, eax
    jnz 2f
    inc rbx
    jmp 1b
2:  mov [rip + acp_pick], rbx
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN acp_sid_set(AS*, ptr, len): its agent named the session (session/new's answer)
FN acp_sid_set
    PROLOGUE
    mov rbx, rdi
    mov r12, [rbx + AS_acp]
    mov r13, rsi
    mov r14, rdx
    mov rdi, [r12 + ACS_sid]
    call mem_free
    mov rdi, r13
    mov rsi, r14
    call mem_dup
    mov [r12 + ACS_sid], rax
    mov rdi, rbx
    call path_set
    cmp qword ptr [r12 + ACS_opts], 0   # options set on the draft are kept under its id from now on
    je 9f
    call acp_opts_save
9:  EPILOGUE

# FN acp_title(AS*, ptr, len): a prompt's first line, cut at TITLE_MAX bytes (at a character), as the title
#   of a conversation that is still "New conversation"; the list file follows
FN acp_title
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, [rbx + AS_title]
    test rdi, rdi
    jz 1f
    lea rsi, [rip + .Lnew_title]
    call strcmp_eq
    test eax, eax
    jnz 1f
    mov rdi, [rbx + AS_title]   # (a thread saved before the word was "thread")
    lea rsi, [rip + .Lold_title]
    call strcmp_eq
    test eax, eax
    jz 9f
1:  test r13, r13               # leading blanks go
    jz 9f
    cmp byte ptr [r12], ' '
    ja 2f
    inc r12
    dec r13
    jmp 1b
2:  xor ecx, ecx                # the first line
3:  cmp rcx, r13
    jae 4f
    cmp byte ptr [r12 + rcx], 10
    je 4f
    cmp byte ptr [r12 + rcx], 13
    je 4f
    inc rcx
    jmp 3b
4:  cmp rcx, TITLE_MAX
    jbe 6f
    mov ecx, TITLE_MAX
5:  movzx eax, byte ptr [r12 + rcx]     # not inside a character
    and eax, 0xc0
    cmp eax, 0x80
    jne 6f
    dec rcx
    jnz 5b
6:  test rcx, rcx
    jz 9f
    mov r13, rcx
    mov rdi, [rbx + AS_title]
    call mem_free
    mov rdi, r12
    mov rsi, r13
    call mem_dup
    mov [rbx + AS_title], rax
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# ---- the transcript ----

# log_begin(): lsb is {"t":NOW
log_begin:
    PROLOGUE
    lea rdi, [rip + lsb]
    call jw_begin
    lea rdi, [rip + lsb]
    call jw_obj
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lk_t]
    call jw_key
    call agtime_now
    lea rdi, [rip + lsb]
    mov rsi, rax
    call jw_u64
    EPILOGUE

# log_end(AS*): lsb closed and appended to its transcript as a line; the session is listed from its first
#   line on, and the newest
log_end:
    PROLOGUE
    mov rbx, rdi
    lea rdi, [rip + lsb]
    call jw_end_obj
    lea rdi, [rip + lsb]
    call jw_line
    mov rdi, rbx
    call log_path
    test rax, rax
    jz 9f
    mov r12, rax
    mov rdi, rax
    call mkdir_parent
    mov rdi, r12
    mov esi, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC
    mov edx, 0600
    SYS SYS_open
    test rax, rax
    js 9f
    mov r12d, eax
    mov edi, eax
    mov rsi, [rip + lsb + SB_ptr]
    mov rdx, [rip + lsb + SB_len]
    SYS SYS_write
    mov edi, r12d
    SYS SYS_close
9:  cmp qword ptr [rip + lsb + SB_cap], 1 << 20
    jbe 1f
    lea rdi, [rip + lsb]
    call sb_free
1:  EPILOGUE

# FN acp_log_user(AS*, ptr, len, chips cstr or 0): the user's prompt (and its parts' chips text, agentatt.s);
#   the session is listed now, its time the prompt's
FN acp_log_user
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    call log_begin
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lk_flint]
    call jw_key
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lv_user]
    call jw_cstr
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lk_text]
    call jw_key
    lea rdi, [rip + lsb]
    mov rsi, r12
    mov rdx, r13
    call jw_str
    test r14, r14
    jz 1f
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lk_chips]
    call jw_key
    lea rdi, [rip + lsb]
    mov rsi, r14
    call jw_cstr
1:  mov rdi, rbx
    call log_end
    call time_now
    mov [rbx + AS_mtime], rax
    imul rax, rax, 1000000000
    mov [rbx + AS_recency], rax
    mov rax, [rbx + AS_acp]
    or dword ptr [rax + ACS_flags], ACSF_LISTED
    call acp_list_save
    EPILOGUE

# FN acp_log_u(AS*, update jv): a session/update as it came
FN acp_log_u
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    call log_begin
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lk_u]
    call jw_key
    lea rdi, [rip + lsb]
    mov rsi, r12
    call jw_jv
    mov rdi, rbx
    call log_end
    EPILOGUE

# FN acp_log_retry(AS*): the error block's Retry: read again, the error row before it goes (read_line)
FN acp_log_retry
    PROLOGUE
    mov rbx, rdi
    call log_begin
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lk_flint]
    call jw_key
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lv_retry]
    call jw_cstr
    mov rdi, rbx
    call log_end
    EPILOGUE

# FN acp_log_end(AS*, reason cstr, ptr, len): a turn's end, with the error's text when it has one
FN acp_log_end
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    call log_begin
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lk_flint]
    call jw_key
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lv_end]
    call jw_cstr
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lk_reason]
    call jw_key
    lea rdi, [rip + lsb]
    mov rsi, r12
    call jw_cstr
    test r14, r14
    jz 1f
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lk_text]
    call jw_key
    lea rdi, [rip + lsb]
    mov rsi, r13
    mov rdx, r14
    call jw_str
1:  mov rdi, rbx
    call log_end
    EPILOGUE

# FN acp_open(AS*): the conversation opened: its transcript is read into rows, once, unless its program
#   runs (the stream feeds it) or it has rows already. Locals: [rsp] the file's bytes
FN acp_open
    PROLOGUE 16
    mov rbx, rdi
    mov r15, [rbx + AS_acp]
    test r15, r15
    jz 9f
    test dword ptr [r15 + ACS_flags], ACSF_READ
    jnz 9f
    or dword ptr [r15 + ACS_flags], ACSF_READ
    cmp qword ptr [rbx + AS_msgs + VEC_len], 0
    jne 9f
    mov rdi, rbx
    call log_path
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
3:  mov rdi, rbx
    mov rsi, r12
    mov rdx, r14
    sub rdx, r12
    call read_line
    lea r12, [r14 + 1]
    jmp 1b
7:  mov rdi, rbx
    call acp_stream_end
    mov rdi, rbx
    call agrow_stop
    mov rdi, rbx
    xor esi, esi
    call agents_stamp
    mov rdi, [rsp]
    call mem_free
    call json_trim
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# read_line(AS*, ptr, len): a transcript line as rows
read_line:
    PROLOGUE
    mov rbx, rdi
    mov rdi, rsi
    mov rsi, rdx
    mov edx, 1000000
    mov ecx, 200
    call json_parse_lim
    test rax, rax
    jz 9f
    mov r12, rax
    mov rdi, r12
    lea rsi, [rip + .Lk_t]
    call json_get
    mov rdi, rax
    call json_int
    mov rdi, rbx
    mov rsi, rax
    call agents_stamp
    mov rdi, r12
    lea rsi, [rip + .Lk_u]
    call json_get
    test rax, rax
    jz 1f
    mov rdi, rbx
    mov rsi, rax
    xor edx, edx
    call acp_update
    jmp 9f
1:  mov rdi, r12
    lea rsi, [rip + .Lk_flint]
    call json_get
    mov r13, rax
    mov rdi, rax
    lea rsi, [rip + .Lv_user]
    call json_is
    test eax, eax
    jz 2f
    mov rdi, rbx
    call acp_stream_end
    mov rdi, rbx
    call agrow_stop
    mov rdi, r12
    lea rsi, [rip + .Lk_text]
    call json_get
    mov rdi, rax
    call json_str
    mov rdi, rbx
    mov esi, R_USER
    mov rcx, rdx
    mov rdx, rax
    xor r8d, r8d
    call agents_row_add
    mov r14, rax
    mov rdi, r12                # its parts' chips
    lea rsi, [rip + .Lk_chips]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 9f
    mov rdi, rax
    mov rsi, rdx
    call mem_dup
    mov r15, rax
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r15
    call agatt_row_chips
    mov rdi, r15
    call mem_free
    jmp 9f
2:  mov rdi, r13
    lea rsi, [rip + .Lv_retry]
    call json_is
    test eax, eax
    jz 21f
    mov rdi, rbx
    call agents_err_cut
    EPILOGUE
21: mov rdi, r13
    lea rsi, [rip + .Lv_end]
    call json_is
    test eax, eax
    jz 9f
    mov rdi, rbx
    call acp_stream_end
    mov rdi, rbx
    call agrow_stop
    mov rdi, r12
    lea rsi, [rip + .Lk_reason]
    call json_get
    mov r13, rax
    mov rdi, rax
    lea rsi, [rip + .Lv_cancelled]
    call json_is
    test eax, eax
    jz 3f
    lea rdi, [rip + .Linterrupted]
    call strlen
    mov rdi, rbx
    mov esi, R_INFO
    lea rdx, [rip + .Linterrupted]
    mov rcx, rax
    xor r8d, r8d
    call agents_row_add
    jmp 9f
3:  mov rdi, r13
    lea rsi, [rip + .Lv_error]
    call json_is
    test eax, eax
    jz 9f
    mov rdi, r12
    lea rsi, [rip + .Lk_text]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 9f
    mov rdi, rbx
    mov esi, R_ERROR
    mov rcx, rdx
    mov rdx, rax
    xor r8d, r8d
    call agents_row_add
9:  EPILOGUE

# FN acp_key(AS*, sb) -> eax 1: its key in flint's state file: its path ("acp:AGENT:SID")
FN acp_key
    PROLOGUE
    mov rbx, rsi
    mov r12, [rdi + AS_path]
    xor eax, eax
    test r12, r12
    jz 9f
    mov rdi, rbx
    mov rsi, r12
    call sb_push_cstr
    mov eax, 1
9:  EPILOGUE

# FN acp_src_name(AS*) -> rax its agent's name
FN acp_src_name
    mov rax, [rdi + AS_acp]
    test rax, rax
    jz 1f
    mov rax, [rax + ACS_agent]
1:  ret

# FN acp_loading(AS*) -> eax 0: a transcript is read at once
FN acp_loading
    xor eax, eax
    ret

# FN acp_sessions_dump(sb): print-acp: the agents ("agent NAME CMD"), then "session AGENT SID TITLE" a line each
FN acp_sessions_dump
    PROLOGUE
    mov r12, rdi
    xor ebx, ebx
1:  cmp rbx, [rip + acp_agents + VEC_len]
    jae 2f
    imul r13, rbx, ACA_SIZE
    add r13, [rip + acp_agents + VEC_ptr]
    inc rbx
    mov rdi, r12
    lea rsi, [rip + .Ld_agent]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [r13 + ACA_name]
    call sb_push_cstr
    mov rdi, r12
    mov esi, ' '
    call sb_push_byte
    mov rdi, r12
    mov rsi, [r13 + ACA_cmd]
    call sb_push_cstr
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
    jmp 1b
2:  xor ebx, ebx
3:  cmp rbx, [rip + sess + VEC_len]
    jae 9f
    mov rax, [rip + sess + VEC_ptr]
    mov r13, [rax + rbx*8]
    inc rbx
    mov r14, [r13 + AS_acp]
    mov rdi, r12
    lea rsi, [rip + .Ld_session]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [r14 + ACS_agent]
    call sb_push_cstr
    mov rdi, r12
    mov esi, ' '
    call sb_push_byte
    mov rsi, [r14 + ACS_sid]
    test rsi, rsi
    jnz 4f
    lea rsi, [rip + .Ldash]
4:  mov rdi, r12
    call sb_push_cstr
    mov rdi, r12
    mov esi, ' '
    call sb_push_byte
    mov rsi, [r13 + AS_title]
    test rsi, rsi
    jz 5f
    mov rdi, r12
    call sb_push_cstr
5:  mov rdi, r12
    mov esi, 10
    call sb_push_byte
    jmp 3b
9:  EPILOGUE

.section .rodata
.Ls_agents: .asciz "agents"
.Lacp_dot: .asciz "acp."
.Leq: .asciz " = "
.Lkey: .asciz "acp:"
.Lsuffix: .asciz ".acp"
.Ldash: .asciz "-"
.Ljsonl: .asciz ".jsonl"
.Lnew_title: .asciz "New thread"
.Lold_title: .asciz "New conversation"
.Lk_t: .asciz "t"
.Lk_u: .asciz "u"
.Lk_flint: .asciz "flint"
.Lk_chips: .asciz "chips"
.Lk_text: .asciz "text"
.Lk_reason: .asciz "reason"
.Lv_user: .asciz "user"
.Lv_end: .asciz "end"
.Lv_retry: .asciz "retry"
.Lv_cancelled: .asciz "cancelled"
.Lv_error: .asciz "error"
.Linterrupted: .asciz "Interrupted"
.Lterm_title: .asciz "Terminal"
.Llocal_cmd: .asciz ":local"
.globl acp_term_name, acp_local_name
acp_term_name: .asciz "terminal"
acp_local_name: .asciz "local"
.Ld_agent: .asciz "agent "
.Ld_session: .asciz "session "
