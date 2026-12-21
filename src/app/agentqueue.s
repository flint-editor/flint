# The queue over the prompt box: messages sent while a turn runs (or a card is up) wait for the turn's end
# (agent_drv.s: agent_send_with queues them, turns_over sends the next, one a turn). Over the box: "Queued · N",
# then a row each in send order: its number, its first line, Edit (it leaves the queue for the box), Send now
# (it goes first and the turn is stopped) and Remove.
#
#   agq_h(AS* or 0, w) -> eax       its room (0 with nothing queued): bands_h's
#   agq_draw(AS* or 0, x, y, w) -> eax its height: bands_draw's
#   agq_dump(sb, AS*)               print-agent-queue: "queued N" then "q I TEXT edit=X,Y now=X,Y del=X,Y" a line each
.include "flint.inc"

.equ ID_AGQ, 0x790000
.equ ID_AGQ_EDIT, ID_AGQ + 0x100        # + row
.equ ID_AGQ_NOW, ID_AGQ + 0x200
.equ ID_AGQ_DEL, ID_AGQ + 0x300
.equ ID_AGQ_CLEAR, ID_AGQ + 1
.equ ROWS, 8                    # rows drawn at most (AL_QUEUE_MAX)

.bss
.p2align 3
q_sb: .zero SB_SIZE
q_pos: .zero 4 * 6 * ROWS       # each row's buttons as drawn last: edit x, y, now x, y, del x, y
q_drawn: .long 0
q_act: .long 0                  # a click: 1 edit, 2 now, 3 remove, 4 clear; done after the rows
q_row: .long 0

.text

# row_h() -> eax a row's height
row_h:
    PM eax, MI_28
    add eax, [rip + g_pmt + 4*MI_4]
    ret

# FN agq_h(AS* or 0, w) -> eax
FN agq_h
    PROLOGUE
    call agent_queue_n
    test rax, rax
    jz 9f
    cmp rax, ROWS
    jbe 1f
    mov eax, ROWS
1:  mov ebx, eax
    call row_h
    imul eax, ebx
    PM ecx, MI_20
    add eax, ecx
    add eax, [rip + g_pmt + 4*MI_8]
    add eax, [rip + g_pmt + 4*MI_4]
9:  EPILOGUE

# small_btn(id, x, y, h, label cstr) -> eax UB bits; edx its width: the label in the small face, a frame
small_btn:
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov rbx, r8
    mov rdi, r8
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    mov rsi, rbx
    call text_width
    add eax, [rip + g_pmt + 4*MI_16]
    mov [rsp + 16], eax
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 16]
    mov r8d, [rsp + 12]
    call ui_btn
    mov [rsp + 20], eax
    COLOR r9d, T_BORDER
    test dword ptr [rsp + 20], UB_HOVER
    jz 1f
    COLOR r9d, T_HOVER
1:  mov edi, [rsp + 4]
    mov esi, [rsp + 8]
    mov edx, [rsp + 16]
    mov ecx, [rsp + 12]
    PM r8d, MI_6
    call gfx_round_rect
    mov edi, [rsp + 4]          # the ground inside, one pixel in (a frame)
    add edi, [rip + g_mt + 4*MI_1]
    mov esi, [rsp + 8]
    add esi, [rip + g_mt + 4*MI_1]
    mov edx, [rsp + 16]
    sub edx, [rip + g_mt + 4*MI_1]
    sub edx, [rip + g_mt + 4*MI_1]
    mov ecx, [rsp + 12]
    sub ecx, [rip + g_mt + 4*MI_1]
    sub ecx, [rip + g_mt + 4*MI_1]
    PM r8d, MI_6
    COLOR r9d, T_PANEL
    test dword ptr [rsp + 20], UB_HOVER
    jz 2f
    COLOR r9d, T_HOVER
2:  call gfx_round_rect
    mov rdi, [rip + ag_fsmall]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 16]
    mov r8d, [rsp + 12]
    COLOR eax, T_FG
    push rax
    push rax
    mov r9, rbx
    call ui_text_center
    add rsp, 16
    mov eax, [rsp + 20]
    mov edx, [rsp + 16]
    EPILOGUE

