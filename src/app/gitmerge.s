# git merge view: a conflicted file in three panes, as JetBrains has it: the current side (ours) on
#   the left, the result in the middle, the incoming side (theirs) on the right, their rows aligned
#   and scrolled together. Each conflict has an arrow on each side that adds that side to the
#   result, and Accept both (or Reset) in the middle; the toolbar accepts every conflict from one
#   side, goes to the previous and next, opens the file, and Apply writes the result: a conflict
#   not resolved keeps its markers, and when none is left the file is staged and the tab closes.
#
#   The file is read as git left it, with its markers (<<<<<<< ours ||||||| base ======= theirs
#   >>>>>>>): what is outside them git merged already and is the same on all three panes. A
#   conflict not resolved shows the base in the middle when the markers have it (diff3), else an
#   empty row. [git] merge_view chooses this view (panes) or the file with its markers (inline).
.include "flint.inc"

.equ MS_kind, 0                 # MK_*
.equ MS_state, 4                # MST_*
.equ MS_a, 8                    # common text, or ours: offsets in mg_text
.equ MS_ae, 16
.equ MS_b, 24                   # theirs
.equ MS_be, 32
.equ MS_raw, 40                 # the conflict with its markers
.equ MS_rawe, 48
.equ MS_base, 56                # the base (diff3), or empty
.equ MS_basee, 64
.equ MS_row, 72                 # u32 its first row
.equ MS_rows, 76
.equ MS_SIZE, 80
.equ MK_COMMON, 0
.equ MK_CONFLICT, 1
.equ MST_OPEN, 0
.equ MST_OURS, 1
.equ MST_THEIRS, 2
.equ MST_BOTH, 3                # current, then incoming
.equ MST_BOTH_TR, 4             # incoming, then current (the arrows, right first)

.equ ID_MG, 0x5f3000            # + 0..15: the toolbar
.equ ID_MG_ROW, 0x5f3100        # + (row & 0x3f) * 8 + pane * 2 + button: a conflict's buttons

.equ MA_OURS, 1                 # mg_arg: the conflict's segment
.equ MA_THEIRS, 2
.equ MA_BOTH, 3
.equ MA_RESET, 4
.equ MA_ALL_OURS, 5
.equ MA_ALL_THEIRS, 6
.equ MA_PREV, 7
.equ MA_NEXT, 8
.equ MA_APPLY, 9
.equ MA_OPEN, 10
.equ MA_TAKE_L, 11              # an arrow: the side's change into the result, after what it has
.equ MA_TAKE_R, 12

.equ ID_CL, 0x5f3400            # + (line & 0x3f) * 4 + button: an inline conflict's buttons
.equ CS_OUT, 0                  # inline: where a line is
.equ CS_OURS, 1
.equ CS_BASE, 2
.equ CS_THEIRS, 3
.equ CL_SCAN, 5000              # lines looked back for the conflict a line is in

.data
.globl cfg_merge_view
cfg_merge_view: .long 1         # 0 inline: the file, its conflicts marked; 1 three panes

.bss
.p2align 3
mg_doc: .quad 0                 # the tab's document, or 0
mg_path: .quad 0                # owned: the file, from the repository's root
mg_pathlen: .quad 0
mg_text: .quad 0                # the file as read (mem_alloc'd)
mg_len: .quad 0
mg_segs: .zero VEC_SIZE         # MS
mg_rowc: .zero VEC_SIZE         # per row: u32 its conflict's segment, or -1
mg_panes: .zero 24              # the left, middle and right documents
mg_sb: .zero SB_SIZE * 3
mg_dl: .zero VEC_SIZE * 3
mg_max: .zero 16                # u32 per pane: its largest line number
mg_no: .zero 16                 # u32 per pane: the next line number, building
mg_out: .zero SB_SIZE
mg_lbl: .zero SB_SIZE
mg_ttl: .zero SB_SIZE
mg_sync: .quad 0
mg_syncx: .quad 0
mg_arg: .quad 0
mg_olbl: .quad 0, 0             # the first conflict's labels: offset and length in mg_text
mg_tlbl: .quad 0, 0
mg_act: .long 0
cl_doc: .quad 0                 # inline: the line the editor drew last, and the state after it
cl_line: .quad 0
cl_ver: .quad 0
cl_adoc: .quad 0                # a click's document and conflict's first line
cl_aline: .quad 0
cl_next: .long 0
cl_act: .long 0

.text

# FN git_show_merge(path ptr, len): the merge view of that file (from the repository's root)
FN git_show_merge
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    cmp dword ptr [rip + g_git_on], 0
    je 9f
    mov rdi, r12
    mov rsi, r13
    call load
    test eax, eax
    jg 1f
    lea rdi, [rip + .Lno_conflicts]
    call app_toast
    jmp 9f
1:  mov rbx, [rip + mg_doc]
    test rbx, rbx
    jnz 2f
    call create_tab
    jmp 3f
2:  mov rdi, rbx
    call tab_of
    test rax, rax
    js 3f
    mov rdi, rax
    call app_activate_tab
3:  call set_title
    call build
    mov edi, MA_NEXT            # the first conflict
    mov rsi, -3
    call go
9:  EPILOGUE

# FN cmd_git_merge_view(): Git: Resolve Conflicts, for the file shown
FN cmd_git_merge_view
    PROLOGUE
    mov rbx, [rip + g_doc]
    test rbx, rbx
    jz 8f
    mov r12, [rbx + DOC_path]
    test r12, r12
    jz 8f
    mov r13, [rip + g_git_root]
    test r13, r13
    jz 8f
    mov rdi, r12
    mov rsi, r13
    mov rdx, [rip + g_git_rootlen]
    call memeq
    test eax, eax
    jz 8f
    mov rax, [rip + g_git_rootlen]
    cmp byte ptr [r12 + rax], '/'
    jne 8f
    lea rdi, [r12 + rax + 1]
    mov rbx, rdi
    call strlen
    mov rdi, rbx
    mov rsi, rax
    call git_show_merge
    EPILOGUE
8:  lea rdi, [rip + .Lnot_in_repo]
    call app_toast
    EPILOGUE

# FN git_open_path(path ptr, len): the file of the repository in a tab
FN git_open_path
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    cmp qword ptr [rip + g_git_root], 0
    je 9f
    lea rdi, [rip + mg_lbl]
    call sb_clear
    lea rdi, [rip + mg_lbl]
    mov rsi, [rip + g_git_root]
    mov rdx, [rip + g_git_rootlen]
    call sb_push
    lea rdi, [rip + mg_lbl]
    mov esi, '/'
    call sb_push_byte
    lea rdi, [rip + mg_lbl]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    mov rdi, [rip + mg_lbl + SB_ptr]
    mov rsi, [rip + mg_lbl + SB_len]
    call mem_dup
    mov rdi, rax
    call app_open_file
9:  EPILOGUE

# FN merge_gone(): its document is being freed (diffview_free)
FN merge_gone
    mov qword ptr [rip + mg_doc], 0
    ret

# FN merge_active() -> eax 1 when the merge view is the tab shown
FN merge_active
    xor eax, eax
    mov rcx, [rip + mg_doc]
    test rcx, rcx
    jz 9f
    cmp rcx, [rip + g_doc]
    jne 9f
    mov rdi, [rip + g_tab_cur]
    test rdi, rdi
    js 9f
    imul rdi, rdi, TAB_SIZE
    add rdi, [rip + g_tabs + VEC_ptr]
    cmp qword ptr [rdi + TAB_kind], TAB_DOC
    jne 9f
    cmp [rdi + TAB_doc], rcx
    jne 9f
    mov eax, 1
9:  ret

# tab_of(doc) -> rax its tab's index, or -1
tab_of:
    xor eax, eax
1:  cmp rax, [rip + g_tabs + VEC_len]
    jae 8f
    imul rcx, rax, TAB_SIZE
    add rcx, [rip + g_tabs + VEC_ptr]
    cmp qword ptr [rcx + TAB_kind], TAB_DOC
    jne 2f
    cmp [rcx + TAB_doc], rdi
    je 9f
2:  inc rax
    jmp 1b
8:  mov rax, -1
9:  ret

# new_doc(flags) -> rax a read-only diff document named "Merge"
new_doc:
    PROLOGUE
    mov r12d, edi
    call doc_new
    mov r15, rax
    or dword ptr [r15 + DOC_flags], DF_READONLY
    mov edi, DV_SIZE
    call mem_alloc
    mov rbx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, DV_SIZE
    rep stosb
    mov [rbx + DV_flags], r12d
    mov [r15 + DOC_diff], rbx
    lea rdi, [rip + .Ltitle]
    call strlen
    lea rdi, [rip + .Ltitle]
    mov rsi, rax
    call mem_dup
    mov [rbx + DV_name], rax
    mov [r15 + DOC_name], rax
    mov rax, r15
    EPILOGUE

# create_tab(): the view's document in a tab of its own
create_tab:
    PROLOGUE
    mov edi, DVF_MERGE | DVF_OWN
    call new_doc
    mov [rip + mg_doc], rax
    mov rdi, rax
    mov esi, TAB_DOC
    call app_add_tab
    EPILOGUE

# set_title(): "Merge: NAME", the file's name
set_title:
    PROLOGUE
    mov rbx, [rip + mg_doc]
    test rbx, rbx
    jz 9f
    lea rdi, [rip + mg_ttl]
    call sb_clear
    lea rdi, [rip + mg_ttl]
    lea rsi, [rip + .Ltitle_of]
    call sb_push_cstr
    mov rsi, [rip + mg_path]
    mov rdx, [rip + mg_pathlen]
    lea rax, [rsi + rdx]
