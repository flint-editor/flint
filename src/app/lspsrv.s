# language servers and debug adapters an extension reports: the rows of the Language Servers page
# (feature lsp-servers) and of the Debug Adapters page (feature dap-adapters). An extension whose
# manifest says [provides] language_servers = yes sends "ID lsp-servers LEN" and the whole list, and
# "ID lsp-catalog LEN" with the servers it can install (Browse); flint keeps a copy of each per
# extension and asks for changes with "0 lsp-action ACTION ID". debug_adapters = yes, dap-adapters,
# dap-catalog and dap-action are the same for adapters. Which list the functions work on is ls_kind
# (LSK_*), which their callers set (lspsrv_kind). The headless commands print-lsp-servers,
# print-lsp-catalog, lsp-action and their print-dap-adapters, print-dap-catalog, dap-action are here
# too (lsp_ctl, in control.s's tables). code_tools = yes, code-tools, code-tools-catalog and
# code-tool-action are the same for the Formatters & Linters page (LSK_TOOLS), whose rows may also
# be registries (the state "registry"); print-code-tools, print-code-tools-catalog, code-tool-action.
.include "flint.inc"

.equ LS_ROWS_MAX, 256
.equ LS_CAT_MAX, 1024
.equ LS_ID_MAX, 128
.equ LS_FIELD_MAX, 4096
.equ LS_ACTION_MAX, 32

# what an extension contributes, in a table indexed like g_exts
STRUCT
F LSX_provides, 8       # [provides] language_servers = yes
F LSX_buf, 8            # the copy of its last list the rows point into, or 0
F LSX_rows, VEC_SIZE    # LSR records
F LSX_catbuf, 8         # the copy of its last catalog, or 0
F LSX_cat, VEC_SIZE     # LSR records with the LCF_* strings
F LSX_tag, 8            # the catalog's tag (into catbuf), and its length
F LSX_taglen, 8
ENDSTRUCT LSX_SIZE
.equ LS_STRIDE, LSK_COUNT * LSX_SIZE    # an extension's lists, in LSK_* order

.bss
.p2align 3
ls_tab: .zero LS_STRIDE * EXT_CAP
ls_kind: .quad 0                # LSK_*: the list the functions work on
ls_new: .zero VEC_SIZE          # parse_list: the rows being parsed, pointing into the body
ls_copy: .quad 0                #   and after it, the copy they point into
ls_tag: .quad 0                 #   a tagged list's tag
ls_taglen: .quad 0
ls_line: .zero SB_SIZE
ls_line2: .zero SB_SIZE         # an action's word, as a C string
ls_out: .quad 0                 # a headless command's output

.text

# FN lspsrv_kind(LSK_*): the list the following calls work on
FN lspsrv_kind
    mov [rip + ls_kind], rdi
    ret

# lsx(ext) -> LSX*: its record of the ls_kind list
lsx:
    mov rax, rdi
    sub rax, [rip + g_exts + VEC_ptr]
    xor edx, edx
    mov ecx, EXT_SIZE
    div rcx
    imul rax, rax, LS_STRIDE
    lea rcx, [rip + ls_tab]
    add rax, rcx
    imul rcx, [rip + ls_kind], LSX_SIZE
    add rax, rcx
    ret

# kind_base() -> rdx the ls_kind list's record of the first extension
kind_base:
    lea rdx, [rip + ls_tab]
    imul rax, [rip + ls_kind], LSX_SIZE
    add rdx, rax
    ret

# FN lspsrv_wake(): the page of the ls_kind list opened: the idle extensions that provide it start
#   (the Debug extension starts on a command, so its adapters would not be listed until then)
FN lspsrv_wake
    PROLOGUE
    xor r12d, r12d
1:  cmp r12, [rip + g_exts + VEC_len]
    jae 9f
    imul rbx, r12, EXT_SIZE
    add rbx, [rip + g_exts + VEC_ptr]
    inc r12
    cmp dword ptr [rbx + EXT_status], ES_IDLE
    jne 1b
    mov rdi, rbx
    call lsx
    cmp qword ptr [rax + LSX_provides], 0
    je 1b
    mov rdi, rbx
    call ext_start
    jmp 1b
9:  EPILOGUE

# FN lspsrv_manifest_kv(ext, ini) -> eax 1 when the [provides] key was language_servers or
#   debug_adapters
FN lspsrv_manifest_kv
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov qword ptr [rip + ls_kind], LSK_SERVERS
    mov rdi, r12
    lea rsi, [rip + .Lk_provides]
    call ini_key_is
    test eax, eax
    jnz 1f
    mov qword ptr [rip + ls_kind], LSK_ADAPTERS
    mov rdi, r12
    lea rsi, [rip + .Lk_provides_dap]
    call ini_key_is
    test eax, eax
    jnz 1f
    mov qword ptr [rip + ls_kind], LSK_TOOLS
    mov rdi, r12
    lea rsi, [rip + .Lk_provides_tool]
    call ini_key_is
    test eax, eax
    jz 9f
1:  mov rdi, rbx
    call lsx
    mov r13, rax
    mov rdi, [r12 + INI_val]
    mov rsi, [r12 + INI_vallen]
    call parse_bool
    mov [r13 + LSX_provides], rax
    mov eax, 1
9:  EPILOGUE

# FN lspsrv_gone(ext): its rows and catalogs of both lists go (it stopped, or its manifest is read
#   again)
FN lspsrv_gone
    PROLOGUE
    mov r12, rdi
    mov r13, [rip + ls_kind]
    xor ebx, ebx
