# A comment left in the editor for the agent (generic: nothing here knows which agent takes it).
#
# Agents: Comment for the Agent (Alt+C; the editor's menu) on the active file: the selection's lines, or the
# caret's line, are what the comment is about. A prompt asks for the comment ("Comment for the agent on
# NAME:12-14"); Enter makes it a part of the next message (MPK_COMMENT, agentatt.s): a chip over the message
# box, named by its file, line and first words, which its x takes away again. The panel is shown and the box
# has the keys, so the message can be written at once; more comments can be left first, on any files. Send
# takes them all: the driver writes each as a text the agent reads before the prompt (the file, the lines,
# the comment, the lines' text as it was when the comment was made), and the chips stay on the sent message's
# row.
#
# While a comment waits in the box its lines have a band in the editor (agcomment_line_back, the editor's
# line loop): by the line numbers taken when it was made.
#
#   cmd_agents_comment()                    the command
#   agcomment_done(ptr, len)                the prompt's Enter (palette.s)
#   agcomment_line_back(doc, line, y, h)    the band of a line a waiting comment is about
#   agcomment_text(sb, MP*)                 a comment part's text for the agent, appended
.include "flint.inc"

.equ QUOTE_MAX, 8192            # the lines' text kept at most
.equ NAME_MAX, 48               # the chip's words at most

.bss
.p2align 3
pc_path: .quad 0                # the comment being written: its file (owned cstr), 0 none
pc_quote: .quad 0               # its lines' text (owned)
pc_qlen: .quad 0
pc_l0: .quad 0                  # its first and last line, from 1
pc_l1: .quad 0
lsb: .zero SB_SIZE              # the prompt's label
dsb: .zero SB_SIZE              # the part's text
nsb: .zero SB_SIZE              # the chip's name
fsb: .zero SB_SIZE              # diff_comment: the file the diff shows at the caret
psb: .zero SB_SIZE              #   its path
lbuf: .zero 512                 #   a line of the diff
qbuf: .zero 512                 #   the caret's line

.text

# lines(sb): "line 12" or "lines 12-14" of the comment being written
lines:
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + .Lw_line]
    mov rax, [rip + pc_l0]
    cmp rax, [rip + pc_l1]
    je 1f
    lea rsi, [rip + .Lw_lines]
1:  mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + pc_l0]
    call sb_push_u64
    mov rax, [rip + pc_l0]
    cmp rax, [rip + pc_l1]
    je 9f
    mov rdi, rbx
    mov esi, '-'
    call sb_push_byte
    mov rdi, rbx
    mov rsi, [rip + pc_l1]
    call sb_push_u64
9:  EPILOGUE

# FN cmd_agents_comment(): the active file's selected lines (or the caret's) get a comment for the agent
FN cmd_agents_comment
    PROLOGUE 16
    mov rdi, [rip + g_doc]      # a diff an extension registered (diff-notes): the comment is its
    test rdi, rdi
    jz 01f
    cmp qword ptr [rdi + DOC_diff], 0
    je 01f
    call dnotes_comment
    test eax, eax
    jz 01f
    EPILOGUE
01: call agent_drv_default
    test eax, eax
    jz .Lc_noagent
    mov rbx, [rip + g_doc]
    test rbx, rbx
    jz .Lc_nofile
    cmp qword ptr [rbx + DOC_diff], 0
    je 0f
    mov rdi, rbx                # a diff (the Agent changes tab): the caret's line of the file it shows
    call diff_comment
    EPILOGUE
0:  cmp qword ptr [rbx + DOC_path], 0
    je .Lc_nofile
    mov rdi, [rip + pc_path]    # one that was not finished goes
    call mem_free
    mov rdi, [rip + pc_quote]
    call mem_free
    mov qword ptr [rip + pc_quote], 0
    mov rdi, [rbx + DOC_path]
    call strlen
    mov rdi, [rbx + DOC_path]
    mov rsi, rax
    call mem_dup
    mov [rip + pc_path], rax
    mov r12, [rbx + DOC_cur]    # the selection, in order
    mov r13, [rbx + DOC_anchor]
    cmp r12, r13
    jbe 1f
    xchg r12, r13
1:  mov rdi, rbx
    mov rsi, r12
    call doc_line_of
    mov r14, rax
    mov rdi, rbx
    mov rsi, r13
    call doc_line_of
    mov r15, rax
    cmp r15, r14                # a selection ending at a line's start does not take that line
    jbe 2f
    mov rdi, rbx
    mov rsi, r15
    call doc_line_start
    cmp rax, r13
    jne 2f
    dec r15