1:  cmp rax, rsi                # its name: after the last slash
    jbe 2f
    cmp byte ptr [rax - 1], '/'
    je 2f
    dec rax
    jmp 1b
2:  add rdx, rsi
    sub rdx, rax
    mov rsi, rax
    lea rdi, [rip + mg_ttl]
    call sb_push
    mov rdi, [rip + mg_ttl + SB_ptr]
    mov rsi, [rip + mg_ttl + SB_len]
    call mem_dup
    mov r12, rax
    mov r13, [rbx + DOC_diff]
    mov rdi, [r13 + DV_name]
    call mem_free
    mov [r13 + DV_name], r12
    mov [rbx + DOC_name], r12
    call app_update_title
9:  EPILOGUE

# full_path() -> rax ROOT/PATH, ended by a 0, in mg_lbl
full_path:
    sub rsp, 8
    lea rdi, [rip + mg_lbl]
    call sb_clear
    lea rdi, [rip + mg_lbl]
    mov rsi, [rip + g_git_root]
    mov rdx, [rip + g_git_rootlen]
    call sb_push
    lea rdi, [rip + mg_lbl]
    mov esi, '/'
    call sb_push_byte
    lea rdi, [rip + mg_lbl]
    mov rsi, [rip + mg_path]
    mov rdx, [rip + mg_pathlen]
    call sb_push
    lea rdi, [rip + mg_lbl]
    xor esi, esi
    call sb_push_byte
    mov rax, [rip + mg_lbl + SB_ptr]
    add rsp, 8
    ret

# ---------------- the file ----------------

# load(path ptr, len) -> eax its conflicts, -1 when it cannot be read
load:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    cmp qword ptr [rip + g_git_root], 0
    je 8f
    mov rdi, r12
    mov rsi, r13
    call mem_dup
    mov rbx, rax                # before the old one goes: the path may be it
    mov rdi, [rip + mg_path]
    call mem_free
    mov [rip + mg_path], rbx
    mov [rip + mg_pathlen], r13
    call full_path
    mov rdi, rax
    call vfs_read_all
    test rax, rax
    jz 8f
    mov rbx, rax
    mov r12, rdx
    mov rdi, [rip + mg_text]
    call mem_free
    mov [rip + mg_text], rbx
    mov [rip + mg_len], r12
    call parse
    EPILOGUE
8:  mov eax, -1
    EPILOGUE

# next_line(pos) -> rax the start of the line after the one at pos
next_line:
    mov rax, rdi
    mov rcx, [rip + mg_len]
    mov rdx, [rip + mg_text]
1:  cmp rax, rcx
    jae 9f
    cmp byte ptr [rdx + rax], 10
    lea rax, [rax + 1]
    jne 1b
9:  ret

# marker(pos, ch) -> eax 1 when the line at pos is a marker: seven ch, then its end or a space
marker:
    mov rax, [rip + mg_text]
    mov rcx, [rip + mg_len]
    lea rdx, [rdi + 7]
    cmp rdx, rcx
    ja 8f
    xor r8d, r8d
1:  cmp r8d, 7
    jae 2f
    lea r10, [rdi + r8]
    movzx r9d, byte ptr [rax + r10]
    cmp r9d, esi
    jne 8f
    inc r8d
    jmp 1b
2:  cmp rdx, rcx
    je 9f
    movzx r9d, byte ptr [rax + rdx]
    cmp r9d, ' '
    je 9f
    cmp r9d, 10
    je 9f
    cmp r9d, 13
    je 9f
8:  xor eax, eax
    ret
9:  mov eax, 1
    ret

# parse() -> eax the conflicts: mg_text into segments, the text git merged and the conflicts
parse:
    PROLOGUE 64
    mov qword ptr [rip + mg_segs + VEC_len], 0
    xor r14d, r14d              # conflicts
    mov r15, [rip + mg_len]
    xor r12d, r12d              # the line
    xor r13d, r13d              # where the common text started
1:  cmp r12, r15
    jae 7f
    mov rdi, r12
    mov esi, '<'
    call marker
    test eax, eax
    jz 6f
    mov [rsp], r12              # the conflict: its parts
    mov rdi, r12
    call next_line
    mov [rsp + 8], rax          # ours
    mov qword ptr [rsp + 16], -1
    mov qword ptr [rsp + 24], -1    # the base
    mov qword ptr [rsp + 32], -1
    mov qword ptr [rsp + 40], -1    # theirs
    mov qword ptr [rsp + 48], -1
    mov qword ptr [rsp + 56], -1
    mov rbx, rax
2:  cmp rbx, r15
    jae 7f                      # not closed: plain text
    mov rdi, rbx
    mov esi, '|'
    call marker
    test eax, eax
    jz 21f
    cmp qword ptr [rsp + 16], -1
    jne 25f
    mov [rsp + 16], rbx
    mov rdi, rbx
    call next_line
    mov [rsp + 24], rax
    jmp 25f
21: mov rdi, rbx
    mov esi, '='
    call marker
    test eax, eax
    jz 22f
    cmp qword ptr [rsp + 40], -1
    jne 25f
    cmp qword ptr [rsp + 16], -1
    jne 211f
    mov [rsp + 16], rbx         # no base
    mov [rsp + 24], rbx
211: mov [rsp + 32], rbx
    mov rdi, rbx
    call next_line
    mov [rsp + 40], rax
    jmp 25f
22: mov rdi, rbx
    mov esi, '>'
    call marker
    test eax, eax
    jz 25f
    cmp qword ptr [rsp + 40], -1
    je 25f
    mov [rsp + 48], rbx
    mov rdi, rbx
    call next_line
    mov [rsp + 56], rax
    jmp 3f
25: mov rdi, rbx
    call next_line
    mov rbx, rax
    jmp 2b
3:  mov rdi, r13                # the text before it, then it
    mov rsi, [rsp]
    call push_common
    lea rdi, [rip + mg_segs]
    mov esi, MS_SIZE
    call vec_push
    mov dword ptr [rax + MS_kind], MK_CONFLICT
    mov dword ptr [rax + MS_state], MST_OPEN
    mov rcx, [rsp + 8]
    mov [rax + MS_a], rcx
    mov rcx, [rsp + 16]
    mov [rax + MS_ae], rcx
    mov rcx, [rsp + 40]
    mov [rax + MS_b], rcx
    mov rcx, [rsp + 48]
    mov [rax + MS_be], rcx
    mov rcx, [rsp]
    mov [rax + MS_raw], rcx
    mov rcx, [rsp + 56]
    mov [rax + MS_rawe], rcx
    mov rcx, [rsp + 24]
    mov [rax + MS_base], rcx
    mov rcx, [rsp + 32]
    mov [rax + MS_basee], rcx
    inc r14d
    cmp r14d, 1
    jne 4f
    mov rdi, [rsp]              # the first one's labels: HEAD, the branch merged
    add rdi, 7
    mov rsi, [rsp + 8]
    lea rdx, [rip + mg_olbl]
    call take_label
    mov rdi, [rsp + 48]
    add rdi, 7
    mov rsi, [rsp + 56]
    lea rdx, [rip + mg_tlbl]
    call take_label
4:  mov r12, [rsp + 56]
    mov r13, r12
    jmp 1b
6:  mov rdi, r12
    call next_line
    mov r12, rax
    jmp 1b
7:  mov rdi, r13
    mov rsi, r15
    call push_common
    mov eax, r14d
    EPILOGUE

# take_label(from, to, out): the text of [from, to) less spaces and its line end, as offset, length
take_label:
    mov rax, [rip + mg_text]
1:  cmp rdi, rsi
    jae 2f
    cmp byte ptr [rax + rdi], ' '
    jne 2f
    inc rdi
    jmp 1b
2:  cmp rsi, rdi
    jbe 3f
    movzx ecx, byte ptr [rax + rsi - 1]
    cmp ecx, 13
    ja 3f
    dec rsi
    jmp 2b
3:  mov [rdx], rdi
    sub rsi, rdi
    mov [rdx + 8], rsi
    ret

# push_common(start, end): the text git merged, when there is some
push_common:
    push rbx
    push r12
    sub rsp, 8
    cmp rsi, rdi
    jbe 9f
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rip + mg_segs]
    mov esi, MS_SIZE
    call vec_push
    mov rdi, rax
    mov rdx, rax
    xor eax, eax
    mov ecx, MS_SIZE
    rep stosb
    mov [rdx + MS_a], rbx
    mov [rdx + MS_ae], r12
9:  add rsp, 8
    pop r12
    pop rbx
    ret

# ---------------- the panes ----------------

# ensure_panes(): the three documents, their language the file's
ensure_panes:
    PROLOGUE
    cmp qword ptr [rip + mg_panes], 0
    jne 1f
    mov edi, DVF_MERGE | DVF_SIDE | DVF_OWN
    call new_doc
    mov [rip + mg_panes], rax
    mov edi, DVF_MERGE | DVF_SIDE | DVF_OWN
    call new_doc
    mov [rip + mg_panes + 8], rax
    mov edi, DVF_MERGE | DVF_SIDE | DVF_OWN
    call new_doc
    mov [rip + mg_panes + 16], rax