# FN agq_draw(AS* or 0, x, y, w) -> eax its height. Locals: [rsp] x, +4 y, +8 w, +12 n, +16 i, +20 row y,
#   +24 row h, +28 right edge, +32 scratch, +36 btn h, +40 bits
FN agq_draw
    PROLOGUE 64
    mov r15, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    mov dword ptr [rip + q_drawn], 0
    call agent_queue_n
    test rax, rax
    jz 99f
    cmp rax, ROWS
    jbe 1f
    mov eax, ROWS
1:  mov [rsp + 12], eax
    mov [rip + q_drawn], eax
    mov dword ptr [rip + q_act], 0
    # the header: "QUEUED · N · sent in order when the turn ends", Clear at its right
    mov eax, [rsp + 4]
    add eax, [rip + g_pmt + 4*MI_8]
    mov [rsp + 20], eax
    lea rdi, [rip + q_sb]
    call sb_clear
    lea rdi, [rip + q_sb]
    lea rsi, [rip + .Lhead]
    call sb_push_cstr
    mov rdi, r15
    call agent_queue_n
    lea rdi, [rip + q_sb]
    mov rsi, rax
    call sb_push_u64
    lea rdi, [rip + q_sb]
    lea rsi, [rip + .Lhead2]
    call sb_push_cstr
    lea rdi, [rip + q_sb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + ag_fsmall]
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_16]
    mov edx, [rsp + 20]
    PM ecx, MI_20
    mov r8, [rip + q_sb + SB_ptr]
    COLOR r9d, T_MUTED
    call ui_text_c
    lea rdi, [rip + .Lclear]    # Clear
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    lea rsi, [rip + .Lclear]
    call text_width
    mov ecx, [rsp]
    add ecx, [rsp + 8]
    sub ecx, [rip + g_pmt + 4*MI_16]
    sub ecx, eax
    mov [rsp + 32], ecx
    mov [rsp + 28], eax
    mov edi, ID_AGQ_CLEAR
    mov esi, ecx
    mov edx, [rsp + 20]
    mov ecx, eax
    PM r8d, MI_20
    call ui_btn
    mov [rsp + 40], eax
    test eax, UB_CLICK
    jz 2f
    mov dword ptr [rip + q_act], 4
2:  COLOR r9d, T_MUTED
    test dword ptr [rsp + 40], UB_HOVER
    jz 3f
    COLOR r9d, T_FG
3:  mov rdi, [rip + ag_fsmall]
    mov esi, [rsp + 32]
    mov edx, [rsp + 20]
    PM ecx, MI_20
    lea r8, [rip + .Lclear]
    call ui_text_c
    PM eax, MI_20
    add [rsp + 20], eax
    call row_h
    mov [rsp + 24], eax
    PM eax, MI_24
    mov [rsp + 36], eax
    mov dword ptr [rsp + 16], 0
.Lq_row:
    mov eax, [rsp + 16]
    cmp eax, [rsp + 12]
    jae .Lq_done
    mov rdi, r15
    movsxd rsi, dword ptr [rsp + 16]
    call agent_queue_at
    test rax, rax
    jz .Lq_done
    mov rbx, rax                # text
    mov r12, rdx
    # its frame: a card on the panel, the box's ground
    mov edi, [rsp]
    add edi, [rip + g_pmt + 4*MI_12]
    mov esi, [rsp + 20]
    mov edx, [rsp + 8]
    sub edx, [rip + g_pmt + 4*MI_12]
    sub edx, [rip + g_pmt + 4*MI_12]
    mov ecx, [rsp + 24]
    sub ecx, [rip + g_pmt + 4*MI_4]
    PM r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_round_rect
    mov edi, [rsp]
    add edi, [rip + g_pmt + 4*MI_12]
    add edi, [rip + g_mt + 4*MI_1]
    mov esi, [rsp + 20]
    add esi, [rip + g_mt + 4*MI_1]
    mov edx, [rsp + 8]
    sub edx, [rip + g_pmt + 4*MI_12]
    sub edx, [rip + g_pmt + 4*MI_12]
    sub edx, [rip + g_mt + 4*MI_1]
    sub edx, [rip + g_mt + 4*MI_1]
    mov ecx, [rsp + 24]
    sub ecx, [rip + g_pmt + 4*MI_4]
    sub ecx, [rip + g_mt + 4*MI_1]
    sub ecx, [rip + g_mt + 4*MI_1]
    PM r8d, MI_RADIUS
    COLOR r9d, T_PANEL
    call gfx_round_rect
    # the buttons from the right: Remove (x), Send now, Edit
    mov eax, [rsp]
    add eax, [rsp + 8]
    sub eax, [rip + g_pmt + 4*MI_12]
    sub eax, [rip + g_pmt + 4*MI_6]
    mov [rsp + 28], eax
    mov eax, [rsp + 24]         # the buttons' top, centred in the card
    sub eax, [rip + g_pmt + 4*MI_4]
    sub eax, [rsp + 36]
    sar eax, 1
    add eax, [rsp + 20]
    mov [rsp + 32], eax
    mov eax, [rsp + 36]
    sub [rsp + 28], eax
    mov edi, [rsp + 16]
    add edi, ID_AGQ_DEL
    mov esi, [rsp + 28]
    mov edx, [rsp + 32]
    mov ecx, [rsp + 36]
    mov r8d, [rsp + 36]
    mov r9d, IC_CLOSE
    call ui_icon_btn
    mov [rsp + 40], eax
    mov edi, [rsp + 16]
    mov ecx, [rsp + 28]
    mov edx, [rsp + 32]
    lea rax, [rip + q_pos]
    imul edi, edi, 24
    mov [rax + rdi + 16], ecx
    mov [rax + rdi + 20], edx
    test dword ptr [rsp + 40], UB_CLICK
    jz 4f
    mov dword ptr [rip + q_act], 3
    mov eax, [rsp + 16]
    mov [rip + q_row], eax
