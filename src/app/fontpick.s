# installed fonts: the list behind the button beside a font setting (the families, then a family's
# styles), and the font files the settings name, each read once
.include "flint.inc"

.equ TAG_name, 0x656d616e
.equ TAG_glyf, 0x66796c67
.equ TAG_post, 0x74736f70
.equ TAG_os2, 0x322f534f

.equ FP_DEPTH, 4                # folders below a font folder that are read
.equ FP_MAX, 4000               # faces listed
.equ FP_TTC_MAX, 64             # faces of a collection
.equ FP_TABLES_MAX, 256         # tables of a face
.equ FP_NAME_MAX, 1 << 20       # a name table's bytes
.equ FP_PREVIEW_MAX, 8 << 20    # a larger file is not read to preview its row, only once chosen
.equ FONT_HDR_MONO, -2          # a row's data: the title over the fixed-pitch families (palette.s)
.equ FONT_HDR_OTHER, -3         # and the one over the others
.equ FF_MONO, 1
.equ FF_ITALIC, 2

STRUCT
F FF_family, 8          # owned cstr
F FF_style, 8           # owned cstr
F FF_value, 8           # owned cstr, the setting's value: the file, "#N" after it for face N of a collection
F FF_detail, 8          # a family's first face: its row's detail (owned), "4 styles" or its one style
F FF_size, 8            # the file's bytes
F FF_weight, 4
F FF_flags, 4
F FF_count, 4           # a family's first face: its faces; 0 on the others
F FF_width, 4           # OS/2's width class: 5 is normal, condensed below, expanded above
ENDSTRUCT FF_SIZE

STRUCT
F FC_path, 8            # owned cstr: the value it was read for
F FC_stamp, 8           # the file then (file_stamp)
F FC_font, 8
ENDSTRUCT FC_SIZE

.bss
.p2align 3
fp_faces: .zero VEC_SIZE        # FF: by family, weight and style
fp_cache: .zero VEC_SIZE        # FC
fp_tmp: .zero SB_SIZE
fp_set: .quad 0                 # the setting the list picks for (SET*)
fp_nm: .quad 0                  # the name table being read
fp_nm_len: .quad 0
fp_nm_so: .quad 0               # where its strings start
fp_path: .quad 0                # the file being read
fp_fsize: .quad 0
fp_fd: .long 0
fp_scanned: .long 0
fp_level: .long 0               # 0 the families, 1 a family's styles
fp_family: .long 0              # its first face
fp_hdr: .zero 96
fp_offs: .zero 4 * FP_TTC_MAX
fp_dir: .zero 16 * FP_TABLES_MAX
fp_rec: .zero FF_SIZE
fp_saved: .zero 4096            # the setting's value while rows are previewed
fc_path: .zero 4096

.text

# font_cached(value cstr) -> FONT* or 0: the font file a setting names, read once for as long as
#   the file stays as it is. "#N" after the path is face N of a TrueType collection.
FN font_cached
    PROLOGUE 16
    mov r12, rdi
    cmp byte ptr [r12], 0
    je .Lfc_fail
    call strlen
    cmp rax, 4095
    ja .Lfc_fail
    mov [rsp], rax
    lea rdi, [rip + fc_path]
    mov rsi, r12
    lea rcx, [rax + 1]
    rep movsb
    xor r13d, r13d              # the face
    lea rdi, [rip + fc_path]
    call file_stamp
    test rax, rax
    jnz .Lfc_have
    # no such file: "#N" after the path
    mov rcx, [rsp]
    lea rdx, [rip + fc_path]
1:  test rcx, rcx
    jz .Lfc_fail
    dec rcx
    cmp byte ptr [rdx + rcx], '#'
    jne 1b
    mov byte ptr [rdx + rcx], 0
    lea rdi, [rdx + rcx + 1]
    mov rsi, [rsp]
    sub rsi, rcx
    dec rsi                     # the digits
    test rsi, rsi
    jz .Lfc_fail
    mov rbx, rsi
    call parse_u64
    cmp rdx, rbx
    jne .Lfc_fail
    cmp rax, FP_TTC_MAX
    jae .Lfc_fail
    mov r13d, eax
    lea rdi, [rip + fc_path]
    call file_stamp
    test rax, rax
    jz .Lfc_fail
.Lfc_have:
    mov r14, rax
    xor ebx, ebx
2:  cmp rbx, [rip + fp_cache + VEC_len]
    jae 4f
    imul r15, rbx, FC_SIZE
    add r15, [rip + fp_cache + VEC_ptr]
    inc rbx
    cmp [r15 + FC_stamp], r14
    jne 2b
    mov rdi, r12
    mov rsi, [rsp]
    mov rdx, [r15 + FC_path]
    call str_eq_cstr
    test eax, eax
    jz 2b
    mov rax, [r15 + FC_font]
    EPILOGUE
