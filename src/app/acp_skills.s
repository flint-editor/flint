# Skills for ACP conversations: the folders with a SKILL.md under ~/.claude/skills (personal) and the
# project's .claude/skills (project), each on or off for every thread and for one thread.
#
# ACP has no way to switch an agent's skill off, so flint says it: a prompt that has skills off carries a text
# block before the message, "flint: these skills are turned off in this conversation; do not use them: A, B."
# (acp_skills_note). Off for every thread is the config's [agents] skill.NAME.disabled = true (kept for a
# skill that is not there now); one thread differs through its options (acp_mcp.s's tokens): "s+NAME" (on here
# though off for all), "s-NAME" (off here).
#
#   acp_skills_reset(), acp_skills_cfg_key(key, keylen, val, vallen) -> eax 1 taken, acp_skills_cfg_save(sb)
#   acp_skills_scan()            the folders read again (the menu, a prompt, print-acp-skills)
#   acp_skill_count() -> rax, acp_skill_named(ptr, len) -> eax its index or -1
#   acp_skill_on(AS* or 0, i) -> eax 1 on for it (without one: the draft's options, else the default)
#   acp_skill_global(i, on), acp_skill_thread(AS* or 0, i, on)
#   acp_skills_note(AS* or 0) -> rax ptr, rdx len of the prompt's note (0, 0 with every skill on)
#   acp_skills_menu(), acp_skills_frame()   the skills' menu at the pointer, after a frame (acp_mcp_frame)
#   acp_skills_dump(sb, AS* or 0)  print-acp-skills: "NAME on|off default=on|off here=+|-|= personal|project"
.include "flint.inc"

.equ SK_MAX, 24
.equ OFF_MAX, 64
.equ NAME_MAX, 64
.equ DESC_MAX, 128

.bss
.p2align 3
names: .zero SK_MAX * NAME_MAX  # the skills found: their folder's names
kinds: .zero SK_MAX * 4         # 0 personal, 1 project
nsk: .quad 0
offs: .zero OFF_MAX * NAME_MAX  # off for every thread (the config's)
noff: .quad 0
bsb: .zero SB_SIZE              # the folder being read, then a SKILL.md's path
nsb: .zero SB_SIZE              # the note
scan_kind: .long 0
pend: .long 0                   # a menu to open after the frame: 1 the skills, 2 one skill's
cur: .long 0
tok: .zero NAME_MAX + 8
items: .zero 16 * (SK_MAX + 10)
labs: .zero 8192
labs_n: .quad 0
lab_start: .quad 0
items_n: .quad 0
scope: .long 0                  # 0 this thread, 1 all threads
keep_pos: .long 0
next_sw: .long 0
.p2align 3
sws: .zero 4 * (SK_MAX + 10)
hints: .zero 8 * (SK_MAX + 10)
next_hint: .quad 0
subs: .zero 8 * (SK_MAX + 10)   # the line under each item (a skill's description)
next_sub: .quad 0
descs: .zero SK_MAX * DESC_MAX  # each skill's description (its SKILL.md's "description:" line), "" none
dtmp: .zero DESC_MAX            # the one just read

.text

# ---- names ----

# put_name(dst, ptr, len): a name of at most NAME_MAX - 1 bytes, ended by 0
put_name:
    cmp rdx, NAME_MAX - 1
    jbe 1f
    mov edx, NAME_MAX - 1
1:  xor ecx, ecx
2:  cmp rcx, rdx
    jae 3f
    mov al, [rsi + rcx]
    mov [rdi + rcx], al
    inc rcx
    jmp 2b
3:  mov byte ptr [rdi + rcx], 0
    ret

# off_find(ptr, len) -> eax its index in offs, or -1
off_find:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    xor ebx, ebx
1:  cmp rbx, [rip + noff]
    jae 8f
    imul rdx, rbx, NAME_MAX
    lea rax, [rip + offs]
    add rdx, rax
    mov rdi, r12
    mov rsi, r13
    call str_eq_cstr
    test eax, eax
    jnz 2f
    inc rbx
    jmp 1b
2:  mov eax, ebx
    EPILOGUE
