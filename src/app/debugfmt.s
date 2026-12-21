# Format Logs (the Debug Console's button, [debug] console_format): a line of the program's output
# that is structured is shown for reading instead of as it came, a row for each field: its name,
# then its value, the values in one column, and a dashed row under the line's last.
#   a JSON object            its members: the key, then the value (a string without its quotes,
#                            anything else as written)
#   key=value key2="v w"     logfmt: its pairs; words that are no pair keep a row together
#   tab separated values     its fields, named by the header: the first such line (and any with
#   comma separated values   another number of fields), which stays as it is. Commas: two or more,
#                            none followed by a space outside quotes (prose)
# A line that is none of these stays as it is.
#
#   dfmt_line(LG*, ptr, len, sgr) -> eax 1 when the line went into the log formatted (sgr: its
#                            category's SGR color, 0 the default), 0 when it is for the caller
#   dfmt_reset()             no header (the console emptied, Format Logs turned on)
#   dfmt_grew() -> eax       0: rows made before never need making again
.include "flint.inc"

.equ FM_KEYW, 24                # a key column is at most this wide

.bss
.p2align 3
fm_line: .zero SB_SIZE          # the row being made
fk_ptr: .quad 0                 # the key and the value last read
fk_len: .quad 0
fv_ptr: .quad 0
fv_len: .quad 0
fm_keyw: .long 0                # the widest key of the line
fm_n: .long 0                   # its pairs; the column being made
fm_words: .long 0
fm_delim: .long 0
fm_last: .long 0
fm_pad: .long 0
fm_hn: .long 0                  # the header's fields (0: none yet), its delimiter and widest field
fm_hdelim: .long 0
fm_hkeyw: .long 0
.p2align 3
fm_hdr: .zero SB_SIZE           # the header line
fh_cur: .quad 0                 # where its next field starts, and its end
fh_end: .quad 0
fs_cur: .quad 0                 # the line's, while the header's field is read
fs_end: .quad 0

.text

FN dfmt_reset
    mov dword ptr [rip + fm_hn], 0
    ret

# dfmt_grew() -> eax 1 once after a column widened: the rows made before want making again
FN dfmt_grew
    xor eax, eax
    ret

FN dfmt_line
    PROLOGUE
    mov rbx, rdi
    mov r14, rsi
    lea r13, [rsi + rdx]
    mov r15d, ecx
1:  cmp r14, r13                # without the spaces around it
    jae .Lno
    cmp byte ptr [r14], ' '
    jne 2f
    inc r14
    jmp 1b
2:  cmp byte ptr [r13 - 1], ' '
    jne 3f
    dec r13
    cmp r14, r13
    jb 2b
    jmp .Lno
3:  cmp byte ptr [r14], '{'
    jne .Llogfmt
    # a JSON object: read once to know it is one and its widest key, then a row for each member
    cmp byte ptr [r13 - 1], '}'
    jne .Lno
    lea r12, [r14 + 1]
    mov dword ptr [rip + fm_keyw], 0
    mov dword ptr [rip + fm_n], 0
4:  call fj_next
    test eax, eax
    js .Lno
    jz 5f
    inc dword ptr [rip + fm_n]
    mov rax, [rip + fk_len]
    cmp eax, [rip + fm_keyw]
    jle 4b
    mov [rip + fm_keyw], eax
    jmp 4b
5:  cmp dword ptr [rip + fm_n], 0
    je .Lno
    call keyw_cap
    lea r12, [r14 + 1]
6:  call fj_next
    test eax, eax
    jle .Lyes
    call emit_pair
    jmp 6b

.Llogfmt:
    # key=value pairs: two or more, and no more runs of other words than pairs
    mov r12, r14
    mov dword ptr [rip + fm_keyw], 0
    mov dword ptr [rip + fm_n], 0
    mov dword ptr [rip + fm_words], 0
1:  call fl_next
    test eax, eax
    jz 2f
    cmp eax, 2
    jne 11f
    inc dword ptr [rip + fm_words]
    jmp 1b
11: inc dword ptr [rip + fm_n]
    mov rax, [rip + fk_len]
    cmp eax, [rip + fm_keyw]
    jle 1b
    mov [rip + fm_keyw], eax
    jmp 1b
2:  cmp dword ptr [rip + fm_n], 2
    jl .Lsep
    mov eax, [rip + fm_words]
    cmp eax, [rip + fm_n]
    jg .Lsep
    call keyw_cap
    mov r12, r14
3:  call fl_next
    test eax, eax
    jz .Lyes
    call emit_pair
    jmp 3b