4:  lea rdi, [rip + .Lnow]      # Send now
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    lea rsi, [rip + .Lnow]
    call text_width
    add eax, [rip + g_pmt + 4*MI_16]
    add eax, [rip + g_pmt + 4*MI_4]
    sub [rsp + 28], eax
    mov edi, [rsp + 16]
    add edi, ID_AGQ_NOW
    mov esi, [rsp + 28]
    mov edx, [rsp + 32]
    mov ecx, [rsp + 36]
    lea r8, [rip + .Lnow]
    call small_btn
    mov [rsp + 40], eax
    mov edi, [rsp + 16]
    imul edi, edi, 24
    lea rax, [rip + q_pos]
    mov ecx, [rsp + 28]
    mov edx, [rsp + 32]
    mov [rax + rdi + 8], ecx
    mov [rax + rdi + 12], edx
    test dword ptr [rsp + 40], UB_CLICK
    jz 5f
    mov dword ptr [rip + q_act], 2
    mov eax, [rsp + 16]
    mov [rip + q_row], eax
5:  mov eax, [rsp + 36]         # Edit (the pencil)
    add eax, [rip + g_pmt + 4*MI_4]
    sub [rsp + 28], eax
    mov edi, [rsp + 16]
    add edi, ID_AGQ_EDIT
    mov esi, [rsp + 28]
    mov edx, [rsp + 32]
    mov ecx, [rsp + 36]
    mov r8d, [rsp + 36]
    mov r9d, IC_EDIT
    call ui_icon_btn
    mov [rsp + 40], eax
    mov edi, [rsp + 16]
    imul edi, edi, 24
    lea rax, [rip + q_pos]
    mov ecx, [rsp + 28]
    mov edx, [rsp + 32]
    mov [rax + rdi], ecx
    mov [rax + rdi + 4], edx
    test dword ptr [rsp + 40], UB_CLICK
    jz 6f
    mov dword ptr [rip + q_act], 1
    mov eax, [rsp + 16]
    mov [rip + q_row], eax
6:  # its number, then its first line cut with "…" before the buttons
    lea rdi, [rip + q_sb]
    call sb_clear
    lea rdi, [rip + q_sb]
    movsxd rsi, dword ptr [rsp + 16]
    inc rsi
    call sb_push_u64
    lea rdi, [rip + q_sb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + ag_fsmall]
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_12]
    add esi, [rip + g_pmt + 4*MI_12]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    sub ecx, [rip + g_pmt + 4*MI_4]
    mov r8, [rip + q_sb + SB_ptr]
    COLOR r9d, T_MUTED
    call ui_text_c
    add eax, [rip + g_pmt + 4*MI_8]
    mov r13d, eax               # the text's x
    xor ecx, ecx                # its first line
7:  cmp rcx, r12
    jae 71f
    cmp byte ptr [rbx + rcx], 10
    je 71f
    inc rcx
    jmp 7b
