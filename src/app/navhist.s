# navigation history: Go Back and Go Forward return to the places the cursor jumped from, as VS Code's
# and IntelliJ's Back and Forward do. A place is noted when the editor shows another file (a tab
# switch, a file opened) and before a jump inside one (Go to Definition, a reference, a symbol, Go to
# Line). Places are a file, a line and a byte column, so edits above them move them only a little.
#
#   nav_note(doc)          the place of DOC's cursor, before the editor goes elsewhere
#   nav_note_current()     nav_note of the document shown
#   cmd_navigate_back / cmd_navigate_forward
.include "flint.inc"

.equ NAV_MAX, 50

STRUCT
F NV_path, 8                    # owned
F NV_line, 8
F NV_col, 8                     # bytes from the line's start
ENDSTRUCT NV_SIZE

.bss
.p2align 3
nav: .zero NV_SIZE * NAV_MAX    # the oldest first
nav_n: .quad 0
nav_i: .quad 0                  # nav_n: at the present; below it, at that entry (after Back)
nav_busy: .quad 0               # while Back or Forward moves, what they open is not a new place

.text

# nav_place(doc) -> rax path cstr or 0, rdx line, rcx col: a text file's cursor
nav_place:
    PROLOGUE
    mov rbx, rdi
    test rbx, rbx
    jz 8f
    cmp qword ptr [rbx + DOC_img], 0
    jne 8f
    cmp qword ptr [rbx + DOC_diff], 0
    jne 8f
    mov r12, [rbx + DOC_path]
    test r12, r12
    jz 8f
    mov rdi, rbx
    mov rsi, [rbx + DOC_cur]
    call doc_line_of
    mov r13, rax
    mov rdi, rbx
    mov rsi, r13
    call doc_line_start
    mov rcx, [rbx + DOC_cur]
    sub rcx, rax
    mov rdx, r13
    mov rax, r12
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# nav_same(entry, path, line) -> eax 1 when the entry is that file's line
nav_same:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    xor eax, eax
    cmp [rbx + NV_line], rdx
    jne 9f
    mov rdi, r12
    call strlen
    mov rdi, r12
    mov rsi, rax
    mov rdx, [rbx + NV_path]
    call str_eq_cstr
9:  EPILOGUE

# nav_entry(i) -> rax &nav[i]
nav_entry:
    imul rax, rdi, NV_SIZE
    lea rcx, [rip + nav]
    add rax, rcx
    ret

# nav_set(entry, path, line, col): the entry is that place (its old path freed)
nav_set:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov rdi, [rbx + NV_path]
    call mem_free
    mov rdi, r12
    call dup_cstr
    mov [rbx + NV_path], rax
    mov [rbx + NV_line], r13
    mov [rbx + NV_col], r14
    EPILOGUE

# nav_truncate(n): the entries from n on are gone
nav_truncate:
    PROLOGUE
    mov r12, rdi
1:  mov rax, [rip + nav_n]
    cmp rax, r12
    jbe 9f
    dec rax
    mov [rip + nav_n], rax
    mov rdi, rax
    call nav_entry
    mov rbx, rax
    mov rdi, [rbx + NV_path]
    call mem_free
    mov qword ptr [rbx + NV_path], 0
    jmp 1b
9:  EPILOGUE

# nav_append(path, line, col): a new newest entry; the oldest goes when there are NAV_MAX
nav_append:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    cmp qword ptr [rip + nav_n], NAV_MAX
    jb 2f
    lea rbx, [rip + nav]
    mov rdi, [rbx + NV_path]
    call mem_free
    lea rdi, [rip + nav]
    lea rsi, [rdi + NV_SIZE]
    mov edx, NV_SIZE * (NAV_MAX - 1)
    call memmove
    mov rdi, NAV_MAX - 1
    call nav_entry
    mov qword ptr [rax + NV_path], 0
    dec qword ptr [rip + nav_n]
2:  mov rdi, [rip + nav_n]
    call nav_entry
    mov rdi, rax
    mov rsi, r12
    mov rdx, r13
    mov rcx, r14
    call nav_set
    inc qword ptr [rip + nav_n]
    EPILOGUE

