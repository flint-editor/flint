# What an ACP session's agent changed (ACS_changes: an ACH a file), and the tab that shows it all.
#
# A file joins the first time the agent touches it: a tool call that carries a diff of it (acp_change_diff,
# from acp_rows.s) or a write through flint (acp_change_file, fs/write_text_file). What is kept is the file's
# text before: as it is on disk then (the call comes before the edit: it waits for permission, or is pending),
# or, when the edit is on disk already (the diff's new text is there and its old text is not), that text with
# the diff undone. A file that is not there is one the agent makes (ACHF_NEW). Later changes of the same file
# keep the first text: the tab shows the session's whole effect on it, the user's own edits since included.
#
# The tab (acp_changes_show, the header's "Changes" button, Agents: Show Agent Changes) is one read-only
# diff tab (wsdiff.s) with every file's unified diff from its text before to its text now, read when it is
# asked for. Kept in memory: a conversation opened again from its transcript starts with none.
#
#   acp_change_diff(AS*, path ptr, len, diff jv)     a tool call's {type: "diff", path, oldText, newText}
#   acp_change_file(AS*, path cstr)                  before a write through flint
#   acp_changes_count(AS*) -> rax                    files (0 for another kind of session)
#   acp_changes_show(AS*) -> eax 1 shown             the tab; a toast when nothing changed
#   acp_changes_free(ACS*)
#   acp_changes_turn_start(AS*), acp_changes_turn_end(AS*)   what its agent's commands changed, from git (below)
#   acp_changes_dump(sb, AS*)                        print-acp-changes: "PATH new|changed OLDBYTES +A -D" a line
#   acp_changes_tally(AS*)                           at a turn's end: each file's lines added and removed from
#                                                    its text before to the file now (ACH_add, ACH_del)
#   acp_change_at(AS*, i) -> rax ACH* or 0, rdx its path as shown (relative to the project when inside)
#   acp_change_counts(ACH*) -> eax lines added, edx removed: counted at a turn's end, else its latest diff's
#   acp_change_open(AS*, i or -1)                    the Git Changes tab with that file selected (-1: the first);
#                                                    without git, or for a file outside the repository, the
#                                                    Agent changes tab
.include "flint.inc"

.equ FILE_MAX, 8 << 20          # a text before above this is not kept (the file is no part of the tab)

.bss
.p2align 3
dsb: .zero SB_SIZE              # the tab's unified diff
psb: .zero SB_SIZE              # a path as a cstr
hsb: .zero SB_SIZE              # headers: the lines a file's diff starts at
nsb: .zero SB_SIZE              #   the name of the file before
ag_doc: .quad 0                 # the Agent changes tab's document, or 0
ag_as: .quad 0                  # the conversation it shows
ag_act: .long 0                 # AA_*: a toolbar click to do after the frame
.p2align 3
ud_recs: .zero VEC_SIZE         # UD: what Undo reject puts back (the last reject's files)
ag_idx: .quad 0                 # one file view: the change shown
ag_one: .long 0                 # 1: one file view, 0: every file

.text

# find(hay, hlen, needle, nlen) -> rax where the needle first is, or 0 (an empty needle: 0)
find:
    PROLOGUE
    mov rbx, rdi
    mov r13, rdx
    mov r14, rcx
    test r14, r14
    jz 8f
    cmp r14, rsi
    ja 8f
    lea r15, [rbx + rsi]
    sub r15, r14                # the last place it can start
1:  cmp rbx, r15
    ja 8f
    movzx eax, byte ptr [rbx]
    cmp al, [r13]
    jne 2f
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r14
    call memeq
    test eax, eax
    jnz 7f
2:  inc rbx
    jmp 1b
7:  mov rax, rbx
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# known(ACS*, path cstr) -> rax its ACH or 0
known:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    xor r13d, r13d
1:  cmp r13, [rbx + ACS_changes + VEC_len]
    jae 8f
    imul r14, r13, ACH_SIZE
    add r14, [rbx + ACS_changes + VEC_ptr]
    inc r13
    mov rdi, [r14 + ACH_path]
    mov rsi, r12
    call strcmp_eq
    test eax, eax
    jz 1b
    mov rax, r14
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# add(ACS*, path cstr, old or 0, oldlen, flags): a file joins; the text is the record's now
add:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov [rsp], r8
    lea rdi, [rbx + ACS_changes]
    mov esi, ACH_SIZE
    call vec_push
    mov r15, rax
    mov rdi, r12
    call strlen
    mov rdi, r12
    mov rsi, rax
    call mem_dup
    mov [r15 + ACH_path], rax
    mov [r15 + ACH_old], r13
    mov [r15 + ACH_oldlen], r14
    mov rax, [rsp]
    mov [r15 + ACH_flags], eax
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# acs_of(AS*) -> rax its ACS or 0
acs_of:
    xor eax, eax
    test rdi, rdi
    jz 9f
    cmp dword ptr [rdi + AS_kind], AG_ACP
    jne 9f
    mov rax, [rdi + AS_acp]
9:  ret

# FN acp_change_file(AS*, path cstr): the file as it is on disk now is its text before, unless it is known
FN acp_change_file
    PROLOGUE
    mov r12, rsi
    call acs_of
    test rax, rax
    jz 9f
    mov rbx, rax
    mov rdi, rbx
    mov rsi, r12
    call known
    test rax, rax
    jnz 9f
    mov rdi, r12
    call file_read_all
    test rax, rax
    jnz 1f
    mov rdi, rbx                # not there: the agent makes it
    mov rsi, r12
    xor edx, edx
    xor ecx, ecx
    mov r8d, ACHF_NEW
    call add
    EPILOGUE
1:  cmp rdx, FILE_MAX
    ja 8f
    mov rdi, rbx
    mov rsi, r12
    mov rcx, rdx
    mov rdx, rax
    xor r8d, r8d
    call add
    EPILOGUE
8:  mov rdi, rax
    call mem_free
9:  EPILOGUE

# FN acp_diff_tail(diff jv, sb): "+N" and, when it removes lines, " -M" onto sb: what a call's row says at its
#   right of the diff it made
FN acp_diff_tail
    PROLOGUE
    mov rbx, rsi
    call count_diff
    mov r12d, eax
    mov r13d, edx
    mov rdi, rbx
    mov esi, '+'
    call sb_push_byte
    mov rdi, rbx
    mov esi, r12d
    call sb_push_u64
    test r13d, r13d
    jz 9f
    mov rdi, rbx
    lea rsi, [rip + .Ltail_minus]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, r13d
    call sb_push_u64
9:  EPILOGUE

# count_diff(diff jv) -> eax lines it adds, edx lines it removes: its old and new texts without the lines they
#   begin and end with in common, each a line per line feed (and one for a last line without one). A new
#   file's lines are all added
count_diff:
    PROLOGUE 32
    mov r15, rdi
    mov rdi, r15
    lea rsi, [rip + .Lk_old]
    call json_get
    mov rdi, rax
    call json_str
    mov [rsp], rax              # old (0, 0 when none)
    mov [rsp + 8], rdx
    mov rdi, r15
    lea rsi, [rip + .Lk_new]
    call json_get
    mov rdi, rax
    call json_str
    mov r12, rax                # new
    mov r13, rdx
    mov r14, [rsp]
    mov r15, [rsp + 8]
    test r14, r14
    jnz 0f
    xor r15d, r15d
0:  test r12, r12
    jnz 1f
    xor r13d, r13d
1:  xor ecx, ecx                # the common beginning, to its last line feed
    xor r8d, r8d                # (the bytes after that line feed)
2:  cmp rcx, r15
    jae 3f
    cmp rcx, r13
    jae 3f
    mov al, [r14 + rcx]
    cmp al, [r12 + rcx]
    jne 3f
    inc rcx
    cmp al, 10
    jne 2b
    mov r8, rcx
    jmp 2b
3:  add r14, r8
    sub r15, r8
    add r12, r8
    sub r13, r8
    xor ecx, ecx                # the common end, from its first line start
    xor r9d, r9d
4:  cmp rcx, r15
    jae 5f
    cmp rcx, r13
    jae 5f
    lea rax, [r14 + r15 - 1]
    sub rax, rcx
    mov dl, [rax]
    lea rax, [r12 + r13 - 1]
    sub rax, rcx
    cmp dl, [rax]
    jne 5f
    inc rcx
    cmp dl, 10
    jne 4b
    mov r9, rcx
    jmp 4b
5:  sub r15, r9
    sub r13, r9
    mov rdi, r12
    mov rsi, r13
    call nlines
    mov ebx, eax
    mov rdi, r14
    mov rsi, r15
    call nlines
    mov edx, eax
    mov eax, ebx
    EPILOGUE

# FN acp_diff_snippet(tool call jv, sb): its first diff, as a permission card shows it: the lines it removes
#   ("- ") then the lines it adds ("+ "), the lines both texts begin and end with left out, 4 of each at most
#   ("…" for the rest); nothing when the call carries no diff
FN acp_diff_snippet
    PROLOGUE 48
    mov [rsp + 40], rsi
    mov rdi, rdi
    lea rsi, [rip + .Lk_content]
    call json_get
    mov rbx, rax
    xor r15d, r15d
1:  mov rdi, rbx                # the first {type: diff}
    call json_len
    cmp r15d, eax
    jae 9f
    mov rdi, rbx
    mov esi, r15d
    inc r15d
    call json_at
    mov [rsp + 32], rax
    mov rdi, rax
    lea rsi, [rip + .Lk_type]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lv_diff]
    call json_is
    test eax, eax
    jz 1b
    mov rdi, [rsp + 32]
    lea rsi, [rip + .Lk_old]
    call json_get
    mov rdi, rax
    call json_str
    mov r14, rax
    mov r15, rdx
    test r14, r14
    jnz 2f
    xor r15d, r15d