71: mov r8, rcx
    mov eax, [rsp + 28]
    sub eax, r13d
    sub eax, [rip + g_pmt + 4*MI_8]
    jle 8f
    mov [rsp + 40], eax
    mov rax, [rip + ag_fsmall]
    mov edx, [rsp + 24]
    sub edx, [rip + g_pmt + 4*MI_4]
    sub edx, [rax + FACE_lineh]
    sar edx, 1
    add edx, [rsp + 20]
    add edx, [rax + FACE_ascent]
    mov rdi, rax
    mov esi, r13d
    mov rcx, rbx
    COLOR r9d, T_FG
    mov eax, [rsp + 40]
    push rax
    push rax
    call text_draw_fit
    add rsp, 16
8:  mov eax, [rsp + 24]
    add [rsp + 20], eax
    inc dword ptr [rsp + 16]
    jmp .Lq_row
.Lq_done:
    mov eax, [rip + q_act]      # the click, now the rows are drawn
    test eax, eax
    jz 98f
    mov dword ptr [rip + q_act], 0
    cmp eax, 4
    je 94f
    movsxd rsi, dword ptr [rip + q_row]
    mov rdi, r15
    cmp eax, 2
    je 92f
    xor edx, edx
    cmp eax, 1
    jne 91f
    mov edx, 1                  # Edit: back in the box
91: call agent_queue_drop
    jmp 98f
92: call agent_queue_now
    jmp 98f
94: mov rdi, r15                # Clear: every one, gone
    call agent_queue_n
    test rax, rax
    jz 98f
    mov rdi, r15
    xor esi, esi
    xor edx, edx
    call agent_queue_drop
    jmp 94b
98: mov eax, [rsp + 20]
    sub eax, [rsp + 4]
    add eax, [rip + g_pmt + 4*MI_4]
    EPILOGUE
99: xor eax, eax
    EPILOGUE

# FN agq_dump(sb, AS*): print-agent-queue
FN agq_dump
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rbx
    lea rsi, [rip + .Ld_queued]
    call sb_push_cstr
    mov rdi, r12
    call agent_queue_n
    mov r14, rax
    mov rdi, rbx
    mov rsi, rax
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    xor r13d, r13d
1:  cmp r13, r14
    jae 9f
    mov rdi, r12
    mov rsi, r13
    call agent_queue_at
    test rax, rax
    jz 9f
    mov r15, rax
    push rdx
    push rdx
    mov rdi, rbx
    lea rsi, [rip + .Ld_q]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, r13
    call sb_push_u64
    mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    pop rdx
    pop rdx
    mov rdi, rbx
    mov rsi, r15
    call sb_push
    cmp r13d, [rip + q_drawn]   # the buttons as drawn last
    jae 2f
    imul r15, r13, 24
    lea rax, [rip + q_pos]
    add r15, rax
    mov rdi, rbx
    lea rsi, [rip + .Ld_edit]
    call sb_push_cstr
    mov edi, [r15]
    mov esi, [r15 + 4]
    call pos
    mov rdi, rbx
    lea rsi, [rip + .Ld_now]
    call sb_push_cstr
    mov edi, [r15 + 8]
    mov esi, [r15 + 12]
    call pos
    mov rdi, rbx
    lea rsi, [rip + .Ld_del]
    call sb_push_cstr
    mov edi, [r15 + 16]
    mov esi, [r15 + 20]
    call pos
2:  mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    inc r13
    jmp 1b
9:  EPILOGUE

# pos(x, y) using rbx = sb: "X,Y"
pos:
    PROLOGUE
    mov r12d, esi
    mov esi, edi
    mov rdi, rbx
    call sb_push_u64
    mov rdi, rbx
    mov esi, ','
    call sb_push_byte
    mov rdi, rbx
    mov esi, r12d
    call sb_push_u64
    EPILOGUE

.section .rodata
.Lhead: .asciz "QUEUED \xc2\xb7 "
.Lhead2: .asciz " \xc2\xb7 sent in order when the turn ends"
.Lclear: .asciz "Clear"
.Lnow: .asciz "Send now"
.Ld_queued: .asciz "queued "
.Ld_q: .asciz "q "
.Ld_edit: .asciz " edit="
.Ld_now: .asciz " now="
.Ld_del: .asciz " del="
