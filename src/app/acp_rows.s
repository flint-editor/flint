# An ACP agent's session/update notifications as a conversation's rows. The one reader of the protocol's
# update shapes: the stream (agent_acp.s) and the transcript (acp_store.s) both come here, so a conversation
# read again looks as it did live. The rows are the generic ones (agents.s, agentrows.s).
#
#   acp_update(AS*, update jv, AL* or 0)   one update; AL: the live record when it comes from the stream
#     agent_message_chunk   reply text: a new reply row, or more text for the one that streams
#     agent_thought_chunk   thinking, the same way (a thinking row, live while it streams)
#     tool_call             a call's row: its kind as the name ("Read", "Edit", "Run", ...), its title, the
#                           first location as a link, a command as IN, text content as OUT, a diff as the
#                           row's diff (and a change of the session: acp_changes.s)
#     tool_call_update      the same parts, changed, by toolCallId; completed or failed finishes the row;
#                           a command's output as it runs from _meta terminal_output(_delta), terminal_exit
#     plan                  the agent's plan as a todo list ("Plan")
#     notice                (live only) "TITLE: DESCRIPTION" as an info row (an error's an error row)
#     current_mode_update, usage_update, session_info_update   the live record's mode and context
#                           numbers, the conversation's title
#     others (user_message_chunk: flint shows the prompts it sent itself; available_commands_update;
#     config_option_update) are not rows
#   acp_stream_end(AS*)                    nothing streams into a row any more (another kind of update, a
#                                          turn's end): a thinking row stops being live
#   acp_tool(AS*, toolCall jv, make) -> rax AT* or 0   a call's parts into its row (a permission request
#                                          names its call the same way); make 1: a row is made when none
#                                          of that id waits
.include "flint.inc"

.bss
.p2align 3
osb: .zero SB_SIZE              # a call's text content, joined
isb: .zero SB_SIZE              # a plan's id
tsb: .zero SB_SIZE              # a read's "N lines"

.text

# jstr(obj, key) -> rax ptr, rdx len of a string member (0, 0 otherwise)
jstr:
    push rbx
    call json_get
    mov rdi, rax
    call json_str
    pop rbx
    ret

# FN acp_stream_end(AS*)
FN acp_stream_end
    PROLOGUE
    mov rbx, rdi
    mov r12, [rbx + AS_acp]
    test r12, r12
    jz 9f
    mov r13, [r12 + ACS_row]
    mov qword ptr [r12 + ACS_row], -1
    mov eax, [r12 + ACS_rkind]
    mov dword ptr [r12 + ACS_rkind], ACR_NONE
    cmp eax, ACR_THOUGHT
    jne 9f
    test r13, r13
    js 9f
    cmp r13, [rbx + AS_msgs + VEC_len]
    jae 9f
    imul rax, r13, AM_SIZE
    add rax, [rbx + AS_msgs + VEC_ptr]
    test dword ptr [rax + AM_flags], AMF_LIVE
    jz 9f
    and dword ptr [rax + AM_flags], ~AMF_LIVE
    mov rdi, rbx
    mov rsi, r13
    call agents_msg_changed
9:  EPILOGUE

# chunk(AS*, update jv, kind ACR_*, live): a chunk's text into the row that streams for that kind, or a new one
chunk:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, [rbx + AS_acp]
    mov r13d, edx
    mov [rsp], rcx
    mov rdi, rsi
    lea rsi, [rip + .Lk_content]
    call json_get
    mov r14, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_type]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lv_text]
    call json_is
    test eax, eax
    jz 9f                       # an image, a resource: not shown
    mov rdi, r14
    lea rsi, [rip + .Lv_text]
    call jstr
    mov r14, rax
    mov r15, rdx
    cmp [r12 + ACS_rkind], r13d
    jne 2f
    mov rsi, [r12 + ACS_row]
    test rsi, rsi
    js 2f
    cmp rsi, [rbx + AS_msgs + VEC_len]
    jae 2f
    test r15, r15
    jz 9f
    mov rdi, rbx
    mov rdx, r14
    mov rcx, r15
    call agents_msg_append
    jmp 9f
2:  mov rdi, rbx
    call acp_stream_end
    mov esi, R_ASSIST
    cmp r13d, ACR_THOUGHT
    jne 3f
    mov esi, R_THINK
3:  mov rdi, rbx
    mov rdx, r14
    mov rcx, r15
    xor r8d, r8d
    call agents_msg_add
    test rax, rax
    js 9f
    mov [r12 + ACS_row], rax
    mov [r12 + ACS_rkind], r13d
    cmp r13d, ACR_THOUGHT
    jne 9f
    cmp qword ptr [rsp], 0      # read from the transcript it streams no more
    je 9f
    mov rdi, rbx
    mov rsi, rax
    mov edx, AMF_LIVE
    call agents_row_flag
