# selection and file history, as Sublime Text keeps them.
#
#   Selection Back / Forward return a document to the selections it had before they jumped or changed
#   shape: a click elsewhere, a search, a selection made, added (Select Next) or taken away, Go to
#   Definition inside the file. Each document has its own history. Typing, and a caret walking a line
#   at a time or a selection growing from the same anchor, are not steps: the place left is the one
#   before the jump.
#   File Back / Forward return to the files shown before, in the order they were shown (a tab switch,
#   a file opened, a jump to another file), each in the place its tab keeps.
#   As in a browser, going somewhere new after going back drops the places ahead.
#
#   selhist_tick()                  center_draw's, each frame a text file is drawn: notes what changed
#   cmd_selection_back / cmd_selection_forward
#   cmd_file_back / cmd_file_forward
#   selhist_dump                    headless: print-history
.include "flint.inc"

.equ SH_SLOTS, 16               # documents with a history; the one used longest ago gives way
.equ SH_MAX, 50                 # states kept per document
.equ SH_PAIRS, 32               # selections kept per state (more are cut)
.equ FH_MAX, 50                 # files kept

STRUCT
F ST_n, 8
F ST_pairs, 16 * SH_PAIRS       # {cur, anchor}, the primary first, as doc_selections_set takes them
ENDSTRUCT ST_SIZE

STRUCT
F SL_id, 8                      # DOC_id, 0 a free slot
F SL_used, 8                    # sh_clock when last ticked
F SL_n, 8                       # states kept
F SL_i, 8                       # SL_n: at the present; below it, at that state (after Back)
F SL_ver, 8                     # DOC_version when SL_last was read (-1: not yet)
F SL_busy, 8                    # Back or Forward set the selections: not a step of its own
F SL_last, ST_SIZE              # the selections last seen
F SL_st, ST_SIZE * SH_MAX       # the oldest first
ENDSTRUCT SL_SIZE

.bss
.p2align 3
sh_slots: .zero SL_SIZE * SH_SLOTS
sh_clock: .quad 0
sh_cur: .zero ST_SIZE           # the document's selections now
sh_set: .zero ST_SIZE           # what Back or Forward sets, fitted to the text as it is now
fh_paths: .zero 8 * FH_MAX      # owned cstr, the oldest first
fh_n: .quad 0
fh_i: .quad 0                   # fh_n: at the present; below it, at that file (after Back)
fh_busy: .quad 0                # File Back or Forward is opening a file: not a step of its own
fh_last: .quad 0                # owned path of the file shown last, or 0

.text

# cstr_same(a, b) -> eax 1 when the strings are equal
cstr_same:
1:  movzx eax, byte ptr [rdi]
    movzx ecx, byte ptr [rsi]
    cmp eax, ecx
    jne 8f
    test eax, eax
    jz 7f
    inc rdi
    inc rsi
    jmp 1b
7:  mov eax, 1
    ret
8:  xor eax, eax
    ret

# text_doc(doc) -> eax 1 when DOC is a text file's document (no image, no diff)
text_doc:
    xor eax, eax
    test rdi, rdi
    jz 9f
    cmp qword ptr [rdi + DOC_img], 0
    jne 9f
    cmp qword ptr [rdi + DOC_diff], 0
    jne 9f
    mov eax, 1
9:  ret

# ---------------- selections ----------------

# st_pos(doc, pos) -> rax line << 32 | byte column: a place edits on other lines move only a little
st_pos:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    call doc_line_of
    mov r13, rax
    mov rdi, rbx
    mov rsi, r13
    call doc_line_start
    mov rcx, r12
    sub rcx, rax
    mov rax, r13
    shl rax, 32
    or rax, rcx
    EPILOGUE

# st_read(doc, st): the document's selections now
st_read:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    call doc_selections_count
    cmp rax, SH_PAIRS
    jbe 1f
    mov eax, SH_PAIRS
1:  mov r13, rax
    mov [r12 + ST_n], rax
    xor r14d, r14d
2:  cmp r14, r13
    jae 9f
    mov rdi, rbx
    mov rsi, r14
    call doc_selections_get
    mov r15, rdx
    mov rdi, rbx
    mov rsi, rax
    call st_pos
    mov rcx, r14
    shl rcx, 4
    add rcx, r12
    mov [rcx + ST_pairs], rax
    mov rdi, rbx
    mov rsi, r15
    call st_pos
    mov rcx, r14
    shl rcx, 4
    add rcx, r12
    mov [rcx + ST_pairs + 8], rax
    inc r14
    jmp 2b
