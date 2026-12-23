# Variable TrueType fonts (fvar, avar, gvar): an instance of a font at a weight, its glyphs' points moved
# by the font's deltas as decode_glyph reads them (font.s), and a face's bold instance for bold text.
#
#   font_variant(font, wght) -> FONT* an instance at that weight (its own FONT, the data shared), or 0:
#                               no fvar and gvar, no wght axis, or a weight no heavier than its default
#   font_bold(font) -> FONT* or 0   its wght 700 instance (made once)
#   face_bold(face) -> FACE* or 0   that instance at the face's size (made when first asked; g_face_gen
#                               stays, as it is no change to what was laid out)
#   var_deltas(font, gid, npts, base, ncont) -> eax 1 with vd_x, vd_y the points' deltas (font units,
#                               floats, npts and the 4 phantom points), interpolated where a tuple leaves a
#                               point out (IUP, against ol_x and ol_y from base, the last ncont contours)
#   var_composite(font, gid, first component*, depth) -> rax (dx, dy) floats a component (mem_free it), 0
#   var_phantom_adv(npts)       var_adv: the advance's change (the right phantom's x less the left's)
#   fontvar_glyph_dump(sb, args, len)  print-glyph PATH CODEPOINT WGHT (control): "gid=G n=N adv=A" and a
#                               line "X Y ON" a point (font units, rounded): the glyph as flint decodes it at
#                               that weight (0: the font's default), for tests against another reader
.include "flint.inc"

.equ VMAX, 8196                 # points and phantoms at most (font.s's MAXPTS and 4; a literal: the arm64 build sizes .zero by it)
.equ AXES_MAX, 16

.bss
.p2align 4
.globl vd_x, vd_y
vd_x: .zero 4 * VMAX            # the glyph's deltas, summed over its tuples
vd_y: .zero 4 * VMAX
td_x: .zero 4 * VMAX            # one tuple's, every point (IUP fills the ones it leaves out)
td_y: .zero 4 * VMAX
raw_x: .zero 4 * VMAX           # one tuple's packed deltas as read
raw_y: .zero 4 * VMAX
pts: .zero 4 * VMAX             # a tuple's own point numbers
sp_list: .zero 4 * VMAX         # the glyph's shared point numbers
tch: .zero VMAX                 # a point the tuple names
.p2align 2
sp_n: .long 0

.text

# parse_points(ptr, out, max) -> rax past them, edx their count (-1: every point, the phantoms too)
parse_points:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    movzx eax, byte ptr [rbx]
    inc rbx
    test eax, eax
    jnz 1f
    mov edx, -1
    mov rax, rbx
    EPILOGUE
1:  test eax, 0x80
    jz 2f
    and eax, 0x7f
    shl eax, 8
    movzx ecx, byte ptr [rbx]
    inc rbx
    or eax, ecx
2:  mov r14d, eax               # count
    xor r15d, r15d              # read
    xor r8d, r8d                # the point (each a step from the one before)
3:  cmp r15d, r14d
    jae 9f
    movzx ecx, byte ptr [rbx]
    inc rbx
    mov r9d, ecx                # a run: (control & 0x7f) + 1, words when 0x80
    and r9d, 0x7f
    inc r9d
    and ecx, 0x80
4:  test r9d, r9d
    jz 3b
    cmp r15d, r14d
    jae 9f
    test ecx, ecx
    jz 5f
    LDBE16 eax, ax, [rbx]
    add rbx, 2
    jmp 6f
5:  movzx eax, byte ptr [rbx]
    inc rbx
6:  add r8d, eax
    cmp r15d, r13d
    jae 7f
    mov [r12 + r15*4], r8d
7:  inc r15d
    dec r9d
    jmp 4b
9:  mov edx, r14d
    mov rax, rbx
    EPILOGUE

# parse_deltas(ptr, out int32*, count) -> rax past them
parse_deltas:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    xor r14d, r14d
1:  cmp r14d, r13d
    jae 9f
    movzx ecx, byte ptr [rbx]
    inc rbx
    mov r9d, ecx                # a run: (control & 0x3f) + 1; 0x80 zeros, 0x40 words, both longs
    and r9d, 0x3f
    inc r9d
    and ecx, 0xc0
2:  test r9d, r9d
    jz 1b
    cmp r14d, r13d
    jae 9f
    cmp ecx, 0x80
    jne 3f
    xor eax, eax
    jmp 6f
3:  cmp ecx, 0x40
    jne 4f
    LDBE16S eax, ax, [rbx]
    add rbx, 2
    jmp 6f
4:  cmp ecx, 0xc0
    jne 5f
    LDBE32 eax, [rbx]
    add rbx, 4
    jmp 6f
5:  movsx eax, byte ptr [rbx]
    inc rbx
6:  mov [r12 + r14*4], eax
    inc r14d
    dec r9d
    jmp 2b
9:  mov rax, rbx
    EPILOGUE

# tuple_scalar(peak*, start* or 0, end*, naxes, coords float*) -> xmm0 how much of the tuple applies
#   (F2DOT14 big-endian tuples): the product over the axes of where the instance sits in its region
tuple_scalar:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    mov r15, r8
    movss xmm7, [rip + v_one]
    xor r9d, r9d