4:  lea rdi, [rip + fc_path]
    call file_read_all
    test rax, rax
    jz .Lfc_fail
    mov r15, rax
    mov rdi, rax
    mov rsi, rdx
    mov edx, r13d
    call font_load_face
    test rax, rax
    jnz 5f
    mov rdi, r15
    call mem_free
    jmp .Lfc_fail
5:  mov r15, rax
    mov rdi, r12
    mov rsi, [rsp]
    call mem_dup
    mov r13, rax
    mov [r15 + FONT_path], r13  # where its family's Bold file is looked for (font_bold)
    lea rdi, [rip + fp_cache]
    mov esi, FC_SIZE
    call vec_push
    mov [rax + FC_path], r13
    mov [rax + FC_stamp], r14
    mov [rax + FC_font], r15
    mov rax, r15
    EPILOGUE
.Lfc_fail:
    xor eax, eax
    EPILOGUE

# ---------------------------------------------------------------- the installed faces

# fp_scan(): the faces in the user's and the system's font folders, read once
fp_scan:
    PROLOGUE
    cmp dword ptr [rip + fp_scanned], 0
    jne 9f
    mov dword ptr [rip + fp_scanned], 1
    # the user's folders first: of two files with the same face the first read is kept
    lea rbx, [rip + fp_dirs]
1:  mov r12, [rbx + 8]          # the folder
    test r12, r12
    jz 4f
    mov rdi, [rbx]              # under what this variable names, or as it is
    add rbx, 16
    test rdi, rdi
    jz 2f
    call getenv
    test rax, rax
    jz 1b
    cmp byte ptr [rax], 0
    je 1b
    mov rdi, rax
    mov rsi, r12
    call path_join
    mov r13, rax
    mov rdi, rax
    xor esi, esi
    call fp_scan_dir
    mov rdi, r13
    call mem_free
    jmp 1b
2:  mov rdi, r12
    xor esi, esi
    call fp_scan_dir
    jmp 1b
4:  call fp_sort
    call fp_group
9:  EPILOGUE

# fp_scan_dir(path, depth)
fp_scan_dir:
    PROLOGUE 16
    mov [rsp], rdi              # the callback's: the folder, and how deep it is
    mov [rsp + 8], rsi
    lea rsi, [rip + fp_entry]
    mov rdx, rsp
    call dir_each
    EPILOGUE

# fp_entry(ctx, name, is_dir): a font file's faces; a folder's files
fp_entry:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    cmp qword ptr [rip + fp_faces + VEC_len], FP_MAX
    jae 9f
    mov rdi, [r12]
    mov rsi, r13
    call path_join
    mov rbx, rax
    test r14d, r14d
    jz 1f
    mov rsi, [r12 + 8]
    cmp rsi, FP_DEPTH
    jae 8f
    inc rsi
    mov rdi, rbx
    call fp_scan_dir
    jmp 8f
1:  mov rdi, rbx
    call strlen
    mov rdi, rbx
    mov rsi, rax
    call path_ext
    mov r14, rax
    mov r15, rdx
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [rip + .Lttf]
    mov ecx, 3
    call str_ieq
    test eax, eax
    jnz 2f
    mov rdi, r14
    mov rsi, r15
    lea rdx, [rip + .Lttc]
    mov ecx, 3
    call str_ieq
    test eax, eax
    jz 8f
2:  mov rdi, rbx
    call fp_scan_file
8:  mov rdi, rbx
    call mem_free
9:  EPILOGUE

# fp_read(offset, buf, n) -> eax 1 when the file being read (fp_fd) has those bytes, now in buf
fp_read:
    PROLOGUE
    mov r12, rsi
    mov r13, rdx
    mov rsi, rdi
    add rdi, rdx
    cmp rdi, [rip + fp_fsize]
    ja 8f
    mov edi, [rip + fp_fd]
    xor edx, edx
    SYS SYS_lseek
    test rax, rax
    js 8f
    xor r14d, r14d
1:  cmp r14, r13
    jae 7f
    mov edi, [rip + fp_fd]
    lea rsi, [r12 + r14]
    mov rdx, r13
    sub rdx, r14
    SYS SYS_read
    cmp rax, -EINTR
    je 1b
    test rax, rax
    jle 8f
    add r14, rax
    jmp 1b
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# fp_scan_file(path): its faces, without reading more of it than their tables' places and names
fp_scan_file:
    PROLOGUE
    mov [rip + fp_path], rdi
    call file_open_read
    test rax, rax
    js 9f
    mov [rip + fp_fd], eax
    mov edi, eax
    call file_size
    test rax, rax
    js 8f
    mov [rip + fp_fsize], rax
    xor edi, edi
    lea rsi, [rip + fp_hdr]
    mov edx, 12
    call fp_read
    test eax, eax
    jz 8f
    cmp dword ptr [rip + fp_hdr], 0x66637474    # ttcf: a collection's faces
    je 1f
    xor edi, edi
    xor esi, esi
    call fp_scan_face
    jmp 8f
