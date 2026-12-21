# GPU drawing: with a GPU backend (macOS: src/mac/metal.s) a frame is not rasterized here. The canvas's
# calls (gfx_fill, gfx_round_rect, gfx_mask, gfx_blit: canvas.s) are listed instead, one 32-byte instance
# each, in the order they were made, and the backend draws the list with one instanced call: a quad an
# instance, the shape and its coverage worked out per pixel on the GPU. What a mask or an image is made of
# goes into two textures that are filled again every frame: gpu_a8 (one byte a texel: glyphs, icons, the
# views' shapes) and gpu_px (premultiplied ARGB: pictures, file icons). A glyph drawn many times in a
# frame is there once (the same bits pointer, gfx_glyph); anything else is copied every time it is drawn,
# as its buffer may be one that is drawn into again before the frame ends.
#
# The canvas keeps its target, size and clip, so everything that lays out against them works as before;
# its pixels are a scratch buffer of the window's size that only the two views that write pixels
# themselves use (gfx_direct_begin, gfx_direct_end). Drawing into another buffer (gfx_target_push) is
# rasterized on the CPU as ever. Linux has no backend: g_gpu stays 0 and none of this runs.
#
# An instance (GI_SIZE bytes), as the shaders read it:
#   0  x0, y0, x1, y1   16 bits each, signed: the shape's box in pixels
#   8  cx0 .. cy1       the same for the clip: nothing is drawn outside it
#   16 color            ARGB, not premultiplied
#   20 u, v             16 bits each: the texel that goes at x0, y0
#   24 kind             16 bits: GK_*
#   26 radius           16 bits: GK_ROUND's corners
#   28 0
#
# FLINT_GPU in the environment says who draws: 1 the GPU, 0 the CPU. Without it a macOS window is drawn by
# the GPU, and a headless flint and a Windows window by the CPU.
#
#   gpu_env(default)    1 when the GPU is asked for: FLINT_GPU's, or the default without it
#   gpu_begin(w, h)     a frame starts: the canvas is w x h and its calls are listed
#   gpu_end()           it ends: g_gpu_inst and the two textures are the backend's to draw
.include "flint.inc"

.equ GI_SIZE, 32
.equ GK_FILL, 0                 # the box in its color
.equ GK_ROUND, 1                # the box with its corners rounded, as gfx_round_rect covers them
.equ GK_MASK, 3                 # the color through gpu_a8's coverage
.equ GK_IMAGE, 4                # gpu_px's texels, premultiplied, over what is there
.equ GK_OPAQUE, 5               # gpu_px's texels as they are, their alpha not looked at
.equ A8W, 2048
.equ A8_MAXH, 8192
.equ PXW, 8192
.equ PX_MAXH, 8192
.equ DD_N, 4096                 # a frame's glyphs by their bits: 16 bytes each, bits 8, u | v << 16 4, the frame 4
.equ SAT, 32000

# a texture's rows as they are filled
STRUCT
F PK_buf, 8
F PK_x, 4               # the next free texel of the row being filled
F PK_y, 4               # that row's top
F PK_rowh, 4            # and its height so far
F PK_used, 4            # rows with something in them: what the backend uploads
F PK_cap, 4             # rows PK_buf has room for
F PK_w, 4               # texels a row
F PK_maxh, 4
F PK_bpp, 4             # bytes a texel
ENDSTRUCT PK_SIZE

.bss
.p2align 4
.globl g_gpu, g_gpu_rec, g_gpu_inst
g_gpu: .long 0                  # 1: a backend is up and frames go through it
g_gpu_rec: .long 0              # 1: the canvas's calls are listed (a frame is being drawn to the window)
g_gpu_inst: .zero VEC_SIZE      # the frame's instances
scratch: .quad 0                # the canvas's pixels while frames are listed
scratch_cap: .quad 0
dd: .zero 16 * DD_N
dd_gen: .long 0
ri_dd: .long 0                  # rec_tex: 1 the bits are looked up in dd first
ri_kind: .long 0
ri_stride: .long 0              #   bytes from one source row to the next
ri_pk: .quad 0

.section .rodata
.Lenv_gpu: .asciz "FLINT_GPU"