1:  mov [rip + ls_kind], rbx
    mov rdi, r12
    call gone_one
    inc rbx
    cmp rbx, LSK_COUNT
    jb 1b
    mov [rip + ls_kind], r13
    EPILOGUE

# gone_one(ext): the ls_kind list's rows and catalog go
gone_one:
    PROLOGUE
    call lsx
    mov rbx, rax
    mov rdi, [rbx + LSX_buf]
    call mem_free
    mov rdi, [rbx + LSX_catbuf]
    call mem_free
    xor eax, eax
    mov [rbx + LSX_buf], rax
    mov [rbx + LSX_catbuf], rax
    mov [rbx + LSX_tag], rax
    mov [rbx + LSX_taglen], rax
    lea rdi, [rbx + LSX_rows]
    call vec_free
    lea rdi, [rbx + LSX_cat]
    call vec_free
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# FN lspsrv_reset(ext): a record being (re)loaded from its manifest starts with nothing
FN lspsrv_reset
    PROLOGUE
    mov rbx, rdi
    call lspsrv_gone
    mov r13, [rip + ls_kind]
    xor r12d, r12d
1:  mov [rip + ls_kind], r12
    mov rdi, rbx
    call lsx
    mov qword ptr [rax + LSX_provides], 0
    inc r12
    cmp r12, LSK_COUNT
    jb 1b
    mov [rip + ls_kind], r13
    EPILOGUE

# FN lspsrv_set(ext, body, len) -> rax 0, or the error reply's "CODE TEXT": its rows replaced by the
#   body's: N LF, then N rows STATE ID_LEN LANG_LEN NAME_LEN VERSION_LEN LATEST_LEN SOURCE_LEN
#   PATH_LEN ERROR_LEN [PID LOG_LEN TYPES_LEN] LF and the eight strings (with the three numbers, the
#   log's path and the debugger types follow). Anything malformed changes nothing.
FN lspsrv_set
    PROLOGUE 16
    mov rbx, rdi
    mov [rsp], rsi
    mov [rsp + 8], rdx
    call lsx
    mov r15, rax
    cmp qword ptr [r15 + LSX_provides], 0
    je 7f
    mov rdi, [rsp]
    mov rsi, [rsp + 8]
    mov edx, LSF_COUNT
    lea rcx, [rip + lspsrv_state_names]
    cmp qword ptr [rip + ls_kind], LSK_TOOLS
    jne 1f
    lea rcx, [rip + lspsrv_tool_state_names]    # a tools row may be a registry
1:  mov r8d, LS_ROWS_MAX
    xor r9d, r9d
    mov r10, rbx
    call parse_list
    cmp eax, 1
    je 5f
    cmp eax, 2
    je 6f
    mov rdi, [r15 + LSX_buf]
    call mem_free
    lea rdi, [r15 + LSX_rows]
    call vec_free
    mov rax, [rip + ls_copy]
    mov [r15 + LSX_buf], rax
    lea rdi, [r15 + LSX_rows]
    call take_new
    xor eax, eax
    EPILOGUE
5:  lea rax, [rip + err_syntax]
    jmp kind_err
6:  lea rax, [rip + err_toobig]
    jmp kind_err
7:  lea rax, [rip + err_provides]
    jmp kind_err

# FN lspsrv_set_catalog(ext, body, len) -> rax 0, or "CODE TEXT": its catalog replaced by the body's:
#   N TAG_LEN LF, the tag, then N rows STATE NAME_LEN DESC_LEN LANGS_LEN SOURCE_LEN VERSION_LEN
#   NOTE_LEN LF and the six strings. Anything malformed changes nothing.
FN lspsrv_set_catalog
    PROLOGUE 16
    mov rbx, rdi
    mov [rsp], rsi
    mov [rsp + 8], rdx
    call lsx
    mov r15, rax
    cmp qword ptr [r15 + LSX_provides], 0
    je 7f
    mov rdi, [rsp]
    mov rsi, [rsp + 8]
    mov edx, LCF_COUNT
    lea rcx, [rip + lspsrv_cat_state_names]
    mov r8d, LS_CAT_MAX
    mov r9d, 1
    mov r10, rbx
    call parse_list
    cmp eax, 1
    je 5f
    cmp eax, 2
    je 6f
    mov rdi, [r15 + LSX_catbuf]
    call mem_free
    lea rdi, [r15 + LSX_cat]
    call vec_free
    mov rax, [rip + ls_copy]
    mov [r15 + LSX_catbuf], rax
    mov rax, [rip + ls_tag]
    mov [r15 + LSX_tag], rax
    mov rax, [rip + ls_taglen]
    mov [r15 + LSX_taglen], rax
    lea rdi, [r15 + LSX_cat]
    call take_new
    xor eax, eax
    EPILOGUE
5:  lea rax, [rip + .Le_cat_syntax]
    EPILOGUE
6:  lea rax, [rip + .Le_cat_toobig]
    EPILOGUE
7:  lea rax, [rip + err_provides]
    jmp kind_err

# kind_err(rax a table of two messages) -> rax the ls_kind list's (the caller's epilogue follows)
kind_err:
    mov rcx, [rip + ls_kind]
    mov rax, [rax + rcx*8]
    lea rsp, [rbp - 40]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