9:  EPILOGUE

# FN acp_update(AS*, update jv, AL* or 0)
FN acp_update
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp qword ptr [rbx + AS_acp], 0
    je 9f
    mov rdi, r12
    lea rsi, [rip + .Lk_kind]
    call json_get
    mov r14, rax
    mov rdi, r14
    lea rsi, [rip + .Lv_msg]
    call json_is
    test eax, eax
    jz 1f
    mov rdi, rbx
    mov rsi, r12
    mov edx, ACR_REPLY
    mov rcx, r13
    call chunk
    jmp 9f
1:  mov rdi, r14
    lea rsi, [rip + .Lv_thought]
    call json_is
    test eax, eax
    jz 2f
    mov rdi, rbx
    mov rsi, r12
    mov edx, ACR_THOUGHT
    mov rcx, r13
    call chunk
    jmp 9f
2:  mov rdi, r14
    lea rsi, [rip + .Lv_tool]
    call json_is
    test eax, eax
    jnz 21f
    mov rdi, r14
    lea rsi, [rip + .Lv_tool_update]
    call json_is
    test eax, eax
    jz 3f
21: mov rdi, rbx
    call acp_stream_end
    mov rdi, rbx
    mov rsi, r12
    mov edx, 1
    call acp_tool
    jmp 9f
3:  mov rdi, r14
    lea rsi, [rip + .Lv_plan]
    call json_is
    test eax, eax
    jz 4f
    mov rdi, rbx
    call acp_stream_end
    mov rdi, rbx
    mov rsi, r12
    call plan
    jmp 9f
4:  mov rdi, r14
    lea rsi, [rip + .Lv_info]
    call json_is
    test eax, eax
    jz 5f
    mov rdi, r12
    lea rsi, [rip + .Lk_title]
    call jstr
    test rdx, rdx
    jz 9f
    mov r14, rax
    mov r15, rdx
    cmp r15, 80
    jbe 41f
    mov r15d, 80
41: mov rdi, [rbx + AS_title]
    call mem_free
    mov rdi, r14
    mov rsi, r15
    call mem_dup
    mov [rbx + AS_title], rax
    mov dword ptr [rip + g_dirty], 1
    test r13, r13
    jz 9f
    call acp_list_save
    jmp 9f
5:  test r13, r13               # the rest is the live record's
    jz 9f
    mov rdi, r14                # a notice (live only, not history): an info row, an error's an error row
    lea rsi, [rip + .Lv_notice]
    call json_is
    test eax, eax
    jz 51f
    mov rdi, rbx
    mov rsi, r12
    call notice
    jmp 9f
51: mov rdi, r14
    lea rsi, [rip + .Lv_mode]
    call json_is
    test eax, eax
    jz 6f
    mov rdi, r12
    lea rsi, [rip + .Lk_mode_id]
    call jstr
    mov rdi, r13
    mov rsi, rax
    call ev_mode
    jmp 9f
6:  mov rdi, r14
    lea rsi, [rip + .Lv_config]
    call json_is
    test eax, eax
    jz 61f
    mov rdi, r12
    lea rsi, [rip + .Lk_config_options]
    call json_get
    mov rdi, r13
    mov rsi, rax
    call acp_config_take
    jmp 9f
61: mov rdi, r14                # the commands the agent offers: the typed "/" menu lists them (agentcfg)
    lea rsi, [rip + .Lv_cmds]
    call json_is
    test eax, eax
    jz 611f
    mov rdi, r12
    call cmds_update
    jmp 9f
611: mov rdi, r14
    lea rsi, [rip + .Lv_usage]
    call json_is
    test eax, eax
    jz 9f
    mov rdi, r12
    lea rsi, [rip + .Lk_used]
    call json_get
    mov rdi, rax
    call json_int
    mov [r13 + AL_usage + AGU_used], rax
    mov rdi, r12
    lea rsi, [rip + .Lk_size]
    call json_get
    mov rdi, rax
    call json_int
    mov [r13 + AL_usage + AGU_window], rax
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# kind_label(kind jv) -> rax the row's name for a tool kind, or 0 when the update names none
kind_label:
    PROLOGUE
    mov r12, rdi
    xor eax, eax
    test r12, r12
    jz 9f
    lea rbx, [rip + kinds]
1:  mov rsi, [rbx]
    xor eax, eax
    test rsi, rsi
    jz 9f
    mov rdi, r12
    call json_is
    test eax, eax
    jnz 2f
    add rbx, 16
    jmp 1b
2:  mov rax, [rbx + 8]
9:  EPILOGUE