8:  mov eax, -1
    EPILOGUE

# name_at(i) -> rax cstr
name_at:
    imul rax, rdi, NAME_MAX
    lea rcx, [rip + names]
    add rax, rcx
    ret

# default_on(i) -> eax 1 when skill i is not off for every thread
default_on:
    PROLOGUE
    call name_at
    mov rbx, rax
    mov rdi, rax
    call strlen
    mov rsi, rax
    mov rdi, rbx
    call off_find
    xor ecx, ecx
    test eax, eax
    sets cl
    mov eax, ecx
    EPILOGUE

# ---- the config ----

FN acp_skills_reset
    mov qword ptr [rip + noff], 0
    ret

# FN acp_skills_cfg_key(key, keylen, val, vallen) -> eax 1 when it is skill.NAME.disabled
FN acp_skills_cfg_key
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    lea rdx, [rip + .Lskill_dot]
    mov ecx, 6
    call str_starts
    test eax, eax
    jz 9f
    add rbx, 6
    sub r12, 6
    cmp r12, 9
    jbe 7f
    lea rdi, [rbx + r12 - 9]
    mov esi, 9
    lea rdx, [rip + .Ldisabled]
    call str_eq_cstr
    test eax, eax
    jz 7f
    sub r12, 9
    jz 7f
    mov rdi, r13                # = true: off for every thread
    mov rsi, r14
    lea rdx, [rip + .Ltrue]
    call str_eq_cstr
    test eax, eax
    jz 7f
    mov rdi, rbx
    mov rsi, r12
    call off_find
    test eax, eax
    jns 7f
    mov rax, [rip + noff]
    cmp rax, OFF_MAX
    jae 7f
    imul rdi, rax, NAME_MAX
    lea rcx, [rip + offs]
    add rdi, rcx
    mov rsi, rbx
    mov rdx, r12
    call put_name
    inc qword ptr [rip + noff]
7:  mov eax, 1
    EPILOGUE
9:  xor eax, eax
    EPILOGUE

# FN acp_skills_cfg_save(sb): "skill.NAME.disabled = true" a line each
FN acp_skills_cfg_save
    PROLOGUE
    mov r12, rdi
    xor ebx, ebx
1:  cmp rbx, [rip + noff]
    jae 9f
    imul r13, rbx, NAME_MAX
    lea rax, [rip + offs]
    add r13, rax
    inc rbx
    mov rdi, r12
    lea rsi, [rip + .Lskill_dot]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, r13
    call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Loff_line]
    call sb_push_cstr
    jmp 1b
9:  EPILOGUE

# ---- the folders ----

# scan_dir(base cstr, sub cstr, kind): BASE/SUB's folders that hold a SKILL.md
scan_dir:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov [rip + scan_kind], edx
    test rbx, rbx
    jz 9f
    lea rdi, [rip + bsb]
    call sb_clear
    lea rdi, [rip + bsb]
    mov rsi, rbx
    call sb_push_cstr
    lea rdi, [rip + bsb]
    mov rsi, r12
    call sb_push_cstr
    lea rdi, [rip + bsb]
    xor esi, esi
    call sb_push_byte
    dec qword ptr [rip + bsb + SB_len]
    mov rdi, [rip + bsb + SB_ptr]
    lea rsi, [rip + scan_cb]
    xor edx, edx
    call dir_each
9:  EPILOGUE

# scan_cb(ctx, name, is_dir): a folder with a SKILL.md is a skill (a name found already is kept once)
scan_cb:
    PROLOGUE
    mov rbx, rsi
    test edx, edx
    jz 9f
    cmp byte ptr [rbx], '.'
    je 9f
    cmp qword ptr [rip + nsk], SK_MAX
    jae 9f
    mov r12, [rip + bsb + SB_len]    # BASE/NAME/SKILL.md, then back to BASE
    lea rdi, [rip + bsb]
    mov esi, '/'
    call sb_push_byte
    lea rdi, [rip + bsb]
    mov rsi, rbx
    call sb_push_cstr
    lea rdi, [rip + bsb]
    lea rsi, [rip + .Lskill_md]
    call sb_push_cstr
    lea rdi, [rip + bsb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + bsb + SB_ptr]
    call file_stamp
    mov r13, rax
    test r13, r13
    jz 0f
    mov rdi, [rip + bsb + SB_ptr]
    call desc_read
