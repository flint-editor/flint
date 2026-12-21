# Per-turn revert of what an ACP agent changed. When a prompt goes (acp_turns_start) the text on disk of every
# file the session's agent changed so far is kept; when the turn ends (acp_turns_close, from acp_changes_tally,
# which also runs when git's answer adds what the agent's commands changed) each changed file whose text now
# differs from its text before the turn joins the turn: before (the kept text, or for a file new to the session
# its ACH_old; none when the agent made it) and after. A prompt's Message actions menu then offers "Revert this
# turn" (its files back as they were before the prompt: written, or removed when the agent made them; the text
# each had just then is kept for Undo revert) and, once reverted, "Undo revert". The confirmation names each
# file, says when a later turn or the user changed one since, and its second button also puts a note for the
# agent in the next message. Kept in memory, as the Agent changes tab is.
#
#   acp_turns_start(AS*)             agent_acp.s: a prompt went
#   acp_turns_close(AS*)             acp_changes_tally: the latest turn's files as they are now
#   acp_turns_offers(AS*, row) -> eax 1 that prompt row's turn changed files
#   acp_turns_menu(items*, AS*, row) -> rax past the entries it added (agentsel.s's menus)
#   acp_turns_act(AS*, row, what) -> eax 1 done: 1 revert, 2 revert and tell, 3 undo (acp-turn, the dialog)
#   acp_turns_free(ACS*)             acp_changes_free
#   acp_turns_dump(sb, AS*)          print-acp-turns
.include "flint.inc"

.equ FILE_MAX, 8 << 20

STRUCT
F TR_row, 8             # the prompt's row (AS_msgs index)
F TR_state, 4           # 0 running, 1 ended, 2 reverted
F TR_pad, 4
F TR_pre, VEC_SIZE      # PF: the session's changed files when the prompt went
F TR_files, VEC_SIZE    # TF: what the turn changed
ENDSTRUCT TR_SIZE
STRUCT
F PF_path, 8            # owned cstr
F PF_text, 8            # owned or 0
F PF_len, 8
F PF_have, 4            # 1 there, 0 not
F PF_pad, 4
ENDSTRUCT PF_SIZE
STRUCT
F TF_path, 8            # owned cstr
F TF_before, 8          # owned or 0
F TF_blen, 8
F TF_after, 8           # owned or 0: as the turn left it
F TF_alen, 8
F TF_undo, 8            # owned or 0: as it was when reverted (Undo revert)
F TF_ulen, 8
F TF_flags, 4           # TFF_*
F TF_pad, 4
ENDSTRUCT TF_SIZE
.equ TFF_NEWB, 1        # not there before (the agent made it)
.equ TFF_GONEA, 2       # not there after (the agent removed it)
.equ TFF_GONEU, 4       # not there when reverted

.bss
.p2align 3
t_sb: .zero SB_SIZE
t_items: .quad 0
t_as: .quad 0           # the menu's or the dialog's conversation and row
t_row: .quad 0
t_title: .zero 128
.globl acp_turns_hold
acp_turns_hold: .long 0         # > 0: the counts change for another reason (a revert, Keep, Reject): no turn takes it

.text

# turns(AS*) -> rax its ACS (ACS_turns), 0 for another kind
turns:
    xor eax, eax
    test rdi, rdi
    jz 9f
    cmp dword ptr [rdi + AS_kind], AG_ACP
    jne 9f
    mov rax, [rdi + AS_acp]
9:  ret

# read(path cstr) -> rax owned text or 0, rdx len, ecx 1 there (rax 0 with ecx 1: empty), -1 too large
read:
    PROLOGUE
    call file_read_all
    test rax, rax
    jz 8f
    cmp rdx, FILE_MAX
    ja 7f
    mov ecx, 1
    EPILOGUE
7:  mov rdi, rax
    call mem_free
    xor eax, eax
    xor edx, edx
    mov ecx, -1
    EPILOGUE