# cmds_update(update jv): available_commands_update: the agent's commands replace the ACP record's (agentcfg:
#   each "/name" with its description, sent as typed)
cmds_update:
    PROLOGUE 64
    lea rsi, [rip + .Lk_avail]
    call json_get
    test rax, rax
    jz 9f
    mov r14, rax
    mov edi, AG_ACP
    call agentcfg_get
    mov r13, rax
    mov rdi, rax
    call agentcfg_need
    mov rdi, r13
    mov esi, AGL_CMDS
    call agentcfg_lists_begin
    mov rdi, r14
    call json_len
    mov r12, rax
    xor ebx, ebx
1:  cmp rbx, r12
    jae 8f
    mov rdi, r14
    mov rsi, rbx
    call json_at
    inc rbx
    test rax, rax
    jz 1b
    mov [rsp + 56], rax
    mov rdi, rax
    lea rsi, [rip + .Lk_cname]
    call json_get
    mov rdi, rax
    call json_str
    mov [rsp + 40], rax
    mov [rsp + 48], rdx
    mov rdi, [rsp + 56]
    lea rsi, [rip + .Lk_cdesc]
    call json_get
    mov rdi, rax
    call json_str
    mov rcx, rax
    mov r8, rdx
    test rcx, rcx
    jnz 2f
    lea rcx, [rip + .Lc_none]
    xor r8d, r8d
2:  mov rdi, r13
    mov rsi, [rsp + 40]
    mov rdx, [rsp + 48]
    lea r9, [rip + .Lc_none]
    mov qword ptr [rsp], 0
    mov qword ptr [rsp + 8], 0
    mov qword ptr [rsp + 16], 0
    mov qword ptr [rsp + 24], ACT_SEND
    mov qword ptr [rsp + 32], ACMF_CLI
    call agentcfg_cmd
    jmp 1b
8:  mov rdi, r13
    call agentcfg_lists_end
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# title_trim(AS*, AT*, ptr, len) -> rax ptr, rdx len: a call's title as its row shows it after the verb: without
#   the verb said again ("Read /a/b.c" under Read), without backticks around it, and a path alone by its place
#   in the thread's folder, else by its file's name
title_trim:
    PROLOGUE 16
    mov r14, rdi
    mov r12, rdx
    mov r13, rcx
    mov rbx, [rsi + AT_name]
    test rbx, rbx
    jz 2f
    mov rdi, rbx
    call strlen
    mov r15, rax
    cmp r13, r15
    jbe 2f
    cmp byte ptr [r12 + r15], ' '
    jne 2f
    mov rdi, r12
    mov rsi, r15
    mov rdx, rbx
    mov rcx, r15
    call str_ifind
    test rax, rax
    jnz 2f
    lea r12, [r12 + r15 + 1]
    sub r13, r15
    dec r13
2:  cmp r13, 2                  # backticks
    jb 3f
    cmp byte ptr [r12], '`'
    jne 3f
    cmp byte ptr [r12 + r13 - 1], '`'
    jne 3f
    inc r12
    sub r13, 2
3:  test r13, r13               # a path alone
    jz 9f
    cmp byte ptr [r12], '/'
    jne 9f
    xor ecx, ecx
4:  cmp rcx, r13
    jae 5f
    cmp byte ptr [r12 + rcx], ' '
    je 9f
    inc rcx
    jmp 4b
5:  mov rbx, [r14 + AS_cwd]     # under the thread's folder: from there
    test rbx, rbx
    jz 7f
    mov rdi, rbx
    call strlen
    mov r15, rax
    test rax, rax
    jz 7f
    lea rcx, [rax + 1]
    cmp r13, rcx
    jbe 7f
    cmp byte ptr [r12 + r15], '/'
    jne 7f
    xor ecx, ecx
6:  cmp rcx, r15
    jae 61f
    mov al, [r12 + rcx]
    cmp al, [rbx + rcx]
    jne 7f
    inc rcx
    jmp 6b
61: lea r12, [r12 + r15 + 1]
    sub r13, r15
    dec r13
    jmp 9f
7:  mov rcx, r13                # else its name
8:  test rcx, rcx
    jz 9f
    cmp byte ptr [r12 + rcx - 1], '/'
    je 81f
    dec rcx
    jmp 8b
81: cmp rcx, r13
    jae 9f
    add r12, rcx
    sub r13, rcx
9:  mov rax, r12
    mov rdx, r13
    EPILOGUE

# out_trim() -> rax ptr, rdx len: osb without a fence line ("```") at its start and at its end
out_trim:
    mov rax, [rip + osb + SB_ptr]
    mov rdx, [rip + osb + SB_len]
    cmp rdx, 3
    jb 9f
    cmp byte ptr [rax], '`'
    jne 3f
    cmp word ptr [rax + 1], 0x6060
    jne 3f
