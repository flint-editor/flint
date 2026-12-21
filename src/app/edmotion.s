# Editor motions as commands, so a binding can give them any key (macOS: Option+arrows by words,
# Command+arrows to the line's ends, as JetBrains IDEs and macOS text views have them), and two
# selections that grow to what encloses the cursor: a string literal and a bracket pair.
#
#   cmd_word_left / cmd_word_right                  the cursor a word over
#   cmd_select_word_left / cmd_select_word_right    the selection a word over
#   cmd_delete_word_left / cmd_delete_word_right    the word before / after the cursor goes
#   cmd_line_start / cmd_line_end                   the cursor to the line's start (its first letter,
#                                                   then column 0) / end
#   cmd_select_line_start / cmd_select_line_end     the selection to there
#   cmd_duplicate_line_up                           the line (lines) again, the cursor on the upper copy
#   cmd_expand_to_quotes                            the string literal around the selection: its text,
#                                                   then with its quotes (' " `)
#   cmd_expand_to_brackets                          the bracket pair around it: its inside, then with
#                                                   the brackets, then the pair around that ( [ {
.include "flint.inc"

.equ EXP_SCAN_MAX, 4000000      # bytes looked at either way for a bracket or a backtick

.text

FN cmd_word_left
    mov edi, 6
    xor esi, esi
    jmp em_move
FN cmd_word_right
    mov edi, 7
    xor esi, esi
    jmp em_move
FN cmd_select_word_left
    mov edi, 6
    mov esi, 1
    jmp em_move
FN cmd_select_word_right
    mov edi, 7
    mov esi, 1
    jmp em_move
FN cmd_line_start
    mov edi, 4
    xor esi, esi
    jmp em_move
FN cmd_line_end
    mov edi, 5
    xor esi, esi
    jmp em_move
FN cmd_select_line_start
    mov edi, 4
    mov esi, 1
    jmp em_move
FN cmd_select_line_end
    mov edi, 5
    mov esi, 1
    jmp em_move

# em_move(kind, extend): ed_move with a document
em_move:
    cmp qword ptr [rip + g_doc], 0
    je 1f
    jmp ed_move
1:  ret

FN cmd_delete_word_left
    cmp qword ptr [rip + g_doc], 0
    je 1f
    mov edi, 1
    jmp ed_backspace
1:  ret

FN cmd_delete_word_right
    cmp qword ptr [rip + g_doc], 0
    je 1f
    mov edi, 1
    jmp ed_delete_fwd
1:  ret

# cmd_duplicate_line_up: Duplicate Line, the cursor and selection staying on the upper copy (the
#   lines are the same, so the copy reads as made above); several selections duplicate as Duplicate Line
FN cmd_duplicate_line_up
    PROLOGUE 16
    mov rbx, [rip + g_doc]
    test rbx, rbx
    jz 9f
    cmp qword ptr [rbx + DOC_selections], 0
    jne 8f
    mov rax, [rbx + DOC_cur]
    mov [rsp], rax
    mov rax, [rbx + DOC_anchor]
    mov [rsp + 8], rax
    call cmd_duplicate_line
    mov rbx, [rip + g_doc]
    mov rax, [rsp]
    mov [rbx + DOC_cur], rax
    mov rax, [rsp + 8]
    mov [rbx + DOC_anchor], rax
    call ed_touch
    EPILOGUE
8:  call cmd_duplicate_line
9:  EPILOGUE

# em_select(start, end): the primary selection from start to end (the cursor at the end)
em_select:
    mov rax, [rip + g_doc]
    mov [rax + DOC_anchor], rdi
    mov [rax + DOC_cur], rsi
    mov qword ptr [rax + DOC_prefx], -1
    jmp ed_touch

# em_grow(open, close) -> eax 1 when the selection was set: the pair's inside when it holds the
#   selection and is not it already, else the pair with its delimiters when that is more
#   (open: the opening delimiter's position, close: the closing one's)
em_grow:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov rdi, [rip + g_doc]
    call ed_sel
    mov r14, rax                # s
    mov r15, rdx                # e
    lea rax, [r12 + 1]
    cmp r14, rax
    jb 5f                       # starts before the inside
    cmp r15, r13
    ja 5f                       # ends after it
    cmp r14, rax
    jne 2f
    cmp r15, r13
    je 5f                       # the inside already: the whole pair
2:  lea rdi, [r12 + 1]
    mov rsi, r13
    call em_select
    mov eax, 1
    EPILOGUE
5:  cmp r14, r12                # the whole pair, when it holds the selection and is more
    jb 8f
    lea rax, [r13 + 1]
    cmp r15, rax
    ja 8f
    cmp r14, r12
    jne 6f
    cmp r15, rax
    je 8f