1:  xor ebx, ebx
2:  cmp ebx, 3
    jae 9f
    lea rax, [rip + mg_panes]
    mov r12, [rax + rbx*8]
    mov r12, [r12 + DOC_diff]
    mov rdi, [r12 + DV_path]
    call mem_free
    mov rdi, [rip + mg_path]
    mov rsi, [rip + mg_pathlen]
    call mem_dup
    mov [r12 + DV_path], rax
    inc ebx
    jmp 2b
9:  EPILOGUE

# build(): the segments as rows of the three panes: the common text on all three; a conflict's
#   sides beside its result, the shorter padded
build:
    PROLOGUE 64
    call ensure_panes
    xor ebx, ebx
1:  cmp ebx, 3
    jae 11f
    imul rdi, rbx, SB_SIZE
    lea rax, [rip + mg_sb]
    add rdi, rax
    call sb_clear
    imul rax, rbx, VEC_SIZE
    lea rcx, [rip + mg_dl]
    mov qword ptr [rcx + rax + VEC_len], 0
    lea rcx, [rip + mg_max]
    mov dword ptr [rcx + rbx*4], 0
    lea rcx, [rip + mg_no]
    mov dword ptr [rcx + rbx*4], 1
    inc ebx
    jmp 1b
11: mov qword ptr [rip + mg_rowc + VEC_len], 0
    xor r12d, r12d              # the segment
2:  cmp r12, [rip + mg_segs + VEC_len]
    jae 8f
    imul rbx, r12, MS_SIZE
    add rbx, [rip + mg_segs + VEC_ptr]
    cmp dword ptr [rbx + MS_kind], MK_COMMON
    jne 4f
    mov r13, [rbx + MS_a]       # common: each line on all three
3:  cmp r13, [rbx + MS_ae]
    jae 7f
    mov rdi, r13
    call next_line
    mov r14, rax
    xor r15d, r15d
31: cmp r15d, 3
    jae 32f
    mov edi, r15d
    mov esi, DK_CTX
    mov rdx, r13
    mov rcx, r14
    mov r8d, 1
    call emit
    inc r15d
    jmp 31b
32: mov edi, -1
    call push_rowc
    mov r13, r14
    jmp 3b
4:  # a conflict: a row for its buttons, then the cursors of its sides and of the result's parts
    mov rax, [rip + mg_rowc + VEC_len]
    mov [rbx + MS_row], eax
    xor r15d, r15d
42: mov edi, r15d
    mov esi, DK_INFO
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call emit
    inc r15d
    cmp r15d, 3
    jb 42b
    mov rdi, r12
    call push_rowc
    mov rax, [rbx + MS_a]
    mov [rsp], rax              # the left
    mov rax, [rbx + MS_b]
    mov [rsp + 8], rax          # the right
    mov qword ptr [rsp + 32], 0     # the result's second part
    mov qword ptr [rsp + 40], 0
    mov eax, [rbx + MS_state]
    mov rcx, [rbx + MS_base]
    mov rdx, [rbx + MS_basee]
    cmp eax, MST_OPEN
    je 41f
    mov rcx, [rbx + MS_b]
    mov rdx, [rbx + MS_be]
    cmp eax, MST_THEIRS
    je 41f
    cmp eax, MST_BOTH_TR
    jne 40f
    mov rax, [rbx + MS_a]       # incoming, then current
    mov [rsp + 32], rax
    mov rax, [rbx + MS_ae]
    mov [rsp + 40], rax
    jmp 41f
40: mov rcx, [rbx + MS_a]
    mov rdx, [rbx + MS_ae]
    cmp eax, MST_BOTH
    jne 41f
    mov rax, [rbx + MS_b]
    mov [rsp + 32], rax
    mov rax, [rbx + MS_be]
    mov [rsp + 40], rax
41: mov [rsp + 16], rcx
    mov [rsp + 24], rdx
    mov dword ptr [rsp + 48], 0     # rows
5:  # the left: ours, or nothing
    mov r13, [rsp]
    cmp r13, [rbx + MS_ae]
    jae 51f
    mov rdi, r13
    call next_line
    mov [rsp], rax
    xor edi, edi
    mov esi, DK_OURS
    mov rdx, r13
    mov rcx, rax
    mov r8d, 1
    call emit
    jmp 52f
51: xor edi, edi
    call pad
52: # the right: theirs, or nothing
    mov r13, [rsp + 8]
    cmp r13, [rbx + MS_be]
    jae 53f
    mov rdi, r13
    call next_line
    mov [rsp + 8], rax
    mov edi, 2
    mov esi, DK_THEIRS
    mov rdx, r13
    mov rcx, rax
    mov r8d, 1
    call emit
    jmp 54f
53: mov edi, 2
    call pad
54: # the middle: the result
    mov r13, [rsp + 16]
    cmp r13, [rsp + 24]
    jae 56f
    mov rdi, r13
    call next_line
    mov [rsp + 16], rax
    mov esi, DK_CONFLICT
    mov ecx, [rbx + MS_state]
    cmp ecx, MST_OPEN
    je 55f
    mov esi, DK_THEIRS
    cmp ecx, MST_THEIRS
    je 55f
    cmp ecx, MST_BOTH_TR
    je 55f
    mov esi, DK_OURS
55: mov edi, 1
    mov rdx, r13
    mov rcx, rax
    mov r8d, 1
    call emit
    jmp 59f
56: mov r13, [rsp + 32]
    cmp r13, [rsp + 40]
    jae 57f
    mov rdi, r13
    call next_line
    mov [rsp + 32], rax
    mov edi, 1
    mov esi, DK_THEIRS
    cmp dword ptr [rbx + MS_state], MST_BOTH_TR
    jne 561f
    mov esi, DK_OURS
561: mov rdx, r13
    mov rcx, rax
    mov r8d, 1
    call emit
    jmp 59f
57: mov edi, 1
    cmp dword ptr [rbx + MS_state], MST_OPEN
    jne 58f
    mov esi, DK_CONFLICT        # not resolved: an empty row, marked
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call emit
    jmp 59f
58: call pad
59: mov rdi, r12
    call push_rowc
    inc dword ptr [rsp + 48]
    mov rax, [rsp]              # more on any side
    cmp rax, [rbx + MS_ae]
    jb 5b
    mov rax, [rsp + 8]
    cmp rax, [rbx + MS_be]
    jb 5b
    mov rax, [rsp + 16]
    cmp rax, [rsp + 24]
    jb 5b
    mov rax, [rsp + 32]
    cmp rax, [rsp + 40]
    jb 5b
    mov eax, [rsp + 48]
    mov [rbx + MS_rows], eax
7:  inc r12
    jmp 2b
8:  xor edi, edi
    call finish
    mov edi, 1
    call finish
    mov edi, 2
    call finish
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# push_rowc(segment or -1): the row's conflict
push_rowc:
    push rbx
    mov ebx, edi
    lea rdi, [rip + mg_rowc]
    mov esi, 4
    call vec_push
    mov [rax], ebx
    pop rbx
    ret

# pad(pane): a row with nothing on that pane
pad:
    mov esi, DK_PAD
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    jmp emit

# emit(pane, kind, start, end, numbered): a row of a pane, the text [start, end) of mg_text less its
#   line end; numbered: the pane's next line number
emit:
    PROLOGUE 16
    mov ebx, edi
    mov r12d, esi
    mov r13, rdx
    mov r14, rcx
    mov r15d, r8d
    imul rax, rbx, SB_SIZE
    lea rdi, [rip + mg_sb]
    add rdi, rax
    mov [rsp], rdi
    imul rax, rbx, VEC_SIZE
    lea rcx, [rip + mg_dl]
    add rcx, rax
    mov [rsp + 8], rcx
    cmp qword ptr [rcx + VEC_len], 0
    je 1f
    mov esi, 10
    call sb_push_byte
1:  mov rdx, r14
    sub rdx, r13
    mov rsi, [rip + mg_text]
    add rsi, r13
2:  test rdx, rdx
    jz 3f
    movzx eax, byte ptr [rsi + rdx - 1]
    cmp eax, 10
    je 21f
    cmp eax, 13
    jne 22f
21: dec rdx
    jmp 2b
22: mov rdi, [rsp]
    call sb_push
3:  mov rdi, [rsp + 8]
    mov esi, DL_SIZE
    call vec_push
    mov [rax + DL_kind], r12d
    mov dword ptr [rax + DL_old], 0
    mov dword ptr [rax + DL_new], 0
    test r15d, r15d
    jz 9f
    lea rcx, [rip + mg_no]
    mov edx, [rcx + rbx*4]
    mov [rax + DL_new], edx
    inc dword ptr [rcx + rbx*4]
    lea rcx, [rip + mg_max]
    mov [rcx + rbx*4], edx
9:  EPILOGUE

# finish(pane): the pane's rows into its document
finish:
    PROLOGUE 16
    mov r15d, edi
    lea rax, [rip + mg_panes]
    mov rbx, [rax + r15*8]
    imul r12, r15, SB_SIZE
    lea rax, [rip + mg_sb]
    add r12, rax
    imul r13, r15, VEC_SIZE
    lea rax, [rip + mg_dl]
    add r13, rax
    lea rax, [rip + mg_max]
    mov r14d, [rax + r15*4]
    mov rdi, rbx
    mov rsi, [r12 + SB_ptr]
    mov rdx, [r12 + SB_len]
    call doc_replace_all
    mov r15, [rbx + DOC_diff]
    mov rdi, [r15 + DV_lines]
    call mem_free
    mov rax, [r13 + VEC_len]
    mov [r15 + DV_n], rax
    imul rdi, rax, DL_SIZE
    mov [rsp], rdi
    call mem_alloc
    mov [r15 + DV_lines], rax
    mov rdi, rax
    mov rsi, [r13 + VEC_ptr]
    mov rdx, [rsp]
    call memcpy
    mov [r15 + DV_maxno], r14d
    mov qword ptr [rbx + DOC_svalid], 0
    mov rdi, rbx
    call doc_len
    cmp [rbx + DOC_cur], rax
    jbe 2f
    mov [rbx + DOC_cur], rax