1:  test rdx, rdx               # to the line's end
    jz 3f
    cmp byte ptr [rax], 10
    je 2f
    inc rax
    dec rdx
    jmp 1b
2:  inc rax
    dec rdx
3:  test rdx, rdx               # a newline at the end goes; then the fence
    jz 9f
    cmp byte ptr [rax + rdx - 1], 10
    jne 4f
    dec rdx
    jmp 3b
4:  cmp rdx, 3
    jb 9f
    cmp byte ptr [rax + rdx - 1], '`'
    jne 9f
    cmp word ptr [rax + rdx - 3], 0x6060
    jne 9f
    sub rdx, 3
5:  test rdx, rdx
    jz 9f
    cmp byte ptr [rax + rdx - 1], 10
    jne 9f
    dec rdx
    jmp 5b
9:  ret

# lines_text(ptr, len) -> rax ptr, rdx len: "N lines" ("1 line") for that text
lines_text:
    PROLOGUE
    mov r12, 1
    xor ecx, ecx
1:  cmp rcx, rsi
    jae 2f
    cmp byte ptr [rdi + rcx], 10
    jne 11f
    inc r12
11: inc rcx
    jmp 1b
2:  lea rdi, [rip + tsb]
    call sb_clear
    lea rdi, [rip + tsb]
    mov rsi, r12
    call sb_push_u64
    lea rsi, [rip + .Ln_lines]
    cmp r12, 1
    jne 3f
    lea rsi, [rip + .Ln_line]
3:  lea rdi, [rip + tsb]
    call sb_push_cstr
    mov rax, [rip + tsb + SB_ptr]
    mov rdx, [rip + tsb + SB_len]
    EPILOGUE

# FN acp_tool(AS*, call jv, make) -> rax AT* or 0: a tool_call, a tool_call_update or a permission request's
#   toolCall into its row. Locals: [rsp] the id, [rsp + 8] its length, [rsp + 16] 1 when the row is new,
#   [rsp + 24] the content array, [rsp + 32] its index, [rsp + 40] a diff was set
FN acp_tool
    PROLOGUE 48
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov rdi, r12
    lea rsi, [rip + .Lk_call_id]
    call jstr
    test rdx, rdx
    jz .Lt_none
    mov [rsp], rax
    mov [rsp + 8], rdx
    mov qword ptr [rsp + 16], 0
    mov rdi, rbx
    mov rsi, rax
    call agrow_find
    mov r14, rax
    test rax, rax
    jnz 1f
    test r13d, r13d
    jz .Lt_none
    mov rdi, rbx
    mov rsi, [rsp]
    mov rdx, [rsp + 8]
    xor ecx, ecx
    xor r8d, r8d
    call agrow_tool
    mov r14, rax
    test rax, rax
    jz .Lt_none
    mov qword ptr [rsp + 16], 1
    lea rdi, [rip + .Ln_tool]   # until its kind says more
    call strlen
    mov rdi, r14
    mov esi, ATX_NAME
    lea rdx, [rip + .Ln_tool]
    mov rcx, rax
    call agrow_set
1:  mov rdi, r12                # the kind: the row's name
    lea rsi, [rip + .Lk_tkind]
    call json_get
    mov rdi, rax
    call kind_label
    test rax, rax
    jz 2f
    mov r15, rax
    mov rdi, rax
    call strlen
    mov rdi, r14
    mov esi, ATX_NAME
    mov rdx, r15
    mov rcx, rax
    call agrow_set
2:  mov rdi, r12                # the title: the second text, and the row's summary
    lea rsi, [rip + .Lk_title]
    call jstr
    test rdx, rdx
    jz 3f
    mov r15, rax
    mov [rsp + 40], rdx
    mov rdi, rbx                # (the design: "Read agentext.s", not "Read Read /whole/path/agentext.s")
    mov rsi, r14
    mov rcx, rdx
    mov rdx, rax
    call title_trim
    mov rdi, r14
    mov esi, ATX_SECOND
    mov rcx, rdx
    mov rdx, rax
    call agrow_set
    cmp qword ptr [r14 + AT_up], 0
    jne 3f
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r15
    mov rcx, [rsp + 40]
    call agrow_summary
3:  mov qword ptr [rsp + 40], 0
    mov rdi, r12                # the first location: the link, and its line
    lea rsi, [rip + .Lk_locations]
    call json_get
    mov rdi, rax
    xor esi, esi
    call json_at
    test rax, rax
    jz 4f
    mov r15, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_path]
    call jstr
    test rdx, rdx
    jz 4f
    mov rdi, r14
    mov esi, ATX_LINK
    mov rcx, rdx
    mov rdx, rax
    call agrow_set
    mov rdi, r15
    lea rsi, [rip + .Lk_line]
    call json_get
    mov rdi, rax
    call json_int
    test rax, rax
    jle 4f
    mov rdi, r14
    mov esi, ATV_L0
    mov rdx, rax
    call agrow_num
