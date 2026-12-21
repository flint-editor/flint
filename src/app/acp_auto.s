# Auto: flint answers an ACP agent's permission requests itself, for any agent (one with no auto mode of its own
# too). It is a conversation's switch (ACSF_AUTO), the mode menu's one Auto row (agentpop.s build_modes: an
# agent's own auto-like modes are left out of the menu, this stands for them). A
# request is allowed (its "allow_once" option, else "allow_always", else the first) unless a rule holds it back:
# a file outside the project in its call's locations or input, or its command holding one of [agents] auto_ask's
# patterns (comma-separated; "rm ,git push,..." by default). A held request shows its card as without Auto,
# with an info row saying which rule. A band over the box counts what Auto allowed, with Back to Ask.
#
#   acp_auto_on(AS*) -> eax 1         acp_auto_set(AS*, on)
#   acp_auto_check(AS*, toolCall jv) -> rax 0 allowed, else the rule that holds it (cstr)
#   acp_auto_option(params jv) -> rax the option to pick (cstr), 0 none
#   acp_auto_allowed(AS*)             one more allowed
#   acp_auto_held(AS*, rule cstr)     an info row: Auto stopped there
#   acp_auto_band_h(AS*, w) -> eax, acp_auto_band_draw(AS*, x, y, w) -> eax   bands_h's, bands_draw's
.include "flint.inc"

.equ ID_AUTO_BACK, 0x76f000

.bss
.p2align 3
a_sb: .zero SB_SIZE
a_opt: .zero 256
a_rule: .zero 128
a_count: .quad 0                # allowed in the conversation the band shows
a_as: .quad 0

.text

# acs(AS*) -> rax its ACS, 0 for another kind
acs:
    xor eax, eax
    test rdi, rdi
    jz 9f
    cmp dword ptr [rdi + AS_kind], AG_ACP
    jne 9f
    mov rax, [rdi + AS_acp]
9:  ret

# FN acp_auto_on(AS*) -> eax
FN acp_auto_on
    sub rsp, 8
    call acs
    add rsp, 8
    test rax, rax
    jz 9f
    mov eax, [rax + ACS_flags]
    and eax, ACSF_AUTO
    setnz al
    movzx eax, al
9:  ret

# FN acp_auto_set(AS*, on)
FN acp_auto_set
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    call acs
    test rax, rax
    jz 9f
    and dword ptr [rax + ACS_flags], ~ACSF_AUTO
    test r12d, r12d
    jz 1f
    or dword ptr [rax + ACS_flags], ACSF_AUTO
1:  cmp rbx, [rip + a_as]
    je 2f
    mov [rip + a_as], rbx
    mov qword ptr [rip + a_count], 0
2:  mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# inside(ptr, len) -> eax 1 when the path is in the project (relative paths are)
inside:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov eax, 1
    test r13, r13
    jz 9f
    cmp byte ptr [r12], '/'
    jne 9f
    mov rbx, [rip + g_project]
    xor eax, eax
    test rbx, rbx
    jz 9f
    mov rdi, rbx
    call strlen
    cmp rax, r13
    ja 8f
    mov r14, rax
    mov rdi, r12
    mov rsi, rbx
    mov rdx, rax
    call memeq
    test eax, eax
    jz 8f
    cmp r14, r13                # the project itself, or under it
    je 7f
    cmp byte ptr [r12 + r14], '/'
    jne 8f
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
9:  EPILOGUE

# path_rule(jv string or 0) -> eax 1 when it is a path outside the project
path_rule:
    PROLOGUE
    call json_str
    test rdx, rdx
    jz 8f
    mov rdi, rax
    mov rsi, rdx
    call inside
    xor eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# has_pat(ptr, len) -> rax the first auto_ask pattern the text holds (copied to a_rule), 0 none
has_pat:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov rbx, [rip + cfg_auto_ask]
    test rbx, rbx
    jz 8f
1:  cmp byte ptr [rbx], 0
    je 8f
    mov r14, rbx                # one pattern: to the next comma
2:  movzx eax, byte ptr [r14]
    test eax, eax
    jz 3f
    cmp eax, ','
    je 3f
    inc r14
    jmp 2b
3:  mov r15, r14
    sub r15, rbx                # its length
    test r15, r15
    jz 6f
    xor ecx, ecx                # is it in the text?
4:  mov rax, r13
    sub rax, rcx
    cmp rax, r15
    jb 6f
    push rcx
    push rcx
    lea rdi, [r12 + rcx]
    mov rsi, rbx
    mov rdx, r15
    call memeq
    pop rcx
    pop rcx
    test eax, eax
    jnz 5f
    inc rcx
    jmp 4b
