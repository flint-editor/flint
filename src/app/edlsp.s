# The language tools of the editor's MCP server (edmcp.s): what flint's language extensions know about the code
# at a place, as text for an agent, never shown in the editor: goToDefinition, goToTypeDefinition,
# findImplementations, findReferences, hover and documentSymbols.
#
# A file that no tab holds is loaded as a hidden document: no tab, no view, but extensions are told it is
# open (ce_ext_doc_at's list after the custom editors': hdoc_at; extproto's doc_by_id: hdoc_by_id), so they
# can answer about it; it goes 30 s after its last question (extensions hear it closed). A tab's document of
# the same file is used instead when there is one.
#
# A question goes to every running provider of its kind whose patterns match the file (as langfeat.s asks
# them), tracked by query.s under the kind's limits (an expired request answers as an error); the tool answers
# (MCP_LATER) when every provider did. When none runs yet but one is starting for the file, it waits up to
# 10 s for it. Positions: lines and columns from 1, columns in characters.
#
#   edlsp_tool fns (MT): t_def, t_typedef, t_impl, t_refs, t_hover, t_symbols
#   edlsp_reply(ext, id, ok, body, len) -> eax 1 when it was one of these (langfeat's chain)
#   edlsp_part(ext, id, body, len) -> rax records, -1 broken, -2 not one of these
#   edlsp_tick(), edlsp_timeout() -> ms; edlsp_ext_gone(ext)
#   hdoc_at(i) -> DOC* or 0; hdoc_by_id(id) -> DOC* or 0; hdoc_dump(sb) (print-edmcp)
.include "flint.inc"

.equ EQ_MAX, 8                  # questions at once
.equ EQR_MAX, 8                 # providers asked by one
.equ HD_IDLE, 30000
.equ WAIT_START, 10000
.equ K_DEF, 0
.equ K_TYPEDEF, 1
.equ K_IMPL, 2
.equ K_REFS, 3
.equ K_HOVER, 4
.equ K_SYMS, 5
.equ OUT_MAX, 262144            # an answer's text at most

STRUCT
F EQ_token, 8           # 0: free
F EQ_kind, 4
F EQ_n, 4               # requests out
F EQ_doc, 8
F EQ_wait, 8            # waiting for a provider to start until then, 0 asked
F EQ_reqs, 16 * EQR_MAX # ext, id
F EQ_line, SB_SIZE      # the request line (asked again after a wait)
F EQ_out, SB_SIZE
F EQ_count, 8
ENDSTRUCT EQ_SIZE

STRUCT
F HD_doc, 8
F HD_used, 8
ENDSTRUCT HD_SIZE

.bss
.p2align 3
eqs: .zero EQ_SIZE * EQ_MAX
hdocs: .zero VEC_SIZE
tsb: .zero SB_SIZE

.text

# ---------------- hidden documents ----------------

# tab_doc(path cstr) -> rax the document a tab holds for it, or 0
tab_doc:
    PROLOGUE
    mov r12, rdi
    xor ebx, ebx
1:  cmp rbx, [rip + g_tabs + VEC_len]
    jae 8f
    imul rax, rbx, TAB_SIZE
    add rax, [rip + g_tabs + VEC_ptr]
    inc rbx
    cmp qword ptr [rax + TAB_kind], TAB_DOC
    jne 1b
    mov r13, [rax + TAB_doc]
    test r13, r13
    jz 1b
    mov rdi, [r13 + DOC_path]
    test rdi, rdi
    jz 1b
    mov rsi, r12
    call strcmp_eq
    test eax, eax
    jz 1b
    mov rax, r13
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# hdoc_get(path cstr) -> rax a document of the file (a tab's, else a hidden one, loaded now), or 0 when it
#   cannot be read as text
hdoc_get:
    PROLOGUE
    mov r12, rdi
    call tab_doc
    test rax, rax
    jnz 9f
    xor ebx, ebx