0:  mov [rip + bsb + SB_len], r12
    mov rax, [rip + bsb + SB_ptr]
    mov byte ptr [rax + r12], 0
    test r13, r13
    jz 9f
    mov rdi, rbx
    call strlen
    mov r13, rax
    mov rdi, rbx
    mov rsi, r13
    call acp_skill_named
    test eax, eax
    jns 9f
    mov rax, [rip + nsk]
    mov ecx, [rip + scan_kind]
    lea rdx, [rip + kinds]
    mov [rdx + rax*4], ecx
    imul rdi, rax, NAME_MAX
    lea rcx, [rip + names]
    add rdi, rcx
    mov rsi, rbx
    mov rdx, r13
    call put_name
    mov rax, [rip + nsk]        # its description
    imul rdi, rax, DESC_MAX
    lea rcx, [rip + descs]
    add rdi, rcx
    lea rsi, [rip + dtmp]
    mov edx, DESC_MAX - 1
    xor ecx, ecx
1:  mov al, [rsi + rcx]
    mov [rdi + rcx], al
    test al, al
    jz 2f
    inc rcx
    cmp rcx, rdx
    jb 1b
    mov byte ptr [rdi + rcx], 0
2:  inc qword ptr [rip + nsk]
9:  EPILOGUE

# FN acp_skills_scan()
FN acp_skills_scan
    PROLOGUE
    mov qword ptr [rip + nsk], 0
    lea rdi, [rip + .Lhome]
    call getenv
    mov rdi, rax
    lea rsi, [rip + .Lsub]
    xor edx, edx
    call scan_dir
    mov rdi, [rip + g_project]
    lea rsi, [rip + .Lsub]
    mov edx, 1
    call scan_dir
    EPILOGUE

FN acp_skill_count
    mov rax, [rip + nsk]
    ret

# FN acp_skill_name(i) -> rax cstr; acp_skill_desc(i) -> rax cstr ("" none); acp_skill_default(i) -> eax 1 when
#   it is not off for every thread (the list's Skills tab: acp_tabs.s)
FN acp_skill_name
    jmp name_at
FN acp_skill_desc
    imul rax, rdi, DESC_MAX
    lea rcx, [rip + descs]
    add rax, rcx
    ret
FN acp_skill_default
    jmp default_on

# FN acp_skill_named(ptr, len) -> eax its index or -1
FN acp_skill_named
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    xor ebx, ebx
1:  cmp rbx, [rip + nsk]
    jae 8f
    mov rdi, rbx
    call name_at
    mov rdx, rax
    mov rdi, r12
    mov rsi, r13
    call str_eq_cstr
    test eax, eax
    jnz 2f
    inc rbx
    jmp 1b
2:  mov eax, ebx
    EPILOGUE
8:  mov eax, -1
    EPILOGUE

# ---- on, off ----

# tok_of(sign, i) -> rax "s+NAME" or "s-NAME"
tok_of:
    PROLOGUE
    mov ebx, edi
    mov rdi, rsi
    call name_at
    mov rsi, rax
    lea rdi, [rip + tok]
    mov byte ptr [rdi], 's'
    mov [rdi + 1], bl
    xor ecx, ecx
1:  movzx eax, byte ptr [rsi + rcx]
    mov [rdi + rcx + 2], al
    test eax, eax
    jz 2f
    inc ecx
    cmp ecx, NAME_MAX
    jb 1b
    mov byte ptr [rdi + rcx + 2], 0
2:  lea rax, [rip + tok]
    EPILOGUE

# FN acp_skill_on(AS* or 0, i) -> eax
FN acp_skill_on
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    xor r13d, r13d
    cmp r12, [rip + nsk]
    jae 9f
    mov rdi, r12
    call default_on
    mov r13d, eax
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