.Lsep:
    # separated values: by tabs when it has one, else by commas
    mov dword ptr [rip + fm_delim], 9
    mov rdx, r14
    xor ecx, ecx                # commas
    xor r8d, r8d                # tabs
    xor r9d, r9d                # commas a space follows
    xor r10d, r10d              # inside quotes: a comma there is the field's
1:  cmp rdx, r13
    jae 2f
    movzx eax, byte ptr [rdx]
    inc rdx
    cmp eax, 9
    jne 10f
    inc r8d
    jmp 1b
10: cmp eax, 34
    jne 11f
    xor r10d, 1
    jmp 1b
11: cmp eax, ','
    jne 1b
    test r10d, r10d
    jnz 1b
    inc ecx
    cmp rdx, r13
    jae 1b
    cmp byte ptr [rdx], ' '
    jne 1b
    inc r9d
    jmp 1b
2:  test r8d, r8d
    jz 21f
    cmp byte ptr [r14], 9       # an indented line (a stack trace's) is no table
    je .Lno
    jmp 3f
21: cmp ecx, 2
    jl .Lno
    test r9d, r9d
    jnz .Lno
    cmp byte ptr [r14], '['
    je .Lno
    mov dword ptr [rip + fm_delim], ','
3:  mov r12, r14                # its fields, and the widest
    mov dword ptr [rip + fm_n], 0
    mov dword ptr [rip + fm_keyw], 0
4:  call fs_next
    inc dword ptr [rip + fm_n]
    mov rax, [rip + fv_len]
    cmp eax, [rip + fm_keyw]
    jle 41f
    mov [rip + fm_keyw], eax
41: cmp dword ptr [rip + fm_last], 0
    je 4b
    # the first such line, or one with another number of fields, is a header: it stays as it is,
    # and its fields name those of the lines after it
    mov eax, [rip + fm_n]
    cmp eax, [rip + fm_hn]
    jne 5f
    mov eax, [rip + fm_delim]
    cmp eax, [rip + fm_hdelim]
    je 6f
5:  mov eax, [rip + fm_n]
    mov [rip + fm_hn], eax
    mov eax, [rip + fm_delim]
    mov [rip + fm_hdelim], eax
    mov eax, [rip + fm_keyw]
    mov [rip + fm_hkeyw], eax
    lea rdi, [rip + fm_hdr]
    call sb_clear
    lea rdi, [rip + fm_hdr]
    mov rsi, r14
    mov rdx, r13
    sub rdx, r14
    call sb_push
    jmp .Lno
6:  mov eax, [rip + fm_hkeyw]   # a row for each field: the header's name for it, then the field
    mov [rip + fm_keyw], eax
    call keyw_cap
    mov rax, [rip + fm_hdr + SB_ptr]
    mov [rip + fh_cur], rax
    add rax, [rip + fm_hdr + SB_len]
    mov [rip + fh_end], rax
    mov r12, r14
7:  mov [rip + fs_cur], r12
    mov [rip + fs_end], r13
    mov r12, [rip + fh_cur]
    mov r13, [rip + fh_end]
    call fs_next
    mov [rip + fh_cur], r12
    mov rax, [rip + fv_ptr]
    mov [rip + fk_ptr], rax
    mov rax, [rip + fv_len]
    mov [rip + fk_len], rax
    mov r12, [rip + fs_cur]
    mov r13, [rip + fs_end]
    call fs_next
    call emit_pair
    cmp dword ptr [rip + fm_last], 0
    je 7b
.Lyes:
    lea rdi, [rip + fm_line]    # a dashed row under the line's rows: where they end
    call sb_clear
    call emit
    mov rdi, rbx
    call log_rule_last
    mov eax, 1
    EPILOGUE
.Lno:
    xor eax, eax
    EPILOGUE

# fs_next(): the next field of a separated line in fv (a quoted one without its quotes), r12 past
#   it and its delimiter; fm_last 1 when it was the line's last
fs_next:
    mov [rip + fv_ptr], r12
    cmp r12, r13
    jae 45f
    cmp dword ptr [rip + fm_delim], ','
    jne 43f
    cmp byte ptr [r12], 34
    jne 43f
    inc r12                     # quoted: to its closing quote ("" inside is a quote)
    mov [rip + fv_ptr], r12
41: cmp r12, r13
    jae 42f
    cmp byte ptr [r12], 34
    jne 411f
    lea rax, [r12 + 1]
    cmp rax, r13
    jae 42f
    cmp byte ptr [rax], 34
    jne 42f
    inc r12
411: inc r12
    jmp 41b