2:  cmp [rbx + DOC_anchor], rax
    jbe 3f
    mov [rbx + DOC_anchor], rax
3:  mov rdi, rbx
    call ed_top_inside
    mov rdi, rbx
    call doc_language_refresh
    EPILOGUE

# ---------------- drawing ----------------

# FN merge_draw(x, y, w, h): the toolbar, the panes' titles, and the three panes
FN merge_draw
    PROLOGUE 64
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    cmp qword ptr [rip + mg_panes], 0
    je 9f
    M eax, MI_32
    add eax, [rip + g_mt + 4*MI_4]
    mov [rsp + 16], eax         # the toolbar's height
    M eax, MI_24
    mov [rsp + 20], eax         # the titles'
    mov ecx, [rsp + 16]
    call toolbar
    mov eax, [rsp + 8]          # a pane's width
    sub eax, [rip + g_mt + 4*MI_1]
    sub eax, [rip + g_mt + 4*MI_1]
    xor edx, edx
    mov ecx, 3
    div ecx
    mov [rsp + 24], eax
    mov eax, [rsp + 4]
    add eax, [rsp + 16]
    mov [rsp + 28], eax         # the titles' top
    add eax, [rsp + 20]
    mov [rsp + 32], eax         # the panes' top
    mov eax, [rsp + 12]
    sub eax, [rsp + 16]
    sub eax, [rsp + 20]
    mov [rsp + 36], eax         # their height
    mov rax, [rip + g_doc]
    mov [rsp + 40], rax
    mov eax, [rip + cfg_word_wrap]
    mov [rsp + 48], eax
    mov dword ptr [rip + cfg_word_wrap], 0  # rows beside rows stay rows
    xor r12d, r12d
    mov r13d, [rsp]
1:  cmp r12d, 3
    jae 5f
    mov r14d, [rsp + 24]        # this pane's width: the last takes what is left
    cmp r12d, 2
    jne 2f
    mov r14d, [rsp]
    add r14d, [rsp + 8]
    sub r14d, r13d
2:  mov edi, r13d               # its title
    mov esi, [rsp + 28]
    mov edx, r14d
    mov ecx, [rsp + 20]
    mov r8d, r12d
    call pane_title
    lea rax, [rip + mg_panes]
    mov rdi, [rax + r12*8]
    mov esi, [rsp + 36]
    call prep
    mov edi, r13d
    mov esi, [rsp + 32]
    mov edx, r14d
    mov ecx, [rsp + 36]
    call editor_draw
    add r13d, r14d
    cmp r12d, 2
    je 4f
    mov edi, r13d               # the line between two panes
    mov esi, [rsp + 28]
    M edx, MI_1
    mov ecx, [rsp + 36]
    add ecx, [rsp + 20]
    COLOR r8d, T_BORDER
    call gfx_fill
    add r13d, [rip + g_mt + 4*MI_1]
4:  inc r12d
    jmp 1b
5:  mov eax, [rsp + 48]
    mov [rip + cfg_word_wrap], eax
    mov rax, [rsp + 40]
    mov [rip + g_doc], rax
    call sync3
9:  EPILOGUE

# prep(doc, h): the document is the one drawn, its visible lines' syntax ready
prep:
    push rbx
    mov rbx, rdi
    mov [rip + g_doc], rdi
    mov eax, esi
    xor edx, edx
    div dword ptr [rip + g_lh]
    mov rsi, [rbx + DOC_scrolly]
    shr rsi, 8
    lea rsi, [rsi + rax + 2]
    mov rdi, rbx
    call syntax_prepare
    pop rbx
    ret

# pane_title(x, y, w, h, pane): "Current: HEAD", "Result", "Incoming: BRANCH"
pane_title:
    PROLOGUE 16
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov ebx, r8d
    COLOR r8d, T_PANEL
    call gfx_fill
    mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, [rsp + 12]
    sub esi, [rip + g_mt + 4*MI_1]
    mov edx, [rsp + 8]
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    lea rdi, [rip + mg_lbl]
    call sb_clear
    lea rsi, [rip + .Lp_current]
    lea r12, [rip + mg_olbl]
    test ebx, ebx
    jz 1f
    lea rsi, [rip + .Lp_result]
    xor r12d, r12d
    cmp ebx, 1
    je 1f
    lea rsi, [rip + .Lp_incoming]
    lea r12, [rip + mg_tlbl]
1:  lea rdi, [rip + mg_lbl]
    call sb_push_cstr
    test r12, r12
    jz 2f
    cmp qword ptr [r12 + 8], 0
    je 2f
    lea rdi, [rip + mg_lbl]
    lea rsi, [rip + .Lp_colon]
    call sb_push_cstr
    mov rsi, [rip + mg_text]
    add rsi, [r12]
    mov rdx, [r12 + 8]
    cmp rdx, 60
    jbe 11f
    mov edx, 60
11: lea rdi, [rip + mg_lbl]
    call sb_push
2:  lea rdi, [rip + mg_lbl]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_12]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8, [rip + mg_lbl + SB_ptr]
    COLOR r9d, T_MUTED
    call ui_text_c
    EPILOGUE

# sync3(): a pane scrolled takes the other two with it
sync3:
    push rbx
    xor ebx, ebx
1:  cmp ebx, 3
    jae 4f
    lea rax, [rip + mg_panes]
    mov rax, [rax + rbx*8]
    mov rcx, [rax + DOC_scrolly]
    cmp rcx, [rip + mg_sync]
    jne 2f
    inc ebx
    jmp 1b
2:  mov [rip + mg_sync], rcx
    xor edx, edx
3:  lea rax, [rip + mg_panes]
    mov rax, [rax + rdx*8]
    mov [rax + DOC_scrolly], rcx
    inc edx
    cmp edx, 3
    jb 3b
    mov dword ptr [rip + g_dirty], 1
4:  xor ebx, ebx
5:  cmp ebx, 3
    jae 9f
    lea rax, [rip + mg_panes]
    mov rax, [rax + rbx*8]
    mov rcx, [rax + DOC_scrollx]
    cmp rcx, [rip + mg_syncx]
    jne 6f
    inc ebx
    jmp 5b
6:  mov [rip + mg_syncx], rcx
    xor edx, edx
7:  lea rax, [rip + mg_panes]
    mov rax, [rax + rdx*8]
    mov [rax + DOC_scrollx], rcx
    inc edx
    cmp edx, 3
    jb 7b
    mov dword ptr [rip + g_dirty], 1
9:  pop rbx
    ret

# open_count() -> eax the conflicts not resolved, edx all of them
open_count:
    xor eax, eax
    xor edx, edx
    xor ecx, ecx
1:  cmp rcx, [rip + mg_segs + VEC_len]
    jae 9f
    imul r8, rcx, MS_SIZE
    add r8, [rip + mg_segs + VEC_ptr]
    cmp dword ptr [r8 + MS_kind], MK_CONFLICT
    jne 2f
    inc edx
    cmp dword ptr [r8 + MS_state], MST_OPEN
    jne 2f
    inc eax
2:  inc rcx
    jmp 1b
9:  ret

# toolbar(x, y, w, h): Accept all current and incoming, the previous and next conflict, how many are
#   left; Open file and Apply at the right
toolbar:
    PROLOGUE 48
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    COLOR r8d, T_PANEL
    call gfx_fill
    mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, [rsp + 12]
    sub esi, [rip + g_mt + 4*MI_1]
    mov edx, [rsp + 8]
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    M r15d, MI_28               # a button's height
    mov eax, [rsp + 12]
    sub eax, r15d
    sar eax, 1
    add eax, [rsp + 4]
    mov [rsp + 16], eax         # its top
    mov r14d, [rsp]
    add r14d, [rip + g_mt + 4*MI_8]
    lea rdi, [rip + .Lb_all_ours]
    mov esi, ID_MG
    mov edx, MA_ALL_OURS
    call tool_btn
    lea rdi, [rip + .Lb_all_theirs]
    mov esi, ID_MG + 1
    mov edx, MA_ALL_THEIRS
    call tool_btn
    add r14d, [rip + g_mt + 4*MI_8]
    xor ebx, ebx                # the previous and next conflict
1:  cmp ebx, 2
    jae 3f
    lea edi, [rbx + ID_MG + 2]
    mov esi, r14d
    mov edx, [rsp + 16]
    mov ecx, r15d
    mov r8d, r15d
    mov r9d, IC_ARROW_UP
    test ebx, ebx
    jz 11f
    mov r9d, IC_ARROW_DN
11: call ui_icon_btn
    mov r8d, eax
    lea edi, [rbx + ID_MG + 2]
    mov esi, r14d
    mov edx, [rsp + 16]
    add edx, r15d
    mov ecx, r15d
    lea r9, [rip + .Lt_prev]
    test ebx, ebx
    jz 12f
    lea r9, [rip + .Lt_next]
12: call tip_note_text
    test eax, UB_CLICK
    jz 13f
    lea eax, [rbx + MA_PREV]
    mov [rip + mg_act], eax
    mov dword ptr [rip + g_dirty], 1