9:  EPILOGUE

# st_eq(a, b) -> eax 1 when they are the same selections
st_eq:
    mov rcx, [rdi + ST_n]
    cmp rcx, [rsi + ST_n]
    jne 8f
    shl rcx, 1
    xor edx, edx
1:  cmp rdx, rcx
    jae 7f
    mov rax, [rdi + rdx*8 + ST_pairs]
    cmp rax, [rsi + rdx*8 + ST_pairs]
    jne 8f
    inc rdx
    jmp 1b
7:  mov eax, 1
    ret
8:  xor eax, eax
    ret

# st_small(doc, old, new) -> eax 1 when going from OLD to NEW is no step: one selection both times,
#   and either the same anchor (a selection growing or shrinking) or a caret moved at most a line
st_small:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp qword ptr [r12 + ST_n], 1
    jne 7f
    cmp qword ptr [r13 + ST_n], 1
    jne 7f
    mov rcx, [r12 + ST_pairs + 8]
    cmp rcx, [r13 + ST_pairs + 8]
    jne 1f
    cmp rcx, [r12 + ST_pairs]   # the same anchor: a selection growing or shrinking, not one made
    jne 8f
1:  mov rcx, [r12 + ST_pairs]
    cmp rcx, [r12 + ST_pairs + 8]
    jne 7f
    mov rcx, [r13 + ST_pairs]
    cmp rcx, [r13 + ST_pairs + 8]
    jne 7f
    mov r14, [r12 + ST_pairs]
    shr r14, 32
    mov rax, [r13 + ST_pairs]
    shr rax, 32
    sub rax, r14
    inc rax                     # -1, 0, 1 lines apart: 0..2
    cmp rax, 2
    ja 7f
8:  mov eax, 1
    EPILOGUE
7:  xor eax, eax
    EPILOGUE

# st_at(slot, i) -> rax &states[i]
st_at:
    imul rax, rsi, ST_SIZE
    lea rax, [rdi + rax + SL_st]
    ret

# sh_slot(doc) -> rax SL*: the document's history, a new one when it has none
sh_slot:
    PROLOGUE
    mov rbx, [rdi + DOC_id]
    inc qword ptr [rip + sh_clock]
    lea r12, [rip + sh_slots]
    xor r13d, r13d
    mov r14, r12                # the one used longest ago (a free one has SL_used 0)
1:  cmp r13, SH_SLOTS
    jae 5f
    imul rax, r13, SL_SIZE
    add rax, r12
    cmp qword ptr [rax + SL_used], 0
    je 2f
    cmp [rax + SL_id], rbx
    je 8f
2:  mov rcx, [rax + SL_used]
    cmp rcx, [r14 + SL_used]
    jae 3f
    mov r14, rax
3:  inc r13
    jmp 1b
5:  mov rax, r14
    mov [rax + SL_id], rbx
    mov qword ptr [rax + SL_n], 0
    mov qword ptr [rax + SL_i], 0
    mov qword ptr [rax + SL_busy], 0
    mov qword ptr [rax + SL_ver], -1
    mov qword ptr [rax + SL_last + ST_n], 0
8:  mov rcx, [rip + sh_clock]
    mov [rax + SL_used], rcx
    EPILOGUE

# sh_note(slot, st): ST is the newest state (the ones after Back's place go); a state the same as the
#   newest is not kept twice
sh_note:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx + SL_i]
    mov [rbx + SL_n], rax
    test rax, rax
    jz 1f
    mov rdi, rbx
    lea rsi, [rax - 1]
    call st_at
    mov rdi, rax
    mov rsi, r12
    call st_eq
    test eax, eax
    jnz 3f
1:  cmp qword ptr [rbx + SL_n], SH_MAX
    jb 2f
    lea rdi, [rbx + SL_st]
    lea rsi, [rbx + SL_st + ST_SIZE]
    mov edx, ST_SIZE * (SH_MAX - 1)
    call memmove
    dec qword ptr [rbx + SL_n]
