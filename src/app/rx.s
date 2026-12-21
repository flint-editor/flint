# regular expressions for Find, Find in Files and its exclude field: a backtracking matcher that reads
# the pattern as it goes (nothing is compiled), on UTF-8 bytes. Syntax: literals; . (any character but
# a line feed); \d \D \w \W \s \S; \t \n \r \f \v; \ before any other character makes it literal;
# classes [abc] [a-z] [^...] with those escapes (a ] first is literal); groups ( ) and alternatives |;
# * + ? after an atom, greedy; ^ and $ at a line's start and end; \b \B word boundaries. A group repeated
# by * + ? does not backtrack into itself (it is atomic), and a group matches its first alternative
# that fits. Case is ignored for ASCII letters while rx_icase is set; with rx_oneline nothing matches a
# line feed. A pattern that is not well formed is read literally where it breaks ([ without ], ( without ),
# and a * + ? with nothing to repeat is left out.
.include "flint.inc"

.equ RX_GROUP_MAX, 128          # times a repeated group is tried back

.bss
.p2align 3
.globl rx_icase, rx_oneline, rx_base
rx_base: .quad 0                # the text's true start: ^ and \b look before the haystack to it; 0: the haystack's
rx_end: .quad 0                 # the haystack's end
rx_icase: .long 0
rx_oneline: .long 0

.text

# FN rx_search(hay, hlen, pat, plen) -> rax the first match's index or -1, rdx its length (a match is
#   at least one byte long); rx_base is cleared after
FN rx_search
    PROLOGUE 16
    mov r12, rdi
    lea r13, [rdi + rsi]
    mov [rip + rx_end], r13
    mov r14, rdx
    lea r15, [rdx + rcx]
    mov rax, [rip + rx_base]
    test rax, rax
    jz 1f
    cmp rax, r12
    jbe 2f
1:  mov [rip + rx_base], r12
2:  mov qword ptr [rsp], -1     # a first byte every match starts with, or -1
    test rcx, rcx
    jz .Lrs_none
    # a plain first character, not repeated, no alternatives anywhere: only where it is
    xor ecx, ecx
3:  lea rax, [r14 + rcx]
    cmp rax, r15
    jae 4f
    cmp byte ptr [rax], '|'
    je .Lrs_scan
    inc rcx
    jmp 3b
4:  movzx edi, byte ptr [r14]
    call rx_special
    test eax, eax
    jnz .Lrs_scan
    lea rax, [r14 + 1]
    cmp rax, r15
    jae 5f
    movzx eax, byte ptr [r14 + 1]
    cmp eax, '*'
    je .Lrs_scan
    cmp eax, '?'
    je .Lrs_scan
5:  movzx edi, byte ptr [r14]
    call rx_fold
    mov [rsp], rax
.Lrs_scan:
    mov rbx, r12
.Lrs_at:
    cmp rbx, r13
    jae .Lrs_none
    cmp rbx, r12                # not inside a character
    je 6f
    movzx eax, byte ptr [rbx]
    and eax, 0xc0
    cmp eax, 0x80
    je .Lrs_next
6:  mov rax, [rsp]
    test rax, rax
    js 7f
    movzx edi, byte ptr [rbx]
    call rx_fold
    cmp rax, [rsp]
    jne .Lrs_next
7:  mov rdi, rbx
    mov rsi, r14
    mov rdx, r15
    call rx_alt
    cmp rax, rbx
    ja .Lrs_found
.Lrs_next:
    inc rbx
    jmp .Lrs_at
.Lrs_found:
    mov rdx, rax
    sub rdx, rbx
    mov rax, rbx
    sub rax, r12
    jmp 9f
.Lrs_none:
    mov rax, -1
    xor edx, edx
9:  mov qword ptr [rip + rx_base], 0
    EPILOGUE

# rx_special(c) -> eax 1 for a byte with a meaning of its own
rx_special:
    lea rcx, [rip + .Lspecial]
1:  movzx eax, byte ptr [rcx]
    test eax, eax
    jz 9f
    cmp eax, edi
    je 8f
    inc rcx
    jmp 1b
8:  mov eax, 1
    ret
9:  xor eax, eax
    ret