1:  LDBE32 eax, [rip + fp_hdr + 8]
    mov r12d, eax
    test r12d, r12d
    jz 8f
    cmp r12d, FP_TTC_MAX
    jbe 2f
    mov r12d, FP_TTC_MAX
2:  mov edi, 12
    lea rsi, [rip + fp_offs]
    mov edx, r12d
    shl edx, 2
    call fp_read
    test eax, eax
    jz 8f
    xor ebx, ebx
3:  cmp ebx, r12d
    jae 8f
    lea rcx, [rip + fp_offs]
    LDBE32 eax, [rcx + rbx*4]
    mov edi, eax
    mov esi, ebx
    call fp_scan_face
    inc ebx
    jmp 3b
8:  mov edi, [rip + fp_fd]
    SYS SYS_close
9:  EPILOGUE

# fp_scan_face(offset, index): the face whose table directory is there, listed when it has TrueType
#   outlines (the ones flint draws), a family name, and is not one of the system's hidden faces
fp_scan_face:
    PROLOGUE 112
    mov [rsp], edi              # where it starts
    mov [rsp + 4], esi          # its number in the file
    xor eax, eax
    mov [rsp + 8], rax          # the name table's place, its bytes
    mov [rsp + 16], rax         # has glyf; post's place
    mov [rsp + 24], rax         # OS/2's place; the tables
    mov [rsp + 32], rax         # how good each name found is: family, style and the typographic two
    mov [rsp + 40], rax
    mov [rsp + 48], rax         # and their records
    mov [rsp + 56], rax
    mov [rsp + 64], rax
    mov [rsp + 72], rax
    mov [rsp + 80], rax         # the family, the style
    mov [rsp + 88], rax
    mov dword ptr [rsp + 96], 400       # weight
    mov dword ptr [rsp + 100], 0        # FF_*
    mov dword ptr [rsp + 104], 5        # width class
    xor r13d, r13d              # the name table
    mov edi, [rsp]
    lea rsi, [rip + fp_hdr]
    mov edx, 12
    call fp_read
    test eax, eax
    jz .Lsf_ret
    LDBE16 ecx, cx, [rip + fp_hdr + 4]
    test ecx, ecx
    jz .Lsf_ret
    cmp ecx, FP_TABLES_MAX
    ja .Lsf_ret
    mov [rsp + 28], ecx
    mov edi, [rsp]
    add rdi, 12
    lea rsi, [rip + fp_dir]
    mov edx, ecx
    shl edx, 4
    call fp_read
    test eax, eax
    jz .Lsf_ret
    lea r14, [rip + fp_dir]
    mov ecx, [rsp + 28]
1:  test ecx, ecx
    jz 2f
    mov eax, [r14]
    LDBE32 edx, [r14 + 8]
    cmp eax, TAG_glyf
    jne 11f
    mov dword ptr [rsp + 16], 1
11: cmp eax, TAG_post
    jne 12f
    mov [rsp + 20], edx
12: cmp eax, TAG_os2
    jne 13f
    mov [rsp + 24], edx
13: cmp eax, TAG_name
    jne 14f
    mov [rsp + 8], edx
    LDBE32 edx, [r14 + 12]
    mov [rsp + 12], edx
14: add r14, 16
    dec ecx
    jmp 1b
2:  cmp dword ptr [rsp + 16], 0
    je .Lsf_ret
    mov eax, [rsp + 12]
    cmp eax, 18
    jb .Lsf_ret
    cmp eax, FP_NAME_MAX
    ja .Lsf_ret
    mov edi, eax
    call mem_alloc
    mov r13, rax
    mov edi, [rsp + 8]
    mov rsi, r13
    mov edx, [rsp + 12]
    call fp_read
    test eax, eax
    jz .Lsf_ret
    mov [rip + fp_nm], r13
    mov eax, [rsp + 12]
    mov [rip + fp_nm_len], rax
    LDBE16 eax, ax, [r13 + 4]
    mov [rip + fp_nm_so], rax
    LDBE16 eax, ax, [r13 + 2]   # records
    mov ebx, eax
    imul eax, eax, 12
    add eax, 6
    cmp eax, [rsp + 12]
    ja .Lsf_ret
    lea r14, [r13 + 6]
3:  test ebx, ebx
    jz 5f
    LDBE16 eax, ax, [r14 + 6]   # which name: 1 family, 2 style, 16 and 17 the typographic ones
    xor ecx, ecx
    cmp eax, 1
    je 31f
    inc ecx
    cmp eax, 2
    je 31f
    inc ecx
    cmp eax, 16
    je 31f
    inc ecx
    cmp eax, 17
    jne 4f