.data
.p2align 3
.globl g_gpu_a8, g_gpu_px
g_gpu_a8: .quad 0
    .long 0, 0, 0, 0, 0, A8W, A8_MAXH, 1
g_gpu_px: .quad 0
    .long 0, 0, 0, 0, 0, PXW, PX_MAXH, 4

.text

# rax = a | b << 16 | c << 32 | d << 48, 16 bits of each; clobbers rcx
.macro PACK4 a, b, c, d
    mov eax, \d
    and eax, 0xffff
    shl rax, 16
    mov ecx, \c
    and ecx, 0xffff
    or rax, rcx
    shl rax, 16
    mov ecx, \b
    and ecx, 0xffff
    or rax, rcx
    shl rax, 16
    mov ecx, \a
    and ecx, 0xffff
    or rax, rcx
.endm

# FN gpu_env(default) -> eax 1 when FLINT_GPU asks for the GPU (anything but 0), 0 when it asks for the
#   CPU, the default when it is not set
FN gpu_env
    PROLOGUE
    mov ebx, edi
    lea rdi, [rip + .Lenv_gpu]
    call getenv
    test rax, rax
    jz 1f
    xor ebx, ebx
    cmp byte ptr [rax], '0'
    setne bl
1:  mov eax, ebx
    EPILOGUE

# FN gpu_begin(w, h)
FN gpu_begin
    PROLOGUE
    mov ebx, edi
    mov r12d, esi
    mov eax, edi
    imul rax, r12
    shl rax, 2
    cmp rax, [rip + scratch_cap]
    jbe 1f
    mov [rip + scratch_cap], rax
    mov rdi, [rip + scratch]
    call mem_free
    mov rdi, [rip + scratch_cap]
    call mem_alloc              # a mapping: pages nobody writes cost nothing
    mov [rip + scratch], rax
1:  mov rdi, [rip + scratch]
    mov esi, ebx
    mov edx, r12d
    mov ecx, ebx
    call gfx_set_target
    mov qword ptr [rip + g_gpu_inst + VEC_len], 0
    xor eax, eax
    mov [rip + g_gpu_a8 + PK_x], eax
    mov [rip + g_gpu_a8 + PK_y], eax
    mov [rip + g_gpu_a8 + PK_rowh], eax
    mov [rip + g_gpu_a8 + PK_used], eax
    mov [rip + g_gpu_px + PK_x], eax
    mov [rip + g_gpu_px + PK_y], eax
    mov [rip + g_gpu_px + PK_rowh], eax
    mov [rip + g_gpu_px + PK_used], eax
    inc dword ptr [rip + dd_gen]
    mov dword ptr [rip + g_gpu_rec], 1
    EPILOGUE

# FN gpu_end()
FN gpu_end
    mov dword ptr [rip + g_gpu_rec], 0
    ret

# pk_alloc(pk, w, h) -> eax x, edx y of a free w x h; eax -1 when the texture has no room for it
pk_alloc:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    cmp r12d, [rbx + PK_w]
    ja 8f
    mov eax, [rbx + PK_x]
    add eax, r12d
    cmp eax, [rbx + PK_w]
    jbe 1f
    mov eax, [rbx + PK_rowh]    # the row is full: the next one
    add [rbx + PK_y], eax
    mov dword ptr [rbx + PK_x], 0
    mov dword ptr [rbx + PK_rowh], 0
1:  mov r14d, [rbx + PK_y]
    add r14d, r13d              # rows it reaches down to
    cmp r14d, [rbx + PK_maxh]
    ja 8f
    cmp r14d, [rbx + PK_cap]
    jbe 2f
    lea eax, [r14 + 255]
    and eax, -256
    mov [rbx + PK_cap], eax
    imul eax, [rbx + PK_w]
    imul eax, [rbx + PK_bpp]
    mov esi, eax
    mov rdi, [rbx + PK_buf]
    call mem_realloc
    mov [rbx + PK_buf], rax
2:  cmp r13d, [rbx + PK_rowh]
    jbe 3f
    mov [rbx + PK_rowh], r13d
3:  cmp r14d, [rbx + PK_used]
    jbe 4f
    mov [rbx + PK_used], r14d
4:  mov eax, [rbx + PK_x]
    mov edx, [rbx + PK_y]
    add [rbx + PK_x], r12d
    EPILOGUE