4:  mov rdi, r12                # a command: IN, with Copy
    lea rsi, [rip + .Lk_raw_input]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_command]
    call jstr
    test rdx, rdx
    jz 5f
    mov rdi, r14
    mov esi, ATX_IN
    mov rcx, rdx
    mov rdx, rax
    call agrow_set
    mov rdi, r14
    mov esi, ATV_SET
    mov edx, ATF_SHELL
    call agrow_num
5:  mov rdi, r12                # the content: text joined as OUT, a diff as the row's
    lea rsi, [rip + .Lk_content]
    call json_get
    mov [rsp + 24], rax
    mov rdi, rax
    call json_type
    cmp eax, JT_ARR
    jne 7f
    lea rdi, [rip + osb]
    call sb_clear
    mov qword ptr [rsp + 32], 0
51: mov rdi, [rsp + 24]
    call json_len
    cmp [rsp + 32], rax
    jae 6f
    mov rdi, [rsp + 24]
    mov rsi, [rsp + 32]
    inc qword ptr [rsp + 32]
    call json_at
    mov r15, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_type]
    call json_get
    mov r13, rax
    mov rdi, rax
    lea rsi, [rip + .Lv_diff]
    call json_is
    test eax, eax
    jnz 55f
    mov rdi, r13
    lea rsi, [rip + .Lk_content]
    call json_is
    test eax, eax
    jz 51b
    mov rdi, r15
    lea rsi, [rip + .Lk_content]
    call json_get
    lea rsi, [rip + .Lv_text]
    mov rdi, rax
    call jstr
    test rdx, rdx
    jz 51b
    mov r13, rax
    mov r15, rdx
    cmp qword ptr [rip + osb + SB_len], 0
    je 52f
    lea rdi, [rip + osb]
    mov esi, 10
    call sb_push_byte
52: lea rdi, [rip + osb]
    mov rsi, r13
    mov rdx, r15
    call sb_push
    jmp 51b
55: mov rdi, r15                # {"type":"diff","path":P,"oldText":O or null,"newText":N}
    lea rsi, [rip + .Lk_old]
    call jstr
    mov rdi, r14
    mov esi, ATX_A
    mov rcx, rdx
    mov rdx, rax
    call agrow_set
    mov rdi, r15
    lea rsi, [rip + .Lk_new]
    call jstr
    mov rdi, r14
    mov esi, ATX_B
    mov rcx, rdx
    mov rdx, rax
    call agrow_set
    lea rdi, [rip + tsb]        # (an edit's row says "+N −M" at its right, its diff folded under it until
                                #   its chevron is clicked: every call starts folded, agentrows.s)
    call sb_clear
    mov rdi, r15
    lea rsi, [rip + tsb]
    call acp_diff_tail
    mov rdi, r14
    mov esi, ATX_TAIL
    mov rdx, [rip + tsb + SB_ptr]
    mov rcx, [rip + tsb + SB_len]
    call agrow_set
    mov rdi, r14
    mov esi, ATV_SET
    mov edx, ATF_DIFF
    call agrow_num
    mov rdi, r15                # the file it changes: the link when no location named one, and a change
    lea rsi, [rip + .Lk_path]   #   of the session
    call jstr
    test rdx, rdx
    jz 51b
    mov r13, rax
    mov [rsp + 40], rdx
    cmp qword ptr [r14 + AT_link], 0
    jne 56f
    mov rdi, r14
    mov esi, ATX_LINK
    mov rdx, r13
    mov rcx, [rsp + 40]
    call agrow_set
56: mov rdi, rbx
    mov rsi, r13
    mov rdx, [rsp + 40]
    mov rcx, r15
    call acp_change_diff
    jmp 51b
6:  cmp qword ptr [rip + osb + SB_len], 0
    je 7f
    call out_trim               # (its fence lines are not its text)
    mov [rsp + 32], rax
    mov [rsp + 24], rdx
    mov rdi, [r14 + AT_name]    # a file read: "N lines" at the row's right, as the design has it, not the
    test rdi, rdi               #   file's text under it
    jz 61f
    lea rsi, [rip + .Ln_read]
    call strcmp_eq
    test eax, eax
    jz 61f
    mov rdi, [rsp + 32]
    mov rsi, [rsp + 24]
    call lines_text
    mov rdi, r14
    mov esi, ATX_TAIL
    mov rcx, rdx
    mov rdx, rax
    call agrow_set
    jmp 7f