31: LDBE16 eax, ax, [r14]       # platform
    LDBE16 edx, dx, [r14 + 4]   # language
    mov esi, 3                  # Windows, US English
    cmp eax, 3
    jne 32f
    cmp edx, 0x409
    je 34f
32: mov esi, 2                  # Macintosh, Roman, English
    cmp eax, 1
    jne 33f
    test edx, edx
    jnz 4f
    LDBE16 r8d, r8w, [r14 + 2]
    test r8d, r8d
    jnz 4f
    jmp 34f
33: mov esi, 1                  # Unicode in another language
    test eax, eax
    jz 34f
    cmp eax, 3
    jne 4f
34: cmp esi, [rsp + rcx*4 + 32]
    jle 4f
    mov [rsp + rcx*4 + 32], esi
    mov [rsp + rcx*8 + 48], r14
4:  add r14, 12
    dec ebx
    jmp 3b
5:  # the typographic family where the file has one: its weights are then styles of one family
    mov rdi, [rsp + 64]
    test rdi, rdi
    jnz 51f
    mov rdi, [rsp + 48]
    test rdi, rdi
    jz .Lsf_ret
51: call fp_name
    test rax, rax
    jz .Lsf_ret
    mov [rsp + 80], rax
    cmp byte ptr [rax], '.'
    je .Lsf_ret
    mov rdi, [rsp + 72]
    test rdi, rdi
    jnz 52f
    mov rdi, [rsp + 56]
    test rdi, rdi
    jz 53f
52: call fp_name
    mov [rsp + 88], rax
53: cmp qword ptr [rsp + 88], 0
    jne 54f
    lea rdi, [rip + .Lregular]
    mov esi, 7
    call mem_dup
    mov [rsp + 88], rax
54: # fixed pitch (post), weight and italic (OS/2)
    mov edi, [rsp + 20]
    test edi, edi
    jz 55f
    lea rsi, [rip + fp_hdr]
    mov edx, 16
    call fp_read
    test eax, eax
    jz 55f
    cmp dword ptr [rip + fp_hdr + 12], 0
    je 55f
    or dword ptr [rsp + 100], FF_MONO
55: mov edi, [rsp + 24]
    test edi, edi
    jz 57f
    lea rsi, [rip + fp_hdr]
    mov edx, 64
    call fp_read
    test eax, eax
    jz 57f
    LDBE16 eax, ax, [rip + fp_hdr + 4]
    test eax, eax
    jz 56f
    mov [rsp + 96], eax
56: LDBE16 eax, ax, [rip + fp_hdr + 6]
    test eax, eax
    jz 561f
    mov [rsp + 104], eax
561: LDBE16 eax, ax, [rip + fp_hdr + 62]
    test eax, 1
    jz 57f
    or dword ptr [rsp + 100], FF_ITALIC
57: # the setting's value for it
    lea rdi, [rip + fp_tmp]
    mov qword ptr [rdi + SB_len], 0
    mov rsi, [rip + fp_path]
    call sb_push_cstr
    cmp dword ptr [rsp + 4], 0
    je 58f
    lea rdi, [rip + fp_tmp]
    mov esi, '#'
    call sb_push_byte
    lea rdi, [rip + fp_tmp]
    mov esi, [rsp + 4]
    call sb_push_u64
58: mov rdi, [rip + fp_tmp + SB_ptr]
    mov rsi, [rip + fp_tmp + SB_len]
    call mem_dup
    mov r14, rax
    lea rdi, [rip + fp_faces]
    mov esi, FF_SIZE
    call vec_push
    mov rcx, [rsp + 80]
    mov [rax + FF_family], rcx
    mov rcx, [rsp + 88]
    mov [rax + FF_style], rcx
    mov [rax + FF_value], r14
    mov rcx, [rip + fp_fsize]
    mov [rax + FF_size], rcx
    mov ecx, [rsp + 96]
    mov [rax + FF_weight], ecx
    mov ecx, [rsp + 100]
    mov [rax + FF_flags], ecx
    mov ecx, [rsp + 104]
    mov [rax + FF_width], ecx
    xor eax, eax
    mov [rsp + 80], rax
    mov [rsp + 88], rax
.Lsf_ret:
    mov rdi, [rsp + 80]         # the names of a face that is not listed
    call mem_free
    mov rdi, [rsp + 88]
    call mem_free
    mov rdi, r13
    call mem_free
    EPILOGUE

# fp_name(record) -> rax the name's text (owned cstr, UTF-8), 0 when it has none
fp_name:
    PROLOGUE
    mov r12, rdi
    LDBE16 eax, ax, [r12 + 8]   # its bytes
    mov r13d, eax
    LDBE16 eax, ax, [r12 + 10]
    add rax, [rip + fp_nm_so]
    lea rcx, [rax + r13]
    cmp rcx, [rip + fp_nm_len]
    ja 8f
    add rax, [rip + fp_nm]
    mov r14, rax
    lea rdi, [rip + fp_tmp]
    mov qword ptr [rdi + SB_len], 0
    xor ebx, ebx
    LDBE16 eax, ax, [r12]
    cmp eax, 1
    jne 4f
    # Mac Roman: its ASCII