# take_new(vec*): ls_new's rows become the vector's (ls_new starts empty again); the page redraws
take_new:
    mov rax, [rip + ls_new + VEC_ptr]
    mov [rdi + VEC_ptr], rax
    mov rax, [rip + ls_new + VEC_len]
    mov [rdi + VEC_len], rax
    mov rax, [rip + ls_new + VEC_cap]
    mov [rdi + VEC_cap], rax
    xor eax, eax
    mov [rip + ls_new + VEC_ptr], rax
    mov [rip + ls_new + VEC_len], rax
    mov [rip + ls_new + VEC_cap], rax
    mov dword ptr [rip + g_dirty], 1
    ret

# line_ok(ptr, len) -> eax 1 when the bytes hold no NUL or LF
line_ok:
    xor ecx, ecx
1:  cmp rcx, rsi
    jae 8f
    movzx eax, byte ptr [rdi + rcx]
    test eax, eax
    jz 9f
    cmp eax, 10
    je 9f
    inc rcx
    jmp 1b
8:  mov eax, 1
    ret
9:  xor eax, eax
    ret

# parse_list(body, len, nstr, states, max, tagged, r10 ext) -> eax 0, 1 malformed, 2 too many rows.
#   On 0 the rows are in ls_new (LSR records, LSR_ext the extension), pointing into ls_copy, a copy
#   of the body the caller keeps; a tagged list's tag is ls_tag / ls_taglen. The first string of a
#   row is its id: visible ASCII, unique; the others hold no NUL or LF.
parse_list:
    PROLOGUE 64
    mov [rsp], rdi
    mov [rsp + 8], rsi
    mov [rsp + 16], rdx
    mov [rsp + 24], rcx
    mov [rsp + 32], r8
    mov [rsp + 40], r9
    mov rbx, r10
    xor eax, eax
    mov [rip + ls_new + VEC_len], rax
    mov [rip + ls_tag], rax
    mov [rip + ls_taglen], rax
    call ai_rd_init
    call ai_rd_num
    test edx, edx
    jz .Lpl_syntax
    mov r12, rax
    cmp qword ptr [rsp + 40], 0
    je 1f
    call ai_rd_num
    test edx, edx
    jz .Lpl_syntax
    cmp rax, LS_FIELD_MAX
    ja .Lpl_syntax
    mov [rip + ls_taglen], rax
1:  call ai_rd_eol
    test eax, eax
    jz .Lpl_syntax
    cmp qword ptr [rsp + 40], 0
    je 2f
    mov rdi, [rip + ls_taglen]
    call ai_rd_take
    test rax, rax
    jz .Lpl_syntax
    mov [rip + ls_tag], rax
    mov rdi, rax
    mov rsi, [rip + ls_taglen]
    call line_ok
    test eax, eax
    jz .Lpl_syntax
2:  cmp r12, [rsp + 32]
    ja .Lpl_toobig
.Lpl_row:
    test r12, r12
    jz .Lpl_parsed
    dec r12
    lea rdi, [rip + ls_new]
    mov esi, LSR_SIZE
    call vec_push
    mov r13, rax
    mov [r13 + LSR_ext], rbx
    mov rax, [rip + ls_kind]
    mov [r13 + LSR_kind], rax
    call ai_rd_word
    mov rdi, [rsp + 24]
    mov rsi, rax
    call state_in
    test rax, rax
    js .Lpl_syntax
    mov [r13 + LSR_state], rax
    mov [r13 + LSR_given], rax
    xor eax, eax
    mov [r13 + LSR_pid], rax
    mov [r13 + LSR_str + 16 * LSF_LOG], rax
    mov [r13 + LSR_str + 16 * LSF_LOG + 8], rax
    mov [r13 + LSR_str + 16 * LSF_TYPES], rax
    mov [r13 + LSR_str + 16 * LSF_TYPES + 8], rax
    mov rax, [rsp + 16]
    mov [rsp + 48], rax             # the strings this row has
    xor r14d, r14d
3:  call ai_rd_num                  # the lengths
    test edx, edx
    jz .Lpl_syntax
    cmp rax, LS_FIELD_MAX
    ja .Lpl_syntax
    mov rcx, r14
    shl rcx, 4
    mov [r13 + rcx + LSR_str + 8], rax
    inc r14
    cmp r14, [rsp + 16]
    jb 3b
    call ai_rd_eol
    test eax, eax
    jnz 31f
    # a row may go on with PID LOG_LEN TYPES_LEN (a catalog entry may not)
    cmp qword ptr [rsp + 40], 0
    jne .Lpl_syntax
    call ai_rd_num
    test edx, edx
    jz .Lpl_syntax
    cmp rax, 0x7fffffff
    ja .Lpl_syntax
    mov [r13 + LSR_pid], rax
    call ai_rd_num
    test edx, edx
    jz .Lpl_syntax
    cmp rax, LS_FIELD_MAX
    ja .Lpl_syntax
    mov [r13 + LSR_str + 16 * LSF_LOG + 8], rax
    call ai_rd_num
    test edx, edx
    jz .Lpl_syntax
    cmp rax, LS_FIELD_MAX
    ja .Lpl_syntax
    mov [r13 + LSR_str + 16 * LSF_TYPES + 8], rax
    mov qword ptr [rsp + 48], LSF_ALL
    call ai_rd_eol
    test eax, eax
    jz .Lpl_syntax
