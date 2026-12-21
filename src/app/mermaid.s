# Mermaid diagrams in file previews (preview.s): a Markdown file's ```mermaid (or ~~~mermaid) blocks are
#   drawn as pictures, and a .mmd or .mermaid file is one diagram drawn whole. A diagram is drawn by a
#   program of the user's, [editor] mermaid_renderer: mmdc (the official Mermaid CLI, mermaid.js in
#   headless Chrome; the default) or mmdr (a native renderer), run in the background by
#   runtime/mermaid/render.sh in the theme's colors. Its PNG is kept in a cache folder
#   ($XDG_CACHE_HOME or ~/.cache, then flint/mermaid), named by a hash of the renderer, the theme's
#   colors and the diagram's text: once drawn it shows at once, also in later sessions, and a changed
#   diagram or theme is drawn again. The Markdown a preview lays out has an image line in the block's
#   place (markdown.s shows files of this folder: mermaid_trusted); while it is drawn a line says so,
#   and when it cannot be drawn the block stays as code with the renderer's message under it (in this
#   session; a later one tries again, the renderer may have been installed since).
#
#   mermaid_rewrite(ptr, len, whole) -> rax the text with its diagrams (mem_alloc'd, NUL after it,
#                                       the caller's to free), rdx its length. whole 1: all of it is
#                                       one diagram (a .mmd file)
#   mermaid_trusted(ptr, len, out) -> eax 1 with out the path (NUL-terminated) when ptr/len is a file
#                                       of the cache folder: markdown.s's way to show the pictures
#   mermaid_set_view(width, scale%)     before mermaid_rewrite: the preview's text width (pixels, 0 no
#                                       limit) and the window's scale: a picture is drawn for them,
#                                       pixel for pixel (markdown.s does not scale it); preview.s puts a
#                                       full-screen button on it (mermaid_open: an image tab, whose
#                                       Back closes it: imageview.s)
#   mermaid_is_cache(path cstr) -> eax  1 for a picture of the cache folder (imageview.s's Back)
#   mermaid_back()                      that Back clicked: the tab closes after the frame
#   mermaid_open(ptr, len)              a diagram's full-screen button: its picture opens after the frame
#   mermaid_tick()                      app_tick's: finished drawings refresh the previews
#   mermaid_timeout() -> eax            app_timeout's: 150 while one is drawn, else -1
#   cfg_mermaid_renderer                [editor] mermaid_renderer: 0 mmdc, 1 mmdr
.include "flint.inc"

.equ MJ_MAX, 4                  # diagrams drawn at the same time
.equ MF_MAX, 64                 # diagrams that could not be drawn this session, remembered
.equ MM_DIR_MAX, 900            # the cache folder's path, at most
.equ MM_PATH_MAX, 1024          # a diagram's file: the folder, "/", 16 hex digits, ".png"
.equ MM_ERR_SHOWN, 400          # bytes of the renderer's message shown

.bss
.p2align 3
.globl cfg_mermaid_renderer
cfg_mermaid_renderer: .long 0
mm_ready: .long 0               # 0 not looked for yet, 1 the folder is there, -1 it cannot be
mm_dirlen: .long 0
mf_next: .long 0                # the next failed slot to use (a ring)
back_pending: .long 0          # a Back was clicked: the active tab closes in mermaid_tick
open_pending: .long 0          # a full-screen button was clicked: open_buf opens in mermaid_tick
view_w: .long 0                # mermaid_set_view's
view_pct: .long 0                # 0: render.sh takes 2x
seen_renderer: .long 0         # the setting and the theme the previews were last drawn for
seen_gen: .quad 0
jobs_pid: .zero 4 * MJ_MAX      # 0: a free slot
jobs_hash: .zero 8 * MJ_MAX
failed: .zero 8 * MF_MAX        # hashes of diagrams that could not be drawn (0: none)
mm_dir: .zero MM_DIR_MAX + 8
png_buf: .zero MM_PATH_MAX
err_buf: .zero MM_PATH_MAX
in_buf: .zero MM_PATH_MAX
col_buf: .zero 8 * 6            # the theme's colors as "#rrggbb"
w_buf: .zero 16                 # the width and the scale as decimals
chk_buf: .zero MM_PATH_MAX      # mermaid_is_cache's copy
open_buf: .zero MM_PATH_MAX     # the picture a full-screen button opens
pct_buf: .zero 16
rw_sb: .zero SB_SIZE

