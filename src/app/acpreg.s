# The ACP agent registry (agentclientprotocol.com/registry) as an "Add an agent" page (a tab): the agents
# cdn.agentclientprotocol.com/registry/v1/latest/registry.json lists, with the registry's nightly check of
# each (.protocol-matrix/latest.json: does it start, how it signs in, what it supports), a search and
# filters, and Add: an npx or uvx agent goes into the config as acp.NAME at once; a binary one is
# downloaded for this system, checked against its sha256 and unpacked into ~/.flint/agents/ID/VERSION first
# (macOS and Linux: a shell job with curl, as the extensions index is fetched).
#
# Both files are kept in $XDG_STATE_HOME/flint (acp-registry.json, acp-matrix.json) and fetched again when
# the page shows and they are over an hour old, or on Refresh; without a network the cached copy serves.
# FLINT_ACP_REGISTRY and FLINT_ACP_MATRIX name other URLs (tests: file:// ones).
#
#   cmd_acp_registry()              the page, in its tab (focused if it is open)
#   acpreg_draw(x, y, w, h)         the page (app.s)
#   acpreg_field() / acpreg_key()   its search while it has the keyboard
#   acpreg_ctl                      acp-registry, acp-registry-search, -filter, -open, -add, -refresh,
#                                   print-acp-registry
#
# A thread whose agent's program is not on this machine (acp_start) asks for it here: the registry's download
# of that agent (its config name, or the program's name, is the registry's id) is fetched as Add fetches it
# and the agent's command becomes the download's; the thread's start waits meanwhile (ALF_DLWAIT, agent_drv.s).
#   acpreg_auto(name, program) -> eax 1 the download (or the registry's fetch before it) is under way, 0 the
#                                   registry has no download of it for this system
#   acpreg_auto_poll(name) -> eax   0 under way, 1 over: start again, 2 it failed (acpreg_auto_err says why)
#   acpreg_auto_label() -> rax, edx "Downloading Devin 4.1 / 9.8 MB" and a count that moves when it changes
.include "flint.inc"

.equ ID_AR, 0x930000            # + 0 back, + 1 refresh, + 2 custom, + 3 search, + 5 repository,
                                #   + 0x10 + g*8 + v a filter chip, + 0x40 + g a group's button (narrow), + 0x1000 + i a row, + 0x2000 + i its button
.equ AR_AGE, 3600               # seconds a fetched registry serves before the page fetches it again
.equ AR_SHOWN, 120

# a row: its strings as (offset, length) pairs into ar_pool, then its numbers
.equ ARF_ID, 0
.equ ARF_NAME, 1
.equ ARF_VER, 2
.equ ARF_DESC, 3
.equ ARF_AUTH, 4
.equ ARF_LIC, 5
.equ ARF_REPO, 6
.equ ARF_WEB, 7
.equ ARF_CMD, 8                 # npx/uvx: the command line; binary: the program and its arguments
.equ ARF_PKG, 9                 # npx/uvx: the package; binary: the archive's URL
.equ ARF_SHA, 10
.equ ARF_ENV, 11                # "K=V K2=V2"
.equ ARF_AUTHM, 12              # the matrix's sign-in: "browser", "terminal", "browser, terminal"
.equ ARF_N, 13
.equ AR_kind, 8 * ARF_N         # ARK_*
.equ AR_caps, AR_kind + 4       # ARC_*
.equ AR_mx, AR_kind + 8         # 1 the matrix checked it, 2 it started
.equ AR_state, AR_kind + 12     # ARS_*
.equ ARR_SIZE, 128

.equ ARK_NONE, 0                # nothing for this system
.equ ARK_NPX, 1
.equ ARK_UVX, 2
.equ ARK_BIN, 3
.equ ARC_LOAD, 1
.equ ARC_LIST, 2
.equ ARC_FORK, 4
.equ ARC_RESUME, 8
.equ ARC_MODEL, 16
.equ ARS_IDLE, 0
.equ ARS_DOWN, 1
.equ ARS_VERIFY, 2
.equ ARS_FAILED, 3
.equ AU_IDLE, 0                 # the download a thread's start asked for (acpreg_auto)
.equ AU_FETCH, 1                # the registry is fetched first
.equ AU_INSTALL, 2
.equ AU_FAILED, 3
.equ AU_AGAIN, 60               # seconds before a start fetches the registry again for an agent it lacked

.macro RSTR row, idx
    mov eax, [\row + 8 * (\idx)]
    mov edx, [\row + 8 * (\idx) + 4]
    add rax, [rip + ar_pool + SB_ptr]
.endm

.bss
.p2align 3
ar_rows: .zero VEC_SIZE
ar_pool: .zero SB_SIZE
ar_tmp: .zero SB_SIZE
ar_path: .zero SB_SIZE          # the registry's cache file
ar_mpath: .zero SB_SIZE         # the matrix's
ar_dpath: .zero SB_SIZE         # an install's folder
ar_mxdate: .quad 0              # the matrix's date: offset and length into ar_pool
ar_loaded: .long 0
ar_busy: .long 0
ar_fetched: .quad 0             # the cache's mtime (seconds), 0 none
ar_error: .zero 256             # why the last fetch failed, "" when it did not
ar_pid: .long 0
ar_out: .zero SB_SIZE
ar_argv: .zero 8 * 12
# the install job (one at a time)
ar_ipid: .long 0
ar_itotal: .quad 0
ar_igot: .quad 0
ar_iout: .zero SB_SIZE
ar_ierr: .zero 256              # why the last install failed (its row says ARS_FAILED)
# the page
ar_search: .zero TF_SIZE
ar_detail: .quad 0              # the row whose details show, + 1; 0 the list
ar_scroll: .long 0
ar_content_h: .long 0
ar_wide: .long 0                # the tab is wide: the list and the details side by side
ar_sel: .quad 0                 # there, the chosen row + 1
ar_lscroll: .long 0             # there, the list's own scroll
ar_list_h: .long 0
ar_cards: .long 0               # the facts go in group's cards
ar_nolabel: .long 0             # the next fact without its label
ar_cx0: .long 0                 # the cards' column
ar_cy0: .long 0
ar_cw0: .long 0
ar_ch: .zero 4 * 4              # what each card's facts took, measured
ar_show: .long 0                # 0 all, 1 added, 2 not added
ar_runs: .long 0                # 0 any, 1 npx, 2 uvx, 3 download
ar_sign: .long 0                # 0 any, 1 browser, 2 terminal
ar_x: .long 0
ar_w: .long 0
ar_y: .long 0
ar_bx: .long 0
ar_rx: .long 0
ar_ry: .long 0
ar_rw: .long 0
ar_rh: .long 0
ar_vlen: .quad 0
ar_letters: .zero 8
ar_dump: .zero SB_SIZE          # what the last frame drew (print-acp-registry)
au_lsb: .zero SB_SIZE           # acpreg_auto_label's words
au_at: .quad 0                  # time_now of the registry's last fetch a start asked for
au_state: .long 0               # AU_*
au_seq: .long 0                 # moves when the label's words do
au_name: .zero 64               # the config's agent the download is for
au_prog: .zero 128              # its program, as the config names it
au_err: .zero 320               # why it failed
ar_sb: .zero SB_SIZE
ar_dout: .quad 0

.data
.p2align 3
ar_irow: .quad -1               # the install job's row, -1 none
ar_iupd: .quad -1               # the agent an update replaces the command of, else -1
ar_fd: .long -1
ar_ifd: .long -1

.text

# ---------------- paths ----------------

# state_path(sb, name cstr) -> rax the NUL-terminated path in sb: $XDG_STATE_HOME/flint/NAME, else
#   $HOME/.local/state/flint/NAME; 0 without either
state_path:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rbx
    call sb_clear
    lea rdi, [rip + .Lenv_state]
    call getenv
    test rax, rax
    jz 1f
    cmp byte ptr [rax], 0
    je 1f
    mov rdi, rbx
    mov rsi, rax
    call sb_push_cstr
    jmp 2f
1:  lea rdi, [rip + .Lenv_home]
    call getenv
    test rax, rax
    jz 8f
    cmp byte ptr [rax], 0
    je 8f
    mov rdi, rbx
    mov rsi, rax
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Llocal_state]
    call sb_push_cstr
2:  mov rdi, rbx
    lea rsi, [rip + .Lslash_flint]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, r12
    call sb_push_cstr
    mov rdi, rbx
    xor esi, esi
    call sb_push_byte
    dec qword ptr [rbx + SB_len]
    mov rax, [rbx + SB_ptr]
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# data_path(sb) -> rax "$HOME/.flint/agents" in sb (flint's own folder in the home directory), NUL after it; 0
#   without a home
data_path:
    PROLOGUE
    mov rbx, rdi
    call sb_clear
    lea rdi, [rip + .Lenv_home]
    call getenv
    test rax, rax
    jz 8f
    cmp byte ptr [rax], 0
    je 8f
    mov rdi, rbx
    mov rsi, rax
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Lslash_agents]
    call sb_push_cstr
    mov rdi, rbx
    xor esi, esi
    call sb_push_byte
    dec qword ptr [rbx + SB_len]
    mov rax, [rbx + SB_ptr]
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# ---------------- the rows ----------------

# row_at(i) -> rax ARR*, or 0 past the last
row_at:
    xor eax, eax
    cmp rdi, [rip + ar_rows + VEC_len]
    jae 1f
    imul rax, rdi, ARR_SIZE
    add rax, [rip + ar_rows + VEC_ptr]
1:  ret

# pstr(ptr, len) -> eax its offset in the pool, edx its length (a copy)
pstr:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    xor eax, eax
    xor edx, edx
    test r13, r13
    jz 9f
    mov rbx, [rip + ar_pool + SB_len]
    lea rdi, [rip + ar_pool]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    mov eax, ebx
    mov edx, r13d
9:  EPILOGUE

# setf(row, idx, ptr, len): the row's string idx is a copy of ptr, len
setf:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov rdi, rdx
    mov rsi, rcx
    call pstr
    mov [rbx + r12*8], eax
    mov [rbx + r12*8 + 4], edx
    EPILOGUE

# setj(row, idx, jv): the row's string idx is the JSON string's text (nothing for another value)
setj:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov rdi, rdx
    call json_str
    mov rdi, rbx
    mov esi, r12d
    mov rcx, rdx
    mov rdx, rax
    call setf
    EPILOGUE

# setsb(row, idx): the row's string idx is ar_tmp's text
setsb:
    mov rdx, [rip + ar_tmp + SB_ptr]
    mov rcx, [rip + ar_tmp + SB_len]
    jmp setf

# push_jstr(jv): its string onto ar_tmp
push_jstr:
    PROLOGUE
    call json_str
    test rdx, rdx
    jz 9f
    lea rdi, [rip + ar_tmp]
    mov rsi, rax
    call sb_push
9:  EPILOGUE

# push_args(arr): " ARG" for each string of the array onto ar_tmp ("..." around one with a blank)
push_args:
    PROLOGUE
    mov rbx, rdi
    xor r12d, r12d
1:  mov rdi, rbx
    call json_len
    cmp r12, rax
    jae 9f
    mov rdi, rbx
    mov rsi, r12
    call json_at
    mov rdi, rax
    call json_str
    mov r13, rax
    mov r14, rdx
    inc r12
    test r14, r14
    jz 1b
    lea rdi, [rip + ar_tmp]
    mov esi, ' '
    call sb_push_byte
    xor ecx, ecx                # a blank inside: quoted
    xor r15d, r15d
2:  cmp rcx, r14
    jae 3f
    cmp byte ptr [r13 + rcx], ' '
    jne 21f
    mov r15d, 1
21: inc rcx
    jmp 2b
3:  test r15d, r15d
    jz 4f
    lea rdi, [rip + ar_tmp]
    mov esi, '"'
    call sb_push_byte
4:  lea rdi, [rip + ar_tmp]
    mov rsi, r13
    mov rdx, r14
    call sb_push
    test r15d, r15d
    jz 1b
    lea rdi, [rip + ar_tmp]
    mov esi, '"'
    call sb_push_byte
    jmp 1b
9:  EPILOGUE

# push_env(obj): "K=V " for each pair of the object onto ar_tmp
push_env:
    PROLOGUE
    mov rbx, rdi
    xor r12d, r12d
1:  mov rdi, rbx
    mov rsi, r12
    call json_pair
    test rax, rax
    jz 9f
    mov r13, rdx
    inc r12
    mov rdi, rax
    call push_jstr
    lea rdi, [rip + ar_tmp]
    mov esi, '='
    call sb_push_byte
    mov rdi, r13
    call push_jstr
    lea rdi, [rip + ar_tmp]
    mov esi, ' '
    call sb_push_byte
    jmp 1b
9:  EPILOGUE

# ar_ensure(): the cached files are read once (a fetch reads them again)
ar_ensure:
    cmp dword ptr [rip + ar_loaded], 0
    jne 1f
    jmp ar_load
1:  ret

# ar_load(): the cached registry into the rows, then the matrix's facts onto them
ar_load:
    PROLOGUE 16
    mov dword ptr [rip + ar_loaded], 1
    mov qword ptr [rip + ar_rows + VEC_len], 0
    mov qword ptr [rip + ar_mxdate], 0
    mov qword ptr [rip + ar_fetched], 0
    mov qword ptr [rip + ar_detail], 0
    lea rdi, [rip + ar_pool]
    call sb_clear
    lea rdi, [rip + ar_pool]
    xor esi, esi
    call sb_push_byte           # offset 0 stands for none
    lea rdi, [rip + ar_path]
    lea rsi, [rip + .Lcache_reg]
    call state_path
    test rax, rax
    jz 9f
    mov rbx, rax
    mov rdi, rax
    call file_mtime
    mov [rip + ar_fetched], rax
    mov rdi, rbx
    call file_read_all
    test rax, rax
    jz 9f
    mov [rsp], rax
    mov rdi, rax
    mov rsi, rdx
    call json_parse
    test rax, rax
    jz 8f
    mov rdi, rax
    lea rsi, [rip + .Lk_agents]
    call json_get
    test rax, rax
    jz 8f
    mov r12, rax
    xor r13d, r13d
1:  mov rdi, r12
    call json_len
    cmp r13, rax
    jae 2f
    mov rdi, r12
    mov rsi, r13
    call json_at
    inc r13
    mov rdi, rax
    call add_row
    jmp 1b
2:  mov rdi, [rsp]
    call mem_free
    call load_matrix
    jmp 9f
8:  mov rdi, [rsp]
    call mem_free
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# add_row(agent jv): a row for the agent (one without an id or a name is left out)
add_row:
    PROLOGUE 16
    mov rbx, rdi
    lea rsi, [rip + .Lk_id]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 9f
    mov rdi, rbx
    lea rsi, [rip + .Lk_name]
    call json_get
    mov rdi, rax
    call json_str
    test rdx, rdx
    jz 9f
    lea rdi, [rip + ar_rows]
    mov esi, ARR_SIZE
    call vec_push
    mov r12, rax
    mov rdi, r12
    xor esi, esi
    mov edx, ARR_SIZE
    call memset
    lea r14, [rip + row_keys]   # the plain strings
1:  mov rsi, [r14]
    test rsi, rsi
    jz 2f
    mov rdi, rbx
    call json_get
    mov rdx, rax
    mov rdi, r12
    mov esi, [r14 + 8]
    call setj
    add r14, 16
    jmp 1b
2:  # the authors, joined
    lea rdi, [rip + ar_tmp]
    call sb_clear
    mov rdi, rbx
    lea rsi, [rip + .Lk_authors]
    call json_get
    mov r13, rax
    xor r14d, r14d
3:  mov rdi, r13
    call json_len
    cmp r14, rax
    jae 4f
    test r14, r14
    jz 31f
    lea rdi, [rip + ar_tmp]
    lea rsi, [rip + .Lcomma]
    call sb_push_cstr
31: mov rdi, r13
    mov rsi, r14
    call json_at
    mov rdi, rax
    call push_jstr
    inc r14
    jmp 3b
4:  mov rdi, r12
    mov esi, ARF_AUTH
    call setsb
    # how it runs: npx, else uvx, else a download for this system
    mov rdi, rbx
    lea rsi, [rip + .Lk_distribution]
    call json_get
    test rax, rax
    jz 9f
    mov r13, rax
    mov rdi, r13
    lea rsi, [rip + .Lk_npx]
    call json_get
    test rax, rax
    jz 5f
    mov r14, rax
    mov dword ptr [r12 + AR_kind], ARK_NPX
    lea rdi, [rip + ar_tmp]
    call sb_clear
    lea rdi, [rip + ar_tmp]
    lea rsi, [rip + .Lnpx_y]
    call sb_push_cstr
    jmp 6f
5:  mov rdi, r13
    lea rsi, [rip + .Lk_uvx]
    call json_get
    test rax, rax
    jz 7f
    mov r14, rax
    mov dword ptr [r12 + AR_kind], ARK_UVX
    lea rdi, [rip + ar_tmp]
    call sb_clear
    lea rdi, [rip + ar_tmp]
    lea rsi, [rip + .Luvx]
    call sb_push_cstr
6:  mov rdi, r14                # the package, then its arguments
    lea rsi, [rip + .Lk_package]
    call json_get
    mov [rsp], rax
    mov rdi, rax
    call push_jstr
    mov rdi, r14
    lea rsi, [rip + .Lk_args]
    call json_get
    mov rdi, rax
    call push_args
    mov rdi, r12
    mov esi, ARF_CMD
    call setsb
    mov rdi, r12
    mov esi, ARF_PKG
    mov rdx, [rsp]
    call setj
    jmp 75f
7:  mov rdi, r13
    lea rsi, [rip + .Lk_binary]
    call json_get
    test rax, rax
    jz 9f
    mov rdi, rax
    lea rsi, [rip + .Lplatform]
    call json_get
    test rax, rax
    jz 9f
    mov r14, rax
    mov dword ptr [r12 + AR_kind], ARK_BIN
    mov rdi, r14
    lea rsi, [rip + .Lk_archive]
    call json_get
    mov rdx, rax
    mov rdi, r12
    mov esi, ARF_PKG
    call setj
    mov rdi, r14
    lea rsi, [rip + .Lk_sha256]
    call json_get
    mov rdx, rax
    mov rdi, r12
    mov esi, ARF_SHA
    call setj
    lea rdi, [rip + ar_tmp]
    call sb_clear
    mov rdi, r14
    lea rsi, [rip + .Lk_cmd]
    call json_get
    mov rdi, rax
    call push_jstr
    mov rdi, r14
    lea rsi, [rip + .Lk_args]
    call json_get
    mov rdi, rax
    call push_args
    mov rdi, r12
    mov esi, ARF_CMD
    call setsb