61: mov rdi, r14
    mov esi, ATX_OUT
    mov rdx, [rsp + 32]
    mov rcx, [rsp + 24]
    call agrow_set
7:  mov rdi, r14                # a command's output as it runs (the terminal _meta)
    mov rsi, r12
    call term_meta
    cmp qword ptr [rsp + 16], 0 # a new row is ready now; one that changed is measured again
    je 71f
    mov rdi, rbx
    mov rsi, r14
    call agrow_ready
    jmp 8f
71: mov rdi, rbx
    mov rsi, r14
    call agrow_touch
8:  mov rdi, r12                # completed or failed: its result is in
    lea rsi, [rip + .Lk_status]
    call json_get
    mov r15, rax
    mov rdi, rax
    lea rsi, [rip + .Lv_completed]
    call json_is
    mov r13d, ATS_OK
    test eax, eax
    jnz 81f
    mov rdi, r15
    lea rsi, [rip + .Lv_failed]
    call json_is
    mov r13d, ATS_FAILED
    test eax, eax
    jz 9f
81: mov rdi, r14
    mov esi, ATV_STATE
    mov edx, r13d
    call agrow_num
    mov rdi, rbx
    mov rsi, r14
    call agrow_done
9:  mov rax, r14
    EPILOGUE
.Lt_none:
    xor eax, eax
    EPILOGUE

# notice(AS*, update jv): {severity: info|warning|error, title, description?}: "TITLE: DESCRIPTION" as a row
notice:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, r12
    lea rsi, [rip + .Lk_title]
    call jstr
    test rdx, rdx
    jz 9f
    mov r13, rax
    mov r14, rdx
    lea rdi, [rip + tsb]
    call sb_clear
    lea rdi, [rip + tsb]
    mov rsi, r13
    mov rdx, r14
    call sb_push
    mov rdi, r12
    lea rsi, [rip + .Lk_desc]
    call jstr
    test rdx, rdx
    jz 1f
    push rax
    push rdx
    lea rdi, [rip + tsb]
    lea rsi, [rip + .Ln_colon]
    call sb_push_cstr
    pop rdx
    pop rsi
    lea rdi, [rip + tsb]
    call sb_push
1:  mov r15d, R_INFO
    mov rdi, r12
    lea rsi, [rip + .Lk_severity]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lv_error_sev]
    call json_is
    test eax, eax
    jz 2f
    mov r15d, R_ERROR
2:  mov rdi, rbx
    call acp_stream_end
    mov rdi, rbx
    mov esi, r15d
    mov rdx, [rip + tsb + SB_ptr]
    mov rcx, [rip + tsb + SB_len]
    xor r8d, r8d
    call agents_msg_add
9:  EPILOGUE

# term_meta(AT*, toolCall jv): a command's output while it runs, from the agent's own terminal: _meta
#   {terminal_output: {terminal_id, data}} is the whole output so far, terminal_output_delta {terminal_id,
#   data} more of it, terminal_exit {terminal_id, exit_code} its end (a code that is not 0 at the row's
#   right). The terminal is the call's own (its id is the call's), so the row is this one. Escape sequences
#   are left out
term_meta:
    PROLOGUE
    mov rbx, rdi
    mov rdi, rsi
    lea rsi, [rip + .Lk_meta]
    call json_get
    test rax, rax
    jz 9f
    mov r12, rax
    mov rdi, r12
    lea rsi, [rip + .Lk_tout]
    call json_get
    test rax, rax
    jz 2f
    mov rdi, rax
    lea rsi, [rip + .Lk_data]
    call jstr
    lea rdi, [rip + osb]        # the whole output so far
    push rax
    push rdx
    call sb_clear
    pop rdx
    pop rsi
    call ansi_push
    jmp 3f
2:  mov rdi, r12
    lea rsi, [rip + .Lk_tdelta]
    call json_get
    test rax, rax
    jz 4f
    mov rdi, rax
    lea rsi, [rip + .Lk_data]
    call jstr
    test rdx, rdx
    jz 4f
    push rax
    push rdx
    lea rdi, [rip + osb]        # what it had, and more
    call sb_clear
    lea rdi, [rip + osb]
    mov rsi, [rbx + AT_out + SB_ptr]
    mov rdx, [rbx + AT_out + SB_len]
    call sb_push
    pop rdx
    pop rsi
    call ansi_push
3:  mov rdi, rbx
    mov esi, ATX_OUT
    mov rdx, [rip + osb + SB_ptr]
    mov rcx, [rip + osb + SB_len]
    call agrow_set
