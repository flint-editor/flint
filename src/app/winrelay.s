# Files from the command line open in a window that is already there. Every flint window listens on
# DIR/win-PID (DIR as links.s makes it: $XDG_RUNTIME_DIR/flint, else /tmp/flint-UID, 0700 and the
# user's own); its terminals get FLINT_WINDOW=that path, and the window focused last writes its path
# to DIR/win-last. "flint FILE..." with nothing but files (no folder, no option that needs a window
# of its own) offers each, made absolute, to the window of the terminal it runs in, else the one
# focused last, else any: "open PATH" -> "yes". That window opens it as a tab and comes to the
# front, and this flint exits; when none takes them, flint starts as before. Not on Windows.
.include "flint.inc"

.ifndef WINDOWS

.bss
.p2align 3
wr_path: .zero 200              # this window's socket, or empty
wr_last: .zero 200              # DIR/win-last
wr_env: .zero 224               # "FLINT_WINDOW=" and wr_path
wr_addr: .zero 112
wr_try: .zero 4200              # a socket path being tried, then a path being offered
wr_abs: .zero 4200
wr_until: .quad 0
wr_done: .long 0                # winrelay_args: the files were taken
.data
wr_sock: .long -1

.text

# wr_sun(path cstr) -> wr_addr: a sockaddr_un for it (over 103 bytes: eax 0)
wr_sun:
    push rbx
    mov rbx, rdi
    call strlen
    cmp rax, 103
    ja 8f
    lea rdi, [rip + wr_addr]
    mov word ptr [rdi], AF_UNIX
    add rdi, 2
    mov rsi, rbx
    call cstr_copy
    mov eax, 1
    pop rbx
    ret
8:  xor eax, eax
    pop rbx
    ret

# FN winrelay_listen(): this window takes files from the command line (call before any terminal)
FN winrelay_listen
    PROLOGUE
    cmp dword ptr [rip + wr_sock], 0
    jge 9f
    call links_dir_ready
    test eax, eax
    jz 9f
    lea rdi, [rip + wr_last]
    lea rsi, [rip + lk_dir]
    call cstr_copy
    mov rdi, rax
    lea rsi, [rip + .Lslash_last]
    call cstr_copy
    lea rdi, [rip + wr_path]
    lea rsi, [rip + lk_dir]
    call cstr_copy
    mov rdi, rax
    lea rsi, [rip + .Lslash_win]
    call cstr_copy
    mov rbx, rax
    SYS SYS_getpid
    mov rdi, rbx
    mov esi, eax
    call fmt_u64
    mov byte ptr [rbx + rax], 0
    lea rdi, [rip + wr_path]
    call wr_sun
    test eax, eax
    jz 8f
    mov edi, AF_UNIX
    mov esi, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK
    xor edx, edx
    SYS SYS_socket
    test rax, rax
    js 8f
    mov ebx, eax
    lea rdi, [rip + wr_path]
    SYS SYS_unlink
    mov edi, ebx
    lea rsi, [rip + wr_addr]
    mov edx, 110
    SYS SYS_bind
    test rax, rax
    js 7f
    mov edi, ebx
    mov esi, 8
    SYS SYS_listen
    test rax, rax
    js 7f
    mov [rip + wr_sock], ebx
    mov edi, ebx
    mov esi, POLLIN
    lea rdx, [rip + wr_accept]
    xor ecx, ecx
    call watch_add
    # the terminals' programs know this window
    lea rdi, [rip + wr_env]
    lea rsi, [rip + .Lenv_eq]
    call cstr_copy
    mov rdi, rax
    lea rsi, [rip + wr_path]
    call cstr_copy
    lea rdi, [rip + wr_env]
    call term_env_window
    call winrelay_focus         # the newest window is the one focused last until another is
    EPILOGUE
7:  mov edi, ebx
    SYS SYS_close
8:  mov byte ptr [rip + wr_path], 0
9:  EPILOGUE

# FN winrelay_focus(): this window has the focus: it is the one a terminal elsewhere opens files in
FN winrelay_focus
    PROLOGUE
    cmp dword ptr [rip + wr_sock], 0
    jl 9f
    lea rdi, [rip + wr_path]
    call strlen
    mov rdx, rax
    lea rdi, [rip + wr_last]
    lea rsi, [rip + wr_path]
    call file_write_private
9:  EPILOGUE