75: lea rdi, [rip + ar_tmp]     # its environment
    call sb_clear
    mov rdi, r14
    lea rsi, [rip + .Lk_env]
    call json_get
    mov rdi, rax
    call push_env
    mov rax, [rip + ar_tmp + SB_len]
    test rax, rax
    jz 9f
    dec qword ptr [rip + ar_tmp + SB_len]   # the last blank
    mov rdi, r12
    mov esi, ARF_ENV
    call setsb
9:  EPILOGUE

# find_row(ptr, len) -> rax the row of that id, or 0
find_row:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    xor ebx, ebx
1:  mov rdi, rbx
    call row_at
    test rax, rax
    jz 9f
    mov r14, rax
    inc rbx
    RSTR r14, ARF_ID
    cmp rdx, r13
    jne 1b
    mov rdi, rax
    mov rsi, r12
    mov rdx, r13
    call memeq
    test eax, eax
    jz 1b
    mov rax, r14
9:  EPILOGUE

# load_matrix(): the nightly check's facts onto the rows of the same id
load_matrix:
    PROLOGUE 16
    lea rdi, [rip + ar_mpath]
    lea rsi, [rip + .Lcache_mx]
    call state_path
    test rax, rax
    jz 9f
    mov rdi, rax
    call file_read_all
    test rax, rax
    jz 9f
    mov [rsp], rax
    mov rdi, rax
    mov rsi, rdx
    call json_parse
    test rax, rax
    jz 8f
    mov rbx, rax
    mov rdi, rbx
    lea rsi, [rip + .Lk_date]
    call json_get
    mov rdi, rax
    call json_str
    mov rdi, rax
    mov rsi, rdx
    call pstr
    mov [rip + ar_mxdate], eax
    mov [rip + ar_mxdate + 4], edx
    mov rdi, rbx
    lea rsi, [rip + .Lk_agents]
    call json_get
    mov r12, rax
    xor r13d, r13d
1:  mov rdi, r12
    call json_len
    cmp r13, rax
    jae 8f
    mov rdi, r12
    mov rsi, r13
    call json_at
    inc r13
    mov r14, rax
    mov rdi, rax
    lea rsi, [rip + .Lk_id]
    call json_get
    mov rdi, rax
    call json_str
    mov rdi, rax
    mov rsi, rdx
    call find_row
    test rax, rax
    jz 1b
    mov r15, rax
    mov dword ptr [r15 + AR_mx], 1
    mov rdi, r14
    lea rsi, [rip + .Lk_initialize]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lk_status]
    call json_get
    mov rdi, rax
    lea rsi, [rip + .Lsuccess]
    call json_is
    test eax, eax
    jz 2f
    mov dword ptr [r15 + AR_mx], 2
2:  mov rdi, r14                # the capabilities
    lea rsi, [rip + .Lk_capabilities]
    call json_get
    mov rbx, rax
    lea rcx, [rip + cap_keys]
    mov [rsp + 8], rcx
3:  mov rcx, [rsp + 8]
    mov rsi, [rcx]
    test rsi, rsi
    jz 4f
    mov rdi, rbx
    call json_get
    mov rdi, rax
    call json_bool
    mov rcx, [rsp + 8]
    add qword ptr [rsp + 8], 16
    test eax, eax
    jz 3b
    mov eax, [rcx + 8]
    or [r15 + AR_caps], eax
    jmp 3b
4:  lea rdi, [rip + ar_tmp]     # how it signs in: the registry's "agent" auth is in the browser
    call sb_clear
    mov rdi, r14
    lea rsi, [rip + .Lk_auth]
    call json_get
    mov rbx, rax
    xor r14d, r14d
5:  mov rdi, rbx
    call json_len
    cmp r14, rax
    jae 7f
    mov rdi, rbx
    mov rsi, r14
    call json_at
    inc r14
    mov [rsp + 8], rax
    cmp qword ptr [rip + ar_tmp + SB_len], 0
    je 51f
    lea rdi, [rip + ar_tmp]
    lea rsi, [rip + .Lcomma]
    call sb_push_cstr
51: mov rdi, [rsp + 8]
    lea rsi, [rip + .Lagent]
    call json_is
    test eax, eax
    jz 52f
    lea rdi, [rip + ar_tmp]
    lea rsi, [rip + .Lbrowser]
    call sb_push_cstr
    jmp 5b
52: mov rdi, [rsp + 8]
    call push_jstr
    jmp 5b
7:  mov rdi, r15
    mov esi, ARF_AUTHM
    call setsb
    jmp 1b
8:  mov rdi, [rsp]
    call mem_free
9:  EPILOGUE

# ---------------- added? ----------------

# base_len(ptr, len) -> rax the package's length without a trailing "@version" (an "@scope/" stays)
base_len:
    mov rax, rsi
1:  test rax, rax
    jz 2f
    cmp byte ptr [rdi + rax - 1], '@'
    je 3f
    cmp byte ptr [rdi + rax - 1], '/'
    je 2f
    dec rax
    jmp 1b
3:  dec rax
    jz 2f                       # "@scope" alone: the whole
    ret
2:  mov rax, rsi
    ret

# contains(cstr, ptr, len) -> eax 1 when the text holds those bytes
contains:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    xor eax, eax
    test r13, r13
    jz 9f
    mov rdi, rbx
    call strlen
    mov r14, rax
    xor r15d, r15d
1:  lea rax, [r15 + r13]
    cmp rax, r14
    ja 8f
    lea rdi, [rbx + r15]
    mov rsi, r12
    mov rdx, r13
    call memeq
    test eax, eax
    jnz 7f
    inc r15
    jmp 1b
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
9:  EPILOGUE

# cstr_eq_n(cstr, ptr, len) -> eax 1 when equal
cstr_eq_n:
    mov rax, rdi
    mov rdi, rsi
    mov rsi, rdx
    mov rdx, rax
    jmp str_eq_cstr

# cfg_name(ptr, len): the config name for a registry id onto ar_tmp (cleared): lower case, "-acp" left off
cfg_name:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    lea rdi, [rip + ar_tmp]
    call sb_clear
    cmp r13, 4
    jbe 1f
    cmp dword ptr [r12 + r13 - 4], 0x7063612d   # "-acp"
    jne 1f
    sub r13, 4
1:  xor ebx, ebx
2:  cmp rbx, r13
    jae 9f
    movzx esi, byte ptr [r12 + rbx]
    cmp esi, 'A'
    jb 3f
    cmp esi, 'Z'
    ja 3f
    or esi, 0x20
3:  lea rdi, [rip + ar_tmp]
    call sb_push_byte
    inc rbx
    jmp 2b
9:  EPILOGUE

# agent_of(row) -> rax the index of the config's agent this registry agent is (its name, the npx/uvx package
#   in its command, or flint's install folder of it), -1 none
agent_of:
    PROLOGUE 16
    mov rbx, rdi
    xor r12d, r12d
1:  mov rdi, r12
    call acp_agent_at
    test rax, rax
    jz 8f
    mov r13, rax
    RSTR rbx, ARF_ID            # the name the page gives it
    mov rdi, rax
    mov rsi, rdx
    call cfg_name
    mov rdi, [r13 + ACA_name]
    mov rsi, [rip + ar_tmp + SB_ptr]
    mov rdx, [rip + ar_tmp + SB_len]
    call cstr_eq_n
    test eax, eax
    jnz 7f
    cmp dword ptr [rbx + AR_kind], ARK_BIN
    je 3f
    cmp dword ptr [rbx + ARF_PKG * 8 + 4], 0
    je 4f
    RSTR rbx, ARF_PKG
    mov [rsp], rax
    mov rdi, rax
    mov rsi, rdx
    call base_len
    mov rdx, rax
    mov rsi, [rsp]
    mov rdi, [r13 + ACA_cmd]
    call contains
    test eax, eax
    jnz 7f
    jmp 4f
3:  lea rdi, [rip + ar_tmp]     # "/agents/ID/" in its command
    call sb_clear
    lea rdi, [rip + ar_tmp]
    lea rsi, [rip + .Lslash_agents]
    call sb_push_cstr
    lea rdi, [rip + ar_tmp]
    mov esi, '/'
    call sb_push_byte
    RSTR rbx, ARF_ID
    lea rdi, [rip + ar_tmp]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_tmp]
    mov esi, '/'
    call sb_push_byte
    mov rdi, [r13 + ACA_cmd]
    mov rsi, [rip + ar_tmp + SB_ptr]
    mov rdx, [rip + ar_tmp + SB_len]
    call contains
    test eax, eax
    jnz 7f
4:  inc r12
    jmp 1b
7:  mov rax, r12
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# update_of(row) -> eax 1 when the config runs another version of its download (flint's folder for it)
update_of:
    PROLOGUE
    mov rbx, rdi
    xor eax, eax
    cmp dword ptr [rbx + AR_kind], ARK_BIN
    jne 9f
    mov rdi, rbx
    call agent_of
    cmp rax, -1
    je 8f
    mov rdi, rax
    call acp_agent_at
    mov r12, [rax + ACA_cmd]
    lea rdi, [rip + ar_tmp]     # flint's folder for it in the command at all?
    call sb_clear
    lea rdi, [rip + ar_tmp]
    lea rsi, [rip + .Lslash_agents]
    call sb_push_cstr
    lea rdi, [rip + ar_tmp]
    mov esi, '/'
    call sb_push_byte
    RSTR rbx, ARF_ID
    lea rdi, [rip + ar_tmp]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_tmp]
    mov esi, '/'
    call sb_push_byte
    mov rdi, r12
    mov rsi, [rip + ar_tmp + SB_ptr]
    mov rdx, [rip + ar_tmp + SB_len]
    call contains
    test eax, eax
    jz 8f                       # one the user set up: not ours to update
    RSTR rbx, ARF_VER           # "/agents/ID/VERSION/": up to date
    lea rdi, [rip + ar_tmp]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_tmp]
    mov esi, '/'
    call sb_push_byte
    mov rdi, r12
    mov rsi, [rip + ar_tmp + SB_ptr]
    mov rdx, [rip + ar_tmp + SB_len]
    call contains
    xor eax, 1
    EPILOGUE
8:  xor eax, eax
9:  EPILOGUE

# ---------------- fetching ----------------

# FN acpreg_refresh(): fetch the registry and the matrix now
FN acpreg_refresh
    PROLOGUE
    cmp dword ptr [rip + ar_busy], 0
    jne 9f
    call spawn_fetch
    test eax, eax
    jnz 9f
    lea rdi, [rip + .Le_start]
    call fetch_failed
9:  EPILOGUE

# browse_fetch(): the page is shown: the registry is fetched when the cached copy is missing or older than
#   an hour (and no fetch failed this session: Refresh tries again)
browse_fetch:
    PROLOGUE
    call ar_ensure
    cmp dword ptr [rip + ar_busy], 0
    jne 9f
    cmp byte ptr [rip + ar_error], 0
    jne 9f
    mov rbx, [rip + ar_fetched]
    test rbx, rbx
    jz 1f
    call time_now
    sub rax, rbx
    cmp rax, AR_AGE
    jb 9f
1:  call acpreg_refresh
9:  EPILOGUE

# url_of(env cstr, default cstr) -> rax the environment's value when set, else the default
url_of:
    PROLOGUE
    mov rbx, rsi
    call getenv
    test rax, rax
    jz 1f
    cmp byte ptr [rax], 0
    jne 9f
1:  mov rax, rbx
9:  EPILOGUE

# spawn_fetch() -> eax 1 when the job runs
spawn_fetch:
    PROLOGUE 16
    lea rdi, [rip + ar_path]
    lea rsi, [rip + .Lcache_reg]
    call state_path
    test rax, rax
    jz 8f
    mov rdi, rax
    call mkdir_parent
    lea rdi, [rip + ar_mpath]
    lea rsi, [rip + .Lcache_mx]
    call state_path
    test rax, rax
    jz 8f
    lea rdi, [rip + .Lenv_reg]
    lea rsi, [rip + .Lurl_reg]
    call url_of
    mov [rsp], rax
    lea rdi, [rip + .Lenv_mx]
    lea rsi, [rip + .Lurl_mx]
    call url_of
    mov [rsp + 8], rax
.ifdef WINDOWS
    # Windows ships curl.exe: the registry alone, straight into the cache
    lea rdi, [rip + .Lcurl_exe]
    call proc_which
    test rax, rax
    jz 8f
    lea rcx, [rip + ar_argv]
    mov [rcx], rax
    lea rax, [rip + .Lw_fssl]
    mov [rcx + 8], rax
    lea rax, [rip + .Lw_o]
    mov [rcx + 16], rax
    mov rax, [rip + ar_path + SB_ptr]
    mov [rcx + 24], rax
    mov rax, [rsp]
    mov [rcx + 32], rax
    mov qword ptr [rcx + 40], 0
.else
    lea rcx, [rip + ar_argv]
    lea rax, [rip + .Lsh]
    mov [rcx], rax
    lea rax, [rip + .Ldash_c]
    mov [rcx + 8], rax
    lea rax, [rip + fetch_script]
    mov [rcx + 16], rax
    lea rax, [rip + .Lsh_name]
    mov [rcx + 24], rax
    mov rax, [rsp]
    mov [rcx + 32], rax
    mov rax, [rsp + 8]
    mov [rcx + 40], rax
    mov rax, [rip + ar_path + SB_ptr]
    mov [rcx + 48], rax
    mov rax, [rip + ar_mpath + SB_ptr]
    mov [rcx + 56], rax
    mov qword ptr [rcx + 64], 0
.endif
    lea rdi, [rip + ar_argv]
    mov rsi, [rip + g_envp]
    xor edx, edx
    call run_piped
    test rax, rax
    jle 8f
    mov [rip + ar_pid], eax
    mov [rip + ar_fd], edx
    lea rdi, [rip + ar_out]
    call sb_clear
    mov edi, [rip + ar_fd]
    mov esi, POLLIN
    lea rdx, [rip + on_fetch]
    xor ecx, ecx
    call watch_add
    mov dword ptr [rip + ar_busy], 1
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# drain(fd, sb) -> eax 1 at the end of the output (closed), 0 while it runs
drain:
    PROLOGUE
    mov ebx, edi
    mov r12, rsi
1:  mov rdi, r12
    mov esi, 4096
    call sb_reserve
    mov rsi, rax
    mov edi, ebx
    mov edx, 4096
    SYS SYS_read
    cmp rax, -EINTR
    je 1b
    cmp rax, -EAGAIN
    je 8f
    test rax, rax
    jle 7f
    cmp qword ptr [r12 + SB_len], 65536
    jae 1b
    add [r12 + SB_len], rax
    jmp 1b
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

on_fetch:
    PROLOGUE
    mov edi, [rip + ar_fd]
    lea rsi, [rip + ar_out]
    call drain
    test eax, eax
    jz 9f
    mov edi, [rip + ar_fd]
    call watch_remove
    mov edi, [rip + ar_fd]
    SYS SYS_close
    mov dword ptr [rip + ar_fd], -1
    mov edi, [rip + ar_pid]
    xor esi, esi
    call proc_wait
    mov ebx, eax
    mov dword ptr [rip + ar_busy], 0
    lea rdi, [rip + ar_out]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + ar_out + SB_ptr]
    call last_line_ar
    mov r12, rax
    test ebx, ebx
    jnz 3f
.ifndef WINDOWS
    cmp byte ptr [r12], 'o'
    jne 3f
    cmp byte ptr [r12 + 1], 'k'
    jne 3f
.endif
    mov byte ptr [rip + ar_error], 0
    call ar_load
.ifndef WINDOWS
    call au_fetched             # a thread's start that waited for the registry
.endif
    jmp 9f
3:  mov rdi, r12
    cmp byte ptr [r12], 0
    jne 4f
    lea rdi, [rip + .Le_fetch]
4:  call fetch_failed
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# copy_why(dst, why): at most 250 bytes of its first line
copy_why:
    xor ecx, ecx
1:  mov al, [rsi + rcx]
    test al, al
    jz 2f
    cmp al, 10
    je 2f
    cmp al, 13
    je 2f
    cmp ecx, 250
    jae 2f
    mov [rdi + rcx], al
    inc ecx
    jmp 1b
2:  mov byte ptr [rdi + rcx], 0
    ret

# fetch_failed(why): kept for the page; the cached copy goes on serving
fetch_failed:
    PROLOGUE
    mov rsi, rdi
    lea rdi, [rip + ar_error]
    call copy_why
    mov dword ptr [rip + ar_busy], 0
    call ar_ensure
.ifndef WINDOWS
    call au_fetched             # a thread's start that waited for the registry
.endif
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# last_line_ar(cstr) -> rax the start of its last non-empty line
last_line_ar:
    mov rax, rdi
    mov rcx, rdi
1:  mov r8b, [rcx]
    test r8b, r8b
    jz 3f
    cmp r8b, 10
    jne 2f
    cmp byte ptr [rcx + 1], 0
    je 3f
    cmp byte ptr [rcx + 1], 10
    je 2f
    lea rax, [rcx + 1]
2:  inc rcx
    jmp 1b
3:  ret

# ---------------- adding ----------------

# add_agent(name ptr, len, command cstr) -> eax 1: [agents] acp.NAME = COMMAND (a name taken gets "-2", "-3"…),
#   saved, and new threads are of it
add_agent:
    PROLOGUE 16
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov qword ptr [rsp], 1      # the suffix tried
1:  lea rdi, [rip + ar_sb]
    call sb_clear
    lea rdi, [rip + ar_sb]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    cmp qword ptr [rsp], 1
    je 2f
    lea rdi, [rip + ar_sb]
    mov esi, '-'
    call sb_push_byte
    lea rdi, [rip + ar_sb]
    mov rsi, [rsp]
    call sb_push_u64
2:  lea rdi, [rip + ar_sb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + ar_sb + SB_ptr]
    call acp_agent_named
    test rax, rax
    jz 3f
    inc qword ptr [rsp]
    cmp qword ptr [rsp], 20
    jb 1b
    xor eax, eax
    EPILOGUE