5:  cmp r15, 127
    jbe 51f
    mov r15d, 127
51: lea rdi, [rip + a_rule]
    mov rsi, rbx
    mov rdx, r15
    call memcpy
    lea rax, [rip + a_rule]
    mov byte ptr [rax + r15], 0
    EPILOGUE
6:  mov rbx, r14
    cmp byte ptr [rbx], ','
    jne 1b
    inc rbx
    jmp 1b
8:  xor eax, eax
    EPILOGUE

# FN acp_auto_check(AS*, toolCall jv) -> rax 0 or the rule
FN acp_auto_check
    PROLOGUE
    mov r12, rsi
    test r12, r12
    jz 8f
    mov rdi, r12                # its locations: each path in the project
    lea rsi, [rip + .Lk_locations]
    call json_get
    mov r13, rax
    xor r14d, r14d
1:  mov rdi, r13
    call json_len
    cmp r14d, eax
    jae 2f
    mov rdi, r13
    mov esi, r14d
    inc r14d
    call json_at
    mov rdi, rax
    lea rsi, [rip + .Lk_path]
    call json_get
    mov rdi, rax
    call path_rule
    test eax, eax
    jz 1b
    jmp 7f
2:  mov rdi, r12                # its input: the paths it names, its command
    lea rsi, [rip + .Lk_raw]
    call json_get
    mov r13, rax
    test r13, r13
    jz 4f
    lea r14, [rip + path_keys]
3:  mov rsi, [r14]
    test rsi, rsi
    jz 31f
    add r14, 8
    mov rdi, r13
    call json_get
    mov rdi, rax
    call path_rule
    test eax, eax
    jz 3b
    jmp 7f
31: mov rdi, r13
    lea rsi, [rip + .Lk_command]
    call json_get
    mov rdi, rax
    call json_type
    cmp eax, JT_ARR             # ["bash","-c","..."]: each word
    jne 32f
    mov rdi, r13
    lea rsi, [rip + .Lk_command]
    call json_get
    mov r14, rax
    xor r15d, r15d
33: mov rdi, r14
    call json_len
    cmp r15d, eax
    jae 4f
    mov rdi, r14
    mov esi, r15d
    inc r15d
    call json_at
    mov rdi, rax
    call json_str
    mov rdi, rax
    mov rsi, rdx
    call has_pat
    test rax, rax
    jnz 9f
    jmp 33b
32: mov rdi, r13
    lea rsi, [rip + .Lk_command]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 4f
    mov rdi, rax
    mov rsi, rdx
    call has_pat
    test rax, rax
    jnz 9f
4:  mov rdi, r12                # the call's title (an agent that names the command there)
    lea rsi, [rip + .Lk_title]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 8f
    mov rdi, rax
    mov rsi, rdx
    call has_pat
    jmp 9f
7:  lea rax, [rip + .Loutside]
    EPILOGUE
8:  xor eax, eax
9:  EPILOGUE

# FN acp_auto_option(params jv) -> rax cstr (a_opt) or 0: allow_once, else allow_always, else the first
FN acp_auto_option
    PROLOGUE
    lea rsi, [rip + .Lk_options]
    call json_get
    mov r12, rax
    lea r13, [rip + .Lv_once]
1:  xor r14d, r14d
2:  mov rdi, r12
    call json_len
    cmp r14d, eax
    jae 4f
    mov rdi, r12
    mov esi, r14d
    inc r14d
    call json_at
    mov rbx, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_kind]
    call json_get
    mov rdi, rax
    mov rsi, r13
    call json_is
    test eax, eax
    jz 2b
    jmp 6f
4:  lea rax, [rip + .Lv_always]
    cmp r13, rax
    je 8f
    mov r13, rax
    jmp 1b
6:  mov rdi, rbx
    lea rsi, [rip + .Lk_option_id]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 8f
    cmp rdx, 255
    ja 8f
    mov r14, rdx
    lea rdi, [rip + a_opt]
    mov rsi, rax
    call memcpy
    lea rax, [rip + a_opt]
    mov byte ptr [rax + r14], 0
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN acp_auto_allowed(AS*)
FN acp_auto_allowed
    cmp rdi, [rip + a_as]
    je 1f
    mov [rip + a_as], rdi
    mov qword ptr [rip + a_count], 0
1:  inc qword ptr [rip + a_count]
    mov dword ptr [rip + g_dirty], 1
    ret

