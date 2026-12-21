# MCP servers for ACP conversations, and each conversation's own options.
#
# The servers are the config's: [agents] mcp.NAME = COMMAND LINE (a program that speaks MCP on its standard
# input and output) or mcp.NAME = https://URL (an HTTP server, for agents that say they take those), and
# mcp.NAME.disabled = true for one that is off unless a conversation switches it on, and mcp.NAME.env.KEY =
# VALUE for each variable of its environment (a URL server gets them as HTTP headers). A conversation can
# differ: its options (ACS_opts, tokens each ended by a tab) hold "+NAME" (on here though off by default)
# and "-NAME" (off here), and "noctx" (the conversation is not about the project: agent_acp.s). The options
# are kept per project in session_project_file(".acp") + "-opts", "SID TAB TOKENS" a line each.
#
# The agent gets the servers that are on with session/new, session/load and session/resume (agent_acp.s:
# w_cwd), so a change reaches a conversation whose program runs when it starts again: acp_restart.
#
#   acp_mcp_reset(), acp_mcp_cfg_key(key, keylen, val, vallen) -> eax 1 taken, acp_mcp_cfg_save(sb)
#   acp_mcp_count() -> rax, acp_mcp_at(i) -> rax MCS* or 0, acp_mcp_on(AS* or 0, i) -> eax 1 on for it
#   acp_mcp_add(name, len, cmd, len) -> eax 1, acp_mcp_delete(i), acp_mcp_global(i, on),
#   acp_mcp_thread(AS*, i, on), acp_mcp_named(ptr, len) -> eax its index or -1
#   acp_mcp_set_env(i, ptr, len)  its environment: NAME=value lines (len 0: none), saved
#   acp_env_line(cur, end) -> rax  the next NAME=value line at or after cur (acp_env_k/_kl/_v/_vl), 0 none
#   acp_opt_has(AS*, tok cstr) -> eax, acp_opt_set(AS*, tok cstr, on)
#   acp_opts_load(), acp_opts_save()
#   acp_mcp_menu()               the servers' menu at the pointer (after the frame)
#   acp_mcp_frame()              after a frame: a menu that waits opens
#   acp_mcp_ask()                the prompt that adds one; acp_mcp_add_done(ptr, len) its text
#   acp_mcp_dump(sb, AS* or 0)   print-acp-mcp: "NAME on|off default=on|off here=+|-|= VALUE" a line each
.include "flint.inc"

.equ MCP_MAX, 16
.equ LAB_MAX, 4096

.bss
.p2align 3
draft: .zero ACS_SIZE           # the options of a conversation being written (acs_of)
servers: .zero VEC_SIZE         # MCS
fsb: .zero SB_SIZE              # the options file, a rebuilt options text
psb: .zero SB_SIZE
items: .zero 16 * (MCP_MAX + 8) # the open menu's (label, handler) pairs
labs: .zero LAB_MAX             # its labels
labs_n: .quad 0
items_n: .quad 0
tok: .zero 136                  # "+NAME"
esb: .zero SB_SIZE              # an environment being read from the config
.globl acp_env_k, acp_env_kl, acp_env_v, acp_env_vl
acp_env_k: .quad 0              # acp_env_line's: the variable's name and value
acp_env_kl: .quad 0
acp_env_v: .quad 0
acp_env_vl: .quad 0
pend: .long 0                   # a menu to open after the frame: 1 the servers, 2 one server's
cur: .long 0                    # the server the second menu is about
scope: .long 0                  # the servers' menu: 0 this thread, 1 all threads
keep_pos: .long 0               # 1: the menu opens again where it was (a switch was flipped)
next_sw: .long 0
.p2align 3
sws: .zero 4 * (MCP_MAX + 8)
hints: .zero 8 * (MCP_MAX + 8)
next_hint: .quad 0
subs: .zero 8 * (MCP_MAX + 8)   # the line under each item (a server's command line or URL)
next_sub: .quad 0
differs: .quad 0                # the first server that is not as its default in this thread (the note names it)
differs_on: .long 0
first_srv: .long 0              # the first server's item
find_p: .quad 0                 # opts_load: the id looked for
find_n: .quad 0
find_as: .quad 0

.text

# ---- the servers ----

FN acp_mcp_reset
    PROLOGUE
    xor ebx, ebx
1:  cmp rbx, [rip + servers + VEC_len]
    jae 2f
    imul r12, rbx, MCS_SIZE
    add r12, [rip + servers + VEC_ptr]
    mov rdi, [r12 + MCS_name]
    call mem_free
    mov rdi, [r12 + MCS_cmd]
    call mem_free
    mov rdi, [r12 + MCS_env]
    call mem_free
    inc rbx
    jmp 1b
2:  mov qword ptr [rip + servers + VEC_len], 0
    EPILOGUE

FN acp_mcp_count
    mov rax, [rip + servers + VEC_len]
    ret

FN acp_mcp_at
    xor eax, eax
    cmp rdi, [rip + servers + VEC_len]
    jae 9f
    imul rax, rdi, MCS_SIZE
    add rax, [rip + servers + VEC_ptr]
9:  ret

# FN acp_mcp_named(ptr, len) -> eax its index, -1 none
FN acp_mcp_named
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    xor ebx, ebx
1:  cmp rbx, [rip + servers + VEC_len]
    jae 8f
    imul rax, rbx, MCS_SIZE
    add rax, [rip + servers + VEC_ptr]
    mov rdi, r12
    mov rsi, r13
    mov rdx, [rax + MCS_name]
    call str_eq_cstr
    test eax, eax
    jnz 9f
    inc rbx
    jmp 1b
8:  mov rbx, -1
9:  mov eax, ebx
    EPILOGUE