3:  lea rdi, [rip + acp_agents]
    mov esi, ACA_SIZE
    call vec_push
    mov rbx, rax
    mov rdi, [rip + ar_sb + SB_ptr]
    call strlen
    mov rsi, rax
    mov rdi, [rip + ar_sb + SB_ptr]
    call mem_dup
    mov [rbx + ACA_name], rax
    mov rdi, r14
    call strlen
    mov rsi, rax
    mov rdi, r14
    call mem_dup
    mov [rbx + ACA_cmd], rax
    mov rax, [rip + acp_agents + VEC_len]
    dec rax
    mov [rip + acp_pick], rax
    call config_save
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE

# push_env_prefix(row): "env K=V K2=V2 " onto ar_sb when the registry gives it an environment (macOS and
#   Linux: flint runs an agent's command line as words, so env sets them)
push_env_prefix:
    PROLOGUE
    mov rbx, rdi
.ifndef WINDOWS
    cmp dword ptr [rbx + ARF_ENV * 8 + 4], 0
    je 9f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lenv_word]
    call sb_push_cstr
    RSTR rbx, ARF_ENV
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_sb]
    mov esi, ' '
    call sb_push_byte
.endif
9:  EPILOGUE

# FN acpreg_add(i) -> eax 1 when it was added or its download started: the row's Add (or Update, or Retry)
FN acpreg_add
    PROLOGUE 16
    mov rbx, rdi
    call ar_ensure
    mov rdi, rbx
    call row_at
    test rax, rax
    jz 8f
    mov r12, rax
    mov eax, [r12 + AR_kind]
    cmp eax, ARK_NONE
    je 8f
    cmp eax, ARK_BIN
    je 5f
    mov rdi, r12                # npx, uvx: the command line goes into the config
    call agent_of
    cmp rax, -1
    jne 7f
    lea rdi, [rip + ar_sb]
    call sb_clear
    mov rdi, r12
    call push_env_prefix
    RSTR r12, ARF_CMD
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push
    mov rdi, [rip + ar_sb + SB_ptr]
    mov rsi, [rip + ar_sb + SB_len]
    call mem_dup
    mov [rsp], rax
    RSTR r12, ARF_ID
    mov rdi, rax
    mov rsi, rdx
    call cfg_name
    mov rdi, [rip + ar_tmp + SB_ptr]
    mov rsi, [rip + ar_tmp + SB_len]
    call mem_dup                # ar_sb and ar_tmp are add_agent's to use
    mov [rsp + 8], rax
    mov rdi, rax
    call strlen
    mov rsi, rax
    mov rdi, [rsp + 8]
    mov rdx, [rsp]
    call add_agent
    mov ebx, eax
    mov rdi, [rsp]
    call mem_free
    mov rdi, [rsp + 8]
    call mem_free
    mov eax, ebx
    EPILOGUE
5:
.ifdef WINDOWS
    jmp 8f                      # downloads: macOS and Linux for now
.else
    cmp qword ptr [rip + ar_irow], -1
    jne 8f                      # one download at a time
    mov rdi, r12
    call agent_of
    mov [rip + ar_iupd], rax
    cmp rax, -1
    je 51f
    mov rdi, r12
    call update_of
    test eax, eax
    jz 7f                       # this version is the one it runs
51: mov rdi, rbx
    call spawn_install
    EPILOGUE
.endif
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

.ifndef WINDOWS
# spawn_install(i) -> eax 1 when the download of row i runs: into ~/.flint/agents/ID/VERSION
spawn_install:
    PROLOGUE 16
    mov rbx, rdi
    call row_at
    mov r12, rax
    lea rdi, [rip + ar_dpath]
    call data_path
    test rax, rax
    jz 8f
    lea rdi, [rip + ar_dpath]
    mov esi, '/'
    call sb_push_byte
    RSTR r12, ARF_ID
    lea rdi, [rip + ar_dpath]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_dpath]
    mov esi, '/'
    call sb_push_byte
    RSTR r12, ARF_VER
    lea rdi, [rip + ar_dpath]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_dpath]
    xor esi, esi
    call sb_push_byte
    dec qword ptr [rip + ar_dpath + SB_len]
    lea rdi, [rip + ar_tmp]     # the archive's URL and sha256 as cstrs (in ar_tmp, NUL apart)
    call sb_clear
    RSTR r12, ARF_PKG
    lea rdi, [rip + ar_tmp]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_tmp]
    xor esi, esi
    call sb_push_byte
    mov rax, [rip + ar_tmp + SB_len]
    mov [rsp], rax
    RSTR r12, ARF_SHA
    lea rdi, [rip + ar_tmp]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_tmp]
    xor esi, esi
    call sb_push_byte
    lea rcx, [rip + ar_argv]
    lea rax, [rip + .Lsh]
    mov [rcx], rax
    lea rax, [rip + .Ldash_c]
    mov [rcx + 8], rax
    lea rax, [rip + install_script]
    mov [rcx + 16], rax
    lea rax, [rip + .Lsh_name_i]
    mov [rcx + 24], rax
    mov rax, [rip + ar_tmp + SB_ptr]
    mov [rcx + 32], rax
    add rax, [rsp]
    mov [rcx + 40], rax
    mov rax, [rip + ar_dpath + SB_ptr]
    mov [rcx + 48], rax
    mov qword ptr [rcx + 56], 0
    lea rdi, [rip + ar_argv]
    mov rsi, [rip + g_envp]
    xor edx, edx
    call run_piped
    test rax, rax
    jle 8f
    mov [rip + ar_ipid], eax
    mov [rip + ar_ifd], edx
    mov [rip + ar_irow], rbx
    mov qword ptr [rip + ar_itotal], 0
    mov qword ptr [rip + ar_igot], 0
    mov dword ptr [r12 + AR_state], ARS_DOWN
    lea rdi, [rip + ar_iout]
    call sb_clear
    mov edi, [rip + ar_ifd]
    mov esi, POLLIN
    lea rdx, [rip + on_install]
    xor ecx, ecx
    call watch_add
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  mov rdi, r12
    lea rsi, [rip + .Le_istart]
    call install_failed
    xor eax, eax
    EPILOGUE

# parse_num(ptr) -> rax the decimal at ptr
parse_num:
    xor eax, eax
1:  movzx ecx, byte ptr [rdi]
    sub ecx, '0'
    cmp ecx, 9
    ja 2f
    imul rax, rax, 10
    add rax, rcx
    inc rdi
    jmp 1b
2:  ret

# on_install(): the job's lines: "total N", "got N" while it downloads, "verify", then "ok" or why
on_install:
    PROLOGUE
    mov edi, [rip + ar_ifd]
    lea rsi, [rip + ar_iout]
    call drain
    mov r13d, eax
    mov rdi, [rip + ar_irow]
    call row_at
    test rax, rax
    jz 5f
    mov r12, rax
    lea rdi, [rip + ar_iout]    # the newest facts among the lines so far
    xor esi, esi
    call sb_push_byte
    dec qword ptr [rip + ar_iout + SB_len]
    mov rbx, [rip + ar_iout + SB_ptr]
1:  cmp byte ptr [rbx], 0
    je 5f
    cmp dword ptr [rbx], 0x61746f74     # "tota"
    jne 2f
    lea rdi, [rbx + 6]
    call parse_num
    mov [rip + ar_itotal], rax
    jmp 4f
2:  cmp dword ptr [rbx], 0x20746f67     # "got "
    jne 3f
    lea rdi, [rbx + 4]
    call parse_num
    mov [rip + ar_igot], rax
    jmp 4f
3:  cmp dword ptr [rbx], 0x69726576     # "veri"
    jne 4f
    mov dword ptr [r12 + AR_state], ARS_VERIFY
4:  cmp byte ptr [rbx], 0           # the next line
    je 5f
    cmp byte ptr [rbx], 10
    je 41f
    inc rbx
    jmp 4b
41: inc rbx
    jmp 1b
5:  test r13d, r13d
    jz 9f
    mov edi, [rip + ar_ifd]         # the end: "ok", or why
    call watch_remove
    mov edi, [rip + ar_ifd]
    SYS SYS_close
    mov dword ptr [rip + ar_ifd], -1
    mov edi, [rip + ar_ipid]
    xor esi, esi
    call proc_wait
    mov r14d, eax
    lea rdi, [rip + ar_iout]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + ar_iout + SB_ptr]
    call last_line_ar
    mov rbx, rax
    mov rdi, [rip + ar_irow]
    mov qword ptr [rip + ar_irow], -1
    call row_at
    test rax, rax
    jz 9f
    mov r12, rax
    test r14d, r14d
    jnz 6f
    cmp word ptr [rbx], 0x6b6f      # "ok"
    jne 6f
    mov dword ptr [r12 + AR_state], ARS_IDLE
    mov rdi, r12
    call installed
    jmp 9f
6:  mov rsi, rbx
    cmp byte ptr [rbx], 0
    jne 7f
    lea rsi, [rip + .Le_install]
7:  mov rdi, r12
    call install_failed
9:  inc dword ptr [rip + au_seq]     # a waiting thread's words move with it
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# install_failed(row, why): Retry and the reason on its row (and for the thread whose start asked for it)
install_failed:
    PROLOGUE
    mov rbx, rdi
    mov dword ptr [rdi + AR_state], ARS_FAILED
    lea rdi, [rip + ar_ierr]
    call copy_why
    cmp dword ptr [rip + au_state], AU_INSTALL
    jne 1f
    lea rdi, [rip + au_err]
    lea rsi, [rip + ar_ierr]
    call copy_why
    mov dword ptr [rip + au_state], AU_FAILED
    inc dword ptr [rip + au_seq]
1:  mov qword ptr [rip + ar_iupd], -1
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# installed(row): unpacked into ar_dpath: its command is "FOLDER/CMD ARGS" (the program quoted when the
#   folder has a blank), a new agent, or the agent an update replaces the command of
installed:
    PROLOGUE 16
    mov rbx, rdi
    lea rdi, [rip + ar_sb]
    call sb_clear
    mov rdi, rbx
    call push_env_prefix
    mov r12, [rip + ar_dpath + SB_len]
    xor r13d, r13d              # a blank in the folder: the program quoted
    xor ecx, ecx
1:  cmp rcx, r12
    jae 2f
    mov rax, [rip + ar_dpath + SB_ptr]
    cmp byte ptr [rax + rcx], ' '
    jne 11f
    mov r13d, 1
11: inc rcx
    jmp 1b
2:  test r13d, r13d
    jz 3f
    lea rdi, [rip + ar_sb]
    mov esi, '"'
    call sb_push_byte
3:  lea rdi, [rip + ar_sb]
    mov rsi, [rip + ar_dpath + SB_ptr]
    mov rdx, r12
    call sb_push
    lea rdi, [rip + ar_sb]
    mov esi, '/'
    call sb_push_byte
    RSTR rbx, ARF_CMD           # the program ("./x" is the folder's x), then its arguments
    mov r14, rax
    mov r15, rdx
    cmp r15, 2
    jb 4f
    cmp word ptr [r14], 0x2f2e  # "./"
    jne 4f
    add r14, 2
    sub r15, 2
4:  xor ecx, ecx                # the program ends at the first blank
5:  cmp rcx, r15
    jae 6f
    cmp byte ptr [r14 + rcx], ' '
    je 6f
    inc rcx
    jmp 5b
6:  mov [rsp], rcx
    lea rdi, [rip + ar_sb]
    mov rsi, r14
    mov rdx, rcx
    call sb_push
    test r13d, r13d
    jz 7f
    lea rdi, [rip + ar_sb]
    mov esi, '"'
    call sb_push_byte
7:  mov rcx, [rsp]
    lea rdi, [rip + ar_sb]
    lea rsi, [r14 + rcx]
    mov rdx, r15
    sub rdx, rcx
    call sb_push
    mov rdi, [rip + ar_sb + SB_ptr]
    mov rsi, [rip + ar_sb + SB_len]
    call mem_dup
    mov r12, rax
    mov rdi, [rip + ar_iupd]
    cmp rdi, -1
    je 8f
    call acp_agent_at           # an update: the agent's command is the new one
    test rax, rax
    jz 8f
    mov r13, rax
    mov rdi, [r13 + ACA_cmd]
    call mem_free
    mov [r13 + ACA_cmd], r12
    call config_save
    jmp 9f
8:  RSTR rbx, ARF_ID
    mov rdi, rax
    mov rsi, rdx
    call cfg_name
    mov rdi, [rip + ar_tmp + SB_ptr]
    mov rsi, [rip + ar_tmp + SB_len]
    call mem_dup
    mov r13, rax
    mov rdi, rax
    call strlen
    mov rsi, rax
    mov rdi, r13
    mov rdx, r12
    call add_agent
    mov rdi, r12
    call mem_free
    mov rdi, r13
    call mem_free
9:  mov qword ptr [rip + ar_iupd], -1
    cmp dword ptr [rip + au_state], AU_INSTALL      # the thread that waited for it starts again
    jne 91f
    mov dword ptr [rip + au_state], AU_IDLE
    inc dword ptr [rip + au_seq]
91: mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# ---------------- a thread's start asks for its agent ----------------

# au_match(name cstr, program cstr) -> rax the row of the registry's download that agent is (its config name
#   is NAME, or its id the program's name), -1 none
au_match:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    mov rcx, rsi                # the program's name: after its last "/"
1:  movzx edx, byte ptr [rcx]
    test edx, edx
    jz 2f
    inc rcx
    cmp edx, '/'
    jne 1b
    mov r13, rcx
    jmp 1b
2:  xor ebx, ebx
3:  mov rdi, rbx
    call row_at
    test rax, rax
    jz 8f
    mov r14, rax
    cmp dword ptr [r14 + AR_kind], ARK_BIN
    jne 6f
    cmp dword ptr [r14 + ARF_PKG * 8 + 4], 0
    je 6f
    RSTR r14, ARF_ID
    mov rdi, rax
    mov rsi, rdx
    call cfg_name
    mov rdi, r12
    mov rsi, [rip + ar_tmp + SB_ptr]
    mov rdx, [rip + ar_tmp + SB_len]
    call cstr_eq_n
    test eax, eax
    jnz 7f
    RSTR r14, ARF_ID
    mov rsi, rax
    mov rdi, r13
    call cstr_eq_n
    test eax, eax
    jnz 7f
6:  inc rbx
    jmp 3b
7:  mov rax, rbx
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# au_copy(dst, src cstr, max): at most max - 1 bytes and a NUL
au_copy:
    xor ecx, ecx
    dec edx
1:  cmp ecx, edx
    jae 2f
    mov al, [rsi + rcx]
    test al, al
    jz 2f
    mov [rdi + rcx], al
    inc ecx
    jmp 1b
2:  mov byte ptr [rdi + rcx], 0
    ret

# au_install(i) -> eax 1: row i's download runs for the config's agent au_name, whose command it becomes (a
#   download that cannot start has failed: AU_FAILED, as one that ends badly)
au_install:
    PROLOGUE
    mov rbx, rdi
    xor r12d, r12d              # the agent's place in the config
1:  mov rdi, r12
    call acp_agent_at
    test rax, rax
    jz 8f
    mov rdi, [rax + ACA_name]
    lea rsi, [rip + au_name]
    call strcmp_eq
    test eax, eax
    jnz 2f
    inc r12
    jmp 1b
2:  mov [rip + ar_iupd], r12
    mov dword ptr [rip + au_state], AU_INSTALL
    inc dword ptr [rip + au_seq]
    mov rdi, rbx
    call spawn_install
    mov eax, 1
    EPILOGUE
8:  mov dword ptr [rip + au_state], AU_IDLE
    inc dword ptr [rip + au_seq]
    xor eax, eax
    EPILOGUE

# au_fetched(): the registry's fetch a start waited for is over: the download, or why not
au_fetched:
    cmp dword ptr [rip + au_state], AU_FETCH
    je 1f
    ret
1:  PROLOGUE
    cmp byte ptr [rip + ar_error], 0
    je 2f
    lea rdi, [rip + ar_sb]      # no registry: nothing says where the agent is had
    call sb_clear
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Le_auto_reg]
    call sb_push_cstr
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + ar_error]
    call sb_push_cstr
    lea rdi, [rip + ar_sb]
    mov esi, ')'
    call sb_push_byte
    lea rdi, [rip + ar_sb]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + au_err]
    mov rsi, [rip + ar_sb + SB_ptr]
    mov edx, 320
    call au_copy
    mov dword ptr [rip + au_state], AU_FAILED
    inc dword ptr [rip + au_seq]
    EPILOGUE
2:  lea rdi, [rip + au_name]
    lea rsi, [rip + au_prog]
    call au_match
    cmp rax, -1
    jne 3f
    mov dword ptr [rip + au_state], AU_IDLE     # not the registry's: the start says the program is missing
    inc dword ptr [rip + au_seq]
    EPILOGUE
3:  mov rdi, rax
    call au_install
    EPILOGUE
.endif

# FN acpreg_auto(name cstr, program cstr) -> eax 1 when the registry's download of the config's agent NAME is
#   under way (or the registry's fetch before it, or another download this one waits for): acpreg_auto_poll
#   says when it is over; 0 when the registry has none for this system (the cached copy; one missing or over
#   an hour old is fetched first, at most once in AU_AGAIN seconds)
FN acpreg_auto
.ifdef WINDOWS
    xor eax, eax
    ret
.else
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    cmp dword ptr [rip + au_state], AU_FETCH
    je 7f
    cmp qword ptr [rip + ar_irow], -1
    jne 7f
    mov dword ptr [rip + au_state], AU_IDLE     # an earlier failure is this start's to try again
    call ar_ensure
    lea rdi, [rip + au_name]
    mov rsi, r12
    mov edx, 64
    call au_copy
    lea rdi, [rip + au_prog]
    mov rsi, r13
    mov edx, 128
    call au_copy
    mov byte ptr [rip + au_err], 0
    mov rdi, r12
    mov rsi, r13
    call au_match
    cmp rax, -1
    je 1f
    mov rdi, rax
    call au_install
    EPILOGUE
1:  call time_now
    mov rbx, rax
    sub rax, [rip + au_at]
    cmp rax, AU_AGAIN
    jb 8f
    mov rax, [rip + ar_fetched]
    test rax, rax
    jz 2f
    mov rcx, rbx
    sub rcx, rax
    cmp rcx, AR_AGE
    jb 8f
