# The little HTML that Markdown written for GitHub carries, turned into Markdown before markdown.s parses
# it (it shows any other tag as text):
#   <a href="URL">words</a>            [words](URL)
#   <img alt="A" src="S">              ![A](S); inside an <a> its alt alone (the link's words)
#   <picture> <source> <details> <p> <div> <span> <center> <sub> <sup>, opening or closing: dropped
#   <summary>words</summary>           **words**
#   <b> <strong>  **      <i> <em>  *      <code> <kbd>  `      (those six only without attributes)
# Fenced code and code spans are copied as they are. A tag may run over line ends: as many line ends as
# it held are written before what replaces it, so a line of the result is the same line of the text
# (the preview finds a line by its number). Anything that is not one of these tags is copied.
#
#   md_html(ptr, len, SB* out)         out is appended to
.include "flint.inc"

.equ TAG_MAX, 16384             # a tag's bytes; a longer "<" is text

# the frame
.equ L_FENCE, 0                 # the open fence's character, 0 none
.equ L_FLEN, 4                  # its length
.equ L_START, 8                 # 1 while only blanks came since the line's start
.equ L_CLOSE, 12                # the tag closes
.equ L_HREF, 16                 # the open <a>'s href (0: none open), its length
.equ L_HLEN, 24
.equ L_NAME, 32                 # the tag's name, its length
.equ L_NLEN, 40
.equ L_NL, 44                   # line ends inside the tag
.equ L_ATTRS, 48                # its attributes
.equ L_END, 56                  # the position after its ">"
.equ L_AHREF, 64                # this tag's href, alt, src: pointer and length each
.equ L_AHLEN, 72
.equ L_ALT, 80
.equ L_ALTLEN, 88
.equ L_SRC, 96
.equ L_SRCLEN, 104
.equ L_AN, 112                  # the attribute being read: its name, its length
.equ L_ANLEN, 120
.equ L_SIZE, 128

.section .rodata
.Lt_a: .asciz "a"
.Lt_img: .asciz "img"
.Lt_summary: .asciz "summary"
.Lt_b: .asciz "b"
.Lt_strong: .asciz "strong"
.Lt_i: .asciz "i"
.Lt_em: .asciz "em"
.Lt_code: .asciz "code"
.Lt_kbd: .asciz "kbd"
.Lt_href: .asciz "href"
.Lt_alt: .asciz "alt"
.Lt_src: .asciz "src"
.Ls_strong: .asciz "**"
.Ls_image: .asciz "image"
.Ls_link: .asciz "]("
.Ls_bang: .asciz "!["
# dropped whole, opening or closing
.Ldrop: .asciz "picture"
    .asciz "source"
    .asciz "details"
    .asciz "p"
    .asciz "div"
    .asciz "span"
    .asciz "center"
    .asciz "sub"
    .asciz "sup"
    .byte 0

.text
# word_is(ptr rdi, len esi, cstr rdx lower case) -> eax 1 when they are the same word, case ignored
word_is:
    xor ecx, ecx
1:  movzx eax, byte ptr [rdx + rcx]
    cmp ecx, esi
    jae 3f
    test eax, eax
    jz 4f
    movzx r8d, byte ptr [rdi + rcx]
    cmp r8d, 'A'
    jb 2f
    cmp r8d, 'Z'
    ja 2f
    or r8d, 32
2:  cmp r8d, eax
    jne 4f
    inc ecx
    jmp 1b
3:  test eax, eax
    jnz 4f
    mov eax, 1
    ret
4:  xor eax, eax
    ret

FN md_html
    PROLOGUE L_SIZE
    mov r12, rdi
    mov r13, rsi
    mov rbx, rdx
    xor r14d, r14d
    mov dword ptr [rsp + L_FENCE], 0
    mov dword ptr [rsp + L_START], 1
    mov qword ptr [rsp + L_HREF], 0
.Lloop:
    cmp r14, r13
    jae .Ldone
    movzx eax, byte ptr [r12 + r14]
    cmp dword ptr [rsp + L_START], 0
    je .Lmid
    cmp eax, ' '
    je .Lcopy
    cmp eax, '`'
    je .Lfence
    cmp eax, '~'
    je .Lfence
    cmp eax, 10
    je .Lcopy                   # an empty line: the next one starts too
    mov dword ptr [rsp + L_START], 0
.Lmid:
    cmp eax, 10
    jne 1f
    mov dword ptr [rsp + L_START], 1
    jmp .Lcopy
1:  cmp dword ptr [rsp + L_FENCE], 0
    jne .Lcopy
    cmp eax, '`'
    je .Lspan
    cmp eax, '<'
    je .Ltag
    cmp eax, 92                 # a backslash: it and what it escapes
    jne .Lcopy
    lea rcx, [r14 + 1]
    cmp rcx, r13
    jae .Lcopy
    cmp byte ptr [r12 + r14 + 1], 10
    je .Lcopy                   # (a hard break: the line end is read as one)
    mov rdi, rbx
    mov esi, 92
    call sb_push_byte
    inc r14
    movzx eax, byte ptr [r12 + r14]
.Lcopy:
    mov rdi, rbx
    mov esi, eax
    call sb_push_byte
    inc r14
    jmp .Lloop

.Lfence:
    # three or more of it opening a line: a fence opens, or the open one of that character closes
    mov dword ptr [rsp + L_START], 0
    mov ecx, eax
    mov r15, r14
1:  cmp r15, r13
    jae 2f
    movzx edx, byte ptr [r12 + r15]
    cmp edx, ecx
    jne 2f
    inc r15
    jmp 1b
2:  mov rdx, r15
    sub rdx, r14                # its length
    cmp rdx, 3
    jb .Lmid_again
    cmp dword ptr [rsp + L_FENCE], 0
    jne 3f
    mov [rsp + L_FENCE], ecx
    mov [rsp + L_FLEN], edx
    jmp 4f
3:  cmp [rsp + L_FENCE], ecx
    jne 4f
    cmp edx, [rsp + L_FLEN]
    jb 4f
    mov dword ptr [rsp + L_FENCE], 0
4:  mov rdi, rbx
    lea rsi, [r12 + r14]
    call sb_push
    mov r14, r15
    jmp .Lloop
.Lmid_again:
    movzx eax, byte ptr [r12 + r14]
    jmp .Lmid

.Lspan:
    # a code span: to the next run of as many backquotes, before an empty line
    mov r15, r14
1:  cmp r15, r13
    jae 2f
    cmp byte ptr [r12 + r15], '`'
    jne 2f
    inc r15
    jmp 1b
2:  mov rcx, r15
    sub rcx, r14                # n
    mov r8, r15                 # i
3:  cmp r8, r13
    jae .Lspan_open
    movzx eax, byte ptr [r12 + r8]
    cmp eax, 10
    jne 4f
    lea rax, [r8 + 1]
    cmp rax, r13
    jae .Lspan_open
    cmp byte ptr [r12 + r8 + 1], 10
    je .Lspan_open
    inc r8
    jmp 3b
4:  cmp eax, '`'
    je 5f
    inc r8
    jmp 3b
5:  mov r9, r8                  # a run: as long?
6:  cmp r9, r13
    jae 7f
    cmp byte ptr [r12 + r9], '`'
    jne 7f
    inc r9
    jmp 6b
7:  mov rax, r9
    sub rax, r8
    mov r8, r9
    cmp rax, rcx
    jne 3b
    mov r15, r9                 # the span ends after it
.Lspan_open:                    # (no closing run: the backquotes alone)
    mov rdi, rbx
    lea rsi, [r12 + r14]
    mov rdx, r15
    sub rdx, r14
    call sb_push
    mov r14, r15
    jmp .Lloop

.Ltag:
    lea r15, [r14 + 1]
    mov dword ptr [rsp + L_CLOSE], 0
    cmp r15, r13
    jae .Ltext
    cmp byte ptr [r12 + r15], '/'
    jne 1f
    mov dword ptr [rsp + L_CLOSE], 1
    inc r15
1:  lea rax, [r12 + r15]
    mov [rsp + L_NAME], rax
    mov rcx, r15
2:  cmp r15, r13
    jae .Ltext
    movzx eax, byte ptr [r12 + r15]
    mov edx, eax
    or edx, 32
    cmp edx, 'a'
    jb 3f
    cmp edx, 'z'
    ja 3f
    inc r15
    jmp 2b
3:  mov rdx, r15
    sub rdx, rcx
    jz .Ltext
    cmp rdx, 8
    ja .Ltext
    mov [rsp + L_NLEN], edx
    cmp eax, '>'
    je 4f
    cmp eax, '/'
    je 4f
    cmp eax, 32
    ja .Ltext                   # "<https://..." and the like
4:  mov dword ptr [rsp + L_NL], 0
    mov dword ptr [rsp + L_ATTRS], 0
    mov qword ptr [rsp + L_AHREF], 0
    mov qword ptr [rsp + L_AHLEN], 0
    mov qword ptr [rsp + L_ALT], 0
    mov qword ptr [rsp + L_ALTLEN], 0
    mov qword ptr [rsp + L_SRC], 0
    mov qword ptr [rsp + L_SRCLEN], 0
.Lattr:
    # blanks, then ">" or an attribute
    cmp r15, r13
    jae .Ltext
    mov rax, r15
    sub rax, r14
    cmp rax, TAG_MAX
    ja .Ltext
    movzx eax, byte ptr [r12 + r15]
    cmp eax, '>'
    je .Ltag_end
    cmp eax, 10
    jne 1f
    inc dword ptr [rsp + L_NL]
1:  cmp eax, 32
    jbe 2f
    cmp eax, '/'
    jne 3f
2:  inc r15
    jmp .Lattr
3:  cmp eax, '<'
    je .Ltext                   # a "<" inside: this was no tag
    inc dword ptr [rsp + L_ATTRS]
    lea rax, [r12 + r15]
    mov [rsp + L_AN], rax
    mov rcx, r15
4:  cmp r15, r13
    jae .Ltext
    movzx eax, byte ptr [r12 + r15]
    cmp eax, 32
    jbe 5f
    cmp eax, '='
    je 5f
    cmp eax, '>'
    je 5f
    cmp eax, '/'
    je 5f
    inc r15
    jmp 4b
5:  mov rdx, r15
    sub rdx, rcx
    mov [rsp + L_ANLEN], edx
    # blanks, "=", blanks, its value
6:  cmp r15, r13
    jae .Ltext
    movzx eax, byte ptr [r12 + r15]
    cmp eax, 32
    ja 7f
    cmp eax, 10
    jne 61f
    inc dword ptr [rsp + L_NL]
61: inc r15
    jmp 6b
7:  cmp eax, '='
    jne .Lattr                  # an attribute without a value
    inc r15
8:  cmp r15, r13
    jae .Ltext
    movzx eax, byte ptr [r12 + r15]
    cmp eax, 32
    ja 9f
    cmp eax, 10
    jne 81f
    inc dword ptr [rsp + L_NL]
81: inc r15
    jmp 8b
9:  xor r8d, r8d                # its quote, 0 none
    cmp eax, '"'
    je 10f
    cmp eax, 39
    jne 11f
10: mov r8d, eax
    inc r15
11: mov r9, r15                 # the value's start
12: cmp r15, r13
    jae .Ltext
    mov rax, r15
    sub rax, r14
    cmp rax, TAG_MAX
    ja .Ltext
    movzx eax, byte ptr [r12 + r15]
    test r8d, r8d
    jz 13f
    cmp eax, r8d
    je 15f
    cmp eax, 10
    jne 14f
    inc dword ptr [rsp + L_NL]
    jmp 14f
13: cmp eax, 32
    jbe 15f
    cmp eax, '>'
    je 15f
14: inc r15
    jmp 12b
15: mov r10, r15
    sub r10, r9                 # the value's length
    add r9, r12                 # and where it is
    test r8d, r8d
    jz 16f
    inc r15                     # past the closing quote
16: push r9
    push r10
    mov rdi, [rsp + 16 + L_AN]
    mov esi, [rsp + 16 + L_ANLEN]
    lea rdx, [rip + .Lt_href]
    call word_is
    mov ecx, L_AHREF
    test eax, eax
    jnz 17f
    mov rdi, [rsp + 16 + L_AN]
    mov esi, [rsp + 16 + L_ANLEN]
    lea rdx, [rip + .Lt_alt]
    call word_is
    mov ecx, L_ALT
    test eax, eax
    jnz 17f
    mov rdi, [rsp + 16 + L_AN]
    mov esi, [rsp + 16 + L_ANLEN]
    lea rdx, [rip + .Lt_src]
    call word_is
    mov ecx, L_SRC
    test eax, eax
    jnz 17f
    pop r10
    pop r9
    jmp .Lattr
17: pop r10
    pop r9
    mov [rsp + rcx], r9
    mov [rsp + rcx + 8], r10
    jmp .Lattr

.Ltag_end:
    inc r15
    mov [rsp + L_END], r15
    # which tag
    lea rdx, [rip + .Lt_a]
    call .Lis
    jnz .Lt_do_a
    lea rdx, [rip + .Lt_img]
    call .Lis
    jnz .Lt_do_img
    lea rdx, [rip + .Lt_summary]
    call .Lis
    lea r15, [rip + .Ls_strong]
    jnz .Lt_mark
    lea r15, [rip + .Ldrop]
1:  cmp byte ptr [r15], 0
    je 2f
    mov rdx, r15
    call .Lis
    jnz .Lt_drop
    mov rdi, r15
    call strlen
    lea r15, [r15 + rax + 1]
    jmp 1b
2:  cmp dword ptr [rsp + L_ATTRS], 0
    jne .Ltext
    lea rdx, [rip + .Lt_b]
    call .Lis
    lea r15, [rip + .Ls_strong]
    jnz .Lt_mark
    lea rdx, [rip + .Lt_strong]
    call .Lis
    jnz .Lt_mark
    lea r15, [rip + .Ls_strong + 1]     # "*"
    lea rdx, [rip + .Lt_i]
    call .Lis
    jnz .Lt_mark
    lea rdx, [rip + .Lt_em]
    call .Lis
    jnz .Lt_mark
    lea r15, [rip + .Ls_tick]
    lea rdx, [rip + .Lt_code]
    call .Lis
    jnz .Lt_mark
    lea rdx, [rip + .Lt_kbd]
    call .Lis
    jnz .Lt_mark
.Ltext:                         # no tag of ours: the "<" is text
    movzx eax, byte ptr [r12 + r14]
    jmp .Lcopy

# .Lis(cstr rdx): flags nz when the tag's name is it (called with the frame 8 lower)
.Lis:
    mov rdi, [rsp + 8 + L_NAME]
    mov esi, [rsp + 8 + L_NLEN]
    call word_is
    test eax, eax
    ret

.Lt_mark:                       # the tag is the marker at r15
    call .Llines
    mov rdi, rbx
    mov rsi, r15
    call sb_push_cstr
    jmp .Lt_next
.Lt_drop:
    call .Llines
.Lt_next:
    mov r14, [rsp + L_END]
    jmp .Lloop

.Lt_do_a:
    cmp dword ptr [rsp + L_CLOSE], 0
    jne 2f
    call .Llines
    mov qword ptr [rsp + L_HREF], 0
    cmp qword ptr [rsp + L_AHLEN], 0
    je .Lt_next                 # an anchor without a target: its words alone
    mov rax, [rsp + L_AHREF]
    mov [rsp + L_HREF], rax
    mov rax, [rsp + L_AHLEN]
    mov [rsp + L_HLEN], rax
    mov rdi, rbx
    mov esi, '['
    call sb_push_byte
    jmp .Lt_next
2:  call .Llines
    cmp qword ptr [rsp + L_HREF], 0
    je .Lt_next
    mov rdi, rbx
    lea rsi, [rip + .Ls_link]
    call sb_push_cstr
    mov rdi, [rsp + L_HREF]
    mov rsi, [rsp + L_HLEN]
    call .Lurl
    mov rdi, rbx
    mov esi, ')'
    call sb_push_byte
    mov qword ptr [rsp + L_HREF], 0
    jmp .Lt_next

.Lt_do_img:
    cmp dword ptr [rsp + L_CLOSE], 0
    jne .Lt_drop
    call .Llines
    cmp qword ptr [rsp + L_HREF], 0
    jne 2f
    cmp qword ptr [rsp + L_SRCLEN], 0
    je 2f
    mov rdi, rbx
    lea rsi, [rip + .Ls_bang]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rsp + L_ALT]
    mov rdx, [rsp + L_ALTLEN]
    call sb_push
    mov rdi, rbx
    lea rsi, [rip + .Ls_link]
    call sb_push_cstr
    mov rdi, [rsp + L_SRC]
    mov rsi, [rsp + L_SRCLEN]
    call .Lurl
    mov rdi, rbx
    mov esi, ')'
    call sb_push_byte
    jmp .Lt_next
2:  cmp qword ptr [rsp + L_ALTLEN], 0   # a link's picture, or one without a source: its words
    je 3f
    mov rdi, rbx
    mov rsi, [rsp + L_ALT]
    mov rdx, [rsp + L_ALTLEN]
    call sb_push
    jmp .Lt_next
3:  mov rdi, rbx
    lea rsi, [rip + .Ls_image]
    call sb_push_cstr
    jmp .Lt_next

# .Llines(): the line ends the tag held (called with the frame 8 lower)
.Llines:
    push r15
    mov r15d, [rsp + 16 + L_NL]
1:  test r15d, r15d
    jz 2f
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    dec r15d
    jmp 1b
2:  pop r15
    ret

# .Lurl(ptr rdi, len rsi): a target as Markdown takes it in "(...)": no blanks, "(" and ")" as %28 and
#   %29, "&amp;" as "&"
.Lurl:                          # (the return address and three pushes keep the stack aligned for its calls)
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    xor r14d, r14d
1:  cmp r14, r13
    jae 9f
    movzx esi, byte ptr [r12 + r14]
    inc r14
    cmp esi, 32
    jbe 1b
    cmp esi, '('
    jne 2f
    lea rsi, [rip + .Ls_p28]
    jmp 4f
2:  cmp esi, ')'
    jne 3f
    lea rsi, [rip + .Ls_p29]
    jmp 4f
3:  cmp esi, '&'
    jne 5f
    lea rax, [r14 + 4]
    cmp rax, r13
    ja 5f
    cmp dword ptr [r12 + r14], 0x3b706d61       # "amp;"
    jne 5f
    add r14, 4
5:  mov rdi, rbx
    call sb_push_byte
    jmp 1b
4:  mov rdi, rbx
    call sb_push_cstr
    jmp 1b
9:  pop r14
    pop r13
    pop r12
    ret

.Ldone:
    EPILOGUE

.section .rodata
.Ls_tick: .asciz "`"
.Ls_p28: .asciz "%28"
.Ls_p29: .asciz "%29"