1:  cmp r9d, r14d
    jae 9f
    LDBE16S eax, ax, [rbx + r9*2]
    test eax, eax
    jz 8f                       # no peak on this axis: it does not count
    cvtsi2ss xmm1, eax
    mulss xmm1, [rip + v_inv16384]  # the peak
    movss xmm0, [r15 + r9*4]    # where the instance is
    test r12, r12
    jz 5f
    LDBE16S eax, ax, [r12 + r9*2]   # an intermediate region: start and end
    cvtsi2ss xmm2, eax
    mulss xmm2, [rip + v_inv16384]
    LDBE16S eax, ax, [r13 + r9*2]
    cvtsi2ss xmm3, eax
    mulss xmm3, [rip + v_inv16384]
    comiss xmm0, xmm2
    jb 7f
    comiss xmm0, xmm3
    ja 7f
    comiss xmm0, xmm1
    je 8f
    jb 4f
    movss xmm4, xmm3            # past the peak: (end - c) / (end - peak)
    subss xmm4, xmm0
    movss xmm5, xmm3
    subss xmm5, xmm1
    divss xmm4, xmm5
    mulss xmm7, xmm4
    jmp 8f
4:  movss xmm4, xmm0            # before it: (c - start) / (peak - start)
    subss xmm4, xmm2
    movss xmm5, xmm1
    subss xmm5, xmm2
    divss xmm4, xmm5
    mulss xmm7, xmm4
    jmp 8f
5:  comiss xmm0, xmm1           # no region: c / peak, when c lies between 0 and the peak
    je 8f
    movss xmm4, xmm0
    divss xmm4, xmm1
    xorps xmm2, xmm2
    comiss xmm4, xmm2
    jbe 7f
    movss xmm3, [rip + v_one]
    comiss xmm4, xmm3
    ja 7f
    mulss xmm7, xmm4
    jmp 8f
7:  xorps xmm7, xmm7
    jmp 9f
8:  inc r9d
    jmp 1b
9:  movss xmm0, xmm7
    EPILOGUE

# interp1(orig int*, deltas float*, i, p, q) -> xmm0 point i's delta from the touched p and q on one axis
interp1:
    cvtsi2ss xmm0, dword ptr [rdi + rdx*4]
    cvtsi2ss xmm1, dword ptr [rdi + rcx*4]
    cvtsi2ss xmm2, dword ptr [rdi + r8*4]
    movss xmm3, [rsi + rcx*4]
    movss xmm4, [rsi + r8*4]
    comiss xmm1, xmm2           # (x1, d1) the lower
    jbe 1f
    movss xmm5, xmm1
    movss xmm1, xmm2
    movss xmm2, xmm5
    movss xmm5, xmm3
    movss xmm3, xmm4
    movss xmm4, xmm5
1:  comiss xmm1, xmm2
    jne 2f
    comiss xmm3, xmm4           # at one place: their delta when they agree, else none
    jne 3f
    movss xmm0, xmm3
    ret
3:  xorps xmm0, xmm0
    ret
2:  comiss xmm0, xmm1
    ja 4f
    movss xmm0, xmm3
    ret
4:  comiss xmm0, xmm2
    jb 5f
    movss xmm0, xmm4
    ret
5:  subss xmm0, xmm1            # d1 + (x - x1) * (d2 - d1) / (x2 - x1)
    subss xmm4, xmm3
    mulss xmm0, xmm4
    subss xmm2, xmm1
    divss xmm0, xmm2
    addss xmm0, xmm3
    ret

# iup(npts, base, ncont): td_x and td_y of the points tch leaves out, from the touched ones around them on
#   their contour (each contour on its own; one touched: its delta; none: none)
iup:
    PROLOGUE 48
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov eax, [rip + ol_nc]
    sub eax, edx
    mov [rsp + 12], eax         # its first contour in ol_ends
    mov dword ptr [rsp + 16], 0 # the contour
    mov dword ptr [rsp + 20], 0 # its first point
.Liu_cont:
    mov ecx, [rsp + 16]
    cmp ecx, [rsp + 8]
    jae .Liu_done
    mov eax, [rsp + 12]
    add eax, ecx
    lea rdx, [rip + ol_ends]
    mov eax, [rdx + rax*4]
    sub eax, [rsp + 4]
    mov [rsp + 24], eax         # its last point
    mov r12d, [rsp + 20]
    mov r13d, eax
    cmp r13d, [rsp]
    jae .Liu_next               # (a bad end: left alone)
    cmp r12d, r13d
    ja .Liu_next
    lea r14, [rip + tch]
    mov ecx, r12d               # a touched one?
1:  cmp ecx, r13d
    ja .Liu_next
    cmp byte ptr [r14 + rcx], 0
    jne 2f
    inc ecx
    jmp 1b
2:  mov r15d, r12d              # each left out: the touched before it and after it, around the contour
.Liu_pt:
    cmp r15d, r13d
    ja .Liu_next
    cmp byte ptr [r14 + r15], 0
    jne .Liu_ptn
    mov ebx, r15d               # p: back
3:  cmp ebx, r12d
    jne 31f
    mov ebx, r13d
    jmp 32f
31: dec ebx
32: cmp byte ptr [r14 + rbx], 0
    je 3b
    mov r8d, r15d               # q: on
4:  cmp r8d, r13d
    jne 41f
    mov r8d, r12d
    jmp 42f