.section .rodata
# the theme's colors a diagram is drawn in, in render.sh's order: BG FG ACCENT BORDER MUTED CODE_BG
mm_colors: .long T_BG, T_FG, T_ACCENT, T_BORDER, T_MUTED, T_CODE_BG
.Lxdg: .asciz "XDG_CACHE_HOME"
.Lhome: .asciz "HOME"
.Ldot_cache: .asciz "/.cache"
.Lsub: .asciz "/flint/mermaid"
.Lsh: .asciz "/bin/sh"
.Ldash_c: .asciz "-c"
.Largv0: .asciz "flint-mermaid"
.Lmmdc: .asciz "mmdc"
.Lmmdr: .asciz "mmdr"
.Lpng: .asciz ".png"
.Lerr: .asciz ".err"
.Lmmd: .asciz ".mmd"
.Lword: .ascii "mermaid"
.Limg_a: .asciz "\n&nbsp;\n\n![Mermaid diagram]("     # a line above it: its full-screen button's (preview.s)
.Limg_b: .asciz ")\n\n"
.Ldrawing: .asciz "\n*Drawing the diagram\xe2\x80\xa6*\n\n"
.Lfence_a: .asciz "```mermaid\n"
.Lfence_b: .asciz "\n```\n"
.Lerr_a: .asciz "\n> **The diagram could not be drawn:** "
.Lerr_b: .asciz "\n\n"
.Lnl: .asciz "\n"

.text

# ---------------- the cache folder ----------------

# append(dst, cstr) -> rax past what it wrote (a NUL there)
append:
1:  movzx eax, byte ptr [rsi]
    mov [rdi], al
    test eax, eax
    jz 2f
    inc rdi
    inc rsi
    jmp 1b
2:  mov rax, rdi
    ret

# ensure_dir() -> eax 1 when the cache folder is there (made the first time)
ensure_dir:
    PROLOGUE
    mov eax, [rip + mm_ready]
    test eax, eax
    jnz 8f
    mov dword ptr [rip + mm_ready], -1
    lea rdi, [rip + .Lxdg]
    call getenv
    mov rbx, rax
    lea r12, [rip + .Lsub]
    test rbx, rbx
    jz 1f
    cmp byte ptr [rbx], '/'
    je 2f
1:  lea rdi, [rip + .Lhome]
    call getenv
    mov rbx, rax
    test rbx, rbx
    jz 9f
    cmp byte ptr [rbx], '/'
    jne 9f
    xor r13d, r13d              # HOME: ".cache" between it and flint/mermaid
    jmp 3f
2:  mov r13d, 1                 # XDG_CACHE_HOME
3:  mov rdi, rbx
    call strlen
    cmp rax, MM_DIR_MAX - 32
    ja 9f
    lea rdi, [rip + mm_dir]
    mov rsi, rbx
    call append
    test r13d, r13d
    jnz 4f
    mov rdi, rax
    lea rsi, [rip + .Ldot_cache]
    call append
4:  mov rdi, rax
    mov rsi, r12
    call append
    lea rcx, [rip + mm_dir]
    sub rax, rcx
    mov [rip + mm_dirlen], eax
    lea rdi, [rip + mm_dir]
    call mkdir_p
    lea rdi, [rip + mm_dir]
    call file_is_dir
    test eax, eax
    jz 9f
    mov dword ptr [rip + mm_ready], 1
8:  xor eax, eax
    cmp dword ptr [rip + mm_ready], 1
    sete al
    jmp 10f
9:  xor eax, eax
10: EPILOGUE

# hash(ptr, len) -> rax FNV-1a of the renderer, the theme's colors and the diagram's text
hash:
    mov rax, 0xcbf29ce484222325
    mov r8, 0x100000001b3
    movzx ecx, byte ptr [rip + cfg_mermaid_renderer]
    xor rax, rcx
    imul rax, r8
    lea r9, [rip + mm_colors]
    xor r10d, r10d
1:  cmp r10d, 6
    jae 3f
    mov ecx, [r9 + r10*4]
    lea r11, [rip + g_theme]
    mov ecx, [r11 + rcx*4]
    mov edx, 4
2:  movzx r11d, cl
    xor rax, r11
    imul rax, r8
    shr ecx, 8
    dec edx
    jnz 2b
    inc r10d
    jmp 1b