31: xor r14d, r14d
4:  mov rcx, r14                    # the strings
    shl rcx, 4
    mov rdi, [r13 + rcx + LSR_str + 8]
    call ai_rd_take
    test rax, rax
    jz .Lpl_syntax
    mov rcx, r14
    shl rcx, 4
    mov [r13 + rcx + LSR_str], rax
    test r14, r14
    jz 5f
    mov rdi, rax
    mov rsi, [r13 + rcx + LSR_str + 8]
    call line_ok
    test eax, eax
    jz .Lpl_syntax
5:  inc r14
    cmp r14, [rsp + 48]
    jb 4b
    mov rdi, [r13 + LSR_str]
    mov rsi, [r13 + LSR_str + 8]
    mov edx, LS_ID_MAX
    call ai_word_ok
    test eax, eax
    jz .Lpl_syntax
    jmp .Lpl_row
.Lpl_parsed:
    call ai_rd_done
    test eax, eax
    jz .Lpl_syntax
    # an id names one row
    xor r12d, r12d
6:  cmp r12, [rip + ls_new + VEC_len]
    jae 9f
    imul r13, r12, LSR_SIZE
    add r13, [rip + ls_new + VEC_ptr]
    xor r14d, r14d
7:  cmp r14, r12
    jae 8f
    imul rax, r14, LSR_SIZE
    add rax, [rip + ls_new + VEC_ptr]
    inc r14
    mov rdx, [rax + LSR_str + 8]
    cmp rdx, [r13 + LSR_str + 8]
    jne 7b
    mov rdi, [rax + LSR_str]
    mov rsi, [r13 + LSR_str]
    call memeq
    test eax, eax
    jnz .Lpl_syntax
    jmp 7b
8:  inc r12
    jmp 6b
9:  # a copy of the body, the rows and the tag moved onto it
    mov rdi, [rsp + 8]
    inc rdi
    call mem_alloc
    mov [rip + ls_copy], rax
    mov rdi, rax
    mov rsi, [rsp]
    mov rdx, [rsp + 8]
    call memcpy
    mov rdx, [rip + ls_copy]
    sub rdx, [rsp]                  # the distance from body to copy
    cmp qword ptr [rip + ls_tag], 0
    je 10f
    add [rip + ls_tag], rdx
10: mov r8, [rsp + 16]             # the strings to move: a row's optional ones too (0: none)
    cmp qword ptr [rsp + 40], 0
    jne 101f
    mov r8d, LSF_ALL
101: xor r12d, r12d
11: cmp r12, [rip + ls_new + VEC_len]
    jae 13f
    imul r13, r12, LSR_SIZE
    add r13, [rip + ls_new + VEC_ptr]
    xor ecx, ecx
12: mov rax, rcx
    shl rax, 4
    cmp qword ptr [r13 + rax + LSR_str], 0
    je 121f
    add [r13 + rax + LSR_str], rdx
121: inc rcx
    cmp rcx, r8
    jb 12b
    inc r12
    jmp 11b
13: xor eax, eax
    EPILOGUE
.Lpl_toobig:
    mov eax, 2
    EPILOGUE
.Lpl_syntax:
    mov eax, 1
    EPILOGUE

# state_in(names, ptr, len) -> rax the index of the name in the 0-ended table, or -1
state_in:
    PROLOGUE
    mov r14, rdi
    mov rbx, rsi
    mov r12, rdx
    xor r13d, r13d
1:  mov rdx, [r14 + r13*8]
    test rdx, rdx
    jz 8f
    mov rdi, rbx
    mov rsi, r12
    call str_eq_cstr
    test eax, eax
    jnz 2f
    inc r13
    jmp 1b
2:  mov rax, r13
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# rows_at(i, vec offset in LSX) -> rax LSR*, or 0 past the last: the rows of the extensions in g_exts'
#   order
rows_at:
    call kind_base
    xor ecx, ecx
1:  cmp rcx, [rip + g_exts + VEC_len]
    jae 8f
    mov rax, [rdx + rsi + VEC_len]
    cmp rdi, rax
    jb 2f
    sub rdi, rax
    add rdx, LS_STRIDE
    inc rcx
    jmp 1b
2:  imul rax, rdi, LSR_SIZE
    add rax, [rdx + rsi + VEC_ptr]
    ret
8:  xor eax, eax
    ret

# rows_count(vec offset in LSX) -> rax
rows_count:
    call kind_base
    xor eax, eax
    xor ecx, ecx
1:  cmp rcx, [rip + g_exts + VEC_len]
    jae 9f
    add rax, [rdx + rdi + VEC_len]
    add rdx, LS_STRIDE
    inc rcx
    jmp 1b
9:  ret

# FN lspsrv_count() -> rax the server rows of every extension
FN lspsrv_count
    mov edi, LSX_rows
    jmp rows_count

# FN lspsrv_row(i) -> rax LSR*, or 0 past the last
FN lspsrv_row
    mov esi, LSX_rows
    jmp rows_at

# FN lspsrv_cat_count() -> rax the catalog rows of every extension
FN lspsrv_cat_count
    mov edi, LSX_cat
    jmp rows_count

# FN lspsrv_cat_row(i) -> rax LSR* (LCF_* strings), or 0 past the last
FN lspsrv_cat_row
    mov esi, LSX_cat
    jmp rows_at

# FN lspsrv_cat_tag() -> rax ptr, rdx len of the first catalog's tag (rdx 0 without one)
FN lspsrv_cat_tag
    call kind_base
    mov r8, rdx
    xor ecx, ecx