2:  lea rax, [r14 + 1]
    mov [rip + pc_l0], rax
    lea rax, [r15 + 1]
    mov [rip + pc_l1], rax
    mov rdi, rbx                # the lines' text
    mov rsi, r14
    call doc_line_start
    mov r12, rax
    mov rdi, rbx
    mov rsi, r15
    call doc_line_end
    sub rax, r12
    mov r13, rax
    cmp r13, QUOTE_MAX
    jbe 3f
    mov r13d, QUOTE_MAX
3:  lea rdi, [r13 + 1]
    call mem_alloc
    mov [rip + pc_quote], rax
    mov [rip + pc_qlen], r13
    mov byte ptr [rax + r13], 0
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    mov rcx, rax
    call doc_copy
    jmp ask_label

# FN agcomment_ask(path cstr, l0, l1, quote ptr, len): the prompt for a comment on those lines of that file (from
#   1), their text as given (the Agents view's diff, the Agent changes tab: lines of the agent's changes)
FN agcomment_ask
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    call agent_drv_default
    test eax, eax
    jz .Lc_noagent
    mov rdi, [rip + pc_path]
    call mem_free
    mov rdi, [rip + pc_quote]
    call mem_free
    mov qword ptr [rip + pc_quote], 0
    mov rdi, rbx
    call strlen
    lea rsi, [rax + 1]
    mov rdi, rbx
    call mem_dup
    mov [rip + pc_path], rax
    mov [rip + pc_l0], r12
    mov [rip + pc_l1], r13
    cmp r15, QUOTE_MAX
    jbe 1f
    mov r15d, QUOTE_MAX
1:  lea rdi, [r15 + 1]
    call mem_alloc
    mov [rip + pc_quote], rax
    mov [rip + pc_qlen], r15
    mov byte ptr [rax + r15], 0
    mov rdi, rax
    mov rsi, r14
    mov rdx, r15
    call memcpy
ask_label:
    lea rdi, [rip + lsb]        # "Comment for the agent on NAME, line 12"
    call sb_clear
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lp_label]
    call sb_push_cstr
    mov rdi, [rip + pc_path]
    call strlen
    mov rdi, [rip + pc_path]
    mov rsi, rax
    call path_basename
    lea rdi, [rip + lsb]
    mov rsi, rax
    call sb_push_cstr
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lcomma]
    call sb_push_cstr
    lea rdi, [rip + lsb]
    call lines
    lea rdi, [rip + lsb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + lsb + SB_ptr]
    mov esi, PROMPT_AGENT_COMMENT
    lea rdx, [rip + .Lempty]
    xor ecx, ecx
    call palette_ext_prompt_open
    EPILOGUE
.Lc_nofile:
    lea rdi, [rip + .Lt_nofile]
    call app_toast
    EPILOGUE
.Lc_noagent:
    lea rdi, [rip + .Lt_noagent]
    call app_toast
    EPILOGUE

# diff_comment(DOC*): the caret's line of a diff tab (the Agent changes tab): that line of the file now (DL_new;
#   a removed line: the line after it), the file the hunk header above names ("@@ -a,b +c,d @@ NAME"), its text
#   quoted. Locals: [rsp] the line, +8 its number in the file, +16 its text's length
diff_comment:
    PROLOGUE 32
    mov rbx, rdi
    mov r15, [rbx + DOC_diff]
    mov rsi, [rbx + DOC_cur]
    call doc_line_of
    mov [rsp], rax
    cmp rax, [r15 + DV_n]
    jae 8f
    mov rcx, rax                # its number: its own, else the next line's
1:  cmp rcx, [r15 + DV_n]
    jae 8f
    imul rdx, rcx, DL_SIZE
    add rdx, [r15 + DV_lines]
    mov eax, [rdx + DL_new]
    inc rcx
    test eax, eax
    jz 1b
    mov [rsp + 8], rax
    mov rdi, rbx                # its text
    mov rsi, [rsp]
    lea rdx, [rip + lbuf]
    call line_text
    mov [rsp + 16], rax
    lea rdi, [rip + qbuf]
    lea rsi, [rip + lbuf]
    lea rdx, [rax + 1]
    call memcpy
    mov r12, [rsp]              # the hunk header above it: the file's name
2:  mov rdi, rbx
    mov rsi, r12
    lea rdx, [rip + lbuf]
    call line_text
    lea rax, [rip + lbuf]
    cmp word ptr [rax], 0x4040  # "@@"
    jne 3f
    lea rsi, [rax + 2]          # past the second "@@ "
21: movzx ecx, byte ptr [rsi]
    test ecx, ecx
    jz 3f
    cmp word ptr [rsi], 0x4040
    je 22f
    inc rsi
    jmp 21b