3:  mov ecx, [rip + view_w]     # the size it is drawn for
    xor rax, rcx
    imul rax, r8
    mov ecx, [rip + view_pct]
    xor rax, rcx
    imul rax, r8
    test rsi, rsi
    jz 9f
4:  movzx ecx, byte ptr [rdi]
    xor rax, rcx
    imul rax, r8
    inc rdi
    dec rsi
    jnz 4b
9:  ret

# make_path(dst, hash, ext cstr): the cache folder / 16 hex digits ext, NUL-terminated
make_path:
    PROLOGUE
    mov rbx, rsi
    mov r12, rdx
    lea rsi, [rip + mm_dir]
    call append
    mov byte ptr [rax], '/'
    inc rax
    mov ecx, 60
1:  mov rdx, rbx
    shr rdx, cl
    and edx, 15
    cmp edx, 10
    jb 2f
    add edx, 'a' - 10
    jmp 3f
2:  add edx, '0'
3:  mov [rax], dl
    inc rax
    sub ecx, 4
    jns 1b
    mov rdi, rax
    mov rsi, r12
    call append
    EPILOGUE

# make_paths(hash): png_buf, err_buf and in_buf for that diagram
make_paths:
    PROLOGUE
    mov rbx, rdi
    lea rdi, [rip + png_buf]
    mov rsi, rbx
    lea rdx, [rip + .Lpng]
    call make_path
    lea rdi, [rip + err_buf]
    mov rsi, rbx
    lea rdx, [rip + .Lerr]
    call make_path
    lea rdi, [rip + in_buf]
    mov rsi, rbx
    lea rdx, [rip + .Lmmd]
    call make_path
    EPILOGUE

# exists(path) -> eax 1 when there is a file there
exists:
    xor esi, esi
    SYS SYS_access
    xor ecx, ecx
    test rax, rax
    sete cl
    mov eax, ecx
    ret

# hex6(dst, argb): "#rrggbb" and a NUL
hex6:
    mov byte ptr [rdi], '#'
    mov ecx, 20
1:  mov edx, esi
    shr edx, cl
    and edx, 15
    cmp edx, 10
    jb 2f
    add edx, 'a' - 10
    jmp 3f
2:  add edx, '0'
3:  mov [rdi + 1], dl
    inc rdi
    sub ecx, 4
    jns 1b
    mov byte ptr [rdi + 1], 0
    ret

# decimal(dst, value) -> rax dst: value in decimal and a NUL
decimal:
    mov rax, rdi
    mov r8, rdi
    mov ecx, esi
    lea r9, [rdi + 15]          # digits from the right
    mov byte ptr [r9], 0
1:  dec r9
    mov eax, ecx
    xor edx, edx
    mov r10d, 10
    div r10d
    add edx, '0'
    mov [r9], dl
    mov ecx, eax
    test ecx, ecx
    jnz 1b
2:  movzx eax, byte ptr [r9]    # moved to the left
    mov [r8], al
    inc r8
    inc r9
    test eax, eax
    jnz 2b
    mov rax, rdi
    ret

# FN mermaid_set_view(width, scale%): what the next mermaid_rewrite draws its diagrams for
FN mermaid_set_view
    mov [rip + view_w], edi
    mov [rip + view_pct], esi
    ret

# ---------------- drawing ----------------

# running(hash) -> eax 1 when it is being drawn
running:
    xor ecx, ecx
    lea rdx, [rip + jobs_pid]
    lea rsi, [rip + jobs_hash]
1:  cmp ecx, MJ_MAX
    jae 8f
    cmp dword ptr [rdx + rcx*4], 0
    je 2f
    cmp [rsi + rcx*8], rdi
    je 9f
2:  inc ecx
    jmp 1b
8:  xor eax, eax
    ret
9:  mov eax, 1
    ret

# has_failed(hash) -> eax 1 when it could not be drawn this session
has_failed:
    xor ecx, ecx
    lea rdx, [rip + failed]
1:  cmp ecx, MF_MAX
    jae 8f
    cmp [rdx + rcx*8], rdi
    je 9f
    inc ecx
    jmp 1b
8:  xor eax, eax
    ret
9:  mov eax, 1
    ret

# start(hash, ptr, len): the diagram drawn in the background, when a slot is free (paths made)
start:
    PROLOGUE 144
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    xor r14d, r14d              # a free slot
    lea rax, [rip + jobs_pid]