2:  mov rdi, [rsp + 32]
    lea rsi, [rip + .Lk_new]
    call json_get
    mov rdi, rax
    call json_str
    mov r12, rax
    mov r13, rdx
    test r12, r12
    jnz 3f
    xor r13d, r13d
3:  xor ecx, ecx                # the common beginning, to its last line feed
    xor r8d, r8d
4:  cmp rcx, r15
    jae 5f
    cmp rcx, r13
    jae 5f
    mov al, [r14 + rcx]
    cmp al, [r12 + rcx]
    jne 5f
    inc rcx
    cmp al, 10
    jne 4b
    mov r8, rcx
    jmp 4b
5:  add r14, r8
    sub r15, r8
    add r12, r8
    sub r13, r8
    xor ecx, ecx                # the common end, from its first line start
    xor r9d, r9d
6:  cmp rcx, r15
    jae 7f
    cmp rcx, r13
    jae 7f
    lea rax, [r14 + r15 - 1]
    sub rax, rcx
    mov dl, [rax]
    lea rax, [r12 + r13 - 1]
    sub rax, rcx
    cmp dl, [rax]
    jne 7f
    inc rcx
    cmp dl, 10
    jne 6b
    mov r9, rcx
    jmp 6b
7:  sub r15, r9
    sub r13, r9
    mov rdi, r14                # removed, then added
    mov rsi, r15
    lea rdx, [rip + .Lsn_minus]
    mov rcx, [rsp + 40]
    call snip_lines
    mov rdi, r12
    mov rsi, r13
    lea rdx, [rip + .Lsn_plus]
    mov rcx, [rsp + 40]
    call snip_lines
9:  EPILOGUE

# snip_lines(ptr, len, prefix cstr, sb): its lines onto sb, each after prefix and ending with a line feed; 4 at
#   most, then prefix and "…"
snip_lines:
    PROLOGUE 16
    mov r12, rdi
    lea r13, [rdi + rsi]
    mov r14, rdx
    mov r15, rcx
    xor ebx, ebx
1:  cmp r12, r13
    jae 9f
    cmp ebx, 4
    jb 2f
    mov rdi, r15
    mov rsi, r14
    call sb_push_cstr
    mov rdi, r15
    lea rsi, [rip + .Lsn_more]
    call sb_push_cstr
    jmp 9f
2:  mov rcx, r12                # to the line's end
3:  cmp rcx, r13
    jae 4f
    cmp byte ptr [rcx], 10
    je 4f
    inc rcx
    jmp 3b
4:  mov [rsp], rcx
    mov rdi, r15
    mov rsi, r14
    call sb_push_cstr
    mov rdx, [rsp]
    sub rdx, r12
    mov rdi, r15
    mov rsi, r12
    call sb_push
    mov rdi, r15
    mov esi, 10
    call sb_push_byte
    mov r12, [rsp]
    inc r12
    inc ebx
    jmp 1b
9:  EPILOGUE

# nlines(ptr, len) -> eax its lines: one per line feed, one more for a last line without one (0 for none)
nlines:
    xor eax, eax
    xor ecx, ecx
    test rsi, rsi
    jz 9f
1:  cmp rcx, rsi
    jae 2f
    cmp byte ptr [rdi + rcx], 10
    jne 11f
    inc eax
11: inc rcx
    jmp 1b
2:  cmp byte ptr [rdi + rsi - 1], 10
    je 9f
    inc eax
9:  ret

# FN acp_lines(AS*) -> eax lines added, edx removed by its agent's diffs this run (0, 0 for another kind)
FN acp_lines
    xor eax, eax
    xor edx, edx
    test rdi, rdi
    jz 9f
    cmp dword ptr [rdi + AS_kind], AG_ACP
    jne 9f
    mov rcx, [rdi + AS_acp]
    test rcx, rcx
    jz 9f
    xor r8d, r8d
1:  cmp r8, [rcx + ACS_changes + VEC_len]
    jae 9f
    imul r9, r8, ACH_SIZE
    add r9, [rcx + ACS_changes + VEC_ptr]
    test dword ptr [r9 + ACH_flags], ACHF_TALLY
    jz 2f
    add eax, [r9 + ACH_add]
    add edx, [r9 + ACH_del]
    inc r8
    jmp 1b
2:  add eax, [r9 + ACH_ladd]
    add edx, [r9 + ACH_ldel]
    inc r8
    jmp 1b
9:  ret

# FN acp_change_diff(AS*, path ptr, len, diff jv): change_diff, then the diff's lines on its file's record (a
#   diff sent again, as a call's update repeats it, replaces its count instead of adding to it)
FN acp_change_diff
    PROLOGUE 16
    mov [rsp], rdi
    mov [rsp + 8], rcx
    push rdx                    # (psb holds this call's path only once change_diff takes it)
    push rsi
    lea rdi, [rip + psb]
    call sb_clear
    pop rsi
    pop rdx
    mov rdi, [rsp]
    mov rcx, [rsp + 8]
    call change_diff
    mov rdi, [rsp]
    call acs_of
    test rax, rax
    jz 9f
    mov rbx, rax
    cmp qword ptr [rip + psb + SB_len], 0
    je 9f
    mov rdi, rbx
    mov rsi, [rip + psb + SB_ptr]
    call known
    test rax, rax
    jz 9f
    mov r12, rax
    mov rdi, [rsp + 8]
    call count_diff
    mov [r12 + ACH_ladd], eax
    mov [r12 + ACH_ldel], edx
9:  EPILOGUE

# change_diff(AS*, path ptr, len, diff jv): a tool call's diff of a file (an absolute path). Locals:
#   [rsp] the disk's text, [rsp + 8] its length, [rsp + 16] oldText, [rsp + 24] its length, [rsp + 32] newText,
#   [rsp + 40] its length, [rsp + 48] 1 when oldText is a string
change_diff:
    PROLOGUE 64
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    call acs_of
    test rax, rax
    jz 9f
    mov rbx, rax
    test r13, r13
    jz 9f
    cmp byte ptr [r12], '/'
    jne 9f
    lea rdi, [rip + psb]
    call sb_clear
    lea rdi, [rip + psb]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rdi, [rip + psb]
    xor esi, esi
    call sb_push_byte
    mov r12, [rip + psb + SB_ptr]
    mov rdi, rbx
    mov rsi, r12
    call known
    test rax, rax
    jnz 9f
    mov rdi, r14
    lea rsi, [rip + .Lk_old]
    call json_get
    mov r15, rax
    mov rdi, rax
    call json_type
    xor ecx, ecx
    cmp eax, JT_STR
    sete cl
    mov [rsp + 48], rcx
    mov rdi, r15
    call json_str
    mov [rsp + 16], rax
    mov [rsp + 24], rdx
    mov rdi, r14
    lea rsi, [rip + .Lk_new]
    call json_get
    mov rdi, rax
    call json_str
    mov [rsp + 32], rax
    mov [rsp + 40], rdx
    mov rdi, r12
    call file_read_all
    test rax, rax
    jz .Ld_new                  # not there yet: the agent makes it
    mov [rsp], rax
    mov [rsp + 8], rdx
    cmp rdx, FILE_MAX
    ja .Ld_drop
    cmp qword ptr [rsp + 48], 0
    jne 2f
    mov rax, [rsp + 8]          # no text before: the file is the diff's new text when the agent made it
    cmp rax, [rsp + 40]
    jne .Ld_disk
    mov rdi, [rsp]
    mov rsi, [rsp + 32]
    mov rdx, rax
    call memeq
    test eax, eax
    jz .Ld_disk
    mov rdi, [rsp]
    call mem_free
.Ld_new:
    mov rdi, rbx
    mov rsi, r12
    xor edx, edx
    xor ecx, ecx
    mov r8d, ACHF_NEW
    call add
    EPILOGUE
2:  mov rdi, [rsp]              # the old text is there: the edit is still to come
    mov rsi, [rsp + 8]
    mov rdx, [rsp + 16]
    mov rcx, [rsp + 24]
    call find
    test rax, rax
    jnz .Ld_disk
    cmp qword ptr [rsp + 24], 0
    je .Ld_disk
    mov rdi, [rsp]              # the new text is: the edit is on disk, undone here
    mov rsi, [rsp + 8]
    mov rdx, [rsp + 32]
    mov rcx, [rsp + 40]
    call find
    test rax, rax
    jz .Ld_disk
    mov r14, rax
    lea rdi, [rip + dsb]
    call sb_clear
    lea rdi, [rip + dsb]
    mov rsi, [rsp]
    mov rdx, r14
    sub rdx, rsi
    call sb_push
    lea rdi, [rip + dsb]
    mov rsi, [rsp + 16]
    mov rdx, [rsp + 24]
    call sb_push
    mov rsi, r14
    add rsi, [rsp + 40]
    mov rdx, [rsp]
    add rdx, [rsp + 8]
    sub rdx, rsi
    lea rdi, [rip + dsb]
    call sb_push
    mov rdi, [rsp]
    call mem_free
    mov rdi, [rip + dsb + SB_ptr]
    mov rsi, [rip + dsb + SB_len]
    call mem_dup
    mov rdi, rbx
    mov rsi, r12
    mov rdx, rax
    mov rcx, [rip + dsb + SB_len]
    xor r8d, r8d
    call add
    EPILOGUE
.Ld_disk:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, [rsp]
    mov rcx, [rsp + 8]
    xor r8d, r8d
    call add
    EPILOGUE
.Ld_drop:
    mov rdi, [rsp]
    call mem_free
9:  EPILOGUE

# FN acp_changes_count(AS*) -> rax
FN acp_changes_count
    call acs_of
    test rax, rax
    jz 9f
    mov rax, [rax + ACS_changes + VEC_len]