8:  xor edx, edx
    xor ecx, ecx
    EPILOGUE

# same(a, alen, ahave, b, blen, bhave) -> eax 1 when both are missing or both hold the same text
same:
    PROLOGUE
    xor eax, eax
    cmp edx, r9d
    jne 9f
    test edx, edx
    jz 1f
    cmp rsi, r8
    jne 9f
    test rsi, rsi
    jz 1f
    mov rdx, rsi
    mov rsi, rcx
    call memeq
    EPILOGUE
1:  mov eax, 1
9:  EPILOGUE

# FN acp_turns_start(AS*)
FN acp_turns_start
    PROLOGUE 16
    mov r15, rdi
    call turns
    test rax, rax
    jz 9f
    mov rbx, rax
    lea rdi, [rbx + ACS_turns]
    mov esi, TR_SIZE
    call vec_push
    mov r12, rax
    mov rax, [r15 + AS_msgs + VEC_len]
    mov [r12 + TR_row], rax
    xor r13d, r13d
1:  cmp r13, [rbx + ACS_changes + VEC_len]
    jae 9f
    imul r14, r13, ACH_SIZE
    add r14, [rbx + ACS_changes + VEC_ptr]
    inc r13
    mov rdi, [r14 + ACH_path]
    call read
    cmp ecx, -1
    je 1b
    mov [rsp], rax
    mov [rsp + 8], rdx
    push rcx
    push rcx
    mov rax, [rbx + ACS_turns + VEC_len]    # the record moves when the vector grows: found again
    dec rax
    imul r12, rax, TR_SIZE
    add r12, [rbx + ACS_turns + VEC_ptr]
    lea rdi, [r12 + TR_pre]
    mov esi, PF_SIZE
    call vec_push
    mov r12, rax
    pop rcx
    pop rcx
    mov [r12 + PF_have], ecx
    mov rax, [rsp]
    mov [r12 + PF_text], rax
    mov rax, [rsp + 8]
    mov [r12 + PF_len], rax
    mov rdi, [r14 + ACH_path]
    call strlen
    mov rsi, rax
    inc rsi
    mov rdi, [r14 + ACH_path]
    call mem_dup
    mov [r12 + PF_path], rax
    jmp 1b
9:  EPILOGUE

# scmp(a cstr, b cstr) -> eax 0 when they are the same text, 1 not
scmp:
1:  movzx eax, byte ptr [rdi]
    cmp al, [rsi]
    jne 8f
    inc rdi
    inc rsi
    test eax, eax
    jnz 1b
    ret
8:  mov eax, 1
    ret

# last(ACS*) -> rax its latest turn, 0 none
last:
    mov rax, [rdi + ACS_turns + VEC_len]
    test rax, rax
    jz 9f
    dec rax
    imul rax, rax, TR_SIZE
    add rax, [rdi + ACS_turns + VEC_ptr]
9:  ret

# pre_of(TR*, path cstr) -> rax its PF, 0 none
pre_of:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    xor r13d, r13d
1:  cmp r13, [rbx + TR_pre + VEC_len]
    jae 8f
    imul r14, r13, PF_SIZE
    add r14, [rbx + TR_pre + VEC_ptr]
    inc r13
    mov rdi, [r14 + PF_path]
    mov rsi, r12
    call scmp
    test eax, eax
    jnz 1b
    mov rax, r14
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# file_of(TR*, path cstr) -> rax its TF, 0 none
file_of:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    xor r13d, r13d
1:  cmp r13, [rbx + TR_files + VEC_len]
    jae 8f
    imul r14, r13, TF_SIZE
    add r14, [rbx + TR_files + VEC_ptr]
    inc r13
    mov rdi, [r14 + TF_path]
    mov rsi, r12
    call scmp
    test eax, eax
    jnz 1b
    mov rax, r14
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN acp_turns_close(AS*). Locals: [rsp] before ptr, +8 blen, +16 bhave, +24 after ptr, +32 alen, +40 ahave
FN acp_turns_close
    PROLOGUE 64
    cmp dword ptr [rip + acp_turns_hold], 0
    jne 9f
    call turns
    test rax, rax
    jz 9f
    mov rbx, rax
    mov rdi, rbx
    call last
    test rax, rax
    jz 9f
    cmp dword ptr [rax + TR_state], 2
    je 9f                       # reverted: as it was left
    mov dword ptr [rax + TR_state], 1
    xor r13d, r13d
