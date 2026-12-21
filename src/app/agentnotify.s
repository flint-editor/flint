# Notifications for agents' conversations while flint is not in front: a turn that ended (or failed), a
# conversation that waits for the user (a permission request, a question), the Dock badge counting the
# conversations that wait, and a bounce. macOS only (src/mac/notify.s); a headless run and other systems
# only note them (print-agent-notify). A banner's click opens its conversation and brings flint forward; a
# permission banner's "Allow once" picks the card's first option.
#
#   agnotify_turn_end(AL*, TE_*)    ev_turn_end's
#   agnotify_waiting(AL*)           agent_state_set's, on its way to ALS_WAITING
#   agnotify_frame()                app_render's: the badge, a click noted by the system's delegate
#   agnotify_click(id cstr, act)    what a click does (1 open, 2 Allow once): the frame's, agent-notify-click
#   agnotify_dump(sb)               print-agent-notify: the banners asked for, "notify KIND TITLE|BODY|ID" each,
#                                   then "badge N"
#
# [agents] notify_end, notify_waiting, notify_background_only, notify_badge, notify_sound, notify_bounce
.include "flint.inc"

.equ LOG_MAX, 16384

.bss
.p2align 3
n_title: .zero SB_SIZE
n_body: .zero SB_SIZE
n_id: .zero SB_SIZE
n_log: .zero SB_SIZE
n_buf: .zero 512
n_badge: .long 0                # the badge as set last
n_count: .long 0                # banners asked for

.text

# name(AS*) -> rax cstr: who answers in it (an ACP agent's title, else its driver's name)
name:
    PROLOGUE
    mov rbx, rdi
    cmp dword ptr [rbx + AS_kind], AG_ACP
    jne 1f
    mov rax, [rbx + AS_acp]
    test rax, rax
    jz 1f
    mov rdi, [rax + ACS_agent]
    test rdi, rdi
    jz 1f
    call acp_agent_title
    EPILOGUE
1:  mov rdi, rbx
    call agent_drv_of
    test rax, rax
    jz 2f
    mov rax, [rax + DRV_name]
    test rax, rax
    jnz 9f
2:  lea rax, [rip + .Lagent]
9:  EPILOGUE

# quiet() -> eax 1 when nothing should show: flint is in front and [agents] notify_background_only
quiet:
    xor eax, eax
    cmp dword ptr [rip + cfg_notify_bg], 0
    je 9f
    mov eax, [rip + g_win_focused]
    test eax, eax
    setnz al
    movzx eax, al
9:  ret

# prep(AS*, words cstr): n_title "NAME words", n_body the conversation's title, n_id its file (or "")
prep:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rip + n_title]
    call sb_clear
    mov rdi, rbx
    call name
    lea rdi, [rip + n_title]
    mov rsi, rax
    call sb_push_cstr
    lea rdi, [rip + n_title]
    mov rsi, r12
    call sb_push_cstr
    lea rdi, [rip + n_title]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + n_body]
    call sb_clear
    mov rsi, [rbx + AS_title]
    test rsi, rsi
    jz 1f
    cmp byte ptr [rsi], 0
    jne 2f
1:  lea rsi, [rip + .Luntitled]
2:  lea rdi, [rip + n_body]
    call sb_push_cstr
    lea rdi, [rip + n_id]
    call sb_clear
    mov rsi, [rbx + AS_path]
    test rsi, rsi
    jz 3f
    lea rdi, [rip + n_id]
    call sb_push_cstr
3:  lea rdi, [rip + n_id]
    xor esi, esi
    call sb_push_byte
    EPILOGUE

# send(kind): the banner of n_title, n_body, n_id (noted; shown on macOS in a window)
send:
    PROLOGUE
    mov ebx, edi
    lea rdi, [rip + n_body]
    xor esi, esi
    call sb_push_byte
    inc dword ptr [rip + n_count]
    cmp qword ptr [rip + n_log + SB_len], LOG_MAX
    jae 1f
    lea rdi, [rip + n_log]
    lea rsi, [rip + .Ld_notify]
    call sb_push_cstr
    lea rdi, [rip + n_log]
    mov esi, ebx
    call sb_push_u64
    lea rdi, [rip + n_log]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + n_log]
    mov rsi, [rip + n_title + SB_ptr]
    call sb_push_cstr
    lea rdi, [rip + n_log]
    mov esi, '|'
    call sb_push_byte
    lea rdi, [rip + n_log]
    mov rsi, [rip + n_body + SB_ptr]
    call sb_push_cstr
    lea rdi, [rip + n_log]
    mov esi, '|'
    call sb_push_byte
    lea rdi, [rip + n_log]
    mov rsi, [rip + n_id + SB_ptr]
    call sb_push_cstr
    lea rdi, [rip + n_log]
    mov esi, 10
    call sb_push_byte
1:
.ifdef MACOS
    cmp dword ptr [rip + g_headless], 0
    jne 9f
    mov edi, ebx
    mov rsi, [rip + n_title + SB_ptr]
    mov rdx, [rip + n_body + SB_ptr]
    mov rcx, [rip + n_id + SB_ptr]
    mov r8d, [rip + cfg_notify_sound]
    call mac_notify