1:  cmp rcx, [rip + g_exts + VEC_len]
    jae 8f
    mov rdx, [r8 + LSX_taglen]
    test rdx, rdx
    jnz 2f
    add r8, LS_STRIDE
    inc rcx
    jmp 1b
2:  mov rax, [r8 + LSX_tag]
    ret
8:  xor eax, eax
    xor edx, edx
    ret

# FN lspsrv_live(): the adapter rows that name debugger types (LSF_TYPES) say running, with the
#   adapter's pid, while a debug session runs an adapter of one of those types that flint started
#   (dap_adapter_find); otherwise the state the extension sent, and no pid
FN lspsrv_live
    PROLOGUE
    mov r13, [rip + ls_kind]
    mov qword ptr [rip + ls_kind], LSK_ADAPTERS
    xor ebx, ebx
1:  mov rdi, rbx
    call lspsrv_row
    test rax, rax
    jz 9f
    inc rbx
    mov r12, rax
    cmp qword ptr [r12 + LSR_str + 16 * LSF_TYPES + 8], 0
    je 1b
    mov rdi, [r12 + LSR_ext]
    mov rsi, [r12 + LSR_str + 16 * LSF_TYPES]
    mov rdx, [r12 + LSR_str + 16 * LSF_TYPES + 8]
    call dap_adapter_find
    mov rcx, [r12 + LSR_given]
    xor edx, edx
    test rax, rax
    jz 2f
    mov ecx, LSS_RUNNING
    mov edx, [rax + DS_pid]
2:  mov [r12 + LSR_state], rcx
    mov [r12 + LSR_pid], rdx
    jmp 1b
9:  mov [rip + ls_kind], r13
    EPILOGUE

# FN lspsrv_find(ptr, len) -> rax the server row whose id it is, or 0
FN lspsrv_find
    lea rcx, [rip + lspsrv_row]
    jmp find_in

# FN lspsrv_cat_find(ptr, len) -> rax the catalog row of that name, or 0
FN lspsrv_cat_find
    lea rcx, [rip + lspsrv_cat_row]
    jmp find_in

# find_in(ptr, len, row fn) -> rax the row whose first string it is, or 0
find_in:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov r15, rcx
    xor ebx, ebx
1:  mov rdi, rbx
    call r15
    test rax, rax
    jz 9f
    inc rbx
    mov r14, rax
    cmp r13, [r14 + LSR_str + 8]
    jne 1b
    mov rdi, r12
    mov rsi, [r14 + LSR_str]
    mov rdx, r13
    call memeq
    test eax, eax
    jz 1b
    mov rax, r14
9:  EPILOGUE

# FN lspsrv_action(LSR*, action ptr, len) -> eax 1 when "0 lsp-action ACTION ID" went to the row's
#   extension (it agreed lsp-servers and the action is a word of at most 32 bytes). ID is the row's
#   first string: a server's id, a catalog entry's name.
FN lspsrv_action
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, r12
    mov rsi, r13
    mov edx, LS_ACTION_MAX
    call ai_word_ok
    test eax, eax
    jz 8f
    mov rdi, [rbx + LSR_ext]
    mov rax, [rbx + LSR_kind]
    lea rcx, [rip + kind_feature]
    mov esi, [rcx + rax*4]
    call ext_feature
    test eax, eax
    jz 8f
    lea rdi, [rip + ls_line]
    call sb_clear
    mov rax, [rbx + LSR_kind]
    lea rcx, [rip + kind_event]
    mov rsi, [rcx + rax*8]
    lea rdi, [rip + ls_line]
    call sb_push_cstr
    lea rdi, [rip + ls_line]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rdi, [rip + ls_line]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + ls_line]
    mov rsi, [rbx + LSR_str]
    mov rdx, [rbx + LSR_str + 8]
    call sb_push
    lea rdi, [rip + ls_line]
    mov esi, 10
    call sb_push_byte
    mov rdi, [rbx + LSR_ext]
    mov rsi, [rip + ls_line + SB_ptr]
    mov rdx, [rip + ls_line + SB_len]
    call ext_send
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN lspsrv_provides(ext, LSK_*) -> eax 1 when its manifest says it provides that list
FN lspsrv_provides
    PROLOGUE
    mov r12, [rip + ls_kind]
    mov [rip + ls_kind], rsi
    call lsx
    mov rbx, [rax + LSX_provides]
    mov [rip + ls_kind], r12
    xor eax, eax
    test rbx, rbx
    setnz al
    EPILOGUE

# FN lspsrv_shared(ext, LSK_*) -> rax "$HOME/.flint/servers" (adapters, tools), made if it was not there:
#   the folder in flint's own home where an extension that provides that list installs what it lists,
#   shared by every project and kept when the extension is reinstalled; 0 when it provides no such
#   list or there is no home. The extension may write there and start what it put there (confine.s),
#   and is told the folder as FLINT_SERVERS, FLINT_ADAPTERS, FLINT_TOOLS (ext.s). Static: copy it
FN lspsrv_shared
    PROLOGUE
    mov rbx, rsi
    call lspsrv_provides
    test eax, eax
    jz 8f
    mov rdi, rbx
    call lspsrv_shared_dir
    test rax, rax
    jz 8f
    mov rbx, rax
    mov rdi, rax
    call mkdir_p
    mov rax, rbx
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN lspsrv_shared_dir(LSK_*) -> rax that folder's path whoever provides the list (static), 0 with no home
FN lspsrv_shared_dir
    PROLOGUE
    mov rbx, rdi
    lea rdi, [rip + ls_shared]
    call sb_clear
    lea rdi, [rip + .Lsh_home]
    call getenv
    test rax, rax
    jz 8f
    cmp byte ptr [rax], 0
    je 8f
    lea rdi, [rip + ls_shared]
    mov rsi, rax
    call sb_push_cstr
    lea rdi, [rip + ls_shared]
    lea rcx, [rip + shared_names]
    mov rsi, [rcx + rbx*8]
    call sb_push_cstr
    lea rdi, [rip + ls_shared]
    xor esi, esi
    call sb_push_byte
    mov rax, [rip + ls_shared + SB_ptr]
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