# FN acp_auto_held(AS*, rule cstr): "Auto stopped here: a rule says ask (RULE)."
FN acp_auto_held
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rip + a_sb]
    call sb_clear
    lea rdi, [rip + a_sb]
    lea rsi, [rip + .Lheld]
    call sb_push_cstr
    lea rdi, [rip + a_sb]
    mov rsi, r12
    call sb_push_cstr
    lea rdi, [rip + a_sb]
    lea rsi, [rip + .Lheld2]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, R_INFO
    mov rdx, [rip + a_sb + SB_ptr]
    mov rcx, [rip + a_sb + SB_len]
    xor r8d, r8d
    call agents_msg_add
    EPILOGUE

# FN acp_auto_band_h(AS*, w) -> eax
FN acp_auto_band_h
    sub rsp, 8
    call acp_auto_on
    add rsp, 8
    test eax, eax
    jz 9f
    PM eax, MI_28
    add eax, [rip + g_pmt + 4*MI_8]
9:  ret

# FN acp_auto_band_draw(AS*, x, y, w) -> eax: "Auto · flint allows requests · N so far" and Back to Ask
FN acp_auto_band_draw
    PROLOGUE 32
    mov rbx, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    call acp_auto_on
    test eax, eax
    jz 98f
    mov eax, [rsp + 4]
    add eax, [rip + g_pmt + 4*MI_8]
    mov [rsp + 4], eax
    PM eax, MI_28
    mov [rsp + 12], eax
    COLOR edi, T_PANEL          # a warning's tint: it acts by itself
    COLOR esi, T_WARNING
    mov edx, 40
    call color_mix
    mov r9d, eax
    mov edi, [rsp]
    add edi, [rip + g_pmt + 4*MI_12]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    sub edx, [rip + g_pmt + 4*MI_12]
    sub edx, [rip + g_pmt + 4*MI_12]
    mov ecx, [rsp + 12]
    PM r8d, MI_RADIUS
    call gfx_round_rect
    lea rdi, [rip + a_sb]
    call sb_clear
    lea rdi, [rip + a_sb]
    lea rsi, [rip + .Lband]
    call sb_push_cstr
    xor esi, esi
    cmp rbx, [rip + a_as]
    jne 1f
    mov rsi, [rip + a_count]
1:  lea rdi, [rip + a_sb]
    call sb_push_u64
    lea rdi, [rip + a_sb]
    lea rsi, [rip + .Lband2]
    call sb_push_cstr
    lea rdi, [rip + a_sb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + ag_fsmall]
    mov esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_20]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8, [rip + a_sb + SB_ptr]
    COLOR r9d, T_FG
    call ui_text_c
    lea rdi, [rip + .Lback]     # Back to Ask, at the right
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    lea rsi, [rip + .Lback]
    call text_width
    mov [rsp + 16], eax
    mov esi, [rsp]
    add esi, [rsp + 8]
    sub esi, [rip + g_pmt + 4*MI_20]
    sub esi, eax
    mov [rsp + 20], esi
    mov edi, ID_AUTO_BACK
    mov edx, [rsp + 4]
    mov ecx, eax
    mov r8d, [rsp + 12]
    call ui_btn
    mov [rsp + 24], eax
    COLOR r9d, T_WARNING
    test dword ptr [rsp + 24], UB_HOVER
    jz 2f
    COLOR r9d, T_FG
2:  mov rdi, [rip + ag_fsmall]
    mov esi, [rsp + 20]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    lea r8, [rip + .Lback]
    call ui_text_c
    test dword ptr [rsp + 24], UB_CLICK
    jz 3f
    mov rdi, rbx
    xor esi, esi
    call acp_auto_set
3:  PM eax, MI_28
    add eax, [rip + g_pmt + 4*MI_8]
    EPILOGUE
98: xor eax, eax
    EPILOGUE

.data
.p2align 3
path_keys: .quad .Lk_file_path, .Lk_path, .Lk_abs_path, .Lk_notebook, 0

.section .rodata
.Lk_locations: .asciz "locations"
.Lk_path: .asciz "path"
.Lk_raw: .asciz "rawInput"
.Lk_file_path: .asciz "file_path"
.Lk_abs_path: .asciz "abs_path"
.Lk_notebook: .asciz "notebook_path"
.Lk_command: .asciz "command"
.Lk_title: .asciz "title"
.Lk_options: .asciz "options"
.Lk_kind: .asciz "kind"
.Lk_option_id: .asciz "optionId"
.Lv_once: .asciz "allow_once"
.Lv_always: .asciz "allow_always"
.Loutside: .asciz "a file outside the project"
.Lheld: .asciz "Auto stopped here: a rule says ask ("
.Lheld2: .asciz ")."
.Lband: .asciz "Auto \xc2\xb7 flint allows requests \xc2\xb7 "
.Lband2: .asciz " so far"
.Lback: .asciz "Back to Ask"