# rx_fold(c) -> rax: an ASCII capital as its small letter while case is ignored (keeps all but rax, r11)
rx_fold:
    mov eax, edi
    cmp dword ptr [rip + rx_icase], 0
    je 9f
    lea r11d, [rax - 'A']
    cmp r11d, 25
    ja 9f
    add eax, 32
9:  ret

# rx_word(c) -> eax 1 for a letter, digit, _ or a byte of a non-ASCII character
rx_word:
    mov eax, 1
    cmp edi, 0x80
    jae 9f
    cmp edi, '_'
    je 9f
    lea ecx, [rdi - '0']
    cmp ecx, 9
    jbe 9f
    mov ecx, edi
    or ecx, 0x20
    sub ecx, 'a'
    cmp ecx, 25
    jbe 9f
    xor eax, eax
9:  ret

# rx_esc_lit(c) -> eax the byte \c stands for
rx_esc_lit:
    mov eax, 9
    cmp edi, 't'
    je 9f
    mov eax, 10
    cmp edi, 'n'
    je 9f
    mov eax, 13
    cmp edi, 'r'
    je 9f
    mov eax, 12
    cmp edi, 'f'
    je 9f
    mov eax, 11
    cmp edi, 'v'
    je 9f
    mov eax, edi
9:  ret

# rx_esc_class(c, byte) -> eax -1 when \c is not a class, else 1 when the byte is in it (\D \W \S
#   the opposite of \d \w \s)
rx_esc_class:
    push rbx
    mov ebx, esi
    xor edx, edx
    cmp edi, 'a'
    jae 1f
    mov edx, 1
1:  mov eax, edi
    or eax, 0x20
    cmp eax, 'd'
    je .Lec_d
    cmp eax, 'w'
    je .Lec_w
    cmp eax, 's'
    je .Lec_s
    mov eax, -1
    pop rbx
    ret
.Lec_d:
    xor eax, eax
    lea ecx, [rbx - '0']
    cmp ecx, 9
    ja .Lec_ret
    mov eax, 1
    jmp .Lec_ret
.Lec_w:
    push rdx
    mov edi, ebx
    call rx_word
    pop rdx
    jmp .Lec_ret
.Lec_s:
    mov eax, 1
    cmp ebx, ' '
    je .Lec_ret
    lea ecx, [rbx - 9]
    cmp ecx, 4
    jbe .Lec_ret
    xor eax, eax
.Lec_ret:
    xor eax, edx
    pop rbx
    ret

# rx_class_end(p at '[', pend) -> rax its ], or 0 when it has none (uses rax, rcx)
rx_class_end:
    lea rax, [rdi + 1]
    cmp rax, rsi
    jae 8f
    cmp byte ptr [rax], '^'
    jne 1f
    inc rax
1:  cmp rax, rsi
    jae 8f
    cmp byte ptr [rax], ']'
    jne 2f
    inc rax                     # a ] first is literal
2:  cmp rax, rsi
    jae 8f
    movzx ecx, byte ptr [rax]
    cmp ecx, ']'
    je 9f
    cmp ecx, '\\'
    jne 3f
    inc rax
3:  inc rax
    jmp 2b
8:  xor eax, eax
9:  ret

# rx_atom_len(p, pend) -> rax the bytes of the atom at p: \c, a class, a group, else one
rx_atom_len:
    movzx eax, byte ptr [rdi]
    cmp eax, '\\'
    jne 1f
    lea rax, [rdi + 1]
    cmp rax, rsi
    jae 7f
    mov eax, 2
    ret
1:  cmp eax, '['
    jne 2f
    call rx_class_end
    test rax, rax
    jz 7f
    sub rax, rdi
    inc rax
    ret
2:  cmp eax, '('
    jne 7f
    lea rdx, [rdi + 1]
    mov r8d, 1                  # depth
3:  cmp rdx, rsi
    jae 7f
    movzx ecx, byte ptr [rdx]
    cmp ecx, '\\'
    jne 4f
    add rdx, 2
    jmp 3b
4:  cmp ecx, '['
    jne 5f
    push rdi
    mov rdi, rdx
    call rx_class_end
    pop rdi
    test rax, rax
    jz 41f
    lea rdx, [rax + 1]
    jmp 3b