6:  mov rdi, r12
    lea rsi, [r13 + 1]
    call em_select
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# cmd_expand_to_quotes: the string literal the selection is in, read along its line from the line's
#   start (a backslash escapes in ' and "); a backtick string may span lines: without one on the line,
#   the backticks around the selection when an odd count of them comes before it
FN cmd_expand_to_quotes
    PROLOGUE 32
    mov rbx, [rip + g_doc]
    test rbx, rbx
    jz 9f
    mov rdi, rbx
    call ed_sel
    mov [rsp], rax              # s
    mov [rsp + 8], rdx          # e
    mov rdi, rbx
    mov rsi, rax
    call doc_line_of
    mov rdi, rbx
    mov rsi, rax
    call doc_line_start
    mov r12, rax                # p
    mov rdi, rbx
    mov rsi, [rsp + 8]
    call doc_line_of
    mov rdi, rbx
    mov rsi, rax
    call doc_line_end
    mov [rsp + 16], rax         # the end of the last line
    mov r13, -1                 # the open quote's position, -1 outside a string
    xor r14d, r14d              # its byte
1:  cmp r12, [rsp + 16]
    jae 5f
    mov rdi, rbx
    mov rsi, r12
    call doc_byte
    test r13, r13
    jns 3f
    cmp eax, '"'                # outside: a quote opens
    je 2f
    cmp eax, 0x27
    je 2f
    cmp eax, '`'
    jne 4f
2:  mov r13, r12
    mov r14d, eax
    jmp 4f
3:  cmp eax, '\\'               # inside: an escape, the close
    jne 31f
    cmp r14d, '`'
    je 31f
    add r12, 2
    jmp 1b
31: cmp eax, r14d
    jne 4f
    mov rdi, r13
    mov rsi, r12
    call em_grow
    test eax, eax
    jnz 9f
    mov r13, -1
4:  inc r12
    jmp 1b
5:  # a backtick string over lines: inside one when an odd count of backticks comes before s
    cmp qword ptr [rsp], EXP_SCAN_MAX
    ja 9f
    xor r12d, r12d              # p
    xor r14d, r14d              # the count
    mov r13, -1                 # the last one
51: cmp r12, [rsp]
    jae 52f
    mov rdi, rbx
    mov rsi, r12
    call doc_byte
    cmp eax, '`'
    jne 53f
    inc r14d
    mov r13, r12
53: inc r12
    jmp 51b
52: test r14d, 1
    jz 9f
    mov r12, r13                # the opener
    mov rdi, rbx
    call doc_len
    mov r15, rax
    mov r13, [rsp + 8]
7:  xor ecx, ecx
71: cmp r13, r15
    jae 9f
    cmp ecx, EXP_SCAN_MAX
    jae 9f
    mov [rsp + 24], ecx
    mov rdi, rbx
    mov rsi, r13
    call doc_byte
    mov ecx, [rsp + 24]
    cmp eax, '`'
    je 8f
    inc r13
    inc ecx
    jmp 71b
8:  mov rdi, r12
    mov rsi, r13
    call em_grow
9:  EPILOGUE

# cmd_expand_to_brackets: the nearest ( [ { before the selection with no pair closed in between, and
#   the bracket that closes it after the selection
FN cmd_expand_to_brackets
    PROLOGUE 32
    mov rbx, [rip + g_doc]
    test rbx, rbx
    jz 9f
    mov rdi, rbx
    call ed_sel
    mov [rsp], rax              # s
    mov [rsp + 8], rdx          # e
    mov r12, rax                # back from s
    xor r13d, r13d              # depth
    xor r14d, r14d              # bytes looked at
1:  test r12, r12
    jz 9f
    cmp r14d, EXP_SCAN_MAX
    jae 9f
    dec r12
    inc r14d
    mov rdi, rbx
    mov rsi, r12
    call doc_byte
    mov edi, eax
    call em_bracket
    test eax, eax
    jz 1b
    js 2f
    inc r13d                    # a closer: one more pair to pass
    jmp 1b
2:  test r13d, r13d             # an opener
    jz 3f
    dec r13d
    jmp 1b
3:  mov rdi, rbx
    call doc_len
    mov r15, rax
    mov [rsp + 16], r12         # the opener
    mov r12, [rsp + 8]          # on from e
    xor r13d, r13d
    xor r14d, r14d
4:  cmp r12, r15
    jae 9f
    cmp r14d, EXP_SCAN_MAX
    jae 9f
    mov rdi, rbx
    mov rsi, r12
    call doc_byte
    mov edi, eax
    call em_bracket
    test eax, eax
    jz 6f
    js 5f
    test r13d, r13d             # a closer
    jz 7f
    dec r13d
    jmp 6f
5:  inc r13d                    # an opener
6:  inc r12
    inc r14d
    jmp 4b
7:  mov rdi, [rsp + 16]
    mov rsi, r12
    call em_grow
9:  EPILOGUE

# em_bracket(byte) -> eax -1 an opener ( [ {, 1 a closer ) ] }, 0 neither
em_bracket:
    mov eax, -1
    cmp edi, '('
    je 9f
    cmp edi, '['
    je 9f
    cmp edi, '{'
    je 9f
    mov eax, 1
    cmp edi, ')'
    je 9f
    cmp edi, ']'
    je 9f
    cmp edi, '}'
    je 9f
    xor eax, eax
9:  ret