2:  cmp dword ptr [rip + ar_busy], 0
    jne 3f
    call spawn_fetch
    test eax, eax
    jz 8f
3:  mov [rip + au_at], rbx
    mov dword ptr [rip + au_state], AU_FETCH
    inc dword ptr [rip + au_seq]
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE
.endif

# FN acpreg_auto_poll(name cstr) -> eax 0 while it is under way; 1 when it is over: the start goes again (the
#   agent's command is the download's now, or the registry has no such agent and the start says so); 2 when
#   NAME's download failed (once: acpreg_auto_err says why)
FN acpreg_auto_poll
    PROLOGUE
    mov rbx, rdi
    xor eax, eax
    cmp dword ptr [rip + au_state], AU_FETCH
    je 9f
    cmp dword ptr [rip + au_state], AU_INSTALL
    je 9f
    cmp qword ptr [rip + ar_irow], -1
    jne 9f
    cmp dword ptr [rip + au_state], AU_FAILED
    jne 8f
    mov rdi, rbx
    lea rsi, [rip + au_name]
    call strcmp_eq
    test eax, eax
    jz 8f
    mov dword ptr [rip + au_state], AU_IDLE
    mov eax, 2
    EPILOGUE
8:  mov eax, 1
9:  EPILOGUE

# FN acpreg_auto_err() -> rax cstr: why the last download a start asked for failed
FN acpreg_auto_err
    lea rax, [rip + au_err]
    ret

# FN acpreg_auto_label() -> rax cstr what the wait is for now ("Reading the agent registry", "Downloading Devin
#   4.1 / 9.8 MB", "Verifying Devin"), edx a count that moves when the words do
FN acpreg_auto_label
    PROLOGUE
    lea rdi, [rip + au_lsb]
    call sb_clear
    lea rsi, [rip + .Lt_auto_reg]
    cmp dword ptr [rip + au_state], AU_FETCH
    je 7f
    mov rdi, [rip + ar_irow]
    call row_at
    mov rbx, rax
    lea rsi, [rip + .Lt_auto_down]
    test rbx, rbx
    jz 7f
    cmp dword ptr [rbx + AR_state], ARS_VERIFY
    jne 1f
    lea rsi, [rip + .Lt_auto_verify]
1:  lea rdi, [rip + au_lsb]
    call sb_push_cstr
    lea rdi, [rip + au_lsb]
    mov esi, ' '
    call sb_push_byte
    RSTR rbx, ARF_NAME
    lea rdi, [rip + au_lsb]
    mov rsi, rax
    call sb_push
    cmp dword ptr [rbx + AR_state], ARS_VERIFY
    je 8f
    cmp qword ptr [rip + ar_igot], 0
    je 8f
    lea rdi, [rip + au_lsb]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + au_lsb]
    mov rsi, [rip + ar_igot]
    call push_mb
    cmp qword ptr [rip + ar_itotal], 0
    je 2f
    lea rdi, [rip + au_lsb]
    lea rsi, [rip + .Lt_auto_of]
    call sb_push_cstr
    lea rdi, [rip + au_lsb]
    mov rsi, [rip + ar_itotal]
    call push_mb
2:  lea rdi, [rip + au_lsb]
    lea rsi, [rip + .Lt_auto_mb]
    call sb_push_cstr
    jmp 8f
7:  lea rdi, [rip + au_lsb]
    call sb_push_cstr
8:  lea rdi, [rip + au_lsb]
    xor esi, esi
    call sb_push_byte
    mov rax, [rip + au_lsb + SB_ptr]
    mov edx, [rip + au_seq]
    EPILOGUE

# ---------------- the page: small pieces ----------------

push_int:
    PROLOGUE
    mov rbx, rdi
    movsxd r12, esi
    test r12, r12
    jns 1f
    mov esi, '-'
    call sb_push_byte
    neg r12
1:  mov rdi, rbx
    mov rsi, r12
    call sb_push_u64
    EPILOGUE

# push_mb(sb, bytes): "4.1" (MB, one decimal)
push_mb:
    PROLOGUE
    mov rbx, rdi
    mov rax, rsi
    xor edx, edx
    mov rcx, 104858             # a tenth of a MB, rounded
    div rcx
    xor edx, edx
    mov rcx, 10
    div rcx
    mov r13, rdx
    mov rdi, rbx
    mov rsi, rax
    call sb_push_u64
    mov rdi, rbx
    mov esi, '.'
    call sb_push_byte
    mov rdi, rbx
    mov rsi, r13
    call sb_push_u64
    EPILOGUE

rect:
    mov [rip + ar_rx], edi
    mov [rip + ar_ry], esi
    mov [rip + ar_rw], edx
    mov [rip + ar_rh], ecx
    ret

# log_at(prefix cstr, ptr, len): "PREFIX[ STR] at=X,Y,W,H" for the rectangle into the frame's dump
log_at:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rdi, [rip + ar_dump]
    mov rsi, rbx
    call sb_push_cstr
    test r13, r13
    jz 1f
    lea rdi, [rip + ar_dump]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + ar_dump]
    mov rsi, r12
    mov rdx, r13
    call sb_push
1:  lea rdi, [rip + ar_dump]
    lea rsi, [rip + .Ls_at]
    call sb_push_cstr
    lea r14, [rip + ar_rx]
    xor r15d, r15d
2:  lea rdi, [rip + ar_dump]
    mov esi, [r14 + r15*4]
    call push_int
    inc r15d
    cmp r15d, 4
    jae 3f
    lea rdi, [rip + ar_dump]
    mov esi, ','
    call sb_push_byte
    jmp 2b
3:  lea rdi, [rip + ar_dump]
    mov esi, 10
    call sb_push_byte
    EPILOGUE

# dump_line(cstr, ptr, len): "CSTR STR" as a line of the dump
dump_line:
    PROLOGUE
    mov r12, rsi
    mov r13, rdx
    mov rsi, rdi
    lea rdi, [rip + ar_dump]
    call sb_push_cstr
    test r13, r13
    jz 1f
    lea rdi, [rip + ar_dump]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + ar_dump]
    mov rsi, r12
    mov rdx, r13
    call sb_push
1:  lea rdi, [rip + ar_dump]
    mov esi, 10
    call sb_push_byte
    EPILOGUE

sbz:
    PROLOGUE
    lea rdi, [rip + ar_sb]
    xor esi, esi
    call sb_push_byte
    dec qword ptr [rip + ar_sb + SB_len]
    mov rax, [rip + ar_sb + SB_ptr]
    EPILOGUE

label_w:
    PROLOGUE
    mov rbx, rdi
    call strlen
    lea rdi, [rip + g_face_ui]
    mov rsi, rbx
    mov rdx, rax
    call text_width
    add eax, [rip + g_mt + 4*MI_24]
    EPILOGUE

# btn(id, x, y, label, style) -> eax UB bits, edx its width: 32 high; style 0 plain, 1 the accent, 3 chosen
btn:
    PROLOGUE 32
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    mov r14, rcx
    mov [rsp], r8d
    mov rdi, rcx
    call label_w
    mov r15d, eax
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    mov ecx, r15d
    M r8d, MI_32
    call ui_hbtn
    mov [rsp + 4], eax
    COLOR eax, T_PANEL
    COLOR r9d, T_BORDER
    cmp dword ptr [rsp], 1
    jne 1f
    COLOR eax, T_ACCENT
    mov r9d, eax
1:  cmp dword ptr [rsp], 3
    jne 2f
    COLOR eax, T_ACTIVE
2:  test dword ptr [rsp + 4], UB_HOVER
    jz 3f
    cmp dword ptr [rsp], 1
    je 3f
    COLOR eax, T_HOVER
3:  push rax
    push rax
    mov edi, r12d
    mov esi, r13d
    mov edx, r15d
    M ecx, MI_32
    M r8d, MI_RADIUS
    call gfx_frame
    add rsp, 16
    COLOR eax, T_FG
    cmp dword ptr [rsp], 1
    jne 4f
    COLOR eax, T_ACCENT_FG
4:  push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r15d
    M r8d, MI_32
    mov r9, r14
    call ui_text_center
    add rsp, 16
    mov edi, r12d
    mov esi, r13d
    mov edx, r15d
    M ecx, MI_32
    call rect
    mov rdi, r14
    call strlen
    mov rdx, rax
    lea rdi, [rip + .Ls_button]
    mov rsi, r14
    call log_at
    test dword ptr [rsp + 4], UB_CLICK
    jz 6f
    mov dword ptr [rip + g_dirty], 1
6:  mov eax, [rsp + 4]
    mov edx, r15d
    EPILOGUE

# row_btn(id, label, style) -> UB bits: a button at ar_bx, ar_y (the next line when it does not fit); ar_bx
#   moves right
row_btn:
    PROLOGUE
    mov r12d, edi
    mov r13, rsi
    mov r14d, edx
    mov rdi, r13
    call label_w
    add eax, [rip + ar_bx]
    mov ecx, [rip + ar_x]
    add ecx, [rip + ar_w]
    cmp eax, ecx
    jle 1f
    mov eax, [rip + ar_x]       # wraps
    cmp eax, [rip + ar_bx]
    je 1f
    mov [rip + ar_bx], eax
    M eax, MI_32
    add eax, [rip + g_mt + 4*MI_6]
    add [rip + ar_y], eax
1:  mov edi, r12d
    mov esi, [rip + ar_bx]
    mov edx, [rip + ar_y]
    mov rcx, r13
    mov r8d, r14d
    call btn
    add edx, [rip + g_mt + 4*MI_6]
    add [rip + ar_bx], edx
    EPILOGUE

# card(x, y, w, h)
card:
    PROLOGUE
    COLOR eax, T_PANEL
    push rax
    push rax
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    EPILOGUE

# mark(row, x, y, size): flint's own mark for a well-known agent (acp_icon_of by its name and id), else a
#   rounded square with its first letter
mark:
    PROLOGUE 16
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    lea rdi, [rip + ar_sb]
    call sb_clear
    RSTR rbx, ARF_NAME
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_sb]
    mov esi, ' '
    call sb_push_byte
    RSTR rbx, ARF_ID
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push
    call sbz
    mov rdi, rax
    xor esi, esi
    call acp_icon_of
    mov [rsp], eax
    cmp eax, (IC_SPARK + 1) | (T_ACCENT << 16)
    je 5f
    mov edi, r12d               # a tile under the mark
    mov esi, r13d
    mov edx, r14d
    mov ecx, r14d
    mov r8d, r14d
    shr r8d, 2
    COLOR r9d, T_BG
    call gfx_round_rect
    mov eax, [rsp]
    shr eax, 16
    lea rcx, [rip + g_theme]
    mov r8d, [rcx + rax*4]
    movzx edi, word ptr [rsp]
    dec edi
    mov ecx, r14d               # five eighths of the tile
    imul ecx, ecx, 5
    shr ecx, 3
    mov esi, r14d
    sub esi, ecx
    sar esi, 1
    lea edx, [r13 + rsi]
    add esi, r12d
    call icon_draw
    EPILOGUE
5:  RSTR rbx, ARF_NAME          # a letter
    mov r15, rax
    mov rcx, rdx
    xor eax, eax
6:  test rcx, rcx
    jz 7f
    dec rcx
    movzx r8d, byte ptr [r15 + rcx]
    imul eax, eax, 31
    add eax, r8d
    jmp 6b
7:  and eax, 7
    lea rcx, [rip + badge_colors]
    mov r9d, [rcx + rax*4]
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, r14d
    mov r8d, r14d
    shr r8d, 2
    call gfx_round_rect
    xor eax, eax
    mov [rip + ar_letters], rax
    movzx eax, byte ptr [r15]
    cmp al, 'a'
    jb 8f
    cmp al, 'z'
    ja 8f
    sub al, 32
8:  mov [rip + ar_letters], al
    lea rdi, [rip + g_face_ui]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    mov r8d, r14d
    lea r9, [rip + ar_letters]
    mov eax, 0xff141518
    push rax
    push rax
    call ui_text_center
    add rsp, 16
    EPILOGUE

# ci_contains(hay, haylen, needle, needlelen) -> eax 1 when the needle is in it, case aside (or empty)
ci_contains:
    PROLOGUE
    mov eax, 1
    test rcx, rcx
    jz 9f
    xor eax, eax
    cmp rcx, rsi
    ja 9f
    mov r8, rsi
    sub r8, rcx
    xor r9d, r9d
1:  cmp r9, r8
    ja 8f
    xor r10d, r10d
2:  cmp r10, rcx
    jae 7f
    lea rsi, [rdi + r9]
    movzx eax, byte ptr [rsi + r10]
    movzx r11d, byte ptr [rdx + r10]
    or eax, 0x20
    or r11d, 0x20
    cmp eax, r11d
    jne 3f
    inc r10
    jmp 2b
3:  inc r9
    jmp 1b
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
9:  EPILOGUE

# shown(row) -> eax 1 when the search and the filters leave the row
shown:
    PROLOGUE
    mov rbx, rdi
    mov eax, [rip + ar_runs]
    test eax, eax
    jz 1f
    cmp eax, [rbx + AR_kind]
    jne 8f
1:  mov eax, [rip + ar_sign]
    test eax, eax
    jz 2f
    lea r14, [rip + .Lbrowser]
    cmp eax, 1
    je 11f
    lea r14, [rip + .Lterminal]
11: RSTR rbx, ARF_AUTHM
    mov r12, rax
    mov r13, rdx
    mov rdi, r14
    call strlen
    mov rcx, rax
    mov rdi, r12
    mov rsi, r13
    mov rdx, r14
    call ci_contains
    cmp dword ptr [rbx + ARF_AUTHM * 8 + 4], 0
    je 8f
    test eax, eax
    jz 8f
2:  mov eax, [rip + ar_show]
    test eax, eax
    jz 3f
    mov rdi, rbx
    call agent_of
    cmp dword ptr [rip + ar_show], 1
    jne 21f
    cmp rax, -1
    je 8f
    jmp 3f
21: cmp rax, -1
    jne 8f
3:  lea rdi, [rip + ar_search]
    call tf_text
    mov r12, rax
    mov r13, rdx
    test r13, r13
    jz 7f
    xor r14d, r14d
4:  cmp r14d, 3
    jae 8f
    lea rax, [rip + search_fields]
    mov ecx, [rax + r14*4]
    mov edi, [rbx + rcx*8]      # that field's offset and length
    mov esi, [rbx + rcx*8 + 4]
    add rdi, [rip + ar_pool + SB_ptr]
    mov rdx, r12
    mov rcx, r13
    call ci_contains
    test eax, eax
    jnz 7f
    inc r14d
    jmp 4b
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# kind_word(row) -> rax cstr: "npx", "uvx", "download" or "not for this system"
kind_word:
    mov eax, [rdi + AR_kind]
    lea rcx, [rip + kind_words]
    mov rax, [rcx + rax*8]
    ret

# added_count() -> eax the rows the config has
added_count:
    PROLOGUE
    xor ebx, ebx
    xor r12d, r12d
1:  mov rdi, rbx
    call row_at
    test rax, rax
    jz 9f
    inc rbx
    mov rdi, rax
    call agent_of
    cmp rax, -1
    je 1b
    inc r12d
    jmp 1b
9:  mov eax, r12d
    EPILOGUE

# ---------------- the page ----------------

# FN cmd_acp_registry(): the page, in its tab (focused if it is open)
FN cmd_acp_registry
    PROLOGUE
    call browse_fetch
    xor ebx, ebx
1:  cmp rbx, [rip + g_tabs + VEC_len]
    jae 2f
    mov rdi, rbx
    call tab_at
    cmp qword ptr [rax + TAB_kind], TAB_ACPREG
    je 3f
    inc rbx
    jmp 1b
2:  mov dword ptr [rip + ar_scroll], 0
    xor edi, edi
    mov esi, TAB_ACPREG
    call app_add_tab
    jmp 9f
3:  mov rdi, rbx
    call app_activate_tab
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# FN acpreg_draw(x, y, w, h): the page
FN acpreg_draw
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    call ar_ensure
    lea rdi, [rip + ar_dump]
    call sb_clear
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    COLOR r8d, T_BG
    call gfx_fill
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call gfx_clip_push
    mov edi, 900                # a wide tab: the list and the details side by side
    call sc
    xor ecx, ecx
    cmp [rsp + 8], eax
    setge cl
    mov [rip + ar_wide], ecx
    test ecx, ecx
    jz 0f
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call draw_split
    call gfx_clip_pop
    EPILOGUE
0:  mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call ui_in
    test eax, eax
    jz 1f
    mov eax, [rip + g_scroll_y]
    add [rip + ar_scroll], eax
1:  mov eax, [rip + ar_content_h]
    sub eax, [rsp + 12]
    jns 2f
    xor eax, eax
2:  cmp [rip + ar_scroll], eax
    jle 3f
    mov [rip + ar_scroll], eax
3:  cmp dword ptr [rip + ar_scroll], 0
    jge 4f
    mov dword ptr [rip + ar_scroll], 0
4:  mov edi, 820                # the column: 820 wide at most, centered; a narrow tab gets all of it
    call sc
    mov ecx, [rsp + 8]
    sub ecx, [rip + g_mt + 4*MI_24]
    sub ecx, [rip + g_mt + 4*MI_24]
    cmp eax, ecx
    cmovg eax, ecx
    mov ecx, 1
    cmp eax, ecx
    cmovl eax, ecx
    mov [rip + ar_w], eax
    mov ecx, [rsp + 8]
    sub ecx, eax
    sar ecx, 1
    add ecx, [rsp]
    mov [rip + ar_x], ecx
    mov eax, [rsp + 4]
    add eax, [rip + g_mt + 4*MI_32]
    sub eax, [rip + ar_scroll]
    mov [rip + ar_y], eax
    mov [rsp + 16], eax
    mov rdi, [rip + ar_detail]
    test rdi, rdi
    jz 5f
    dec rdi
    call row_at
    test rax, rax
    jz 41f
    mov rdi, rax
    mov rsi, [rip + ar_detail]
    dec rsi
    call draw_detail
    jmp 6f
41: mov qword ptr [rip + ar_detail], 0
5:  call draw_list
6:  mov eax, [rip + ar_y]
    add eax, [rip + g_mt + 4*MI_48]
    sub eax, [rsp + 16]
    mov [rip + ar_content_h], eax
    call gfx_clip_pop
    EPILOGUE