13: add r14d, r15d
    add r14d, [rip + g_mt + 4*MI_2]
    inc ebx
    jmp 1b
3:  add r14d, [rip + g_mt + 4*MI_12]
    lea rdi, [rip + mg_lbl]     # "1 of 2 conflicts left", or "All conflicts resolved"
    call sb_clear
    call open_count
    mov [rsp + 20], edx
    test eax, eax
    jnz 31f
    lea rdi, [rip + mg_lbl]
    lea rsi, [rip + .Lp_resolved]
    call sb_push_cstr
    jmp 32f
31: lea rdi, [rip + mg_lbl]
    mov esi, eax
    call sb_push_u64
    lea rdi, [rip + mg_lbl]
    lea rsi, [rip + .Lof]
    call sb_push_cstr
    lea rdi, [rip + mg_lbl]
    mov esi, [rsp + 20]
    call sb_push_u64
    lea rdi, [rip + mg_lbl]
    lea rsi, [rip + .Lleft]
    call sb_push_cstr
32: lea rdi, [rip + mg_lbl]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + g_face_ui]
    mov esi, r14d
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8, [rip + mg_lbl + SB_ptr]
    COLOR r9d, T_MUTED
    call ui_text_c
    # Apply and Open file, from the right
    mov r14d, [rsp]
    add r14d, [rsp + 8]
    sub r14d, [rip + g_mt + 4*MI_8]
    lea rdi, [rip + .Lb_apply]
    call btn_width
    sub r14d, eax
    lea rdi, [rip + .Lb_apply]
    mov esi, ID_MG + 5
    mov edx, MA_APPLY
    call tool_btn
    lea rdi, [rip + .Lb_apply]
    call btn_width
    sub r14d, eax
    lea rdi, [rip + .Lb_open]
    call btn_width
    sub r14d, eax
    sub r14d, [rip + g_mt + 4*MI_4]
    sub r14d, [rip + g_mt + 4*MI_4]
    lea rdi, [rip + .Lb_open]
    mov esi, ID_MG + 4
    mov edx, MA_OPEN
    call tool_btn
    EPILOGUE

# tool_btn(label, id, act): a button of the toolbar at r14d (moved past it); a click is act. The
#   toolbar's frame: [rsp+16] the buttons' top, r15d their height
tool_btn:
    push r12
    push r13
    sub rsp, 8
    mov r12d, edx
    mov edx, r14d
    mov ecx, [rsp + 48]         # the caller's [rsp + 16]
    sub ecx, [rip + g_mt + 4*MI_2]
    mov r8d, r15d
    add r8d, [rip + g_mt + 4*MI_4]
    call btn
    lea r14d, [rdx + 0]
    add r14d, [rip + g_mt + 4*MI_4]
    test eax, eax
    jz 9f
    mov [rip + mg_act], r12d
    mov dword ptr [rip + g_dirty], 1
9:  add rsp, 8
    pop r13
    pop r12
    ret

# btn_width(label) -> eax a button's width
btn_width:
    push rbx
    mov rbx, rdi
    call strlen
    lea rdi, [rip + g_face_small]
    mov rsi, rbx
    mov rdx, rax
    call text_width
    add eax, [rip + g_mt + 4*MI_16]
    pop rbx
    ret

# btn(label, id, x, y, h) -> eax 1 when clicked, edx its right edge: a framed text button
btn:
    PROLOGUE 32
    mov rbx, rdi
    mov r12d, esi
    mov r15d, edx
    mov [rsp], ecx              # y
    mov r14d, r8d               # h
    mov rdi, rbx
    call btn_width
    mov r13d, eax
    mov edi, r12d
    mov esi, r15d
    mov edx, [rsp]
    add edx, [rip + g_mt + 4*MI_2]
    mov ecx, r13d
    mov r8d, r14d
    sub r8d, [rip + g_mt + 4*MI_4]
    call ui_btn
    test eax, UB_HOVER          # a button under the pointer: the hand
    jz 97f
    push rax
    push rax
    call ui_hand
    pop rax
    pop rax
97:
    mov [rsp + 4], eax
    COLOR r9d, T_BORDER
    COLOR eax, T_BG
    test dword ptr [rsp + 4], UB_HOVER
    jz 1f
    COLOR eax, T_HOVER
1:  mov edi, r15d
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_2]
    mov edx, r13d
    mov ecx, r14d
    sub ecx, [rip + g_mt + 4*MI_4]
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
    lea edx, [r15 + r13]
    EPILOGUE

# FN merge_line_extra(doc, line, y, h): a conflict's buttons on the row above it (diffview_line):
#   on each side the arrow that adds it to the result, while the result lacks it; in the middle Accept
#   both, or Reset
FN merge_line_extra
    PROLOGUE 32
    mov [rsp], rsi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    xor r15d, r15d              # the pane
    lea rax, [rip + mg_panes]
1:  cmp r15d, 3
    jae 9f
    cmp [rax + r15*8], rdi
    je 2f
    inc r15d
    jmp 1b
2:  mov rax, [rsp]
    cmp rax, [rip + mg_rowc + VEC_len]
    jae 9f
    mov rcx, [rip + mg_rowc + VEC_ptr]
    mov ebx, [rcx + rax*4]
    cmp ebx, -1
    je 9f
    imul r12, rbx, MS_SIZE
    add r12, [rip + mg_segs + VEC_ptr]
    mov eax, [r12 + MS_row]
    cmp rax, [rsp]
    jne 9f
    mov eax, [rsp]
    and eax, 0x3f
    lea r13d, [rax*8 + ID_MG_ROW]
    lea r13d, [r13 + r15*2]
    mov r14d, [rip + g_ed_tx]
    cmp r15d, 1
    je 4f
    mov edi, r15d               # the arrow toward the result, while it lacks this side
    mov esi, [r12 + MS_state]
    call has_side
    test eax, eax
    jnz 9f
    M ecx, MI_24
    mov edx, [rip + g_ed_x]     # the left pane: at its right edge
    add edx, [rip + g_ed_w]
    sub edx, [rip + g_mt + 4*MI_8]
    sub edx, ecx
    mov r9d, IC_MERGE_RIGHT
    mov r8d, MA_TAKE_L
    test r15d, r15d
    jz 31f
    mov edx, r14d               # the right pane: first, at its left
    mov r9d, IC_MERGE_LEFT
    mov r8d, MA_TAKE_R
    add r14d, ecx
    add r14d, [rip + g_mt + 4*MI_6]
31: mov [rsp + 16], r8d
    lea edi, [r13 + 1]
    mov esi, edx
    mov edx, [rsp + 12]         # centred on the row
    sub edx, ecx
    sar edx, 1
    add edx, [rsp + 8]
    mov r8d, ecx
    mov [rsp + 20], edx
    mov [rsp + 24], esi
    call ui_icon_btn
    mov r8d, eax
    lea edi, [r13 + 1]
    mov esi, [rsp + 24]
    mov edx, [rsp + 20]
    add edx, [rip + g_mt + 4*MI_24]
    M ecx, MI_24
    lea r9, [rip + .Lt_take]
    call tip_note_text
    test eax, UB_CLICK
    jz 9f
    mov eax, [rsp + 16]
    mov [rip + mg_act], eax
    mov [rip + mg_arg], rbx
    mov dword ptr [rip + g_dirty], 1
    jmp 9f
4:  cmp dword ptr [r12 + MS_state], MST_OPEN
    je 5f
    lea rdi, [rip + .Lb_reset]
    mov esi, r13d
    mov edx, MA_RESET
    call row_btn
    jmp 9f
5:  lea rdi, [rip + .Lb_both]
    lea esi, [r13 + 8 * 64]     # past the rows' ids
    mov edx, MA_BOTH
    call row_btn
9:  EPILOGUE

# row_btn(label, id, act): a button at r14d (moved past it) on the caller's row ([rsp+8] y, [rsp+12]
#   h); a click is act on the conflict rbx (the caller's registers)
row_btn:
    push r12
    push r13
    sub rsp, 8
    mov r12d, edx
    mov edx, r14d
    mov ecx, [rsp + 40]         # the caller's [rsp + 8], past this frame and the return
    mov r8d, [rsp + 44]
    call btn
    mov r14d, edx
    add r14d, [rip + g_mt + 4*MI_4]
    test eax, eax
    jz 9f
    mov [rip + mg_act], r12d
    mov [rip + mg_arg], rbx
    mov dword ptr [rip + g_dirty], 1
9:  add rsp, 8
    pop r13
    pop r12
    ret

# ---------------- after the frame ----------------

# FN merge_tick(): a click's action
FN merge_tick
    PROLOGUE
    cmp qword ptr [rip + mg_doc], 0
    je 9f
    mov eax, [rip + mg_act]
    test eax, eax
    jz 9f
    mov dword ptr [rip + mg_act], 0
    mov rbx, [rip + mg_arg]
    cmp eax, MA_TAKE_L
    jb 0f
    cmp rbx, [rip + mg_segs + VEC_len]  # an arrow: the side added to the result
    jae 9f
    imul rcx, rbx, MS_SIZE
    add rcx, [rip + mg_segs + VEC_ptr]
    cmp dword ptr [rcx + MS_kind], MK_CONFLICT
    jne 9f
    mov edx, [rcx + MS_state]
    call take_state
    mov [rcx + MS_state], edx
    call build
    jmp 9f