# FN acp_mcp_add(name, len, cmd, len) -> eax 1: a server of that name (one there already takes the value)
FN acp_mcp_add
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    xor eax, eax
    test r13, r13
    jz 9f
    test r15, r15
    jz 9f
    cmp r13, 120
    ja 9f
    mov rdi, r12
    mov rsi, r13
    call acp_mcp_named
    test eax, eax
    js 1f
    movsxd rdi, eax
    call acp_mcp_at
    mov rbx, rax
    mov rdi, [rbx + MCS_cmd]
    call mem_free
    jmp 2f
1:  xor eax, eax
    cmp qword ptr [rip + servers + VEC_len], MCP_MAX
    jae 9f
    lea rdi, [rip + servers]
    mov esi, MCS_SIZE
    call vec_push
    mov rbx, rax
    mov rdi, r12
    mov rsi, r13
    call mem_dup
    mov [rbx + MCS_name], rax
    mov dword ptr [rbx + MCS_off], 0
    mov qword ptr [rbx + MCS_env], 0
2:  mov rdi, r14
    mov rsi, r15
    call mem_dup
    mov [rbx + MCS_cmd], rax
    mov eax, 1
9:  EPILOGUE

# FN acp_mcp_delete(i)
FN acp_mcp_delete
    PROLOGUE
    mov rbx, rdi
    call acp_mcp_at
    test rax, rax
    jz 9f
    mov r12, rax
    mov rdi, [r12 + MCS_name]
    call mem_free
    mov rdi, [r12 + MCS_cmd]
    call mem_free
    mov rdi, [r12 + MCS_env]
    call mem_free
    mov rdx, [rip + servers + VEC_len]
    sub rdx, rbx
    dec rdx
    imul rdx, rdx, MCS_SIZE
    mov rdi, r12
    lea rsi, [r12 + MCS_SIZE]
    call memmove
    dec qword ptr [rip + servers + VEC_len]
    call config_save
    call changed
9:  EPILOGUE

# FN acp_mcp_set_env(i, ptr, len): its environment, NAME=value a line each (len 0: none); saved
FN acp_mcp_set_env
    PROLOGUE
    mov r12, rsi
    mov r13, rdx
    call acp_mcp_at
    test rax, rax
    jz 9f
    mov rbx, rax
    mov rdi, [rbx + MCS_env]
    call mem_free
    mov qword ptr [rbx + MCS_env], 0
    test r13, r13
    jz 1f
    mov rdi, r12
    mov rsi, r13
    call mem_dup
    mov [rbx + MCS_env], rax
1:  call config_save
    call changed
9:  EPILOGUE

# FN acp_env_line(cur, end) -> rax past the next line that is NAME=value (blanks round both trimmed; acp_env_k,
#   _kl, _v, _vl point into it), or 0 when no line is left. A line without "=" or without a name is skipped
FN acp_env_line
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
0:  cmp r12, r13
    jae 8f
    mov r14, r12                # the line: r14 to r15
    mov r15, r12
1:  cmp r15, r13
    jae 2f
    cmp byte ptr [r15], 10
    je 2f
    inc r15
    jmp 1b
2:  lea r12, [r15 + 1]          # the next line
    cmp r12, r13
    jbe 21f
    mov r12, r13
21: mov rbx, r14                # its "="
3:  cmp rbx, r15
    jae 0b
    cmp byte ptr [rbx], '='
    je 4f
    inc rbx
    jmp 3b
4:  mov rdi, r14                # the name, trimmed
    mov rsi, rbx
    call trim_span
    test rdx, rdx
    jz 0b
    mov [rip + acp_env_k], rax
    mov [rip + acp_env_kl], rdx
    lea rdi, [rbx + 1]          # the value, trimmed (a CR at the end too)
    mov rsi, r15
    call trim_span
    mov [rip + acp_env_v], rax
    mov [rip + acp_env_vl], rdx
    mov rax, r12
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# trim_span(start, end) -> rax ptr, rdx len: without blanks, tabs and CRs at either end
trim_span:
1:  cmp rdi, rsi
    jae 3f
    movzx eax, byte ptr [rdi]
    cmp eax, ' '
    je 11f
    cmp eax, 9
    je 11f
    cmp eax, 13
    jne 2f
11: inc rdi
    jmp 1b
2:  movzx eax, byte ptr [rsi - 1]
    cmp eax, ' '
    je 21f
    cmp eax, 9
    je 21f
    cmp eax, 13
    jne 3f
21: dec rsi
    cmp rdi, rsi
    jb 2b
3:  mov rax, rdi
    mov rdx, rsi
    sub rdx, rdi
    jns 4f
    xor edx, edx
4:  ret

# FN acp_mcp_global(i, on): on or off for conversations that say nothing else
FN acp_mcp_global
    PROLOGUE
    mov ebx, esi
    call acp_mcp_at
    test rax, rax
    jz 9f
    xor ecx, ecx
    test ebx, ebx
    setz cl
    mov [rax + MCS_off], ecx
    call config_save
    call changed
9:  EPILOGUE

# FN acp_mcp_cfg_key(key, keylen, val, vallen) -> eax 1 when the [agents] key is mcp.NAME or mcp.NAME.disabled
FN acp_mcp_cfg_key
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    lea rdx, [rip + .Lmcp_dot]
    mov ecx, 4
    call str_starts
    test eax, eax
    jz 9f
    add rbx, 4
    sub r12, 4
    jz 7f
    cmp r12, 9                  # NAME.disabled
    jbe 1f
    lea rdi, [rbx + r12 - 9]
    mov esi, 9
    lea rdx, [rip + .Ldisabled]
    call str_eq_cstr
    test eax, eax
    jz 1f
    mov rdi, rbx
    lea rsi, [r12 - 9]
    call acp_mcp_named
    test eax, eax
    js 7f
    movsxd rdi, eax
    call acp_mcp_at
    mov rbx, rax
    mov rdi, r13
    mov rsi, r14
    lea rdx, [rip + .Ltrue]
    call str_eq_cstr
    mov [rbx + MCS_off], eax
    jmp 7f