.endif
9:  EPILOGUE

# FN agnotify_turn_end(AL*, TE_*)
FN agnotify_turn_end
    PROLOGUE
    mov rbx, [rdi + AL_as]
    mov r12d, esi
    cmp r12d, TE_INTERRUPTED    # stopped by the user: no news
    je 9f
    cmp dword ptr [rip + cfg_notify_end], 0
    je 9f
    call quiet
    test eax, eax
    jnz 9f
    lea rsi, [rip + .Lfinished]
    mov r13d, 0
    cmp r12d, TE_ERROR
    jne 1f
    lea rsi, [rip + .Lfailed]
    mov r13d, 3
1:  mov rdi, rbx
    call prep
    mov rdi, rbx                # what it changed, when it is an ACP conversation's
    call acp_changes_count
    test rax, rax
    jz 2f
    mov r14, rax
    lea rdi, [rip + n_body]
    lea rsi, [rip + .Lsep]
    call sb_push_cstr
    lea rdi, [rip + n_body]
    mov rsi, r14
    call sb_push_u64
    lea rdi, [rip + n_body]
    lea rsi, [rip + .Lfiles]
    cmp r14, 1
    jne 11f
    lea rsi, [rip + .Lfile]
11: call sb_push_cstr
2:  mov edi, r13d
    call send
9:  EPILOGUE

# FN agnotify_waiting(AL*)
FN agnotify_waiting
    PROLOGUE
    mov rbx, [rdi + AL_as]
    cmp dword ptr [rip + cfg_notify_waiting], 0
    je 9f
    call quiet
    test eax, eax
    jnz 9f
    mov rdi, rbx
    lea rsi, [rip + .Lwaiting]
    call prep
    mov edi, 1
    call send
.ifdef MACOS
    cmp dword ptr [rip + cfg_notify_bounce], 0
    je 9f
    cmp dword ptr [rip + g_headless], 0
    jne 9f
    call mac_bounce
.endif
9:  EPILOGUE

# waiting_n() -> eax the conversations of the window that wait for the user
waiting_n:
    PROLOGUE
    xor ebx, ebx
    xor r12d, r12d
1:  mov rdi, rbx
    call agent_live_at
    test rax, rax
    jz 9f
    inc rbx
    cmp dword ptr [rax + AL_state], ALS_WAITING
    je 2f
    cmp dword ptr [rax + AL_state], ALS_HELD
    jne 1b
2:  inc r12d
    jmp 1b
9:  mov eax, r12d
    EPILOGUE

# FN agnotify_frame()
FN agnotify_frame
    PROLOGUE
    xor eax, eax
    cmp dword ptr [rip + cfg_notify_badge], 0
    je 1f
    call waiting_n
1:  cmp eax, [rip + n_badge]
    je 2f
    mov [rip + n_badge], eax
.ifdef MACOS
    cmp dword ptr [rip + g_headless], 0
    jne 2f
    mov edi, eax
    call mac_badge
.endif
2:
.ifdef MACOS
    lea rdi, [rip + n_buf]
    call mac_note_take
    test eax, eax
    jz 9f
    lea rdi, [rip + n_buf]
    mov esi, eax
    call agnotify_click
.endif
9:  EPILOGUE

# FN agnotify_click(id cstr, act)
FN agnotify_click
    PROLOGUE
    mov r12d, esi
    xor ebx, ebx
    cmp byte ptr [rdi], 0
    je 1f
    call agents_by_path
    mov rbx, rax
1:  test rbx, rbx
    jz 3f
    mov rdi, rbx
    call agents_open_as
    cmp r12d, 2
    jne 3f
    mov rdi, rbx                # Allow once: the card's first option (a rich card, else the simple one)
    call agentcard_of
    mov rdi, rbx
    xor esi, esi
    test rax, rax
    jz 2f
    call agentcard_pick
    jmp 9f
2:  call agentext_pick
    jmp 9f
3:
.ifdef MACOS
    cmp dword ptr [rip + g_headless], 0
    jne 9f
    call mac_activate
.endif
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# FN agnotify_dump(sb)
FN agnotify_dump
    PROLOGUE
    mov rbx, rdi
    mov rsi, [rip + n_log + SB_ptr]
    mov rdx, [rip + n_log + SB_len]
    test rdx, rdx
    jz 1f
    call sb_push
1:  mov rdi, rbx
    lea rsi, [rip + .Ld_badge]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + n_badge]
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    EPILOGUE

.section .rodata
.Lagent: .asciz "The agent"
.Luntitled: .asciz "Untitled session"
.Lfinished: .asciz " finished"
.Lfailed: .asciz " stopped with an error"
.Lwaiting: .asciz " is waiting for you"
.Lsep: .asciz " \xc2\xb7 "
.Lfiles: .asciz " files changed"
.Lfile: .asciz " file changed"
.Ld_notify: .asciz "notify "
.Ld_badge: .asciz "badge "