0:  cmp eax, MA_RESET
    ja 2f
    cmp rbx, [rip + mg_segs + VEC_len]  # one conflict
    jae 9f
    imul rcx, rbx, MS_SIZE
    add rcx, [rip + mg_segs + VEC_ptr]
    cmp dword ptr [rcx + MS_kind], MK_CONFLICT
    jne 9f
    xor edx, edx
    cmp eax, MA_RESET
    je 1f
    mov edx, eax                # MA_OURS.. MA_BOTH are MST_OURS.. MST_BOTH
1:  mov [rcx + MS_state], edx
    call build
    jmp 9f
2:  cmp eax, MA_ALL_THEIRS
    ja 4f
    mov edx, MST_OURS
    cmp eax, MA_ALL_OURS
    je 3f
    mov edx, MST_THEIRS
3:  xor ecx, ecx
31: cmp rcx, [rip + mg_segs + VEC_len]
    jae 32f
    imul r8, rcx, MS_SIZE
    add r8, [rip + mg_segs + VEC_ptr]
    cmp dword ptr [r8 + MS_kind], MK_CONFLICT
    jne 33f
    mov [r8 + MS_state], edx
33: inc rcx
    jmp 31b
32: call build
    jmp 9f
4:  cmp eax, MA_NEXT
    ja 5f
    mov edi, eax
    call pane_top
    mov rsi, rax
    call go
    jmp 9f
5:  cmp eax, MA_APPLY
    jne 6f
    call apply
    jmp 9f
6:  cmp eax, MA_OPEN
    jne 9f
    call full_path
    mov rdi, [rip + mg_lbl + SB_ptr]
    mov rsi, [rip + mg_lbl + SB_len]
    dec rsi
    call mem_dup
    mov rdi, rax
    call app_open_file
9:  EPILOGUE

# take_state(act, state) in eax, edx -> edx the state after an arrow: the left adds current, the
#   right incoming, after what the result has
take_state:
    cmp eax, MA_TAKE_L
    jne 2f
    cmp edx, MST_OPEN
    jne 1f
    mov edx, MST_OURS
    ret
1:  cmp edx, MST_THEIRS
    jne 9f
    mov edx, MST_BOTH_TR
    ret
2:  cmp edx, MST_OPEN
    jne 3f
    mov edx, MST_THEIRS
    ret
3:  cmp edx, MST_OURS
    jne 9f
    mov edx, MST_BOTH
9:  ret

# has_side(pane, state) -> eax 1 when the result has that pane's side already (0 left, 2 right)
has_side:
    xor eax, eax
    cmp esi, MST_BOTH
    jb 1f
    mov eax, 1                  # both
    ret
1:  test edi, edi
    jnz 2f
    cmp esi, MST_OURS
    sete al
    ret
2:  cmp esi, MST_THEIRS
    sete al
    ret

# pane_top() -> rax the row at the top of the panes
pane_top:
    mov rax, [rip + mg_panes]
    test rax, rax
    jz 1f
    mov rax, [rax + DOC_scrolly]
    sar rax, 8
    ret
1:  xor eax, eax
    ret

# go(MA_PREV or MA_NEXT, row): the conflict before or after that row near the top (row -1: the
#   first one)
go:
    PROLOGUE
    mov r12d, edi
    mov r13, rsi
    add r13, 2                  # the conflict shown two rows down
    mov rbx, -1
    xor ecx, ecx
1:  cmp rcx, [rip + mg_segs + VEC_len]
    jae 5f
    imul rax, rcx, MS_SIZE
    add rax, [rip + mg_segs + VEC_ptr]
    cmp dword ptr [rax + MS_kind], MK_CONFLICT
    jne 4f
    mov eax, [rax + MS_row]
    cmp r12d, MA_NEXT
    jne 2f
    cmp rax, r13
    jle 4f
    mov rbx, rax                # the first below
    jmp 5f
2:  cmp rax, r13
    jge 5f
    mov rbx, rax                # the last above
4:  inc rcx
    jmp 1b
5:  test rbx, rbx
    js 9f
    sub rbx, 2
    jns 6f
    xor ebx, ebx
6:  xor r12d, r12d
7:  lea rax, [rip + mg_panes]
    mov rdi, [rax + r12*8]
    mov rsi, rbx
    call set_top
    inc r12d
    cmp r12d, 3
    jb 7b
    mov rax, rbx
    shl rax, 8
    mov [rip + mg_sync], rax
    mov qword ptr [rip + mg_syncx], 0
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# set_top(doc, row): the row at the top, the cursor on it
set_top:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    call doc_line_start
    mov [rbx + DOC_cur], rax
    mov [rbx + DOC_anchor], rax
    mov [rbx + DOC_wtop], r12
    mov qword ptr [rbx + DOC_woff], 0
    mov qword ptr [rbx + DOC_scrollx], 0
    mov rax, r12
    shl rax, 8
    mov [rbx + DOC_scrolly], rax
    add rsp, 8
    pop r12
    pop rbx
    ret

# apply(): the result into the file, a conflict not resolved with its markers; none left: the file
#   staged, the tab closed
apply:
    PROLOGUE 32
    lea rdi, [rip + mg_out]
    call sb_clear
    xor r13d, r13d              # not resolved
    xor r12d, r12d
1:  cmp r12, [rip + mg_segs + VEC_len]
    jae 5f
    imul rbx, r12, MS_SIZE
    add rbx, [rip + mg_segs + VEC_ptr]
    mov rsi, [rbx + MS_a]
    mov rdx, [rbx + MS_ae]
    cmp dword ptr [rbx + MS_kind], MK_COMMON
    je 3f
    mov eax, [rbx + MS_state]
    cmp eax, MST_OURS
    je 3f
    cmp eax, MST_BOTH
    jne 21f
    call out_range
    mov rsi, [rbx + MS_b]
    mov rdx, [rbx + MS_be]
    jmp 3f
21: cmp eax, MST_BOTH_TR
    jne 2f
    mov rsi, [rbx + MS_b]
    mov rdx, [rbx + MS_be]
    call out_range
    mov rsi, [rbx + MS_a]
    mov rdx, [rbx + MS_ae]
    jmp 3f
2:  mov rsi, [rbx + MS_b]
    mov rdx, [rbx + MS_be]
    cmp eax, MST_THEIRS
    je 3f
    mov rsi, [rbx + MS_raw]
    mov rdx, [rbx + MS_rawe]
    inc r13d
3:  call out_range
    inc r12
    jmp 1b
5:  call full_path
    mov rdi, rax
    mov rsi, [rip + mg_out + SB_ptr]
    mov rdx, [rip + mg_out + SB_len]
    call vfs_write_all
    test rax, rax
    jns 6f
    lea rdi, [rip + .Lf_write]
    call app_toast
    jmp 9f
6:  test r13d, r13d
    jz 7f
    mov rdi, [rip + mg_path]    # conflicts left: read again, those resolved now text
    mov rsi, [rip + mg_pathlen]
    call load
    call build
    lea rdi, [rip + .Lp_saved]
    call app_toast
    mov edi, 1
    call git_refresh
    jmp 9f
7:  lea rax, [rip + .Lg_add]    # resolved: staged
    mov [rsp], rax
    lea rax, [rip + .Lg_dashdash]
    mov [rsp + 8], rax
    mov rax, [rip + mg_path]
    mov [rsp + 16], rax
    mov qword ptr [rsp + 24], 0
    mov rdi, rsp
    lea rsi, [rip + add_answer]
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call git_run
    lea rdi, [rip + .Lp_staged]
    call app_toast
    mov rdi, [rip + mg_doc]
    call tab_of
    test rax, rax
    js 9f
    mov rdi, rax
    call app_close_tab_now
9:  EPILOGUE

# out_range(start, end): mg_text's [start, end) onto mg_out
out_range:
    sub rsp, 8
    sub rdx, rsi
    jbe 9f
    add rsi, [rip + mg_text]
    lea rdi, [rip + mg_out]
    call sb_push
9:  add rsp, 8
    ret

# add_answer(ctx, ptr, len, status): git add ran
add_answer:
    sub rsp, 8
    mov edi, 1
    call git_refresh
    add rsp, 8
    ret

# ---------------- inline: the file itself ----------------

# marker_kind(ptr, len) -> eax '<', '|', '=' or '>' when the line is a conflict marker, else 0
marker_kind:
    xor eax, eax
    cmp rsi, 7
    jb 9f
    movzx ecx, byte ptr [rdi]
    cmp ecx, '<'
    je 1f
    cmp ecx, '|'
    je 1f
    cmp ecx, '='
    je 1f
    cmp ecx, '>'
    jne 9f
1:  mov edx, 1
2:  cmp edx, 7
    jae 3f
    cmp [rdi + rdx], cl
    jne 9f
    inc edx
    jmp 2b
3:  cmp rsi, 7
    je 4f
    movzx edx, byte ptr [rdi + 7]
    cmp edx, ' '
    je 4f
    cmp edx, 13
    jne 9f
4:  mov eax, ecx
9:  ret

# line_marker(doc, line) -> eax the line's marker kind
line_marker:
    sub rsp, 8
    call doc_line_text
    mov rdi, rax
    mov rsi, rdx
    call marker_kind
    add rsp, 8
    ret

# state_before(doc, line) -> eax CS_*: where the line starts, from the markers above it
state_before:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    lea r14, [rsi - CL_SCAN]
    test r14, r14
    jns 0f
    xor r14d, r14d
0:  xor r13d, r13d              # the nearest marker
1:  test r12, r12
    jz 8f
    cmp r12, r14
    jbe 8f
    dec r12
    mov rdi, rbx
    mov rsi, r12
    call line_marker
    test eax, eax
    jz 1b
    test r13d, r13d
    jnz 2f
    mov r13d, eax