1:  cmp ebx, r13d
    jae 6f
    movzx esi, byte ptr [r14 + rbx]
    inc ebx
    cmp esi, 0x20
    jb 1b
    cmp esi, 0x7f
    jb 2f
    mov esi, '?'
2:  lea rdi, [rip + fp_tmp]
    call sb_push_byte
    jmp 1b
    # UTF-16, big endian
4:  lea eax, [rbx + 2]
    cmp eax, r13d
    ja 6f
    LDBE16 eax, ax, [r14 + rbx]
    mov esi, eax
    add ebx, 2
    cmp esi, 0x20
    jb 4b
    and eax, 0xf800
    cmp eax, 0xd800             # half of a pair
    jne 5f
    mov esi, '?'
5:  lea rdi, [rip + fp_tmp]
    call sb_push_utf8
    jmp 4b
6:  mov rsi, [rip + fp_tmp + SB_len]
    test rsi, rsi
    jz 8f
    cmp rsi, 200
    ja 8f
    mov rdi, [rip + fp_tmp + SB_ptr]
    call mem_dup
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# fp_icmp(a cstr, b cstr) -> eax below 0, 0 or above: a before, as or after b, the case of ASCII
#   letters aside
fp_icmp:
1:  movzx eax, byte ptr [rdi]
    movzx ecx, byte ptr [rsi]
    lea edx, [rax - 'A']
    cmp edx, 25
    ja 2f
    or eax, 0x20
2:  lea edx, [rcx - 'A']
    cmp edx, 25
    ja 3f
    or ecx, 0x20
3:  sub eax, ecx
    test eax, eax
    jnz 4f
    test ecx, ecx
    jz 4f
    inc rdi
    inc rsi
    jmp 1b
4:  ret

# fp_less(a FF*, b FF*) -> eax 1 when a is listed before b
fp_less:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov rdi, [r12 + FF_family]
    mov rsi, [r13 + FF_family]
    call fp_icmp
    test eax, eax
    jnz 5f
    mov eax, [r12 + FF_weight]
    sub eax, [r13 + FF_weight]
    test eax, eax
    jnz 5f
    mov eax, [r12 + FF_flags]
    and eax, FF_ITALIC
    mov ecx, [r13 + FF_flags]
    and ecx, FF_ITALIC
    sub eax, ecx
    test eax, eax
    jnz 5f
    mov rdi, [r12 + FF_style]
    mov rsi, [r13 + FF_style]
    call fp_icmp
5:  shr eax, 31
    EPILOGUE

# fp_sort(): by family, then weight, upright before italic, then style. An insertion sort: faces
#   that compare equal stay in the order their files were read.
fp_sort:
    PROLOGUE
    mov r12, [rip + fp_faces + VEC_ptr]
    mov r13, [rip + fp_faces + VEC_len]
    mov ebx, 1
1:  cmp rbx, r13
    jae 9f
    imul rsi, rbx, FF_SIZE
    add rsi, r12
    lea rdi, [rip + fp_rec]
    mov ecx, FF_SIZE
    rep movsb
    mov r14, rbx                # where it goes: before every face it is less than
2:  test r14, r14
    jz 3f
    lea r15, [r14 - 1]
    imul r15, r15, FF_SIZE
    add r15, r12
    lea rdi, [rip + fp_rec]
    mov rsi, r15
    call fp_less
    test eax, eax
    jz 3f
    lea rdi, [r15 + FF_SIZE]
    mov rsi, r15
    mov ecx, FF_SIZE
    rep movsb
    dec r14
    jmp 2b
3:  imul rdi, r14, FF_SIZE
    add rdi, r12
    lea rsi, [rip + fp_rec]
    mov ecx, FF_SIZE
    rep movsb
    inc rbx
    jmp 1b
9:  EPILOGUE

# fp_group(): a face found in two files is listed once; each family's first face gets the family's
#   number of faces
fp_group:
    PROLOGUE 16
    mov r12, [rip + fp_faces + VEC_ptr]
    mov r13, [rip + fp_faces + VEC_len]
    xor ebx, ebx                # read
    xor r14d, r14d              # kept
