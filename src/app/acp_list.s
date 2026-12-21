# The agents' own sessions (ACP session/list): New's "Resume an agent's session…" (acp_pick.s). Each running agent
# that offers the list is asked (acp_list_ask); its answer is kept on the conversation it was asked through
# (ACS_list) and opens a menu of the sessions flint does not show yet; one picked becomes a thread and is loaded
# (acp_import). An agent must run to be asked: with none running a toast says so.
#
#   acp_list_take(AL*, result)        agent_acp.s: session/list's answer
#   acp_list_menu_ask()               New's Resume: ask, then the menu
#   acp_list_refresh()                every running agent asked again
#   acp_list_open(i) -> eax 1         row i opened (Open, acp-list open I)
#   acp_list_dump(sb)                 print-acp-list: "asked N" then "s I AGENT SID in|new TITLE" a line each
.include "flint.inc"

.equ ROWS_MAX, 200
.equ MENU_MAX, 12               # sessions the menu lists at most
.equ ID_ACL, 0x7d0000         # (0x770000 is ID_SIDE_MD's)
.equ ID_ACL_OPEN, ID_ACL + 0x100        # + row
.equ ID_ACL_REFRESH, ID_ACL + 1

STRUCT
F LR_acs, 8             # the conversation whose agent listed it
F LR_sid, 8             # into its ACS_list
F LR_cwd, 8
F LR_title, 8
F LR_when, 8
F LR_in, 4              # flint shows it already
F LR_pad, 4
ENDSTRUCT LR_SIZE

.bss
.p2align 3
rows: .zero LR_SIZE * ROWS_MAX
nrows: .quad 0
asked: .quad 0                  # agents asked at the last refresh
seen: .zero 8 * 32              # agents already asked in this refresh (their names)
nseen: .quad 0
l_sb: .zero SB_SIZE
pg_scroll: .long 0
pg_content: .long 0
want_menu: .long 0              # New's Resume asked: the answer opens the menu
known_hit: .long 0
.p2align 3
m_items: .zero 16 * (MENU_MAX + 1)
m_rows: .zero 8 * MENU_MAX
.p2align 3
known_cb_agent: .quad 0
known_cb_sid: .quad 0

.text

# FN acp_list_take(AL*, result): the sessions, "SID\0CWD\0TITLE\0TIME\0" each (ACS_list)
FN acp_list_take
    PROLOGUE 16
    mov rax, [rdi + AL_as]
    mov r15, [rax + AS_acp]
    mov r12, rsi
    mov rdi, [r15 + ACS_list]
    call mem_free
    mov qword ptr [r15 + ACS_list], 0
    mov qword ptr [r15 + ACS_nlist], 0
    lea rdi, [rip + l_sb]
    call sb_clear
    mov rdi, r12
    lea rsi, [rip + .Lk_sessions]
    call json_get
    mov r12, rax
    xor r13d, r13d
    xor r14d, r14d
1:  mov rdi, r12
    call json_len
    cmp r13d, eax
    jae 3f
    cmp r14d, 100
    jae 3f
    mov rdi, r12
    mov esi, r13d
    inc r13d
    call json_at
    mov rbx, rax
    mov rdi, rbx
    lea rsi, [rip + .Lk_sid]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 1b
    mov rsi, rdx
    call push_str
    lea rsi, [rip + .Lk_cwd]
    call push_member
    lea rsi, [rip + .Lk_title]
    call push_member
    lea rsi, [rip + .Lk_updated]
    call push_member
    inc r14d
    jmp 1b
3:  test r14d, r14d
    jz 9f
    mov rdi, [rip + l_sb + SB_ptr]
    mov rsi, [rip + l_sb + SB_len]
    call mem_dup
    mov [r15 + ACS_list], rax
    mov [r15 + ACS_nlist], r14
9:  call build
    cmp dword ptr [rip + want_menu], 0
    je 10f
    call menu
10: mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# push_str(ptr, len): onto l_sb, then a NUL
push_str:
    sub rsp, 8
    mov rdx, rsi
    mov rsi, rax
    lea rdi, [rip + l_sb]
    test rdx, rdx
    jz 1f
    call sb_push
1:  lea rdi, [rip + l_sb]
    xor esi, esi
    call sb_push_byte
    add rsp, 8
    ret

# push_member(key in rsi) using rbx = the session object: its string member, or an empty one
push_member:
    sub rsp, 8
    mov rdi, rbx
    call json_get
    mov rdi, rax
    call json_str
    mov rsi, rdx
    call push_str
    add rsp, 8
    ret

# next(ptr) -> rax past its NUL
next:
    mov rax, rdi
1:  cmp byte ptr [rax], 0
    je 2f
    inc rax
    jmp 1b
2:  inc rax
    ret