2:  cmp eax, '<'                # the conflict's start or the last one's end decides
    je 3f
    cmp eax, '>'
    jne 1b
    xor eax, eax
    EPILOGUE
3:  mov eax, CS_OURS
    cmp r13d, '<'
    je 9f
    mov eax, CS_BASE
    cmp r13d, '|'
    je 9f
    mov eax, CS_THEIRS
    cmp r13d, '='
    je 9f
8:  xor eax, eax
9:  EPILOGUE

# FN conflict_line_back(doc, line, y, h): a line of a conflict tinted as its side (current green,
#   incoming blue), its first line with Accept current, Accept incoming, Accept both and Merge view
FN conflict_line_back
    PROLOGUE 32
    mov rbx, rdi
    mov r12, rsi
    mov [rsp], edx
    mov [rsp + 4], ecx
    cmp qword ptr [rbx + DOC_diff], 0
    jne 9f
    cmp rbx, [rip + cl_doc]     # the state at its start: from the line before, or looked for
    jne 1f
    mov rax, [rbx + DOC_version]
    cmp rax, [rip + cl_ver]
    jne 1f
    mov rax, [rip + cl_line]
    inc rax
    cmp rax, r12
    jne 1f
    mov r13d, [rip + cl_next]
    jmp 2f
1:  mov rdi, rbx
    mov rsi, r12
    call state_before
    mov r13d, eax
2:  mov rdi, rbx
    mov rsi, r12
    call doc_line_text
    mov [rsp + 8], rax
    mov [rsp + 16], rdx
    mov rdi, rax
    mov rsi, rdx
    call marker_kind
    mov r14d, eax
    mov r15d, r13d              # the state after it
    COLOR esi, T_GIT_ADD
    mov edx, 55
    cmp r14d, '<'
    jne 21f
    mov r15d, CS_OURS
    jmp 5f
21: cmp r14d, '|'
    jne 22f
    cmp r13d, CS_OURS
    jne 23f
    mov r15d, CS_BASE
    COLOR esi, T_MUTED
    mov edx, 30
    jmp 5f
22: cmp r14d, '='
    jne 24f
    cmp r13d, CS_OURS
    je 221f
    cmp r13d, CS_BASE
    jne 23f
221: mov r15d, CS_THEIRS
    COLOR esi, T_MUTED
    mov edx, 30
    jmp 5f
24: cmp r14d, '>'
    jne 23f
    cmp r13d, CS_THEIRS
    jne 23f
    xor r15d, r15d
    COLOR esi, T_ACCENT
    mov edx, 55
    jmp 5f
23: COLOR esi, T_GIT_ADD        # inside: its side's tint
    mov edx, 26
    cmp r13d, CS_OURS
    je 5f
    COLOR esi, T_MUTED
    mov edx, 16
    cmp r13d, CS_BASE
    je 5f
    COLOR esi, T_ACCENT
    mov edx, 26
    cmp r13d, CS_THEIRS
    jne 6f
5:  COLOR edi, T_BG
    call color_mix
    mov r8d, eax
    mov edi, [rip + g_ed_x]
    mov esi, [rsp]
    mov edx, [rip + g_ed_w]
    mov ecx, [rsp + 4]
    call gfx_fill
6:  mov [rip + cl_doc], rbx
    mov [rip + cl_line], r12
    mov rax, [rbx + DOC_version]
    mov [rip + cl_ver], rax
    mov [rip + cl_next], r15d
    cmp r14d, '<'
    jne 9f
    # the buttons, right of the marker's text
    lea rdi, [rip + g_face_code]
    mov rsi, [rsp + 8]
    mov rdx, [rsp + 16]
    call text_width
    mov r14d, [rip + g_ed_tx]
    sub r14d, [rbx + DOC_scrollx]
    add r14d, eax
    add r14d, [rip + g_mt + 4*MI_16]
    mov eax, r12d
    and eax, 0x3f
    lea r13d, [rax*4 + ID_CL]
    xor r15d, r15d
7:  cmp r15d, 4
    jae 9f
    lea rax, [rip + .Lcl_labels]
    mov rdi, [rax + r15*8]
    lea esi, [r13 + r15]
    mov edx, r14d
    mov ecx, [rsp]
    mov r8d, [rip + g_lh]
    call btn
    mov r14d, edx
    add r14d, [rip + g_mt + 4*MI_4]
    test eax, eax
    jz 71f
    lea eax, [r15 + 1]
    mov [rip + cl_act], eax
    mov [rip + cl_adoc], rbx
    mov [rip + cl_aline], r12
    mov dword ptr [rip + g_dirty], 1
71: inc r15d
    jmp 7b
9:  EPILOGUE

# FN conflict_tick(): an inline conflict's click: a side, both, or the merge view
FN conflict_tick
    PROLOGUE
    mov eax, [rip + cl_act]
    test eax, eax
    jz 9f
    mov dword ptr [rip + cl_act], 0
    mov rbx, [rip + cl_adoc]
    cmp rbx, [rip + g_doc]
    jne 9f
    cmp eax, 4
    jne 1f
    call cmd_git_merge_view
    jmp 9f
1:  mov rdi, rbx
    mov rsi, [rip + cl_aline]
    mov edx, eax
    call resolve_inline
9:  EPILOGUE

# resolve_inline(doc, line, how): the conflict starting at that line replaced by its current side
#   (1), incoming (2) or both (3), as one edit to undo
resolve_inline:
    PROLOGUE 48
    mov rbx, rdi
    mov r12, rsi
    mov [rsp], edx
    cmp qword ptr [rbx + DOC_selections], 0
    jne 9f
    mov rdi, rbx
    mov rsi, r12
    call line_marker
    cmp eax, '<'
    jne 9f
    mov qword ptr [rsp + 8], -1     # the base's marker
    mov qword ptr [rsp + 16], -1    # =======
    lea r13, [r12 + 1]
1:  cmp r13, [rbx + DOC_nlines]
    jae 9f                      # not closed
    mov rdi, rbx
    mov rsi, r13
    call line_marker
    cmp eax, '<'
    je 9f
    cmp eax, '|'
    jne 2f
    cmp qword ptr [rsp + 16], -1
    jne 4f
    cmp qword ptr [rsp + 8], -1
    jne 4f
    mov [rsp + 8], r13
    jmp 4f
2:  cmp eax, '='
    jne 3f
    cmp qword ptr [rsp + 16], -1
    jne 4f
    mov [rsp + 16], r13
    jmp 4f
3:  cmp eax, '>'
    jne 4f
    cmp qword ptr [rsp + 16], -1
    jne 5f
4:  inc r13
    jmp 1b
5:  mov [rsp + 24], r13         # >>>>>>>
    lea rdi, [rip + mg_out]
    call sb_clear
    mov r14, [rsp + 8]          # ours: up to the base's marker or =======
    cmp r14, -1
    jne 51f
    mov r14, [rsp + 16]
51: mov eax, [rsp]
    cmp eax, 2
    je 52f
    lea rdi, [r12 + 1]
    mov rsi, r14
    call push_lines
    cmp dword ptr [rsp], 1
    je 53f
52: mov rdi, [rsp + 16]
    inc rdi
    mov rsi, [rsp + 24]
    call push_lines
53: # the conflict's text, markers and all
    mov rdi, rbx
    mov rsi, r12
    call doc_line_start
    mov r14, rax
    mov r15, [rsp + 24]
    inc r15
    cmp r15, [rbx + DOC_nlines]
    jae 54f
    mov rdi, rbx
    mov rsi, r15
    call doc_line_start
    mov r15, rax
    jmp 55f
54: mov rdi, rbx                # the last line: to the end, less the last line end of the result
    call doc_len
    mov r15, rax
    cmp qword ptr [rip + mg_out + SB_len], 0
    je 55f
    dec qword ptr [rip + mg_out + SB_len]
55: mov [rbx + DOC_anchor], r14
    mov [rbx + DOC_cur], r15
    mov rdi, rbx
    mov rsi, [rip + mg_out + SB_ptr]
    mov rdx, [rip + mg_out + SB_len]
    xor ecx, ecx
    call ed_insert
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# push_lines(from, to): the lines [from, to) of the document rbx onto mg_out, each with its line end
#   (the caller's rbx)
push_lines:
    push r12
    push r13
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
1:  cmp r12, r13
    jae 9f
    mov rdi, rbx
    mov rsi, r12
    call doc_line_text
    lea rdi, [rip + mg_out]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + mg_out]
    mov esi, 10
    call sb_push_byte
    inc r12
    jmp 1b
9:  add rsp, 8
    pop r13
    pop r12
    ret

# FN c_conflict_act(sb, rest, len): conflict-act LINE HOW: the inline conflict starting at that line
#   (from 0) of the document shown resolved: 1 current, 2 incoming, 3 both, 4 the merge view
FN c_conflict_act
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
    mov rdi, r12
    mov rsi, r13
    sub rsi, rdi
    call parse_u64
    mov [rip + cl_aline], rax
1:  cmp r12, r13                # past the number and the spaces after it
    jae 2f
    cmp byte ptr [r12], ' '
    je 2f
    inc r12
    jmp 1b
2:  cmp r12, r13
    jae 3f
    cmp byte ptr [r12], ' '
    jne 3f
    inc r12
    jmp 2b