41: inc r8d
42: cmp byte ptr [r14 + r8], 0
    je 4b
    mov [rsp + 28], ebx
    mov [rsp + 32], r8d
    lea rdi, [rip + ol_x]
    mov eax, [rsp + 4]
    lea rdi, [rdi + rax*4]
    lea rsi, [rip + td_x]
    mov edx, r15d
    mov ecx, ebx
    call interp1
    lea rax, [rip + td_x]
    movss [rax + r15*4], xmm0
    lea rdi, [rip + ol_y]
    mov eax, [rsp + 4]
    lea rdi, [rdi + rax*4]
    lea rsi, [rip + td_y]
    mov edx, r15d
    mov ecx, [rsp + 28]
    mov r8d, [rsp + 32]
    call interp1
    lea rax, [rip + td_y]
    movss [rax + r15*4], xmm0
.Liu_ptn:
    inc r15d
    jmp .Liu_pt
.Liu_next:
    mov eax, [rsp + 24]
    inc eax
    mov [rsp + 20], eax
    inc dword ptr [rsp + 16]
    jmp .Liu_cont
.Liu_done:
    EPILOGUE

# zero4(ptr, n): n dwords of 0
zero4:
    xor eax, eax
    mov ecx, esi
    rep stosd
    ret

# var_deltas(font, gid, npts, base, ncont) -> eax 1 with vd_x and vd_y (see the top); base < 0: no IUP
#   (a composite's points are its components). Frame: [rsp] gvar, [rsp + 8] axes, [rsp + 12] npts,
#   [rsp + 16] base, [rsp + 20] ncont, [rsp + 24] tuples, [rsp + 28] shared points, [rsp + 32] tuple,
#   [rsp + 36] its index word, [rsp + 40] the shared tuples, [rsp + 48] font, [rsp + 56] points with the
#   phantoms, [rsp + 60] applied, [rsp + 64] scalar, [rsp + 68] the tuple's points (-1 all),
#   [rsp + 72] their list, [rsp + 80] peak, [rsp + 88] start, [rsp + 96] end, [rsp + 104] gid
FN var_deltas
    PROLOGUE 112
    mov [rsp + 48], rdi
    mov [rsp + 104], esi
    mov [rsp + 12], edx
    mov [rsp + 16], ecx
    mov [rsp + 20], r8d
    mov dword ptr [rsp + 60], 0
    lea eax, [rdx + 4]
    mov [rsp + 56], eax
    cmp eax, VMAX
    ja .Lvd_done
    lea rdi, [rip + vd_x]
    mov esi, eax
    call zero4
    lea rdi, [rip + vd_y]
    mov esi, [rsp + 56]
    call zero4
    mov rax, [rsp + 48]
    mov rbx, [rax + FONT_gvar]
    test rbx, rbx
    jz .Lvd_done
    mov [rsp], rbx
    LDBE16 eax, ax, [rbx + 4]   # its axes: the instance's
    mov [rsp + 8], eax
    mov rcx, [rsp + 48]
    cmp eax, [rcx + FONT_naxes]
    jne .Lvd_done
    LDBE32 eax, [rbx + 8]       # the shared tuples
    add rax, rbx
    mov [rsp + 40], rax
    LDBE16 eax, ax, [rbx + 12]  # glyphCount
    mov esi, [rsp + 104]
    cmp esi, eax
    jae .Lvd_done
    LDBE16 ecx, cx, [rbx + 14]  # flags: 1 the offsets are 32-bit
    LDBE32 r9d, [rbx + 16]      # the data's array
    test ecx, 1
    jz 1f
    LDBE32 eax, [rbx + rsi*4 + 20]
    LDBE32 edx, [rbx + rsi*4 + 24]
    jmp 2f
1:  LDBE16 eax, ax, [rbx + rsi*2 + 20]
    LDBE16 edx, dx, [rbx + rsi*2 + 22]
    add eax, eax
    add edx, edx
2:  cmp edx, eax
    jbe .Lvd_done               # no variations of its own
    lea r12, [rbx + r9]
    add r12, rax                # its GlyphVariationData
    LDBE16 eax, ax, [r12]
    mov ecx, eax
    and ecx, 0xfff
    mov [rsp + 24], ecx
    and eax, 0x8000
    mov [rsp + 28], eax
    LDBE16 edx, dx, [r12 + 2]
    lea r13, [r12 + rdx]        # the serialized data
    lea r14, [r12 + 4]          # the tuples' headers
    mov dword ptr [rip + sp_n], -1  # no shared points: a tuple without its own names every point
    cmp dword ptr [rsp + 28], 0
    je 3f
    mov rdi, r13
    lea rsi, [rip + sp_list]
    mov edx, VMAX
    call parse_points
    mov r13, rax
    mov [rip + sp_n], edx
3:  mov dword ptr [rsp + 32], 0
.Lvd_tuple:
    mov eax, [rsp + 32]
    cmp eax, [rsp + 24]
    jae .Lvd_done
    inc dword ptr [rsp + 32]
    LDBE16 r15d, r15w, [r14]    # its data's size
    LDBE16 eax, ax, [r14 + 2]   # its index word
    mov [rsp + 36], eax
    add r14, 4
    mov ecx, [rsp + 8]
    add ecx, ecx                # a tuple's bytes
    test eax, 0x8000
    jz 4f
    mov [rsp + 80], r14         # its peak, embedded
    add r14, rcx
    jmp 5f