8:  mov eax, -1
    EPILOGUE

# FN gpu_fill(x, y, w, h, argb): gfx_fill
FN gpu_fill
    PROLOGUE
    mov eax, r8d
    shr eax, 24
    jz 9f
    lea edx, [rdx + rdi]        # x1
    lea ecx, [rcx + rsi]        # y1
    mov eax, [rip + g_cv + CV_cx0]
    cmp edi, eax
    cmovl edi, eax
    mov eax, [rip + g_cv + CV_cy0]
    cmp esi, eax
    cmovl esi, eax
    mov eax, [rip + g_cv + CV_cx1]
    cmp edx, eax
    cmovg edx, eax
    mov eax, [rip + g_cv + CV_cy1]
    cmp ecx, eax
    cmovg ecx, eax
    cmp edx, edi
    jle 9f
    cmp ecx, esi
    jle 9f
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    mov r15d, ecx
    mov ebx, r8d
    lea rdi, [rip + g_gpu_inst]
    mov esi, GI_SIZE
    call vec_push
    mov r8, rax
    PACK4 r12d, r13d, r14d, r15d
    mov [r8], rax
    mov [r8 + 8], rax
    mov [r8 + 16], ebx
    mov dword ptr [r8 + 20], 0
    mov dword ptr [r8 + 24], GK_FILL
    mov dword ptr [r8 + 28], 0
9:  EPILOGUE

# FN gpu_px(x, y, argb, alpha): gfx_blend_px: one pixel, the color's alpha times alpha
FN gpu_px
    mov eax, edx
    shr eax, 24
    imul ecx, eax
    lea eax, [rcx + 128]
    shr eax, 8
    add ecx, eax
    shr ecx, 8
    test ecx, ecx
    jz 1f
    and edx, 0x00ffffff
    shl ecx, 24
    or edx, ecx
    mov r8d, edx
    mov edx, 1
    mov ecx, 1
    jmp gpu_fill
1:  ret

# FN gpu_round(x, y, w, h, r, argb): gfx_round_rect
FN gpu_round
    PROLOGUE 16
    mov eax, r9d
    shr eax, 24
    jz 9f
    test edx, edx
    jle 9f
    test ecx, ecx
    jle 9f
    mov r12d, edi
    mov r13d, esi
    lea r14d, [rdi + rdx]
    lea r15d, [rsi + rcx]
    mov ebx, r9d
    mov eax, edx                # the radius, at most half the shorter side
    cmp eax, ecx
    cmovg eax, ecx
    sar eax, 1
    cmp r8d, eax
    cmovg r8d, eax
    test r8d, r8d
    jg 1f
    xor r8d, r8d
1:  mov [rsp], r8d
    cmp r14d, [rip + g_cv + CV_cx0]     # wholly outside the clip
    jle 9f
    cmp r12d, [rip + g_cv + CV_cx1]
    jge 9f
    cmp r15d, [rip + g_cv + CV_cy0]
    jle 9f
    cmp r13d, [rip + g_cv + CV_cy1]
    jge 9f
    mov eax, -SAT               # what 16 bits hold
    cmp r12d, eax
    cmovl r12d, eax
    cmp r13d, eax
    cmovl r13d, eax
    mov eax, SAT
    cmp r14d, eax
    cmovg r14d, eax
    cmp r15d, eax
    cmovg r15d, eax
    lea rdi, [rip + g_gpu_inst]
    mov esi, GI_SIZE
    call vec_push
    mov r8, rax
    PACK4 r12d, r13d, r14d, r15d
    mov [r8], rax
    PACK4 [rip + g_cv + CV_cx0], [rip + g_cv + CV_cy0], [rip + g_cv + CV_cx1], [rip + g_cv + CV_cy1]
    mov [r8 + 8], rax
    mov [r8 + 16], ebx
    mov dword ptr [r8 + 20], 0
    mov eax, [rsp]
    test eax, eax
    jz 2f
    shl eax, 16
    or eax, GK_ROUND
2:  mov [r8 + 24], eax
    mov dword ptr [r8 + 28], 0
9:  EPILOGUE

# FN gpu_glyph(x, y, bits, w, h, argb): gfx_glyph: a mask whose bits stay as they are for the frame
FN gpu_glyph
    mov dword ptr [rip + ri_dd], 1
    jmp 1f