1:  cmp rbx, [rip + hdocs + VEC_len]
    jae 3f
    imul r13, rbx, HD_SIZE
    add r13, [rip + hdocs + VEC_ptr]
    inc rbx
    mov rax, [r13 + HD_doc]
    mov rdi, [rax + DOC_path]
    mov rsi, r12
    call strcmp_eq
    test eax, eax
    jz 1b
    call time_ms
    mov [r13 + HD_used], rax
    mov rax, [r13 + HD_doc]
    EPILOGUE
3:  mov rdi, r12
    call vfs_type
    cmp eax, 0x8000
    jne 8f
    call doc_new
    mov rbx, rax
    mov rdi, rbx
    mov rsi, r12
    call doc_load
    test rax, rax
    jnz 7f
    mov rdi, rbx
    call app_detect_lang
    lea rdi, [rip + hdocs]
    mov esi, HD_SIZE
    call vec_push
    mov r13, rax
    mov [r13 + HD_doc], rbx
    call time_ms
    mov [r13 + HD_used], rax
    mov rdi, rbx                # an extension for its language starts
    call ext_doc_opened
    mov dword ptr [rip + g_dirty], 1
    mov rax, rbx
    EPILOGUE
7:  mov rdi, rbx
    call doc_free
8:  xor eax, eax
9:  EPILOGUE

# FN hdoc_at(i) -> rax the i-th hidden document, or 0
FN hdoc_at
    xor eax, eax
    test rdi, rdi
    js 9f
    cmp rdi, [rip + hdocs + VEC_len]
    jae 9f
    imul rax, rdi, HD_SIZE
    add rax, [rip + hdocs + VEC_ptr]
    mov rax, [rax + HD_doc]
9:  ret

# FN hdoc_by_id(id) -> rax the hidden document with that id, or 0
FN hdoc_by_id
    xor ecx, ecx
1:  cmp rcx, [rip + hdocs + VEC_len]
    jae 8f
    imul rax, rcx, HD_SIZE
    add rax, [rip + hdocs + VEC_ptr]
    inc rcx
    mov rax, [rax + HD_doc]
    cmp [rax + DOC_id], rdi
    jne 1b
    ret
8:  xor eax, eax
    ret

# in_use(doc) -> eax 1 while a question waits on it
in_use:
    lea rcx, [rip + eqs]
    xor edx, edx
1:  cmp qword ptr [rcx + EQ_token], 0
    je 2f
    cmp [rcx + EQ_doc], rdi
    je 8f
2:  add rcx, EQ_SIZE
    inc edx
    cmp edx, EQ_MAX
    jb 1b
    xor eax, eax
    ret
8:  mov eax, 1
    ret

# hdocs_tidy(now): hidden documents unused for HD_IDLE, or whose file a tab holds now, go
hdocs_tidy:
    PROLOGUE
    mov r14, rdi
    xor ebx, ebx
1:  cmp rbx, [rip + hdocs + VEC_len]
    jae 9f
    imul r13, rbx, HD_SIZE
    add r13, [rip + hdocs + VEC_ptr]
    mov r12, [r13 + HD_doc]
    mov rdi, r12
    call in_use
    test eax, eax
    jnz 3f
    mov rdi, [r12 + DOC_path]
    call tab_doc
    test rax, rax
    jnz 2f
    mov rax, r14
    sub rax, [r13 + HD_used]
    cmp rax, HD_IDLE
    jb 3f
2:  mov rcx, [rip + hdocs + VEC_len]    # the last takes its place
    dec rcx
    mov [rip + hdocs + VEC_len], rcx
    imul rcx, rcx, HD_SIZE
    add rcx, [rip + hdocs + VEC_ptr]
    mov rax, [rcx]
    mov [r13], rax
    mov rax, [rcx + 8]
    mov [r13 + 8], rax
    mov rdi, r12
    call doc_free
    jmp 1b
3:  inc rbx
    jmp 1b
9:  EPILOGUE

# ---------------- questions ----------------