22: add rsi, 2
    cmp byte ptr [rsi], ' '
    jne 23f
    inc rsi
23: cmp byte ptr [rsi], 0
    je 8f
    lea rdi, [rip + fsb]
    call sb_clear
    lea rdi, [rip + fsb]
    call sb_push_cstr
    jmp 4f
3:  test r12, r12
    jz 8f
    dec r12
    jmp 2b
4:  lea rdi, [rip + psb]        # the path: under the project unless it is absolute
    call sb_clear
    mov rax, [rip + fsb + SB_ptr]
    cmp byte ptr [rax], '/'
    je 41f
    mov rsi, [rip + g_project]
    test rsi, rsi
    jz 41f
    lea rdi, [rip + psb]
    call sb_push_cstr
    lea rdi, [rip + psb]
    mov esi, '/'
    call sb_push_byte
41: lea rdi, [rip + psb]
    mov rsi, [rip + fsb + SB_ptr]
    mov rdx, [rip + fsb + SB_len]
    call sb_push
    lea rdi, [rip + psb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + psb + SB_ptr]
    mov rsi, [rsp + 8]
    mov rdx, rsi
    lea rcx, [rip + qbuf]
    mov r8, [rsp + 16]
    call agcomment_ask
    EPILOGUE
8:  lea rdi, [rip + .Lt_nodiffline]
    call app_toast
    EPILOGUE

# line_text(DOC*, line, buf 512) -> rax its length (at most 511): the line's text, NUL-ended
line_text:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r14, rdx
    call doc_line_start
    mov r13, rax
    mov rdi, rbx
    mov rsi, r12
    call doc_line_end
    sub rax, r13
    cmp rax, 511
    jbe 1f
    mov eax, 511
1:  mov r15, rax
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r15
    mov rcx, r14
    call doc_copy
    mov byte ptr [r14 + r15], 0
    mov rax, r15
    EPILOGUE

# FN agcomment_done(ptr, len): the prompt's text is the comment: a part of the box's message
FN agcomment_done
    PROLOGUE 16
    mov r12, rdi
    mov r13, rsi
    cmp qword ptr [rip + pc_path], 0
    je 9f
1:  test r13, r13               # without the blanks around it
    jz 8f
    cmp byte ptr [r12], ' '
    ja 2f
    inc r12
    dec r13
    jmp 1b
2:  cmp byte ptr [r12 + r13 - 1], ' '
    ja 3f
    dec r13
    jmp 2b
3:  lea rdi, [rip + dsb]        # what the agent reads
    call sb_clear
    lea rdi, [rip + dsb]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rdi, [rip + nsb]        # the chip: NAME:12 and the comment's first words
    call sb_clear
    mov rdi, [rip + pc_path]
    call strlen
    mov rdi, [rip + pc_path]
    mov rsi, rax
    call path_basename
    lea rdi, [rip + nsb]
    mov rsi, rax
    call sb_push_cstr
    lea rdi, [rip + nsb]
    mov esi, ':'
    call sb_push_byte
    lea rdi, [rip + nsb]
    mov rsi, [rip + pc_l0]
    call sb_push_u64
    lea rdi, [rip + nsb]
    mov esi, ' '
    call sb_push_byte
    mov rdx, r13
    cmp rdx, NAME_MAX
    jbe 5f
    mov edx, NAME_MAX           # cut at a character
4:  movzx eax, byte ptr [r12 + rdx]
    and eax, 0xc0
    cmp eax, 0x80
    jne 5f
    dec rdx
    jnz 4b
5:  lea rdi, [rip + nsb]
    mov rsi, r12
    call sb_push
    cmp r13, NAME_MAX
    jbe 6f
    lea rdi, [rip + nsb]
    lea rsi, [rip + .Ldots]
    call sb_push_cstr
6:  lea rdi, [rip + nsb]
    xor esi, esi
    call sb_push_byte
    xor edi, edi                # the panel shown, a box there, the keys in it
    xor esi, esi
    call agctx_deliver
    call agatt_box_make
    test rax, rax
    jz 8f
    mov rbx, rax
    push qword ptr [rip + pc_l1]
    push qword ptr [rip + pc_l0]
    mov rdi, rax
    mov esi, MPK_COMMENT
    mov rdx, [rip + nsb + SB_ptr]
    mov rcx, [rip + pc_path]
    mov r8, [rip + dsb + SB_ptr]
    mov r9, [rip + dsb + SB_len]
    call agatt_add_text
    add rsp, 16
    test eax, eax
    jz 7f
    lea rdi, [rip + .Lt_full]
    call app_toast
    jmp 8f