42: mov rax, r12
    sub rax, [rip + fv_ptr]
    mov [rip + fv_len], rax
421: cmp r12, r13               # past the quote, to the delimiter
    jae 46f
    movzx eax, byte ptr [r12]
    inc r12
    cmp eax, [rip + fm_delim]
    jne 421b
    jmp 47f
43: cmp r12, r13
    jae 45f
    movzx eax, byte ptr [r12]
    cmp eax, [rip + fm_delim]
    je 44f
    inc r12
    jmp 43b
44: mov rax, r12
    sub rax, [rip + fv_ptr]
    mov [rip + fv_len], rax
    inc r12
    jmp 47f
45: mov rax, r12
    sub rax, [rip + fv_ptr]
    mov [rip + fv_len], rax
46: mov dword ptr [rip + fm_last], 1
    ret
47: mov dword ptr [rip + fm_last], 0
    ret

# keyw_cap(): the key column is at most FM_KEYW wide
keyw_cap:
    cmp dword ptr [rip + fm_keyw], FM_KEYW
    jle 1f
    mov dword ptr [rip + fm_keyw], FM_KEYW
1:  ret

# fj_next() -> eax 1 with the object's next member in fk and fv (r12 moves past it), 0 at the
#   brace that ends the object and the line, -1 when it is not JSON
fj_next:
1:  cmp r12, r13
    jae .Lfj_bad
    movzx eax, byte ptr [r12]
    cmp eax, ' '
    je 11f
    cmp eax, ','
    jne 12f
11: inc r12
    jmp 1b
12: cmp eax, '}'
    je .Lfj_end
    cmp eax, 34
    jne .Lfj_bad
    inc r12
    mov [rip + fk_ptr], r12
    call fj_str
    test eax, eax
    jz .Lfj_bad
    lea rax, [r12 - 1]
    sub rax, [rip + fk_ptr]
    mov [rip + fk_len], rax
2:  cmp r12, r13                # the colon
    jae .Lfj_bad
    movzx eax, byte ptr [r12]
    cmp eax, ' '
    jne 21f
    inc r12
    jmp 2b
21: cmp eax, ':'
    jne .Lfj_bad
    inc r12
3:  cmp r12, r13
    jae .Lfj_bad
    cmp byte ptr [r12], ' '
    jne 31f
    inc r12
    jmp 3b
31: cmp byte ptr [r12], 34
    jne 4f
    inc r12                     # a string: without its quotes
    mov [rip + fv_ptr], r12
    call fj_str
    test eax, eax
    jz .Lfj_bad
    lea rax, [r12 - 1]
    sub rax, [rip + fv_ptr]
    mov [rip + fv_len], rax
    mov eax, 1
    ret
4:  mov [rip + fv_ptr], r12     # anything else: to the comma or the brace that is not inside it
    xor ecx, ecx
5:  cmp r12, r13
    jae .Lfj_bad
    movzx eax, byte ptr [r12]
    cmp eax, 34
    jne 51f
    inc r12
    call fj_str
    test eax, eax
    jz .Lfj_bad
    jmp 5b
51: cmp eax, '{'
    je 52f
    cmp eax, '['
    jne 53f
52: inc ecx
    jmp 56f
53: cmp eax, '}'
    je 54f
    cmp eax, ']'
    jne 55f
54: test ecx, ecx
    jz 6f
    dec ecx
    jmp 56f
55: cmp eax, ','
    jne 56f
    test ecx, ecx
    jz 6f
56: inc r12
    jmp 5b
6:  mov rax, r12
    sub rax, [rip + fv_ptr]
    mov [rip + fv_len], rax
    mov eax, 1
    ret
.Lfj_end:
    inc r12
    cmp r12, r13
    jne .Lfj_bad
    xor eax, eax
    ret
.Lfj_bad:
    mov eax, -1
    ret

# fj_str() -> eax 1 with r12 past the quote that closes the string r12 is inside, 0 when none does
#   (keeps rcx)
fj_str:
1:  cmp r12, r13
    jae 8f
    movzx eax, byte ptr [r12]
    inc r12
    cmp eax, 92                 # a backslash: the next byte is the string's
    jne 2f
    inc r12
    jmp 1b
2:  cmp eax, 34
    jne 1b
    mov eax, 1
    ret
8:  xor eax, eax
    ret

# fl_next() -> eax 1 with the next key=value in fk and fv (a quoted value without its quotes), 2
#   with the words up to the next pair in fv (fk empty), 0 at the line's end; r12 moves past it
fl_next:
1:  cmp r12, r13
    jae 9f
    cmp byte ptr [r12], ' '
    jne 2f
    inc r12
    jmp 1b