4:  mov rdi, r12
    lea rsi, [rip + .Lk_texit]
    call json_get
    test rax, rax
    jz 9f
    mov rdi, rax
    lea rsi, [rip + .Lk_ecode]
    call json_get
    test rax, rax
    jz 9f
    mov rdi, rax
    call json_int
    test rax, rax
    jz 9f
    mov r13, rax
    lea rdi, [rip + tsb]        # "exit N" at its right
    call sb_clear
    lea rdi, [rip + tsb]
    lea rsi, [rip + .Ln_exit]
    call sb_push_cstr
    lea rdi, [rip + tsb]
    mov rsi, r13
    call sb_push_u64
    mov rdi, rbx
    mov esi, ATX_TAIL
    mov rdx, [rip + tsb + SB_ptr]
    mov rcx, [rip + tsb + SB_len]
    call agrow_set
9:  EPILOGUE

# ansi_push(ptr, len): onto osb without escape sequences (ESC [ ... final byte, ESC ] ... BEL or ESC \) and
#   carriage returns before a line feed
ansi_push:
    PROLOGUE
    mov rbx, rsi
    lea r12, [rsi + rdx]
1:  cmp rbx, r12
    jae 9f
    movzx esi, byte ptr [rbx]
    inc rbx
    cmp esi, 27
    je 3f
    cmp esi, 13
    jne 2f
    cmp rbx, r12
    jae 1b
    cmp byte ptr [rbx], 10
    je 1b
2:  lea rdi, [rip + osb]
    call sb_push_byte
    jmp 1b
3:  cmp rbx, r12
    jae 9f
    movzx eax, byte ptr [rbx]
    inc rbx
    cmp eax, '['
    je 4f
    cmp eax, ']'
    je 5f
    jmp 1b                      # ESC and one byte
4:  cmp rbx, r12                # CSI: up to a byte from @ to ~
    jae 9f
    movzx eax, byte ptr [rbx]
    inc rbx
    cmp eax, '@'
    jb 4b
    cmp eax, '~'
    ja 4b
    jmp 1b
5:  cmp rbx, r12                # OSC: up to BEL or ESC \
    jae 9f
    movzx eax, byte ptr [rbx]
    inc rbx
    cmp eax, 7
    je 1b
    cmp eax, 27
    jne 5b
    cmp rbx, r12
    jae 9f
    inc rbx
    jmp 1b
9:  EPILOGUE

# plan(AS*, update jv): {"entries":[{"content":C,"priority":P,"status":pending|in_progress|completed}]}: a todo
#   row of its own each time (the latest one is the list that stays shown: AS_todo)
plan:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, [rbx + AS_acp]
    mov rdi, rsi
    lea rsi, [rip + .Lk_entries]
    call json_get
    mov r13, rax
    mov rdi, rax
    call json_len
    test eax, eax
    jz 9f
    inc qword ptr [r12 + ACS_plans]
    lea rdi, [rip + isb]
    call sb_clear
    lea rdi, [rip + isb]
    lea rsi, [rip + .Lplan_id]
    call sb_push_cstr
    lea rdi, [rip + isb]
    mov rsi, [r12 + ACS_plans]
    call sb_push_u64
    mov rdi, rbx
    mov rsi, [rip + isb + SB_ptr]
    mov rdx, [rip + isb + SB_len]
    xor ecx, ecx
    xor r8d, r8d
    call agrow_tool
    test rax, rax
    jz 9f
    mov r14, rax
    lea rdi, [rip + .Ln_plan]
    call strlen
    mov rdi, r14
    mov esi, ATX_NAME
    lea rdx, [rip + .Ln_plan]
    mov rcx, rax
    call agrow_set
    xor r15d, r15d
    mov dword ptr [rsp + 12], 0 # those done
1:  mov rdi, r13
    call json_len
    cmp r15d, eax
    jae 5f
    mov rdi, r13
    mov esi, r15d
    inc r15d
    call json_at
    mov r12, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_status]
    call json_get
    mov [rsp], rax
    mov rdi, rax
    lea rsi, [rip + .Lv_completed]
    call json_is
    mov dword ptr [rsp + 8], TODO_DONE
    test eax, eax
    jz 11f
    inc dword ptr [rsp + 12]
    jmp 2f
11:
    mov rdi, [rsp]
    lea rsi, [rip + .Lv_in_progress]
    call json_is
    mov dword ptr [rsp + 8], TODO_ACTIVE
    test eax, eax
    jnz 2f
    mov dword ptr [rsp + 8], TODO_PENDING
2:  mov rdi, r12
    lea rsi, [rip + .Lk_content]
    call jstr
    test rdx, rdx
    jz 1b
    mov rdi, r14
    mov rsi, rax
    mov ecx, [rsp + 8]
    call agrow_item
    jmp 1b