# text_line(face, cstr, argb, h): the text at ar_x, ar_y; ar_y moves down h
text_line:
    PROLOGUE
    mov r8, rsi
    mov r9d, edx
    mov r12d, ecx
    mov esi, [rip + ar_x]
    mov edx, [rip + ar_y]
    mov ecx, r12d
    call ui_text_c
    add [rip + ar_y], r12d
    EPILOGUE

# subtitle(): "From the ACP registry · N agents · checked T ago · M added", or the fetch's state
subtitle:
    PROLOGUE
    lea rdi, [rip + ar_sb]
    call sb_clear
    cmp dword ptr [rip + ar_busy], 0
    je 1f
    cmp qword ptr [rip + ar_rows + VEC_len], 0
    jne 1f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_getting]
    call sb_push_cstr
    jmp 8f
1:  cmp qword ptr [rip + ar_rows + VEC_len], 0
    jne 2f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_none]
    call sb_push_cstr
    jmp 7f
2:  lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_from]
    call sb_push_cstr
    lea rdi, [rip + ar_sb]
    mov rsi, [rip + ar_rows + VEC_len]
    call sb_push_u64
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_agents]
    call sb_push_cstr
    cmp dword ptr [rip + ar_busy], 0
    je 3f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_checking]
    call sb_push_cstr
    jmp 5f
3:  mov rbx, [rip + ar_fetched]
    test rbx, rbx
    jz 5f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_checked]
    call sb_push_cstr
    call time_now
    sub rax, rbx
    jns 31f
    xor eax, eax
31: cmp rax, 60
    jae 32f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_now]
    call sb_push_cstr
    jmp 5f
32: cmp rax, 3600
    jae 33f
    xor edx, edx
    mov rcx, 60
    div rcx
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push_u64
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_min]
    call sb_push_cstr
    jmp 5f
33: xor edx, edx
    mov rcx, 3600
    div rcx
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push_u64
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_h]
    call sb_push_cstr
5:  call added_count
    mov ebx, eax
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lsep]
    call sb_push_cstr
    lea rdi, [rip + ar_sb]
    mov rsi, rbx
    call sb_push_u64
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_added_tail]
    call sb_push_cstr
7:  cmp byte ptr [rip + ar_error], 0
    je 8f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_couldnt]
    call sb_push_cstr
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + ar_error]
    call sb_push_cstr
8:  call sbz
    mov rbx, rax
    mov rdi, rbx
    call strlen
    mov rdx, rax
    mov rsi, rbx
    lea rdi, [rip + .Ls_sub]
    call dump_line
    lea rdi, [rip + g_face_small]
    mov rsi, rbx
    COLOR edx, T_MUTED
    cmp byte ptr [rip + ar_error], 0
    je 9f
    COLOR edx, T_WARNING
9:  M ecx, MI_24
    call text_line
    EPILOGUE

# draw_list(): the title, Refresh and Custom command, the search, the filters, the agents
draw_list:
    PROLOGUE 16
    lea rdi, [rip + .Ls_view_list]
    xor esi, esi
    xor edx, edx
    call dump_line
    lea rdi, [rip + g_face_big]
    lea rsi, [rip + .Lt_title]
    COLOR edx, T_FG
    M ecx, MI_40
    call text_line
    call subtitle
    M eax, MI_12
    add [rip + ar_y], eax
    mov eax, [rip + ar_x]       # Refresh, Custom command…
    mov [rip + ar_bx], eax
    mov edi, ID_AR + 1
    lea rsi, [rip + .Lb_refresh]
    cmp dword ptr [rip + ar_busy], 0
    je 1f
    lea rsi, [rip + .Lb_refreshing]
1:  xor edx, edx
    call row_btn
    test eax, UB_CLICK
    jz 2f
    mov byte ptr [rip + ar_error], 0
    call acpreg_refresh
2:  mov edi, ID_AR + 2
    lea rsi, [rip + .Lb_custom]
    xor edx, edx
    call row_btn
    test eax, UB_CLICK
    jz 3f
    call acp_agent_ask
3:  M eax, MI_32
    add eax, [rip + g_mt + 4*MI_12]
    add [rip + ar_y], eax
    # the search
    mov dword ptr [rip + ar_search + TF_id], ID_AR + 3
    xor r9d, r9d
    cmp dword ptr [rip + g_focus], FOCUS_ACPREG_SEARCH
    jne 4f
    mov r9d, 1
4:  lea rax, [rip + .Lph_search]
    push rax
    push rax
    lea rdi, [rip + ar_search]
    mov esi, [rip + ar_x]
    mov edx, [rip + ar_y]
    mov ecx, [rip + ar_w]
    M r8d, MI_32
    call ui_textfield
    add rsp, 16
    test eax, UB_PRESS
    jz 5f
    mov dword ptr [rip + g_focus], FOCUS_ACPREG_SEARCH
    mov dword ptr [rip + g_dirty], 1
5:  M eax, MI_32
    add eax, [rip + g_mt + 4*MI_12]
    add [rip + ar_y], eax
    call draw_filters
    M eax, MI_32
    add eax, [rip + g_mt + 4*MI_16]
    add [rip + ar_y], eax
    call draw_rows
    EPILOGUE

# draw_filters(): three groups of chips at ar_x, ar_y, each after its title; on a narrow column one button a
#   group, "Show: All", that steps on; ar_y is left at the first line's top
draw_filters:
    PROLOGUE
    # the filters: three groups of chips; on a narrow tab one button a group, "Show: All", that steps on
    mov eax, [rip + ar_x]
    mov [rip + ar_bx], eax
    mov edi, 560
    call sc
    cmp [rip + ar_w], eax
    jge 59f
    xor r12d, r12d
51: cmp r12d, 3
    jae 8f
    lea rdi, [rip + ar_sb]
    call sb_clear
    lea rax, [rip + filter_titles]
    mov rsi, [rax + r12*8]
    lea rdi, [rip + ar_sb]
    call sb_push_cstr
    lea rax, [rip + filter_state]
    mov r14, [rax + r12*8]
    lea rax, [rip + filter_groups]
    imul rcx, r12, 8 * 5
    lea r13, [rax + rcx]
    mov eax, [r14]
    mov rsi, [r13 + rax*8]
    lea rdi, [rip + ar_sb]
    call sb_push_cstr
    call sbz
    mov rsi, rax
    lea edi, [r12 + ID_AR + 0x40]
    xor edx, edx
    call row_btn
    test eax, UB_CLICK
    jz 52f
    mov eax, [r14]              # the next choice, round
    inc eax
    cmp qword ptr [r13 + rax*8], 0
    jne 53f
    xor eax, eax
53: mov [r14], eax
    mov dword ptr [rip + ar_scroll], 0
52: inc r12d
    jmp 51b
59: xor r12d, r12d              # the group
6:  cmp r12d, 3
    jae 8f
    lea rax, [rip + filter_titles]   # its title
    mov r8, [rax + r12*8]
    lea rdi, [rip + g_face_small]
    mov esi, [rip + ar_bx]
    mov edx, [rip + ar_y]
    M ecx, MI_32
    COLOR r9d, T_MUTED
    call ui_text_c
    add eax, [rip + g_mt + 4*MI_4]
    mov [rip + ar_bx], eax
    lea rax, [rip + filter_groups]
    imul rcx, r12, 8 * 5
    lea r13, [rax + rcx]        # its words, 0 ended
    lea rax, [rip + filter_state]
    mov r14, [rax + r12*8]      # the group's state
    xor r15d, r15d
7:  mov rsi, [r13 + r15*8]
    test rsi, rsi
    jz 71f
    xor edx, edx
    cmp r15d, [r14]
    jne 72f
    mov edx, 3
72: mov edi, r12d
    shl edi, 3
    add edi, r15d
    add edi, ID_AR + 0x10
    call row_btn
    test eax, UB_CLICK
    jz 73f
    mov [r14], r15d
    mov dword ptr [rip + ar_scroll], 0
73: inc r15d
    jmp 7b
71: mov eax, [rip + g_mt + 4*MI_12]
    add [rip + ar_bx], eax
    inc r12d
    jmp 6b
8:  EPILOGUE

# draw_rows(): the agents the search and the filters leave, from ar_y down
draw_rows:
    PROLOGUE
    xor ebx, ebx                # shown
    xor r12d, r12d
9:  mov rdi, r12
    call row_at
    test rax, rax
    jz 10f
    inc r12
    mov r13, rax
    mov rdi, rax
    call shown
    test eax, eax
    jz 9b
    inc ebx
    cmp ebx, AR_SHOWN
    ja 9b
    lea edi, [r12 - 1]
    mov rsi, r13
    call draw_entry
    jmp 9b
10: test ebx, ebx
    jnz 11f
    cmp qword ptr [rip + ar_rows + VEC_len], 0
    je 11f
    lea rdi, [rip + g_face_small]
    lea rsi, [rip + .Lt_no_match]
    COLOR edx, T_MUTED
    M ecx, MI_28
    call text_line
11: EPILOGUE

# right_part(i, row, right, y) -> eax its left edge: the row's button (Add, Update, Retry) or its state
#   (Added, Downloading 4.1 / 9.8 MB, Verifying…, Not for this system) ending at right, 32 high at y; a click acts
right_part:
    PROLOGUE 48
    mov r12d, edi
    mov rbx, rsi
    mov r13d, edx
    mov r14d, ecx
    mov eax, [rbx + AR_state]
    cmp eax, ARS_DOWN
    je .Lr_progress
    cmp eax, ARS_VERIFY
    je .Lr_verify
    cmp dword ptr [rbx + AR_kind], ARK_NONE
    je .Lr_none
.ifdef WINDOWS
    cmp dword ptr [rbx + AR_kind], ARK_BIN
    je .Lr_none
.endif
    mov rdi, rbx
    call agent_of
    cmp rax, -1
    je .Lr_add
    mov rdi, rbx
    call update_of
    test eax, eax
    jnz .Lr_update
    lea r15, [rip + .Lt_added]
    COLOR eax, T_SUCCESS
    jmp .Lr_word
.Lr_none:
    lea r15, [rip + .Lt_not_here]
    COLOR eax, T_MUTED
    jmp .Lr_word
.Lr_verify:
    lea r15, [rip + .Lt_verifying]
    COLOR eax, T_ACCENT
    jmp .Lr_word
.Lr_progress:
    lea rdi, [rip + ar_sb]
    call sb_clear
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_downloading]
    call sb_push_cstr
    cmp qword ptr [rip + ar_igot], 0
    je 1f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lsp]
    call sb_push_cstr
    lea rdi, [rip + ar_sb]
    mov rsi, [rip + ar_igot]
    call push_mb
    cmp qword ptr [rip + ar_itotal], 0
    je 11f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_of]
    call sb_push_cstr
    lea rdi, [rip + ar_sb]
    mov rsi, [rip + ar_itotal]
    call push_mb
11: lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_mb]
    call sb_push_cstr
1:  call sbz
    mov r15, rax
    COLOR eax, T_ACCENT
.Lr_word:
    mov [rsp], eax
    mov rdi, r15
    call strlen
    lea rdi, [rip + g_face_small]
    mov rsi, r15
    mov rdx, rax
    call text_width
    mov ecx, r13d
    sub ecx, eax
    mov [rsp + 4], ecx
    lea rdi, [rip + g_face_small]
    mov esi, ecx
    mov edx, r14d
    M ecx, MI_32
    mov r8, r15
    mov r9d, [rsp]
    call ui_text_c
    mov edi, [rsp + 4]
    mov esi, r14d
    mov edx, r13d
    sub edx, edi
    M ecx, MI_32
    call rect
    mov rdi, r15
    call strlen
    mov rdx, rax
    lea rdi, [rip + .Ls_state]
    mov rsi, r15
    call log_at
    mov eax, [rsp + 4]
    EPILOGUE
.Lr_update:
    lea r15, [rip + .Lb_update]
    jmp .Lr_btn
.Lr_add:
    lea r15, [rip + .Lb_add]
    cmp dword ptr [rbx + AR_state], ARS_FAILED
    jne .Lr_btn
    lea r15, [rip + .Lb_retry]
.Lr_btn:
    mov rdi, r15
    call label_w
    mov esi, r13d
    sub esi, eax
    mov [rsp + 4], esi
    lea edi, [r12 + ID_AR + 0x2000]
    mov edx, r14d
    mov rcx, r15
    mov r8d, 1
    call btn
    test eax, UB_CLICK
    jz 9f
    mov edi, r12d
    call acpreg_add
9:  mov eax, [rsp + 4]
    EPILOGUE

# draw_entry(i, row): a row: the mark, the name, version and how it runs, one line, and at the right its
#   button or state; a line under it; the chosen one (a wide tab) tinted with a bar at its left. A click
#   elsewhere on it chooses it (a wide tab) or opens its details
draw_entry:
    PROLOGUE 48
    mov r12d, edi
    mov rbx, rsi
    mov eax, [rip + ar_y]
    mov [rsp + 4], eax
    M eax, MI_48
    add eax, [rip + g_mt + 4*MI_8]
    mov [rsp + 20], eax         # its height
    lea edi, [r12 + ID_AR + 0x1000]   # the row itself
    mov esi, [rip + ar_x]
    mov edx, [rsp + 4]
    mov ecx, [rip + ar_w]
    mov r8d, [rsp + 20]
    call ui_hbtn
    mov [rsp + 16], eax
    xor eax, eax                # chosen?
    cmp dword ptr [rip + ar_wide], 0
    je 1f
    lea ecx, [r12 + 1]
    cmp rcx, [rip + ar_sel]
    sete al
1:  mov [rsp + 24], eax
    test eax, eax
    jz 11f
    COLOR eax, T_ACCENT         # an accent tint, and a bar at the left
    and eax, 0xffffff
    or eax, 0x2e000000
    mov r8d, eax
    mov edi, [rip + ar_x]
    mov esi, [rsp + 4]
    mov edx, [rip + ar_w]
    mov ecx, [rsp + 20]
    call gfx_fill
    mov edi, [rip + ar_x]
    mov esi, [rsp + 4]
    M edx, MI_3
    mov ecx, [rsp + 20]
    COLOR r8d, T_ACCENT
    call gfx_fill
    jmp 12f
11: test dword ptr [rsp + 16], UB_HOVER
    jz 12f
    mov edi, [rip + ar_x]
    mov esi, [rsp + 4]
    mov edx, [rip + ar_w]
    mov ecx, [rsp + 20]
    COLOR r8d, T_HOVER
    call gfx_fill
12: mov edi, [rip + ar_x]       # the line under it
    mov esi, [rsp + 4]
    add esi, [rsp + 20]
    dec esi
    mov edx, [rip + ar_w]
    mov ecx, 1
    COLOR r8d, T_BORDER
    call gfx_fill
    mov edi, [rip + ar_x]
    mov esi, [rsp + 4]
    mov edx, [rip + ar_w]
    mov ecx, [rsp + 20]
    call rect
    RSTR rbx, ARF_ID
    mov rsi, rax
    lea rdi, [rip + .Ls_entry]
    cmp dword ptr [rsp + 24], 0
    je 13f
    lea rdi, [rip + .Ls_entry_sel]
13: call log_at
    mov eax, [rsp + 20]         # the top of a 32 high thing in its middle
    sub eax, [rip + g_mt + 4*MI_32]
    sar eax, 1
    add eax, [rsp + 4]
    mov [rsp + 28], eax
    mov rdi, rbx                # the mark
    mov esi, [rip + ar_x]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rsp + 28]
    M ecx, MI_32
    call mark
    mov edi, r12d               # the right side first: its width bounds the text
    mov rsi, rbx
    mov edx, [rip + ar_x]
    add edx, [rip + ar_w]
    sub edx, [rip + g_mt + 4*MI_12]
    mov ecx, [rsp + 28]
    call right_part
    sub eax, [rip + g_mt + 4*MI_12]
    mov [rsp + 8], eax          # where the text ends
    mov eax, [rip + ar_x]
    add eax, [rip + g_mt + 4*MI_16]
    add eax, [rip + g_mt + 4*MI_32]
    add eax, [rip + g_mt + 4*MI_12]
    mov [rsp + 12], eax         # the text's x
    mov edi, eax
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    sub edx, eax
    jns 2f
    xor edx, edx
2:  mov ecx, [rsp + 20]
    call gfx_clip_push
    RSTR rbx, ARF_NAME          # the name
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_FG
    push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, [rsp + 12 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_8]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    add eax, [rip + g_mt + 4*MI_8]
    mov r14d, eax
    RSTR rbx, ARF_VER           # its version
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, r14d
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_8]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    add eax, [rip + g_mt + 4*MI_8]
    mov r14d, eax
    mov rdi, rbx                # how it runs, in a chip
    call kind_word
    mov r15, rax
    mov rdi, rax
    call strlen
    lea rdi, [rip + g_face_small]
    mov rsi, r15
    mov rdx, rax
    call text_width
    add eax, [rip + g_mt + 4*MI_12]
    mov r13d, eax
    COLOR eax, T_BG
    push rax
    push rax
    mov edi, r14d
    mov esi, [rsp + 4 + 16]
    add esi, [rip + g_mt + 4*MI_10]
    mov edx, r13d
    M ecx, MI_16
    M r8d, MI_4
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, r14d
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_10]
    mov ecx, r13d
    M r8d, MI_16
    mov r9, r15
    call ui_text_center
    add rsp, 16
    RSTR rbx, ARF_DESC          # the description, or why the download failed
    COLOR ecx, T_MUTED
    cmp dword ptr [rbx + AR_state], ARS_FAILED
    jne 3f
    lea rdi, [rip + ar_ierr]
    call strlen
    mov rdx, rax
    lea rax, [rip + ar_ierr]
    COLOR ecx, T_ERROR
3:  mov r8, rax
    mov r9, rdx
    push rcx
    push rcx
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 12 + 16]
    mov edx, [rsp + 4 + 16]
    add edx, [rip + g_mt + 4*MI_28]
    M ecx, MI_20
    call ui_text_v
    add rsp, 16
    call gfx_clip_pop
    test dword ptr [rsp + 16], UB_CLICK
    jz 9f
    lea eax, [r12 + 1]
    lea rcx, [rip + ar_detail]
    cmp dword ptr [rip + ar_wide], 0
    je 4f
    lea rcx, [rip + ar_sel]