# kind tables
# provider(ext, kind, doc) -> eax 1 when the running extension answers that kind for the document
provider:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13, rdx
    call ext_is_visible
    test eax, eax
    jz 8f
    cmp dword ptr [rbx + EXT_status], ES_RUNNING
    jne 8f
    lea rax, [rip + k_feats]
    mov esi, [rax + r12*4]
    mov rdi, rbx
    call ext_feature
    test eax, eax
    jz 8f
    lea rax, [rip + k_pvs]
    mov rsi, [rax + r12*8]
    mov rdi, rbx
    call ext_pv
    test rax, rax
    jz 8f
    mov rdi, rax
    mov rsi, r13
    call extproto_matches
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# starting(doc) -> eax 1 when an extension that may answer about it is starting
starting:
    PROLOGUE
    mov r12, rdi
    xor ebx, ebx
1:  cmp rbx, [rip + g_exts + VEC_len]
    jae 8f
    imul r13, rbx, EXT_SIZE
    add r13, [rip + g_exts + VEC_ptr]
    inc rbx
    cmp dword ptr [r13 + EXT_status], ES_STARTING
    jne 1b
    mov rdi, r13
    mov rsi, r12
    call ext_activation_matches
    test eax, eax
    jz 1b
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# send(EQ*) -> eax requests sent: its line to every provider of its kind for its document
send:
    PROLOGUE
    mov rbx, rdi
    xor r12d, r12d
1:  cmp r12, [rip + g_exts + VEC_len]
    jae 9f
    imul r13, r12, EXT_SIZE
    add r13, [rip + g_exts + VEC_ptr]
    inc r12
    cmp dword ptr [rbx + EQ_n], EQR_MAX
    jae 9f
    mov rdi, r13
    mov esi, [rbx + EQ_kind]
    mov rdx, [rbx + EQ_doc]
    call provider
    test eax, eax
    jz 1b
    mov rdi, r13
    mov rsi, [rbx + EQ_doc]
    mov rdx, [rbx + EQ_line + SB_ptr]
    mov rcx, [rbx + EQ_line + SB_len]
    call extproto_host_send
    test rax, rax
    jz 1b
    mov r14, rax
    mov rdi, r13
    mov rsi, rax
    mov eax, [rbx + EQ_kind]
    lea rcx, [rip + k_pks]
    mov edx, [rcx + rax*4]
    mov ecx, QO_LANGFEAT
    call query_track
    mov eax, [rbx + EQ_n]
    shl rax, 4
    mov [rbx + EQ_reqs + rax], r13
    mov [rbx + EQ_reqs + rax + 8], r14
    inc dword ptr [rbx + EQ_n]
    jmp 1b
9:  mov eax, [rbx + EQ_n]
    EPILOGUE

# finish(EQ*): it answers with what came, and its slot is free
finish:
    PROLOGUE
    mov rbx, rdi
    mov r12, [rbx + EQ_token]
    test r12, r12
    jz 9f
    mov qword ptr [rbx + EQ_token], 0
    xor r13d, r13d              # the requests still out are withdrawn
1:  cmp r13d, [rbx + EQ_n]
    jae 2f
    mov rax, r13
    shl rax, 4
    mov rdi, [rbx + EQ_reqs + rax]
    mov rsi, [rbx + EQ_reqs + rax + 8]
    call query_withdraw
    inc r13d
    jmp 1b
2:  mov dword ptr [rbx + EQ_n], 0
    call time_ms                # its document was used now
    mov rcx, [rbx + EQ_doc]
    xor edx, edx
3:  cmp rdx, [rip + hdocs + VEC_len]
    jae 4f
    imul r8, rdx, HD_SIZE
    add r8, [rip + hdocs + VEC_ptr]
    inc rdx
    cmp [r8 + HD_doc], rcx
    jne 3b
    mov [r8 + HD_used], rax
4:  cmp qword ptr [rbx + EQ_out + SB_len], 0
    jne 5f
    lea rdi, [rbx + EQ_out]
    lea rsi, [rip + .Lm_none]
    call sb_push_cstr
5:  mov rdi, r12
    lea rsi, [rbx + EQ_out]
    xor edx, edx
    call mcp_later_done
9:  EPILOGUE