1:  cmp rbx, r13
    jae 4f
    imul r15, rbx, FF_SIZE
    add r15, r12
    inc rbx
    test r14, r14
    jz 3f
    lea rax, [r14 - 1]
    imul rax, rax, FF_SIZE
    add rax, r12
    mov [rsp], rax
    mov rdi, [r15 + FF_family]
    mov rsi, [rax + FF_family]
    call fp_icmp
    test eax, eax
    jnz 3f
    mov rax, [rsp]
    mov rdi, [r15 + FF_style]
    mov rsi, [rax + FF_style]
    call fp_icmp
    test eax, eax
    jnz 3f
    mov rdi, [r15 + FF_family]
    call mem_free
    mov rdi, [r15 + FF_style]
    call mem_free
    mov rdi, [r15 + FF_value]
    call mem_free
    jmp 1b
3:  imul rdi, r14, FF_SIZE
    add rdi, r12
    inc r14
    cmp rdi, r15
    je 1b
    mov rsi, r15
    mov ecx, FF_SIZE
    rep movsb
    jmp 1b
4:  mov [rip + fp_faces + VEC_len], r14
    xor ebx, ebx
5:  cmp rbx, r14
    jae 9f
    imul r15, rbx, FF_SIZE
    add r15, r12
    mov r13, rbx                # the family's first
6:  inc rbx
    cmp rbx, r14
    jae 7f
    imul rax, rbx, FF_SIZE
    add rax, r12
    mov rdi, [r15 + FF_family]
    mov rsi, [rax + FF_family]
    call fp_icmp
    test eax, eax
    jz 6b
7:  mov rax, rbx
    sub rax, r13
    mov [r15 + FF_count], eax
    # its row's detail: "N styles" or its one style
    lea rdi, [rip + fp_tmp]
    mov qword ptr [rdi + SB_len], 0
    mov rsi, [r15 + FF_style]
    cmp dword ptr [r15 + FF_count], 1
    jbe 72f
    mov esi, [r15 + FF_count]
    call sb_push_u64
    lea rdi, [rip + fp_tmp]
    lea rsi, [rip + .Lstyles]
72: call sb_push_cstr
    mov rdi, [rip + fp_tmp + SB_ptr]
    mov rsi, [rip + fp_tmp + SB_len]
    call mem_dup
    mov [r15 + FF_detail], rax
    jmp 5b
9:  EPILOGUE

# ---------------------------------------------------------------- the list

# FN fontpick_open(SET*): the installed fonts for that font setting, its families first
FN fontpick_open
    PROLOGUE
    mov [rip + fp_set], rdi
    mov dword ptr [rip + fp_level], 0
    call fp_scan
    call fp_keep
    call palette_fonts
    EPILOGUE

# fp_keep(): the setting's value as the list finds it: its row is the one selected
fp_keep:
    mov rax, [rip + fp_set]
    mov rax, [rax + SET_ptr]
    mov rsi, [rax]
    lea rdi, [rip + fp_saved]
    xor ecx, ecx
1:  mov al, [rsi + rcx]
    mov [rdi + rcx], al
    test al, al
    jz 2f
    inc ecx
    cmp ecx, 4095
    jb 1b
    mov byte ptr [rdi + rcx], 0
2:  ret

# fp_current() -> rax the face the setting names, -1 when it names none of them
fp_current:
    PROLOGUE
    lea rdi, [rip + fp_saved]
    call strlen
    mov r13, rax
    xor ebx, ebx
1:  cmp rbx, [rip + fp_faces + VEC_len]
    jae 8f
    imul r12, rbx, FF_SIZE
    add r12, [rip + fp_faces + VEC_ptr]
    lea rdi, [rip + fp_saved]
    mov rsi, r13
    mov rdx, [r12 + FF_value]
    call str_eq_cstr
    test eax, eax
    jnz 2f
    inc rbx
    jmp 1b
2:  mov rax, rbx
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# fp_default(a family's first face) -> rax the face a family's row stands for: the setting's when
#   it is one of the family's, else the nearest to regular (normal width, weight 400, upright)
fp_default:
    PROLOGUE
    mov r12, rdi
    imul r13, r12, FF_SIZE
    add r13, [rip + fp_faces + VEC_ptr]
    mov r14d, [r13 + FF_count]
    call fp_current
    cmp rax, r12
    jl 1f
    lea rcx, [r12 + r14]
    cmp rax, rcx
    jl 9f
1:  xor ebx, ebx
    mov r15d, 0x7fffffff
    mov rax, r12
2:  cmp ebx, r14d
    jae 9f
    mov ecx, [r13 + FF_weight]
    sub ecx, 400
    test ecx, ecx
    jns 3f
    neg ecx
3:  add ecx, ecx
    test dword ptr [r13 + FF_flags], FF_ITALIC
    jz 4f
    inc ecx
4:  mov edx, [r13 + FF_width]
    sub edx, 5
    test edx, edx
    jns 41f
    neg edx
41: imul edx, edx, 4000
    add ecx, edx
    cmp ecx, r15d
    jae 5f
    mov r15d, ecx
    lea rax, [r12 + rbx]
5:  inc ebx
    add r13, FF_SIZE
    jmp 2b