4:  and eax, 0xfff              # its peak, shared
    imul eax, ecx
    add rax, [rsp + 40]
    mov [rsp + 80], rax
5:  mov qword ptr [rsp + 88], 0
    test dword ptr [rsp + 36], 0x4000
    jz 6f
    mov [rsp + 88], r14         # an intermediate region
    add r14, rcx
    mov [rsp + 96], r14
    add r14, rcx
6:  mov rbx, r13                # its data; the next tuple's after it
    add r13, r15
    mov rdi, [rsp + 80]
    mov rsi, [rsp + 88]
    mov rdx, [rsp + 96]
    mov ecx, [rsp + 8]
    mov rax, [rsp + 48]
    mov r8, [rax + FONT_coord]
    call tuple_scalar
    xorps xmm1, xmm1
    comiss xmm0, xmm1
    je .Lvd_tuple               # not at this instance
    movss [rsp + 64], xmm0
    lea rax, [rip + sp_list]    # its points: its own, else the glyph's shared ones
    mov [rsp + 72], rax
    mov eax, [rip + sp_n]
    mov [rsp + 68], eax
    test dword ptr [rsp + 36], 0x2000
    jz 7f
    mov rdi, rbx
    lea rsi, [rip + pts]
    mov edx, VMAX
    call parse_points
    mov rbx, rax
    mov [rsp + 68], edx
    lea rax, [rip + pts]
    mov [rsp + 72], rax
7:  mov r12d, [rsp + 68]        # how many deltas: every point's, or the list's
    cmp r12d, -1
    jne 8f
    mov r12d, [rsp + 56]
8:  cmp r12d, VMAX
    ja .Lvd_tuple
    mov rdi, rbx
    lea rsi, [rip + raw_x]
    mov edx, r12d
    call parse_deltas
    mov rdi, rax
    lea rsi, [rip + raw_y]
    mov edx, r12d
    call parse_deltas
    mov dword ptr [rsp + 60], 1
    movss xmm6, [rsp + 64]
    cmp dword ptr [rsp + 68], -1
    jne .Lvd_some
    xor ecx, ecx                # every point: added as they are
    lea r8, [rip + raw_x]
    lea r9, [rip + raw_y]
    lea r10, [rip + vd_x]
    lea r11, [rip + vd_y]
9:  cmp ecx, r12d
    jae .Lvd_tuple
    cvtsi2ss xmm0, dword ptr [r8 + rcx*4]
    mulss xmm0, xmm6
    addss xmm0, [r10 + rcx*4]
    movss [r10 + rcx*4], xmm0
    cvtsi2ss xmm0, dword ptr [r9 + rcx*4]
    mulss xmm0, xmm6
    addss xmm0, [r11 + rcx*4]
    movss [r11 + rcx*4], xmm0
    inc ecx
    jmp 9b
.Lvd_some:                      # some: placed, the rest interpolated (a simple glyph), then added
    lea rdi, [rip + td_x]
    mov esi, [rsp + 56]
    call zero4
    lea rdi, [rip + td_y]
    mov esi, [rsp + 56]
    call zero4
    lea rdi, [rip + tch]
    mov ecx, [rsp + 56]
    xor eax, eax
    rep stosb
    xor ecx, ecx
    mov r10, [rsp + 72]
10: cmp ecx, r12d
    jae 11f
    mov edx, [r10 + rcx*4]
    cmp edx, [rsp + 56]
    jae 101f
    lea rax, [rip + raw_x]
    cvtsi2ss xmm0, dword ptr [rax + rcx*4]
    lea rax, [rip + td_x]
    movss [rax + rdx*4], xmm0
    lea rax, [rip + raw_y]
    cvtsi2ss xmm0, dword ptr [rax + rcx*4]
    lea rax, [rip + td_y]
    movss [rax + rdx*4], xmm0
    lea rax, [rip + tch]
    mov byte ptr [rax + rdx], 1
101: inc ecx
    jmp 10b
11: cmp dword ptr [rsp + 16], 0
    jl 12f
    mov edi, [rsp + 12]
    mov esi, [rsp + 16]
    mov edx, [rsp + 20]
    call iup
12: movss xmm6, [rsp + 64]
    xor ecx, ecx
    lea r8, [rip + td_x]
    lea r9, [rip + td_y]
    lea r10, [rip + vd_x]
    lea r11, [rip + vd_y]
13: cmp ecx, [rsp + 56]
    jae .Lvd_tuple
    movss xmm0, [r8 + rcx*4]
    mulss xmm0, xmm6
    addss xmm0, [r10 + rcx*4]
    movss [r10 + rcx*4], xmm0
    movss xmm0, [r9 + rcx*4]
    mulss xmm0, xmm6
    addss xmm0, [r11 + rcx*4]
    movss [r11 + rcx*4], xmm0
    inc ecx
    jmp 13b
.Lvd_done:
    mov eax, [rsp + 60]
    EPILOGUE

# FN var_phantom_adv(npts): var_adv, the advance's change: the right phantom's x delta less the left's
FN var_phantom_adv
    lea rax, [rip + vd_x]
    movss xmm0, [rax + rdi*4 + 4]
    subss xmm0, [rax + rdi*4]
    movss [rip + var_adv], xmm0
    ret