9:  ret

# FN acp_changes_free(ACS*)
FN acp_changes_free
    PROLOGUE
    mov rbx, rdi
    call acp_turns_free
    mov rax, [rip + ag_as]      # the Agent changes tab's conversation goes: its toolbar does nothing
    test rax, rax
    jz 0f
    cmp [rax + AS_acp], rbx
    jne 0f
    mov qword ptr [rip + ag_as], 0
    call ud_clear
0:  mov rdi, rbx
    call git_free
    xor r12d, r12d
1:  cmp r12, [rbx + ACS_changes + VEC_len]
    jae 2f
    imul r13, r12, ACH_SIZE
    add r13, [rbx + ACS_changes + VEC_ptr]
    inc r12
    mov rdi, [r13 + ACH_path]
    call mem_free
    mov rdi, [r13 + ACH_old]
    call mem_free
    jmp 1b
2:  mov rdi, [rbx + ACS_changes + VEC_ptr]
    call mem_free
    mov qword ptr [rbx + ACS_changes + VEC_ptr], 0
    mov qword ptr [rbx + ACS_changes + VEC_len], 0
    mov qword ptr [rbx + ACS_changes + VEC_cap], 0
    EPILOGUE

# name(path cstr) -> rax the path as the diff names it: relative to the project when it is inside
name:
    PROLOGUE
    mov rbx, rdi
    mov r12, [rip + g_project]
    test r12, r12
    jz 8f
    mov rdi, r12
    call strlen
    mov r13, rax
    mov rdi, rbx
    call strlen
    cmp rax, r13
    jbe 8f
    mov rdi, rbx
    mov rsi, rax
    mov rdx, r12
    mov rcx, r13
    call str_starts
    test eax, eax
    jz 8f
    cmp byte ptr [rbx + r13], '/'
    jne 8f
    lea rax, [rbx + r13 + 1]
    EPILOGUE
8:  mov rax, rbx
    EPILOGUE

# build(ACS*): dsb is every file's unified diff from its text before to the file now
build:
    mov rsi, -1
# build_one(ACS*, i or -1): dsb is change i's diff alone (-1: every change's)
build_one:
    PROLOGUE 16
    mov rbx, rdi
    mov r15, rsi
    lea rdi, [rip + dsb]
    call sb_clear
    xor r12d, r12d
    test r15, r15
    js 1f
    mov r12, r15
1:  cmp r12, [rbx + ACS_changes + VEC_len]
    jae 9f
    test r15, r15
    js 10f
    cmp r12, r15
    ja 9f
10:
    imul r13, r12, ACH_SIZE
    add r13, [rbx + ACS_changes + VEC_ptr]
    inc r12
    mov [rsp + 8], r15
    mov rdi, [r13 + ACH_path]
    call file_read_all
    mov r14, rax                # 0: deleted, or never made: an empty text
    mov r15, rdx
    test rax, rax
    jnz 2f
    xor r15d, r15d
    lea r14, [rip + .Lempty]
2:  mov [rsp], rax
    mov rdi, [r13 + ACH_path]
    call name
    mov rsi, rax
    mov rdx, [r13 + ACH_old]
    mov rcx, [r13 + ACH_oldlen]
    test rdx, rdx
    jnz 3f
    lea rdx, [rip + .Lempty]
    xor ecx, ecx
3:  lea rdi, [rip + dsb]
    mov r8, r14
    mov r9, r15
    call diff_unified
    mov rdi, [rsp]
    call mem_free
    mov r15, [rsp + 8]
    jmp 1b
9:  EPILOGUE

# tab_build(ACS*): dsb is what the tab shows: every change, or in one file view the one shown (its index
#   kept inside the list)
tab_build:
    PROLOGUE
    mov rbx, rdi
    mov rsi, -1
    cmp dword ptr [rip + ag_one], 0
    je 1f
    mov rax, [rbx + ACS_changes + VEC_len]
    test rax, rax
    jz 1f
    mov rsi, [rip + ag_idx]
    cmp rsi, rax
    jb 1f
    lea rsi, [rax - 1]
    mov [rip + ag_idx], rsi
1:  mov rdi, rbx
    call build_one
    EPILOGUE

# FN acp_changes_show(AS*) -> eax 1 shown: the tab with everything its agent changed (the one Agent changes
#   tab, made again or refreshed and shown)
FN acp_changes_show
    PROLOGUE
    mov rbx, rdi
    call acs_of
    test rax, rax
    jz 8f
    cmp rbx, [rip + ag_as]      # another conversation's: from its first file
    je 0f
    mov qword ptr [rip + ag_idx], 0
0:  mov rdi, rax
    call tab_build
    cmp qword ptr [rip + dsb + SB_len], 0
    je 8f
    mov [rip + ag_as], rbx
    call ag_tab
    test rax, rax
    js 1f
    mov rdi, rax                # there already: its text again, shown
    call app_activate_tab
    mov rdi, [rip + ag_doc]
    mov rsi, [rip + dsb + SB_ptr]
    mov rdx, [rip + dsb + SB_len]
    call wsdiff_show
    jmp 2f
1:  lea rdi, [rip + .Ltitle]
    mov rsi, [rip + dsb + SB_ptr]
    mov rdx, [rip + dsb + SB_len]
    mov ecx, 1
    call wsdiff_tab
    mov [rip + ag_doc], rax
    mov rax, [rax + DOC_diff]
    or dword ptr [rax + DV_flags], DVF_AGENT
2:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  lea rdi, [rip + .Lnone]
    call app_toast
    xor eax, eax
    EPILOGUE

# ---------------- the Agent changes tab's toolbar (diffsplit.s draws it): Keep and Reject ----------------
#
# Beside diffsplit's layouts (Unified, Side by side): All files or One file (the file the cursor was in,
# alone), the file before and after (the cursor's header, or in One file the file shown), Open file, Undo
# reject (the last reject's files as the agent left them, unless changed since), and at the right Accept all
# and Reject all, or in One file Accept and Reject (that file: Accept keeps it as it is and it leaves the
# list; Reject puts its text before back on disk, removing a file the agent made). A click is done
# after the frame (acp_changes_tick); the tab then shows what is left, and closes when nothing is.

.equ ID_AC, 0x5f4000
.equ AA_PREV, 1
.equ AA_NEXT, 2
.equ AA_OPEN, 3
.equ AA_KEEP, 4
.equ AA_REJECT, 5
.equ AA_KEEPALL, 6
.equ AA_REJECTALL, 7
.equ AA_UNDO, 8
.equ AA_ALLFILES, 9
.equ AA_ONEFILE, 10

# ag_tab() -> rax the Agent changes tab's index, or -1 when it is not open
ag_tab:
    mov rcx, [rip + ag_doc]
    mov rax, -1
    test rcx, rcx
    jz 9f
    xor edx, edx
1:  cmp rdx, [rip + g_tabs + VEC_len]
    jae 8f
    imul r8, rdx, TAB_SIZE
    add r8, [rip + g_tabs + VEC_ptr]
    cmp qword ptr [r8 + TAB_kind], TAB_DOC
    jne 2f
    cmp [r8 + TAB_doc], rcx
    jne 2f
    mov rax, rdx
    ret
2:  inc rdx
    jmp 1b
8:  mov qword ptr [rip + ag_doc], 0  # closed (its document is gone)
9:  ret

# FN acp_changes_is_tab() -> eax 1 when the tab shown is the Agent changes tab
FN acp_changes_is_tab
    xor eax, eax
    mov rcx, [rip + ag_doc]
    test rcx, rcx
    jz 9f
    cmp [rip + g_doc], rcx
    sete al
9:  ret

# FN acp_changes_tools(x, y, size, right): from x: All files and One file (the view on, filled), the previous
#   and next file, Open file, Undo reject (while there is one); up to right: Reject all and Accept all, or in
#   one file view Reject and Accept (that file)
FN acp_changes_tools
    PROLOGUE 32
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    mov [rsp], ecx
    xor ebx, ebx
1:  cmp ebx, 6
    jae 5f
    cmp ebx, 5                  # Undo reject: only while there is one
    jne 11f
    cmp qword ptr [rip + ud_recs + VEC_len], 0
    je 5f
11: cmp ebx, 2                  # the view on: filled
    jae 12f
    cmp ebx, [rip + ag_one]
    jne 12f
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, r14d
    M r8d, MI_RADIUS
    COLOR r9d, T_ACTIVE
    call gfx_round_rect
12: lea edi, [rbx + ID_AC]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    mov r8d, r14d
    lea rax, [rip + ac_icons]
    mov r9d, [rax + rbx*4]
    call ui_icon_btn
    mov r8d, eax
    lea edi, [rbx + ID_AC]
    mov esi, r12d
    mov edx, r13d
    add edx, r14d
    mov ecx, r14d
    lea rax, [rip + ac_tips]
    mov r9, [rax + rbx*8]
    call tip_note_text
    test eax, UB_CLICK
    jz 2f
    lea rax, [rip + ac_acts]
    mov eax, [rax + rbx*4]
    mov [rip + ag_act], eax
    mov dword ptr [rip + g_dirty], 1
2:  add r12d, r14d
    add r12d, [rip + g_mt + 4*MI_2]
    cmp ebx, 1                  # a gap after the views, and before Open file
    je 21f
    cmp ebx, 3
    jne 3f
21: add r12d, [rip + g_mt + 4*MI_8]
3:  inc ebx
    jmp 1b
5:  lea rdi, [rip + .Lb_rejectall]  # at the right: Reject (all), Accept (all)
    mov ebx, AA_REJECTALL
    cmp dword ptr [rip + ag_one], 0
    je 51f
    lea rdi, [rip + .Lb_reject]
    mov ebx, AA_REJECT