1:  mov rdi, rbx                # NAME.env.KEY
    mov rsi, r12
    lea rdx, [rip + .Lenv_dot]
    mov ecx, 5
    call str_find
    test rax, rax
    jle 2f
    lea rcx, [rax + 5]
    cmp rcx, r12
    jae 2f
    mov r15, rax
    mov rdi, rbx
    mov rsi, rax
    call acp_mcp_named
    test eax, eax
    js 7f
    movsxd rdi, eax
    call acp_mcp_at
    mov [rsp], rax
    lea rdi, [rip + esb]        # its environment so far, then KEY=VALUE
    call sb_clear
    mov rax, [rsp]
    mov rsi, [rax + MCS_env]
    test rsi, rsi
    jz 11f
    lea rdi, [rip + esb]
    call sb_push_cstr
    lea rdi, [rip + esb]
    mov esi, 10
    call sb_push_byte
11: lea rdi, [rip + esb]
    lea rsi, [rbx + r15 + 5]
    mov rdx, r12
    sub rdx, r15
    sub rdx, 5
    call sb_push
    lea rdi, [rip + esb]
    mov esi, '='
    call sb_push_byte
    lea rdi, [rip + esb]
    mov rsi, r13
    mov rdx, r14
    call sb_push
    mov rax, [rsp]
    mov rdi, [rax + MCS_env]
    call mem_free
    mov rdi, [rip + esb + SB_ptr]
    mov rsi, [rip + esb + SB_len]
    call mem_dup
    mov rcx, [rsp]
    mov [rcx + MCS_env], rax
    jmp 7f
2:  mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    mov rcx, r14
    call acp_mcp_add
7:  mov eax, 1
9:  EPILOGUE

# FN acp_mcp_cfg_save(sb): "mcp.NAME = VALUE" a line each, "mcp.NAME.disabled = true" after one that is off
FN acp_mcp_cfg_save
    PROLOGUE
    mov r12, rdi
    xor ebx, ebx
1:  cmp rbx, [rip + servers + VEC_len]
    jae 9f
    imul r13, rbx, MCS_SIZE
    add r13, [rip + servers + VEC_ptr]
    inc rbx
    mov rdi, r12
    lea rsi, [rip + .Lmcp_dot]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [r13 + MCS_name]
    call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Leq]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [r13 + MCS_cmd]
    call sb_push_cstr
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
    mov r14, [r13 + MCS_env]    # mcp.NAME.env.KEY = VALUE, a line each
    test r14, r14
    jz 3f
    mov rdi, r14
    call strlen
    lea r15, [r14 + rax]
2:  mov rdi, r14
    mov rsi, r15
    call acp_env_line
    test rax, rax
    jz 3f
    mov r14, rax
    mov rdi, r12
    lea rsi, [rip + .Lmcp_dot]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [r13 + MCS_name]
    call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Lenv_dot]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [rip + acp_env_k]
    mov rdx, [rip + acp_env_kl]
    call sb_push
    mov rdi, r12
    lea rsi, [rip + .Leq]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [rip + acp_env_v]
    mov rdx, [rip + acp_env_vl]
    call sb_push
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
    jmp 2b
3:  cmp dword ptr [r13 + MCS_off], 0
    je 1b
    mov rdi, r12
    lea rsi, [rip + .Lmcp_dot]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [r13 + MCS_name]
    call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Loff_line]
    call sb_push_cstr
    jmp 1b
9:  EPILOGUE

# ---- a conversation's options ----

# acs_of(AS* or 0) -> rax its ACS or 0; without a conversation: the one being written before its first
#   character (draft: only its options are used; acp_opts_draft_take gives them to the conversation made)
acs_of:
    lea rax, [rip + draft]
    test rdi, rdi
    jz 9f
    xor eax, eax
    cmp dword ptr [rdi + AS_kind], AG_ACP
    jne 9f
    mov rax, [rdi + AS_acp]
9:  ret

# conv_ok() -> eax 1 when a conversation of an ACP agent shows, or a new one is being written
conv_ok:
    PROLOGUE
    call agents_viewed
    test rax, rax
    jz 1f
    cmp dword ptr [rax + AS_kind], AG_ACP
    sete al
    movzx eax, al
    EPILOGUE
1:  call agentext_new_active
    cmp rax, AG_ACP
    sete al
    movzx eax, al
    EPILOGUE

# FN acp_opts_draft_reset(): a new conversation begins to be written: no options yet
FN acp_opts_draft_reset
    PROLOGUE
    mov rdi, [rip + draft + ACS_opts]
    call mem_free
    mov qword ptr [rip + draft + ACS_opts], 0
    EPILOGUE

# FN acp_opts_draft_take(AS*): the conversation made of what was being written takes the options set so far
FN acp_opts_draft_take
    mov rax, [rip + draft + ACS_opts]
    test rax, rax
    jz 9f
    mov rcx, [rdi + AS_acp]
    cmp qword ptr [rcx + ACS_opts], 0
    jne 9f
    mov [rcx + ACS_opts], rax
    mov qword ptr [rip + draft + ACS_opts], 0
9:  ret

# FN acp_opt_has(AS* or 0, tok cstr) -> eax 1 when its options hold the token
FN acp_opt_has
    PROLOGUE
    mov r12, rsi
    call acs_of
    test rax, rax
    jz 8f
    mov rbx, [rax + ACS_opts]
    test rbx, rbx
    jz 8f
    mov rdi, r12
    call strlen
    mov r13, rax
1:  cmp byte ptr [rbx], 0
    je 8f
    mov r14, rbx                # the token's end