# FN var_composite(font, gid, first component*, depth) -> rax a (dx, dy) float pair a component, or 0
#   (mem_free it); depth 0: var_adv too
FN var_composite
    PROLOGUE 16
    mov rbx, rdi
    mov r12d, esi
    mov r14d, ecx
    xor r13d, r13d              # its components: counted through their flags
1:  LDBE16 eax, ax, [rdx]
    inc r13d
    mov ecx, 4                  # flags and glyph, then the arguments: words (1) or bytes
    add ecx, 2
    test eax, 1
    jz 2f
    add ecx, 2
2:  test eax, 8                 # a scale, an x and y scale, or a 2x2
    jz 3f
    add ecx, 2
3:  test eax, 0x40
    jz 4f
    add ecx, 4
4:  test eax, 0x80
    jz 5f
    add ecx, 8
5:  add rdx, rcx
    cmp r13d, 256
    jae 9f
    test eax, 0x20
    jnz 1b
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    mov ecx, -1
    xor r8d, r8d
    call var_deltas
    test eax, eax
    jz 9f
    test r14d, r14d
    jnz 6f
    mov edi, r13d
    call var_phantom_adv
6:  mov edi, r13d
    shl edi, 3
    call mem_alloc
    xor ecx, ecx
    lea r8, [rip + vd_x]
    lea r9, [rip + vd_y]
7:  cmp ecx, r13d
    jae 8f
    movss xmm0, [r8 + rcx*4]
    movss [rax + rcx*8], xmm0
    movss xmm0, [r9 + rcx*4]
    movss [rax + rcx*8 + 4], xmm0
    inc ecx
    jmp 7b
8:  EPILOGUE
9:  xor eax, eax
    EPILOGUE

# fixed(ptr) -> xmm0 a big-endian 16.16 number
fixed:
    LDBE32 eax, [rdi]
    cvtsi2ss xmm0, eax
    mulss xmm0, [rip + v_inv65536]
    ret

# FN font_variant(font, wght) -> FONT* or 0 (see the top)
FN font_variant
    PROLOGUE 48
    mov rbx, rdi
    mov [rsp], esi
    mov r12, [rbx + FONT_fvar]
    test r12, r12
    jz .Lfv_none
    cmp qword ptr [rbx + FONT_gvar], 0
    je .Lfv_none
    LDBE16 r13d, r13w, [r12 + 8]    # axisCount
    test r13d, r13d
    jz .Lfv_none
    cmp r13d, AXES_MAX
    ja .Lfv_none
    LDBE16 eax, ax, [r12 + 4]       # the axes, each axisSize bytes
    lea r14, [r12 + rax]
    LDBE16 r15d, r15w, [r12 + 10]
    xor ecx, ecx
1:  cmp ecx, r13d
    jae .Lfv_none
    cmp dword ptr [r14], 0x74686777 # "wght"
    je 2f
    add r14, r15
    inc ecx
    jmp 1b
2:  mov [rsp + 4], ecx              # its axis
    lea rdi, [r14 + 4]
    call fixed
    movss [rsp + 8], xmm0           # min
    lea rdi, [r14 + 8]
    call fixed
    movss [rsp + 12], xmm0          # default
    lea rdi, [r14 + 12]
    call fixed
    movss [rsp + 16], xmm0          # max
    cvtsi2ss xmm0, dword ptr [rsp]
    minss xmm0, [rsp + 16]
    maxss xmm0, [rsp + 8]
    movss xmm1, [rsp + 12]
    comiss xmm0, xmm1
    jbe .Lfv_none                   # no heavier than its default: nothing to make
    subss xmm0, xmm1                # normalized: (v - default) / (max - default)
    movss xmm2, [rsp + 16]
    subss xmm2, xmm1
    xorps xmm3, xmm3
    comiss xmm2, xmm3
    jbe .Lfv_none
    divss xmm0, xmm2
    movss [rsp + 20], xmm0
    mov r12, [rbx + FONT_avar]      # avar: the axis's map, its segments' (from, to) pairs
    test r12, r12
    jz 6f
    LDBE16 eax, ax, [r12 + 6]
    cmp eax, r13d
    jne 6f
    add r12, 8
    xor ecx, ecx
3:  cmp ecx, [rsp + 4]
    jae 4f
    LDBE16 eax, ax, [r12]
    lea r12, [r12 + rax*4 + 2]
    inc ecx
    jmp 3b
4:  LDBE16 r14d, r14w, [r12]        # its pairs
    add r12, 2
    cmp r14d, 2
    jb 6f
    xor ecx, ecx
5:  lea eax, [rcx + 1]
    cmp eax, r14d
    jae 6f
    LDBE16S eax, ax, [r12 + rcx*4 + 4]  # the next pair's from: the segment holds n
    cvtsi2ss xmm1, eax
    mulss xmm1, [rip + v_inv16384]
    movss xmm0, [rsp + 20]
    comiss xmm0, xmm1
    jbe 51f
    inc ecx
    jmp 5b