51: mov esi, ID_AC + 6
    mov edx, [rsp]
    sub edx, [rip + g_mt + 4*MI_8]
    mov ecx, r13d
    mov r8d, r14d
    call ac_text_button
    mov [rsp + 4], edx
    test eax, eax
    jz 6f
    mov [rip + ag_act], ebx
    mov dword ptr [rip + g_dirty], 1
6:  lea rdi, [rip + .Lb_keepall]
    mov ebx, AA_KEEPALL
    cmp dword ptr [rip + ag_one], 0
    je 61f
    lea rdi, [rip + .Lb_keep]
    mov ebx, AA_KEEP
61: mov esi, ID_AC + 7
    mov edx, [rsp + 4]
    sub edx, [rip + g_mt + 4*MI_4]
    mov ecx, r13d
    mov r8d, r14d
    call ac_text_button
    test eax, eax
    jz 9f
    mov [rip + ag_act], ebx
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# ac_text_button(cstr, id, right, y, h) -> eax 1 clicked, edx its left: a framed text button ending at right
ac_text_button:
    PROLOGUE 32
    mov rbx, rdi
    mov r12d, esi
    mov r15d, edx
    mov [rsp], ecx
    mov r14d, r8d
    mov rdi, rbx
    call strlen
    lea rdi, [rip + g_face_small]
    mov rsi, rbx
    mov rdx, rax
    call text_width
    add eax, [rip + g_mt + 4*MI_16]
    mov r13d, eax
    sub r15d, r13d
    mov edi, r12d
    mov esi, r15d
    mov edx, [rsp]
    mov ecx, r13d
    mov r8d, r14d
    call ui_btn
    mov [rsp + 4], eax
    COLOR r9d, T_BORDER
    COLOR eax, T_BG
    test dword ptr [rsp + 4], UB_HOVER
    jz 1f
    COLOR eax, T_HOVER
1:  mov edi, r15d
    mov esi, [rsp]
    mov edx, r13d
    mov ecx, r14d
    M r8d, MI_4
    push rax
    push rax
    call gfx_frame
    add rsp, 16
    COLOR eax, T_FG
    lea rdi, [rip + g_face_small]
    mov esi, r15d
    mov edx, [rsp]
    mov ecx, r13d
    mov r8d, r14d
    mov r9, rbx
    push rax
    push rax
    call ui_text_center
    add rsp, 16
    xor eax, eax
    test dword ptr [rsp + 4], UB_CLICK
    setnz al
    mov edx, r15d
    EPILOGUE

# headers(doc) -> rax the lines (u64 in hsb) that start a file's part of the tab, rdx their count: a hunk's
#   header ("@@ -A,B +C,D @@ NAME", as wsdiff shows it) whose NAME is not the one before's
headers:
    PROLOGUE 16
    mov rbx, rdi
    lea rdi, [rip + hsb]
    call sb_clear
    lea rdi, [rip + nsb]
    call sb_clear
    xor r12d, r12d
1:  cmp r12, [rbx + DOC_nlines]
    jae 8f
    mov rdi, rbx
    mov rsi, r12
    call doc_line_text
    mov rdi, rax
    mov rsi, rdx
    call hunk_name
    test rax, rax
    jz 2f
    mov r13, rax
    mov r14, rdx
    cmp r14, [rip + nsb + SB_len]
    jne 3f
    mov rdi, r13
    mov rsi, [rip + nsb + SB_ptr]
    mov rdx, r14
    call memeq
    test eax, eax
    jnz 2f
3:  lea rdi, [rip + nsb]        # another file
    call sb_clear
    lea rdi, [rip + nsb]
    mov rsi, r13
    mov rdx, r14
    call sb_push
    lea rdi, [rip + hsb]
    mov esi, 8
    call sb_reserve
    mov [rax], r12
    add qword ptr [rip + hsb + SB_len], 8
2:  inc r12
    jmp 1b
8:  mov rax, [rip + hsb + SB_ptr]
    mov rdx, [rip + hsb + SB_len]
    shr rdx, 3
    EPILOGUE

# hunk_name(line, len) -> rax its NAME, rdx its length when the line is a hunk's header, else rax 0
hunk_name:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    cmp r12, 6
    jb 8f
    cmp word ptr [rbx], 0x4040  # "@@"
    jne 8f
    lea rdi, [rbx + 2]
    lea rsi, [r12 - 2]
    lea rdx, [rip + .Lh_close]
    mov ecx, 4
    call str_find
    test rax, rax
    js 8f
    lea rcx, [rax + 6]          # past "@@" and " @@ "
    cmp rcx, r12
    ja 8f
    lea rax, [rbx + rcx]
    mov rdx, r12
    sub rdx, rcx
    EPILOGUE
8:  xor eax, eax
    xor edx, edx
    EPILOGUE

# top_file(ACS*) -> rax the index of the change the cursor is in (its header at or above the cursor's
#   line, else the first), or -1
top_file:
    PROLOGUE 16
    mov r15, rdi
    cmp dword ptr [rip + ag_one], 0
    je 0f
    mov rax, [rip + ag_idx]
    cmp rax, [r15 + ACS_changes + VEC_len]
    jb 9f
    jmp 8f
0:
    mov rbx, [rip + ag_doc]
    mov rdi, rbx
    call headers
    test rdx, rdx
    jz 8f
    mov r12, rax
    mov r13, rdx
    mov rdi, rbx                # the cursor's line
    mov rsi, [rbx + DOC_cur]
    call doc_line_of
    mov r14, rax
    xor ecx, ecx                # the last header at or above it
1:  lea rax, [rcx + 1]
    cmp rax, r13
    jae 2f
    cmp [r12 + rax*8], r14
    ja 2f
    mov rcx, rax
    jmp 1b
2:  mov rsi, [r12 + rcx*8]      # its name
    mov rdi, rbx
    call doc_line_text
    mov rdi, rax
    mov rsi, rdx
    call hunk_name
    test rax, rax
    jz 8f
    mov [rsp], rax
    mov [rsp + 8], rdx
    xor r12d, r12d              # the change whose name that is
3:  cmp r12, [r15 + ACS_changes + VEC_len]
    jae 8f
    imul r13, r12, ACH_SIZE
    add r13, [r15 + ACS_changes + VEC_ptr]
    mov rdi, [r13 + ACH_path]
    call name
    mov r14, rax
    mov rdi, rax
    call strlen
    cmp rax, [rsp + 8]
    jne 4f
    mov rdi, r14
    mov rsi, [rsp]
    mov rdx, rax
    call memeq
    test eax, eax
    jz 4f
    mov rax, r12
    EPILOGUE
4:  inc r12
    jmp 3b
8:  mov rax, -1
9:  EPILOGUE

# drop(ACS*, i): change i leaves the list
drop:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    imul r13, r12, ACH_SIZE
    add r13, [rbx + ACS_changes + VEC_ptr]
    mov rdi, [r13 + ACH_path]
    call mem_free
    mov rdi, [r13 + ACH_old]
    call mem_free
    mov rax, [rbx + ACS_changes + VEC_len]
    dec rax
    mov [rbx + ACS_changes + VEC_len], rax
    sub rax, r12
    jz 9f
    imul rdx, rax, ACH_SIZE
    mov rdi, r13
    lea rsi, [r13 + ACH_SIZE]
    call memmove
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# reject(ACS*, i): change i's text before goes back on disk (a file the agent made is removed); it leaves
#   the list
reject:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    imul r13, r12, ACH_SIZE
    add r13, [rbx + ACS_changes + VEC_ptr]
    mov rdi, r13                # what Undo reject puts back
    call ud_keep
    test dword ptr [r13 + ACH_flags], ACHF_NEW
    jz 1f
    mov rdi, [r13 + ACH_path]
    call vfs_unlink
    jmp 2f
1:  mov rsi, [r13 + ACH_old]
    test rsi, rsi
    jnz 11f
    lea rsi, [rip + .Lempty]
11: mov rdi, [r13 + ACH_path]
    mov rdx, [r13 + ACH_oldlen]
    call vfs_write_all
2:  mov rdi, rbx
    mov rsi, r12
    call drop
    EPILOGUE

# ---- Undo reject: the last reject's files (one, or all of Reject all) as the agent left them ----

STRUCT
F UD_path, 8            # owned cstr
F UD_text, 8            # owned: the agent's text, or 0 when the file was not there
F UD_len, 8
F UD_old, 8             # owned: the change's text before (what the reject wrote), or 0
F UD_oldlen, 8
F UD_flags, 4           # its ACH_flags
F UD_pad, 4
ENDSTRUCT UD_SIZE

# ud_clear(): the records go
ud_clear:
    PROLOGUE
    xor ebx, ebx
1:  cmp rbx, [rip + ud_recs + VEC_len]
    jae 2f
    imul r12, rbx, UD_SIZE
    add r12, [rip + ud_recs + VEC_ptr]
    inc rbx
    mov rdi, [r12 + UD_path]
    call mem_free
    mov rdi, [r12 + UD_text]
    call mem_free
    mov rdi, [r12 + UD_old]
    call mem_free
    jmp 1b
2:  mov qword ptr [rip + ud_recs + VEC_len], 0
    EPILOGUE

# ud_keep(ACH*): before its reject: the file as the agent left it, and the change, kept for Undo
ud_keep:
    PROLOGUE
    mov rbx, rdi
    lea rdi, [rip + ud_recs]
    mov esi, UD_SIZE
    call vec_push
    mov r12, rax
    mov rdi, [rbx + ACH_path]
    call strlen
    lea rsi, [rax + 1]
    mov rdi, [rbx + ACH_path]
    call mem_dup
    mov [r12 + UD_path], rax
    mov rdi, [rbx + ACH_path]
    call file_read_all
    test rax, rax
    jnz 1f
    xor edx, edx