# ask(args, out, token, kind) -> eax MCP_*: the tools' common part
ask:
    PROLOGUE 32
    mov rbx, rdi
    mov r12, rsi
    mov [rsp], rdx
    mov [rsp + 8], ecx
    test rbx, rbx
    jz .La_path
    mov rdi, rbx
    lea rsi, [rip + .Lk_path]
    call json_get
    mov rdi, rax
    call json_str
    test rax, rax
    jz .La_path
    cmp byte ptr [rax], '/'
    jne .La_path
    mov [rsp + 16], rax
    mov rdi, rax
    call hdoc_get
    test rax, rax
    jz .La_read
    mov r13, rax                # the document
    lea r14, [rip + eqs]        # a free slot
    xor ecx, ecx
1:  cmp qword ptr [r14 + EQ_token], 0
    je 2f
    add r14, EQ_SIZE
    inc ecx
    cmp ecx, EQ_MAX
    jb 1b
    jmp .La_busy
2:  mov rdi, r13
    call doc_sync_grammar
    lea rdi, [r14 + EQ_line]    # VERB DOC VERSION LINE COL invoked -
    call sb_clear
    mov eax, [rsp + 8]
    lea rcx, [rip + k_verbs]
    mov rsi, [rcx + rax*8]
    lea rdi, [r14 + EQ_line]
    call sb_push_cstr
    lea rdi, [r14 + EQ_line]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [r14 + EQ_line]
    mov rsi, [r13 + DOC_id]
    call sb_push_u64
    lea rdi, [r14 + EQ_line]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [r14 + EQ_line]
    mov rsi, [r13 + DOC_version]
    call sb_push_u64
    mov r15d, 1                 # the line and column (symbols: the start)
    mov dword ptr [rsp + 24], 1
    cmp dword ptr [rsp + 8], K_SYMS
    je 5f
    mov rdi, rbx
    lea rsi, [rip + .Lk_line]
    call json_get
    test rax, rax
    jz .La_pos
    mov rdi, rax
    call json_int
    test rax, rax
    jle .La_pos
    cmp rax, [r13 + DOC_nlines]
    ja .La_pos
    mov r15, rax
    mov rdi, rbx
    lea rsi, [rip + .Lk_col]
    call json_get
    test rax, rax
    jz .La_pos
    mov rdi, rax
    call json_int
    test rax, rax
    jle .La_pos
    mov rdi, r13                # characters to bytes in the line
    lea rsi, [r15 - 1]
    mov rdx, rax
    call char_col
    mov [rsp + 24], eax
5:  lea rdi, [r14 + EQ_line]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [r14 + EQ_line]
    mov rsi, r15
    call sb_push_u64
    lea rdi, [r14 + EQ_line]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [r14 + EQ_line]
    mov esi, [rsp + 24]
    call sb_push_u64
    lea rdi, [r14 + EQ_line]
    lea rsi, [rip + .Linvoked]
    call sb_push_cstr
    mov rax, [rsp]
    mov [r14 + EQ_token], rax
    mov eax, [rsp + 8]
    mov [r14 + EQ_kind], eax
    mov [r14 + EQ_doc], r13
    mov dword ptr [r14 + EQ_n], 0
    mov qword ptr [r14 + EQ_wait], 0
    mov qword ptr [r14 + EQ_count], 0
    lea rdi, [r14 + EQ_out]
    call sb_clear
    mov rdi, r14
    call send
    test eax, eax
    jnz 7f
    mov rdi, r13                # nobody yet: one starting for it is waited for
    call starting
    test eax, eax
    jz 6f
    call time_ms
    add rax, WAIT_START
    mov [r14 + EQ_wait], rax
7:  mov eax, MCP_LATER
    EPILOGUE
6:  mov qword ptr [r14 + EQ_token], 0
    mov rdi, r12
    lea rsi, [rip + .Lm_noprov]
    call sb_push_cstr
    mov eax, [rsp + 8]
    lea rcx, [rip + k_verbs]
    mov rsi, [rcx + rax*8]
    mov rdi, r12
    call sb_push_cstr
    mov rdi, r12
    lea rsi, [rip + .Lm_noprov2]
    call sb_push_cstr
    mov eax, MCP_OK
    EPILOGUE
.La_path:
    lea rsi, [rip + .Lm_path]
    jmp .La_err
.La_read:
    mov rdi, r12
    lea rsi, [rip + .Lm_read]
    call sb_push_cstr
    mov rsi, [rsp + 16]
    jmp .La_err