2:  movzx eax, byte ptr [r14]
    test eax, eax
    jz 3f
    cmp eax, 9
    je 3f
    inc r14
    jmp 2b
3:  mov rdi, rbx
    mov rsi, r14
    sub rsi, rbx
    cmp rsi, r13
    jne 4f
    mov rdx, r12
    call str_eq_cstr
    test eax, eax
    jnz 9f
4:  mov rbx, r14
    cmp byte ptr [rbx], 0
    je 8f
    inc rbx
    jmp 1b
8:  xor eax, eax
9:  EPILOGUE

# FN acp_opt_set(AS*, tok cstr, on): the token is among its options or not; the options file follows
FN acp_opt_set
    PROLOGUE 16
    mov r12, rsi
    mov [rsp], edx
    call acs_of
    test rax, rax
    jz 9f
    mov r15, rax
    mov rdi, r12
    call strlen
    mov r13, rax
    lea rdi, [rip + fsb]
    call sb_clear
    mov rbx, [r15 + ACS_opts]
    test rbx, rbx
    jz 5f
1:  cmp byte ptr [rbx], 0
    je 5f
    mov r14, rbx
2:  movzx eax, byte ptr [r14]
    test eax, eax
    jz 3f
    cmp eax, 9
    je 3f
    inc r14
    jmp 2b
3:  mov rsi, r14
    sub rsi, rbx
    cmp rsi, r13
    jne 31f
    mov rdi, rbx
    mov rdx, r12
    call str_eq_cstr
    test eax, eax
    jnz 4f                      # the token itself: left out
31: lea rdi, [rip + fsb]
    mov rsi, rbx
    mov rdx, r14
    sub rdx, rbx
    call sb_push
    lea rdi, [rip + fsb]
    mov esi, 9
    call sb_push_byte
4:  mov rbx, r14
    cmp byte ptr [rbx], 0
    je 5f
    inc rbx
    jmp 1b
5:  cmp dword ptr [rsp], 0
    je 6f
    lea rdi, [rip + fsb]
    mov rsi, r12
    call sb_push_cstr
    lea rdi, [rip + fsb]
    mov esi, 9
    call sb_push_byte
6:  mov rdi, [r15 + ACS_opts]
    call mem_free
    mov qword ptr [r15 + ACS_opts], 0
    cmp qword ptr [rip + fsb + SB_len], 0
    je 7f
    mov rdi, [rip + fsb + SB_ptr]
    mov rsi, [rip + fsb + SB_len]
    call mem_dup
    mov [r15 + ACS_opts], rax
7:  call acp_opts_save
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# tok_of(sign, i) -> rax tok: "+NAME" or "-NAME" of server i
tok_of:
    PROLOGUE
    mov ebx, edi
    mov rdi, rsi
    call acp_mcp_at
    mov r12, [rax + MCS_name]
    lea rdi, [rip + tok]
    mov [rdi], bl
    xor ecx, ecx
1:  movzx eax, byte ptr [r12 + rcx]
    mov [rdi + rcx + 1], al
    test eax, eax
    jz 2f
    inc ecx
    cmp ecx, 130
    jb 1b
    mov byte ptr [rdi + rcx + 1], 0
2:  lea rax, [rip + tok]
    EPILOGUE

# FN acp_mcp_on(AS* or 0, i) -> eax 1 when server i is on for the conversation (without one: by default)
FN acp_mcp_on
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rsi
    call acp_mcp_at
    xor r13d, r13d
    test rax, rax
    jz 9f
    cmp dword ptr [rax + MCS_off], 0
    sete r13b
    mov edi, '+'
    mov rsi, r12
    call tok_of
    mov rdi, rbx
    mov rsi, rax
    call acp_opt_has
    test eax, eax
    jz 1f
    mov r13d, 1
1:  mov edi, '-'
    mov rsi, r12
    call tok_of
    mov rdi, rbx
    mov rsi, rax
    call acp_opt_has
    test eax, eax
    jz 9f
    xor r13d, r13d
9:  mov eax, r13d
    EPILOGUE

# FN acp_mcp_thread(AS*, i, on): on or off for this conversation only (no token when that is the default)
FN acp_mcp_thread
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov rdi, rsi
    call acp_mcp_at
    test rax, rax
    jz 9f
    xor r14d, r14d
    cmp dword ptr [rax + MCS_off], 0
    sete r14b                   # the default
    mov edi, '+'
    mov rsi, r12
    call tok_of
    xor edx, edx
    test r13d, r13d
    jz 1f
    test r14d, r14d
    jnz 1f
    mov edx, 1
1:  mov rdi, rbx
    mov rsi, rax
    call acp_opt_set
    mov edi, '-'
    mov rsi, r12
    call tok_of
    xor edx, edx
    test r13d, r13d
    jnz 2f
    test r14d, r14d
    jz 2f
    mov edx, 1
2:  mov rdi, rbx
    mov rsi, rax
    call acp_opt_set
    call changed
9:  EPILOGUE

# changed(): the servers a conversation gets changed: the shown one's program starts again with them when
#   it next has something to do
changed:
    PROLOGUE
    call agents_viewed
    test rax, rax
    jz 9f
    mov rdi, rax
    call acp_restart
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# opts_path() -> rax the options file's path (a cstr in psb), 0 without a project
opts_path:
    PROLOGUE
    lea rdi, [rip + psb]
    call sb_clear
    lea rdi, [rip + .Lsuffix]
    call session_project_file
    test rax, rax
    jz 9f
    lea rdi, [rip + psb]
    mov rsi, rax
    call sb_push_cstr
    lea rdi, [rip + psb]
    lea rsi, [rip + .Lopts]
    call sb_push_cstr
    lea rdi, [rip + psb]
    xor esi, esi
    call sb_push_byte
    mov rax, [rip + psb + SB_ptr]
9:  EPILOGUE

