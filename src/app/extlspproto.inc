# language servers (feature lsp-servers): an extension's list for the Language Servers page.
# Included in extproto.s for its parsed fields and reply builders; the rows live in lspsrv.s.
.text

# ID lsp-servers LEN + rows (feature lsp-servers)
h_lsp_servers:
    PROLOGUE
    mov edi, LSK_SERVERS
    call lspsrv_kind
    mov esi, FEAT_LSP_SERVERS
.Lhls_list:
    mov rdi, [rip + cur]
    call ext_feature
    test eax, eax
    jnz 1f
    mov rdi, [rip + cur_id]
    lea rsi, [rip + .Le_unknown]
    call reply_error
    jmp 9f
1:  mov rdi, [rip + cur]
    mov rsi, [rip + body_ptr]
    mov rdx, [rip + body_len]
    call lspsrv_set
    test rax, rax
    jnz 2f
    mov rdi, [rip + cur_id]
    call reply_ok
    jmp 9f
2:  mov rdi, [rip + cur_id]
    mov rsi, rax
    call reply_error
9:  EPILOGUE

# ID lsp-catalog LEN + tag and rows (feature lsp-servers)
h_lsp_catalog:
    PROLOGUE
    mov edi, LSK_SERVERS
    call lspsrv_kind
    mov esi, FEAT_LSP_SERVERS
.Lhlc_cat:
    mov rdi, [rip + cur]
    call ext_feature
    test eax, eax
    jnz 1f
    mov rdi, [rip + cur_id]
    lea rsi, [rip + .Le_unknown]
    call reply_error
    jmp 9f
1:  mov rdi, [rip + cur]
    mov rsi, [rip + body_ptr]
    mov rdx, [rip + body_len]
    call lspsrv_set_catalog
    test rax, rax
    jnz 2f
    mov rdi, [rip + cur_id]
    call reply_ok
    jmp 9f
2:  mov rdi, [rip + cur_id]
    mov rsi, rax
    call reply_error
9:  EPILOGUE

# ID dap-adapters LEN + rows, ID dap-catalog LEN + tag and entries (feature dap-adapters): the
# same for the Debug Adapters page
h_dap_adapters:
    PROLOGUE
    mov edi, LSK_ADAPTERS
    call lspsrv_kind
    mov esi, FEAT_DAP_ADAPTERS
    jmp .Lhls_list
h_dap_catalog:
    PROLOGUE
    mov edi, LSK_ADAPTERS
    call lspsrv_kind
    mov esi, FEAT_DAP_ADAPTERS
    jmp .Lhlc_cat

# ID code-tools LEN + rows, ID code-tools-catalog LEN + tag and entries (feature code-tools): the
# same for the Formatters & Linters page
h_code_tools:
    PROLOGUE
    mov edi, LSK_TOOLS
    call lspsrv_kind
    mov esi, FEAT_CODE_TOOLS
    jmp .Lhls_list
h_code_tools_catalog:
    PROLOGUE
    mov edi, LSK_TOOLS
    call lspsrv_kind
    mov esi, FEAT_CODE_TOOLS
    jmp .Lhlc_cat

.section .rodata
.Lv_code_tools: .asciz "code-tools"
.Lv_code_tools_catalog: .asciz "code-tools-catalog"
.Lv_dap_adapters: .asciz "dap-adapters"
.Lv_dap_catalog: .asciz "dap-catalog"
.Lv_lsp_servers: .asciz "lsp-servers"
.Lv_lsp_catalog: .asciz "lsp-catalog"
.text