.La_busy:
    lea rsi, [rip + .Lm_busy]
    jmp .La_err
.La_pos:
    lea rsi, [rip + .Lm_pos]
.La_err:
    mov rdi, r12
    call sb_push_cstr
    mov eax, MCP_ERROR
    EPILOGUE

# char_col(doc, line from 0, col in characters from 1) -> eax the byte column from 1 (past the line's end:
#   its end)
char_col:
    PROLOGUE
    mov r12, rdx
    call doc_line_text
    mov rbx, rax
    mov r13, rdx                # its bytes
    xor ecx, ecx                # bytes
    dec r12                     # characters to pass
1:  test r12, r12
    jz 8f
    cmp rcx, r13
    jae 8f
    inc rcx
2:  cmp rcx, r13                # continuation bytes belong to the character
    jae 3f
    movzx eax, byte ptr [rbx + rcx]
    and eax, 0xc0
    cmp eax, 0x80
    jne 3f
    inc rcx
    jmp 2b
3:  dec r12
    jmp 1b
8:  lea eax, [rcx + 1]
    EPILOGUE

t_def:
    mov ecx, K_DEF
    jmp ask
t_typedef:
    mov ecx, K_TYPEDEF
    jmp ask
t_impl:
    mov ecx, K_IMPL
    jmp ask
t_refs:
    mov ecx, K_REFS
    jmp ask
t_hover:
    mov ecx, K_HOVER
    jmp ask
t_symbols:
    mov ecx, K_SYMS
    jmp ask
.globl t_def, t_typedef, t_impl, t_refs, t_hover, t_symbols

# ---------------- answers ----------------

# slot_of(ext, id) -> rax its EQ, rdx the request's index; rax 0 when it is none of these
slot_of:
    lea rax, [rip + eqs]
    xor r8d, r8d
1:  cmp qword ptr [rax + EQ_token], 0
    je 4f
    xor edx, edx
2:  cmp edx, [rax + EQ_n]
    jae 4f
    mov rcx, rdx
    shl rcx, 4
    cmp [rax + EQ_reqs + rcx], rdi
    jne 3f
    cmp [rax + EQ_reqs + rcx + 8], rsi
    je 9f
3:  inc edx
    jmp 2b
4:  add rax, EQ_SIZE
    inc r8d
    cmp r8d, EQ_MAX
    jb 1b
    xor eax, eax
9:  ret

# drop_req(EQ*, i): that request's record goes (the last takes its place)
drop_req:
    mov ecx, [rdi + EQ_n]
    dec ecx
    mov [rdi + EQ_n], ecx
    shl rcx, 4
    shl rsi, 4
    mov rax, [rdi + EQ_reqs + rcx]
    mov [rdi + EQ_reqs + rsi], rax
    mov rax, [rdi + EQ_reqs + rcx + 8]
    mov [rdi + EQ_reqs + rsi + 8], rax
    ret

# FN edlsp_reply(ext, id, ok, body, len) -> eax 1 when it answered one of these questions
FN edlsp_reply
    PROLOGUE
    mov r12d, edx
    mov r13, rcx
    mov r14, r8
    call slot_of
    test rax, rax
    jz 8f
    mov rbx, rax
    mov rdi, rbx
    mov rsi, rdx
    call drop_req
    test r12d, r12d
    jz 1f
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r14
    call take
1:  cmp dword ptr [rbx + EQ_n], 0
    jne 7f
    mov rdi, rbx
    call finish
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN edlsp_part(ext, id, body, len) -> rax records taken, -1 broken, -2 not one of these
FN edlsp_part
    PROLOGUE
    mov r12, rdx
    mov r13, rcx
    call slot_of
    test rax, rax
    jz 8f
    mov rdi, rax
    mov rsi, r12
    mov rdx, r13
    call take
    EPILOGUE
8:  mov rax, -2
    EPILOGUE