1:  mov [r12 + UD_text], rax
    mov [r12 + UD_len], rdx
    xor eax, eax
    mov rdi, [rbx + ACH_old]
    test rdi, rdi
    jz 2f
    mov rsi, [rbx + ACH_oldlen]
    call mem_dup
2:  mov [r12 + UD_old], rax
    mov rax, [rbx + ACH_oldlen]
    mov [r12 + UD_oldlen], rax
    mov eax, [rbx + ACH_flags]
    and eax, ACHF_NEW
    mov [r12 + UD_flags], eax
    EPILOGUE

# ud_apply(ACS*): Undo reject: each file still as the reject left it gets the agent's text back (or goes
#   again, when the agent had removed it) and joins the list again; one changed since is left alone (a toast
#   says so). The records go
ud_apply:
    PROLOGUE 16
    mov r15, rdi
    mov dword ptr [rsp], 0      # files left alone
    xor ebx, ebx
1:  cmp rbx, [rip + ud_recs + VEC_len]
    jae 8f
    imul r12, rbx, UD_SIZE
    add r12, [rip + ud_recs + VEC_ptr]
    inc rbx
    mov rdi, r15                # (a change of it since: the agent's own again; nothing to do)
    mov rsi, [r12 + UD_path]
    call known
    test rax, rax
    jnz 1b
    mov rdi, [r12 + UD_path]    # as the reject left it?
    call file_read_all
    mov r13, rax
    mov r14, rdx
    test dword ptr [r12 + UD_flags], ACHF_NEW
    jz 2f
    test r13, r13               # a new file: the reject removed it
    jnz 6f
    jmp 4f
2:  test r13, r13
    jz 6f
    cmp r14, [r12 + UD_oldlen]
    jne 6f
    test r14, r14
    jz 4f
    mov rdi, r13
    mov rsi, [r12 + UD_old]
    mov rdx, r14
    call memeq
    test eax, eax
    jz 6f
4:  mov rdi, r13
    call mem_free
    mov rsi, [r12 + UD_text]    # the agent's text back (or the file goes, as the agent left it)
    test rsi, rsi
    jz 41f
    mov rdi, [r12 + UD_path]
    mov rdx, [r12 + UD_len]
    call vfs_write_all
    jmp 42f
41: mov rdi, [r12 + UD_path]
    call vfs_unlink
42: mov rdi, r15                # and the change again
    mov rsi, [r12 + UD_path]
    mov rdx, [r12 + UD_old]
    mov rcx, [r12 + UD_oldlen]
    mov r8d, [r12 + UD_flags]
    call add
    mov qword ptr [r12 + UD_old], 0  # (the change owns it now)
    jmp 1b
6:  mov rdi, r13
    call mem_free
    inc dword ptr [rsp]
    jmp 1b
8:  call ud_clear
    cmp dword ptr [rsp], 0
    je 9f
    lea rdi, [rip + .Lud_changed]
    call app_toast
9:  EPILOGUE

# FN acp_changes_tick(): the toolbar's click, after the frame
FN acp_changes_tick
    PROLOGUE
    mov eax, [rip + ag_act]
    test eax, eax
    jz 8f                       # no click waits: nothing to draw
    mov dword ptr [rip + ag_act], 0
    mov r14d, eax
    call ag_tab
    test rax, rax
    js 9f
    mov rdi, [rip + ag_as]
    call acs_of
    test rax, rax
    jz 9f
    mov rbx, rax
    cmp r14d, AA_ALLFILES
    je .La_all
    cmp r14d, AA_ONEFILE
    je .La_one
    cmp r14d, AA_PREV
    je .La_step
    cmp r14d, AA_NEXT
    je .La_step
    cmp r14d, AA_KEEPALL
    je .La_keepall
    cmp r14d, AA_UNDO
    je .La_undo
    cmp r14d, AA_REJECT         # a reject's Undo is of it alone
    je 0f
    cmp r14d, AA_REJECTALL
    jne 1f
0:  call ud_clear
    cmp r14d, AA_REJECTALL
    je .La_rejectall
1:  mov rdi, rbx
    call top_file
    test rax, rax
    js 9f
    mov r12, rax
    cmp r14d, AA_OPEN
    je .La_open
    mov rdi, rbx
    mov rsi, r12
    cmp r14d, AA_KEEP
    jne 1f
    call drop
    jmp .La_again
1:  call reject
    jmp .La_again
.La_open:
    imul rax, r12, ACH_SIZE
    add rax, [rbx + ACS_changes + VEC_ptr]
    mov rdi, [rax + ACH_path]
    call app_open_file
    jmp 9f
.La_keepall:
    cmp qword ptr [rbx + ACS_changes + VEC_len], 0
    je .La_again
    mov rdi, rbx
    xor esi, esi
    call drop
    jmp .La_keepall
.La_rejectall:
    cmp qword ptr [rbx + ACS_changes + VEC_len], 0
    je .La_again
    mov rdi, rbx
    xor esi, esi
    call reject
    jmp .La_rejectall
.La_all:                        # every file
    mov dword ptr [rip + ag_one], 0
    jmp .La_again
.La_one:                        # the file the cursor is in, alone
    cmp dword ptr [rip + ag_one], 0
    jne 9f
    mov rdi, rbx
    call top_file
    test rax, rax
    jns 0f
    xor eax, eax
0:  mov [rip + ag_idx], rax
    mov dword ptr [rip + ag_one], 1
    jmp .La_again
.La_step:                       # one file view: the file before or after; else the header before or after the cursor
    cmp dword ptr [rip + ag_one], 0
    je 0f
    mov rax, [rip + ag_idx]
    cmp r14d, AA_NEXT
    je 1f
    test rax, rax
    jz 9f
    dec rax
    jmp 2f
1:  inc rax
    cmp rax, [rbx + ACS_changes + VEC_len]
    jae 9f
2:  mov [rip + ag_idx], rax
    jmp .La_again
0:  mov r15, [rip + ag_doc]
    mov rdi, r15
    call headers
    test rdx, rdx
    jz 9f
    mov r12, rax
    mov r13, rdx
    mov rdi, r15                # from the cursor's line
    mov rsi, [r15 + DOC_cur]
    call doc_line_of
    mov rcx, rax
    cmp r14d, AA_NEXT
    je 3f
    mov rax, r13                # the last one above the top
2:  test rax, rax
    jz 9f
    dec rax
    cmp [r12 + rax*8], rcx
    jae 2b
    jmp 4f
3:  xor eax, eax                # the first one below it
31: cmp rax, r13
    jae 9f
    cmp [r12 + rax*8], rcx
    ja 4f
    inc rax
    jmp 31b
4:  mov rsi, [r12 + rax*8]     # the cursor there, in view
    mov rdi, r15
    call doc_line_start
    mov [r15 + DOC_cur], rax
    mov [r15 + DOC_anchor], rax
    mov dword ptr [rip + g_reveal], 1
    mov dword ptr [rip + g_dirty], 1
    jmp 9f
.La_undo:
    mov rdi, rbx
    call ud_apply
    jmp .La_again
.La_again:                      # what is left, or the tab closes (it stays empty while Undo reject can be done)
    mov rdi, [rip + ag_as]
    inc dword ptr [rip + acp_turns_hold]    # (Keep and Reject are no turn's: acp_turns.s)
    call acp_changes_tally
    dec dword ptr [rip + acp_turns_hold]
    mov rdi, rbx
    call tab_build
    cmp qword ptr [rip + dsb + SB_len], 0
    jne 5f
    cmp qword ptr [rip + ud_recs + VEC_len], 0
    jne 5f
    call ag_tab
    test rax, rax
    js 9f
    mov rdi, rax
    call app_close_tab
    jmp 9f
5:  mov rdi, [rip + ag_doc]
    mov rsi, [rip + dsb + SB_ptr]
    mov rdx, [rip + dsb + SB_len]
    call wsdiff_show
9:  mov dword ptr [rip + g_dirty], 1
8:  EPILOGUE

# FN acp_changes_timeout() -> eax 0 while a click waits, else -1
FN acp_changes_timeout
    mov eax, -1
    cmp dword ptr [rip + ag_act], 0
    je 9f
    xor eax, eax
9:  ret

# c_act(out, rest, len): agent-changes-act N: the Agent changes tab's button N as a click (1 previous file,
#   2 next, 3 open, 4 accept, 5 reject, 6 accept all, 7 reject all, 8 undo reject, 9 all files, 10 one
#   file), done at once; print-agent-changes-tab:
#   "open=0|1 line=LINE one=0|1 file=I undo=N" (the cursor's line from 0, One file view, the file it shows,
#   the files Undo reject would put back)
c_act:
    PROLOGUE
    mov rdi, rsi
    mov rsi, rdx
    call parse_u64
    mov [rip + ag_act], eax
    call acp_changes_tick
    xor eax, eax
    EPILOGUE

c_tab:
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + .Ld_open]
    call sb_push_cstr
    call ag_tab
    xor esi, esi
    test rax, rax
    sets sil
    xor esi, 1
    mov rdi, rbx
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_top]
    call sb_push_cstr
    mov rdi, [rip + ag_doc]
    xor esi, esi
    test rdi, rdi
    jz 1f
    mov rsi, [rdi + DOC_cur]
    call doc_line_of
    mov rsi, rax
1:  mov rdi, rbx
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_one]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + ag_one]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_idx]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + ag_idx]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_undo]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + ud_recs + VEC_len]
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    xor eax, eax
    EPILOGUE

.section .rodata
.p2align 3
.globl acp_changes_ctl
acp_changes_ctl:
    .quad .Lc_act, c_act
    .quad .Lc_tab, c_tab
    .quad 0, 0