# known(agent cstr, sid cstr) -> eax 1 when flint has a conversation of that agent and id
known:
    PROLOGUE
    lea rax, [rip + known_cb_agent]
    mov [rax], rdi
    lea rax, [rip + known_cb_sid]
    mov [rax], rsi
    lea rax, [rip + known_hit]
    mov dword ptr [rax], 0
    lea rdi, [rip + known_cb]
    call acp_rows
    lea rax, [rip + known_hit]
    mov eax, [rax]
    EPILOGUE
known_cb:
    PROLOGUE
    mov rbx, [rdi + AS_acp]
    test rbx, rbx
    jz 9f
    mov rdi, [rbx + ACS_sid]
    test rdi, rdi
    jz 9f
    lea rax, [rip + known_cb_sid]
    mov rsi, [rax]
    call same
    test eax, eax
    jz 9f
    mov rdi, [rbx + ACS_agent]
    lea rax, [rip + known_cb_agent]
    mov rsi, [rax]
    call same
    test eax, eax
    jz 9f
    lea rax, [rip + known_hit]
    mov dword ptr [rax], 1
9:  EPILOGUE

# same(a, b) -> eax 1 when the cstrs are equal
same:
1:  movzx eax, byte ptr [rdi]
    cmp al, [rsi]
    jne 8f
    inc rdi
    inc rsi
    test eax, eax
    jnz 1b
    mov eax, 1
    ret
8:  xor eax, eax
    ret

# build(): rows from every conversation's kept list (one conversation per agent: the latest answer)
build:
    PROLOGUE
    mov qword ptr [rip + nrows], 0
    lea rdi, [rip + build_cb]
    call acp_rows
    EPILOGUE
build_cb:
    PROLOGUE
    mov r15, [rdi + AS_acp]
    test r15, r15
    jz 9f
    mov r12, [r15 + ACS_list]
    test r12, r12
    jz 9f
    xor r13d, r13d
1:  cmp r13, [r15 + ACS_nlist]
    jae 9f
    mov rax, [rip + nrows]
    cmp rax, ROWS_MAX
    jae 9f
    imul rbx, rax, LR_SIZE
    lea rcx, [rip + rows]
    add rbx, rcx
    inc qword ptr [rip + nrows]
    inc r13
    mov [rbx + LR_acs], r15
    mov [rbx + LR_sid], r12
    mov rdi, r12
    call next
    mov [rbx + LR_cwd], rax
    mov rdi, rax
    call next
    mov [rbx + LR_title], rax
    mov rdi, rax
    call next
    mov [rbx + LR_when], rax
    mov rdi, rax
    call next
    mov r12, rax
    mov rdi, [r15 + ACS_agent]
    mov rsi, [rbx + LR_sid]
    call known
    mov [rbx + LR_in], eax
    jmp 1b
9:  EPILOGUE

# FN acp_list_refresh(): each running agent that lists its sessions is asked, once per agent
FN acp_list_refresh
    PROLOGUE
    mov qword ptr [rip + nseen], 0
    mov qword ptr [rip + asked], 0
    lea rdi, [rip + refresh_cb]
    call acp_rows
    call build
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE
refresh_cb:
    PROLOGUE
    mov rbx, rdi
    mov r15, [rbx + AS_acp]
    test r15, r15
    jz 9f
    xor r12d, r12d              # its agent asked already?
1:  cmp r12, [rip + nseen]
    jae 2f
    lea rax, [rip + seen]
    mov rdi, [rax + r12*8]
    mov rsi, [r15 + ACS_agent]
    call same
    test eax, eax
    jnz 9f
    inc r12
    jmp 1b
2:  mov rdi, rbx
    call acp_list_ask
    test eax, eax
    jz 9f
    inc qword ptr [rip + asked]
    mov rax, [rip + nseen]
    cmp rax, 32
    jae 9f
    lea rcx, [rip + seen]
    mov rdx, [r15 + ACS_agent]
    mov [rcx + rax*8], rdx
    inc qword ptr [rip + nseen]
9:  EPILOGUE

# FN acp_list_open(i) -> eax 1
FN acp_list_open
    PROLOGUE
    movsxd rax, edi
    cmp rax, [rip + nrows]
    jae 8f
    imul rbx, rax, LR_SIZE
    lea rcx, [rip + rows]
    add rbx, rcx
    cmp dword ptr [rbx + LR_in], 0
    jne 8f
    mov rdi, [rbx + LR_sid]
    call strlen
    mov r12, rax
    mov rdi, [rbx + LR_title]
    call strlen
    mov r13, rax
    mov rcx, [rbx + LR_title]
    test r13, r13
    jnz 1f
    lea rcx, [rip + .Limported]
    mov rdi, rcx
    push rcx
    push rcx
    call strlen
    pop rcx
    pop rcx
    mov r13, rax