41: inc rdx
    jmp 3b
5:  cmp ecx, '('
    jne 6f
    inc r8d
    inc rdx
    jmp 3b
6:  cmp ecx, ')'
    jne 61f
    dec r8d
    jz 62f
61: inc rdx
    jmp 3b
62: mov rax, rdx
    sub rax, rdi
    inc rax
    ret
7:  mov eax, 1
    ret

# rx_alt(s, p, pend) -> rax where the first alternative of p..pend that matches at s ends, or 0
rx_alt:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi                # this alternative's start
    mov r13, rdx
    mov r14, rsi                # the scan
    xor r15d, r15d              # group depth
1:  cmp r14, r13
    jae 5f
    movzx eax, byte ptr [r14]
    cmp eax, '\\'
    jne 2f
    add r14, 2
    cmp r14, r13
    jbe 1b
    mov r14, r13
    jmp 1b
2:  cmp eax, '['
    jne 3f
    mov rdi, r14
    mov rsi, r13
    call rx_class_end
    test rax, rax
    jz 4f
    lea r14, [rax + 1]
    jmp 1b
3:  cmp eax, '('
    jne 31f
    inc r15d
    jmp 4f
31: cmp eax, ')'
    jne 32f
    test r15d, r15d
    jz 4f
    dec r15d
    jmp 4f
32: cmp eax, '|'
    jne 4f
    test r15d, r15d
    jz 5f
4:  inc r14
    jmp 1b
5:  mov rdi, rbx
    mov rsi, r12
    mov rdx, r14
    call rx_seq
    test rax, rax
    jnz 9f
    cmp r14, r13
    jae 9f
    inc r14
    mov r12, r14
    jmp 1b
9:  EPILOGUE

# rx_boundary(s) -> eax 1 between a word character and another
rx_boundary:
    push rbx
    mov rbx, rdi
    xor edx, edx
    cmp rbx, [rip + rx_base]
    jbe 1f
    movzx edi, byte ptr [rbx - 1]
    call rx_word
    mov edx, eax
1:  xor eax, eax
    cmp rbx, [rip + rx_end]
    jae 2f
    push rdx
    movzx edi, byte ptr [rbx]
    call rx_word
    pop rdx
2:  xor eax, edx
    pop rbx
    ret

# rx_seq(s, p, pend) -> rax where p..pend (one alternative) matching at s ends, or 0
rx_seq:
    PROLOGUE 32 + 8 * RX_GROUP_MAX  # [rsp] times, [rsp+8] least, [rsp+16] most, [rsp+24] the rest, then a group's starts
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
.Lsq_top:
    cmp r12, r13
    jae .Lsq_end
    movzx eax, byte ptr [r12]
    cmp eax, '*'                # a * + ? with nothing before it to repeat is left out: *test.go
    je 0f                       # reads as test.go (a glob's habit; a match may start anywhere)
    cmp eax, '+'
    je 0f
    cmp eax, '?'
    jne 1f
0:  inc r12
    jmp .Lsq_top
1:  cmp eax, '^'
    jne 1f
    cmp rbx, [rip + rx_base]
    jbe 11f
    cmp byte ptr [rbx - 1], 10
    jne .Lsq_fail
11: inc r12
    jmp .Lsq_top
1:  cmp eax, '$'
    jne 2f
    cmp rbx, [rip + rx_end]
    jae 11b
    cmp byte ptr [rbx], 10
    je 11b
    jmp .Lsq_fail
2:  cmp eax, '\\'
    jne 3f
    lea rcx, [r12 + 1]
    cmp rcx, r13
    jae 3f
    movzx ecx, byte ptr [rcx]
    cmp ecx, 'b'
    je 21f
    cmp ecx, 'B'
    jne 3f
21: mov rdi, rbx
    call rx_boundary
    cmp byte ptr [r12 + 1], 'B'
    jne 22f
    xor eax, 1
22: test eax, eax
    jz .Lsq_fail
    add r12, 2
    jmp .Lsq_top