.bss
.p2align 3
ls_shared: .zero SB_SIZE
.section .rodata
.Lsh_home: .asciz "HOME"
.Lsh_servers: .asciz "/.flint/servers"
.Lsh_adapters: .asciz "/.flint/adapters"
.Lsh_tools: .asciz "/.flint/tools"
.p2align 3
shared_names: .quad .Lsh_servers, .Lsh_adapters, .Lsh_tools
.text

# FN lspsrv_action_all(action cstr) -> eax the extensions "0 …-action ACTION -" went to: every one
#   that provides the ls_kind list and agreed its feature (an action with no row: Add registry)
FN lspsrv_action_all
    PROLOGUE
    mov r14, rdi
    xor r12d, r12d
    xor r13d, r13d
1:  cmp r12, [rip + g_exts + VEC_len]
    jae 9f
    imul rbx, r12, EXT_SIZE
    add rbx, [rip + g_exts + VEC_ptr]
    inc r12
    mov rdi, rbx
    call lsx
    cmp qword ptr [rax + LSX_provides], 0
    je 1b
    mov rdi, rbx
    mov rax, [rip + ls_kind]
    lea rcx, [rip + kind_feature]
    mov esi, [rcx + rax*4]
    call ext_feature
    test eax, eax
    jz 1b
    lea rdi, [rip + ls_line]
    call sb_clear
    mov rax, [rip + ls_kind]
    lea rcx, [rip + kind_event]
    mov rsi, [rcx + rax*8]
    lea rdi, [rip + ls_line]
    call sb_push_cstr
    lea rdi, [rip + ls_line]
    mov rsi, r14
    call sb_push_cstr
    lea rdi, [rip + ls_line]
    lea rsi, [rip + .Ls_no_id]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + ls_line + SB_ptr]
    mov rdx, [rip + ls_line + SB_len]
    call ext_send
    inc r13d
    jmp 1b
9:  mov eax, r13d
    EPILOGUE

# FN lspsrv_action_cstr(LSR*, action cstr) -> eax as lspsrv_action
# FN lspsrv_action_id(ext, LSK_*, action cstr, id cstr) -> eax 1 when "0 lsp-action ACTION ID" (or the
#   kind's own event) went to the extension, which agreed the kind's feature: an action for something
#   that has no row (an adapter that is not installed and whose catalog has not come)
FN lspsrv_action_id
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    lea rcx, [rip + kind_feature]
    mov esi, [rcx + r12*4]
    call ext_feature
    test eax, eax
    jz 8f
    lea rdi, [rip + ls_line]
    call sb_clear
    lea rcx, [rip + kind_event]
    mov rsi, [rcx + r12*8]
    lea rdi, [rip + ls_line]
    call sb_push_cstr
    lea rdi, [rip + ls_line]
    mov rsi, r13
    call sb_push_cstr
    lea rdi, [rip + ls_line]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + ls_line]
    mov rsi, r14
    call sb_push_cstr
    lea rdi, [rip + ls_line]
    mov esi, 10
    call sb_push_byte
    mov rdi, rbx
    mov rsi, [rip + ls_line + SB_ptr]
    mov rdx, [rip + ls_line + SB_len]
    call ext_send
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

FN lspsrv_action_cstr
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rsi
    call strlen
    mov rdi, rbx
    mov rsi, r12
    mov rdx, rax
    call lspsrv_action
    EPILOGUE

# ---------------- headless commands ----------------

# out_str(ptr, len): the bytes, or "-" when there are none
out_str:
    test rsi, rsi
    jnz 1f
    lea rsi, [rip + .Ls_dash]
    mov rdi, [rip + ls_out]
    jmp sb_push_cstr
1:  mov rdx, rsi
    mov rsi, rdi
    mov rdi, [rip + ls_out]
    jmp sb_push

# print_rows(row fn, states, labels, nstr): a line per row, "ID STATE label=S…" ("-" for empty)
print_rows:
    PROLOGUE 32
    mov [rsp], rdi
    mov [rsp + 8], rsi
    mov [rsp + 16], rdx
    mov [rsp + 24], rcx
    xor ebx, ebx
1:  mov rdi, rbx
    call [rsp]
    test rax, rax
    jz 9f
    inc rbx
    mov r12, rax
    mov rdi, [r12 + LSR_str]
    mov rsi, [r12 + LSR_str + 8]
    call out_str
    mov rdi, [rip + ls_out]
    mov esi, ' '
    call sb_push_byte
    mov rax, [r12 + LSR_state]
    mov rcx, [rsp + 8]
    mov rsi, [rcx + rax*8]
    mov rdi, [rip + ls_out]
    call sb_push_cstr
    mov r13d, 1