# FN acp_skill_global(i, on): on or off for every thread (the config is written)
FN acp_skill_global
    PROLOGUE
    mov r12, rdi
    mov r13d, esi
    cmp r12, [rip + nsk]
    jae 9f
    mov rdi, r12
    call name_at
    mov rbx, rax
    mov rdi, rax
    call strlen
    mov r14, rax
    mov rdi, rbx
    mov rsi, r14
    call off_find
    test r13d, r13d
    jz 3f
    test eax, eax               # on: out of the list (the last one takes its place)
    js 8f
    mov rcx, [rip + noff]
    dec rcx
    mov [rip + noff], rcx
    cmp eax, ecx
    je 8f
    imul rdi, rax, NAME_MAX
    lea rdx, [rip + offs]
    add rdi, rdx
    imul rsi, rcx, NAME_MAX
    add rsi, rdx
    mov ecx, NAME_MAX
    rep movsb
    jmp 8f
3:  test eax, eax               # off: into the list
    jns 8f
    mov rax, [rip + noff]
    cmp rax, OFF_MAX
    jae 8f
    imul rdi, rax, NAME_MAX
    lea rcx, [rip + offs]
    add rdi, rcx
    mov rsi, rbx
    mov rdx, r14
    call put_name
    inc qword ptr [rip + noff]
8:  call config_save
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# FN acp_skill_thread(AS* or 0, i, on): on or off for this thread only (no token when that is the default)
FN acp_skill_thread
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    cmp r12, [rip + nsk]
    jae 9f
    mov rdi, r12
    call default_on
    mov r14d, eax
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
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# FN acp_skills_note(AS* or 0) -> rax ptr, rdx len: the prompt's note on the skills that are off, or 0, 0
FN acp_skills_note
    PROLOGUE
    mov rbx, rdi
    call acp_skills_scan
    lea rdi, [rip + nsb]
    call sb_clear
    xor r12d, r12d
    xor r13d, r13d              # how many are off
1:  cmp r12, [rip + nsk]
    jae 3f
    mov rdi, rbx
    mov rsi, r12
    call acp_skill_on
    test eax, eax
    jnz 2f
    lea rdi, [rip + nsb]
    lea rsi, [rip + .Lnote]
    test r13, r13
    jz 11f
    lea rsi, [rip + .Lcomma]
11: call sb_push_cstr
    mov rdi, r12
    call name_at
    lea rdi, [rip + nsb]
    mov rsi, rax
    call sb_push_cstr
    inc r13
2:  inc r12
    jmp 1b
3:  xor eax, eax
    xor edx, edx
    test r13, r13
    jz 9f
    lea rdi, [rip + nsb]
    lea rsi, [rip + .Lnote_end]
    call sb_push_cstr
    mov rax, [rip + nsb + SB_ptr]
    mov rdx, [rip + nsb + SB_len]
9:  EPILOGUE

# ---- the menu ----

lab:
    mov rcx, [rip + labs_n]
    lea rdx, [rip + labs]
1:  movzx eax, byte ptr [rdi]
    test eax, eax
    jz 2f
    cmp rcx, 8190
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
item:
    mov rax, [rip + items_n]
    cmp rax, SK_MAX + 8
    jae 9f
    shl rax, 4
    lea rcx, [rip + items]
    mov [rcx + rax], rdi
    mov [rcx + rax + 8], rsi
    mov qword ptr [rcx + rax + 16], 0
    shr rax, 4
    mov edx, [rip + next_sw]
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

# desc_read(path cstr): dtmp is the text after "description:" in the file's first 4 KiB (its line, without a
#   quote before it, DESC_MAX - 1 bytes at most), "" when it has none
desc_read:
    PROLOGUE
    mov byte ptr [rip + dtmp], 0
    mov esi, 1 << 20
    call file_read_limited
    test rax, rax
    jz 9f
    mov rbx, rax
    mov r12, rdx
    cmp r12, 4096
    jbe 1f
    mov r12d, 4096
1:  mov rdi, rbx
    mov rsi, r12
    lea rdx, [rip + .Ldesc_key]
    mov ecx, 12
    call str_find
    test rax, rax
    js 8f
    lea r13, [rbx + rax + 12]
    lea r14, [rbx + r12]        # the end