1:  cmp r14d, MJ_MAX
    jae 9f
    cmp dword ptr [rax + r14*4], 0
    je 2f
    inc r14d
    jmp 1b
2:  lea rdi, [rip + in_buf]
    mov rsi, r12
    mov rdx, r13
    call file_write_all
    test rax, rax
    jnz 9f
    xor r15d, r15d              # the colors
3:  cmp r15d, 6
    jae 4f
    lea rax, [rip + mm_colors]
    mov eax, [rax + r15*4]
    lea rcx, [rip + g_theme]
    mov esi, [rcx + rax*4]
    lea rdi, [rip + col_buf]
    lea rdi, [rdi + r15*8]
    call hex6
    inc r15d
    jmp 3b
4:  lea rax, [rip + .Lsh]       # argv: sh -c script flint-mermaid RENDERER IN PNG ERR colors...
    mov [rsp], rax
    lea rax, [rip + .Ldash_c]
    mov [rsp + 8], rax
    lea rax, [rip + mermaid_script]
    mov [rsp + 16], rax
    lea rax, [rip + .Largv0]
    mov [rsp + 24], rax
    lea rax, [rip + .Lmmdc]
    cmp dword ptr [rip + cfg_mermaid_renderer], 1
    jne 5f
    lea rax, [rip + .Lmmdr]
5:  mov [rsp + 32], rax
    lea rax, [rip + in_buf]
    mov [rsp + 40], rax
    lea rax, [rip + png_buf]
    mov [rsp + 48], rax
    lea rax, [rip + err_buf]
    mov [rsp + 56], rax
    xor ecx, ecx
6:  lea rax, [rip + col_buf]
    lea rax, [rax + rcx*8]
    mov [rsp + 64 + rcx*8], rax
    inc ecx
    cmp ecx, 6
    jb 6b
    lea rdi, [rip + w_buf]
    mov esi, [rip + view_w]
    call decimal
    mov [rsp + 112], rax
    lea rdi, [rip + pct_buf]
    mov esi, [rip + view_pct]
    call decimal
    mov [rsp + 120], rax
    mov qword ptr [rsp + 128], 0
    lea rdi, [rsp + 128]        # no extra variables: an empty list (env_make reads it)
    call env_make
    mov r15, rax
    lea rdi, [rsp]
    mov rsi, r15
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    mov r9d, 2                  # a session of its own, its output not read
    call run_piped_input
    mov r12, rax
    mov [rsp + 136], edx
    mov rdi, r15
    call mem_free
    test r12, r12
    jle 9f
    mov edi, [rsp + 136]
    test edi, edi
    js 7f
    SYS SYS_close
7:  lea rax, [rip + jobs_pid]
    mov [rax + r14*4], r12d
    lea rax, [rip + jobs_hash]
    mov [rax + r14*8], rbx
9:  EPILOGUE

# push_err(sb): the first line of err_buf's file (the renderer's message), at most MM_ERR_SHOWN bytes,
#   as a quoted line -> eax 1, 0 when there is none
push_err:
    PROLOGUE
    mov rbx, rdi
    lea rdi, [rip + err_buf]
    call file_read_all
    test rax, rax
    jz 8f
    mov r12, rax
    mov r13, rdx
    xor ecx, ecx
1:  cmp rcx, r13
    jae 2f
    cmp rcx, MM_ERR_SHOWN
    jae 2f
    cmp byte ptr [r12 + rcx], 10
    je 2f
    cmp byte ptr [r12 + rcx], 13
    je 2f
    inc rcx
    jmp 1b
2:  mov r14, rcx
    mov rdi, rbx
    lea rsi, [rip + .Lerr_a]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r14
    call sb_push
    mov rdi, rbx
    lea rsi, [rip + .Lerr_b]
    call sb_push_cstr
    mov rdi, r12
    call mem_free
    mov eax, 1
    jmp 9f
8:  xor eax, eax
9:  EPILOGUE

# diagram(sb, ptr, len, block ptr, block len): a diagram's place in the text: its picture, a line while
#   it is drawn, or the block (its fences too; block len 0: the diagram fenced) and the reason it
#   could not be drawn
diagram:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov [rsp], rcx
    mov [rsp + 8], r8
    call ensure_dir
    test eax, eax
    jz 7f
    mov rdi, r12
    mov rsi, r13
    call hash
    mov r14, rax
    mov rdi, r14
    call make_paths
    lea rdi, [rip + png_buf]
    call exists
    test eax, eax
    jz 2f
    mov rdi, rbx                # drawn: its picture
    lea rsi, [rip + .Limg_a]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + png_buf]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Limg_b]
    call sb_push_cstr
    jmp 9f
