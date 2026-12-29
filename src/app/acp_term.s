# Terminal threads: a thread of the agents panel that is a terminal (as Zed's agent panel has them next to its
# agent threads). The picker's "Terminal" (acp_pick.s) makes one (acp_store.s acp_term_new): an AS of kind
# AG_ACP whose agent is the reserved name "terminal", so it is listed, renamed, grouped, archived and deleted
# as any thread and is in the project's list file, but nothing talks for it (agent_drv_of gives no driver: no
# box, no program of an agent). Where a thread's rows and box would be drawn, its terminal is: a shell of its
# own in the project's folder, kept apart from the bottom panel's tabs (termview.s term_agent_*), with
# [agents] terminal_command typed into it when it starts (claude, codex: an agent's own terminal interface).
#
# The shell starts when the thread is first drawn, so a thread kept from an earlier run gets a new shell (and
# the command again) when it is opened; a shell that exits takes its thread with it (acp_term_ended), and a
# deleted thread ends its shell (acp_session_gone).
#
#   acp_term_draw(AS*, x, y, w, h)   thread_draw's body for such a thread (agents.s)
#   acp_term_frame()                 after a frame (app.s)
#   acp_term_dump(sb)                print-acp-term: "shells=N started=N focus=0|1 cell=WxH [grid=COLSxROWS]"
#                                    (the terminals' cell, the grid of the one drawn last), then "thread terminal" and
#                                    the open thread's screen (term_dump), or "thread other" / "thread none"
#   acp_term_type(ptr, len) -> eax 1 acp-term-type: the text and Enter typed into the open thread's shell
#   acp_term_shown() -> rax          the open thread when it is a terminal, else 0
#   acp_term_deliver(ptr, len) -> eax 1   the editor's context (agentctx.s: a mention of the file and its
#                                    selection's lines, "@src/a.c#L3-9") for the open terminal thread: typed
#                                    at its prompt with a blank after it, no Enter, the keys given to it (len
#                                    0: the keys only); kept until its shell is there. 0: the open thread is
#                                    no terminal
.include "flint.inc"

.bss
.p2align 3
td_last: .quad 0                # the thread whose terminal the last frame drew, 0 none
td_drawn: .long 0               # this frame drew one
.p2align 3
td_pend: .zero SB_SIZE          # the editor's context waiting for a shell (acp_term_deliver)
td_pend_as: .quad 0             # whose

.text

# FN acp_term_draw(AS*, x, y, w, h): its terminal in the area; a thread that just opened takes the keys (from
#   the list that opened it, or the box an agent's thread would have had)
FN acp_term_draw
    PROLOGUE
    mov rbx, rdi
    mov dword ptr [rip + td_drawn], 1
    mov rax, [rip + td_last]
    mov [rip + td_last], rbx
    cmp rax, rbx
    je 1f
    cmp dword ptr [rip + g_focus], FOCUS_AGENTS
    jne 1f
    mov dword ptr [rip + g_focus], FOCUS_AGENT_TERM
1:  cmp dword ptr [rip + g_focus], FOCUS_AGENT_INPUT
    jne 2f
    mov dword ptr [rip + g_focus], FOCUS_AGENT_TERM
2:  mov rdi, rbx
    call term_agent_draw
    call pend_flush             # its shell is there now: what the editor sent while it was not
    EPILOGUE

# pend_flush(): the context that waits is typed when its thread's shell is there; dropped with its thread
pend_flush:
    PROLOGUE
    mov rbx, [rip + td_pend_as]
    test rbx, rbx
    jz 9f
    call agents_viewed
    cmp rax, rbx
    jne 8f                      # another thread shows: not typed into a terminal nobody looks at
    mov rdi, rbx
    call term_agent_has
    test eax, eax
    jz 9f
    mov rdi, rbx
    mov rsi, [rip + td_pend + SB_ptr]
    mov rdx, [rip + td_pend + SB_len]
    call term_agent_write
8:  mov qword ptr [rip + td_pend_as], 0
    lea rdi, [rip + td_pend]
    call sb_clear
9:  EPILOGUE

# FN acp_term_shown() -> rax the open thread when it is a terminal, else 0
FN acp_term_shown
    PROLOGUE
    call agents_viewed
    mov rbx, rax
    test rbx, rbx
    jz 9f
    mov rdi, rbx
    call acp_is_term
    test eax, eax
    jnz 9f
    xor ebx, ebx
9:  mov rax, rbx
    EPILOGUE

# FN acp_term_deliver(ptr, len) -> eax 1 taken (see the top)
FN acp_term_deliver
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    call acp_term_shown
    test rax, rax
    jz 9f
    mov rbx, rax
    call cmd_focus_agents       # the panel shown
    mov dword ptr [rip + g_focus], FOCUS_AGENT_TERM
    mov dword ptr [rip + g_dirty], 1
    test r13, r13
    jz 8f
    cmp [rip + td_pend_as], rbx
    je 1f
    lea rdi, [rip + td_pend]
    call sb_clear
1:  mov [rip + td_pend_as], rbx
    lea rdi, [rip + td_pend]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rdi, [rip + td_pend]
    mov esi, ' '
    call sb_push_byte
    call pend_flush
8:  mov eax, 1
9:  EPILOGUE

# FN acp_term_frame(): a frame was drawn
FN acp_term_frame
    PROLOGUE
    call term_agent_frame
    mov eax, [rip + td_drawn]
    mov dword ptr [rip + td_drawn], 0
    test eax, eax
    jnz 9f
    mov qword ptr [rip + td_last], 0
9:  EPILOGUE

# FN acp_term_dump(sb): print-acp-term
FN acp_term_dump
    PROLOGUE
    mov r12, rdi
    call term_agent_dump_all
    call agents_viewed
    mov rbx, rax
    lea rsi, [rip + .Lnone]
    test rbx, rbx
    jz 8f
    mov rdi, rbx
    call acp_is_term
    lea rsi, [rip + .Lother]
    test eax, eax
    jz 8f
    mov rdi, r12
    lea rsi, [rip + .Lterm]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, r12
    call term_agent_dump
    EPILOGUE
8:  mov rdi, r12
    call sb_push_cstr
    EPILOGUE

# FN acp_term_type(ptr, len) -> eax 1 typed, 0 when the open thread is no terminal with a shell
FN acp_term_type
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    call agents_viewed
    mov rbx, rax
    mov rdi, rbx
    call acp_is_term
    test eax, eax
    jz 9f
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call term_agent_write
    test eax, eax
    jz 9f
    mov rdi, rbx
    lea rsi, [rip + .Lnl]
    mov edx, 1
    call term_agent_write
9:  EPILOGUE

.section .rodata
.Lnone: .asciz "thread none\n"
.Lother: .asciz "thread other\n"
.Lterm: .asciz "thread terminal\n"
.Lnl: .asciz "\n"