2:  cmp r13, r14                # blanks and one quote before it
    jae 8f
    movzx eax, byte ptr [r13]
    cmp eax, ' '
    je 3f
    cmp eax, '"'
    je 3f
    cmp eax, 39
    jne 4f
3:  inc r13
    jmp 2b
4:  xor ecx, ecx
    lea rdx, [rip + dtmp]
5:  cmp r13, r14
    jae 6f
    movzx eax, byte ptr [r13]
    cmp eax, 10
    je 6f
    cmp eax, 13
    je 6f
    cmp ecx, DESC_MAX - 1
    jae 6f
    mov [rdx + rcx], al
    inc ecx
    inc r13
    jmp 5b
6:  test ecx, ecx               # a closing quote goes
    jz 7f
    movzx eax, byte ptr [rdx + rcx - 1]
    cmp eax, '"'
    je 61f
    cmp eax, 39
    jne 7f
61: dec ecx
7:  mov byte ptr [rdx + rcx], 0
8:  mov rdi, rbx
    call mem_free
9:  EPILOGUE

# thread_ok() -> eax 1 when a thread of an ACP agent shows, or a new one is being written
thread_ok:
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

# FN acp_skills_menu()
FN acp_skills_menu
    mov dword ptr [rip + scope], 0
    mov dword ptr [rip + pend], 1
    mov dword ptr [rip + g_dirty], 1
    ret

# FN acp_skills_frame(): a frame was drawn: the menu that waits opens
FN acp_skills_frame
    PROLOGUE
    mov ebx, [rip + pend]
    test ebx, ebx
    jz 9f
    mov dword ptr [rip + pend], 0
    mov qword ptr [rip + labs_n], 0
    mov qword ptr [rip + lab_start], 0
    mov qword ptr [rip + items_n], 0
    call acp_skills_scan
    call agents_viewed
    mov r15, rax
    call thread_ok              # in a thread the switches are the thread's own: the menu has no segment
    test eax, eax               #   (every thread's are on the list's Skills tab: acp_tabs.s; acp_skills_scope
    jnz 0f                      #   is the control command's); without a thread, the defaults
    mov dword ptr [rip + scope], 1
0:  xor r12d, r12d              # ---- how many are on in the scope shown: "N of M on" at the title's right
    xor ebx, ebx
70: cmp r12, [rip + nsk]
    jae 72f
    mov rdi, r12
    call default_on
    cmp dword ptr [rip + scope], 0
    jne 71f
    mov rdi, r15
    mov rsi, r12
    call acp_skill_on
71: add ebx, eax
    inc r12
    jmp 70b
72: mov edi, ebx
    call lab_num
    lea rdi, [rip + .Lof]
    call lab
    mov rdi, [rip + nsk]
    call lab_num
    lea rdi, [rip + .Lon_sfx]
    call lab
    call lab_done
    mov [rip + next_hint], rax
    lea rdi, [rip + .Lh_title]   # ---- the title, then (in a thread) This thread | All threads
    mov esi, 1
    call item
62:
    xor r14d, r14d              # personal first, then the project's: a heading before each group it has
60: xor r12d, r12d
    xor ebx, ebx                # the group's heading given
1:  cmp r12, [rip + nsk]
    jae 3f
    lea rcx, [rip + kinds]
    cmp [rcx + r12*4], r14d
    jne 25f
    test ebx, ebx
    jnz 11f
    mov ebx, 1
    lea rdi, [rip + .Lg_personal]
    test r14d, r14d
    jz 10f
    lea rdi, [rip + .Lg_project]
10: mov esi, 1
    call item
11: mov rdi, r12
    call default_on
    mov r13d, eax
    cmp dword ptr [rip + scope], 0
    jne 2f
    mov rdi, r15
    mov rsi, r12
    call acp_skill_on
    cmp eax, r13d
    je 2f
    lea rcx, [rip + .Ls_onhere]
    test eax, eax
    jnz 12f
    lea rcx, [rip + .Ls_offhere]
12: mov [rip + next_hint], rcx
2:  inc eax
    mov [rip + next_sw], eax
    imul rax, r12, DESC_MAX     # its description under its name
    lea rcx, [rip + descs]
    add rax, rcx
    cmp byte ptr [rax], 0
    je 13f
    mov [rip + next_sub], rax