1:  cmp r13, [rbx + ACS_changes + VEC_len]
    jae 9f
    imul r14, r13, ACH_SIZE
    add r14, [rbx + ACS_changes + VEC_ptr]
    inc r13
    mov rdi, rbx
    call last
    mov r15, rax
    mov rdi, r15                # before: as the prompt found it, else the session's first text
    mov rsi, [r14 + ACH_path]
    call pre_of
    test rax, rax
    jz 2f
    mov rcx, [rax + PF_text]
    mov [rsp], rcx
    mov rcx, [rax + PF_len]
    mov [rsp + 8], rcx
    mov ecx, [rax + PF_have]
    mov [rsp + 16], rcx
    jmp 3f
2:  mov rcx, [r14 + ACH_old]
    mov [rsp], rcx
    mov rcx, [r14 + ACH_oldlen]
    mov [rsp + 8], rcx
    xor ecx, ecx
    test dword ptr [r14 + ACH_flags], ACHF_NEW
    jnz 21f
    mov ecx, 1
21: mov [rsp + 16], rcx
3:  mov rdi, [r14 + ACH_path]   # after: as it is now
    call read
    cmp ecx, -1
    je 1b
    mov [rsp + 24], rax
    mov [rsp + 32], rdx
    mov [rsp + 40], rcx
    mov rdi, [rsp]
    mov rsi, [rsp + 8]
    mov edx, [rsp + 16]
    mov rcx, rax
    mov r8, [rsp + 32]
    mov r9d, [rsp + 40]
    call same
    test eax, eax
    jz 4f
    mov rdi, [rsp + 24]         # unchanged by this turn
    call mem_free
    jmp 1b
4:  mov rdi, r15
    mov rsi, [r14 + ACH_path]
    call file_of
    test rax, rax
    jnz 5f
    lea rdi, [r15 + TR_files]
    mov esi, TF_SIZE
    call vec_push
    mov r12, rax
    mov rdi, [r14 + ACH_path]
    call strlen
    lea rsi, [rax + 1]
    mov rdi, [r14 + ACH_path]
    call mem_dup
    mov [r12 + TF_path], rax
    mov rsi, [rsp + 8]          # its before, a copy
    mov [r12 + TF_blen], rsi
    xor eax, eax
    cmp qword ptr [rsp + 16], 0
    jne 41f
    or dword ptr [r12 + TF_flags], TFF_NEWB
    jmp 42f
41: test rsi, rsi
    jz 42f
    mov rdi, [rsp]
    call mem_dup
42: mov [r12 + TF_before], rax
    mov rax, r12
5:  mov r12, rax                # its after, now
    mov rdi, [r12 + TF_after]
    call mem_free
    mov rax, [rsp + 24]
    mov [r12 + TF_after], rax
    mov rax, [rsp + 32]
    mov [r12 + TF_alen], rax
    and dword ptr [r12 + TF_flags], ~TFF_GONEA
    cmp qword ptr [rsp + 40], 0
    jne 1b
    or dword ptr [r12 + TF_flags], TFF_GONEA
    jmp 1b
9:  EPILOGUE

# of_row(AS*, row) -> rax the turn whose prompt is that row, 0 none
of_row:
    PROLOGUE
    mov r12, rsi
    call turns
    test rax, rax
    jz 9f
    mov rbx, rax
    xor r13d, r13d