# take(EQ*, body, len) -> rax records, -1 broken: an answer or a part as lines onto its text
take:
    PROLOGUE
    mov rbx, rdi
    cmp qword ptr [rbx + EQ_out + SB_len], OUT_MAX
    ja 7f
    mov eax, [rbx + EQ_kind]
    cmp eax, K_HOVER
    je 1f
    cmp eax, K_SYMS
    je 2f
    call take_locs
    EPILOGUE
1:  call take_hover
    EPILOGUE
2:  call take_syms
    EPILOGUE
7:  xor eax, eax
    EPILOGUE

# take_locs(): (rbx EQ*, rsi body, rdx len) "PATH:L:C  PREVIEW" a location
take_locs:
    PROLOGUE 32
    mov rdi, rsi
    mov rsi, rdx
    mov edx, 10000
    call lf_head
    test rax, rax
    js 8f
    mov r15, rax
    mov qword ptr [rsp + 24], 0
1:  test r15, r15
    jz 6f
    dec r15
    call ps_line
    test eax, eax
    jz 8f
    call lf_four
    test eax, eax
    jz 8f
    call ps_num                 # PATH_LEN
    test edx, edx
    jz 8f
    test rax, rax
    jz 8f
    cmp rax, 4096
    ja 8f
    mov r12, rax
    call ps_num                 # TEXT_LEN
    test edx, edx
    jz 8f
    mov r13, rax
    call ps_eol
    test eax, eax
    jz 8f
    mov rdi, r12
    call lf_take
    test rax, rax
    jz 8f
    mov r14, rax
    mov rdi, r13
    call lf_take
    mov [rsp], rax
    inc qword ptr [rsp + 24]
    cmp qword ptr [rbx + EQ_out + SB_len], OUT_MAX
    ja 1b
    lea rdi, [rbx + EQ_out]
    mov rsi, r14
    mov rdx, r12
    call sb_push
    call push_lc
    test r13, r13
    jz 2f
    lea rdi, [rbx + EQ_out]
    lea rsi, [rip + .Lgap]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rsp]
    mov rdx, r13
    call push_line
2:  lea rdi, [rbx + EQ_out]
    mov esi, 10
    call sb_push_byte
    jmp 1b
6:  mov rax, [rsp + 24]
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# push_lc(): (rbx EQ*) ":L:C" of lf_tmp4's start
push_lc:
    PROLOGUE
    lea rdi, [rbx + EQ_out]
    mov esi, ':'
    call sb_push_byte
    lea rcx, [rip + lf_tmp4]
    mov esi, [rcx]
    lea rdi, [rbx + EQ_out]
    call sb_push_u64
    lea rdi, [rbx + EQ_out]
    mov esi, ':'
    call sb_push_byte
    lea rcx, [rip + lf_tmp4]
    mov esi, [rcx + 4]
    lea rdi, [rbx + EQ_out]
    call sb_push_u64
    EPILOGUE

# push_line(EQ*, ptr, len): the text on one line (line breaks and tabs as spaces, blanks at its ends left out)
push_line:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
1:  test r13, r13               # leading blanks
    jz 9f
    movzx eax, byte ptr [r12]
    cmp eax, ' '
    ja 2f
    inc r12
    dec r13
    jmp 1b
2:  test r13, r13               # trailing
    jz 9f
    movzx eax, byte ptr [r12 + r13 - 1]
    cmp eax, ' '
    ja 3f
    dec r13
    jmp 2b
3:  xor r14d, r14d
4:  cmp r14, r13
    jae 9f
    movzx esi, byte ptr [r12 + r14]
    inc r14
    cmp esi, 10
    je 5f
    cmp esi, 13
    je 5f
    cmp esi, 9
    jne 6f
5:  mov esi, ' '
6:  lea rdi, [rbx + EQ_out]
    call sb_push_byte
    jmp 4b
9:  EPILOGUE

# take_syms(): (rbx EQ*, rsi body, rdx len) "  "×depth + "NAME  KIND  L:C  DETAIL" a symbol
take_syms:
    PROLOGUE 48
    mov rdi, rsi
    mov rsi, rdx
    mov edx, 10000
    call lf_head
    test rax, rax
    js 8f
    mov r15, rax
    mov qword ptr [rsp + 40], 0