# save_one(AS*): its line into fsb when it has an id and options
save_one:
    PROLOGUE
    mov rbx, [rdi + AS_acp]
    test rbx, rbx
    jz 9f
    cmp qword ptr [rbx + ACS_sid], 0
    je 9f
    cmp qword ptr [rbx + ACS_opts], 0
    je 9f
    lea rdi, [rip + fsb]
    mov rsi, [rbx + ACS_sid]
    call sb_push_cstr
    lea rdi, [rip + fsb]
    mov esi, 9
    call sb_push_byte
    lea rdi, [rip + fsb]
    mov rsi, [rbx + ACS_opts]
    call sb_push_cstr
    lea rdi, [rip + fsb]
    mov esi, 10
    call sb_push_byte
9:  EPILOGUE

# FN acp_opts_save(): the options file again
FN acp_opts_save
    PROLOGUE
    lea rdi, [rip + fsb]
    call sb_clear
    lea rdi, [rip + save_one]
    call acp_rows
    call opts_path
    test rax, rax
    jz 9f
    mov rdi, rax
    call mkdir_parent
    mov rdi, [rip + psb + SB_ptr]
    mov rsi, [rip + fsb + SB_ptr]
    mov rdx, [rip + fsb + SB_len]
    call file_write_all
9:  EPILOGUE

# find_one(AS*): find_as = it when its id is the one looked for
find_one:
    PROLOGUE
    mov rbx, rdi
    mov rax, [rdi + AS_acp]
    test rax, rax
    jz 9f
    mov rdx, [rax + ACS_sid]
    test rdx, rdx
    jz 9f
    mov rdi, [rip + find_p]
    mov rsi, [rip + find_n]
    call str_eq_cstr
    test eax, eax
    jz 9f
    mov [rip + find_as], rbx
9:  EPILOGUE

# FN acp_opts_load(): the project's options file onto its sessions (acp_project, after the list). Locals:
#   [rsp] the file's bytes
FN acp_opts_load
    PROLOGUE 16
    call opts_path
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
    jae 8f
    mov r14, r12                # the line's end
2:  cmp r14, r13
    jae 3f
    cmp byte ptr [r14], 10
    je 3f
    inc r14
    jmp 2b
3:  mov r15, r12                # the id's end
4:  cmp r15, r14
    jae 7f
    cmp byte ptr [r15], 9
    je 5f
    inc r15
    jmp 4b
5:  mov [rip + find_p], r12
    mov rax, r15
    sub rax, r12
    mov [rip + find_n], rax
    mov qword ptr [rip + find_as], 0
    lea rdi, [rip + find_one]
    call acp_rows
    mov rbx, [rip + find_as]
    test rbx, rbx
    jz 7f
    mov rbx, [rbx + AS_acp]
    mov rdi, [rbx + ACS_opts]
    call mem_free
    lea rdi, [r15 + 1]
    mov rsi, r14
    sub rsi, rdi
    call mem_dup
    mov [rbx + ACS_opts], rax
7:  lea r12, [r14 + 1]
    jmp 1b
8:  mov rdi, [rsp]
    call mem_free
9:  EPILOGUE

# ---- the menu ----

# lab(cstr): added to the label being made; lab_done() -> rax the label
lab:
    mov rcx, [rip + labs_n]
    lea rdx, [rip + labs]
1:  movzx eax, byte ptr [rdi]
    test eax, eax
    jz 2f
    cmp rcx, LAB_MAX - 2
    jae 2f
    mov [rdx + rcx], al
    inc rcx
    inc rdi
    jmp 1b
2:  mov [rip + labs_n], rcx
    ret
lab_done:
    mov rcx, [rip + labs_n]
    lea rdx, [rip + labs]
    mov byte ptr [rdx + rcx], 0
    inc rcx
    mov [rip + labs_n], rcx
    mov rax, [rip + lab_start]
    mov [rip + lab_start], rcx
    add rax, rdx
    ret

# lab_num(n): its decimal digits (below 100) onto the label being written
lab_num:
    sub rsp, 8
    mov eax, edi
    xor edx, edx
    mov ecx, 10
    div ecx
    test eax, eax
    jz 1f
    add eax, '0'
    mov [rsp], al
    add edx, '0'
    mov [rsp + 1], dl
    mov byte ptr [rsp + 2], 0
    jmp 2f
1:  add edx, '0'
    mov [rsp], dl
    mov byte ptr [rsp + 1], 0
2:  mov rdi, rsp
    call lab
    add rsp, 8
    ret

# item(label, handler): the menu's next item (handler 0: a line)
item:
    mov rax, [rip + items_n]
    cmp rax, MCP_MAX + 6
    jae 9f
    shl rax, 4
    lea rcx, [rip + items]
    mov [rcx + rax], rdi
    mov [rcx + rax + 8], rsi
    mov qword ptr [rcx + rax + 16], 0
    shr rax, 4
    mov edx, [rip + next_sw]    # its switch and its hint (ctx_menu_switches, ctx_menu_hints)
    lea rcx, [rip + sws]
    mov [rcx + rax*4], edx
    mov rdx, [rip + next_hint]
    lea rcx, [rip + hints]
    mov [rcx + rax*8], rdx
    mov rdx, [rip + next_sub]
    lea rcx, [rip + subs]
    mov [rcx + rax*8], rdx
    mov dword ptr [rip + next_sw], 0
    mov qword ptr [rip + next_hint], 0
    mov qword ptr [rip + next_sub], 0
    inc qword ptr [rip + items_n]
9:  ret

menu_begin:
    mov qword ptr [rip + labs_n], 0
    mov qword ptr [rip + lab_start], 0
    mov qword ptr [rip + items_n], 0
    ret