2:  mov [rip + fk_ptr], r12
    call fl_key
    test eax, eax
    jz 5f
    mov rax, rdx
    sub rax, [rip + fk_ptr]
    mov [rip + fk_len], rax
    lea r12, [rdx + 1]
    mov [rip + fv_ptr], r12
    cmp r12, r13
    jae 4f
    cmp byte ptr [r12], 34
    jne 3f
    inc r12
    mov [rip + fv_ptr], r12
    call fj_str
    cmp r12, r13
    jbe 21f
    mov r12, r13
21: mov rcx, r12
    test eax, eax
    jz 22f
    dec rcx
22: sub rcx, [rip + fv_ptr]
    mov [rip + fv_len], rcx
    mov eax, 1
    ret
3:  cmp r12, r13
    jae 4f
    cmp byte ptr [r12], ' '
    je 4f
    inc r12
    jmp 3b
4:  mov rax, r12
    sub rax, [rip + fv_ptr]
    mov [rip + fv_len], rax
    mov eax, 1
    ret
5:  mov qword ptr [rip + fk_len], 0
    mov [rip + fv_ptr], r12
6:  cmp r12, r13                # a word
    jae 7f
    cmp byte ptr [r12], ' '
    je 61f
    inc r12
    jmp 6b
61: mov r8, r12                 # and the next, unless it is a pair
62: cmp r12, r13
    jae 71f
    cmp byte ptr [r12], ' '
    jne 63f
    inc r12
    jmp 62b
63: call fl_key
    test eax, eax
    jz 6b
    jmp 71f
7:  mov r8, r12
71: mov r12, r8
    mov rax, r8
    sub rax, [rip + fv_ptr]
    mov [rip + fv_len], rax
    mov eax, 2
    ret
9:  xor eax, eax
    ret

# fl_key() -> eax 1 when a key (letters, digits, _ . -) and = are at r12, rdx at the = (keeps r8)
fl_key:
    mov rdx, r12
1:  cmp rdx, r13
    jae 8f
    movzx eax, byte ptr [rdx]
    cmp eax, '='
    je 5f
    cmp eax, '_'
    je 4f
    cmp eax, '.'
    je 4f
    cmp eax, '-'
    je 4f
    mov ecx, eax
    or ecx, 0x20
    sub ecx, 'a'
    cmp ecx, 25
    jbe 4f
    sub eax, '0'
    cmp eax, 9
    ja 8f
4:  inc rdx
    jmp 1b
5:  cmp rdx, r12
    je 8f
    mov eax, 1
    ret
8:  xor eax, eax
    ret

# emit_pair(): a row: the key in the theme's type color, spaces to the key column's end, the value in the line's color
emit_pair:
    sub rsp, 8
    lea rdi, [rip + fm_line]
    call sb_clear
    lea rdi, [rip + fm_line]
    lea rsi, [rip + .Lkey]
    call sb_push_cstr
    lea rdi, [rip + fm_line]
    mov rsi, [rip + fk_ptr]
    mov rdx, [rip + fk_len]
    call sb_push
    mov eax, [rip + fm_keyw]
    add eax, 2
    sub eax, [rip + fk_len]
    cmp eax, 2
    jge 1f
    mov eax, 2
1:  mov [rip + fm_pad], eax
2:  lea rdi, [rip + fm_line]
    mov esi, ' '
    call sb_push_byte
    dec dword ptr [rip + fm_pad]
    jnz 2b
    call push_color
    lea rdi, [rip + fm_line]
    mov rsi, [rip + fv_ptr]
    mov rdx, [rip + fv_len]
    call sb_push
    call emit
    add rsp, 8
    ret

# push_color(): the line's own color from here
push_color:
    sub rsp, 8
    lea rdi, [rip + fm_line]
    lea rsi, [rip + .Lcsi]
    call sb_push_cstr
    mov esi, r15d
    test esi, esi
    jnz 1f
    mov esi, 39
1:  lea rdi, [rip + fm_line]
    call sb_push_u64
    lea rdi, [rip + fm_line]
    mov esi, 'm'
    call sb_push_byte
    add rsp, 8
    ret

# emit(): the row into the log
emit:
    sub rsp, 8
    mov rdi, rbx
    xor esi, esi
    mov rdx, [rip + fm_line + SB_ptr]
    mov rcx, [rip + fm_line + SB_len]
    call log_append
    add rsp, 8
    ret

.section .rodata
.Lkey: .asciz "\033[1002m"       # SGR_SYN + C_TYPE (rlog.s)
.Lcsi: .asciz "\033["