1:  cmp r13, [rbx + ACS_turns + VEC_len]
    jae 8f
    imul rax, r13, TR_SIZE
    add rax, [rbx + ACS_turns + VEC_ptr]
    inc r13
    cmp [rax + TR_row], r12
    jne 1b
    EPILOGUE
8:  xor eax, eax
9:  EPILOGUE

# FN acp_turns_offers(AS*, row) -> eax
FN acp_turns_offers
    sub rsp, 8
    call of_row
    add rsp, 8
    xor ecx, ecx
    test rax, rax
    jz 9f
    cmp qword ptr [rax + TR_files + VEC_len], 0
    setne cl
9:  mov eax, ecx
    ret

# FN acp_turns_menu(items*, AS*, row) -> rax past what it added
FN acp_turns_menu
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, r12
    mov rsi, r13
    call of_row
    test rax, rax
    jz 9f
    cmp qword ptr [rax + TR_files + VEC_len], 0
    je 9f
    mov r14, rax
    mov [rip + t_as], r12
    mov [rip + t_row], r13
    lea rax, [rip + .Lm_revert]
    lea rcx, [rip + m_revert]
    cmp dword ptr [r14 + TR_state], 2
    jne 1f
    lea rax, [rip + .Lm_undo]
    lea rcx, [rip + m_undo]
1:  mov [rbx], rax
    mov [rbx + 8], rcx
    add rbx, 16
9:  mov rax, rbx
    EPILOGUE

m_undo:
    sub rsp, 8
    mov rdi, [rip + t_as]
    mov rsi, [rip + t_row]
    mov edx, 3
    call acp_turns_act
    add rsp, 8
    ret

d_revert:
    sub rsp, 8
    mov rdi, [rip + t_as]
    mov rsi, [rip + t_row]
    mov edx, 1
    call acp_turns_act
    add rsp, 8
    ret

d_tell:
    sub rsp, 8
    mov rdi, [rip + t_as]
    mov rsi, [rip + t_row]
    mov edx, 2
    call acp_turns_act
    add rsp, 8
    ret

# rel(path cstr) -> rax the path relative to the project when inside it
rel:
    mov rax, rdi
    mov rsi, [rip + g_project]
    test rsi, rsi
    jz 9f
    xor ecx, ecx
1:  movzx edx, byte ptr [rsi + rcx]
    test edx, edx
    jz 2f
    cmp dl, [rdi + rcx]
    jne 9f
    inc rcx
    jmp 1b
2:  cmp byte ptr [rdi + rcx], '/'
    jne 9f
    lea rax, [rdi + rcx + 1]
9:  ret

# m_revert(): the confirmation: each file and what becomes of it, then what a revert also undoes
m_revert:
    PROLOGUE
    mov rdi, [rip + t_as]
    mov rsi, [rip + t_row]
    call of_row
    test rax, rax
    jz 9f
    mov r12, rax
    mov rdi, [rip + t_as]
    call turns
    mov r15, rax
    lea rdi, [rip + t_sb]
    call sb_clear
    lea rdi, [rip + t_sb]
    lea rsi, [rip + .Ld_lead]
    call sb_push_cstr
    xor r13d, r13d
1:  cmp r13, [r12 + TR_files + VEC_len]
    jae 3f
    imul r14, r13, TF_SIZE
    add r14, [r12 + TR_files + VEC_ptr]
    inc r13
    lea rdi, [rip + t_sb]
    lea rsi, [rip + .Ld_bullet]
    call sb_push_cstr
    mov rdi, [r14 + TF_path]
    call rel
    lea rdi, [rip + t_sb]
    mov rsi, rax
    call sb_push_cstr
    lea rsi, [rip + .Ld_restored]
    test dword ptr [r14 + TF_flags], TFF_NEWB
    jz 2f
    lea rsi, [rip + .Ld_deleted]