4:  mov [rcx], rax
    mov dword ptr [rip + ar_scroll], 0
    mov dword ptr [rip + g_dirty], 1
9:  mov eax, [rsp + 20]
    add [rip + ar_y], eax
    EPILOGUE

# fact(label cstr, ptr, len, argb): a label in the left column, the value right of it: clipped in a single
#   column, wrapped in a card; while group measures (ar_cards 2) it only moves ar_y
fact:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov [rsp], ecx
    cmp dword ptr [rip + ar_cards], 2
    je 5f
    lea rdi, [rip + ar_dump]    # "fact LABEL: VALUE"
    lea rsi, [rip + .Ls_fact]
    call sb_push_cstr
    lea rdi, [rip + ar_dump]
    mov rsi, rbx
    call sb_push_cstr
    lea rdi, [rip + ar_dump]
    lea rsi, [rip + .Lcolon_sp]
    call sb_push_cstr
    lea rdi, [rip + ar_dump]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rdi, [rip + ar_dump]
    mov esi, 10
    call sb_push_byte
5:  mov r14d, [rip + ar_x]      # the value's x
    cmp dword ptr [rip + ar_nolabel], 0
    jne 2f
    cmp dword ptr [rip + ar_cards], 2
    je 4f
    lea rdi, [rip + g_face_small]
    mov esi, [rip + ar_x]
    mov edx, [rip + ar_y]
    M ecx, MI_24
    mov r8, rbx
    COLOR r9d, T_MUTED
    call ui_text_c
4:  mov edi, 140
    cmp dword ptr [rip + ar_cards], 0
    je 3f
    mov edi, 92
3:  call sc
    mov r14d, eax
    add r14d, [rip + ar_x]
2:  mov dword ptr [rip + ar_nolabel], 0
    mov r15d, [rip + ar_x]      # its width
    add r15d, [rip + ar_w]
    sub r15d, r14d
    cmp r15d, 1
    jge 1f
    mov r15d, 1
1:  cmp dword ptr [rip + ar_cards], 0
    jne 6f
    mov edi, r14d               # a single column: one line, clipped
    mov esi, [rip + ar_y]
    mov edx, r15d
    M ecx, MI_24
    call gfx_clip_push
    mov eax, [rsp]
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, r14d
    mov edx, [rip + ar_y]
    M ecx, MI_24
    mov r8, r12
    mov r9, r13
    call ui_text_v
    add rsp, 16
    call gfx_clip_pop
    jmp 8f
6:  mov rdi, r12                # a card: a line at a time
    mov rsi, r13
    mov edx, r15d
    call wrap_len
    mov [rsp + 8], rax
    cmp dword ptr [rip + ar_cards], 2
    je 7f
    mov eax, [rsp]
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, r14d
    mov edx, [rip + ar_y]
    M ecx, MI_24
    mov r8, r12
    mov r9, [rsp + 8 + 16]
    call ui_text_v
    add rsp, 16
7:  mov rax, [rsp + 8]
    add r12, rax
    sub r13, rax
71: test r13, r13
    jz 8f
    cmp byte ptr [r12], ' '
    jne 72f
    inc r12
    dec r13
    jmp 71b
72: M eax, MI_20
    add [rip + ar_y], eax
    jmp 6b
8:  M eax, MI_24
    add eax, [rip + g_mt + 4*MI_4]
    add [rip + ar_y], eax
    EPILOGUE

# wrap_len(ptr, len, width) -> rax the bytes of a line that fit width in the small face: up to a blank (not
#   one after a mark), else as many characters as fit, one at least
wrap_len:
    PROLOGUE
    xor eax, eax
    test rsi, rsi
    jz 99f
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    xor r14d, r14d              # the best end
    xor r15d, r15d
1:  inc r15                     # at a blank, or the end
    cmp r15, r12
    ja 5f
    je 2f
    cmp byte ptr [rbx + r15], ' '
    jne 1b
    cmp byte ptr [rbx + r15 - 1], 0x80   # a mark (✓, ✗, ▾) keeps its word
    jae 1b
2:  lea rdi, [rip + g_face_small]
    mov rsi, rbx
    mov rdx, r15
    call text_width
    cmp eax, r13d
    jg 5f
    mov r14, r15
    cmp r15, r12
    jb 1b
5:  test r14, r14
    jnz 9f
    xor r15d, r15d              # no blank fits: characters
6:  inc r15
    cmp r15, r12
    jae 61f
    movzx eax, byte ptr [rbx + r15]
    and eax, 0xc0
    cmp eax, 0x80
    je 6b
61: cmp r15, r12
    ja 8f
    lea rdi, [rip + g_face_small]
    mov rsi, rbx
    mov rdx, r15
    call text_width
    cmp eax, r13d
    jg 8f
    mov r14, r15
    cmp r15, r12
    jb 6b
8:  test r14, r14
    jnz 9f
    mov r14d, 1                 # one character at least
81: cmp r14, r12
    jae 9f
    movzx eax, byte ptr [rbx + r14]
    and eax, 0xc0
    cmp eax, 0x80
    jne 9f
    inc r14
    jmp 81b
9:  mov rax, r14
99: EPILOGUE

# fact_sb(label cstr): a fact whose value is ar_sb's text, in the text's color
fact_sb:
    mov rsi, [rip + ar_sb + SB_ptr]
    mov rdx, [rip + ar_sb + SB_len]
    COLOR ecx, T_FG
    jmp fact

# cap_word(row, bit, word cstr): "✓ WORD  " or "✗ WORD  " onto ar_sb
cap_word:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13, rdx
    lea rsi, [rip + .Lyes_mark]
    test [rbx + AR_caps], r12d
    jnz 1f
    lea rsi, [rip + .Lno_mark]
1:  lea rdi, [rip + ar_sb]
    call sb_push_cstr
    lea rdi, [rip + ar_sb]
    mov rsi, r13
    call sb_push_cstr
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lgap]
    call sb_push_cstr
    EPILOGUE

# draw_detail(row, i): Back, the agent's mark, name, version, license and repository, its description and
#   who published it, its button or state, and how flint runs it, what the registry's check found, sign-in
draw_detail:
    PROLOGUE 32
    mov rbx, rdi
    mov [rsp], esi
    RSTR rbx, ARF_ID
    mov rsi, rax
    lea rdi, [rip + .Ls_view_detail]
    call dump_line
    mov eax, [rip + ar_x]
    mov [rip + ar_bx], eax
    mov edi, ID_AR
    lea rsi, [rip + .Lb_back]
    xor edx, edx
    call row_btn
    test eax, UB_CLICK
    jz 1f
    mov qword ptr [rip + ar_detail], 0
    mov dword ptr [rip + ar_scroll], 0
    EPILOGUE
1:  M eax, MI_32
    add eax, [rip + g_mt + 4*MI_16]
    add [rip + ar_y], eax
    mov rdi, rbx
    mov esi, [rsp]
    call detail_head
    mov rdi, rbx
    call detail_facts
    EPILOGUE

# detail_head(row, i): the agent's mark, name, version, license and repository, its button or state at the
#   right, its description and who published it, why its download failed, Open the repository
detail_head:
    PROLOGUE 32
    mov rbx, rdi
    mov [rsp], esi
    mov rdi, rbx                # the mark, the name, and the button at the right
    mov esi, [rip + ar_x]
    mov edx, [rip + ar_y]
    M ecx, MI_48
    call mark
    mov edi, [rsp]
    mov rsi, rbx
    mov edx, [rip + ar_x]
    add edx, [rip + ar_w]
    mov ecx, [rip + ar_y]
    add ecx, [rip + g_mt + 4*MI_8]
    call right_part
    sub eax, [rip + g_mt + 4*MI_12]
    mov [rsp + 4], eax
    mov eax, [rip + ar_x]
    add eax, [rip + g_mt + 4*MI_48]
    add eax, [rip + g_mt + 4*MI_16]
    mov [rsp + 8], eax
    mov edi, eax
    mov esi, [rip + ar_y]
    mov edx, [rsp + 4]
    sub edx, eax
    jns 2f
    xor edx, edx
2:  M ecx, MI_48
    call gfx_clip_push
    RSTR rbx, ARF_NAME
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_FG
    push rax
    push rax
    lea rdi, [rip + g_face_big]
    mov esi, [rsp + 8 + 16]
    mov edx, [rip + ar_y]
    M ecx, MI_28
    call ui_text_v
    add rsp, 16
    lea rdi, [rip + ar_sb]      # "0.13.0 · Apache-2.0 · github.com/…"
    call sb_clear
    RSTR rbx, ARF_VER
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push
    cmp dword ptr [rbx + ARF_LIC * 8 + 4], 0
    je 3f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lsep]
    call sb_push_cstr
    RSTR rbx, ARF_LIC
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push
3:  cmp dword ptr [rbx + ARF_REPO * 8 + 4], 0
    je 4f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lsep]
    call sb_push_cstr
    RSTR rbx, ARF_REPO
    mov rsi, rax
    cmp rdx, 8
    jbe 31f
    cmp dword ptr [rsi], 0x70747468       # "http": the scheme left off
    jne 31f
    mov ecx, 7
    cmp byte ptr [rsi + 4], 's'
    jne 30f
    mov ecx, 8
30: add rsi, rcx
    sub rdx, rcx
31: lea rdi, [rip + ar_sb]
    call sb_push
4:  call sbz
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 8]
    mov edx, [rip + ar_y]
    add edx, [rip + g_mt + 4*MI_28]
    M ecx, MI_20
    COLOR r9d, T_MUTED
    call ui_text_c
    call gfx_clip_pop
    M eax, MI_48
    add eax, [rip + g_mt + 4*MI_16]
    add [rip + ar_y], eax
    mov edi, [rip + ar_x]       # the description (clipped to the column), who published it
    mov esi, [rip + ar_y]
    mov edx, [rip + ar_w]
    M ecx, MI_24
    call gfx_clip_push
    RSTR rbx, ARF_DESC
    mov r8, rax
    mov r9, rdx
    COLOR eax, T_FG
    push rax
    push rax
    lea rdi, [rip + g_face_ui]
    mov esi, [rip + ar_x]
    mov edx, [rip + ar_y]
    M ecx, MI_24
    call ui_text_v
    add rsp, 16
    call gfx_clip_pop
    M eax, MI_24
    add eax, [rip + g_mt + 4*MI_4]
    add [rip + ar_y], eax
    cmp dword ptr [rbx + ARF_AUTH * 8 + 4], 0
    je 5f
    lea rdi, [rip + ar_sb]
    call sb_clear
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_published]
    call sb_push_cstr
    RSTR rbx, ARF_AUTH
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push
    call sbz
    mov rsi, rax
    lea rdi, [rip + g_face_small]
    COLOR edx, T_MUTED
    M ecx, MI_24
    call text_line
5:  cmp dword ptr [rbx + AR_state], ARS_FAILED
    jne 6f
    lea rdi, [rip + g_face_small]
    lea rsi, [rip + ar_ierr]
    COLOR edx, T_ERROR
    M ecx, MI_24
    call text_line
6:  M eax, MI_8
    add [rip + ar_y], eax
    cmp dword ptr [rbx + ARF_REPO * 8 + 4], 0
    je 7f
    mov eax, [rip + ar_x]       # Open the repository
    mov [rip + ar_bx], eax
    mov edi, ID_AR + 5
    lea rsi, [rip + .Lb_repo]
    xor edx, edx
    call row_btn
    test eax, UB_CLICK
    jz 61f
    RSTR rbx, ARF_REPO
    mov rdi, rax
    mov rsi, rdx
    call mem_dup
    mov r12, rax
    mov rdi, rax
    call desktop_open
    mov rdi, r12
    call mem_free
61: M eax, MI_32
    add eax, [rip + g_mt + 4*MI_16]
    add [rip + ar_y], eax
7:  EPILOGUE

# detail_facts(row): how flint runs it, what the registry's check found, how it signs in, what adding it does;
#   in four cards on a wide tab (group)
detail_facts:
    PROLOGUE 16
    mov rbx, rdi
    xor edi, edi
    call group
    mov rdi, rbx                # how flint runs it
    call kind_word
    mov r12, rax
    mov rdi, rax
    call strlen
    mov rdx, rax
    lea rdi, [rip + .Lf_runs]
    mov rsi, r12
    COLOR ecx, T_FG
    call fact
    lea rdi, [rip + ar_sb]      # the command line it becomes
    call sb_clear
    mov rdi, rbx
    call push_env_prefix
    RSTR rbx, ARF_CMD
    mov r14, rax
    mov r15, rdx
    cmp dword ptr [rbx + AR_kind], ARK_BIN
    jne 71f
    lea rdi, [rip + ar_sb]      # "~/.flint/agents/ID/VERSION/" before the program
    lea rsi, [rip + .Lt_folder]
    call sb_push_cstr
    RSTR rbx, ARF_ID
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_sb]
    mov esi, '/'
    call sb_push_byte
    RSTR rbx, ARF_VER
    lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_sb]
    mov esi, '/'
    call sb_push_byte
    cmp r15, 2
    jb 71f
    cmp word ptr [r14], 0x2f2e  # "./"
    jne 71f
    add r14, 2
    sub r15, 2
71: lea rdi, [rip + ar_sb]
    mov rsi, r14
    mov rdx, r15
    call sb_push
    lea rdi, [rip + .Lf_command]
    call fact_sb
    cmp dword ptr [rbx + AR_kind], ARK_BIN
    jne 72f
    RSTR rbx, ARF_PKG
    mov rsi, rax
    lea rdi, [rip + .Lf_archive]
    COLOR ecx, T_FG
    call fact
    lea rdi, [rip + ar_sb]      # its sha256, shortened
    call sb_clear
    RSTR rbx, ARF_SHA
    cmp rdx, 16
    jbe 73f
    mov edx, 16
73: lea rdi, [rip + ar_sb]
    mov rsi, rax
    call sb_push
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_sha_tail]
    call sb_push_cstr
    lea rdi, [rip + .Lf_sha]
    call fact_sb
72: mov edi, 1
    call group
    lea rdi, [rip + ar_sb]      # what the registry's check found
    call sb_clear
    cmp dword ptr [rbx + AR_mx], 0
    jne 74f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_unchecked]
    call sb_push_cstr
    jmp 75f
74: lea rsi, [rip + .Lt_starts]
    cmp dword ptr [rbx + AR_mx], 2
    je 741f
    lea rsi, [rip + .Lt_no_start]
741: lea rdi, [rip + ar_sb]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, ARC_LOAD
    lea rdx, [rip + .Lc_resume]
    call cap_word
    mov rdi, rbx
    mov esi, ARC_LIST
    lea rdx, [rip + .Lc_list]
    call cap_word
    mov rdi, rbx
    mov esi, ARC_FORK
    lea rdx, [rip + .Lc_fork]
    call cap_word
    mov rdi, rbx
    mov esi, ARC_MODEL
    lea rdx, [rip + .Lc_model]
    call cap_word
75: lea rdi, [rip + .Lf_works]
    call fact_sb
    cmp dword ptr [rip + ar_mxdate + 4], 0
    je 76f
    mov eax, [rip + ar_mxdate]
    mov edx, [rip + ar_mxdate + 4]
    add rax, [rip + ar_pool + SB_ptr]
    mov rsi, rax
    lea rdi, [rip + .Lf_checked]
    COLOR ecx, T_MUTED
    call fact
76: mov edi, 2
    call group
    lea rdi, [rip + ar_sb]      # how it signs in
    call sb_clear
    cmp dword ptr [rbx + ARF_AUTHM * 8 + 4], 0
    jne 77f
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_sign_unknown]
    call sb_push_cstr
    jmp 78f
77: RSTR rbx, ARF_AUTHM         # "In the browser", "In a terminal", or both
    mov r14, rax
    mov r15, rdx
    mov rdi, r14
    mov rsi, r15
    lea rdx, [rip + .Lbrowser]
    mov ecx, 7
    call ci_contains
    mov r12d, eax
    mov rdi, r14
    mov rsi, r15
    lea rdx, [rip + .Lterminal]
    mov ecx, 8
    call ci_contains
    lea rsi, [rip + .Lt_sign_both]
    test r12d, eax
    jnz 771f
    lea rsi, [rip + .Lt_sign_terminal]
    test eax, eax
    jnz 771f
    lea rsi, [rip + .Lt_sign_browser]
    test r12d, r12d
    jnz 771f
    lea rsi, [rip + .Lt_sign_unknown]
771: lea rdi, [rip + ar_sb]
    call sb_push_cstr
78: lea rdi, [rip + .Lf_signin]
    call fact_sb
    mov edi, 3
    call group
    RSTR rbx, ARF_ID            # once added
    mov rdi, rax
    mov rsi, rdx
    call cfg_name
    lea rdi, [rip + ar_sb]
    call sb_clear
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_once1]
    call sb_push_cstr
    lea rdi, [rip + ar_sb]
    mov rsi, [rip + ar_tmp + SB_ptr]
    mov rdx, [rip + ar_tmp + SB_len]
    call sb_push
    lea rdi, [rip + ar_sb]
    lea rsi, [rip + .Lt_once2]
    call sb_push_cstr
    lea rdi, [rip + .Lf_once]
    call fact_sb
    mov edi, 4
    call group
    EPILOGUE

# group(n): on a wide tab, card n of the details' two by two (0 how flint runs it, 1 works with flint, 2 sign-in,
#   3 once added): its frame and title, and the facts' column inside it; 4 ends them, ar_y under the cards.
#   Nothing in a single column
group:
    cmp dword ptr [rip + ar_cards], 0
    jne 1f
    ret
1:  PROLOGUE 16
    mov ebx, edi
    mov eax, [rip + ar_cw0]     # a card's width
    sub eax, [rip + g_mt + 4*MI_16]
    sar eax, 1
    mov r12d, eax
    cmp dword ptr [rip + ar_cards], 2
    jne 10f
    test ebx, ebx               # measuring: what each card's facts took
    jz 11f
    mov eax, [rip + ar_y]
    lea rcx, [rip + ar_ch]
    mov [rcx + rbx*4 - 4], eax
11: cmp ebx, 4
    je 19f
    mov dword ptr [rip + ar_x], 0
    mov eax, r12d
    sub eax, [rip + g_mt + 4*MI_32]
    mov [rip + ar_w], eax
    mov dword ptr [rip + ar_y], 0
    xor eax, eax
    test ebx, ebx
    setnz al
    mov [rip + ar_nolabel], eax