1:  test r15, r15
    jz 6f
    dec r15
    call ps_line
    test eax, eax
    jz 8f
    call lf_four
    test eax, eax
    jz 8f
    call ps_word                # KIND
    test rdx, rdx
    jz 8f
    mov [rsp], rax
    mov [rsp + 8], rdx
    call ps_num                 # DEPTH
    test edx, edx
    jz 8f
    cmp rax, 40
    jbe 11f
    mov eax, 40
11: mov [rsp + 16], rax
    call ps_num                 # NAME_LEN
    test edx, edx
    jz 8f
    test rax, rax
    jz 8f
    cmp rax, 1000
    ja 8f
    mov r12, rax
    call ps_num                 # DETAIL_LEN
    test edx, edx
    jz 8f
    cmp rax, 1000
    ja 8f
    mov r13, rax
    call ps_eol
    test eax, eax
    jz 8f
    mov rdi, r12
    call lf_take
    test rax, rax
    jz 8f
    mov r14, rax
    mov rdi, r13
    call lf_take
    mov [rsp + 24], rax
    inc qword ptr [rsp + 40]
    cmp qword ptr [rbx + EQ_out + SB_len], OUT_MAX
    ja 1b
2:  cmp qword ptr [rsp + 16], 0
    je 3f
    dec qword ptr [rsp + 16]
    lea rdi, [rbx + EQ_out]
    lea rsi, [rip + .Lgap]
    call sb_push_cstr
    jmp 2b
3:  lea rdi, [rbx + EQ_out]
    mov rsi, r14
    mov rdx, r12
    call sb_push
    lea rdi, [rbx + EQ_out]
    lea rsi, [rip + .Lgap]
    call sb_push_cstr
    lea rdi, [rbx + EQ_out]
    mov rsi, [rsp]
    mov rdx, [rsp + 8]
    call sb_push
    lea rdi, [rbx + EQ_out]
    lea rsi, [rip + .Lgap]
    call sb_push_cstr
    lea rdi, [rbx + EQ_out]     # L:C
    lea rcx, [rip + lf_tmp4]
    mov esi, [rcx]
    call sb_push_u64
    lea rdi, [rbx + EQ_out]
    mov esi, ':'
    call sb_push_byte
    lea rcx, [rip + lf_tmp4]
    mov esi, [rcx + 4]
    lea rdi, [rbx + EQ_out]
    call sb_push_u64
    test r13, r13
    jz 4f
    lea rdi, [rbx + EQ_out]
    lea rsi, [rip + .Lgap]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rsp + 24]
    mov rdx, r13
    call push_line
4:  lea rdi, [rbx + EQ_out]
    mov esi, 10
    call sb_push_byte
    jmp 1b
6:  mov rax, [rsp + 40]
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# take_hover(): (rbx EQ*, rsi body, rdx len) "L1 C1 L2 C2" LF + text: the text, a rule between providers'
take_hover:
    PROLOGUE
    mov r12, rsi
    mov r13, rdx
    test r13, r13
    jz 8f
    mov rdi, r12                # past the range's line
    mov rsi, r13
    lea rdx, [rip + .Llf]
    mov ecx, 1
    call str_find
    test rax, rax
    js 8f
    lea r12, [r12 + rax + 1]
    sub r13, rax
    dec r13
    jz 8f
    cmp qword ptr [rbx + EQ_out + SB_len], 0
    je 1f
    lea rdi, [rbx + EQ_out]
    lea rsi, [rip + .Lrule]
    call sb_push_cstr
1:  lea rdi, [rbx + EQ_out]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# ---------------- the loop ----------------

# FN edlsp_tick(): questions waiting for a provider to start ask again (or give up); idle hidden documents go
FN edlsp_tick
    PROLOGUE
    call time_ms
    mov r15, rax
    lea rbx, [rip + eqs]
    xor r12d, r12d
1:  cmp qword ptr [rbx + EQ_token], 0
    je 3f
    mov rax, [rbx + EQ_wait]
    test rax, rax
    jz 3f
    mov rdi, rbx
    call send
    test eax, eax
    jz 2f
    mov qword ptr [rbx + EQ_wait], 0
    jmp 3f