13: mov rdi, r12
    call name_at
    mov rdi, rax
    lea rcx, [rip + handlers]
    mov rsi, [rcx + r12*8]
    call item
25: inc r12
    jmp 1b
3:  inc r14d
    cmp r14d, 2
    jb 60b
    cmp qword ptr [rip + nsk], 0
    jne 4f
    lea rdi, [rip + .Lnone]
    lea rsi, [rip + h_nop]
    call item
4:  mov dword ptr [rip + next_sw], 6    # ---- the note
    lea rdi, [rip + .Lcard_note]
    mov esi, 1
    call item
5:  lea rdi, [rip + items]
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
    lea rdi, [rip + subs]       # (the design: a card)
    call ctx_menu_subs
9:  EPILOGUE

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

# FN acp_skills_scope(0 this thread, 1 all threads): the menu's scope, as its segment sets it; the menu opens again
FN acp_skills_scope
    mov [rip + scope], edi
    jmp reopen

h_nop:
    ret
sk_pick:                        # a skill's row: its switch flips for the scope shown, the menu stays
    PROLOGUE
    mov r12d, edi
    cmp dword ptr [rip + scope], 0
    jne 1f
    call thread_ok
    test eax, eax
    jz 1f
    call agents_viewed
    mov rbx, rax
    mov rdi, rbx
    mov esi, r12d
    call acp_skill_on
    xor edx, edx
    test eax, eax
    setz dl
    mov rdi, rbx
    mov esi, r12d
    call acp_skill_thread
    jmp 2f
1:  mov edi, r12d
    call default_on
    xor esi, esi
    test eax, eax
    setz sil
    mov edi, r12d
    call acp_skill_global
2:  call reopen
    EPILOGUE
h_thread:
    PROLOGUE
    call thread_ok
    test eax, eax
    jz 9f
    call agents_viewed
    mov rbx, rax
    mov rdi, rbx
    mov esi, [rip + cur]
    call acp_skill_on
    xor edx, edx
    test eax, eax
    setz dl
    mov rdi, rbx
    mov esi, [rip + cur]
    call acp_skill_thread
9:  EPILOGUE
h_global:
    PROLOGUE
    mov edi, [rip + cur]
    call default_on
    xor esi, esi
    test eax, eax
    setz sil
    mov edi, [rip + cur]
    call acp_skill_global
    EPILOGUE
# FN acp_skills_dump(sb, AS* or 0)
FN acp_skills_dump
    PROLOGUE
    mov rbx, rdi
    mov r15, rsi
    call acp_skills_scan
    xor r12d, r12d
1:  cmp r12, [rip + nsk]
    jae 9f
    mov rdi, r12
    call name_at
    mov rdi, rbx
    mov rsi, rax
    call sb_push_cstr
    mov rdi, r15
    mov rsi, r12
    call acp_skill_on
    mov r13d, eax
    lea rsi, [rip + .Ld_on]
    test eax, eax
    jnz 2f
    lea rsi, [rip + .Ld_off]
2:  mov rdi, rbx
    call sb_push_cstr
    mov rdi, r12
    call default_on
    mov r14d, eax
    lea rsi, [rip + .Ld_don]
    test eax, eax
    jnz 3f
    lea rsi, [rip + .Ld_doff]
3:  mov rdi, rbx
    call sb_push_cstr
    lea rsi, [rip + .Ld_same]
    cmp r13d, r14d
    je 4f
    lea rsi, [rip + .Ld_plus]
    test r13d, r13d
    jnz 4f
    lea rsi, [rip + .Ld_minus]
4:  mov rdi, rbx
    call sb_push_cstr
    lea rcx, [rip + kinds]
    lea rsi, [rip + .Lpersonal]
    cmp dword ptr [rcx + r12*4], 0
    je 5f
    lea rsi, [rip + .Lproject]
5:  mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    inc r12
    jmp 1b
9:  EPILOGUE

h_0:
    mov edi, 0
    jmp sk_pick

h_1:
    mov edi, 1
    jmp sk_pick