2:  mov rdi, [rip + ls_out]
    mov rcx, [rsp + 16]
    mov rsi, [rcx + r13*8]
    call sb_push_cstr
    mov rax, r13
    shl rax, 4
    mov rdi, [r12 + rax + LSR_str]
    mov rsi, [r12 + rax + LSR_str + 8]
    call out_str
    inc r13
    cmp r13, [rsp + 24]
    jb 2b
    # a row's optional fields, when it has them: pid=P log=L types=T
    cmp qword ptr [rsp + 24], LSF_COUNT
    jne 3f
    mov rax, [r12 + LSR_pid]
    or rax, [r12 + LSR_str + 16 * LSF_LOG + 8]
    or rax, [r12 + LSR_str + 16 * LSF_TYPES + 8]
    jz 3f
    mov rdi, [rip + ls_out]
    lea rsi, [rip + .Lf_pid]
    call sb_push_cstr
    mov rdi, [rip + ls_out]
    mov rsi, [r12 + LSR_pid]
    call sb_push_u64
    mov rdi, [rip + ls_out]
    lea rsi, [rip + .Lf_log]
    call sb_push_cstr
    mov rdi, [r12 + LSR_str + 16 * LSF_LOG]
    mov rsi, [r12 + LSR_str + 16 * LSF_LOG + 8]
    call out_str
    mov rdi, [rip + ls_out]
    lea rsi, [rip + .Lf_types]
    call sb_push_cstr
    mov rdi, [r12 + LSR_str + 16 * LSF_TYPES]
    mov rsi, [r12 + LSR_str + 16 * LSF_TYPES + 8]
    call out_str
3:  mov rdi, [rip + ls_out]
    mov esi, 10
    call sb_push_byte
    jmp 1b
9:  EPILOGUE

# print-lsp-servers: a line per row, "ID STATE lang=L name=N version=V latest=X source=S path=P
#   error=E" ("-" for an empty field)
c_print:
    mov qword ptr [rip + ls_kind], LSK_SERVERS
c_print_kind:
    mov [rip + ls_out], rdi
    PROLOGUE
    lea rdi, [rip + lspsrv_row]
    lea rsi, [rip + lspsrv_tool_state_names]    # the servers' and adapters' states, then registry
    lea rdx, [rip + field_labels]
    mov ecx, LSF_COUNT
    call print_rows
    xor eax, eax
    EPILOGUE

# print-lsp-catalog: "tag=T", then a line per entry, "NAME STATE desc=D langs=L source=S version=V
#   note=N"
c_print_catalog:
    mov qword ptr [rip + ls_kind], LSK_SERVERS
c_print_catalog_kind:
    mov [rip + ls_out], rdi
    PROLOGUE
    lea rsi, [rip + .Ls_tag]
    mov rdi, [rip + ls_out]
    call sb_push_cstr
    call lspsrv_cat_tag
    mov rdi, rax
    mov rsi, rdx
    call out_str
    mov rdi, [rip + ls_out]
    mov esi, 10
    call sb_push_byte
    lea rdi, [rip + lspsrv_cat_row]
    lea rsi, [rip + lspsrv_cat_state_names]
    lea rdx, [rip + cat_labels]
    mov ecx, LCF_COUNT
    call print_rows
    xor eax, eax
    EPILOGUE

# lsp-action ACTION ID: the server row's (else the catalog entry's) "0 lsp-action ACTION ID"
c_action:
    mov qword ptr [rip + ls_kind], LSK_SERVERS
c_action_kind:
    mov [rip + ls_out], rdi
    PROLOGUE 16
    mov rbx, rsi
    mov r12, rdx
    mov rdi, rbx
    mov rsi, r12
    call next_word
    mov r13, rax                    # the action
    mov r14, rdx
    add rbx, rcx
    sub r12, rcx
    mov rdi, rbx
    mov rsi, r12
    call next_word
    mov rbx, rax
    mov r12, rdx
    mov rdi, rbx
    mov rsi, r12
    call lspsrv_find
    test rax, rax
    jnz 1f
    mov rdi, rbx
    mov rsi, r12
    call lspsrv_cat_find
    test rax, rax
    jnz 1f
    cmp r12, 1                      # "-": an action with no row, to every extension of the list
    jne 8f
    cmp byte ptr [rbx], '-'
    jne 8f
    lea rdi, [rip + ls_line2]
    call sb_clear
    lea rdi, [rip + ls_line2]
    mov rsi, r13
    mov rdx, r14
    call sb_push
    lea rdi, [rip + ls_line2]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + ls_line2 + SB_ptr]
    call lspsrv_action_all
    test eax, eax
    jnz 9f
    lea rsi, [rip + .Ls_not_sent]
    jmp 7f
1:  mov rdi, rax
    mov rsi, r13
    mov rdx, r14
    call lspsrv_action
    test eax, eax
    jnz 9f
    lea rsi, [rip + .Ls_not_sent]
    jmp 7f
8:  lea rsi, [rip + .Ls_no_server]
7:  mov rdi, [rip + ls_out]
    call sb_push_cstr
9:  xor eax, eax
    EPILOGUE

# the same for debug adapters
c_print_dap:
    push rdi
    call lspsrv_live
    pop rdi
    mov qword ptr [rip + ls_kind], LSK_ADAPTERS
    jmp c_print_kind
c_print_dap_catalog:
    mov qword ptr [rip + ls_kind], LSK_ADAPTERS
    jmp c_print_catalog_kind
c_dap_action:
    mov qword ptr [rip + ls_kind], LSK_ADAPTERS
    jmp c_action_kind