2:  lea rdi, [rip + t_sb]
    call sb_push_cstr
    jmp 1b
3:  xor ebx, ebx                # a later turn changed one of them
    mov rax, r12
    sub rax, [r15 + ACS_turns + VEC_ptr]
    xor edx, edx
    mov ecx, TR_SIZE
    div rcx
    inc rax
4:  cmp rax, [r15 + ACS_turns + VEC_len]
    jae 6f
    imul rdi, rax, TR_SIZE
    add rdi, [r15 + ACS_turns + VEC_ptr]
    inc rax
    push rax
    push rdi
    xor r13d, r13d
5:  cmp r13, [r12 + TR_files + VEC_len]
    jae 51f
    imul r14, r13, TF_SIZE
    add r14, [r12 + TR_files + VEC_ptr]
    inc r13
    mov rdi, [rsp]
    mov rsi, [r14 + TF_path]
    call file_of
    test rax, rax
    jz 5b
    mov ebx, 1
51: pop rdi
    pop rax
    jmp 4b
6:  test ebx, ebx
    jz 7f
    lea rdi, [rip + t_sb]
    lea rsi, [rip + .Ld_later]
    call sb_push_cstr
7:  lea rdi, [rip + t_sb]       # the user's own edits since
    lea rsi, [rip + .Ld_own]
    call sb_push_cstr
    lea rdi, [rip + t_sb]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + .Lt_title]
    mov rsi, [rip + t_sb + SB_ptr]
    lea rdx, [rip + .Lb_revert]
    lea rcx, [rip + d_revert]
    call app_confirm
    lea rdi, [rip + .Lb_tell]
    lea rsi, [rip + d_tell]
    xor edx, edx
    call app_confirm_alt
9:  EPILOGUE

# write(path, ptr, len, have): the file as given; have 0: removed
write:
    PROLOGUE
    test ecx, ecx
    jnz 1f
    call vfs_unlink
    EPILOGUE
1:  test rsi, rsi
    jnz 2f
    lea rsi, [rip + .Lempty]
2:  call vfs_write_all
    EPILOGUE

# FN acp_turns_act(AS*, row, what) -> eax 1 done
FN acp_turns_act
    PROLOGUE 16
    mov r15, rdi
    mov [rsp], edx
    call of_row
    test rax, rax
    jz 8f
    mov r12, rax
    cmp dword ptr [rsp], 3
    je .Lt_undo
    cmp dword ptr [r12 + TR_state], 2
    je 8f
    xor r13d, r13d
1:  cmp r13, [r12 + TR_files + VEC_len]
    jae 3f
    imul r14, r13, TF_SIZE
    add r14, [r12 + TR_files + VEC_ptr]
    inc r13
    mov rdi, [r14 + TF_undo]    # as it is now, for Undo revert
    call mem_free
    mov rdi, [r14 + TF_path]
    call read
    mov [r14 + TF_undo], rax
    mov [r14 + TF_ulen], rdx
    and dword ptr [r14 + TF_flags], ~TFF_GONEU
    test ecx, ecx
    jnz 2f
    or dword ptr [r14 + TF_flags], TFF_GONEU
2:  mov rdi, [r14 + TF_path]
    mov rsi, [r14 + TF_before]
    mov rdx, [r14 + TF_blen]
    xor ecx, ecx
    test dword ptr [r14 + TF_flags], TFF_NEWB
    jnz 21f
    mov ecx, 1
21: call write
    jmp 1b
3:  mov dword ptr [r12 + TR_state], 2
    cmp dword ptr [rsp], 2
    jne 7f
    call tell
    jmp 7f
.Lt_undo:
    cmp dword ptr [r12 + TR_state], 2
    jne 8f
    xor r13d, r13d