2:  mov rdi, rbx
    mov rsi, [rbx + SL_n]
    call st_at
    mov rdi, rax
    mov rsi, r12
    mov edx, ST_SIZE
    call memcpy
    inc qword ptr [rbx + SL_n]
3:  mov rax, [rbx + SL_n]
    mov [rbx + SL_i], rax
    EPILOGUE

# FN selhist_tick(): see the top
FN selhist_tick
    PROLOGUE
    mov rbx, [rip + g_doc]
    mov rdi, rbx
    call text_doc
    test eax, eax
    jz 9f
    mov rdi, rbx
    call fh_tick
    mov rdi, rbx
    call sh_slot
    mov r12, rax
    mov rdi, rbx
    lea rsi, [rip + sh_cur]
    call st_read
    lea rdi, [r12 + SL_last]
    lea rsi, [rip + sh_cur]
    call st_eq
    test eax, eax
    jnz 6f
    cmp qword ptr [r12 + SL_busy], 0
    jne 5f
    mov rax, [rbx + DOC_version]
    cmp rax, [r12 + SL_ver]
    jne 5f                      # typed: the caret moved with the text
    mov rdi, rbx
    lea rsi, [r12 + SL_last]
    lea rdx, [rip + sh_cur]
    call st_small
    test eax, eax
    jnz 5f
    mov rdi, r12
    lea rsi, [r12 + SL_last]
    call sh_note
5:  lea rdi, [r12 + SL_last]
    lea rsi, [rip + sh_cur]
    mov edx, ST_SIZE
    call memcpy
6:  mov qword ptr [r12 + SL_busy], 0
    mov rax, [rbx + DOC_version]
    mov [r12 + SL_ver], rax
9:  EPILOGUE

# sh_go(doc, slot): the document's selections are the slot's state at SL_i, fitted to the text now
sh_go:
    PROLOGUE 32
    mov rbx, rdi
    mov r12, rsi
    mov rdi, r12
    mov rsi, [r12 + SL_i]
    call st_at
    mov rsi, rax
    lea rdi, [rip + sh_set]
    mov edx, ST_SIZE
    call memcpy
    mov rdi, rbx
    call doc_len
    mov r13, rax
    mov r14, [rip + sh_set + ST_n]
    shl r14, 1
    xor r15d, r15d
1:  cmp r15, r14
    jae 4f
    # the line (the last one when the text is shorter now), then the column within it
    lea rax, [rip + sh_set]
    mov rsi, [rax + r15*8 + ST_pairs]
    mov rcx, rsi
    mov ecx, ecx
    mov [rsp + 8], rcx          # column
    shr rsi, 32
    mov rax, [rbx + DOC_nlines]
    dec rax
    cmp rsi, rax
    cmova rsi, rax
    mov [rsp], rsi
    mov rdi, rbx
    call doc_line_end
    mov [rsp + 16], rax
    mov rdi, rbx
    mov rsi, [rsp]
    call doc_line_start
    mov rsi, rax
    add rsi, [rsp + 8]
    mov rax, [rsp + 16]
    cmp rsi, rax
    cmova rsi, rax
2:  test rsi, rsi
    jz 3f
    cmp rsi, r13
    jae 3f
    mov [rsp], rsi
    mov rdi, rbx
    call doc_byte
    mov rsi, [rsp]
    and eax, 0xc0
    cmp eax, 0x80
    jne 3f
    dec rsi
    jmp 2b
3:  lea rax, [rip + sh_set]
    mov [rax + r15*8 + ST_pairs], rsi
    inc r15
    jmp 1b
4:  cmp qword ptr [rip + sh_set + ST_n], 0
    je 9f
    mov rdi, rbx
    lea rsi, [rip + sh_set + ST_pairs]
    mov rdx, [rip + sh_set + ST_n]
    call doc_selections_set
    test eax, eax
    jz 9f
    mov qword ptr [r12 + SL_busy], 1
    mov qword ptr [rbx + DOC_prefx], -1
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
    call ed_touch
9:  EPILOGUE

# sh_begin() -> rbx doc, r12 slot, sh_cur its selections now; eax 0 when no text file is shown
#   (called with the caller's frame: a macro, not a function)
.macro SH_BEGIN
    mov rbx, [rip + g_doc]
    mov rdi, rbx
    call text_doc
    test eax, eax
    jz 9f
    mov rdi, rbx
    call sh_slot
    mov r12, rax
    mov rdi, rbx
    lea rsi, [rip + sh_cur]
    call st_read