2:  mov rdi, r14
    call running
    test eax, eax
    jnz 3f
    mov rdi, r14
    call has_failed
    test eax, eax
    jnz 4f
    mov rdi, r14
    mov rsi, r12
    mov rdx, r13
    call start
3:  mov rdi, rbx                # being drawn
    lea rsi, [rip + .Ldrawing]
    call sb_push_cstr
    jmp 9f
4:  mov rdi, rbx                # could not be: the code and why
    call push_block
    mov rdi, rbx
    call push_err
    jmp 9f
7:  mov rdi, rbx                # no cache folder: the code as it is
    call push_block
9:  EPILOGUE

# push_block(sb): diagram's block (its caller's frame: r12/r13 the diagram, [rsp + 8] / [rsp + 16]
#   the block as written); a whole file's diagram fenced
push_block:
    mov rax, [rsp + 16]
    test rax, rax
    jz 1f
    mov rsi, [rsp + 8]
    mov rdx, rax
    jmp sb_push
1:  push rbx
    mov rbx, rdi
    lea rsi, [rip + .Lfence_a]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call sb_push
    mov rdi, rbx
    lea rsi, [rip + .Lfence_b]
    call sb_push_cstr
    pop rbx
    ret

# fence_open(ptr, end) -> eax the fence's length (3 or more) when the line at ptr opens a mermaid
#   block (up to 3 spaces, ``` or ~~~, "mermaid", nothing else but spaces), edx its character; else 0
fence_open:
    mov r8, rdi
    xor ecx, ecx
1:  cmp r8, rsi
    jae 8f
    cmp byte ptr [r8], ' '
    jne 2f
    inc r8
    inc ecx
    cmp ecx, 3
    jbe 1b
    jmp 8f
2:  movzx edx, byte ptr [r8]
    cmp edx, '`'
    je 3f
    cmp edx, '~'
    jne 8f
3:  xor eax, eax
4:  cmp r8, rsi
    jae 5f
    cmp [r8], dl
    jne 5f
    inc r8
    inc eax
    jmp 4b
5:  cmp eax, 3
    jb 8f
6:  cmp r8, rsi                 # spaces, then the word
    jae 8f
    cmp byte ptr [r8], ' '
    jne 7f
    inc r8
    jmp 6b
7:  lea r9, [r8 + 7]
    cmp r9, rsi
    ja 8f
    lea r10, [rip + .Lword]
    mov r11d, [r8]
    cmp r11d, [r10]
    jne 8f
    movzx r11d, word ptr [r8 + 4]
    movzx ecx, word ptr [r10 + 4]
    cmp r11d, ecx
    jne 8f
    movzx r11d, byte ptr [r8 + 6]
    movzx ecx, byte ptr [r10 + 6]
    cmp r11d, ecx
    jne 8f
    mov r8, r9
71: cmp r8, rsi                 # then only spaces
    jae 9f
    movzx ecx, byte ptr [r8]
    cmp ecx, ' '
    je 72f
    cmp ecx, 13
    je 72f
    cmp ecx, 9
    jne 8f
72: inc r8
    jmp 71b
8:  xor eax, eax
9:  ret

# fence_close(ptr, end, char, length) -> eax 1 when the line at ptr closes the block: up to 3 spaces,
#   length or more of char, then only spaces
fence_close:
    mov r8, rdi
    xor eax, eax
1:  cmp r8, rsi
    jae 8f
    cmp byte ptr [r8], ' '
    jne 2f
    inc r8
    inc eax
    cmp eax, 3
    jbe 1b
    jmp 8f
2:  xor eax, eax
3:  cmp r8, rsi
    jae 4f
    cmp [r8], dl
    jne 4f
    inc r8
    inc eax
    jmp 3b
4:  cmp eax, ecx
    jb 8f
5:  cmp r8, rsi
    jae 9f
    movzx eax, byte ptr [r8]
    cmp eax, ' '
    je 6f
    cmp eax, 13
    je 6f
    cmp eax, 9
    jne 8f
6:  inc r8
    jmp 5b
8:  xor eax, eax
    ret
9:  mov eax, 1
    ret

# line_end(ptr, end) -> rax the line's '\n' or end
line_end:
    mov rax, rdi