4:  cmp r13, [r12 + TR_files + VEC_len]
    jae 5f
    imul r14, r13, TF_SIZE
    add r14, [r12 + TR_files + VEC_ptr]
    inc r13
    mov rdi, [r14 + TF_path]
    mov rsi, [r14 + TF_undo]
    mov rdx, [r14 + TF_ulen]
    mov ecx, 1
    test dword ptr [r14 + TF_flags], TFF_GONEU
    jz 41f
    xor ecx, ecx
41: call write
    jmp 4b
5:  mov dword ptr [r12 + TR_state], 1
7:  mov rdi, r15                # the counts again (no turn takes what the revert did)
    inc dword ptr [rip + acp_turns_hold]
    call acp_changes_tally
    dec dword ptr [rip + acp_turns_hold]
    lea rdi, [rip + .Lt_done]
    cmp dword ptr [rsp], 3
    jne 71f
    lea rdi, [rip + .Lt_undone]
71: call app_toast
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# tell() using r12 = TR*, r15 = AS*: a note for the agent goes with the next message: which files went back
tell:
    PROLOGUE
    lea rdi, [rip + t_sb]
    call sb_clear
    lea rdi, [rip + t_sb]
    lea rsi, [rip + .Ln_lead]
    call sb_push_cstr
    xor r13d, r13d
1:  cmp r13, [r12 + TR_files + VEC_len]
    jae 3f
    imul r14, r13, TF_SIZE
    add r14, [r12 + TR_files + VEC_ptr]
    inc r13
    lea rdi, [rip + t_sb]
    lea rsi, [rip + .Ld_bullet]
    call sb_push_cstr
    mov rdi, [r14 + TF_path]
    call rel
    lea rdi, [rip + t_sb]
    mov rsi, rax
    call sb_push_cstr
    lea rsi, [rip + .Ln_restored]
    test dword ptr [r14 + TF_flags], TFF_NEWB
    jz 2f
    lea rsi, [rip + .Ln_deleted]
2:  lea rdi, [rip + t_sb]
    call sb_push_cstr
    jmp 1b
3:  lea rdi, [rip + t_sb]
    lea rsi, [rip + .Ln_tail]
    call sb_push_cstr
    call agatt_box_make
    test rax, rax
    jz 9f
    push 0
    push 0
    mov rdi, rax
    mov esi, MPK_TEXT
    lea rdx, [rip + .Ln_name]
    xor ecx, ecx
    mov r8, [rip + t_sb + SB_ptr]
    mov r9, [rip + t_sb + SB_len]
    call agatt_add_text
    add rsp, 16
    inc qword ptr [rip + g_att_gen]
9:  EPILOGUE

# FN acp_turns_free(ACS*)
FN acp_turns_free
    PROLOGUE
    mov rbx, rdi
    xor r12d, r12d
1:  cmp r12, [rbx + ACS_turns + VEC_len]
    jae 8f
    imul r13, r12, TR_SIZE
    add r13, [rbx + ACS_turns + VEC_ptr]
    inc r12
    xor r14d, r14d
2:  cmp r14, [r13 + TR_pre + VEC_len]
    jae 3f
    imul r15, r14, PF_SIZE
    add r15, [r13 + TR_pre + VEC_ptr]
    inc r14
    mov rdi, [r15 + PF_path]
    call mem_free
    mov rdi, [r15 + PF_text]
    call mem_free
    jmp 2b
3:  mov rdi, [r13 + TR_pre + VEC_ptr]
    call mem_free
    xor r14d, r14d
4:  cmp r14, [r13 + TR_files + VEC_len]
    jae 5f
    imul r15, r14, TF_SIZE
    add r15, [r13 + TR_files + VEC_ptr]
    inc r14
    mov rdi, [r15 + TF_path]
    call mem_free
    mov rdi, [r15 + TF_before]
    call mem_free
    mov rdi, [r15 + TF_after]
    call mem_free
    mov rdi, [r15 + TF_undo]
    call mem_free
    jmp 4b