.Lc_act: .asciz "agent-changes-act"
.Lc_tab: .asciz "print-agent-changes-tab"
.Ld_open: .asciz "open="
.Ld_top: .asciz " line="
.Ld_one: .asciz " one="
.Ld_idx: .asciz " file="
.Ld_undo: .asciz " undo="
.text

# FN acp_change_counts(ACH*) -> eax lines added, edx removed
FN acp_change_counts
    test dword ptr [rdi + ACH_flags], ACHF_TALLY
    jz 1f
    mov eax, [rdi + ACH_add]
    mov edx, [rdi + ACH_del]
    ret
1:  mov eax, [rdi + ACH_ladd]
    mov edx, [rdi + ACH_ldel]
    ret

# FN acp_change_at(AS*, i) -> rax its ACH or 0, rdx its path as shown
FN acp_change_at
    PROLOGUE
    mov r12, rsi
    call acs_of
    test rax, rax
    jz 8f
    cmp r12, [rax + ACS_changes + VEC_len]
    jae 8f
    imul rbx, r12, ACH_SIZE
    add rbx, [rax + ACS_changes + VEC_ptr]
    mov rdi, [rbx + ACH_path]
    call name
    mov rdx, rax
    mov rax, rbx
    EPILOGUE
8:  xor eax, eax
    xor edx, edx
    EPILOGUE

# tally(sb) -> eax its lines that begin with '+', edx those that begin with '-' (diff_unified has no other)
tally:
    mov r8, [rdi + SB_ptr]
    mov r9, [rdi + SB_len]
    xor eax, eax
    xor edx, edx
    xor ecx, ecx                # at a line's start
1:  cmp rcx, r9
    jae 9f
    movzx r10d, byte ptr [r8 + rcx]
    cmp r10d, '+'
    jne 2f
    inc eax
    jmp 3f
2:  cmp r10d, '-'
    jne 3f
    inc edx
3:  cmp rcx, r9                 # to the next line
    jae 9f
    cmp byte ptr [r8 + rcx], 10
    je 4f
    inc rcx
    jmp 3b
4:  inc rcx
    jmp 1b
9:  ret

# FN acp_changes_tally(AS*)
FN acp_changes_tally
    PROLOGUE 16
    mov [rsp + 8], rdi
    call acs_of
    test rax, rax
    jz 9f
    mov rbx, rax
    xor r12d, r12d
1:  cmp r12, [rbx + ACS_changes + VEC_len]
    jae 8f
    imul r13, r12, ACH_SIZE
    add r13, [rbx + ACS_changes + VEC_ptr]
    inc r12
    mov rdi, [r13 + ACH_path]
    call file_read_all
    mov [rsp], rax
    mov r14, rax                # 0: deleted, or never made: an empty text
    mov r15, rdx
    test rax, rax
    jnz 2f
    xor r15d, r15d
    lea r14, [rip + .Lempty]
2:  cmp r15, FILE_MAX
    ja 4f
    lea rdi, [rip + dsb]
    call sb_clear
    mov rdx, [r13 + ACH_old]
    mov rcx, [r13 + ACH_oldlen]
    test rdx, rdx
    jnz 3f
    lea rdx, [rip + .Lempty]
    xor ecx, ecx
3:  lea rdi, [rip + dsb]
    lea rsi, [rip + .Lempty]
    mov r8, r14
    mov r9, r15
    call diff_unified
    lea rdi, [rip + dsb]
    call tally
    mov [r13 + ACH_add], eax
    mov [r13 + ACH_del], edx
    or dword ptr [r13 + ACH_flags], ACHF_TALLY
4:  mov rdi, [rsp]
    call mem_free
    jmp 1b
8:  mov rdi, [rsp + 8]          # the latest turn's files as they are now (acp_turns.s)
    call acp_turns_close
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# FN acp_change_open(AS*, i or -1)
FN acp_change_open
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    test r12, r12
    jns 1f
    xor r12d, r12d
1:  mov rdi, rbx
    mov rsi, r12
    call acp_change_at
    test rax, rax
    jz 8f
    mov rdi, [rax + ACH_path]
    call git_show_changes_abs
    test eax, eax
    jnz 9f
8:  mov rdi, rbx
    call acp_changes_show
9:  EPILOGUE

# FN cmd_agents_show_changes(): Agents: Show Agent Changes: the shown conversation's
FN cmd_agents_show_changes
    PROLOGUE
    call agents_viewed
    mov rdi, rax
    call acp_changes_show
    EPILOGUE

# FN acp_changes_dump(sb, AS*): "PATH new|changed OLDBYTES" a line, then the diff the tab would show
FN acp_changes_dump
    PROLOGUE
    mov rbx, rdi
    mov rdi, rsi
    call acs_of
    test rax, rax
    jz 9f
    mov r12, rax
    xor r13d, r13d
1:  cmp r13, [r12 + ACS_changes + VEC_len]
    jae 2f
    imul r14, r13, ACH_SIZE
    add r14, [r12 + ACS_changes + VEC_ptr]
    inc r13
    mov rdi, rbx
    mov rsi, [r14 + ACH_path]
    call sb_push_cstr
    lea rsi, [rip + .Lchanged]
    test dword ptr [r14 + ACH_flags], ACHF_NEW
    jz 11f
    lea rsi, [rip + .Lnew]
11: mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [r14 + ACH_oldlen]
    call sb_push_u64
    mov rdi, rbx                # " +ADDED -REMOVED" (its latest diff's lines)
    lea rsi, [rip + .Lplus]
    call sb_push_cstr
    mov rdi, r14
    call acp_change_counts
    mov r15d, edx
    mov esi, eax
    mov rdi, rbx
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lminus]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, r15d
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    jmp 1b
2:  mov rdi, r12
    call build
    mov rdi, rbx
    mov rsi, [rip + dsb + SB_ptr]
    mov rdx, [rip + dsb + SB_len]
    call sb_push
9:  EPILOGUE

# ---------------- what the agent's shell changed (git) ----------------
#
# A command the agent runs can change files that no call's diff names (cat > f, sed -i). flint asks git: when
# a prompt goes (acp_changes_turn_start) `git status` in the conversation's folder's repository, and the text
# of each file it calls changed is kept (ACS_gsnap); when the turn ends (acp_changes_turn_end) git is asked
# again, and each file it calls changed that is not known yet joins: its text before is the snapshot's when
# git called it changed at the start (unless it is the same now), HEAD's when it was clean then (cat-file),
# none when it is new. The jobs run in the background; one whose session is gone (or started again) finds no
# match (live, ACS_gser) and does nothing.

.equ GSN_MAX, 4000              # files of the snapshot at most
.equ GK_ROOT, 1
.equ GK_START, 2
.equ GK_END, 3
.equ GK_HEAD, 4

STRUCT
F GX_acs, 8
F GX_ser, 8
F GX_kind, 4
F GX_pad, 4
F GX_path, 0            # GK_HEAD: the absolute path, a cstr
ENDSTRUCT GX_SIZE

.bss
.p2align 3
glive: .zero VEC_SIZE           # ACS* whose jobs may answer
gser_n: .quad 0
gargs: .zero 8 * 8
gspec: .zero SB_SIZE            # "HEAD:path"

.text

# glive_add(ACS*): it may get answers (a serial once)
glive_add:
    PROLOGUE
    mov rbx, rdi
    cmp qword ptr [rbx + ACS_gser], 0
    jne 9f
    inc qword ptr [rip + gser_n]
    mov rax, [rip + gser_n]
    mov [rbx + ACS_gser], rax
    lea rdi, [rip + glive]
    mov esi, 8
    call vec_push
    mov [rax], rbx
9:  EPILOGUE

# glive_of(ctx) -> rax its ACS while it lives with the same serial, else 0
glive_of:
    mov rsi, [rdi + GX_acs]
    mov rdx, [rdi + GX_ser]
    xor ecx, ecx
1:  cmp rcx, [rip + glive + VEC_len]
    jae 8f
    mov rax, [rip + glive + VEC_ptr]
    mov rax, [rax + rcx*8]
    inc rcx
    cmp rax, rsi
    jne 1b
    cmp [rax + ACS_gser], rdx
    jne 8f
    ret
8:  xor eax, eax
    ret

# gsnap_free(ACS*)
gsnap_free:
    PROLOGUE
    mov rbx, rdi
    xor r12d, r12d
1:  cmp r12, [rbx + ACS_gsnap + VEC_len]
    jae 2f
    imul r13, r12, GSN_SIZE
    add r13, [rbx + ACS_gsnap + VEC_ptr]
    inc r12
    mov rdi, [r13 + GSN_path]
    call mem_free
    mov rdi, [r13 + GSN_text]
    call mem_free
    jmp 1b
2:  mov qword ptr [rbx + ACS_gsnap + VEC_len], 0
    and dword ptr [rbx + ACS_gflags], ~ACSG_SNAP
    EPILOGUE

# git_free(ACS*): acp_changes_free's part: no job answers it any more
git_free:
    PROLOGUE
    mov rbx, rdi
    xor ecx, ecx
1:  cmp rcx, [rip + glive + VEC_len]
    jae 3f
    mov rax, [rip + glive + VEC_ptr]
    cmp [rax + rcx*8], rbx
    je 2f
    inc rcx
    jmp 1b
2:  mov rdx, [rip + glive + VEC_len]   # the last one in its place
    dec rdx
    mov [rip + glive + VEC_len], rdx
    mov r8, [rax + rdx*8]
    mov [rax + rcx*8], r8
3:  mov rdi, rbx
    call gsnap_free
    mov rdi, [rbx + ACS_gsnap + VEC_ptr]
    call mem_free
    mov qword ptr [rbx + ACS_gsnap + VEC_ptr], 0
    mov qword ptr [rbx + ACS_gsnap + VEC_cap], 0
    mov rdi, [rbx + ACS_groot]
    call mem_free
    mov qword ptr [rbx + ACS_groot], 0
    mov qword ptr [rbx + ACS_gser], 0
    EPILOGUE