.endm

FN cmd_selection_back
    PROLOGUE
    SH_BEGIN
    mov rax, [r12 + SL_i]
    cmp rax, [r12 + SL_n]
    jb 3f
    # at the present: it becomes the newest state, for Forward to come back to
    mov rdi, r12
    lea rsi, [rip + sh_cur]
    call sh_note
    mov rax, [r12 + SL_n]
    dec rax
    mov [r12 + SL_i], rax
    jmp 4f
3:  mov rdi, r12                # the state Back leaves is where the selections are now
    mov rsi, rax
    call st_at
    mov rdi, rax
    lea rsi, [rip + sh_cur]
    mov edx, ST_SIZE
    call memcpy
4:  mov rax, [r12 + SL_i]
    test rax, rax
    jz 8f
    dec rax
    mov [r12 + SL_i], rax
    mov rdi, rbx
    mov rsi, r12
    call sh_go
    jmp 9f
8:  lea rdi, [rip + .Lno_back]
    call app_toast
9:  EPILOGUE

FN cmd_selection_forward
    PROLOGUE
    SH_BEGIN
    mov rax, [r12 + SL_i]
    inc rax
    cmp rax, [r12 + SL_n]
    jae 8f
    mov rdi, r12
    mov rsi, [r12 + SL_i]
    call st_at
    mov rdi, rax
    lea rsi, [rip + sh_cur]
    mov edx, ST_SIZE
    call memcpy
    inc qword ptr [r12 + SL_i]
    mov rdi, rbx
    mov rsi, r12
    call sh_go
    jmp 9f
8:  lea rdi, [rip + .Lno_forward]
    call app_toast
9:  EPILOGUE

# ---------------- files ----------------

# fh_truncate(n): the files from n on are gone
fh_truncate:
    PROLOGUE
    mov r12, rdi
1:  mov rax, [rip + fh_n]
    cmp rax, r12
    jbe 9f
    dec rax
    mov [rip + fh_n], rax
    lea rbx, [rip + fh_paths]
    lea rbx, [rbx + rax*8]
    mov rdi, [rbx]
    call mem_free
    mov qword ptr [rbx], 0
    jmp 1b
9:  EPILOGUE

# fh_note(path): the newest file (the ones after Back's place go); the newest again is not kept twice
fh_note:
    PROLOGUE
    mov r12, rdi
    mov rdi, [rip + fh_i]
    call fh_truncate
    mov rax, [rip + fh_n]
    test rax, rax
    jz 1f
    lea rcx, [rip + fh_paths]
    mov rdi, [rcx + rax*8 - 8]
    mov rsi, r12
    call cstr_same
    test eax, eax
    jnz 3f
1:  cmp qword ptr [rip + fh_n], FH_MAX
    jb 2f
    mov rdi, [rip + fh_paths]
    call mem_free
    lea rdi, [rip + fh_paths]
    lea rsi, [rdi + 8]
    mov edx, 8 * (FH_MAX - 1)
    call memmove
    dec qword ptr [rip + fh_n]
2:  mov rdi, r12
    call dup_cstr
    mov rcx, [rip + fh_n]
    lea rdx, [rip + fh_paths]
    mov [rdx + rcx*8], rax
    inc qword ptr [rip + fh_n]
3:  mov rax, [rip + fh_n]
    mov [rip + fh_i], rax
    EPILOGUE

# fh_tick(doc): the file shown is DOC's: a change of file is a step, unless Back or Forward made it
fh_tick:
    PROLOGUE
    mov r12, [rdi + DOC_path]
    test r12, r12
    jz 9f
    mov rdi, [rip + fh_last]
    test rdi, rdi
    jz 2f
    mov rsi, r12
    call cstr_same
    test eax, eax
    jnz 9f
    cmp qword ptr [rip + fh_busy], 0
    jne 1f
    mov rdi, [rip + fh_last]
    call fh_note
1:  mov rdi, [rip + fh_last]
    call mem_free
2:  mov qword ptr [rip + fh_busy], 0
    mov rdi, r12
    call dup_cstr
    mov [rip + fh_last], rax
9:  EPILOGUE