51: LDBE16S eax, ax, [r12 + rcx*4]      # from0, to0, from1 (xmm1), to1
    cvtsi2ss xmm2, eax
    mulss xmm2, [rip + v_inv16384]
    LDBE16S eax, ax, [r12 + rcx*4 + 2]
    cvtsi2ss xmm3, eax
    mulss xmm3, [rip + v_inv16384]
    LDBE16S eax, ax, [r12 + rcx*4 + 6]
    cvtsi2ss xmm4, eax
    mulss xmm4, [rip + v_inv16384]
    movss xmm5, xmm1
    subss xmm5, xmm2
    xorps xmm6, xmm6
    comiss xmm5, xmm6
    jbe 6f
    subss xmm0, xmm2                # to0 + (n - from0) * (to1 - to0) / (from1 - from0)
    subss xmm4, xmm3
    mulss xmm0, xmm4
    divss xmm0, xmm5
    addss xmm0, xmm3
    movss [rsp + 20], xmm0
6:  mov edi, r13d                   # its coordinates: the weight's, 0 the other axes
    call mem_alloc
    mov r14, rax
    mov ecx, [rsp + 4]
    movss xmm0, [rsp + 20]
    movss [r14 + rcx*4], xmm0
    mov edi, FONT_SIZE
    call mem_alloc
    mov r15, rax
    mov rdi, rax
    mov rsi, rbx
    mov edx, FONT_SIZE
    call memcpy
    mov [r15 + FONT_coord], r14
    mov [r15 + FONT_naxes], r13d
    mov dword ptr [r15 + FONT_boldst], 1   # an instance has no bold of its own
    mov qword ptr [r15 + FONT_bold], 0
    mov rax, r15
    EPILOGUE
.Lfv_none:
    xor eax, eax
    EPILOGUE

# FN font_bold(font) -> FONT* or 0: its wght 700 instance, made the first time it is asked for
FN font_bold
    PROLOGUE
    mov rbx, rdi
    xor eax, eax
    test rbx, rbx
    jz 9f
    cmp dword ptr [rbx + FONT_boldst], 0
    jne 8f
    mov dword ptr [rbx + FONT_boldst], 1
    mov rdi, rbx
    mov esi, 700
    call font_variant
    test rax, rax
    jnz 7f
    mov rdi, rbx                # no weight axis: its family's Bold file
    call bold_file
    test rax, rax
    jnz 7f
    mov rdi, rbx                # nor that: a system font's bold
    call sys_bold
    test rax, rax
    jz 8f
7:  mov [rbx + FONT_bold], rax
    mov dword ptr [rbx + FONT_boldst], 2
8:  mov rax, [rbx + FONT_bold]
9:  EPILOGUE

# bold_file(font) -> FONT* or 0: the Bold file of a font file's family, beside it: the file's name with
#   what follows its last "-" (Regular, Medium) as "Bold", or "-Bold" before the extension of a name
#   without one. 0 for a built-in font, a file that is the Bold one, and where no such file loads.
bold_file:
    PROLOGUE
    mov r12, [rdi + FONT_path]
    test r12, r12
    jz 9f
    mov rdi, r12
    call strlen
    mov r13, rax
    cmp r13, 4000
    ja 9f
    mov r14, r13                # the extension's dot
1:  dec r14
    js 9f
    movzx eax, byte ptr [r12 + r14]
    cmp eax, '/'
    je 9f
    cmp eax, '.'
    jne 1b
    mov r15, r14                # the last "-" of the name, else the dot
2:  dec r15
    js 3f
    movzx eax, byte ptr [r12 + r15]
    cmp eax, '/'
    je 3f
    cmp eax, '-'
    jne 2b
    jmp 4f
3:  mov r15, r14
4:  lea rdi, [rip + bf_path]
    mov rsi, r12
    mov rcx, r15
    rep movsb
    lea rsi, [rip + .Lbf_bold]
    mov ecx, 5
    rep movsb
    lea rsi, [r12 + r14]
    mov rcx, r13
    sub rcx, r14
    inc rcx                     # with its NUL
    rep movsb
    mov rdi, r12                # the Bold file itself has no bolder one
    mov rsi, r13
    lea rdx, [rip + bf_path]
    call str_eq_cstr
    test eax, eax
    jnz 9f
    lea rdi, [rip + bf_path]
    call file_read_all
    test rax, rax
    jz 9f
    mov rbx, rax
    mov rdi, rax
    mov rsi, rdx
    call font_load
    test rax, rax
    jnz 8f
    mov rdi, rbx
    call mem_free
    jmp 9f
8:  mov dword ptr [rax + FONT_boldst], 1   # and none of its own
    EPILOGUE
9:  xor eax, eax
    EPILOGUE

# sys_bold(font) -> FONT* or 0: the bold of a system font, for a font with no bold of its own or beside
#   it: a fixed-width one for a fixed-width font ("i" as wide as "M"), else a proportional one; the first
#   of sysb_mono or sysb_prop that loads, read once. A fixed-width one is marked (FONT_boldst 3) so that
#   face_bold makes its glyphs as wide as the font's cell.
sys_bold:
    PROLOGUE 16
    mov rbx, rdi
    mov esi, 'i'
    call font_glyph_index
    mov rdi, rbx
    mov esi, eax
    call font_advance
    mov r12d, eax
    mov rdi, rbx
    mov esi, 'M'
    call font_glyph_index
    mov rdi, rbx
    mov esi, eax
    call font_advance
    xor r13d, r13d              # 0 fixed-width, 1 proportional
    cmp eax, r12d
    je 1f
    mov r13d, 1