# FN acp_mcp_menu(): the servers' menu opens at the pointer after this frame
FN acp_mcp_menu
    mov dword ptr [rip + scope], 0      # this thread's first (the list's: the defaults)
    mov dword ptr [rip + pend], 1
    mov dword ptr [rip + g_dirty], 1
    ret

# FN acp_mcp_frame(): a frame was drawn: the menu that waits opens
FN acp_mcp_frame
    PROLOGUE
    call acp_pick_frame         # the agent picker, when it was asked for (acp_pick.s)
    call acp_skills_frame       # the skills' menu (acp_skills.s)
    mov ebx, [rip + pend]
    test ebx, ebx
    jz 9f
    mov dword ptr [rip + pend], 0
    call menu_begin
    call agents_viewed
    mov r15, rax                # the conversation (0: the list shows, or a draft)
    call conv_ok                # in a thread the switches are the thread's own: the menu has no segment
    test eax, eax               #   (every thread's are on the list's MCP servers tab: acp_tabs.s;
    jnz 0f                      #   acp_mcp_scope is the control command's); without a thread, the defaults
    mov dword ptr [rip + scope], 1
0:  xor r12d, r12d              # ---- how many are on in the scope shown; the first that differs here
    xor ebx, ebx
    mov qword ptr [rip + differs], 0
10: cmp r12, [rip + servers + VEC_len]
    jae 13f
    mov rdi, r12
    call acp_mcp_at
    mov r14, rax
    xor r13d, r13d
    cmp dword ptr [r14 + MCS_off], 0
    sete r13b
    mov eax, r13d
    cmp dword ptr [rip + scope], 0
    jne 12f
    mov rdi, r15
    mov rsi, r12
    call acp_mcp_on
    cmp eax, r13d
    je 12f
    cmp qword ptr [rip + differs], 0
    jne 12f
    mov [rip + differs], r14
    mov [rip + differs_on], eax
12: add ebx, eax
    inc r12
    jmp 10b
13: mov edi, ebx                # ---- the title, "N of M on" at its right
    call lab_num
    lea rdi, [rip + .Lof]
    call lab
    mov rdi, [rip + servers + VEC_len]
    call lab_num
    lea rdi, [rip + .Lon_sfx]
    call lab
    call lab_done
    mov [rip + next_hint], rax
    lea rdi, [rip + .Lh_title]
    mov esi, 1
    call item
62: mov rax, [rip + items_n]
    mov [rip + first_srv], eax
    xor r12d, r12d              # ---- a server a row: its command under its name, its switch for the scope
1:  cmp r12, [rip + servers + VEC_len]
    jae 3f
    mov rdi, r12
    call acp_mcp_at
    mov r14, rax
    xor r13d, r13d              # the default: on unless .disabled
    cmp dword ptr [r14 + MCS_off], 0
    sete r13b
    mov eax, r13d
    cmp dword ptr [rip + scope], 0
    jne 2f
    mov rdi, r15                # this thread's, with "ON HERE" / "OFF HERE" where it differs
    mov rsi, r12
    call acp_mcp_on
    cmp eax, r13d
    je 2f
    lea rcx, [rip + .Ls_onhere]
    test eax, eax
    jnz 11f
    lea rcx, [rip + .Ls_offhere]
11: mov [rip + next_hint], rcx
2:  inc eax
    mov [rip + next_sw], eax
    mov rax, [r14 + MCS_cmd]
    mov [rip + next_sub], rax
    mov rdi, [r14 + MCS_name]
    lea rcx, [rip + srv_handlers]
    mov rsi, [rcx + r12*8]
    call item
    inc r12
    jmp 1b
3:  test r12, r12
    jnz 31f
    lea rdi, [rip + .Lnone]
    lea rsi, [rip + h_nop]
    call item
31: mov rax, [rip + differs]    # ---- the note: what differs here, and when a change takes effect
    test rax, rax
    jz 32f
    mov rdi, [rax + MCS_name]
    call lab
    lea rdi, [rip + .Ln_on]
    cmp dword ptr [rip + differs_on], 0
    jne 33f
    lea rdi, [rip + .Ln_off]
33: call lab
32: lea rdi, [rip + .Ln_restart]
    call lab
    call lab_done
    mov rdi, rax
    mov dword ptr [rip + next_sw], 6
    mov esi, 1
    call item
4:  mov dword ptr [rip + next_sw], 5    # ---- Add server, a button
    lea rdi, [rip + .Ladd]
    lea rsi, [rip + acp_mcp_ask]
    call item
    lea rdi, [rip + items]
    mov esi, [rip + g_mx]
    mov edx, [rip + g_my]
    cmp dword ptr [rip + keep_pos], 0
    je 8f
    mov dword ptr [rip + keep_pos], 0
    call ctx_menu_last_pos
    mov esi, eax
    lea rdi, [rip + items]
8:  call ctx_menu_open
    lea rdi, [rip + sws]
    call ctx_menu_switches
    lea rdi, [rip + hints]
    call ctx_menu_hints
    lea rdi, [rip + subs]       # (the design: a card; a row's "more" button opens its own menu)
    call ctx_menu_subs
    lea rdi, [rip + h_more]
    call ctx_menu_more
9:  EPILOGUE

# FN acp_mcp_row_menu(i): server i's own menu at the pointer (the list's MCP servers tab)
FN acp_mcp_row_menu
    mov [rip + cur], edi
    lea rdi, [rip + row_items]
    mov esi, [rip + g_mx]
    mov edx, [rip + g_my]
    jmp ctx_menu_open

# h_more(): a row's "more" button: Edit, Copy command, Reset this thread to default, Delete server
h_more:
    mov eax, [rip + g_menu_index]
    sub eax, [rip + first_srv]
    js 9f
    mov [rip + cur], eax
    lea rdi, [rip + row_items]
    mov esi, [rip + g_mx]
    mov edx, [rip + g_my]
    jmp ctx_menu_open