# gjob(ACS*, kind, folder, path cstr or 0) -> eax 1 started: gargs (set by the caller) in folder
gjob:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13, rdx
    mov r14, rcx
    call glive_add
    xor r15d, r15d
    test r14, r14
    jz 1f
    mov rdi, r14
    call strlen
    lea r15, [rax + 1]
1:  lea rdi, [r15 + GX_SIZE]
    call mem_alloc
    mov [rax + GX_acs], rbx
    mov rcx, [rbx + ACS_gser]
    mov [rax + GX_ser], rcx
    mov [rax + GX_kind], r12d
    mov r12, rax
    test r14, r14
    jz 2f
    lea rdi, [rax + GX_path]
    mov rsi, r14
    mov rdx, r15
    call memcpy
2:  mov rdi, r13
    lea rsi, [rip + gargs]
    lea rdx, [rip + on_g]
    mov rcx, r12
    mov r8, FILE_MAX
    call git_start_in
    test rax, rax
    setnz al
    movzx eax, al
    EPILOGUE

# gstatus(ACS*, kind): `git status --porcelain -z --untracked-files=all` in its repository
gstatus:
    PROLOGUE
    lea rax, [rip + .Lg_status]
    mov [rip + gargs], rax
    lea rax, [rip + .Lg_porcelain]
    mov [rip + gargs + 8], rax
    lea rax, [rip + .Lg_z]
    mov [rip + gargs + 16], rax
    lea rax, [rip + .Lg_untracked]
    mov [rip + gargs + 24], rax
    mov qword ptr [rip + gargs + 32], 0
    mov rbx, rdi
    mov r12d, esi
    mov rdx, [rdi + ACS_groot]
    xor ecx, ecx
    call gjob
    test eax, eax
    jz 9f
    cmp r12d, GK_START
    jne 9f
    or dword ptr [rbx + ACS_gflags], ACSG_STARTING
9:  EPILOGUE

# FN acp_changes_turn_start(AS*): a prompt went: what git calls changed now is kept (after finding the
#   repository the first time)
FN acp_changes_turn_start
    PROLOGUE
    mov r12, rdi
    call acs_of
    test rax, rax
    jz 9f
    mov rbx, rax
    test dword ptr [rbx + ACS_gflags], ACSG_NOREPO
    jnz 9f
    test dword ptr [rbx + ACS_gflags], ACSG_ENDING
    jnz 0f
    cmp qword ptr [rbx + ACS_groot], 0
    je 1f
    mov rdi, rbx
    mov esi, GK_START
    call gstatus
    EPILOGUE
0:  or dword ptr [rbx + ACS_gflags], ACSG_PENDING
    EPILOGUE
1:  or dword ptr [rbx + ACS_gflags], ACSG_PENDING
    test dword ptr [rbx + ACS_gflags], ACSG_ASKING
    jnz 9f
    or dword ptr [rbx + ACS_gflags], ACSG_ASKING
    lea rax, [rip + .Lg_revparse]
    mov [rip + gargs], rax
    lea rax, [rip + .Lg_toplevel]
    mov [rip + gargs + 8], rax
    mov qword ptr [rip + gargs + 16], 0
    mov rdx, [r12 + AS_cwd]
    test rdx, rdx
    jnz 2f
    mov rdx, [rip + g_project]
    test rdx, rdx
    jz 8f
2:  mov rdi, rbx
    mov esi, GK_ROOT
    xor ecx, ecx
    call gjob
    test eax, eax
    jnz 9f
8:  mov dword ptr [rbx + ACS_gflags], ACSG_NOREPO
9:  EPILOGUE

# FN acp_changes_turn_end(AS*): the turn ended: git is asked what changed since its start
FN acp_changes_turn_end
    PROLOGUE
    call acs_of
    test rax, rax
    jz 9f
    mov rbx, rax
    test dword ptr [rbx + ACS_gflags], ACSG_STARTING | ACSG_ASKING
    jz 1f
    or dword ptr [rbx + ACS_gflags], ACSG_ENDQ
    EPILOGUE
1:  call end_now
9:  EPILOGUE

# end_now(): (rbx ACS*) the end's status, when a snapshot is there to compare with
end_now:
    PROLOGUE
    test dword ptr [rbx + ACS_gflags], ACSG_SNAP
    jz 9f
    mov rdi, rbx
    mov esi, GK_END
    call gstatus
    test eax, eax
    jz 9f
    or dword ptr [rbx + ACS_gflags], ACSG_ENDING
9:  EPILOGUE

# on_g(ctx, ptr, len, status): a job's answer
on_g:
    PROLOGUE 16
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    mov r15, rdi
    call glive_of
    test rax, rax
    jz 9f
    mov rbx, rax
    mov eax, [r15 + GX_kind]
    cmp eax, GK_ROOT
    je .Lg_root
    cmp eax, GK_HEAD
    je .Lg_head
    cmp eax, GK_END
    jne 1f
    and dword ptr [rbx + ACS_gflags], ~ACSG_ENDING
    test r14d, r14d
    jnz .Lg_then
    jmp .Lg_end
1:  and dword ptr [rbx + ACS_gflags], ~ACSG_STARTING
    test r14d, r14d
    jnz .Lg_started
    jmp .Lg_start
9:  EPILOGUE

# .Lg_started: a turn that ended before its start's answer gets its end's status now
.Lg_started:
    test dword ptr [rbx + ACS_gflags], ACSG_ENDQ
    jz 9b
    and dword ptr [rbx + ACS_gflags], ~ACSG_ENDQ
    call end_now
    EPILOGUE

# .Lg_then: after the end's answer, a turn that began meanwhile gets its snapshot
.Lg_then:
    test dword ptr [rbx + ACS_gflags], ACSG_PENDING
    jz 9b
    cmp qword ptr [rbx + ACS_groot], 0
    je 9b
    and dword ptr [rbx + ACS_gflags], ~ACSG_PENDING
    mov rdi, rbx
    mov esi, GK_START
    call gstatus
    EPILOGUE

.Lg_root:
    and dword ptr [rbx + ACS_gflags], ~ACSG_ASKING
    test r14d, r14d
    jnz 8f
1:  test r13, r13               # without the line feed
    jz 8f
    movzx eax, byte ptr [r12 + r13 - 1]
    cmp al, 10
    je 2f
    cmp al, 13
    jne 3f
2:  dec r13
    jmp 1b
3:  lea rdi, [r13 + 1]
    call mem_alloc
    mov [rbx + ACS_groot], rax
    mov rdi, rax
    mov rsi, r12
    mov rdx, r13
    call memcpy
    mov rax, [rbx + ACS_groot]
    mov byte ptr [rax + r13], 0
    test dword ptr [rbx + ACS_gflags], ACSG_PENDING
    jz 9b
    and dword ptr [rbx + ACS_gflags], ~ACSG_PENDING
    mov rdi, rbx
    mov esi, GK_START
    call gstatus
    EPILOGUE
8:  mov dword ptr [rbx + ACS_gflags], ACSG_NOREPO
    EPILOGUE

# (records: "XY path\0", a rename's or copy's old name after it)
.Lg_start:
    mov rdi, rbx
    call gsnap_free
    lea r14, [r12 + r13]        # the end
1:  lea rax, [r12 + 3]
    cmp rax, r14
    ja 8f
    cmp qword ptr [rbx + ACS_gsnap + VEC_len], GSN_MAX
    jae 8f
    movzx eax, byte ptr [r12]
    mov [rsp], eax
    mov rdi, [rbx + ACS_groot]
    lea rsi, [r12 + 3]
    call path_join
    mov r15, rax
    lea rdi, [rbx + ACS_gsnap]
    mov esi, GSN_SIZE
    call vec_push
    mov [rax + GSN_path], r15
    mov qword ptr [rax + GSN_text], 0
    mov qword ptr [rax + GSN_len], 0
    mov dword ptr [rax + GSN_have], 0
    mov [rsp + 8], rax
    mov rdi, r15
    call file_read_all
    test rax, rax
    jz 3f
    mov rcx, [rsp + 8]
    cmp rdx, FILE_MAX
    ja 2f
    mov [rcx + GSN_text], rax
    mov [rcx + GSN_len], rdx
    mov dword ptr [rcx + GSN_have], 1
    jmp 3f
2:  mov dword ptr [rcx + GSN_have], 2
    mov rdi, rax
    call mem_free
3:  call .Lg_next
    jmp 1b
8:  or dword ptr [rbx + ACS_gflags], ACSG_SNAP
    jmp .Lg_started

# .Lg_next: r12 past this record (and a rename's or copy's old name)
.Lg_next:
    movzx ecx, byte ptr [r12]
1:  cmp r12, r14
    jae 3f
    cmp byte ptr [r12], 0
    je 2f
    inc r12
    jmp 1b
2:  inc r12
    cmp ecx, 'R'
    je 4f
    cmp ecx, 'C'
    jne 3f
4:  xor ecx, ecx
    jmp 1b
3:  ret

.Lg_end:
    lea r14, [r12 + r13]
    mov dword ptr [rsp + 12], 0  # files added
1:  lea rax, [r12 + 3]
    cmp rax, r14
    ja 7f
    movzx eax, byte ptr [r12]
    mov [rsp], eax
    mov rdi, [rbx + ACS_groot]
    lea rsi, [r12 + 3]
    call path_join
    mov r15, rax
    mov rdi, rbx
    mov rsi, r15
    call known
    test rax, rax
    jnz 6f
    mov rdi, rbx
    mov rsi, r15
    call gsnap_find
    test rax, rax
    jz 4f
    mov rdi, rbx                # it was changed when the turn began
    mov rsi, rax
    mov rdx, r15
    call gsnap_since
    add [rsp + 12], eax
    jmp 6f