# nav_note(doc): see the top. The places after the one Back reached are gone, as in a browser; the
#   same line twice in a row is one place.
FN nav_note
    PROLOGUE
    cmp qword ptr [rip + nav_busy], 0
    jne 9f
    call nav_place
    test rax, rax
    jz 9f
    mov r12, rax
    mov r13, rdx
    mov r14, rcx
    mov rdi, [rip + nav_i]
    call nav_truncate
    mov rax, [rip + nav_n]
    test rax, rax
    jz 1f
    lea rdi, [rax - 1]
    call nav_entry
    mov rbx, rax
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call nav_same
    test eax, eax
    jz 1f
    mov [rbx + NV_col], r14
    jmp 2f
1:  mov rdi, r12
    mov rsi, r13
    mov rdx, r14
    call nav_append
2:  mov rax, [rip + nav_n]
    mov [rip + nav_i], rax
9:  EPILOGUE

FN nav_note_current
    mov rdi, [rip + g_doc]
    jmp nav_note

# nav_switched(old doc): the editor shows another document than OLD: OLD's place is noted while it
#   still has a tab (a closed one may be freed already)
FN nav_switched
    PROLOGUE
    mov rbx, rdi
    test rbx, rbx
    jz 9f
    cmp rbx, [rip + g_doc]
    je 9f
    mov rdi, rbx
    call doc_tab
    test rax, rax
    js 9f
    mov rdi, rbx
    call nav_note
9:  EPILOGUE

# nav_go(i): the editor at entry i, its line in the middle when it was out of view
nav_go:
    PROLOGUE
    call nav_entry
    mov rbx, rax
    mov qword ptr [rip + nav_busy], 1
    mov rdi, [rbx + NV_path]
    call app_open_file
    test rax, rax
    js 8f
    mov rdi, rax
    call tab_at
    cmp qword ptr [rax + TAB_kind], TAB_DOC
    jne 8f
    mov r12, [rax + TAB_doc]
    test r12, r12
    jz 8f
    # the line (the last one when the file is shorter now), then the column within it
    mov rsi, [rbx + NV_line]
    mov rax, [r12 + DOC_nlines]
    dec rax
    cmp rsi, rax
    cmova rsi, rax
    mov r13, rsi
    lea edi, [r13 + 1]
    mov esi, 1
    call app_goto_line
    mov rdi, r12
    mov rsi, r13
    call doc_line_start
    mov r14, rax
    mov rdi, r12
    mov rsi, r13
    call doc_line_end
    mov rsi, r14
    add rsi, [rbx + NV_col]
    cmp rsi, rax
    cmova rsi, rax
    mov rdi, r12
    xor edx, edx
    call ed_set_cursor
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
    call ed_touch
    mov dword ptr [rip + g_dirty], 1
8:  mov qword ptr [rip + nav_busy], 0
    EPILOGUE

# nav_here(): the entry Back or Forward leaves is where the cursor is now (it may have moved there)
nav_here:
    PROLOGUE
    mov rax, [rip + nav_i]
    cmp rax, [rip + nav_n]
    jae 9f
    mov rdi, [rip + g_doc]
    call nav_place
    test rax, rax
    jz 9f
    mov r12, rax
    mov r13, rdx
    mov r14, rcx
    mov rdi, [rip + nav_i]
    call nav_entry
    mov rdi, rax
    mov rsi, r12
    mov rdx, r13
    mov rcx, r14
    call nav_set
9:  EPILOGUE

FN cmd_navigate_back
    PROLOGUE
    mov rax, [rip + nav_i]
    cmp rax, [rip + nav_n]
    jb 3f
    # at the present: it becomes the newest place, for Forward to come back to (a document that is not
    # a file has no place: Back goes to the newest one)
    mov rdi, [rip + g_doc]
    call nav_place
    test rax, rax
    jz 4f
    mov rdi, [rip + g_doc]
    call nav_note
    mov rax, [rip + nav_n]
    dec rax
    mov [rip + nav_i], rax
    jmp 4f
3:  call nav_here
4:  mov rdi, [rip + nav_i]
    test rdi, rdi
    jz 9f
    dec rdi
    mov [rip + nav_i], rdi
    call nav_go
9:  EPILOGUE

FN cmd_navigate_forward
    PROLOGUE
    mov rax, [rip + nav_i]
    inc rax
    cmp rax, [rip + nav_n]
    jae 9f
    call nav_here
    mov rdi, [rip + nav_i]
    inc rdi
    mov [rip + nav_i], rdi
    call nav_go
9:  EPILOGUE