5:  mov rdi, [r13 + TR_files + VEC_ptr]
    call mem_free
    jmp 1b
8:  mov rdi, [rbx + ACS_turns + VEC_ptr]
    call mem_free
    mov qword ptr [rbx + ACS_turns + VEC_ptr], 0
    mov qword ptr [rbx + ACS_turns + VEC_len], 0
    mov qword ptr [rbx + ACS_turns + VEC_cap], 0
    EPILOGUE

# FN acp_turns_dump(sb, AS*): "turn ROW STATE N" then "  PATH new|old after=gone|N" a line each
FN acp_turns_dump
    PROLOGUE
    mov rbx, rdi
    mov rdi, rsi
    call turns
    test rax, rax
    jz 9f
    mov r15, rax
    xor r12d, r12d
1:  cmp r12, [r15 + ACS_turns + VEC_len]
    jae 9f
    imul r13, r12, TR_SIZE
    add r13, [r15 + ACS_turns + VEC_ptr]
    inc r12
    mov rdi, rbx
    lea rsi, [rip + .Lx_turn]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [r13 + TR_row]
    call sb_push_u64
    mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    mov eax, [r13 + TR_state]
    lea rcx, [rip + .Lx_states]
    mov rsi, [rcx + rax*8]
    mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    mov rdi, rbx
    mov rsi, [r13 + TR_files + VEC_len]
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    xor r14d, r14d
2:  cmp r14, [r13 + TR_files + VEC_len]
    jae 1b
    imul rcx, r14, TF_SIZE
    add rcx, [r13 + TR_files + VEC_ptr]
    inc r14
    push rcx
    push rcx
    mov rdi, rbx
    lea rsi, [rip + .Lx_ind]
    call sb_push_cstr
    mov rcx, [rsp]
    mov rdi, [rcx + TF_path]
    call rel
    mov rdi, rbx
    mov rsi, rax
    call sb_push_cstr
    pop rcx
    pop rcx
    lea rsi, [rip + .Lx_old]
    test dword ptr [rcx + TF_flags], TFF_NEWB
    jz 3f
    lea rsi, [rip + .Lx_new]
3:  mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    jmp 2b
9:  EPILOGUE

.data
.p2align 3
.Lx_states: .quad .Lx_s0, .Lx_s1, .Lx_s2
.section .rodata
.Lx_s0: .asciz "running"
.Lx_s1: .asciz "ended"
.Lx_s2: .asciz "reverted"
.Lx_turn: .asciz "turn "
.Lx_ind: .asciz "  "
.Lx_old: .asciz " old"
.Lx_new: .asciz " new"
.Lempty: .asciz ""
.Lm_revert: .asciz "Revert this turn\xe2\x80\xa6"
.Lm_undo: .asciz "Undo revert of this turn"
.Lt_title: .asciz "Revert this turn?"
.Ld_lead: .asciz "These files go back as they were before this prompt:"
.Ld_bullet: .asciz "\n  "
.Ld_restored: .asciz "  restored"
.Ld_deleted: .asciz "  deleted (the agent made it)"
.Ld_later: .asciz "\n\nA later turn changed some of them too: its changes to them go as well."
.Ld_own: .asciz "\n\nYour own edits to these files since this turn go too. Undo revert puts them back."
.Lb_revert: .asciz "Revert"
.Lb_tell: .asciz "Revert and tell the agent"
.Lt_done: .asciz "Turn reverted. Undo revert is in the prompt's Message actions."
.Lt_undone: .asciz "Revert undone."
.Ln_name: .asciz "Note from flint, the user's editor"
.Ln_lead: .asciz "Note: I reverted the changes from one of your earlier turns. These files are back as they were before it:"
.Ln_restored: .asciz " (restored)"
.Ln_deleted: .asciz " (deleted: you had created it)"
.Ln_tail: .asciz "\nDo not build on code from that turn."