1:  mov rax, [rbx + LR_acs]
    mov rdi, [rax + ACS_agent]
    mov rsi, [rbx + LR_sid]
    mov rdx, r12
    mov r8, r13
    call acp_import
    test rax, rax
    jz 8f
    mov dword ptr [rbx + LR_in], 1
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN acp_list_menu_ask(): New's "Resume an agent's session…": the running agents are asked; their answer opens a
#   menu of the sessions flint does not show yet (acp_list_take), one opened when picked
FN acp_list_menu_ask
    PROLOGUE
    mov dword ptr [rip + want_menu], 1
    call acp_list_refresh
    cmp qword ptr [rip + asked], 0
    jne 9f
    mov dword ptr [rip + want_menu], 0
    lea rdi, [rip + .Lnoagent]
    call app_toast
9:  EPILOGUE

# menu(): the menu of the rows not in flint yet, at the pointer (or a toast when there are none)
menu:
    PROLOGUE
    mov dword ptr [rip + want_menu], 0
    xor ebx, ebx                # rows
    xor r12d, r12d              # items
1:  cmp rbx, [rip + nrows]
    jae 3f
    cmp r12, MENU_MAX
    jae 3f
    imul rax, rbx, LR_SIZE
    lea rcx, [rip + rows]
    add rax, rcx
    inc rbx
    cmp dword ptr [rax + LR_in], 0
    jne 1b
    mov rcx, [rax + LR_title]
    cmp byte ptr [rcx], 0
    jne 2f
    mov rcx, [rax + LR_sid]
2:  mov rdx, r12
    shl rdx, 4
    lea r8, [rip + m_items]
    mov [r8 + rdx], rcx
    lea rcx, [rip + m_handlers]
    mov rcx, [rcx + r12*8]
    mov [r8 + rdx + 8], rcx
    lea rcx, [rip + m_rows]
    lea rax, [rbx - 1]
    mov [rcx + r12*8], rax
    inc r12
    jmp 1b
3:  test r12, r12
    jnz 4f
    lea rdi, [rip + .Lnone]
    call app_toast
    EPILOGUE
4:  shl r12, 4
    lea rax, [rip + m_items]
    mov qword ptr [rax + r12], 0
    mov qword ptr [rax + r12 + 8], 0
    lea rdi, [rip + m_items]
    mov esi, [rip + g_mx]
    mov edx, [rip + g_my]
    call ctx_menu_open
    EPILOGUE

m_0:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*0]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_1:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*1]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_2:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*2]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_3:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*3]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_4:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*4]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_5:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*5]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_6:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*6]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_7:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*7]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_8:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*8]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_9:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*9]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_10:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*10]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret
m_11:
    sub rsp, 8
    mov rax, [rip + m_rows + 8*11]
    mov edi, eax
    call acp_list_open
    add rsp, 8
    ret


# FN acp_list_dump(sb)
FN acp_list_dump
    PROLOGUE
    mov rbx, rdi
    call build
    mov rdi, rbx
    lea rsi, [rip + .Ld_asked]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + asked]
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    xor r12d, r12d
1:  cmp r12, [rip + nrows]
    jae 9f
    imul r13, r12, LR_SIZE
    lea rax, [rip + rows]
    add r13, rax
    mov rdi, rbx
    lea rsi, [rip + .Ld_s]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, r12
    call sb_push_u64
    mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    mov rax, [r13 + LR_acs]
    mov rsi, [rax + ACS_agent]
    mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    mov rdi, rbx
    mov rsi, [r13 + LR_sid]
    call sb_push_cstr
    lea rsi, [rip + .Ld_new]
    cmp dword ptr [r13 + LR_in], 0
    je 2f
    lea rsi, [rip + .Ld_in]
2:  mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [r13 + LR_title]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    inc r12
    jmp 1b
9:  EPILOGUE

.data
.p2align 3
m_handlers: .quad m_0, m_1, m_2, m_3, m_4, m_5, m_6, m_7, m_8, m_9, m_10, m_11

.section .rodata
.Lk_sessions: .asciz "sessions"
.Lk_sid: .asciz "sessionId"
.Lk_cwd: .asciz "cwd"
.Lk_title: .asciz "title"
.Lk_updated: .asciz "updatedAt"
.Lhead: .asciz "Sessions your agents know, started here or elsewhere"
.Lnone: .asciz "Your running agents have no other sessions for this project."
.Lnoagent: .asciz "No agent is running yet: start a thread, then its agent can list its other sessions."
.Limported: .asciz "Imported session"
.Lin: .asciz "in flint"
.Lopen: .asciz "Open"
.Lsep: .asciz " \xc2\xb7 "
.Ld_asked: .asciz "asked "
.Ld_s: .asciz "s "
.Ld_in: .asciz " in "
.Ld_new: .asciz " new "