# FN winrelay_shutdown(): the socket goes
FN winrelay_shutdown
    PROLOGUE
    mov ebx, [rip + wr_sock]
    test ebx, ebx
    js 9f
    mov dword ptr [rip + wr_sock], -1
    mov edi, ebx
    call watch_remove
    mov edi, ebx
    SYS SYS_close
    lea rdi, [rip + wr_path]
    SYS SYS_unlink
9:  EPILOGUE

# wr_accept(fd, revents, ctx): a flint from a terminal offers a file: "open PATH" -> "yes"
wr_accept:
    PROLOGUE
    mov edi, [rip + wr_sock]
    test edi, edi
    js 9f
    xor esi, esi
    xor edx, edx
    mov r10d, SOCK_CLOEXEC
    SYS SYS_accept4
    test rax, rax
    js 9f
    mov ebx, eax
    call time_ms
    lea rsi, [rax + 300]
    mov edi, ebx
    call links_read_line
    lea r12, [rip + .Lno]
    test rax, rax
    js 7f
    cmp rax, 6
    jb 7f
    cmp rax, 4096 + 5
    ja 7f
    cmp dword ptr [rip + lk_line], 0x6e65706f       # "open"
    jne 7f
    cmp byte ptr [rip + lk_line + 4], ' '
    jne 7f
    lea rcx, [rip + lk_line]
    mov byte ptr [rcx + rax], 0
    lea rdi, [rip + wr_abs]
    lea rsi, [rip + lk_line + 5]
    call cstr_copy
    lea r12, [rip + .Lyes]
    mov rdi, r12
    call strlen
    mov rdx, rax
    mov edi, ebx
    mov rsi, r12
    call write_all
    mov edi, ebx
    SYS SYS_close
    lea rdi, [rip + wr_abs]
    call app_open_path
.ifdef MACOS
    call mac_activate
.endif
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE
7:  mov rdi, r12
    call strlen
    mov rdx, rax
    mov edi, ebx
    mov rsi, r12
    call write_all
    mov edi, ebx
    SYS SYS_close
9:  EPILOGUE

# wr_offer(socket path cstr, file cstr) -> eax 1 when the window there took the file
wr_offer:
    PROLOGUE
    mov r13, rsi
    call wr_sun
    test eax, eax
    jz 8f
    mov edi, AF_UNIX
    mov esi, SOCK_STREAM | SOCK_CLOEXEC
    xor edx, edx
    SYS SYS_socket
    test rax, rax
    js 8f
    mov r12d, eax
    mov edi, r12d
    lea rsi, [rip + wr_addr]
    mov edx, 110
    SYS SYS_connect
    test rax, rax
    js 7f                       # nobody listens there (a window that crashed leaves its socket)
    mov edi, r12d
    lea rsi, [rip + .Lopen_sp]
    mov edx, 5
    call write_all
    mov rdi, r13
    call strlen
    mov rdx, rax
    mov edi, r12d
    mov rsi, r13
    call write_all
    mov edi, r12d
    lea rsi, [rip + .Lnl]
    mov edx, 1
    call write_all
    call time_ms
    lea rsi, [rax + 1000]
    mov edi, r12d
    call links_read_line
    cmp rax, 3
    jne 7f
    cmp word ptr [rip + lk_line], 0x6579           # "ye"
    jne 7f
    cmp byte ptr [rip + lk_line + 2], 's'
    jne 7f
    mov edi, r12d
    SYS SYS_close
    mov eax, 1
    EPILOGUE
7:  mov edi, r12d
    SYS SYS_close
8:  xor eax, eax
    EPILOGUE

# wr_offer_all(socket path cstr) -> eax 1 when the window there took every start path (the first
#   refused: none was offered further)
wr_offer_all:
    PROLOGUE
    mov r14, rdi
    xor ebx, ebx
1:  cmp rbx, [rip + g_start_paths + VEC_len]
    jae 5f
    mov rax, [rip + g_start_paths + VEC_ptr]
    mov rsi, [rax + rbx*8]
    lea rdi, [rip + wr_abs]
    call wr_absolute
    mov rdi, r14
    lea rsi, [rip + wr_abs]
    call wr_offer
    test eax, eax
    jnz 2f
    test rbx, rbx
    jz 8f
2:  inc rbx
    jmp 1b
5:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# wr_absolute(buf, path): the path made absolute against the current folder, normalized
wr_absolute:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    cmp byte ptr [r12], '/'
    je 2f
    mov rdi, rbx
    mov esi, 4096
    SYS SYS_getcwd
    test rax, rax
    js 2f
    mov rdi, rbx
    call strlen
    lea rdi, [rbx + rax]
    mov byte ptr [rdi], '/'
    inc rdi
    mov rsi, r12
    call cstr_copy
    jmp 3f