1:  lea rax, [rip + sysb_state]
    cmp byte ptr [rax + r13], 0
    jne 8f
    mov byte ptr [rax + r13], 1
    lea r14, [rip + sysb_mono]
    test r13d, r13d
    jz 2f
    lea r14, [rip + sysb_prop]
2:  mov rdi, [r14]
    test rdi, rdi
    jz 8f
    mov r15d, [r14 + 8]         # its face in a collection
    add r14, 16
.ifdef WINDOWS
    call win_read_font
.else
    call file_read_all
.endif
    test rax, rax
    jz 2b
    mov [rsp], rax
    mov rdi, rax
    mov rsi, rdx
    mov edx, r15d
    call font_load_face
    test rax, rax
    jnz 3f
    mov rdi, [rsp]
    call mem_free
    jmp 2b
3:  mov [rsp + 8], rax
    mov rdi, rax
    mov esi, 700
    call font_variant
    test rax, rax
    jnz 4f
    mov rax, [rsp + 8]          # no weight axis: a Bold file as it is
4:  mov ecx, 1
    test r13d, r13d
    jnz 5f
    mov ecx, 3
5:  mov [rax + FONT_boldst], ecx
    lea rcx, [rip + sysb_font]
    mov [rcx + r13*8], rax
8:  lea rcx, [rip + sysb_font]
    mov rax, [rcx + r13*8]
    EPILOGUE

.section .rodata
.Lbf_bold: .asciz "-Bold"
.p2align 3
# a path and its face: fonts with a weight axis, or the Bold file of a family
sysb_mono:
.ifdef WINDOWS
    .quad .Lsb_w1, 0, .Lsb_w2, 0, 0
.else
.ifdef MACOS
    .quad .Lsb_m1, 0, .Lsb_m2, 1, 0
.else
    .quad .Lsb_l1, 0, .Lsb_l2, 0, .Lsb_l3, 0, .Lsb_l4, 0, 0
.endif
.endif
sysb_prop:
.ifdef WINDOWS
    .quad .Lsb_w3, 0, .Lsb_w4, 0, 0
.else
.ifdef MACOS
    .quad .Lsb_m3, 0, .Lsb_m4, 0, 0
.else
    .quad .Lsb_l5, 0, .Lsb_l6, 0, .Lsb_l7, 0, .Lsb_l8, 0, 0
.endif
.endif
.Lsb_w1: .asciz "Fonts/consolab.ttf"
.Lsb_w2: .asciz "Fonts/courbd.ttf"
.Lsb_w3: .asciz "Fonts/segoeuib.ttf"
.Lsb_w4: .asciz "Fonts/arialbd.ttf"
.Lsb_m1: .asciz "/System/Library/Fonts/SFNSMono.ttf"
.Lsb_m2: .asciz "/System/Library/Fonts/Menlo.ttc"
.Lsb_m3: .asciz "/System/Library/Fonts/SFNS.ttf"
.Lsb_m4: .asciz "/System/Library/Fonts/Supplemental/Arial Bold.ttf"
.Lsb_l1: .asciz "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf"
.Lsb_l2: .asciz "/usr/share/fonts/TTF/DejaVuSansMono-Bold.ttf"
.Lsb_l3: .asciz "/usr/share/fonts/truetype/liberation/LiberationMono-Bold.ttf"
.Lsb_l4: .asciz "/usr/share/fonts/liberation-mono/LiberationMono-Bold.ttf"
.Lsb_l5: .asciz "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
.Lsb_l6: .asciz "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf"
.Lsb_l7: .asciz "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf"
.Lsb_l8: .asciz "/usr/share/fonts/liberation-sans/LiberationSans-Bold.ttf"
.bss
.p2align 3
sysb_font: .zero 16             # sys_bold's: fixed-width, proportional
sysb_state: .zero 2             #   1 once looked for
bf_path: .zero 4100
.text

# FN face_bold(face) -> FACE* or 0: its font's bold instance at its size and slant (FACE_boldf, made again
#   when the face's font or size changed); g_face_gen stays
FN face_bold
    PROLOGUE
    mov rbx, rdi
    mov rdi, [rbx + FACE_font]
    call font_bold
    test rax, rax
    jz 9f
    mov r12, rax
    mov r13, [rbx + FACE_boldf]
    test r13, r13
    jnz 1f
    mov edi, FACE_SIZE
    call mem_alloc
    mov r13, rax
    mov [rbx + FACE_boldf], r13
    jmp 2f
1:  cmp [r13 + FACE_font], r12
    jne 2f
    mov eax, [rbx + FACE_px]
    cmp eax, [r13 + FACE_px]
    jne 2f
    mov eax, [rbx + FACE_oblique]
    cmp eax, [r13 + FACE_oblique]
    je 3f