# fh_go(): the file at fh_i, in its tab (opened again when it was closed)
fh_go:
    PROLOGUE
    lea rax, [rip + fh_paths]
    mov rcx, [rip + fh_i]
    mov rbx, [rax + rcx*8]
    mov rdi, [rip + fh_last]
    test rdi, rdi
    jz 1f
    mov rsi, rbx
    call cstr_same
    test eax, eax
    jnz 2f                      # already shown: nothing changes, so nothing to leave out
1:  mov qword ptr [rip + fh_busy], 1
2:  mov rdi, rbx
    call app_open_file
    test rax, rax
    jns 3f
    mov qword ptr [rip + fh_busy], 0
    jmp 9f
3:  mov dword ptr [rip + g_focus], FOCUS_EDITOR
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# fh_here(): the file Back or Forward leaves is the one shown now
fh_here:
    PROLOGUE
    mov rbx, [rip + fh_last]
    test rbx, rbx
    jz 9f
    lea r12, [rip + fh_paths]
    mov rax, [rip + fh_i]
    lea r12, [r12 + rax*8]
    mov rdi, [r12]
    call mem_free
    mov rdi, rbx
    call dup_cstr
    mov [r12], rax
9:  EPILOGUE

FN cmd_file_back
    PROLOGUE
    mov rax, [rip + fh_i]
    cmp rax, [rip + fh_n]
    jb 3f
    mov rdi, [rip + fh_last]    # at the present: the file shown becomes the newest
    test rdi, rdi
    jz 4f
    call fh_note
    mov rax, [rip + fh_n]
    dec rax
    mov [rip + fh_i], rax
    jmp 4f
3:  call fh_here
4:  mov rax, [rip + fh_i]
    test rax, rax
    jz 8f
    dec rax
    mov [rip + fh_i], rax
    call fh_go
    jmp 9f
8:  lea rdi, [rip + .Lno_file_back]
    call app_toast
9:  EPILOGUE

FN cmd_file_forward
    PROLOGUE
    mov rax, [rip + fh_i]
    inc rax
    cmp rax, [rip + fh_n]
    jae 8f
    call fh_here
    inc qword ptr [rip + fh_i]
    call fh_go
    jmp 9f
8:  lea rdi, [rip + .Lno_file_forward]
    call app_toast
9:  EPILOGUE

# ---------------- headless ----------------

# FN selhist_dump(sb): "selections I/N files I/N NAME..." for the document shown and the file history
FN selhist_dump
    PROLOGUE
    mov r15, rdi
    mov rdi, r15
    lea rsi, [rip + .Ld_sel]
    call sb_push_cstr
    mov rbx, [rip + g_doc]
    mov rdi, rbx
    call text_doc
    xor r12d, r12d
    xor r13d, r13d
    test eax, eax
    jz 1f
    mov rdi, rbx
    call sh_slot
    mov r12, [rax + SL_i]
    mov r13, [rax + SL_n]
1:  mov rdi, r15
    mov rsi, r12
    call sb_push_u64
    mov rdi, r15
    mov esi, '/'
    call sb_push_byte
    mov rdi, r15
    mov rsi, r13
    call sb_push_u64
    mov rdi, r15
    lea rsi, [rip + .Ld_files]
    call sb_push_cstr
    mov rdi, r15
    mov rsi, [rip + fh_i]
    call sb_push_u64
    mov rdi, r15
    mov esi, '/'
    call sb_push_byte
    mov rdi, r15
    mov rsi, [rip + fh_n]
    call sb_push_u64
    xor r12d, r12d
2:  cmp r12, [rip + fh_n]
    jae 3f
    mov rdi, r15
    mov esi, ' '
    call sb_push_byte
    lea rax, [rip + fh_paths]
    mov rbx, [rax + r12*8]
    mov rdi, rbx
    call strlen
    mov rdi, rbx
    mov rsi, rax
    call path_basename
    mov rdi, r15
    mov rsi, rax
    call sb_push
    inc r12
    jmp 2b
3:  mov rdi, r15
    mov esi, 10
    call sb_push_byte
    EPILOGUE

.section .rodata.str, "aMS", @progbits, 1
.Lno_back: .asciz "No earlier selection"
.Lno_forward: .asciz "No later selection"
.Lno_file_back: .asciz "No earlier file"
.Lno_file_forward: .asciz "No later file"
.Ld_sel: .asciz "selections "
.Ld_files: .asciz " files "