7:  mov rdi, rbx                # the lines' text goes with the part
    call agatt_count
    lea rsi, [rax - 1]
    mov rdi, rbx
    call agatt_part
    mov rbx, rax
    mov rdi, [rbx + MP_quote]
    call mem_free
    mov rax, [rip + pc_quote]
    mov [rbx + MP_quote], rax
    mov qword ptr [rip + pc_quote], 0
8:  mov rdi, [rip + pc_path]
    call mem_free
    mov qword ptr [rip + pc_path], 0
    mov rdi, [rip + pc_quote]
    call mem_free
    mov qword ptr [rip + pc_quote], 0
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# FN agcomment_text(sb, MP*): a comment part as the agent reads it, appended:
#   "Comment on PATH, lines 12-14:\nCOMMENT\n\nThe lines it is about:\n```\nTEXT\n```\n"
FN agcomment_text
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rbx
    lea rsi, [rip + .Lx_on]
    call sb_push_cstr
    mov rsi, [r12 + MP_path]
    test rsi, rsi
    jz 1f
    mov rdi, rbx
    call sb_push_cstr
1:  mov rdi, rbx
    lea rsi, [rip + .Lcomma]
    call sb_push_cstr
    lea rsi, [rip + .Lw_line]
    mov eax, [r12 + MP_l0]
    cmp eax, [r12 + MP_l1]
    je 2f
    lea rsi, [rip + .Lw_lines]
2:  mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [r12 + MP_l0]
    call sb_push_u64
    mov eax, [r12 + MP_l0]
    cmp eax, [r12 + MP_l1]
    je 3f
    mov rdi, rbx
    mov esi, '-'
    call sb_push_byte
    mov rdi, rbx
    mov esi, [r12 + MP_l1]
    call sb_push_u64
3:  mov rdi, rbx
    lea rsi, [rip + .Lx_colon]
    call sb_push_cstr
    mov rsi, [r12 + MP_data]
    test rsi, rsi
    jz 4f
    mov rdi, rbx
    mov rdx, [r12 + MP_len]
    call sb_push
4:  mov r13, [r12 + MP_quote]
    test r13, r13
    jz 8f
    cmp byte ptr [r13], 0
    je 8f
    mov rdi, rbx
    lea rsi, [rip + .Lx_about]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, r13
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Lx_end]
    call sb_push_cstr
    EPILOGUE
8:  mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    EPILOGUE

# FN agcomment_line_back(doc, line, y, h): a band on a line a comment waiting in the box is about
FN agcomment_line_back
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov [rsp], edx
    mov [rsp + 4], ecx
    call agatt_box
    test rax, rax
    jz 9f
    mov r13, rax
    cmp qword ptr [rbx + DOC_path], 0
    je 9f
    inc r12                     # from 1, as the parts keep them
    xor r14d, r14d
1:  cmp r14, [r13 + AP_parts + VEC_len]
    jae 9f
    imul r15, r14, MP_SIZE
    add r15, [r13 + AP_parts + VEC_ptr]
    inc r14
    cmp dword ptr [r15 + MP_kind], MPK_COMMENT
    jne 1b
    mov eax, [r15 + MP_l0]
    cmp r12, rax
    jb 1b
    mov eax, [r15 + MP_l1]
    cmp r12, rax
    ja 1b
    mov rdi, [r15 + MP_path]
    test rdi, rdi
    jz 1b
    mov rsi, [rbx + DOC_path]
    call strcmp_eq
    test eax, eax
    jz 1b
    COLOR edi, T_ACCENT
    mov esi, 0x30
    call color_alpha
    mov r8d, eax
    mov edi, [rip + g_ed_tx]
    sub edi, [rip + g_mt + 4*MI_4]
    mov edx, [rip + g_ed_x]
    add edx, [rip + g_ed_w]
    sub edx, edi
    mov esi, [rsp]
    mov ecx, [rsp + 4]
    call gfx_fill
9:  EPILOGUE

.section .rodata
.Lempty: .asciz ""
.Lw_line: .asciz "line "
.Lw_lines: .asciz "lines "
.Lcomma: .asciz ", "
.Ldots: .asciz "..."
.Lp_label: .asciz "Comment for the agent on "
.Lx_on: .asciz "Comment on "
.Lx_colon: .asciz ":\n"
.Lx_about: .asciz "\n\nThe lines it is about:\n```\n"
.Lx_end: .asciz "\n```\n"
.Lt_nodiffline: .asciz "Put the caret on a line of a file's changes to comment on it."
.Lt_nofile: .asciz "Open a file to comment on its lines."
.Lt_noagent: .asciz "No agent is set up to take comments."
.Lt_full: .asciz "The message has no room for another comment."