2:  mov r14d, [rip + g_face_gen]
    mov rdi, r13
    mov rsi, r12
    mov edx, [rbx + FACE_px]
    call face_init
    mov dword ptr [r13 + FACE_xsq], 0
    cmp dword ptr [r12 + FONT_boldst], 3    # a system font's bold (sys_bold): narrowed or widened to
    jne 21f                                 #   this face's cell, so columns still line up
    mov eax, [r13 + FACE_cellw]
    mov ecx, [rbx + FACE_cellw]
    test eax, eax
    jz 21f
    test ecx, ecx
    jz 21f
    cmp eax, ecx
    je 21f
    cvtsi2ss xmm0, ecx          # its glyphs as high as the font's, and as wide as its cell
    cvtsi2ss xmm1, eax
    divss xmm0, xmm1
    movss [r13 + FACE_xsq], xmm0
    mov [r13 + FACE_cellw], ecx
21: mov [rip + g_face_gen], r14d
    mov eax, [rbx + FACE_oblique]
    mov [r13 + FACE_oblique], eax
    mov eax, [rbx + FACE_embolden]
    mov [r13 + FACE_embolden], eax
3:  mov rax, r13
    EPILOGUE
9:  xor eax, eax
    EPILOGUE

# put_int(sb, value): its decimal digits, "-" first when below 0
put_int:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    test r12d, r12d
    jns 1f
    mov esi, '-'
    call sb_push_byte
    neg r12d
1:  mov rdi, rbx
    mov esi, r12d
    call sb_push_u64
    EPILOGUE

# FN fontvar_glyph_dump(sb, args, len): print-glyph (see the top). Frame: [rsp] sb, [rsp + 8] path,
#   [rsp + 16] font, [rsp + 24] cp, [rsp + 28] wght, [rsp + 32] gid, [rsp + 40] the args' end
FN fontvar_glyph_dump
    PROLOGUE 48
    mov [rsp], rdi
    lea rax, [rsi + rdx]
    mov [rsp + 40], rax
    mov rbx, rsi
    xor ecx, ecx                # the path: to its blank
1:  cmp rcx, rdx
    jae 9f
    cmp byte ptr [rbx + rcx], ' '
    je 2f
    inc rcx
    jmp 1b
2:  mov r12, rcx
    mov rdi, rbx
    mov rsi, rcx
    call mem_dup
    mov [rsp + 8], rax
    lea rdi, [rbx + r12 + 1]
    mov rsi, [rsp + 40]
    sub rsi, rdi
    mov r13, rdi
    call parse_u64
    mov [rsp + 24], eax
    lea rdi, [r13 + rdx + 1]
    mov rsi, [rsp + 40]
    sub rsi, rdi
    jle 3f
    call parse_u64
    jmp 4f
3:  xor eax, eax
4:  mov [rsp + 28], eax
    mov rdi, [rsp + 8]
    call file_read_all
    test rax, rax
    jz 9f
    mov rdi, rax
    mov rsi, rdx
    call font_load
    test rax, rax
    jz 9f
    mov [rsp + 16], rax
    cmp dword ptr [rsp + 28], 0
    je 5f
    mov rdi, rax
    mov esi, [rsp + 28]
    call font_variant
    test rax, rax
    jz 5f
    mov [rsp + 16], rax
5:  mov rdi, [rsp + 16]
    mov esi, [rsp + 24]
    call font_glyph_index
    mov [rsp + 32], eax
    mov dword ptr [rip + ol_n], 0
    mov dword ptr [rip + ol_nc], 0
    mov dword ptr [rip + var_adv], 0
    mov rdi, [rsp + 16]
    mov esi, eax
    xor edx, edx
    lea rcx, [rip + xform_identity]
    call decode_glyph_any
    mov rdi, [rsp]
    lea rsi, [rip + .Ld_gid]
    call sb_push_cstr
    mov rdi, [rsp]
    mov esi, [rsp + 32]
    call put_int
    mov rdi, [rsp]
    lea rsi, [rip + .Ld_n]
    call sb_push_cstr
    mov rdi, [rsp]
    mov esi, [rip + ol_n]
    call put_int
    mov rdi, [rsp]
    lea rsi, [rip + .Ld_adv]
    call sb_push_cstr
    mov rdi, [rsp + 16]
    mov esi, [rsp + 32]
    call font_advance
    cvtsi2ss xmm0, eax
    addss xmm0, [rip + var_adv]
    roundss xmm0, xmm0, 0
    cvtss2si esi, xmm0
    mov rdi, [rsp]
    call put_int
    mov rdi, [rsp]
    mov esi, 10
    call sb_push_byte
    xor r14d, r14d
6:  cmp r14d, [rip + ol_n]
    jae 9f
    lea rax, [rip + ol_x]
    movss xmm0, [rax + r14*4]
    roundss xmm0, xmm0, 0
    cvtss2si esi, xmm0
    mov rdi, [rsp]
    call put_int
    mov rdi, [rsp]
    mov esi, ' '
    call sb_push_byte
    lea rax, [rip + ol_y]
    movss xmm0, [rax + r14*4]
    roundss xmm0, xmm0, 0
    cvtss2si esi, xmm0
    mov rdi, [rsp]
    call put_int
    mov rdi, [rsp]
    mov esi, 10
    call sb_push_byte
    inc r14d
    jmp 6b
9:  xor eax, eax
    EPILOGUE

.section .rodata
.p2align 2
v_one: .float 1.0
v_inv16384: .float 0.00006103515625
v_inv65536: .float 0.0000152587890625
.Ld_gid: .asciz "gid="
.Ld_n: .asciz " n="
.Ld_adv: .asciz " adv="