3:  mov rdi, r12
    mov rsi, r13
    sub rsi, rdi
    call parse_u64
    mov [rip + cl_act], eax
    mov rax, [rip + g_doc]
    mov [rip + cl_adoc], rax
    call conflict_tick
    xor eax, eax
    EPILOGUE

# FN c_print_conflicts(sb, ...): per line of the document shown, where the inline view puts it:
#   "o" current, "b" base, "t" incoming, "<" "|" "=" ">" a marker, "." outside; one character a line
FN c_print_conflicts
    PROLOGUE
    mov rbx, rdi
    mov r14, [rip + g_doc]
    xor r12d, r12d
    xor r13d, r13d              # the state
1:  cmp r12, [r14 + DOC_nlines]
    jae 8f
    mov rdi, r14
    mov rsi, r12
    call line_marker
    mov esi, eax
    cmp eax, '<'
    jne 2f
    mov r13d, CS_OURS
    jmp 6f
2:  cmp eax, '|'
    jne 3f
    cmp r13d, CS_OURS
    jne 5f
    mov r13d, CS_BASE
    jmp 6f
3:  cmp eax, '='
    jne 4f
    cmp r13d, CS_OURS
    je 31f
    cmp r13d, CS_BASE
    jne 5f
31: mov r13d, CS_THEIRS
    jmp 6f
4:  cmp eax, '>'
    jne 5f
    cmp r13d, CS_THEIRS
    jne 5f
    xor r13d, r13d
    jmp 6f
5:  lea rax, [rip + .Lcs_chars]
    movzx esi, byte ptr [rax + r13]
6:  mov rdi, rbx
    call sb_push_byte
    inc r12
    jmp 1b
8:  mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    xor eax, eax
    EPILOGUE

# ---------------- tests ----------------

# FN c_print_merge(sb, ...): "merge path=P conflicts=N open=K top=T", then per row
#   "K left | K middle | K right", K the row's kind (< ours, > theirs, ! not resolved, . nothing)
FN c_print_merge
    PROLOGUE
    mov rbx, rdi
    cmp qword ptr [rip + mg_doc], 0
    jne 1f
    lea rsi, [rip + .Lp_none]
    call sb_push_cstr
    xor eax, eax
    EPILOGUE
1:  lea rsi, [rip + .Lp_head]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + mg_path]
    mov rdx, [rip + mg_pathlen]
    call sb_push
    mov rdi, rbx
    lea rsi, [rip + .Lp_conflicts]
    call sb_push_cstr
    call open_count
    mov r12d, eax
    mov rdi, rbx
    mov esi, edx
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lp_open]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, r12d
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lp_top]
    call sb_push_cstr
    call pane_top
    mov rdi, rbx
    mov rsi, rax
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    cmp qword ptr [rip + mg_panes], 0
    je 9f
    xor r12d, r12d
2:  cmp r12, [rip + mg_rowc + VEC_len]
    jae 9f
    xor r13d, r13d
3:  lea rax, [rip + mg_panes]
    mov r14, [rax + r13*8]
    mov rax, [r14 + DOC_diff]
    imul rcx, r12, DL_SIZE
    add rcx, [rax + DV_lines]
    mov ecx, [rcx + DL_kind]
    lea rax, [rip + .Lp_kinds]
    movzx esi, byte ptr [rax + rcx]
    mov rdi, rbx
    call sb_push_byte
    mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    mov rdi, r14
    mov rsi, r12
    call doc_line_text
    mov rdi, rbx
    mov rsi, rax
    call sb_push
    inc r13d
    cmp r13d, 3
    jae 4f
    mov rdi, rbx
    lea rsi, [rip + .Lp_bar]
    call sb_push_cstr
    jmp 3b
4:  mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    inc r12
    jmp 2b
9:  xor eax, eax
    EPILOGUE

# FN c_merge_act(sb, rest, len): merge-act ACTION [N] as a click would: ours N | theirs N | both N |
#   reset N | take-left N | take-right N (N: the n-th conflict; take: an arrow) | all-ours |
#   all-theirs | prev | next | apply | show PATH
FN c_merge_act
    PROLOGUE 16
    mov rbx, rdi
    mov r13, rsi
    lea r15, [rsi + rdx]
1:  cmp r13, r15
    jae 7f
    cmp byte ptr [r13], ' '
    jne 2f
    inc r13
    jmp 1b
2:  mov r14, r13
3:  cmp r14, r15
    jae 4f
    cmp byte ptr [r14], ' '
    je 4f
    inc r14
    jmp 3b
4:  sub r14, r13
    lea rdi, [r13 + r14]        # the rest after a space
41: cmp rdi, r15
    jae 42f
    cmp byte ptr [rdi], ' '
    jne 42f
    inc rdi
    jmp 41b
42: mov [rsp], rdi
    mov rdi, r13
    mov rsi, r14
    lea rdx, [rip + .La_show]
    call str_eq_cstr
    test eax, eax
    jz 43f
    mov rdi, [rsp]
    mov rsi, r15
    sub rsi, rdi
    call git_show_merge
    jmp 8f
43: xor r12d, r12d
5:  lea rax, [rip + .La_names]
    mov rdx, [rax + r12*8]
    test rdx, rdx
    jz 7f
    mov rdi, r13
    mov rsi, r14
    call str_eq_cstr
    test eax, eax
    jnz 6f
    inc r12
    jmp 5b
6:  lea rax, [rip + .La_acts]
    mov eax, [rax + r12*4]
    mov [rip + mg_act], eax
    cmp eax, MA_TAKE_L
    jae 60f
    cmp eax, MA_RESET
    ja 61f
60:
    mov rdi, [rsp]              # the n-th conflict's segment
    mov rsi, r15
    sub rsi, rdi
    call parse_u64
    mov rdi, rax
    call nth_conflict
    mov [rip + mg_arg], rax
61: call merge_tick
    jmp 8f
7:  mov rdi, rbx
    lea rsi, [rip + .La_bad]
    call sb_push_cstr
8:  xor eax, eax
    EPILOGUE

# nth_conflict(n) -> rax its segment, or -1
nth_conflict:
    xor eax, eax
1:  cmp rax, [rip + mg_segs + VEC_len]
    jae 8f
    imul rcx, rax, MS_SIZE
    add rcx, [rip + mg_segs + VEC_ptr]
    cmp dword ptr [rcx + MS_kind], MK_CONFLICT
    jne 2f
    test rdi, rdi
    jz 9f
    dec rdi
2:  inc rax
    jmp 1b
8:  mov rax, -1
9:  ret

.section .rodata
.Ltitle: .asciz "Merge"
.Ltitle_of: .asciz "Merge: "
.Lno_conflicts: .asciz "That file has no conflict markers"
.Lnot_in_repo: .asciz "Open a file of the repository with conflicts first"
.Lp_current: .asciz "Current"
.Lp_result: .asciz "Result"
.Lp_incoming: .asciz "Incoming"
.Lp_colon: .asciz ": "
.Lp_resolved: .asciz "All conflicts resolved"
.Lof: .asciz " of "
.Lleft: .asciz " conflicts left"
.Lt_prev: .asciz "Previous conflict"
.Lt_next: .asciz "Next conflict"
.Lb_all_ours: .asciz "Accept all current"
.Lb_all_theirs: .asciz "Accept all incoming"
.Lb_apply: .asciz "Apply"
.Lb_open: .asciz "Open file"
.Lb_both: .asciz "Accept both"
.Lb_reset: .asciz "Reset"
.Lt_take: .asciz "Into the result, after what it has"
.Lcl_ours: .asciz "Accept current"
.Lcl_theirs: .asciz "Accept incoming"
.Lcl_both: .asciz "Accept both"
.Lcl_view: .asciz "Merge view"
.Lcs_chars: .ascii ".obt"
.Lf_write: .asciz "Could not write the file"
.Lp_saved: .asciz "Saved: the conflicts left keep their markers"
.Lp_staged: .asciz "Conflicts resolved: the file is staged"
.Lg_add: .asciz "add"
.Lg_dashdash: .asciz "--"
.Lp_none: .asciz "merge none\n"
.Lp_head: .asciz "merge path="
.Lp_conflicts: .asciz " conflicts="
.Lp_open: .asciz " open="
.Lp_top: .asciz " top="
.Lp_bar: .asciz " | "
.Lp_kinds: .ascii " +-@iF.<>!"
.La_show: .asciz "show"
.La_ours: .asciz "ours"
.La_theirs: .asciz "theirs"
.La_both: .asciz "both"
.La_reset: .asciz "reset"
.La_all_ours: .asciz "all-ours"
.La_all_theirs: .asciz "all-theirs"
.La_prev: .asciz "prev"
.La_next: .asciz "next"
.La_apply: .asciz "apply"
.La_take_l: .asciz "take-left"
.La_take_r: .asciz "take-right"
.La_bad: .asciz "merge-act: show PATH | ours N | theirs N | both N | reset N | all-ours | all-theirs | prev | next | apply\n"
.p2align 3
.Lcl_labels: .quad .Lcl_ours, .Lcl_theirs, .Lcl_both, .Lcl_view
.La_names: .quad .La_ours, .La_theirs, .La_both, .La_reset, .La_all_ours, .La_all_theirs
           .quad .La_prev, .La_next, .La_apply, .La_take_l, .La_take_r, 0
.La_acts: .long MA_OURS, MA_THEIRS, MA_BOTH, MA_RESET, MA_ALL_OURS, MA_ALL_THEIRS, MA_PREV, MA_NEXT
          .long MA_APPLY, MA_TAKE_L, MA_TAKE_R