# FN gpu_mask(x, y, bits, w, h, argb): gfx_mask and gfx_mask_exact
FN gpu_mask
    mov dword ptr [rip + ri_dd], 0
1:  mov dword ptr [rip + ri_kind], GK_MASK
    mov [rip + ri_stride], ecx
    lea rax, [rip + g_gpu_a8]
    mov [rip + ri_pk], rax
    jmp rec_tex

# FN gpu_blit(x, y, px, w, h): gfx_blit
FN gpu_blit
    mov dword ptr [rip + ri_dd], 0
    mov dword ptr [rip + ri_kind], GK_IMAGE
    lea eax, [rcx*4]
    mov [rip + ri_stride], eax
    lea rax, [rip + g_gpu_px]
    mov [rip + ri_pk], rax
    mov r9d, 0xffffffff
    jmp rec_tex

# rec_tex(x, y, src, w, h, argb): w x h texels at src (ri_stride bytes a row) go into ri_pk's texture
#   and an instance of ri_kind draws them at x, y in the color
rec_tex:
    PROLOGUE 64
    mov [rsp], edi              # x
    mov [rsp + 4], esi          # y
    mov r12, rdx                # src
    mov [rsp + 8], ecx          # w
    mov [rsp + 12], r8d         # h
    mov [rsp + 16], r9d         # color
    mov eax, r9d
    shr eax, 24
    jz 9f
    test ecx, ecx
    jle 9f
    test r8d, r8d
    jle 9f
    # what the clip leaves of it: [rsp + 20] x0, y0, x1, y1
    mov eax, edi
    mov edx, [rip + g_cv + CV_cx0]
    cmp eax, edx
    cmovl eax, edx
    mov [rsp + 20], eax
    mov eax, esi
    mov edx, [rip + g_cv + CV_cy0]
    cmp eax, edx
    cmovl eax, edx
    mov [rsp + 24], eax
    lea eax, [rdi + rcx]
    mov edx, [rip + g_cv + CV_cx1]
    cmp eax, edx
    cmovg eax, edx
    mov [rsp + 28], eax
    lea eax, [rsi + r8]
    mov edx, [rip + g_cv + CV_cy1]
    cmp eax, edx
    cmovg eax, edx
    mov [rsp + 32], eax
    mov eax, [rsp + 28]
    cmp eax, [rsp + 20]
    jle 9f
    mov eax, [rsp + 32]
    cmp eax, [rsp + 24]
    jle 9f
    xor r14d, r14d              # dd's entry to fill, 0 none
    cmp dword ptr [rip + ri_dd], 0
    je .Lrt_new
    mov rax, r12
    shr rax, 4
    imul eax, eax, 0x9e3779b1
    shr eax, 20
    shl rax, 4
    lea r14, [rip + dd]
    add r14, rax
    mov eax, [rip + dd_gen]
    cmp [r14 + 12], eax
    jne .Lrt_new                # an earlier frame's: this glyph takes it
    cmp [r14], r12
    je 1f
    xor r14d, r14d              # another glyph's: copied without being kept
    jmp .Lrt_new
1:  mov r15d, [r14 + 8]         # in the texture already
    mov ebx, r15d
    and r15d, 0xffff
    shr ebx, 16
    jmp .Lrt_emit
.Lrt_new:
    mov rdi, [rip + ri_pk]
    mov esi, [rsp + 8]
    mov edx, [rsp + 12]
    call pk_alloc
    cmp eax, -1
    je 9f
    mov r15d, eax               # u
    mov ebx, edx                # v
    mov r13, [rip + ri_pk]
    mov dword ptr [rsp + 36], 0 # the row
2:  mov eax, [rsp + 36]
    cmp eax, [rsp + 12]
    jae 3f
    add eax, ebx
    imul eax, [r13 + PK_w]
    add eax, r15d
    imul eax, [r13 + PK_bpp]
    mov edi, eax
    add rdi, [r13 + PK_buf]
    mov eax, [rsp + 36]
    imul eax, [rip + ri_stride]
    lea rsi, [r12 + rax]
    mov ecx, [rsp + 8]
    imul ecx, [r13 + PK_bpp]
    rep movsb
    inc dword ptr [rsp + 36]
    jmp 2b