3:  mov rdi, r12
    mov rsi, r13
    call rx_atom_len
    lea r14, [r12 + rax]        # after the atom
    xor ecx, ecx
    cmp r14, r13
    jae 4f
    movzx ecx, byte ptr [r14]
4:  mov qword ptr [rsp + 8], 0
    mov qword ptr [rsp + 16], -1
    cmp ecx, '*'
    je .Lsq_rep
    cmp ecx, '+'
    jne 41f
    mov qword ptr [rsp + 8], 1
    jmp .Lsq_rep
41: cmp ecx, '?'
    jne .Lsq_once
    mov qword ptr [rsp + 16], 1
.Lsq_rep:
    inc r14                     # past the quantifier
    mov [rsp + 24], r14
    mov qword ptr [rsp], 0
    mov r15, rbx                # where the repeats got to
    cmp byte ptr [r12], '('
    jne 5f
    mov rax, r14
    sub rax, r12
    cmp rax, 3
    jae .Lsq_grp
    # one character repeated: as often as it matches, then one fewer at a time
5:  mov rax, [rsp]
    cmp rax, [rsp + 16]
    jae 6f
    cmp r15, [rip + rx_end]
    jae 6f
    mov rdi, r15
    mov rsi, r12
    mov rdx, r13
    call rx_one
    test rax, rax
    jz 6f
    add r15, rax
    inc qword ptr [rsp]
    jmp 5b
6:  mov rax, [rsp]
    cmp rax, [rsp + 8]
    jb .Lsq_fail
    mov rdi, r15
    mov rsi, [rsp + 24]
    mov rdx, r13
    call rx_seq
    test rax, rax
    jnz .Lsq_ret
    cmp qword ptr [rsp], 0
    je .Lsq_fail
    dec qword ptr [rsp]
7:  dec r15
    cmp r15, rbx
    jbe 6b
    movzx eax, byte ptr [r15]
    and eax, 0xc0
    cmp eax, 0x80
    je 7b
    jmp 6b
.Lsq_grp:
    # a group repeated: as many times as it matches (each time its first way), then fewer
51: mov rax, [rsp]
    cmp rax, [rsp + 16]
    jae 61f
    cmp rax, RX_GROUP_MAX
    jae 61f
    mov [rsp + 32 + rax*8], r15
    mov rdi, r15
    lea rsi, [r12 + 1]
    lea rdx, [r14 - 2]
    call rx_alt
    test rax, rax
    jz 61f
    cmp rax, r15
    je 61f                      # an empty match ends it
    mov r15, rax
    inc qword ptr [rsp]
    jmp 51b
61: mov rax, [rsp]
    cmp rax, [rsp + 8]
    jb .Lsq_fail
    mov rdi, r15
    mov rsi, [rsp + 24]
    mov rdx, r13
    call rx_seq
    test rax, rax
    jnz .Lsq_ret
    mov rax, [rsp]
    test rax, rax
    jz .Lsq_fail
    dec rax
    mov [rsp], rax
    mov r15, [rsp + 32 + rax*8]
    jmp 61b
.Lsq_once:
    cmp byte ptr [r12], '('
    jne 8f
    mov rax, r14
    sub rax, r12
    cmp rax, 2
    jb 8f
    mov rdi, rbx
    lea rsi, [r12 + 1]
    lea rdx, [r14 - 1]
    call rx_alt
    test rax, rax
    jz .Lsq_fail
    mov rbx, rax
    mov r12, r14
    jmp .Lsq_top
8:  cmp rbx, [rip + rx_end]
    jae .Lsq_fail
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call rx_one
    test rax, rax
    jz .Lsq_fail
    add rbx, rax
    mov r12, r14
    jmp .Lsq_top
.Lsq_end:
    mov rax, rbx
    jmp .Lsq_ret
.Lsq_fail:
    xor eax, eax
.Lsq_ret:
    EPILOGUE

# rx_one(s, p, pend) -> rax the bytes the one-character atom at p matches at s, or 0
rx_one:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r15, rdx
    movzx r13d, byte ptr [rbx]  # the byte
    cmp r13d, 10
    jne 0f
    cmp dword ptr [rip + rx_oneline], 0
    jne .Lo_no