1:  cmp rax, rsi
    jae 9f
    cmp byte ptr [rax], 10
    je 9f
    inc rax
    jmp 1b
9:  ret

# FN mermaid_rewrite(ptr, len, whole) -> rax the text with its diagrams (mem_alloc'd), rdx its length.
#   Locals: [rsp] the end, +8 the fence's character, +12 its length, +16 the block's first byte
FN mermaid_rewrite
    PROLOGUE 32
    mov r12, rdi
    mov r15d, edx               # whole (sb_clear takes rdx)
    lea rax, [rdi + rsi]
    mov [rsp], rax
    lea rdi, [rip + rw_sb]
    call sb_clear
    test r15d, r15d
    jz 1f
    lea rdi, [rip + rw_sb]      # all of it one diagram
    mov rsi, r12
    mov rdx, [rsp]
    sub rdx, r12
    xor ecx, ecx
    xor r8d, r8d
    call diagram
    jmp 8f
1:  mov rbx, r12                # the line
2:  cmp rbx, [rsp]
    jae 8f
    mov rdi, rbx
    mov rsi, [rsp]
    call line_end
    mov r13, rax                # its end
    mov rdi, rbx
    mov rsi, r13
    call fence_open
    test eax, eax
    jnz 4f
3:  lea rdx, [r13 + 1]          # a line as it is, its '\n' too
    cmp rdx, [rsp]
    jbe 31f
    mov rdx, [rsp]
31: sub rdx, rbx
    lea rdi, [rip + rw_sb]
    mov rsi, rbx
    call sb_push
    lea rbx, [r13 + 1]
    jmp 2b
4:  mov [rsp + 8], edx
    mov [rsp + 12], eax
    mov [rsp + 16], rbx
    lea r14, [r13 + 1]          # the diagram's first line
    mov r15, r14
5:  cmp r15, [rsp]              # the closing fence's line (the end when there is none)
    jae 6f
    mov rdi, r15
    mov rsi, [rsp]
    call line_end
    mov r13, rax
    mov rdi, r15
    mov rsi, r13
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call fence_close
    test eax, eax
    jnz 7f
    lea r15, [r13 + 1]
    jmp 5b
6:  mov r15, [rsp]
    mov r13, r15
7:  mov rcx, [rsp + 16]         # the block as written: its fences, up to the closing line's '\n'
    lea r8, [r13 + 1]
    cmp r8, [rsp]
    jbe 71f
    mov r8, [rsp]
71: sub r8, rcx
    mov rdx, r15                # the diagram: between the fences
    sub rdx, r14
    jae 72f
    xor edx, edx
72: mov rsi, r14
    cmp rsi, [rsp]
    jbe 73f
    mov rsi, [rsp]
    xor edx, edx
73: lea rdi, [rip + rw_sb]
    call diagram
    lea rbx, [r13 + 1]
    jmp 2b
8:  mov rdi, [rip + rw_sb + SB_ptr]
    mov rsi, [rip + rw_sb + SB_len]
    call mem_dup
    mov rdx, [rip + rw_sb + SB_len]
    EPILOGUE

# FN mermaid_trusted(ptr, len, out) -> eax 1 with out the path when it names a file of the cache folder
#   (the folder, '/', then no other '/' and no ".."): markdown.s shows such a picture though it is not
#   under the document's folder
FN mermaid_trusted
    cmp dword ptr [rip + mm_ready], 1
    jne 8f
    mov ecx, [rip + mm_dirlen]
    lea rax, [rcx + 2]
    cmp rsi, rax
    jb 8f
    cmp rsi, MM_PATH_MAX - 1
    jae 8f
    lea r8, [rip + mm_dir]
    xor eax, eax
1:  cmp eax, ecx                # the folder
    jae 2f
    movzx r9d, byte ptr [rdi + rax]
    cmp r9b, [r8 + rax]
    jne 8f
    inc eax
    jmp 1b
2:  cmp byte ptr [rdi + rax], '/'
    jne 8f
    inc eax
3:  cmp rax, rsi                # a name: no '/', no '..', no NUL
    jae 4f
    movzx r9d, byte ptr [rdi + rax]
    test r9d, r9d
    jz 8f
    cmp r9d, '/'
    je 8f
    cmp r9d, '.'
    jne 31f
    lea r10, [rax + 1]
    cmp r10, rsi
    jae 31f
    cmp byte ptr [rdi + r10], '.'
    je 8f