3:  test r14, r14
    jz .Lrt_emit
    mov [r14], r12
    mov eax, ebx
    shl eax, 16
    or eax, r15d
    mov [r14 + 8], eax
    mov eax, [rip + dd_gen]
    mov [r14 + 12], eax
.Lrt_emit:
    mov eax, [rsp + 20]         # the texel at the clipped box's corner
    sub eax, [rsp]
    add r15d, eax
    mov eax, [rsp + 24]
    sub eax, [rsp + 4]
    add ebx, eax
    lea rdi, [rip + g_gpu_inst]
    mov esi, GI_SIZE
    call vec_push
    mov r8, rax
    PACK4 [rsp + 20], [rsp + 24], [rsp + 28], [rsp + 32]
    mov [r8], rax
    mov [r8 + 8], rax
    mov eax, [rsp + 16]
    mov [r8 + 16], eax
    mov eax, ebx
    shl eax, 16
    or eax, r15d
    mov [r8 + 20], eax
    mov eax, [rip + ri_kind]
    mov [r8 + 24], eax
    mov dword ptr [r8 + 28], 0
9:  EPILOGUE

# FN gfx_direct_begin(x, y, w, h): a view is about to write the canvas's pixels of that box itself, over
#   what is there. With frames listed nothing is there: the box is cleared, so that what the view leaves
#   alone stays transparent
FN gfx_direct_begin
    cmp dword ptr [rip + g_gpu_rec], 0
    jne 1f
    ret
1:  PROLOGUE
    call direct_box
    test eax, eax
    jz 9f
2:  cmp r13d, r15d              # a row at a time
    jge 9f
    mov eax, r13d
    imul eax, [rip + g_cv + CV_stride]
    add eax, r12d
    mov rdi, [rip + g_cv + CV_pixels]
    lea rdi, [rdi + rax*4]
    mov ecx, r14d
    sub ecx, r12d
    xor eax, eax
    rep stosd
    inc r13d
    jmp 2b
9:  EPILOGUE

# FN gfx_direct_opaque(x, y, w, h): a view has written every pixel of that box of the canvas itself: with
#   frames listed the box is drawn as an image that covers what is under it
FN gfx_direct_opaque
    mov r8d, GK_OPAQUE
    jmp 0f
# FN gfx_direct_end(x, y, w, h): it has written them (premultiplied where it left the box's clearing
#   show): with frames listed the box is drawn as an image
FN gfx_direct_end
    mov r8d, GK_IMAGE
0:  cmp dword ptr [rip + g_gpu_rec], 0
    jne 1f
    ret
1:  PROLOGUE
    mov [rip + ri_kind], r8d
    call direct_box
    test eax, eax
    jz 9f
    mov edi, r12d
    mov esi, r13d
    mov eax, r13d
    imul eax, [rip + g_cv + CV_stride]
    add eax, r12d
    mov rdx, [rip + g_cv + CV_pixels]
    lea rdx, [rdx + rax*4]
    mov ecx, r14d
    sub ecx, r12d
    mov r8d, r15d
    sub r8d, r13d
    mov dword ptr [rip + ri_dd], 0
    mov eax, [rip + g_cv + CV_stride]
    shl eax, 2
    mov [rip + ri_stride], eax
    lea rax, [rip + g_gpu_px]
    mov [rip + ri_pk], rax
    mov r9d, 0xffffffff
    call rec_tex
9:  EPILOGUE

# direct_box(x, y, w, h) -> eax 1 and r12d, r13d, r14d, r15d the box within the canvas, 0 when nothing is
direct_box:
    mov r12d, edi
    mov r13d, esi
    lea r14d, [rdi + rdx]
    lea r15d, [rsi + rcx]
    xor eax, eax
    cmp r12d, eax
    cmovl r12d, eax
    cmp r13d, eax
    cmovl r13d, eax
    mov eax, [rip + g_cv + CV_w]
    cmp r14d, eax
    cmovg r14d, eax
    mov eax, [rip + g_cv + CV_h]
    cmp r15d, eax
    cmovg r15d, eax
    xor eax, eax
    cmp r14d, r12d
    jle 1f
    cmp r15d, r13d
    jle 1f
    mov eax, 1
1:  ret