2:  cmp r15, [rbx + EQ_wait]
    jb 3f
    mov rdi, rbx                # gave up
    call finish
3:  add rbx, EQ_SIZE
    inc r12d
    cmp r12d, EQ_MAX
    jb 1b
    cmp qword ptr [rip + hdocs + VEC_len], 0
    je 9f
    mov rdi, r15
    call hdocs_tidy
9:  EPILOGUE

# FN edlsp_timeout() -> eax 200 while a question waits for a start, 1000 while hidden documents are open, else -1
FN edlsp_timeout
    lea rcx, [rip + eqs]
    xor edx, edx
1:  cmp qword ptr [rcx + EQ_token], 0
    je 2f
    cmp qword ptr [rcx + EQ_wait], 0
    jne 7f
2:  add rcx, EQ_SIZE
    inc edx
    cmp edx, EQ_MAX
    jb 1b
    mov eax, -1
    cmp qword ptr [rip + hdocs + VEC_len], 0
    je 9f
    mov eax, 1000
9:  ret
7:  mov eax, 200
    ret

# FN edlsp_ext_gone(ext): its requests go; a question left with none answers
FN edlsp_ext_gone
    PROLOGUE
    mov r12, rdi
    lea rbx, [rip + eqs]
    xor r13d, r13d
1:  cmp qword ptr [rbx + EQ_token], 0
    je 5f
    xor r14d, r14d
    mov r15d, [rbx + EQ_n]
    test r15d, r15d
    jz 5f
2:  cmp r14d, [rbx + EQ_n]
    jae 4f
    mov rax, r14
    shl rax, 4
    cmp [rbx + EQ_reqs + rax], r12
    jne 3f
    mov rdi, rbx
    mov rsi, r14
    call drop_req
    jmp 2b
3:  inc r14d
    jmp 2b
4:  cmp dword ptr [rbx + EQ_n], 0
    jne 5f
    cmp qword ptr [rbx + EQ_wait], 0
    jne 5f
    mov rdi, rbx
    call finish
5:  add rbx, EQ_SIZE
    inc r13d
    cmp r13d, EQ_MAX
    jb 1b
    EPILOGUE

# FN hdoc_dump(sb): " hidden=N" (print-edmcp)
FN hdoc_dump
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + .Ld_hidden]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + hdocs + VEC_len]
    call sb_push_u64
    EPILOGUE

.section .rodata
.p2align 3
k_verbs: .quad .Lv_def, .Lv_typedef, .Lv_impl, .Lv_refs, .Lv_hover, .Lv_syms
k_pvs: .quad EXT_pv_definition, EXT_pv_type_definition, EXT_pv_implementation, EXT_pv_references, EXT_pv_hover, EXT_pv_symbols
k_feats: .long FEAT_DEFINITION, FEAT_NAVIGATION, FEAT_NAVIGATION, FEAT_REFERENCES, FEAT_HOVER_QUERY, FEAT_SYMBOLS
k_pks: .long PK_DEFINITION, PK_TYPEDEF, PK_IMPLEMENTATION, PK_REFERENCES, PK_HOVER, PK_SYMBOLS
.Lv_def: .asciz "definition"
.Lv_typedef: .asciz "type-definition"
.Lv_impl: .asciz "implementation"
.Lv_refs: .asciz "references"
.Lv_hover: .asciz "hover-query"
.Lv_syms: .asciz "symbols"
.Linvoked: .asciz " invoked -"
.Lk_path: .asciz "filePath"
.Lk_line: .asciz "line"
.Lk_col: .asciz "character"
.Lgap: .asciz "  "
.Llf: .asciz "\n"
.Lrule: .asciz "\n---\n"
.Lm_none: .asciz "No results."
.Lm_noprov: .asciz "No language extension in flint answers "
.Lm_noprov2: .asciz " for this file."
.Lm_path: .asciz "filePath must be an absolute path."
.Lm_read: .asciz "Cannot read as text: "
.Lm_busy: .asciz "Too many language questions at once; ask again."
.Lm_pos: .asciz "line and character (from 1) must be inside the file."
.Ld_hidden: .asciz " hidden="