9:  EPILOGUE

# FN fontpick_list(add fn(label, len, detail, data)): the rows. Families: the setting left empty,
#   then the fixed-pitch families under their title (data FONT_HDR_MONO) and the others under
#   theirs (FONT_HDR_OTHER), a family's data its first face; a group with no family has no title.
#   Styles: the family's faces (data the face). -> eax the row of the setting's value
FN fontpick_list
    PROLOGUE 32
    mov r15, rdi
    mov dword ptr [rsp], 0      # rows so far
    mov dword ptr [rsp + 4], 0  # the setting's
    call fp_current
    mov [rsp + 8], rax
    cmp dword ptr [rip + fp_level], 0
    jne .Lfl_styles
    mov rax, [rip + fp_set]
    lea rdx, [rip + .Ld_iosevka]
    lea rcx, [rip + cfg_term_font]
    cmp [rax + SET_ptr], rcx
    jne 11f
    lea rdx, [rip + .Ld_editor]
11: lea rcx, [rip + cfg_debug_font]
    cmp [rax + SET_ptr], rcx
    jne 12f
    lea rdx, [rip + .Ld_ui]
12: lea rcx, [rip + cfg_dcon_font]
    cmp [rax + SET_ptr], rcx
    jne 13f
    lea rdx, [rip + .Ld_term]
13: lea rcx, [rip + cfg_agents_font]
    cmp [rax + SET_ptr], rcx
    jne 1f
    lea rdx, [rip + .Ld_ui]
1:  lea rdi, [rip + .Lrow_default]
    mov esi, 7
    mov rcx, -1
    call r15
    inc dword ptr [rsp]
    mov r14d, FF_MONO           # the fixed-pitch families, then the others
21: xor ebx, ebx                # the group's title, when it has a family
22: cmp rbx, [rip + fp_faces + VEC_len]
    jae 41f
    imul r12, rbx, FF_SIZE
    add r12, [rip + fp_faces + VEC_ptr]
    mov eax, [r12 + FF_count]
    add rbx, rax
    mov eax, [r12 + FF_flags]
    and eax, FF_MONO
    cmp eax, r14d
    jne 22b
    lea rdi, [rip + .Lhdr_mono]
    mov esi, 9
    mov rcx, FONT_HDR_MONO
    test r14d, r14d
    jnz 23f
    lea rdi, [rip + .Lhdr_other]
    mov esi, 11
    mov rcx, FONT_HDR_OTHER
23: xor edx, edx
    call r15
    inc dword ptr [rsp]
    xor ebx, ebx
2:  cmp rbx, [rip + fp_faces + VEC_len]
    jae 41f
    imul r12, rbx, FF_SIZE
    add r12, [rip + fp_faces + VEC_ptr]
    mov r13d, [r12 + FF_count]
    mov eax, [r12 + FF_flags]
    and eax, FF_MONO
    cmp eax, r14d
    jne 4f
    mov rax, [rsp + 8]          # the setting's family
    cmp rax, rbx
    jl 31f
    lea rcx, [rbx + r13]
    cmp rax, rcx
    jge 31f
    mov eax, [rsp]
    mov [rsp + 4], eax
31: mov rdi, [r12 + FF_family]
    call strlen
    mov rdi, [r12 + FF_family]
    mov rsi, rax
    mov rdx, [r12 + FF_detail]
    mov rcx, rbx
    call r15
    inc dword ptr [rsp]
4:  add rbx, r13
    jmp 2b
41: test r14d, r14d
    jz .Lfl_done
    xor r14d, r14d
    jmp 21b
.Lfl_styles:
    mov ebx, [rip + fp_family]
    imul r12, rbx, FF_SIZE
    add r12, [rip + fp_faces + VEC_ptr]
    mov r13d, [r12 + FF_count]
    add r13, rbx                # the family's end
5:  cmp rbx, r13
    jae .Lfl_done
    cmp rbx, [rsp + 8]
    jne 6f
    mov eax, [rsp]
    mov [rsp + 4], eax
6:  mov rdi, [r12 + FF_style]
    call strlen
    mov rdi, [r12 + FF_style]
    mov rsi, rax
    mov rdx, [r12 + FF_value]
    mov rcx, rbx
    call r15
    inc dword ptr [rsp]
    inc rbx
    add r12, FF_SIZE
    jmp 5b
.Lfl_done:
    mov eax, [rsp + 4]
    EPILOGUE

# FN fontpick_styles() -> eax 1 while the list shows a family's styles
FN fontpick_styles
    mov eax, [rip + fp_level]
    ret

# FN fontpick_preview(row data): the fonts as that row would set them; the setting stays
FN fontpick_preview
    PROLOGUE
    lea r12, [rip + .Lempty]
    cmp rdi, -1                 # a group's title is no font
    jl 9f
    cmp rdi, 0
    jl 2f
    cmp rdi, [rip + fp_faces + VEC_len]
    jae 9f
    cmp dword ptr [rip + fp_level], 0
    jne 1f
    call fp_default
    mov rdi, rax