2:  mov rdi, rbx
    mov rsi, r12
    call cstr_copy
3:  mov rdi, rbx
    call path_normalize
    EPILOGUE

# wr_offer_dir(ctx, name, is_dir): another window's socket in DIR, offered the files
wr_offer_dir:
    PROLOGUE
    cmp dword ptr [rip + wr_done], 0
    jne 9f
    mov rbx, rsi
    mov rdi, rbx
    call strlen
    mov rdi, rbx
    mov rsi, rax
    lea rdx, [rip + .Lwin_dash]
    mov ecx, 4
    call str_starts
    test eax, eax
    jz 9f
    movzx eax, byte ptr [rbx + 4]   # win-PID, not win-last
    sub eax, '0'
    cmp eax, 9
    ja 9f
    call time_ms
    cmp rax, [rip + wr_until]
    jae 9f
    lea rdi, [rip + wr_try]
    lea rsi, [rip + lk_dir]
    call cstr_copy
    mov byte ptr [rax], '/'
    lea rdi, [rax + 1]
    mov rsi, rbx
    call cstr_copy
    lea rdi, [rip + wr_try]
    call wr_offer_all
    mov [rip + wr_done], eax
9:  EPILOGUE

# FN winrelay_args(): started with nothing but files: a window already there takes them, and this
#   flint exits. The caller leaves out --wait, --headless, --script, --control and --remote.
FN winrelay_args
    PROLOGUE
    cmp qword ptr [rip + g_start_paths + VEC_len], 0
    je 9f
    # files only: a folder, a link or a pipe is this flint's own
    xor ebx, ebx
1:  cmp rbx, [rip + g_start_paths + VEC_len]
    jae 2f
    mov rax, [rip + g_start_paths + VEC_ptr]
    mov r12, [rax + rbx*8]
    cmp byte ptr [r12], 0
    je 9f
    mov rdi, r12
    call strlen
    mov rdi, r12
    mov rsi, rax
    lea rdx, [rip + .Lflint_colon]
    mov ecx, 6
    call str_starts
    test eax, eax
    jnz 9f
    mov rdi, r12
    call file_type
    test eax, eax
    jz 11f                      # missing: a new file
    cmp eax, 0x8000
    jne 9f
11: inc rbx
    jmp 1b
2:  call links_dir_ready
    test eax, eax
    jz 9f
    call time_ms
    add rax, 2000
    mov [rip + wr_until], rax
    # the window of the terminal this runs in
    lea rdi, [rip + .Lenv_name]
    call getenv
    test rax, rax
    jz 3f
    mov rdi, rax
    call wr_offer_all
    test eax, eax
    jnz 8f
3:  # the window focused last
    lea rdi, [rip + wr_last]
    lea rsi, [rip + lk_dir]
    call cstr_copy
    mov rdi, rax
    lea rsi, [rip + .Lslash_last]
    call cstr_copy
    lea rdi, [rip + wr_last]
    call file_read_all
    test rax, rax
    jz 4f
    mov r12, rax
    xor r13d, r13d
    cmp rdx, 103
    ja 31f
    lea rdi, [rip + wr_try]
    mov rsi, r12
    call cstr_copy
    mov r13d, 1
31: mov rdi, r12
    call mem_free
    test r13d, r13d
    jz 4f
    lea rdi, [rip + wr_try]
    call wr_offer_all
    test eax, eax
    jnz 8f
4:  # any window
    lea rdi, [rip + lk_dir]
    lea rsi, [rip + wr_offer_dir]
    xor edx, edx
    call dir_each
    cmp dword ptr [rip + wr_done], 0
    je 9f
8:  xor edi, edi
    call sys_exit
9:  EPILOGUE

.section .rodata
.Lslash_win: .asciz "/win-"
.Lslash_last: .asciz "/win-last"
.Lwin_dash: .asciz "win-"
.Lenv_name: .asciz "FLINT_WINDOW"
.Lenv_eq: .asciz "FLINT_WINDOW="
.Lflint_colon: .asciz "flint:"
.Lopen_sp: .ascii "open "
.Lnl: .ascii "\n"
.Lyes: .asciz "yes\n"
.Lno: .asciz "no\n"
.text

.else

FN winrelay_listen
    ret
FN winrelay_focus
    ret
FN winrelay_shutdown
    ret
FN winrelay_args
    ret

.endif