31: inc rax
    jmp 3b
4:  xor eax, eax                # copied
5:  cmp rax, rsi
    jae 6f
    movzx r9d, byte ptr [rdi + rax]
    mov [rdx + rax], r9b
    inc rax
    jmp 5b
6:  mov byte ptr [rdx + rax], 0
    mov eax, 1
    ret
8:  xor eax, eax
    ret

# FN mermaid_is_cache(path cstr) -> eax 1 when it is a picture of the cache folder
FN mermaid_is_cache
    PROLOGUE
    mov rbx, rdi
    call strlen
    mov rdi, rbx
    mov rsi, rax
    lea rdx, [rip + chk_buf]
    call mermaid_trusted
    EPILOGUE

# FN mermaid_back(): a diagram's Back was clicked (drawing): its tab closes after the frame
FN mermaid_back
    mov dword ptr [rip + back_pending], 1
    mov dword ptr [rip + g_dirty], 1
    ret

# FN mermaid_open(ptr, len): a diagram's full-screen button was clicked (drawing): its picture (a file of
#   the cache folder) opens in an image tab after the frame
FN mermaid_open
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rbx
    mov rsi, r12
    lea rdx, [rip + open_buf]
    call mermaid_trusted
    test eax, eax
    jz 9f
    mov dword ptr [rip + open_pending], 1
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# ---------------- the ticks ----------------

# FN mermaid_tick(): drawings that ended: the ones without a picture remembered, the previews refreshed;
#   also when the theme or the renderer changed (their diagrams' names change: drawn again)
FN mermaid_tick
    PROLOGUE
    cmp dword ptr [rip + back_pending], 0   # a diagram's Back: its tab, the active one, closes
    je 0f
    mov dword ptr [rip + back_pending], 0
    call cmd_close_tab
0:  cmp dword ptr [rip + open_pending], 0   # a diagram's full-screen button: its picture, whole
    je 1f
    mov dword ptr [rip + open_pending], 0
    lea rdi, [rip + open_buf]
    call app_open_path
1:   xor r12d, r12d             # something ended, or the theme or the renderer changed
    mov eax, [rip + cfg_mermaid_renderer]
    cmp eax, [rip + seen_renderer]
    je 0f
    mov [rip + seen_renderer], eax
    mov r12d, 1
0:  mov rax, [rip + g_theme_gen]
    cmp rax, [rip + seen_gen]
    je 1f
    mov [rip + seen_gen], rax
    mov r12d, 1
1:  cmp dword ptr [rip + mm_ready], 1   # nothing to redraw before a diagram was shown
    je 2f
    xor r12d, r12d
2: 
    xor ebx, ebx
1:  cmp ebx, MJ_MAX
    jae 5f
    lea rax, [rip + jobs_pid]
    mov edi, [rax + rbx*4]
    test edi, edi
    jz 4f
    mov esi, 1
    call proc_wait
    cmp eax, -1
    je 4f
    lea rax, [rip + jobs_pid]
    mov dword ptr [rax + rbx*4], 0
    mov r12d, 1
    lea rax, [rip + jobs_hash]
    mov r13, [rax + rbx*8]
    mov rdi, r13
    call make_paths
    lea rdi, [rip + png_buf]
    call exists
    test eax, eax
    jnz 4f
    mov eax, [rip + mf_next]    # no picture: remembered as failed
    lea rcx, [rip + failed]
    mov [rcx + rax*8], r13
    inc eax
    cmp eax, MF_MAX
    jb 3f
    xor eax, eax
3:  mov [rip + mf_next], eax
4:  inc ebx
    jmp 1b
5:  test r12d, r12d
    jz 9f
    call preview_refresh_all
9:  EPILOGUE

# FN mermaid_timeout() -> eax 150 while a diagram is drawn (its end is looked for), else -1
FN mermaid_timeout
    xor eax, eax                # a Back or a full-screen button to act on: at once
    cmp dword ptr [rip + back_pending], 0
    jne 10f
    cmp dword ptr [rip + open_pending], 0
    jne 10f
    xor ecx, ecx
    lea rdx, [rip + jobs_pid]
1:  cmp ecx, MJ_MAX
    jae 8f
    cmp dword ptr [rdx + rcx*4], 0
    jne 9f
    inc ecx
    jmp 1b
8:  mov eax, -1
    ret
9:  mov eax, 150
10: ret