5:  lea rdi, [rip + isb]        # its tail: "N of M" done
    call sb_clear
    lea rdi, [rip + isb]
    mov esi, [rsp + 12]
    call sb_push_u64
    lea rdi, [rip + isb]
    lea rsi, [rip + .Ln_of]
    call sb_push_cstr
    mov rdi, r13
    call json_len
    lea rdi, [rip + isb]
    mov esi, eax
    call sb_push_u64
    mov rdi, r14
    mov esi, ATX_TAIL
    mov rdx, [rip + isb + SB_ptr]
    mov rcx, [rip + isb + SB_len]
    call agrow_set
    mov rdi, r14
    mov esi, ATV_STATE
    mov edx, ATS_OK
    call agrow_num
    mov rdi, rbx
    mov rsi, r14
    call agrow_ready
    mov rdi, rbx
    mov rsi, r14
    call agrow_done
9:  EPILOGUE

.section .rodata
.p2align 3
kinds:                          # a tool kind and the name its row shows
    .quad .Lv_read, .Ln_read, .Lv_edit, .Ln_edit, .Lv_delete, .Ln_delete, .Lv_move, .Ln_move
    .quad .Lv_search, .Ln_search, .Lv_execute, .Ln_run, .Lv_think, .Ln_think, .Lv_fetch, .Ln_fetch
    .quad .Lv_switch, .Ln_switch, .Lv_other, .Ln_tool
    .quad 0, 0
.Lk_kind: .asciz "sessionUpdate"
.Lk_meta: .asciz "_meta"
.Lv_notice: .asciz "notice"
.Lk_desc: .asciz "description"
.Lk_severity: .asciz "severity"
.Lv_error_sev: .asciz "error"
.Ln_colon: .asciz ": "
.Lk_tout: .asciz "terminal_output"
.Lk_tdelta: .asciz "terminal_output_delta"
.Lk_texit: .asciz "terminal_exit"
.Lk_data: .asciz "data"
.Lk_ecode: .asciz "exit_code"
.Ln_exit: .asciz "exit "
.Lk_content: .asciz "content"
.Lk_type: .asciz "type"
.Lk_title: .asciz "title"
.Lk_call_id: .asciz "toolCallId"
.Lk_tkind: .asciz "kind"
.Lk_status: .asciz "status"
.Lk_locations: .asciz "locations"
.Lk_path: .asciz "path"
.Lk_line: .asciz "line"
.Lk_raw_input: .asciz "rawInput"
.Lk_command: .asciz "command"
.Lk_old: .asciz "oldText"
.Lk_new: .asciz "newText"
.Lk_entries: .asciz "entries"
.Lk_mode_id: .asciz "currentModeId"
.Lk_used: .asciz "used"
.Lk_size: .asciz "size"
.Lv_text: .asciz "text"
.Lv_diff: .asciz "diff"
.Lv_msg: .asciz "agent_message_chunk"
.Lv_thought: .asciz "agent_thought_chunk"
.Lv_tool: .asciz "tool_call"
.Lv_tool_update: .asciz "tool_call_update"
.Lv_plan: .asciz "plan"
.Lv_info: .asciz "session_info_update"
.Lv_mode: .asciz "current_mode_update"
.Lv_config: .asciz "config_option_update"
.Lk_config_options: .asciz "configOptions"
.Lv_usage: .asciz "usage_update"
.Lv_cmds: .asciz "available_commands_update"
.Lk_avail: .asciz "availableCommands"
.Lk_cname: .asciz "name"
.Lk_cdesc: .asciz "description"
.Lc_none: .asciz ""
.Lv_completed: .asciz "completed"
.Lv_failed: .asciz "failed"
.Lv_in_progress: .asciz "in_progress"
.Lv_read: .asciz "read"
.Lv_edit: .asciz "edit"
.Lv_delete: .asciz "delete"
.Lv_move: .asciz "move"
.Lv_search: .asciz "search"
.Lv_execute: .asciz "execute"
.Lv_think: .asciz "think"
.Lv_fetch: .asciz "fetch"
.Lv_switch: .asciz "switch_mode"
.Lv_other: .asciz "other"
.Ln_read: .asciz "Read"
.Ln_edit: .asciz "Edit"
.Ln_delete: .asciz "Delete"
.Ln_move: .asciz "Move"
.Ln_search: .asciz "Search"
.Ln_run: .asciz "Run"
.Ln_think: .asciz "Think"
.Ln_fetch: .asciz "Fetch"
.Ln_switch: .asciz "Switch mode"
.Ln_tool: .asciz "Tool"
.Ln_plan: .asciz "Plan"
.Ln_lines: .asciz " lines"
.Ln_line: .asciz " line"
.Ln_of: .asciz " of "
.Lplan_id: .asciz "acp-plan-"