# the same for formatters and linters
c_print_tool:
    mov qword ptr [rip + ls_kind], LSK_TOOLS
    jmp c_print_kind
c_print_tool_catalog:
    mov qword ptr [rip + ls_kind], LSK_TOOLS
    jmp c_print_catalog_kind
c_tool_action:
    mov qword ptr [rip + ls_kind], LSK_TOOLS
    jmp c_action_kind

.section .rodata
.Lk_provides: .asciz "language_servers"
.Lk_provides_dap: .asciz "debug_adapters"
.Lk_provides_tool: .asciz "code_tools"
.Le_provides_tool: .asciz "refused the manifest does not say [provides] code_tools = yes"
.Le_toobig_tool: .asciz "toobig more than 256 formatters and linters"
.Le_syntax_tool: .asciz "syntax the formatters and linters cannot be read"
.Ls_event_tool: .asciz "0 code-tool-action "
.Ls_no_id: .asciz " -\n"
.Ls_registry: .asciz "registry"
.Ls_language: .asciz "language"
.Lc_print_tool: .asciz "print-code-tools"
.Lc_print_tool_catalog: .asciz "print-code-tools-catalog"
.Lc_tool_action: .asciz "code-tool-action"
.Le_provides_dap: .asciz "refused the manifest does not say [provides] debug_adapters = yes"
.Le_toobig_dap: .asciz "toobig more than 256 debug adapters"
.Le_syntax_dap: .asciz "syntax the debug adapters cannot be read"
.Ls_event_dap: .asciz "0 dap-action "
.Lc_print_dap: .asciz "print-dap-adapters"
.Lc_print_dap_catalog: .asciz "print-dap-catalog"
.Lc_dap_action: .asciz "dap-action"
.Le_provides: .asciz "refused the manifest does not say [provides] language_servers = yes"
.Le_toobig: .asciz "toobig more than 256 language servers"
.Le_syntax: .asciz "syntax the language servers cannot be read"
.Le_cat_toobig: .asciz "toobig more than 1024 catalog entries"
.Le_cat_syntax: .asciz "syntax the catalog cannot be read"
.Ls_event: .asciz "0 lsp-action "
.Ls_dash: .asciz "-"
.Ls_tag: .asciz "tag="
.Ls_no_server: .asciz "no such language server\n"
.Ls_not_sent: .asciz "not sent\n"
.Ls_running: .asciz "running"
.Ls_idle: .asciz "idle"
.Ls_starting: .asciz "starting"
.Ls_off: .asciz "off"
.Ls_failed: .asciz "failed"
.Ls_missing: .asciz "missing"
.Ls_found: .asciz "found"
.Ls_installing: .asciz "installing"
.Ls_available: .asciz "available"
.Ls_installed: .asciz "installed"
.Ls_unsupported: .asciz "unsupported"
.Lf_lang: .asciz " lang="
.Lf_name: .asciz " name="
.Lf_version: .asciz " version="
.Lf_latest: .asciz " latest="
.Lf_source: .asciz " source="
.Lf_path: .asciz " path="
.Lf_error: .asciz " error="
.Lf_pid: .asciz " pid="
.Lf_log: .asciz " log="
.Lf_types: .asciz " types="
.Lf_desc: .asciz " desc="
.Lf_langs: .asciz " langs="
.Lf_note: .asciz " note="
.Lc_print: .asciz "print-lsp-servers"
.Lc_print_catalog: .asciz "print-lsp-catalog"
.Lc_action: .asciz "lsp-action"
.p2align 3
.globl lspsrv_state_names
lspsrv_state_names: .quad .Ls_running, .Ls_idle, .Ls_starting, .Ls_off, .Ls_failed, .Ls_missing, .Ls_found
    .quad .Ls_installing, 0
.globl lspsrv_tool_state_names
lspsrv_tool_state_names: .quad .Ls_running, .Ls_idle, .Ls_starting, .Ls_off, .Ls_failed, .Ls_missing, .Ls_found
    .quad .Ls_installing, .Ls_registry, .Ls_language, 0
kind_event: .quad .Ls_event, .Ls_event_dap, .Ls_event_tool
kind_feature: .long FEAT_LSP_SERVERS, FEAT_DAP_ADAPTERS, FEAT_CODE_TOOLS, 0
.globl lspsrv_cat_state_names
lspsrv_cat_state_names: .quad .Ls_available, .Ls_installed, .Ls_unsupported, 0
field_labels: .quad 0, .Lf_lang, .Lf_name, .Lf_version, .Lf_latest, .Lf_source, .Lf_path, .Lf_error
cat_labels: .quad 0, .Lf_desc, .Lf_langs, .Lf_source, .Lf_version, .Lf_note
err_provides: .quad .Le_provides, .Le_provides_dap, .Le_provides_tool
err_toobig: .quad .Le_toobig, .Le_toobig_dap, .Le_toobig_tool
err_syntax: .quad .Le_syntax, .Le_syntax_dap, .Le_syntax_tool
.globl lsp_ctl
lsp_ctl:
    .quad .Lc_print, c_print, .Lc_print_catalog, c_print_catalog, .Lc_action, c_action
    .quad .Lc_print_dap, c_print_dap, .Lc_print_dap_catalog, c_print_dap_catalog, .Lc_dap_action, c_dap_action
    .quad .Lc_print_tool, c_print_tool, .Lc_print_tool_catalog, c_print_tool_catalog, .Lc_tool_action, c_tool_action
    .quad 0, 0