19: EPILOGUE
10: mov eax, [rip + ar_ch]      # a row's height: its taller card's facts, its title above them
    mov ecx, [rip + ar_ch + 4]
    cmp eax, ecx
    cmovl eax, ecx
    add eax, [rip + g_mt + 4*MI_40]
    add eax, [rip + g_mt + 4*MI_8]
    mov r14d, eax
    mov eax, [rip + ar_ch + 8]
    mov ecx, [rip + ar_ch + 12]
    cmp eax, ecx
    cmovl eax, ecx
    add eax, [rip + g_mt + 4*MI_40]
    add eax, [rip + g_mt + 4*MI_8]
    mov r15d, eax
    cmp ebx, 4
    jne 2f
    mov eax, [rip + ar_cy0]
    add eax, r14d
    add eax, [rip + g_mt + 4*MI_16]
    add eax, r15d
    mov [rip + ar_y], eax
    mov eax, [rip + ar_cx0]
    mov [rip + ar_x], eax
    mov eax, [rip + ar_cw0]
    mov [rip + ar_w], eax
    mov dword ptr [rip + ar_nolabel], 0
    EPILOGUE
2:  mov eax, ebx                # x: the second of a row right of the first
    and eax, 1
    mov ecx, r12d
    add ecx, [rip + g_mt + 4*MI_16]
    imul eax, ecx
    add eax, [rip + ar_cx0]
    mov [rsp], eax
    mov eax, [rip + ar_cy0]     # y: the second row under the first
    mov [rsp + 4], eax
    mov [rsp + 8], r14d
    cmp ebx, 2
    jb 3f
    add eax, r14d
    add eax, [rip + g_mt + 4*MI_16]
    mov [rsp + 4], eax
    mov [rsp + 8], r15d
3:  mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, r12d
    mov ecx, [rsp + 8]
    call card
    lea rax, [rip + card_titles]
    mov r13, [rax + rbx*8]
    lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rsp + 4]
    add edx, [rip + g_mt + 4*MI_12]
    M ecx, MI_20
    mov r8, r13
    COLOR r9d, T_MUTED
    call ui_text_c
    mov rdi, r13
    call strlen
    mov rdx, rax
    lea rdi, [rip + .Ls_card]
    mov rsi, r13
    call dump_line
    mov eax, [rsp]              # the facts inside it
    add eax, [rip + g_mt + 4*MI_16]
    mov [rip + ar_x], eax
    mov eax, r12d
    sub eax, [rip + g_mt + 4*MI_32]
    mov [rip + ar_w], eax
    mov eax, [rsp + 4]
    add eax, [rip + g_mt + 4*MI_12]
    add eax, [rip + g_mt + 4*MI_20]
    add eax, [rip + g_mt + 4*MI_8]
    mov [rip + ar_y], eax
    xor eax, eax                # the first card's facts keep their labels; the others' first goes without
    test ebx, ebx
    setnz al
    mov [rip + ar_nolabel], eax
    EPILOGUE

# draw_pane(row, i): a wide tab's details: the head, then the facts in four cards
draw_pane:
    PROLOGUE 16
    mov rbx, rdi
    mov [rsp], esi
    RSTR rbx, ARF_ID
    mov rsi, rax
    lea rdi, [rip + .Ls_selected]
    call dump_line
    mov rdi, rbx
    mov esi, [rsp]
    call detail_head
    M eax, MI_8
    add [rip + ar_y], eax
    mov eax, [rip + ar_x]
    mov [rip + ar_cx0], eax
    mov eax, [rip + ar_w]
    mov [rip + ar_cw0], eax
    mov eax, [rip + ar_y]
    mov [rip + ar_cy0], eax
    mov dword ptr [rip + ar_cards], 2   # measure the cards, then draw them
    mov rdi, rbx
    call detail_facts
    mov eax, [rip + ar_cx0]
    mov [rip + ar_x], eax
    mov eax, [rip + ar_cw0]
    mov [rip + ar_w], eax
    mov eax, [rip + ar_cy0]
    mov [rip + ar_y], eax
    mov dword ptr [rip + ar_cards], 1
    mov rdi, rbx
    call detail_facts
    mov dword ptr [rip + ar_cards], 0
    EPILOGUE

# pane_scroll(x, y, w, h, scroll ptr, content height ptr): the wheel over the rectangle scrolls it, kept
#   within what it holds
pane_scroll:
    PROLOGUE
    mov r12, r8
    mov r13, r9
    mov ebx, ecx
    call ui_in
    test eax, eax
    jz 1f
    mov eax, [rip + g_scroll_y]
    add [r12], eax
1:  mov eax, [r13]
    sub eax, ebx
    jns 2f
    xor eax, eax
2:  cmp [r12], eax
    jle 3f
    mov [r12], eax
3:  cmp dword ptr [r12], 0
    jge 4f
    mov dword ptr [r12], 0
4:  EPILOGUE

# fix_sel(): the chosen agent stays one the search and the filters leave; else the first they leave
fix_sel:
    PROLOGUE
    mov rdi, [rip + ar_sel]
    test rdi, rdi
    jz 1f
    dec rdi
    call row_at
    test rax, rax
    jz 1f
    mov rdi, rax
    call shown
    test eax, eax
    jnz 9f
1:  xor ebx, ebx
2:  mov rdi, rbx
    call row_at
    test rax, rax
    jz 8f
    inc rbx
    mov rdi, rax
    call shown
    test eax, eax
    jz 2b
    mov [rip + ar_sel], rbx
    mov dword ptr [rip + ar_scroll], 0
    EPILOGUE
8:  mov qword ptr [rip + ar_sel], 0
9:  EPILOGUE

# draw_split(x, y, w, h): a wide tab: the title and subtitle with the search, Custom command… and Refresh at
#   their right, the filters in a row, then the agents at the left and the chosen one's details at the right,
#   each scrolling by itself
draw_split:
    PROLOGUE 64
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    lea rdi, [rip + .Ls_view_split]
    xor esi, esi
    xor edx, edx
    call dump_line
    mov ebx, [rsp + 8]          # the column: the tab less 32 a side, 1480 at most, centered
    sub ebx, [rip + g_mt + 4*MI_32]
    sub ebx, [rip + g_mt + 4*MI_32]
    mov edi, 1480
    call sc
    cmp ebx, eax
    cmovg ebx, eax
    mov [rip + ar_w], ebx
    mov eax, [rsp + 8]
    sub eax, ebx
    sar eax, 1
    add eax, [rsp]
    mov [rip + ar_x], eax
    mov eax, [rsp + 4]
    add eax, [rip + g_mt + 4*MI_24]
    mov [rip + ar_y], eax
    mov r15d, eax               # the header's top
    add r15d, [rip + g_mt + 4*MI_4]   # the controls', level with the title
    mov r12d, [rip + ar_x]      # Refresh, Custom command… and the search, from the right
    add r12d, [rip + ar_w]
    lea r13, [rip + .Lb_refresh]
    cmp dword ptr [rip + ar_busy], 0
    je 1f
    lea r13, [rip + .Lb_refreshing]
1:  mov rdi, r13
    call label_w
    sub r12d, eax
    mov edi, ID_AR + 1
    mov esi, r12d
    mov edx, r15d
    mov rcx, r13
    xor r8d, r8d
    call btn
    test eax, UB_CLICK
    jz 2f
    mov byte ptr [rip + ar_error], 0
    call acpreg_refresh
2:  sub r12d, [rip + g_mt + 4*MI_8]
    lea rdi, [rip + .Lb_custom]
    call label_w
    sub r12d, eax
    mov edi, ID_AR + 2
    mov esi, r12d
    mov edx, r15d
    lea rcx, [rip + .Lb_custom]
    xor r8d, r8d
    call btn
    test eax, UB_CLICK
    jz 3f
    call acp_agent_ask
3:  sub r12d, [rip + g_mt + 4*MI_8]
    mov edi, 280
    call sc
    sub r12d, eax
    mov r13d, eax
    mov dword ptr [rip + ar_search + TF_id], ID_AR + 3
    xor r9d, r9d
    cmp dword ptr [rip + g_focus], FOCUS_ACPREG_SEARCH
    jne 4f
    mov r9d, 1
4:  lea rax, [rip + .Lph_search]
    push rax
    push rax
    lea rdi, [rip + ar_search]
    mov esi, r12d
    mov edx, r15d
    mov ecx, r13d
    M r8d, MI_32
    call ui_textfield
    add rsp, 16
    test eax, UB_PRESS
    jz 5f
    mov dword ptr [rip + g_focus], FOCUS_ACPREG_SEARCH
    mov dword ptr [rip + g_dirty], 1
5:  mov edi, [rip + ar_x]       # the title and the subtitle, left of them
    mov esi, [rip + ar_y]
    mov edx, r12d
    sub edx, [rip + g_mt + 4*MI_16]
    sub edx, edi
    jns 51f
    xor edx, edx
51: M ecx, MI_64
    call gfx_clip_push
    lea rdi, [rip + g_face_big]
    lea rsi, [rip + .Lt_title]
    COLOR edx, T_FG
    M ecx, MI_40
    call text_line
    call subtitle
    call gfx_clip_pop
    M eax, MI_12
    add [rip + ar_y], eax
    call draw_filters
    M eax, MI_32
    add eax, [rip + g_mt + 4*MI_16]
    add [rip + ar_y], eax
    mov eax, [rip + ar_y]       # a line across under them
    mov [rsp + 16], eax
    mov edi, [rsp]
    mov esi, eax
    mov edx, [rsp + 8]
    mov ecx, 1
    COLOR r8d, T_BORDER
    call gfx_fill
    inc dword ptr [rsp + 16]    # the panes' top
    mov eax, [rip + ar_x]       # the list: 470 wide at the column's left
    mov [rsp + 20], eax
    mov eax, [rip + ar_w]
    mov [rsp + 48], eax
    mov edi, 470
    call sc
    mov [rsp + 24], eax
    mov ecx, [rsp + 20]
    add ecx, eax
    mov [rsp + 52], ecx         # the line between them
    add ecx, [rip + g_mt + 4*MI_32]
    mov [rsp + 28], ecx         # the details: the rest
    mov eax, [rsp + 20]
    add eax, [rsp + 48]
    sub eax, ecx
    mov ecx, 1
    cmp eax, ecx
    cmovl eax, ecx
    mov [rsp + 32], eax
    mov eax, [rsp + 4]
    add eax, [rsp + 12]
    sub eax, [rsp + 16]
    jns 6f
    xor eax, eax
6:  mov [rsp + 36], eax         # the panes' height
    mov edi, [rsp + 52]
    mov esi, [rsp + 16]
    mov edx, 1
    mov ecx, eax
    COLOR r8d, T_BORDER
    call gfx_fill
    call fix_sel
    mov edi, [rsp + 20]         # the list, scrolled by itself
    mov esi, [rsp + 16]
    mov edx, [rsp + 24]
    mov ecx, [rsp + 36]
    lea r8, [rip + ar_lscroll]
    lea r9, [rip + ar_list_h]
    call pane_scroll
    mov edi, [rsp + 20]
    mov esi, [rsp + 16]
    mov edx, [rsp + 24]
    mov ecx, [rsp + 36]
    call gfx_clip_push
    mov eax, [rsp + 20]
    mov [rip + ar_x], eax
    mov eax, [rsp + 24]
    mov [rip + ar_w], eax
    mov eax, [rsp + 16]
    sub eax, [rip + ar_lscroll]
    mov [rip + ar_y], eax
    mov [rsp + 40], eax
    call draw_rows
    mov eax, [rip + ar_y]
    sub eax, [rsp + 40]
    mov [rip + ar_list_h], eax
    call gfx_clip_pop
    mov rdi, [rip + ar_sel]     # the chosen one's details, scrolled by themselves
    test rdi, rdi
    jz 9f
    dec rdi
    call row_at
    test rax, rax
    jz 9f
    mov rbx, rax
    mov edi, [rsp + 28]
    mov esi, [rsp + 16]
    mov edx, [rsp + 32]
    mov ecx, [rsp + 36]
    lea r8, [rip + ar_scroll]
    lea r9, [rip + ar_content_h]
    call pane_scroll
    mov edi, [rsp + 28]
    mov esi, [rsp + 16]
    mov edx, [rsp + 32]
    mov ecx, [rsp + 36]
    call gfx_clip_push
    mov eax, [rsp + 28]
    mov [rip + ar_x], eax
    mov eax, [rsp + 32]
    mov [rip + ar_w], eax
    mov eax, [rsp + 16]
    add eax, [rip + g_mt + 4*MI_24]
    sub eax, [rip + ar_scroll]
    mov [rip + ar_y], eax
    mov [rsp + 40], eax
    mov rdi, rbx
    mov rsi, [rip + ar_sel]
    dec rsi
    call draw_pane
    mov eax, [rip + ar_y]
    add eax, [rip + g_mt + 4*MI_48]
    sub eax, [rsp + 40]
    mov [rip + ar_content_h], eax
    call gfx_clip_pop
9:  EPILOGUE

# ---------------- keys ----------------

# FN acpreg_field() -> the search field while it has the keyboard
FN acpreg_field
    lea rax, [rip + ar_search]
    ret

# FN acpreg_key(keysym, char, mods) -> eax 1 when handled: Esc clears the search, then gives the keys back;
#   Enter gives them back; the rest edits it
FN acpreg_key
    PROLOGUE
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    cmp r12d, KEY_ESCAPE
    jne 1f
    lea rdi, [rip + ar_search]
    call tf_text
    test rdx, rdx
    jz 2f
    lea rdi, [rip + ar_search]
    call tf_clear
    jmp 8f
1:  cmp r12d, KEY_RETURN
    je 2f
    cmp r12d, KEY_KP_ENTER
    jne 3f
2:  mov dword ptr [rip + g_focus], FOCUS_EDITOR
    jmp 8f
3:  lea rdi, [rip + ar_search]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call tf_key
    test eax, eax
    jz 9f
    mov dword ptr [rip + ar_scroll], 0
8:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
9:  EPILOGUE

# FN acpreg_busy() -> eax 1 while a fetch or a download runs
FN acpreg_busy
    mov eax, [rip + ar_busy]
    cmp qword ptr [rip + ar_irow], -1
    je 1f
    mov eax, 1
1:  ret

# ---------------- headless commands ----------------

# acp-registry: the page (the list)
c_page:
    PROLOGUE
    call cmd_acp_registry
    mov qword ptr [rip + ar_detail], 0
    xor eax, eax
    EPILOGUE

# acp-registry-search TEXT
c_search:
    PROLOGUE
    mov rbx, rsi
    mov r12, rdx
    lea rdi, [rip + ar_search]
    mov rsi, rbx
    mov rdx, r12
    call tf_set
    mov dword ptr [rip + g_dirty], 1
    xor eax, eax
    EPILOGUE

# id_row(ptr, len) -> rax the index of the row of that id, -1 none
id_row:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    call ar_ensure
    xor ebx, ebx
1:  mov rdi, rbx
    call row_at
    test rax, rax
    jz 8f
    mov r14, rax
    RSTR r14, ARF_ID
    cmp rdx, r13
    jne 2f
    mov rdi, rax
    mov rsi, r12
    call memeq
    test eax, eax
    jnz 7f
2:  inc rbx
    jmp 1b
7:  mov rax, rbx
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# acp-registry-open ID: its details
c_open:
    PROLOGUE
    mov rdi, rsi
    mov rsi, rdx
    call id_row
    cmp rax, -1
    je 9f
    inc rax
    mov [rip + ar_detail], rax
    mov [rip + ar_sel], rax
    mov dword ptr [rip + ar_scroll], 0
    mov dword ptr [rip + g_dirty], 1
9:  xor eax, eax
    EPILOGUE

# acp-registry-add ID: its Add (Update, Retry)
c_add:
    PROLOGUE
    mov rdi, rsi
    mov rsi, rdx
    call id_row
    cmp rax, -1
    je 9f
    mov rdi, rax
    call acpreg_add
9:  xor eax, eax
    EPILOGUE

# acp-registry-refresh
c_refresh:
    PROLOGUE
    mov byte ptr [rip + ar_error], 0
    call acpreg_refresh
    xor eax, eax
    EPILOGUE

# acp-registry-filter GROUP VALUE: show all|added|not; runs any|npx|uvx|download; signin any|browser|terminal
c_filter:
    PROLOGUE
    mov rbx, rsi
    mov r12, rdx
    xor r13d, r13d              # the group's word ends at the blank
1:  cmp r13, r12
    jae 9f
    cmp byte ptr [rbx + r13], ' '
    je 2f
    inc r13
    jmp 1b
2:  xor r14d, r14d
3:  cmp r14d, 3
    jae 9f
    lea rax, [rip + filter_names]
    mov rdx, [rax + r14*8]
    mov rdi, rbx
    mov rsi, r13
    call str_eq_cstr
    test eax, eax
    jnz 4f
    inc r14d
    jmp 3b
4:  lea r15, [rbx + r13 + 1]    # the value
    mov rcx, r12
    sub rcx, r13
    dec rcx
    mov [rip + ar_vlen], rcx
    lea rax, [rip + filter_values]
    imul rcx, r14, 8 * 5
    lea r13, [rax + rcx]
    xor ebx, ebx
5:  mov rdx, [r13 + rbx*8]
    test rdx, rdx
    jz 9f
    mov rdi, r15
    mov rsi, [rip + ar_vlen]
    call str_eq_cstr
    test eax, eax
    jnz 6f
    inc ebx
    jmp 5b
6:  lea rax, [rip + filter_state]
    mov rax, [rax + r14*8]
    mov [rax], ebx
    mov dword ptr [rip + g_dirty], 1
9:  xor eax, eax
    EPILOGUE