4:  cmp dword ptr [rsp], '?'    # clean then: new, or HEAD's text before
    jne 5f
    mov rdi, rbx
    mov rsi, r15
    xor edx, edx
    xor ecx, ecx
    mov r8d, ACHF_NEW
    call add
    inc dword ptr [rsp + 12]
    jmp 6f
5:  lea rdi, [rip + gspec]
    call sb_clear
    lea rdi, [rip + gspec]
    lea rsi, [rip + .Lg_head_pre]
    call sb_push_cstr
    lea rdi, [rip + gspec]
    lea rsi, [r12 + 3]
    call sb_push_cstr
    lea rdi, [rip + gspec]
    xor esi, esi
    call sb_push_byte
    lea rax, [rip + .Lg_catfile]
    mov [rip + gargs], rax
    lea rax, [rip + .Lg_blob]
    mov [rip + gargs + 8], rax
    mov rax, [rip + gspec + SB_ptr]
    mov [rip + gargs + 16], rax
    mov qword ptr [rip + gargs + 24], 0
    mov rdi, rbx
    mov esi, GK_HEAD
    mov rdx, [rbx + ACS_groot]
    mov rcx, r15
    call gjob
6:  mov rdi, r15
    call mem_free
    call .Lg_next
    jmp 1b
7:  cmp dword ptr [rsp + 12], 0
    je .Lg_then
    mov rdi, [rbx + ACS_as]
    call acp_changes_tally
    jmp .Lg_then

.Lg_head:                       # HEAD's text of a file that was clean when the turn began
    lea r15, [r15 + GX_path]
    mov rdi, rbx
    mov rsi, r15
    call known
    test rax, rax
    jnz 9b
    cmp r14d, -1                # more than FILE_MAX: left out
    je 9b
    test r14d, r14d
    jnz 2f                      # not in HEAD: new
    test r13, r13
    jz 2f
    mov rdi, r12
    mov rsi, r13
    call mem_dup
    mov rdi, rbx
    mov rsi, r15
    mov rdx, rax
    mov rcx, r13
    xor r8d, r8d
    call add
    jmp 3f
2:  mov rdi, rbx
    mov rsi, r15
    xor edx, edx
    xor ecx, ecx
    mov r8d, ACHF_NEW
    test r14d, r14d
    jnz 21f
    xor r8d, r8d                # an empty file at HEAD
21: call add
3:  mov rdi, [rbx + ACS_as]
    call acp_changes_tally
    EPILOGUE

# gsnap_find(ACS*, path cstr) -> rax its GSN or 0
gsnap_find:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    xor r13d, r13d
1:  cmp r13, [rbx + ACS_gsnap + VEC_len]
    jae 8f
    imul r14, r13, GSN_SIZE
    add r14, [rbx + ACS_gsnap + VEC_ptr]
    inc r13
    mov rdi, [r14 + GSN_path]
    mov rsi, r12
    call strcmp_eq
    test eax, eax
    jz 1b
    mov rax, r14
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# gsnap_since(ACS*, GSN*, path) -> eax 1 when it joined: a file changed when the turn began joins with
#   that text when it is not the same now
gsnap_since:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    xor eax, eax
    cmp dword ptr [r12 + GSN_have], 2
    je 9f
    mov rdi, r13
    call file_read_all
    mov [rsp], rax
    mov r14, rdx
    mov eax, [r12 + GSN_have]
    test eax, eax
    jnz 1f
    cmp qword ptr [rsp], 0      # not there then: not there now is the same
    je 8f
    mov rdi, rbx
    mov rsi, r13
    xor edx, edx
    xor ecx, ecx
    mov r8d, ACHF_NEW
    call add
    jmp 7f
1:  cmp qword ptr [rsp], 0
    je 2f
    cmp r14, [r12 + GSN_len]
    jne 2f
    mov rdi, [rsp]
    mov rsi, [r12 + GSN_text]
    mov rdx, r14
    call memeq
    test eax, eax
    jnz 8f
2:  mov rdi, [r12 + GSN_text]
    mov rsi, [r12 + GSN_len]
    call mem_dup
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rax
    mov rcx, [r12 + GSN_len]
    xor r8d, r8d
    call add
7:  mov rdi, [rsp]
    call mem_free
    mov eax, 1
    EPILOGUE
8:  mov rdi, [rsp]
    call mem_free
    xor eax, eax
9:  EPILOGUE

.section .rodata
.p2align 2
ac_icons: .long IC_LIST, IC_FILE, IC_ARROW_UP, IC_ARROW_DN, IC_EDIT, IC_DISCARD
ac_acts: .long AA_ALLFILES, AA_ONEFILE, AA_PREV, AA_NEXT, AA_OPEN, AA_UNDO
.p2align 3
ac_tips: .quad .Lt_all, .Lt_one, .Lt_prev, .Lt_next, .Lt_open, .Lt_undo
.Lt_prev: .asciz "Previous file"
.Lt_next: .asciz "Next file"
.Lt_all: .asciz "All files"
.Lt_one: .asciz "One file"
.Lt_open: .asciz "Open file"
.Lt_undo: .asciz "Undo reject"
.Lud_changed: .asciz "A file changed after it was rejected: it was left as it is."
.Lb_keepall: .asciz "Accept all"
.Lb_rejectall: .asciz "Reject all"
.Lb_keep: .asciz "Accept"
.Lb_reject: .asciz "Reject"
.Lh_close: .asciz " @@ "
.Lg_status: .asciz "status"
.Lg_porcelain: .asciz "--porcelain"
.Lg_z: .asciz "-z"
.Lg_untracked: .asciz "--untracked-files=all"
.Lg_revparse: .asciz "rev-parse"
.Lg_toplevel: .asciz "--show-toplevel"
.Lg_catfile: .asciz "cat-file"
.Lg_blob: .asciz "blob"
.Lg_head_pre: .asciz "HEAD:"
.Ltail_minus: .asciz " \342\210\222"
.Lk_old: .asciz "oldText"
.Lk_new: .asciz "newText"
.Lk_content: .asciz "content"
.Lk_type: .asciz "type"
.Lv_diff: .asciz "diff"
.Lsn_minus: .asciz "- "
.Lsn_plus: .asciz "+ "
.Lsn_more: .asciz "\342\200\246\n"
.Lempty: .asciz ""
.Ltitle: .asciz "Agent changes"
.Lnone: .asciz "The agent has changed no files in this conversation."
.Lnew: .asciz " new "
.Lchanged: .asciz " changed "
.Lplus: .asciz " +"
.Lminus: .asciz " -"

# ---- the Agents view's changes pane (agview.s) ----

# FN acp_change_unified(AS*, i, sb) -> eax 1 made: change i's unified diff from its text before to the file
#   now, into sb (cleared first); 0 when there is no such change or the file is too large to diff
FN acp_change_unified
    PROLOGUE 16
    mov r12, rsi
    mov r14, rdx
    mov rbx, rdi
    mov rdi, r14
    call sb_clear
    mov rdi, rbx
    call acs_of
    test rax, rax
    jz 8f
    cmp r12, [rax + ACS_changes + VEC_len]
    jae 8f
    imul r13, r12, ACH_SIZE
    add r13, [rax + ACS_changes + VEC_ptr]
    mov rdi, [r13 + ACH_path]
    call file_read_all
    mov [rsp], rax
    mov r15, rdx
    mov rbx, rax                # 0: deleted, or never made: an empty text
    test rax, rax
    jnz 1f
    xor r15d, r15d
    lea rbx, [rip + .Lempty]
1:  cmp r15, FILE_MAX
    ja 7f
    mov rdx, [r13 + ACH_old]
    mov rcx, [r13 + ACH_oldlen]
    test rdx, rdx
    jnz 2f
    lea rdx, [rip + .Lempty]
    xor ecx, ecx
2:  mov rdi, r14
    lea rsi, [rip + .Lempty]
    mov r8, rbx
    mov r9, r15
    call diff_unified
    mov rdi, [rsp]
    call mem_free
    mov eax, 1
    EPILOGUE
7:  mov rdi, [rsp]
    call mem_free
8:  xor eax, eax
    EPILOGUE

# FN acp_change_is_new(ACH*) -> eax 1 when the agent made the file
FN acp_change_is_new
    xor eax, eax
    test dword ptr [rdi + ACH_flags], ACHF_NEW
    setnz al
    ret

# FN acp_changes_all(AS*, keep): every change kept (it leaves the list as it is on disk) or rejected (its text
#   before back on disk; Undo reject in the Agent changes tab puts them back); that tab, when it shows this
#   conversation, shows what is left or closes
FN acp_changes_all
    PROLOGUE
    mov r14, rdi
    mov r15d, esi
    call acs_of
    test rax, rax
    jz 9f
    mov rbx, rax
    test r15d, r15d
    jnz 1f
    call ud_clear
1:  cmp qword ptr [rbx + ACS_changes + VEC_len], 0
    je 3f
    mov rdi, rbx
    xor esi, esi
    test r15d, r15d
    jz 2f
    call drop
    jmp 1b
2:  call reject
    jmp 1b
3:  cmp r14, [rip + ag_as]
    jne 9f
    call ag_tab
    test rax, rax
    js 9f
    mov r12, rax
    mov rdi, rbx
    call tab_build
    cmp qword ptr [rip + dsb + SB_len], 0
    jne 4f
    cmp qword ptr [rip + ud_recs + VEC_len], 0
    jne 4f
    mov rdi, r12
    call app_close_tab
    jmp 9f
4:  mov rdi, [rip + ag_doc]
    mov rsi, [rip + dsb + SB_ptr]
    mov rdx, [rip + dsb + SB_len]
    call wsdiff_show
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE
