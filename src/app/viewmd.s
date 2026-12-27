# Markdown in an extension's picture (feature picture-markdown, flint-personal): the extension gives
# flint a Markdown text and gets a handle, asks how tall it is at a width, and names the handle in its
# picture as the shape "markdown X Y W MD". flint's own renderer (markdown.s: the one the Markdown
# preview and the agents panel use) lays it out and draws it into the picture's pixels, so an
# extension needs no Markdown code of its own and its text reads as flint's does.
#
#   "ID vmd LEN" + Markdown -> "ok ID MD"     parsed once, kept until unmd or the extension's end
#   "ID vmdh MD W"          -> "ok ID H"      its height laid out W wide (logical pixels)
#   "ID unmd MD"            -> "ok ID"
#
# At most 256 handles an extension and 256 KB a text. A link under the pointer shows the hand; a click
# on one is flint's (md_open_link), not the extension's (extview.s).
.include "flint.inc"

.equ VM_MAX, 1024
.equ VM_PER_EXT, 256

STRUCT
F VM_ext, 8             # its extension, 0 when free
F VM_md, 8              # the document (markdown.s)
F VM_id, 4
F VM_pad, 4
ENDSTRUCT VM_SIZE

.bss
.p2align 3
vms: .zero VM_SIZE * VM_MAX
vm_seq: .long 0

.text

# vm_slot(ext, id) -> rax VM* of that extension's document, or 0
vm_slot:
    xor ecx, ecx
    lea rax, [rip + vms]
1:  cmp ecx, VM_MAX
    jae 8f
    cmp [rax + VM_ext], rdi
    jne 2f
    test rdi, rdi
    jz 2f
    cmp [rax + VM_id], esi
    je 9f
2:  add rax, VM_SIZE
    inc ecx
    jmp 1b
8:  xor eax, eax
9:  ret

# viewmd_find(ext, id) -> rax the document (markdown.s), or 0
FN viewmd_find
    call vm_slot
    test rax, rax
    jz 1f
    mov rax, [rax + VM_md]
1:  ret

# viewmd_request(ext, ptr, len) -> rax its MD, -1 when it cannot be made, -2 when the extension has 256
FN viewmd_request
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    xor r14d, r14d              # its handles
    xor r15d, r15d              # a free slot
    xor ecx, ecx
    lea rax, [rip + vms]
1:  cmp ecx, VM_MAX
    jae 3f
    cmp qword ptr [rax + VM_ext], 0
    jne 2f
    test r15, r15
    jnz 21f
    mov r15, rax
    jmp 21f
2:  cmp [rax + VM_ext], rbx
    jne 21f
    inc r14d
21: add rax, VM_SIZE
    inc ecx
    jmp 1b
3:  cmp r14d, VM_PER_EXT
    jae 6f
    test r15, r15
    jz 6f
    mov rdi, r12
    mov rsi, r13
    call md_new
    test rax, rax
    jz 7f
    mov [r15 + VM_md], rax
    mov [r15 + VM_ext], rbx
    mov rdi, rax
    mov rsi, rbx
    call md_set_ext             # its img: images are the extension's handles
    mov rdi, [r15 + VM_md]
    mov esi, 1
    call md_set_doc             # laid out as a document, as the Markdown preview is: cells wrap, headings have room
    mov rdi, [r15 + VM_md]
    mov esi, 45
    call md_set_lead            # and its lines as far apart as the preview's
    inc dword ptr [rip + vm_seq]
    mov eax, [rip + vm_seq]
    mov [r15 + VM_id], eax
    EPILOGUE
6:  mov rax, -2
    EPILOGUE
7:  mov rax, -1
    EPILOGUE

# viewmd_height(ext, id, w) -> eax its height laid out w logical pixels wide, logical and rounded up;
#   -1 when the extension has no such document
FN viewmd_height
    PROLOGUE
    mov r12d, edx
    call vm_slot
    test rax, rax
    jz 8f
    mov rbx, [rax + VM_md]
    cmp r12d, 16
    jge 1f
    mov r12d, 16
1:  cmp r12d, 16000
    jle 2f
    mov r12d, 16000
2:  cvtsi2ss xmm0, r12d
    mulss xmm0, [rip + g_s]
    cvtss2si esi, xmm0
    mov rdi, rbx
    call md_layout
    cvtsi2ss xmm0, eax
    divss xmm0, [rip + g_s]
    cvttss2si eax, xmm0
    inc eax
    EPILOGUE
8:  mov eax, -1
    EPILOGUE

# vm_free(VM*): the document freed, the slot free; pictures render again
vm_free:
    push rbx
    mov rbx, rdi
    mov rdi, [rbx + VM_md]
    call md_free
    mov qword ptr [rbx + VM_ext], 0
    mov qword ptr [rbx + VM_md], 0
    inc dword ptr [rip + vimg_gen]  # static pictures (extview.s pic_draw)
    xor ecx, ecx
    lea rax, [rip + g_views]
1:  cmp ecx, VW_MAX
    jae 9f
    mov dword ptr [rax + VW_dirty], 1
    add rax, VW_SIZE
    inc ecx
    jmp 1b
9:  mov dword ptr [rip + g_dirty], 1
    pop rbx
    ret

# viewmd_unmd(ext, id) -> eax 0, 1 when it has no such document
FN viewmd_unmd
    call vm_slot
    test rax, rax
    jz 1f
    mov rdi, rax
    call vm_free
    xor eax, eax
    ret
1:  mov eax, 1
    ret

# viewmd_owner_gone(ext): its documents go
FN viewmd_owner_gone
    PROLOGUE
    mov r12, rdi
    xor ebx, ebx
1:  cmp ebx, VM_MAX
    jae 9f
    imul rdi, rbx, VM_SIZE
    lea rax, [rip + vms]
    add rdi, rax
    cmp [rdi + VM_ext], r12
    jne 2f
    test r12, r12
    jz 2f
    call vm_free
2:  inc ebx
    jmp 1b
9:  EPILOGUE