# print-acp-registry: the registry's state, a line per agent (id, how it runs, added or not, its state, the
#   filters' verdict, sign-in, capabilities, command), then what the last frame drew
c_print:
    mov [rip + ar_dout], rdi
    PROLOGUE
    call ar_ensure
    mov rdi, [rip + ar_dout]
    lea rsi, [rip + .Ld_registry]
    call sb_push_cstr
    mov rdi, [rip + ar_dout]
    mov rsi, [rip + ar_rows + VEC_len]
    call sb_push_u64
    mov rdi, [rip + ar_dout]
    lea rsi, [rip + .Ld_busy]
    call sb_push_cstr
    mov rdi, [rip + ar_dout]
    call acpreg_busy
    lea esi, [rax + '0']
    mov rdi, [rip + ar_dout]
    call sb_push_byte
    mov rdi, [rip + ar_dout]
    lea rsi, [rip + .Ld_error]
    call sb_push_cstr
    mov rdi, [rip + ar_dout]
    lea rsi, [rip + ar_error]
    call sb_push_cstr
    mov rdi, [rip + ar_dout]
    mov esi, 10
    call sb_push_byte
    xor ebx, ebx
1:  mov rdi, rbx
    call row_at
    test rax, rax
    jz 8f
    mov r12, rax
    inc rbx
    mov rdi, [rip + ar_dout]
    lea rsi, [rip + .Ld_agent]
    call sb_push_cstr
    RSTR r12, ARF_ID
    mov rdi, [rip + ar_dout]
    mov rsi, rax
    call sb_push
    mov rdi, [rip + ar_dout]
    lea rsi, [rip + .Ld_runs]
    call sb_push_cstr
    mov rdi, r12
    call kind_word
    mov rdi, [rip + ar_dout]
    mov rsi, rax
    call sb_push_cstr
    mov rdi, r12
    call agent_of
    lea rsi, [rip + .Ld_added]
    cmp rax, -1
    jne 2f
    lea rsi, [rip + .Ld_not_added]
2:  mov rdi, [rip + ar_dout]
    call sb_push_cstr
    mov rdi, r12
    call update_of
    test eax, eax
    jz 3f
    mov rdi, [rip + ar_dout]
    lea rsi, [rip + .Ld_update]
    call sb_push_cstr
3:  mov eax, [r12 + AR_state]
    lea rcx, [rip + state_words]
    mov rsi, [rcx + rax*8]
    mov rdi, [rip + ar_dout]
    call sb_push_cstr
    mov rdi, r12
    call shown
    lea rsi, [rip + .Ld_shown]
    test eax, eax
    jnz 4f
    lea rsi, [rip + .Ld_hidden]
4:  mov rdi, [rip + ar_dout]
    call sb_push_cstr
    mov rdi, [rip + ar_dout]
    lea rsi, [rip + .Ld_signin]
    call sb_push_cstr
    RSTR r12, ARF_AUTHM
    mov rdi, [rip + ar_dout]
    mov rsi, rax
    call sb_push
    mov rdi, [rip + ar_dout]
    lea rsi, [rip + .Ld_caps]
    call sb_push_cstr
    mov rdi, [rip + ar_dout]
    mov esi, [r12 + AR_caps]
    call push_int
    mov rdi, [rip + ar_dout]
    lea rsi, [rip + .Ld_cmd]
    call sb_push_cstr
    RSTR r12, ARF_CMD
    mov rdi, [rip + ar_dout]
    mov rsi, rax
    call sb_push
    mov rdi, [rip + ar_dout]
    mov esi, 10
    call sb_push_byte
    jmp 1b
8:  mov rdi, [rip + ar_dout]
    mov rsi, [rip + ar_dump + SB_ptr]
    mov rdx, [rip + ar_dump + SB_len]
    call sb_push
    xor eax, eax
    EPILOGUE

.section .rodata
.Lenv_state: .asciz "XDG_STATE_HOME"
.Le_auto_reg: .asciz "the ACP registry could not be read ("
.Lt_auto_reg: .asciz "Reading the agent registry"
.Lt_auto_down: .asciz "Downloading"
.Lt_auto_verify: .asciz "Verifying"
.Lt_auto_of: .asciz " / "
.Lt_auto_mb: .asciz " MB"
.Lenv_home: .asciz "HOME"
.Llocal_state: .asciz "/.local/state"
.Lslash_flint: .asciz "/flint/"
.Lslash_agents: .asciz "/.flint/agents"
.Lcache_reg: .asciz "acp-registry.json"
.Lcache_mx: .asciz "acp-matrix.json"
.Lenv_reg: .asciz "FLINT_ACP_REGISTRY"
.Lenv_mx: .asciz "FLINT_ACP_MATRIX"
.Lurl_reg: .asciz "https://cdn.agentclientprotocol.com/registry/v1/latest/registry.json"
.Lurl_mx: .asciz "https://raw.githubusercontent.com/agentclientprotocol/registry/main/.protocol-matrix/latest.json"
.Lk_agents: .asciz "agents"
.Lk_id: .asciz "id"
.Lk_name: .asciz "name"
.Lk_version: .asciz "version"
.Lk_description: .asciz "description"
.Lk_authors: .asciz "authors"
.Lk_license: .asciz "license"
.Lk_repository: .asciz "repository"
.Lk_website: .asciz "website"
.Lk_distribution: .asciz "distribution"
.Lk_npx: .asciz "npx"
.Lk_uvx: .asciz "uvx"
.Lk_binary: .asciz "binary"
.Lk_package: .asciz "package"
.Lk_args: .asciz "args"
.Lk_env: .asciz "env"
.Lk_archive: .asciz "archive"
.Lk_sha256: .asciz "sha256"
.Lk_cmd: .asciz "cmd"
.Lk_date: .asciz "date"
.Lk_initialize: .asciz "initialize"
.Lk_status: .asciz "status"
.Lk_capabilities: .asciz "capabilities"
.Lk_auth: .asciz "authMethods"
.Lk_load: .asciz "loadSession"
.Lk_list: .asciz "sessionList"
.Lk_fork: .asciz "sessionFork"
.Lk_resume: .asciz "sessionResume"
.Lk_model: .asciz "setModel"
.ifdef WINDOWS
.Lplatform: .asciz "windows-x86_64"
.Lcurl_exe: .asciz "curl.exe"
.Lw_fssl: .asciz "-fsSL"
.Lw_o: .asciz "-o"
.endif
.ifdef MACOS
.Lplatform: .asciz "darwin-aarch64"
.endif
.ifndef WINDOWS
.ifndef MACOS
.Lplatform: .asciz "linux-x86_64"
.endif
.endif
.Lsuccess: .asciz "success"
.Lagent: .asciz "agent"
.Lbrowser: .asciz "browser"
.Lterminal: .asciz "terminal"
.Lcomma: .asciz ", "
.Lnpx_y: .asciz "npx -y "
.Luvx: .asciz "uvx "
.Lenv_word: .asciz "env "
.Lsh: .asciz "/bin/sh"
.Ldash_c: .asciz "-c"
.Lsh_name: .asciz "flint-acp-registry"
.Lsh_name_i: .asciz "flint-acp-install"
.Le_start: .asciz "the download did not start"
.Le_fetch: .asciz "the download failed"
.Le_istart: .asciz "the download did not start"
.Le_install: .asciz "the download failed"
.Ls_at: .asciz " at="
.Ls_button: .asciz "button"
.Ls_entry: .asciz "entry"
.Ls_state: .asciz "state"
.Ls_fact: .asciz "fact "
.Ls_sub: .asciz "subtitle"
.Ls_view_list: .asciz "view=list"
.Ls_view_detail: .asciz "view=detail"
.Ls_view_split: .asciz "view=split"
.Ls_selected: .asciz "selected"
.Ls_entry_sel: .asciz "entry chosen"
.Ls_card: .asciz "card"
.Lcard_runs: .asciz "HOW FLINT RUNS IT"
.Lcard_works: .asciz "WORKS WITH FLINT"
.Lcard_signin: .asciz "SIGN-IN"
.Lcard_once: .asciz "ONCE ADDED"
.Lcolon_sp: .asciz ": "
.Lsep: .asciz " \302\267 "
.Lsp: .asciz " "
.Lgap: .asciz "  "
.Lyes_mark: .asciz "\342\234\223 "
.Lno_mark: .asciz "\342\234\227 "
.Lt_title: .asciz "Add an agent"
.Lt_getting: .asciz "Getting the ACP registry\342\200\246"
.Lt_none: .asciz "No registry yet: Refresh gets it from agentclientprotocol.com"
.Lt_from: .asciz "From the ACP registry \302\267 "
.Lt_agents: .asciz " agents"
.Lt_checking: .asciz " \302\267 checking\342\200\246"
.Lt_checked: .asciz " \302\267 checked "
.Lt_now: .asciz "just now"
.Lt_min: .asciz " min ago"
.Lt_h: .asciz " h ago"
.Lt_added_tail: .asciz " added"
.Lt_couldnt: .asciz " \302\267 couldn't refresh: "
.Lt_no_match: .asciz "No agent matches the search and filters."
.Lt_added: .asciz "\342\234\223 Added"
.Lt_not_here: .asciz "Not for this system"
.Lt_verifying: .asciz "Verifying\342\200\246"
.Lt_downloading: .asciz "Downloading"
.Lt_of: .asciz " / "
.Lt_mb: .asciz " MB"
.Lt_published: .asciz "Published by "
.Lt_folder: .asciz "~/.flint/agents/"
.Lt_sha_tail: .asciz "\342\200\246, checked before it runs"
.Lt_unchecked: .asciz "Not in the registry's nightly check"
.Lt_starts: .asciz "\342\234\223 starts  "
.Lt_no_start: .asciz "\342\234\227 did not start  "
.Lt_sign_unknown: .asciz "Not known"
.Lt_sign_browser: .asciz "In the browser"
.Lt_sign_terminal: .asciz "In a terminal"
.Lt_sign_both: .asciz "In the browser or a terminal"
.Lt_once1: .asciz "joins New \342\226\276 in the agents panel as acp."
.Lt_once2: .asciz " in your config"
.Lc_resume: .asciz "resume"
.Lc_list: .asciz "session list"
.Lc_fork: .asciz "fork"
.Lc_model: .asciz "choose model"
.Lf_runs: .asciz "Runs with"
.Lf_command: .asciz "Command"
.Lf_archive: .asciz "Archive"
.Lf_sha: .asciz "sha256"
.Lf_works: .asciz "Works with flint"
.Lf_checked: .asciz "Checked"
.Lf_signin: .asciz "Sign-in"
.Lf_once: .asciz "Once added"
.Lb_refresh: .asciz "Refresh"
.Lb_refreshing: .asciz "Refreshing\342\200\246"
.Lb_custom: .asciz "Custom command\342\200\246"
.Lb_back: .asciz "\342\200\271 All agents"
.Lb_add: .asciz "Add"
.Lb_update: .asciz "Update"
.Lb_retry: .asciz "Retry"
.Lb_repo: .asciz "Open the repository"
.Lph_search: .asciz "Search agents"
.Lw_npx: .asciz "npx"
.Lw_uvx: .asciz "uvx"
.Lw_download: .asciz "download"
.Lw_none: .asciz "not for this system"
.Lw_all: .asciz "All"
.Lw_added: .asciz "Added"
.Lw_not_added: .asciz "Not added"
.Lw_any_runs: .asciz "Any way"
.Lw_dl_c: .asciz "Download"
.Lw_any_sign: .asciz "Any sign-in"
.Lw_browser_c: .asciz "Browser"
.Lw_terminal_c: .asciz "Terminal"
.Lv_all: .asciz "all"
.Lv_added: .asciz "added"
.Lv_not: .asciz "not"
.Lv_any: .asciz "any"
.Lv_npx: .asciz "npx"
.Lv_uvx: .asciz "uvx"
.Lv_download: .asciz "download"
.Lg_show: .asciz "show"
.Lft_show: .asciz "Show: "
.Lft_runs: .asciz "Runs: "
.Lft_signin: .asciz "Sign-in: "
.Lg_runs: .asciz "runs"
.Lg_signin: .asciz "signin"
.Ls_idle: .asciz ""
.Ls_down: .asciz " downloading"
.Ls_verify: .asciz " verifying"
.Ls_failed: .asciz " failed"
.Ld_registry: .asciz "registry agents="
.Ld_busy: .asciz " busy="
.Ld_error: .asciz " error="
.Ld_agent: .asciz "agent "
.Ld_runs: .asciz " runs="
.Ld_added: .asciz " added"
.Ld_not_added: .asciz " add"
.Ld_update: .asciz " update"
.Ld_shown: .asciz " shown"
.Ld_hidden: .asciz " hidden"
.Ld_signin: .asciz " signin="
.Ld_caps: .asciz " caps="
.Ld_cmd: .asciz " cmd="
.Lc_page: .asciz "acp-registry"
.Lc_search: .asciz "acp-registry-search"
.Lc_open: .asciz "acp-registry-open"
.Lc_add: .asciz "acp-registry-add"
.Lc_refresh: .asciz "acp-registry-refresh"
.Lc_filter: .asciz "acp-registry-filter"
.Lc_print: .asciz "print-acp-registry"
.p2align 3
row_keys:
    .quad .Lk_id, ARF_ID, .Lk_name, ARF_NAME, .Lk_version, ARF_VER, .Lk_description, ARF_DESC
    .quad .Lk_license, ARF_LIC, .Lk_repository, ARF_REPO, .Lk_website, ARF_WEB, 0, 0
cap_keys:
    .quad .Lk_load, ARC_LOAD, .Lk_list, ARC_LIST, .Lk_fork, ARC_FORK, .Lk_resume, ARC_RESUME
    .quad .Lk_model, ARC_MODEL, 0, 0
search_fields: .long ARF_NAME, ARF_DESC, ARF_ID
.p2align 3
kind_words: .quad .Lw_none, .Lw_npx, .Lw_uvx, .Lw_download
state_words: .quad .Ls_idle, .Ls_down, .Ls_verify, .Ls_failed
filter_groups:
    .quad .Lw_all, .Lw_added, .Lw_not_added, 0, 0
    .quad .Lw_any_runs, .Lw_npx, .Lw_uvx, .Lw_dl_c, 0
    .quad .Lw_any_sign, .Lw_browser_c, .Lw_terminal_c, 0, 0
filter_values:
    .quad .Lv_all, .Lv_added, .Lv_not, 0, 0
    .quad .Lv_any, .Lv_npx, .Lv_uvx, .Lv_download, 0
    .quad .Lv_any, .Lbrowser, .Lterminal, 0, 0
filter_names: .quad .Lg_show, .Lg_runs, .Lg_signin
filter_titles: .quad .Lft_show, .Lft_runs, .Lft_signin
card_titles: .quad .Lcard_runs, .Lcard_works, .Lcard_signin, .Lcard_once
filter_state: .quad ar_show, ar_runs, ar_sign
badge_colors: .long 0xff7fc8d8, 0xffe3c780, 0xffe0a07a, 0xffa7b4e8, 0xff8fb5f0, 0xffa8d08d, 0xffc9a7e8, 0xffe59190
.p2align 3
.globl acpreg_ctl
acpreg_ctl:
    .quad .Lc_page, c_page, .Lc_search, c_search, .Lc_open, c_open, .Lc_add, c_add
    .quad .Lc_refresh, c_refresh, .Lc_filter, c_filter, .Lc_print, c_print
    .quad 0, 0
# the fetch: the registry replaces the cache (or the job fails); the matrix too when it comes. Last line "ok"
fetch_script:
    .ascii "set -u; reg=$1 mx=$2 out=$3 mout=$4\n"
    .ascii "proto=; case $reg in https:*) proto='--proto =https --proto-redir =https' ;; esac\n"
    .ascii "fail() { rm -f \"$out.tmp\" \"$mout.tmp\"; echo \"$1\"; exit 1; }\n"
    .ascii "command -v curl >/dev/null 2>&1 || fail 'needs curl'\n"
    .ascii "curl -fsSL $proto --max-time 60 --max-filesize 8388608 -o \"$out.tmp\" \"$reg\" || fail 'the registry could not be downloaded'\n"
    .ascii "mv -f \"$out.tmp\" \"$out\" || fail 'the registry cannot be kept'\n"
    .ascii "if curl -fsSL $proto --max-time 60 --max-filesize 16777216 -o \"$mout.tmp\" \"$mx\"; then mv -f \"$mout.tmp\" \"$mout\"; else rm -f \"$mout.tmp\"; fi\n"
    .asciz "echo ok\n"
# a download: its size, "got N" twice a second while curl runs, the sha256 checked, unpacked into DEST
install_script:
    .ascii "set -u; url=$1 sha=$2 dest=$3 tmp=$3.part\n"
    .ascii "proto=; case $url in https:*) proto='--proto =https --proto-redir =https' ;; esac\n"
    .ascii "fail() { rm -rf \"$tmp\" \"$tmp.d\"; echo \"$1\"; exit 1; }\n"
    .ascii "command -v curl >/dev/null 2>&1 || fail 'needs curl'\n"
    .ascii "mkdir -p \"$(dirname \"$dest\")\" || fail 'the folder cannot be made'\n"
    .ascii "total=$(curl -sIL $proto --max-time 20 \"$url\" 2>/dev/null | tr -d '\\r' | awk 'tolower($1) == \"content-length:\" { n = $2 } END { print n + 0 }')\n"
    .ascii "echo \"total $total\"\n"
    .ascii "curl -fsSL $proto --max-time 1800 -o \"$tmp\" \"$url\" & pid=$!\n"
    .ascii "while kill -0 $pid 2>/dev/null; do n=$(wc -c < \"$tmp\" 2>/dev/null | tr -d ' '); echo \"got ${n:-0}\"; sleep 0.5; done\n"
    .ascii "wait $pid || fail 'the download failed'\n"
    .ascii "echo verify\n"
    .ascii "if command -v sha256sum >/dev/null 2>&1; then have=$(sha256sum \"$tmp\"); else have=$(shasum -a 256 \"$tmp\"); fi\n"
    .ascii "have=${have%% *}\n"
    .ascii "[ -n \"$sha\" ] && [ \"$have\" = \"$sha\" ] || fail 'the download does not match its sha256'\n"
    .ascii "rm -rf \"$tmp.d\"; mkdir -p \"$tmp.d\" || fail 'the archive cannot be unpacked'\n"
    .ascii "case $url in *.zip) unzip -q \"$tmp\" -d \"$tmp.d\" ;; *) tar -xf \"$tmp\" -C \"$tmp.d\" ;; esac || fail 'the archive cannot be unpacked'\n"
    .ascii "rm -rf \"$dest\" && mv \"$tmp.d\" \"$dest\" && rm -f \"$tmp\" || fail 'the agent cannot be kept'\n"
    .asciz "echo ok\n"