1:  imul rax, rdi, FF_SIZE
    add rax, [rip + fp_faces + VEC_ptr]
    cmp qword ptr [rax + FF_size], FP_PREVIEW_MAX
    ja 9f
    mov r12, [rax + FF_value]
    mov rdi, r12
    call fp_usable
    test eax, eax
    jz 9f
2:  mov rbx, [rip + fp_set]
    mov rbx, [rbx + SET_ptr]
    mov r13, [rbx]
    mov [rbx], r12
    call app_load_fonts
    call ui_force_metrics
    mov [rbx], r13
9:  EPILOGUE

# fp_usable(value cstr) -> eax 1 when that font loads and has the Latin letters: one without them
#   (a symbol font, another script's) would leave flint's own text unreadable
fp_usable:
    PROLOGUE
    call font_cached
    test rax, rax
    jz 9f
    mov rdi, rax
    mov esi, 'a'
    call font_glyph_index
    test eax, eax
    jz 9f
    mov eax, 1
    EPILOGUE
9:  xor eax, eax
    EPILOGUE

# FN fontpick_close(): the list closed: the fonts the settings name again
FN fontpick_close
    push rax
    call app_load_fonts
    call ui_force_metrics
    pop rax
    ret

# FN fontpick_choose(row data) -> eax 1 when the list goes on to the styles of the family chosen
#   (the setting is then the family's regular face, or stays the face of it that it was)
FN fontpick_choose
    PROLOGUE
    mov r12, rdi
    lea r13, [rip + .Lempty]
    xor r14d, r14d
    cmp r12, -1                 # a group's title is no font
    jl 9f
    cmp r12, 0
    jl 3f
    cmp r12, [rip + fp_faces + VEC_len]
    jae 9f
    cmp dword ptr [rip + fp_level], 0
    jne 2f
    imul rax, r12, FF_SIZE
    add rax, [rip + fp_faces + VEC_ptr]
    cmp dword ptr [rax + FF_count], 1
    jbe 1f
    mov [rip + fp_family], r12d
    mov r14d, 1
1:  mov rdi, r12
    call fp_default
    mov r12, rax
2:  imul rax, r12, FF_SIZE
    add rax, [rip + fp_faces + VEC_ptr]
    mov r13, [rax + FF_value]
    mov rdi, r13
    call fp_usable
    test eax, eax
    jnz 3f
    lea rdi, [rip + .Lno_latin]
    call app_toast
    jmp 9f
3:  mov rdi, r13
    call strlen
    mov rbx, [rip + fp_set]
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rax
    call setting_assign
    mov rdi, rbx
    call setting_applied
    call fp_keep
    mov [rip + fp_level], r14d
    mov eax, r14d
    EPILOGUE
9:  xor eax, eax
    EPILOGUE

.section .rodata
.Lttf: .asciz "ttf"
.Lttc: .asciz "ttc"
.Lregular: .asciz "Regular"
.Lstyles: .asciz " styles"
.Lhdr_mono: .asciz "Monospace"
.Lhdr_other: .asciz "Other fonts"
.Lno_latin: .asciz "That font has no Latin letters"
.Lempty: .asciz ""
.Lrow_default: .asciz "Default"
.Ld_iosevka: .asciz "The built-in Iosevka"
.Ld_editor: .asciz "The editor's font"
.Ld_ui: .asciz "The interface's font"
.Ld_term: .asciz "The terminal's font"
# font folders: the environment variable one is under (0: none), and the folder
.p2align 3
fp_dirs:
.ifdef WINDOWS
    .quad .Le_local, .Ldw1, .Le_windir, .Ldw2, 0, 0
.Le_local: .asciz "LOCALAPPDATA"
.Le_windir: .asciz "WINDIR"
.Ldw1: .asciz "Microsoft/Windows/Fonts"
.Ldw2: .asciz "Fonts"
.else
.ifdef MACOS
    .quad .Le_home, .Ldm1, 0, .Ldm2, 0, .Ldm3, 0, 0
.Le_home: .asciz "HOME"
.Ldm1: .asciz "Library/Fonts"
.Ldm2: .asciz "/Library/Fonts"
.Ldm3: .asciz "/System/Library/Fonts"
.else
    .quad .Le_home, .Ldl1, .Le_home, .Ldl2, 0, .Ldl3, 0, .Ldl4, 0, 0
.Le_home: .asciz "HOME"
.Ldl1: .asciz ".local/share/fonts"
.Ldl2: .asciz ".fonts"
.Ldl3: .asciz "/usr/local/share/fonts"
.Ldl4: .asciz "/usr/share/fonts"
.endif
.endif