9:  ret
h_copy:
    PROLOGUE
    mov edi, [rip + cur]
    call acp_mcp_at
    test rax, rax
    jz 9f
    mov rbx, [rax + MCS_cmd]
    mov rdi, rbx
    call strlen
    mov rdi, rbx
    mov rsi, rax
    xor edx, edx
    call ed_clip_set
9:  EPILOGUE
h_reset:
    PROLOGUE
    call conv_ok
    test eax, eax
    jz 9f
    call agents_viewed
    mov rbx, rax
    mov edi, [rip + cur]
    call acp_mcp_at
    test rax, rax
    jz 9f
    xor edx, edx
    cmp dword ptr [rax + MCS_off], 0
    sete dl
    mov rdi, rbx
    mov esi, [rip + cur]
    call acp_mcp_thread
9:  EPILOGUE

# reopen(): the menu again where it was, after a frame (a switch was flipped, the scope changed)
reopen:
    mov dword ptr [rip + keep_pos], 1
    mov dword ptr [rip + pend], 1
    mov dword ptr [rip + g_dirty], 1
    ret
h_scope:
    xor dword ptr [rip + scope], 1
    jmp reopen
h_seg:                          # the segment: the part clicked is the scope
    mov eax, [rip + g_menu_seg]
    mov [rip + scope], eax
    jmp reopen

# FN acp_mcp_scope(0 this thread, 1 all threads): the menu's scope, as its segment sets it; the menu opens again
FN acp_mcp_scope
    mov [rip + scope], edi
    jmp reopen

h_nop:
    ret
srv_pick:                       # a server's row: its switch flips for the scope shown, the menu stays
    PROLOGUE
    mov r12d, edi
    cmp dword ptr [rip + scope], 0
    jne 1f
    call conv_ok
    test eax, eax
    jz 1f
    call agents_viewed
    mov rbx, rax
    mov rdi, rbx
    mov esi, r12d
    call acp_mcp_on
    xor edx, edx
    test eax, eax
    setz dl
    mov rdi, rbx
    mov esi, r12d
    call acp_mcp_thread
    jmp 2f
1:  mov edi, r12d               # every thread: off by default becomes on, on becomes off
    call acp_mcp_at
    test rax, rax
    jz 2f
    mov esi, [rax + MCS_off]
    mov edi, r12d
    call acp_mcp_global
2:  call reopen
    EPILOGUE
h_0:
    mov edi, 0
    jmp srv_pick
h_1:
    mov edi, 1
    jmp srv_pick
h_2:
    mov edi, 2
    jmp srv_pick
h_3:
    mov edi, 3
    jmp srv_pick
h_4:
    mov edi, 4
    jmp srv_pick
h_5:
    mov edi, 5
    jmp srv_pick
h_6:
    mov edi, 6
    jmp srv_pick
h_7:
    mov edi, 7
    jmp srv_pick
h_8:
    mov edi, 8
    jmp srv_pick
h_9:
    mov edi, 9
    jmp srv_pick
h_10:
    mov edi, 10
    jmp srv_pick
h_11:
    mov edi, 11
    jmp srv_pick
h_12:
    mov edi, 12
    jmp srv_pick
h_13:
    mov edi, 13
    jmp srv_pick
h_14:
    mov edi, 14
    jmp srv_pick
h_15:
    mov edi, 15
    jmp srv_pick

h_thread:
    PROLOGUE
    call conv_ok
    test eax, eax
    jz 9f
    call agents_viewed
    mov rbx, rax
    mov rdi, rbx
    mov esi, [rip + cur]
    call acp_mcp_on
    xor edx, edx
    test eax, eax
    setz dl
    mov rdi, rbx
    mov esi, [rip + cur]
    call acp_mcp_thread
9:  EPILOGUE
h_global:
    PROLOGUE
    mov edi, [rip + cur]
    call acp_mcp_at
    test rax, rax
    jz 9f
    mov esi, [rax + MCS_off]    # off: on now
    mov edi, [rip + cur]
    call acp_mcp_global
9:  EPILOGUE
h_delete:
    mov edi, [rip + cur]
    jmp acp_mcp_delete

# FN acp_mcp_ask(): the prompt that adds a server ("NAME = command line or URL")
FN acp_mcp_ask
    jmp acp_mcp_dialog          # (the design: a dialog over the panel with its name and its command or URL)

# FN acp_mcp_add_done(ptr, len): the prompt's text: "NAME = VALUE" (or "NAME VALUE"); a toast when it is neither
FN acp_mcp_add_done
    PROLOGUE
    mov r12, rdi
    lea r13, [rdi + rsi]        # the end
1:  cmp r12, r13                # the name: to "=" or a blank
    jae 8f
    cmp byte ptr [r12], ' '
    jne 2f
    inc r12
    jmp 1b
2:  mov r14, r12
3:  cmp r14, r13
    jae 8f
    movzx eax, byte ptr [r14]
    cmp eax, '='
    je 4f
    cmp eax, ' '
    je 4f
    inc r14
    jmp 3b
4:  mov r15, r14                # the value: past blanks and one "="
5:  cmp r15, r13
    jae 8f
    movzx eax, byte ptr [r15]
    cmp eax, ' '
    je 6f
    cmp eax, '='
    jne 7f
6:  inc r15
    jmp 5b
7:  cmp r13, r15                # trailing blanks go
    jbe 8f
    cmp byte ptr [r13 - 1], ' '
    jne 71f
    dec r13
    jmp 7b
71: mov rdi, r12
    mov rsi, r14
    sub rsi, r12
    mov rdx, r15
    mov rcx, r13
    sub rcx, r15
    call acp_mcp_add
    test eax, eax
    jz 8f
    call config_save
    call changed
    EPILOGUE
8:  lea rdi, [rip + .Lbad]
    call app_toast
    EPILOGUE