0:  mov r14d, 1                 # the character's width
    cmp r13d, 0xc0
    jb 1f
    mov r14d, 2
    cmp r13d, 0xe0
    jb 1f
    mov r14d, 3
    cmp r13d, 0xf0
    jb 1f
    mov r14d, 4
1:  mov rax, [rip + rx_end]
    sub rax, rbx
    cmp r14, rax
    jbe 2f
    mov r14, rax
2:  movzx eax, byte ptr [r12]
    cmp eax, '.'
    jne 3f
    cmp r13d, 10
    je .Lo_no
    jmp .Lo_char
3:  cmp eax, '['
    jne 4f
    mov rdi, r12
    mov rsi, r15
    call rx_class_end
    test rax, rax
    jz .Lo_litb
    mov rdi, r12
    mov esi, r13d
    call rx_class
    xor eax, edx
    test eax, eax
    jz .Lo_no
    jmp .Lo_char
4:  cmp eax, '\\'
    jne .Lo_lit
    lea rcx, [r12 + 1]
    cmp rcx, r15
    jae .Lo_lit
    movzx edi, byte ptr [r12 + 1]
    mov esi, r13d
    call rx_esc_class
    cmp eax, -1
    je 5f
    test eax, eax
    jz .Lo_no
    jmp .Lo_char
5:  movzx edi, byte ptr [r12 + 1]
    call rx_esc_lit
    mov ecx, eax
    jmp .Lo_cmp
.Lo_litb:
    mov eax, '['
.Lo_lit:
    mov ecx, eax
.Lo_cmp:
    mov edi, r13d
    call rx_fold
    mov r8, rax
    mov edi, ecx
    call rx_fold
    cmp rax, r8
    jne .Lo_no
    mov eax, 1
    EPILOGUE
.Lo_char:
    mov rax, r14
    EPILOGUE
.Lo_no:
    xor eax, eax
    EPILOGUE

# rx_class(p at '[', byte) -> eax 1 when the byte is in the class's items, edx 1 for [^...]
rx_class:
    PROLOGUE 16
    mov r12d, esi
    xor r13d, r13d
    lea r14, [rdi + 1]
    cmp byte ptr [r14], '^'
    jne 1f
    mov r13d, 1
    inc r14
1:  mov r15d, 1                 # the first item: a ] is literal
    mov dword ptr [rsp], 0
2:  movzx eax, byte ptr [r14]
    cmp eax, ']'
    jne 3f
    test r15d, r15d
    jz .Lc_done
3:  xor r15d, r15d
    cmp eax, '\\'
    jne 4f
    movzx edi, byte ptr [r14 + 1]
    mov esi, r12d
    call rx_esc_class
    cmp eax, -1
    je 31f
    add r14, 2
    test eax, eax
    jz 2b
    mov dword ptr [rsp], 1
    jmp 2b
31: movzx edi, byte ptr [r14 + 1]
    call rx_esc_lit
    add r14, 2
    jmp 5f
4:  inc r14
5:  mov [rsp + 4], eax          # low
    mov [rsp + 8], eax          # high
    cmp byte ptr [r14], '-'
    jne 6f
    movzx eax, byte ptr [r14 + 1]
    cmp eax, ']'
    je 6f
    cmp eax, '\\'
    jne 51f
    movzx edi, byte ptr [r14 + 2]
    call rx_esc_lit
    add r14, 3
    jmp 52f
51: add r14, 2
52: mov [rsp + 8], eax
6:  mov eax, r12d
    cmp eax, [rsp + 4]
    jb 61f
    cmp eax, [rsp + 8]
    jbe 63f
61: cmp dword ptr [rip + rx_icase], 0
    je 2b
    mov eax, r12d
    lea ecx, [rax - 'A']
    cmp ecx, 25
    jbe 62f
    lea ecx, [rax - 'a']
    cmp ecx, 25
    ja 2b
62: xor eax, 0x20
    cmp eax, [rsp + 4]
    jb 2b
    cmp eax, [rsp + 8]
    ja 2b
63: mov dword ptr [rsp], 1
    jmp 2b
.Lc_done:
    mov eax, [rsp]
    mov edx, r13d
    EPILOGUE

.section .rodata
.Lspecial: .asciz "\\.[]()|*+?^$"