h_2:
    mov edi, 2
    jmp sk_pick

h_3:
    mov edi, 3
    jmp sk_pick

h_4:
    mov edi, 4
    jmp sk_pick

h_5:
    mov edi, 5
    jmp sk_pick

h_6:
    mov edi, 6
    jmp sk_pick

h_7:
    mov edi, 7
    jmp sk_pick

h_8:
    mov edi, 8
    jmp sk_pick

h_9:
    mov edi, 9
    jmp sk_pick

h_10:
    mov edi, 10
    jmp sk_pick

h_11:
    mov edi, 11
    jmp sk_pick

h_12:
    mov edi, 12
    jmp sk_pick

h_13:
    mov edi, 13
    jmp sk_pick

h_14:
    mov edi, 14
    jmp sk_pick

h_15:
    mov edi, 15
    jmp sk_pick

h_16:
    mov edi, 16
    jmp sk_pick

h_17:
    mov edi, 17
    jmp sk_pick

h_18:
    mov edi, 18
    jmp sk_pick

h_19:
    mov edi, 19
    jmp sk_pick

h_20:
    mov edi, 20
    jmp sk_pick

h_21:
    mov edi, 21
    jmp sk_pick

h_22:
    mov edi, 22
    jmp sk_pick

h_23:
    mov edi, 23
    jmp sk_pick

.section .rodata
.p2align 3
handlers:
    .quad h_0, h_1, h_2, h_3, h_4, h_5, h_6, h_7, h_8, h_9, h_10, h_11, h_12, h_13, h_14, h_15, h_16, h_17, h_18, h_19, h_20, h_21, h_22, h_23
.Lskill_dot: .asciz "skill."
.Ldisabled: .asciz ".disabled"
.Ltrue: .asciz "true"
.Loff_line: .asciz ".disabled = true\n"
.Lhome: .asciz "HOME"
.Lsub: .asciz "/.claude/skills"
.Lskill_md: .asciz "/SKILL.md"
.Lnote: .asciz "(flint) These skills are turned off in this conversation; do not use them: "
.Lcomma: .asciz ", "
.Lnote_end: .asciz "."
.Lon: .asciz "\342\234\223 "
.Loff: .asciz "    "
.Lline: .asciz "-"
.Lh_title: .asciz "Skills"
.Lof: .asciz " of "
.Lon_sfx: .asciz " on"
.Ldesc_key: .asciz "description:"
.Lcard_note: .asciz "Skills that are off are named to the agent with each message; ACP has no way to unload them."
.Lseg: .asciz "This thread\tAll threads"
.Lh_thread: .asciz "SKILLS \302\267 THIS THREAD"
.Lh_all: .asciz "SKILLS \302\267 ALL THREADS"
.Lg_personal: .asciz "PERSONAL \302\267 ~/.claude/skills"
.Lg_project: .asciz "PROJECT \302\267 .claude/skills"
.Ls_onhere: .asciz "ON HERE"
.Ls_offhere: .asciz "OFF HERE"
.Lgo_all: .asciz "Defaults for all threads\342\200\246"
.Lgo_thread: .asciz "Back to this thread"
.Ls_all: .asciz "  \302\267  all threads"
.Ls_here: .asciz "  \302\267  on in this thread"
.Ls_hoff: .asciz "  \302\267  off in this thread"
.Ls_off: .asciz "  \302\267  off"
.Lsep: .asciz "  \302\267  "
.Lpersonal: .asciz "personal"
.Lproject: .asciz "project"
.Lnone: .asciz "No skills in ~/.claude/skills or .claude/skills"
.Lt_on: .asciz "Enable in this thread"
.Lt_off: .asciz "Disable in this thread"
.Lg_on: .asciz "Enable for all threads"
.Lg_off: .asciz "Disable for all threads"
.Lback: .asciz "All skills"
.Ld_on: .asciz " on"
.Ld_off: .asciz " off"
.Ld_don: .asciz " default=on"
.Ld_doff: .asciz " default=off"
.Ld_same: .asciz " here== "
.Ld_plus: .asciz " here=+ "
.Ld_minus: .asciz " here=- "