# FN acp_mcp_dump(sb, AS* or 0): print-acp-mcp
FN acp_mcp_dump
    PROLOGUE 16
    mov r12, rdi
    mov r15, rsi
    xor ebx, ebx
1:  cmp rbx, [rip + servers + VEC_len]
    jae 9f
    imul r13, rbx, MCS_SIZE
    add r13, [rip + servers + VEC_ptr]
    mov rdi, r12
    mov rsi, [r13 + MCS_name]
    call sb_push_cstr
    mov rdi, r15
    mov rsi, rbx
    call acp_mcp_on
    lea rsi, [rip + .Ld_on]
    test eax, eax
    jnz 2f
    lea rsi, [rip + .Ld_off]
2:  mov rdi, r12
    call sb_push_cstr
    lea rsi, [rip + .Ld_don]
    cmp dword ptr [r13 + MCS_off], 0
    je 3f
    lea rsi, [rip + .Ld_doff]
3:  mov rdi, r12
    call sb_push_cstr
    mov r14d, '='
    mov edi, '+'
    mov rsi, rbx
    call tok_of
    mov rdi, r15
    mov rsi, rax
    call acp_opt_has
    test eax, eax
    jz 4f
    mov r14d, '+'
4:  mov edi, '-'
    mov rsi, rbx
    call tok_of
    mov rdi, r15
    mov rsi, rax
    call acp_opt_has
    test eax, eax
    jz 5f
    mov r14d, '-'
5:  mov rdi, r12
    lea rsi, [rip + .Ld_here]
    call sb_push_cstr
    mov rdi, r12
    mov esi, r14d
    call sb_push_byte
    mov rdi, r12
    mov esi, ' '
    call sb_push_byte
    mov rdi, r12
    mov rsi, [r13 + MCS_cmd]
    call sb_push_cstr
    mov r14, [r13 + MCS_env]    # " env=KEY,KEY" (the values not shown)
    test r14, r14
    jz 8f
    mov rdi, r14
    call strlen
    lea rax, [r14 + rax]
    mov [rsp], rax
    mov rdi, r12
    lea rsi, [rip + .Ld_env]
    call sb_push_cstr
    xor r13d, r13d
6:  mov rdi, r14
    mov rsi, [rsp]
    call acp_env_line
    test rax, rax
    jz 8f
    mov r14, rax
    test r13d, r13d
    jz 7f
    mov rdi, r12
    mov esi, ','
    call sb_push_byte
7:  mov r13d, 1
    mov rdi, r12
    mov rsi, [rip + acp_env_k]
    mov rdx, [rip + acp_env_kl]
    call sb_push
    jmp 6b
8:  mov rdi, r12
    mov esi, 10
    call sb_push_byte
    inc rbx
    jmp 1b
9:  EPILOGUE

.bss
.p2align 3
lab_start: .quad 0

.section .rodata
.p2align 3
row_items:
    .quad .Lr_edit, cmd_open_config
    .quad .Lr_copy, h_copy
    .quad .Lr_reset, h_reset
    .quad .Lline, 0
    .quad .Ldelete, h_delete
    .quad 0, 0
.Lr_edit: .asciz "Edit\342\200\246"
.Lr_copy: .asciz "Copy command"
.Lr_reset: .asciz "Reset this thread to default"
.Lof: .asciz " of "
.Lon_sfx: .asciz " on"
.Ln_on: .asciz " is off for all threads and on for this one. "
.Ln_off: .asciz " is on for all threads and off for this one. "
.Ln_restart: .asciz "The agent restarts with a change at your next message."
srv_handlers:
    .quad h_0, h_1, h_2, h_3, h_4, h_5, h_6, h_7, h_8, h_9, h_10, h_11, h_12, h_13, h_14, h_15
.Lmcp_dot: .asciz "mcp."
.Ldisabled: .asciz ".disabled"
.Lenv_dot: .asciz ".env."
.Ld_env: .asciz " env="
.Ltrue: .asciz "true"
.Leq: .asciz " = "
.Loff_line: .asciz ".disabled = true\n"
.Lsuffix: .asciz ".acp"
.Lopts: .asciz "-opts"
.Lon: .asciz "\342\234\223 "
.Loff: .asciz "    "
.Lline: .asciz "-"
.Lh_title: .asciz "MCP servers"
.Lseg: .asciz "This thread\tAll threads"
.Lh_thread: .asciz "MCP SERVERS \302\267 THIS THREAD"
.Lh_all: .asciz "MCP SERVERS \302\267 ALL THREADS"
.Ls_onhere: .asciz "ON HERE"
.Ls_offhere: .asciz "OFF HERE"
.Lgo_all: .asciz "Defaults for all threads\342\200\246"
.Lgo_thread: .asciz "Back to this thread"
.Ledit: .asciz "Edit in settings file"
.Lnone: .asciz "No servers yet"
.Ls_all: .asciz "  \302\267  all threads"
.Ls_here: .asciz "  \302\267  on in this thread"
.Ls_hoff: .asciz "  \302\267  off in this thread"
.Ls_off: .asciz "  \302\267  off"
.Lsep: .asciz "  \302\267  "
.Ladd: .asciz "Add server"
.Lt_on: .asciz "Enable in this thread"
.Lt_off: .asciz "Disable in this thread"
.Lg_on: .asciz "Enable for all threads"
.Lg_off: .asciz "Disable for all threads"
.Ldelete: .asciz "Delete server"
.Lback: .asciz "All servers"
.Lask: .asciz "Add MCP server: NAME = command line or URL"
.Lbad: .asciz "Write it as NAME = command line, or NAME = https://URL"
.Ld_on: .asciz " on"
.Ld_off: .asciz " off"
.Ld_don: .asciz " default=on"
.Ld_doff: .asciz " default=off"
.Ld_here: .asciz " here="
