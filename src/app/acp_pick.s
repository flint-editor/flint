# The agent picker (a "+" menu like other editors' agent panels): the ACP agents the config names, the one new
# threads are of checked, then "Add NAME" for each well-known agent the config lacks (its command line goes
# into [agents] acp.NAME, it is picked and a thread of it starts), then "Open settings file". With no agent
# set up the panel's empty list says so and its button opens this picker; with agents it is "New thread".
#
#   acp_new_thread()            "+": a new thread of the picked agent when the config names one agent, else
#                               the picker (none, or more than one to choose from)
#   acp_pick_menu()             the picker opens at the pointer after this frame
#   acp_pick_frame()            after a frame: the picker that waits opens (acp_mcp_frame calls it)
#   acp_new_label() -> rax      the "+" button's label: the picked agent's name, "Set up an agent" with none
#   acp_empty_cta(x, y, w)      the empty list's button under its text: "New thread" or "Set up an agent"; either opens the picker
#   acp_preset_add(i) -> eax 1  well-known agent i into the config, picked (acp-preset)
#   acp_pick_dump(sb)           print-acp-pick: "agents=N pick=NAME|-" then "preset NAME on|off" a line each
.include "flint.inc"

.equ PICK_MAX, 16               # agents listed at most (their handlers)
.equ NPRESET, 16
.equ ID_ACPK, 0x7b0000

.bss
.p2align 3
items: .zero 16 * (PICK_MAX + NPRESET + 8)
labs: .zero 4096
labs_n: .quad 0
lab_start: .quad 0
items_n: .quad 0
pend: .long 0
pick_at: .long 0, 0, 0          # x, y under the New button that opens the picker, and 1 while they hold
icons: .zero 4 * (PICK_MAX + NPRESET + 8)  # each item's icon (ctx_menu_icons)
next_icon: .long 0               # the next item's
.p2align 3
hints: .zero 8 * (PICK_MAX + NPRESET + 8)  # each item's text at its right (ctx_menu_hints)
next_hint: .quad 0
pick_env: .quad 0               # the user's environment, for finding the well-known agents' programs
tf_name: .zero TF_SIZE           # the Add an agent dialog's fields
tf_cmd: .zero TF_SIZE
tf_env: .zero TF_SIZE           # Add MCP server: its environment variables, NAME=value a line each
dlg_url: .long 0                # Add MCP server: 0 stdio (a command and its arguments), 1 a URL
asb: .zero SB_SIZE
dlg_err: .quad 0
dlg_mcp: .quad 0                # 1: the dialog adds an MCP server, not an agent

.text

# FN acp_new_thread(): "+" in the list or the status bar
FN acp_new_thread
    PROLOGUE
    call acp_agent_count
    cmp rax, 1
    jne 1f
    mov qword ptr [rip + acp_pick], 0
    call agtab_cmd_new
    EPILOGUE
1:  call acp_pick_menu
    EPILOGUE

# FN acp_local_setup(): "Local model…": Settings in front, showing the local model's settings
FN acp_local_setup
    lea rdi, [rip + .Lset_local]
    mov esi, 12
    jmp settings_open_search

# pick_term(): the picker's "Terminal": a terminal thread (acp_store.s)
pick_term:
    sub rsp, 8
    call acp_term_new
    add rsp, 8
    ret

# FN acp_open_settings(): the Settings tab in front, showing the [agents] settings
FN acp_open_settings
    lea rdi, [rip + .Lset_q]
    mov esi, 7
    jmp settings_open_search

# FN acp_pick_menu()
FN acp_pick_menu
    mov dword ptr [rip + pend], 1
    mov dword ptr [rip + g_dirty], 1
    ret

# FN acp_new_label() -> rax cstr
FN acp_new_label
    PROLOGUE
    call acp_agent_count
    cmp rax, 1
    jbe 0f
    lea rax, [rip + .Lnew]      # several: the picker chooses
    EPILOGUE
0:  mov rdi, [rip + acp_pick]
    call acp_agent_at
    test rax, rax
    jnz 1f
    xor edi, edi
    call acp_agent_at
    test rax, rax
    jz 8f
1:  mov rdi, [rax + ACA_name]
    call acp_agent_title
    EPILOGUE
8:  lea rax, [rip + .Lsetup]
    EPILOGUE

# lab(cstr): text onto the label being made; lab_done() -> rax the label
lab:
    mov rcx, [rip + labs_n]
    lea rdx, [rip + labs]
1:  movzx eax, byte ptr [rdi]
    test eax, eax
    jz 2f
    cmp rcx, 4094
    jae 2f
    mov [rdx + rcx], al
    inc rcx
    inc rdi
    jmp 1b
2:  mov [rip + labs_n], rcx
    ret
lab_done:
    mov rcx, [rip + labs_n]
    lea rdx, [rip + labs]
    mov byte ptr [rdx + rcx], 0
    inc rcx
    mov [rip + labs_n], rcx
    mov rax, [rip + lab_start]
    mov [rip + lab_start], rcx
    add rax, rdx
    ret

# item(label, handler): the menu's next item (handler 0: a line)
item:
    mov rax, [rip + items_n]
    cmp rax, PICK_MAX + NPRESET + 7
    jae 9f
    shl rax, 4
    lea rcx, [rip + items]
    mov [rcx + rax], rdi
    mov [rcx + rax + 8], rsi
    mov qword ptr [rcx + rax + 16], 0
    shr rax, 4
    mov edx, [rip + next_icon]
    lea rcx, [rip + icons]
    mov [rcx + rax*4], edx
    mov dword ptr [rip + next_icon], 0
    mov rdx, [rip + next_hint]
    lea rcx, [rip + hints]
    mov [rcx + rax*8], rdx
    mov qword ptr [rip + next_hint], 0
    inc qword ptr [rip + items_n]
9:  ret

# preset_here(preset) -> eax 1 when its program is found on the user's PATH: the command's first word, or
#   for an adapter fetched by npx the CLI it drives, which is the preset's config name (codex, gemini)
preset_here:
    PROLOGUE 64
    mov rbx, rdi
    mov rsi, [rbx + 16]
    mov rdi, [rbx]
    cmp dword ptr [rsi], 0x2078706e     # "npx "
    je 2f
    xor ecx, ecx
1:  movzx eax, byte ptr [rsi + rcx]
    test eax, eax
    jz 11f
    cmp eax, ' '
    je 11f
    cmp ecx, 62
    jae 11f
    mov [rsp + rcx], al
    inc ecx
    jmp 1b
11: mov byte ptr [rsp + rcx], 0
    mov rdi, rsp
2:  mov rsi, [rip + pick_env]
    call uproc_which
    test rax, rax
    jz 9f
    mov rdi, rax
    call mem_free
    mov eax, 1
9:  EPILOGUE

# FN acp_pick_frame()
FN acp_pick_frame
    PROLOGUE
    cmp dword ptr [rip + pend], 0
    je 9f
    mov dword ptr [rip + pend], 0
    mov qword ptr [rip + labs_n], 0
    mov qword ptr [rip + lab_start], 0
    mov qword ptr [rip + items_n], 0
    lea rdi, [rip + .Lh_start]  # ---- "START A THREAD WITH": the agents the config names, then a terminal
    mov esi, 1
    call item
    xor ebx, ebx
1:  cmp rbx, PICK_MAX
    jae 3f
    mov rdi, rbx
    call acp_agent_at
    test rax, rax
    jz 3f
    mov r12, rax
    mov rdi, [r12 + ACA_name]   # its mark (the provider's, by its name or command)
    mov rsi, [r12 + ACA_cmd]
    call acp_icon_of
    mov [rip + next_icon], eax
    mov rax, [r12 + ACA_cmd]    # flint's own agent for a local model: the model's name at its right
    cmp byte ptr [rax], ':'
    jne 20f
    mov rax, [rip + cfg_local_model]
    mov [rip + next_hint], rax
20: cmp rbx, [rip + acp_pick]   # the one new threads are of: a check at its right
    jne 2f
    lea rax, [rip + .Lcheck]
    mov [rip + next_hint], rax
2:  mov rdi, [r12 + ACA_name]   # (by its title: "Claude Agent")
    call acp_agent_title
    mov rdi, rax
    lea rcx, [rip + pick_handlers]
    mov rsi, [rcx + rbx*8]
    call item
    inc rbx
    jmp 1b
3:  mov dword ptr [rip + next_icon], (IC_TERMINAL + 1) | (T_FG << 16)   # a terminal thread (acp_term.s): a
    mov rax, [rip + cfg_agents_term_cmd]    #   shell in the panel, the command the config names at its right
    cmp byte ptr [rax], 0
    je 32f
    mov [rip + next_hint], rax
32: lea rdi, [rip + .Lterminal]
    lea rsi, [rip + pick_term]
    call item
    call acp_agent_count        # a session an agent knows and flint does not show yet (acp_list.s)
    test rax, rax
    jz 30f
    mov dword ptr [rip + next_icon], (IC_REFRESH + 1) | (T_MUTED << 16)
    lea rdi, [rip + .Lresume]
    lea rsi, [rip + acp_list_menu_ask]
    call item
30: lea rdi, [rip + .Lline]      # ---- "ADD AN AGENT": the well-known ones the config lacks, any command
    xor esi, esi
    call item
    xor edi, edi                # the well-known ones whose program is on this machine: the rest are a
    xor esi, esi                #   click away, under More agents
    xor edx, edx
    call uproc_env_make
    mov [rip + pick_env], rax
    xor r13d, r13d              # 1 once the heading is in
    xor r12d, r12d
4:  cmp r12, NPRESET
    jae 6f
    imul r15, r12, 24
    lea rax, [rip + presets]
    add r15, rax
    mov rdi, [r15]
    call acp_agent_named
    test rax, rax
    jnz 5f
    mov rdi, r15
    call preset_here
    test eax, eax
    jz 5f
    test r13d, r13d
    jnz 40f
    mov r13d, 1
    lea rdi, [rip + .Lh_add]
    mov esi, 1
    call item
40:
    mov rdi, [r15]
    mov rsi, [r15 + 16]
    call acp_icon_of
    mov [rip + next_icon], eax
    mov rax, [r15 + 16]         # fetched by npx on first use: say so
    cmp dword ptr [rax], 0x2078706e     # "npx "
    jne 41f
    lea rax, [rip + .Lnpx]
    mov [rip + next_hint], rax
41: mov rdi, [r15 + 8]
    lea rcx, [rip + add_handlers]
    mov rsi, [rcx + r12*8]
    call item
5:  inc r12
    jmp 4b
6:  call acp_local_on           # a model behind an OpenAI-compatible API (acp_local.s): its three settings
    test eax, eax
    jnz 60f
    mov dword ptr [rip + next_icon], (IC_SPARK + 1) | (T_MUTED << 16)
    lea rdi, [rip + .Llocal_add]
    lea rsi, [rip + acp_local_setup]
    call item
60: mov dword ptr [rip + next_icon], (IC_SEARCH + 1) | (T_ACCENT << 16)
    lea rdi, [rip + .La_others]      # the ACP registry's other agents (acpreg.s)
    lea rsi, [rip + cmd_acp_registry]
    call item
    mov dword ptr [rip + next_icon], (IC_PLUS + 1) | (T_MUTED << 16)
    lea rdi, [rip + .Lcustom]
    lea rsi, [rip + acp_agent_ask]
    call item
    lea rdi, [rip + .Lline]
    xor esi, esi
    call item
    mov dword ptr [rip + next_icon], (IC_GEAR + 1) | (T_MUTED << 16)
    lea rdi, [rip + .Lsettings]
    lea rsi, [rip + acp_open_settings]
    call item
    lea rdi, [rip + items]
    mov esi, [rip + g_mx]
    mov edx, [rip + g_my]
    cmp dword ptr [rip + pick_at + 8], 0
    je 7f
    mov esi, [rip + pick_at]
    mov edx, [rip + pick_at + 4]
7:  mov dword ptr [rip + pick_at + 8], 0
    call ctx_menu_open
    lea rdi, [rip + icons]
    call ctx_menu_icons
    lea rdi, [rip + hints]
    call ctx_menu_hints
9:  EPILOGUE

# FN acp_agent_ask(): "Add an agent", a dialog over the panel: what an agent is, its name and its command
#   line, Cancel and "Add and start" (acp_agent_add_done with "NAME = COMMAND")
FN acp_agent_ask
    PROLOGUE
    mov dword ptr [rip + dlg_mcp], 0
    jmp 1f
# FN acp_mcp_dialog(): "Add MCP server", the same dialog: its name and its command line or URL, Cancel and
#   "Add server" (acp_mcp_add_done with "NAME = VALUE")
.globl acp_mcp_dialog
acp_mcp_dialog:
    PROLOGUE
    mov dword ptr [rip + dlg_mcp], 1
1:  mov dword ptr [rip + dlg_url], 0
    lea rdi, [rip + tf_name]
    call tf_clear
    lea rdi, [rip + tf_cmd]
    call tf_clear
    lea rdi, [rip + tf_env]
    call tf_clear
    xor edi, edi
    lea rsi, [rip + .Ldlg_name]
    lea rdx, [rip + .Ldlg_title]
    cmp dword ptr [rip + dlg_mcp], 0
    je 2f
    lea rsi, [rip + .Lmcp_name]
    lea rdx, [rip + .Lmcp_title]
2:  lea rcx, [rip + add_ops]
    call agentdlg_open
    mov qword ptr [rip + dlg_err], 0
    call add_rows
    xor edi, edi                # the name's field has the keys
    call agentdlg_focus
    EPILOGUE

# add_rows(): the dialog's rows and buttons (dlg_err: an error under the command, or 0)
add_rows:
    PROLOGUE
    call agentdlg_begin
    cmp dword ptr [rip + dlg_mcp], 0
    jne 0f
    mov edi, DGK_TEXT
    mov esi, DGF_MUTED | DGF_SMALL
    xor edx, edx
    call agentdlg_row
    mov rdi, rax
    xor esi, esi
    lea rdx, [rip + .Ldlg_about]
    call agentdlg_ctext
0:  mov edi, DGK_FIELD          # Name
    xor esi, esi
    xor edx, edx
    call agentdlg_row
    mov rbx, rax
    lea rax, [rip + tf_name]
    mov [rbx + DGR_val], rax
    mov rdi, rbx
    xor esi, esi
    lea rdx, [rip + .Ldlg_lname]
    call agentdlg_ctext
    mov rdi, rbx
    mov esi, 1
    lea rdx, [rip + .Ldlg_pname]
    cmp dword ptr [rip + dlg_mcp], 0
    je 1f
    lea rdx, [rip + .Lmcp_pname]
1:  call agentdlg_ctext
    cmp dword ptr [rip + dlg_mcp], 0
    je 4f
    mov edi, DGK_TABS           # a server: stdio | URL
    xor esi, esi
    mov edx, 2
    call agentdlg_row
    mov rbx, rax
    mov eax, [rip + dlg_url]
    mov [rbx + DGR_val], rax
    mov rdi, rbx
    xor esi, esi
    lea rdx, [rip + .Lmcp_kinds]
    call agentdlg_ctext
4:  mov edi, DGK_FIELD          # Command (Enter adds it)
    xor esi, esi
    mov edx, 1
    call agentdlg_row
    mov rbx, rax
    lea rax, [rip + tf_cmd]
    mov [rbx + DGR_val], rax
    mov rdi, rbx
    xor esi, esi
    lea rdx, [rip + .Ldlg_lcmd]
    cmp dword ptr [rip + dlg_mcp], 0
    je 2f
    cmp dword ptr [rip + dlg_url], 0
    je 2f
    lea rdx, [rip + .Lmcp_lurl]
2:  call agentdlg_ctext
    mov rdi, rbx
    mov esi, 1
    lea rdx, [rip + .Ldlg_pcmd]
    cmp dword ptr [rip + dlg_mcp], 0
    je 3f
    lea rdx, [rip + .Lmcp_pcmd]
    cmp dword ptr [rip + dlg_url], 0
    je 3f
    lea rdx, [rip + .Lmcp_purl]
3:  call agentdlg_ctext
    mov rdx, [rip + dlg_err]
    test rdx, rdx
    jz 5f
    or dword ptr [rbx + DGR_flags], DGF_ERROR
    jmp 6f
5:  cmp dword ptr [rip + dlg_mcp], 0    # a stdio server: its arguments go after the command
    je 1f
    cmp dword ptr [rip + dlg_url], 0
    jne 7f
    lea rdx, [rip + .Lmcp_hargs]
6:  mov rdi, rbx
    mov esi, 2
    call agentdlg_ctext
7:  cmp dword ptr [rip + dlg_mcp], 0    # a server's environment variables (a URL server's as headers)
    je 1f
    mov edi, DGK_FIELD
    mov esi, DGF_MULTI | DGF_SECRETV
    xor edx, edx
    call agentdlg_row
    mov rbx, rax
    lea rax, [rip + tf_env]
    mov [rbx + DGR_val], rax
    mov rdi, rbx
    xor esi, esi
    lea rdx, [rip + .Lmcp_lenv]
    call agentdlg_ctext
    mov rdi, rbx
    mov esi, 1
    lea rdx, [rip + .Lmcp_penv]
    call agentdlg_ctext
    cmp dword ptr [rip + dlg_url], 0
    je 1f
    mov rdi, rbx
    mov esi, 2
    lea rdx, [rip + .Lmcp_henv]
    call agentdlg_ctext
1:  lea rdi, [rip + .Ldlg_cancel]
    mov esi, DA_CLOSE
    xor edx, edx
    call agentdlg_button
    lea rdi, [rip + .Ldlg_add]
    cmp dword ptr [rip + dlg_mcp], 0
    je 2f
    lea rdi, [rip + .Lmcp_add]
2:  mov esi, 1
    mov edx, DBF_PRIMARY
    call agentdlg_button
    EPILOGUE

# add_act(act, arg, DR*): 1 "Add and start" (or Enter in the command): both given, the agent is added and the
#   dialog closes; else it says what is missing
add_act:
    PROLOGUE
    cmp edi, 2                  # stdio | URL picked
    jne 0f
    mov [rip + dlg_url], esi
    mov qword ptr [rip + dlg_err], 0
    call add_rows
    EPILOGUE
0:  cmp edi, 1
    jne 9f
    lea rdi, [rip + tf_name]
    call tf_text
    test rdx, rdx
    jz 7f
    mov r12, rax
    mov r13, rdx
    lea rdi, [rip + tf_cmd]
    call tf_text
    test rdx, rdx
    jz 7f
    mov r14, rax
    mov r15, rdx
    cmp dword ptr [rip + dlg_mcp], 0
    je 5f
    mov rdi, r14                # a server: a URL is http(s), a command is not
    mov rsi, r15
    lea rdx, [rip + .Lmcp_http]
    mov ecx, 7
    call str_starts
    mov ebx, eax
    mov rdi, r14
    mov rsi, r15
    lea rdx, [rip + .Lmcp_https]
    mov ecx, 8
    call str_starts
    or ebx, eax
    lea rax, [rip + .Lmcp_badurl]
    cmp dword ptr [rip + dlg_url], 0
    je 4f
    test ebx, ebx
    jz 71f
    jmp 5f
4:  lea rax, [rip + .Lmcp_isurl]
    test ebx, ebx
    jnz 71f
5:  lea rdi, [rip + asb]        # "NAME = COMMAND", as the prompt took it
    call sb_clear
    lea rdi, [rip + asb]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rdi, [rip + asb]
    lea rsi, [rip + .Leq_sp]
    call sb_push_cstr
    lea rdi, [rip + asb]
    mov rsi, r14
    mov rdx, r15
    call sb_push
    call agentdlg_close
    mov rdi, [rip + asb + SB_ptr]
    mov rsi, [rip + asb + SB_len]
    cmp dword ptr [rip + dlg_mcp], 0
    je 6f
    call acp_mcp_add_done      # on for every thread; a thread turns it off by its own switch
    mov rdi, r12                # its environment variables
    mov rsi, r13
    call acp_mcp_named
    test eax, eax
    js 9f
    movsxd rbx, eax
    lea rdi, [rip + tf_env]
    call tf_text
    mov rdi, rbx
    mov rsi, rax
    call acp_mcp_set_env
    EPILOGUE
6:  call acp_agent_add_done
    EPILOGUE
7:  lea rax, [rip + .Ldlg_need]
    cmp dword ptr [rip + dlg_mcp], 0
    je 71f
    lea rax, [rip + .Lmcp_need]
71: mov [rip + dlg_err], rax
    call add_rows
9:  EPILOGUE
add_free:
    ret

# FN acp_agent_add_done(ptr, len) -> eax 1 added: the prompt's text: "NAME = COMMAND" (or "NAME COMMAND"): into the config,
#   picked, and a thread of it starts; a toast when it is neither
FN acp_agent_add_done
    PROLOGUE 16
    mov r12, rdi
    lea r13, [rdi + rsi]        # the end
1:  cmp r12, r13                # the name: to "=" or a blank
    jae 8f
    cmp byte ptr [r12], ' '
    jne 2f
    inc r12
    jmp 1b
2:  mov r14, r12
3:  cmp r14, r13
    jae 8f
    movzx eax, byte ptr [r14]
    cmp eax, '='
    je 4f
    cmp eax, ' '
    je 4f
    inc r14
    jmp 3b
4:  mov r15, r14                # the command: after blanks and one "="
5:  cmp r15, r13
    jae 8f
    movzx eax, byte ptr [r15]
    cmp eax, ' '
    je 51f
    cmp eax, '='
    jne 6f
51: inc r15
    jmp 5b
6:  mov rax, r14
    sub rax, r12
    jz 8f
    cmp rax, 60
    ja 8f
    mov rdi, r12                # one of that name already: it takes the command
    mov rsi, rax
    mov [rsp], rax
    xor ebx, ebx
61: mov rdi, rbx
    call acp_agent_at
    test rax, rax
    jz 7f
    mov rdx, [rax + ACA_name]
    mov rdi, r12
    mov rsi, [rsp]
    push rax
    push rax
    call str_eq_cstr
    pop rcx
    pop rcx
    test eax, eax
    jnz 62f
    inc rbx
    jmp 61b
62: mov [rsp + 8], rcx
    mov rdi, [rcx + ACA_cmd]
    call mem_free
    mov rcx, [rsp + 8]
    jmp 71f
7:  cmp rbx, 32
    jae 8f
    lea rdi, [rip + acp_agents]
    mov esi, ACA_SIZE
    call vec_push
    mov [rsp + 8], rax
    mov rdi, r12
    mov rsi, [rsp]
    call mem_dup
    mov rcx, [rsp + 8]
    mov [rcx + ACA_name], rax
71: mov rdi, r15
    mov rsi, r13
    sub rsi, r15
    call mem_dup
    mov rcx, [rsp + 8]
    mov [rcx + ACA_cmd], rax
    mov [rip + acp_pick], rbx
    call config_save
    call agtab_cmd_new
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  lea rdi, [rip + .Lbad]
    call app_toast
    xor eax, eax
    EPILOGUE

# FN acp_new_btn(right, y, h, left) -> eax its left edge: the list header's filled accent button, "+ New thread"
#   with one agent, "+ New ⌄" (the picker) with several; nothing with none (the empty list offers them)
FN acp_new_btn
    PROLOGUE 48
    mov [rsp], edi              # right
    mov [rsp + 4], esi          # y
    mov [rsp + 8], edx          # h
    mov [rsp + 12], ecx         # left
    call acp_agent_count
    mov [rsp + 16], eax
    mov eax, [rsp]
    cmp dword ptr [rsp + 16], 0
    je 9f
    lea r12, [rip + .Lnew_short]    # (the design: "+ New" and a chevron, with one agent as with several:
    mov dword ptr [rsp + 16], 2     #   the picker also adds an agent)
1:  mov rdi, r12
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    mov rsi, r12
    call text_width
    mov [rsp + 20], eax         # the label's width
    add eax, [rip + g_pmt + 4*MI_8]     # MI_8, the "+", MI_6, the label, MI_10 (and MI_4 + the chevron)
    add eax, [rip + g_pmt + 4*MI_14]
    add eax, [rip + g_pmt + 4*MI_6]
    add eax, [rip + g_pmt + 4*MI_10]
    cmp dword ptr [rsp + 16], 1
    je 2f
    add eax, [rip + g_pmt + 4*MI_4]
    add eax, [rip + g_pmt + 4*MI_12]
2:  mov [rsp + 24], eax         # w
    mov ecx, [rsp]
    sub ecx, eax
    cmp ecx, [rsp + 12]
    jge 3f
    mov eax, [rsp]              # no room
    jmp 9f
3:  mov [rsp + 28], ecx         # x
    mov edi, ID_ACPK + 8
    mov esi, ecx
    mov edx, [rsp + 4]
    mov ecx, [rsp + 24]
    mov r8d, [rsp + 8]
    call ui_hbtn
    mov [rsp + 32], eax
    COLOR r13d, T_ACCENT
    test dword ptr [rsp + 32], UB_HOVER
    jz 4f
    COLOR edi, T_ACCENT
    COLOR esi, T_FG
    mov edx, 48
    call color_mix
    mov r13d, eax
4:  mov edi, [rsp + 28]
    mov esi, [rsp + 4]
    mov edx, [rsp + 24]
    mov ecx, [rsp + 8]
    PM r8d, MI_RADIUS
    mov r9d, r13d
    call gfx_round_rect
    PM ecx, MI_14               # the "+"
    mov esi, [rsp + 28]
    add esi, [rip + g_pmt + 4*MI_8]
    mov edx, [rsp + 8]
    sub edx, ecx
    sar edx, 1
    add edx, [rsp + 4]
    mov edi, IC_PLUS
    COLOR r8d, T_ACCENT_FG
    call icon_draw
    mov rdi, [rip + ag_fsmall]  # the label
    mov esi, [rsp + 28]
    add esi, [rip + g_pmt + 4*MI_8]
    add esi, [rip + g_pmt + 4*MI_14]
    add esi, [rip + g_pmt + 4*MI_6]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 8]
    mov r8, r12
    COLOR r9d, T_ACCENT_FG
    call ui_text_c
    cmp dword ptr [rsp + 16], 1
    je 5f
    PM ecx, MI_12               # the chevron: it opens the picker
    mov esi, eax
    add esi, [rip + g_pmt + 4*MI_4]
    mov edx, [rsp + 8]
    sub edx, ecx
    sar edx, 1
    add edx, [rsp + 4]
    mov edi, IC_CHEV_D
    COLOR r8d, T_ACCENT_FG
    call icon_draw
5:  test dword ptr [rsp + 32], UB_CLICK
    jz 6f
    mov eax, [rsp]              # (the design: its picker opens under it, at its right edge)
    mov [rip + pick_at], eax
    mov eax, [rsp + 4]
    add eax, [rsp + 8]
    add eax, [rip + g_pmt + 4*MI_2]
    mov [rip + pick_at + 4], eax
    mov dword ptr [rip + pick_at + 8], 1
    call acp_pick_menu
6:  mov eax, [rsp + 28]
9:  EPILOGUE

# FN acp_empty_draw(x, y, w, h): the empty list, centred in its area. No agent: "Connect an agent", a card for each
#   well-known agent the config lacks (a click adds it and starts a thread), "Add another command…". Agents but
#   no thread: "No threads yet" and a New thread button
FN acp_empty_draw
    PROLOGUE 64
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    call acp_agent_count
    test rax, rax
    jnz .Led_b
    # ---- A: the height: tile 48, 16, title 20, 6, two lines of 18, 16, cards (40 + 6 each), 6, link 24
    xor ebx, ebx                # the cards: the well-known agents not named yet
    xor r12d, r12d
1:  cmp r12, NPRESET
    jae 2f
    imul rax, r12, 24
    lea rcx, [rip + presets]
    mov rdi, [rcx + rax]
    call acp_agent_named
    test rax, rax
    jnz 11f
    inc ebx
11: inc r12
    jmp 1b
2:  mov eax, [rip + g_pmt + 4*MI_48]  # the fixed part: tile, title, two lines, the link
    add eax, [rip + g_pmt + 4*MI_16]
    add eax, [rip + g_pmt + 4*MI_20]
    add eax, [rip + g_pmt + 4*MI_6]
    add eax, [rip + g_pmt + 4*MI_20]
    add eax, [rip + g_pmt + 4*MI_20]
    add eax, [rip + g_pmt + 4*MI_16]
    add eax, [rip + g_pmt + 4*MI_6]
    add eax, [rip + g_pmt + 4*MI_24]
    mov [rsp + 52], eax         # fixed height
    mov [rsp + 48], ebx         # the cards drawn: all of them when they fit
    mov dword ptr [rsp + 56], 0 # 1: the link is "More agents…" (the rest are in the agent menu)
    mov ecx, [rsp + 12]         # how many fit in the area, MI_24 kept above and below
    sub ecx, eax
    sub ecx, [rip + g_pmt + 4*MI_48]
    mov eax, [rip + g_pmt + 4*MI_40]
    add eax, [rip + g_pmt + 4*MI_6]
    mov r13d, eax               # a card and its gap
    xor eax, eax
    test ecx, ecx
    jle 21f
    mov eax, ecx
    xor edx, edx
    div r13d
21: cmp ebx, eax
    jbe 22f
    cmp eax, 1                  # at least one card
    jge 23f
    mov eax, 1
23: mov [rsp + 48], eax
    mov dword ptr [rsp + 56], 1
22: mov eax, [rsp + 48]
    imul eax, r13d
    add eax, [rsp + 52]
    call ed_top
    # the tile and its spark
    PM ecx, MI_48
    mov edi, [rsp + 8]
    sub edi, ecx
    sar edi, 1
    add edi, [rsp]
    mov [rsp + 20], edi
    mov esi, [rsp + 16]
    mov edx, ecx
    PM r8d, MI_12
    COLOR r9d, T_HOVER
    call gfx_round_rect
    PM ecx, MI_24
    PM eax, MI_48
    sub eax, ecx
    sar eax, 1
    mov esi, [rsp + 20]
    add esi, eax
    mov edx, [rsp + 16]
    add edx, eax
    mov edi, IC_SPARK
    COLOR r8d, T_ACCENT
    call icon_draw
    mov eax, [rip + g_pmt + 4*MI_48]
    add eax, [rip + g_pmt + 4*MI_16]
    add [rsp + 16], eax
    lea r9, [rip + .La_title]
    mov rdi, [rip + ag_fui]
    COLOR eax, T_FG
    PM r8d, MI_20
    call ed_line
    mov eax, [rip + g_pmt + 4*MI_6]
    add [rsp + 16], eax
    lea r9, [rip + .La_desc1]
    mov rdi, [rip + ag_fsmall]
    COLOR eax, T_MUTED
    PM r8d, MI_20
    call ed_line
    lea r9, [rip + .La_desc2]
    mov rdi, [rip + ag_fsmall]
    COLOR eax, T_MUTED
    PM r8d, MI_20
    call ed_line
    mov eax, [rip + g_pmt + 4*MI_16]
    add [rsp + 16], eax
    # the cards: as wide as the area less MI_32 a side, at most 320
    mov eax, [rsp + 8]
    sub eax, [rip + g_pmt + 4*MI_64]
    mov edi, 320
    call sc
    mov ecx, eax
    mov eax, [rsp + 8]
    sub eax, [rip + g_pmt + 4*MI_64]
    cmp eax, ecx
    cmovg eax, ecx
    mov [rsp + 24], eax         # card w
    mov ecx, [rsp + 8]
    sub ecx, eax
    sar ecx, 1
    add ecx, [rsp]
    mov [rsp + 20], ecx         # card x
    xor r12d, r12d
    mov dword ptr [rsp + 60], 0 # the cards drawn so far
3:  cmp r12, NPRESET
    jae 5f
    imul r15, r12, 24
    lea rax, [rip + presets]
    add r15, rax
    mov rdi, [r15]
    call acp_agent_named
    test rax, rax
    jnz 4f
    mov eax, [rsp + 60]
    cmp eax, [rsp + 48]
    jae 5f
    inc dword ptr [rsp + 60]
    mov rdi, r12
    call ed_card
    test eax, eax
    jz 41f
    mov rdi, r12
    call add_preset
41: mov eax, [rip + g_pmt + 4*MI_40]
    add eax, [rip + g_pmt + 4*MI_6]
    add [rsp + 16], eax
4:  inc r12
    jmp 3b
5:  mov eax, [rip + g_pmt + 4*MI_6]  # "Add another command…"
    add [rsp + 16], eax
    mov edi, ID_ACPK + 20
    mov esi, [rsp + 20]
    mov edx, [rsp + 16]
    mov ecx, [rsp + 24]
    PM r8d, MI_24
    call ui_hbtn
    mov [rsp + 28], eax
    lea r9, [rip + .La_others]  # the ACP registry's agents, a page of them (acpreg.s); Custom command is there too
51: mov rdi, [rip + ag_fsmall]
    COLOR eax, T_ACCENT
    PM r8d, MI_24
    call ed_line
    test dword ptr [rsp + 28], UB_CLICK
    jz 9f
    call cmd_acp_registry
    jmp 9f
.Led_b:
    # ---- B: a mark, "No threads yet", the New thread button and the panel's key under it.
    #   The box: MI_12 from the sides and the bottom (the footer's room is its own: nothing is counted yet),
    #   12 + a line of 20 + 22 + the row of 30 + 10 high
    xor eax, eax                # (no message box on the list: a New thread button under the words)
    mov [rsp + 36], eax         # box h
    mov ecx, [rsp + 4]
    add ecx, [rsp + 12]
    add ecx, [rip + g_pmt + 4*MI_40]
    sub ecx, [rip + g_pmt + 4*MI_12]
    sub ecx, eax
    mov [rsp + 32], ecx         # box y
    mov eax, [rsp]
    add eax, [rip + g_pmt + 4*MI_12]
    mov [rsp + 40], eax         # box x
    mov eax, [rsp + 8]
    sub eax, [rip + g_pmt + 4*MI_24]
    mov [rsp + 44], eax         # box w
    mov eax, [rsp + 32]         # the words: centred in what is above the box
    sub eax, [rsp + 4]
    mov [rsp + 12], eax
    mov eax, [rip + g_pmt + 4*MI_24]    # a mark, the title, the button, one key: nothing to read
    add eax, [rip + g_pmt + 4*MI_10]
    add eax, [rip + g_pmt + 4*MI_20]
    add eax, [rip + g_pmt + 4*MI_12]
    add eax, [rip + g_pmt + 4*MI_32]
    add eax, [rip + g_pmt + 4*MI_12]
    add eax, [rip + g_pmt + 4*MI_24]
    call ed_top
    PM ecx, MI_24               # the mark, muted
    mov esi, [rsp + 8]
    sub esi, ecx
    sar esi, 1
    add esi, [rsp]
    mov edx, [rsp + 16]
    mov edi, IC_SPARK
    COLOR r8d, T_MUTED
    call icon_draw
    mov eax, [rip + g_pmt + 4*MI_24]
    add eax, [rip + g_pmt + 4*MI_10]
    add [rsp + 16], eax
    lea r9, [rip + .Lb_title]
    mov rdi, [rip + ag_fui]
    COLOR eax, T_FG
    PM r8d, MI_20
    call ed_line
    mov eax, [rip + g_pmt + 4*MI_12]
    add [rsp + 16], eax
    lea rdi, [rip + cmd_toggle_agents]  # the panel's key under the button: measured, then drawn centred
    lea rsi, [rip + .Lb_k1]
    xor r8d, r8d
    call hint
    test eax, eax
    jz 1f
    sub eax, [rip + g_pmt + 4*MI_12]
    mov edx, [rsp + 8]
    sub edx, eax
    sar edx, 1
    add edx, [rsp]
    mov ecx, [rsp + 16]
    add ecx, [rip + g_pmt + 4*MI_32]
    add ecx, [rip + g_pmt + 4*MI_12]
    lea rdi, [rip + cmd_toggle_agents]
    lea rsi, [rip + .Lb_k1]
    mov r8d, 1
    call hint
1:  lea rdi, [rip + .Lnew]      # the button: "+ New thread", filled with the accent, centred under the title
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    lea rsi, [rip + .Lnew]
    call text_width
    add eax, [rip + g_pmt + 4*MI_8]
    add eax, [rip + g_pmt + 4*MI_14]
    add eax, [rip + g_pmt + 4*MI_6]
    add eax, [rip + g_pmt + 4*MI_12]
    mov [rsp + 44], eax         # w
    mov ecx, [rsp + 8]
    sub ecx, eax
    sar ecx, 1
    add ecx, [rsp]
    mov [rsp + 40], ecx         # x
    mov eax, [rsp + 16]
    mov [rsp + 32], eax         # y
    mov eax, [rip + g_pmt + 4*MI_32]
    mov [rsp + 36], eax         # h
    mov edi, ID_ACPK
    mov esi, [rsp + 40]
    mov edx, [rsp + 32]
    mov ecx, [rsp + 44]
    mov r8d, [rsp + 36]
    call ui_hbtn
    mov [rsp + 28], eax
    COLOR r9d, T_ACCENT
    test dword ptr [rsp + 28], UB_HOVER
    jz 2f
    COLOR edi, T_ACCENT
    COLOR esi, T_FG
    mov edx, 48
    call color_mix
    mov r9d, eax
2:  mov edi, [rsp + 40]
    mov esi, [rsp + 32]
    mov edx, [rsp + 44]
    mov ecx, [rsp + 36]
    PM r8d, MI_RADIUS
    call gfx_round_rect
    PM ecx, MI_14
    mov esi, [rsp + 40]
    add esi, [rip + g_pmt + 4*MI_8]
    mov edx, [rsp + 36]
    sub edx, ecx
    sar edx, 1
    add edx, [rsp + 32]
    mov edi, IC_PLUS
    COLOR r8d, T_ACCENT_FG
    call icon_draw
    mov rdi, [rip + ag_fsmall]
    mov esi, [rsp + 40]
    add esi, [rip + g_pmt + 4*MI_8]
    add esi, [rip + g_pmt + 4*MI_14]
    add esi, [rip + g_pmt + 4*MI_6]
    mov edx, [rsp + 32]
    mov ecx, [rsp + 36]
    lea r8, [rip + .Lnew]
    COLOR r9d, T_ACCENT_FG
    call ui_text_c
    test dword ptr [rsp + 28], UB_CLICK
    jz 9f
    mov eax, [rsp + 40]         # the picker under it, whatever the agents: pick which one, or add one
    mov [rip + pick_at], eax
    mov eax, [rsp + 32]
    add eax, [rsp + 36]
    mov [rip + pick_at + 4], eax
    mov dword ptr [rip + pick_at + 8], 1
    call acp_pick_menu
9:  EPILOGUE

# pick_title() -> rax cstr: the agent new threads are of, as the panel names it (acp_agent_title); "an agent"
#   with none
pick_title:
    PROLOGUE
    mov rdi, [rip + acp_pick]
    call acp_agent_at
    test rax, rax
    jnz 1f
    xor edi, edi
    call acp_agent_at
    test rax, rax
    jz 8f
1:  mov rdi, [rax + ACA_name]
    call acp_agent_title
    EPILOGUE
8:  lea rax, [rip + .Lb_an]
    EPILOGUE

# FN acp_agent_title(name cstr) -> rax cstr: the name the panel shows for the agent the config calls name: a
#   well-known agent's own ("claude": "Claude Agent"), else the config's word
FN acp_agent_title
    PROLOGUE
    mov rbx, rdi
    test rdi, rdi
    jz 8f
    lea rsi, [rip + acp_term_name]      # a terminal thread's, and flint's own agent for a local model
    call strcmp_eq
    test eax, eax
    jz 0f
    lea rax, [rip + .Lterminal]
    EPILOGUE
0:  mov rdi, rbx
    lea rsi, [rip + acp_local_name]
    call strcmp_eq
    test eax, eax
    jz 0f
    mov rdi, rbx                # (unless acp.local is a command of the user's)
    call acp_agent_named
    test rax, rax
    jz 0f
    mov rax, [rax + ACA_cmd]
    cmp byte ptr [rax], ':'
    jne 0f
    lea rax, [rip + .Llocal_title]
    EPILOGUE
0:  xor r12d, r12d
1:  cmp r12, NPRESET
    jae 8f
    imul r13, r12, 24
    lea rax, [rip + presets]
    add r13, rax
    mov rdi, rbx
    mov rsi, [r13]
    call strcmp_eq
    test eax, eax
    jnz 2f
    inc r12
    jmp 1b
2:  mov rax, [r13 + 8]
    EPILOGUE
8:  mov rax, rbx
    EPILOGUE

# hint(command's fn, label cstr, x, y, draw) -> eax its width with MI_12 after it, 0 when the command has no
#   key: the key on a small filled tile, the label muted after it, on a row of MI_24
hint:
    PROLOGUE 32
    mov r12, rsi
    mov r13d, edx
    mov r14d, ecx
    mov r15d, r8d
    call cmd_for_fn
    test rax, rax
    jz 8f
    mov rdi, rax
    call keys_for
    test rax, rax
    jz 8f
    mov rbx, rax
    mov rdi, rbx
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    mov rsi, rbx
    call text_width
    add eax, [rip + g_pmt + 4*MI_14]
    mov [rsp], eax
    mov rdi, r12
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    mov rsi, r12
    call text_width
    mov [rsp + 4], eax
    test r15d, r15d
    jz 7f
    mov edi, r13d
    mov esi, r14d
    add esi, [rip + g_pmt + 4*MI_1]
    mov edx, [rsp]
    PM ecx, MI_20
    add ecx, [rip + g_pmt + 4*MI_2]
    PM r8d, MI_6
    COLOR r9d, T_HOVER
    call gfx_round_rect
    mov rdi, [rip + ag_fsmall]
    mov esi, r13d
    mov edx, r14d
    mov ecx, [rsp]
    PM r8d, MI_24
    mov r9, rbx
    COLOR eax, T_FG
    push rax
    push rax
    call ui_text_center
    add rsp, 16
    mov rdi, [rip + ag_fsmall]
    mov esi, r13d
    add esi, [rsp]
    add esi, [rip + g_pmt + 4*MI_8]
    mov edx, r14d
    PM ecx, MI_24
    mov r8, r12
    COLOR r9d, T_MUTED
    call ui_text_c
7:  mov eax, [rsp]
    add eax, [rsp + 4]
    add eax, [rip + g_pmt + 4*MI_8]
    add eax, [rip + g_pmt + 4*MI_12]
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# ed_top(content h in eax): [rsp + 16] of the caller's frame (acp_empty_draw) = where the content starts:
#   centred in the area, MI_24 from its top at least
ed_top:
    mov ecx, [rsp + 8 + 12]
    sub ecx, eax
    sar ecx, 1
    cmp ecx, [rip + g_pmt + 4*MI_24]
    jge 1f
    mov ecx, [rip + g_pmt + 4*MI_24]
1:  add ecx, [rsp + 8 + 4]
    mov [rsp + 8 + 16], ecx
    ret

# ed_line(face rdi, h r8d, cstr r9, argb eax): a line centred across the caller's area at its [rsp + 16],
#   which moves down by h; a sentence wider than the area is broken after words, its lines the face's
#   line apart and a little room under the last, so it reads as one sentence and not as several
ed_line:
    sub rsp, 8
    push rax
    push rax
    mov [rsp + 16], r8d
    mov eax, [rdi + FACE_lineh]
    mov [rsp + 20], eax
    mov esi, [rsp + 32]         # the caller's x, y cursor, w
    mov edx, [rsp + 32 + 16]
    mov ecx, [rsp + 32 + 8]
    call ui_text_center_wrap
    dec eax
    jz 1f
    imul eax, [rsp + 20]
    add eax, [rip + g_pmt + 4*MI_6]
1:  add eax, [rsp + 16]
    add [rsp + 32 + 16], eax
    add rsp, 24
    ret

# ed_card(preset i) -> eax 1 clicked: a well-known agent's card at the caller's card x [rsp + 20], y
#   [rsp + 16], w [rsp + 24]: its mark, its name, "npx" at the right when fetched by npx
ed_card:
    PROLOGUE 32
    mov r12, rdi
    imul r15, r12, 24
    lea rax, [rip + presets]
    add r15, rax
    mov edi, ID_ACPK + 10
    add edi, r12d
    mov esi, [rbp + 16 + 20]
    mov edx, [rbp + 16 + 16]
    mov ecx, [rbp + 16 + 24]
    PM r8d, MI_40
    call ui_hbtn
    mov [rsp], eax
    COLOR r9d, T_HOVER
    test dword ptr [rsp], UB_HOVER
    jz 1f
    COLOR r9d, T_ACTIVE
1:  mov edi, [rbp + 16 + 20]
    mov esi, [rbp + 16 + 16]
    mov edx, [rbp + 16 + 24]
    PM ecx, MI_40
    PM r8d, MI_10
    call gfx_round_rect
    mov rdi, [r15]              # its mark
    mov rsi, [r15 + 16]
    call acp_icon_of
    mov [rsp + 4], eax
    shr eax, 16
    lea rcx, [rip + g_theme]
    mov r8d, [rcx + rax*4]
    movzx edi, word ptr [rsp + 4]
    dec edi
    PM ecx, MI_16
    mov esi, [rbp + 16 + 20]
    add esi, [rip + g_pmt + 4*MI_14]
    PM edx, MI_40
    sub edx, ecx
    sar edx, 1
    add edx, [rbp + 16 + 16]
    call icon_draw
    mov rdi, [rip + ag_fsmall]  # its name
    mov esi, [rbp + 16 + 20]
    add esi, [rip + g_pmt + 4*MI_14]
    add esi, [rip + g_pmt + 4*MI_16]
    add esi, [rip + g_pmt + 4*MI_10]
    mov edx, [rbp + 16 + 16]
    PM ecx, MI_40
    mov r8, [r15 + 8]
    COLOR r9d, T_FG
    call ui_text_c
    mov rax, [r15 + 16]         # "npx" at the right
    cmp dword ptr [rax], 0x2078706e
    jne 8f
    lea rdi, [rip + .Lnpx_short]
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    lea rsi, [rip + .Lnpx_short]
    call text_width
    mov esi, [rbp + 16 + 20]
    add esi, [rbp + 16 + 24]
    sub esi, [rip + g_pmt + 4*MI_14]
    sub esi, eax
    mov rdi, [rip + ag_fsmall]
    mov edx, [rbp + 16 + 16]
    PM ecx, MI_40
    lea r8, [rip + .Lnpx_short]
    COLOR r9d, T_MUTED
    call ui_text_c
8:  xor eax, eax
    test dword ptr [rsp], UB_CLICK
    setnz al
    EPILOGUE

# FN acp_icon_of(name cstr, cmd cstr or 0) -> eax an agent's mark for ctx_menu_icons: icon + 1 | colour slot
#   << 16: each well-known agent's own mark (mark_tbl, by a word of its name or command): Claude's starburst and
#   Mistral's in the warning hue (near their orange), Gemini's star in the accent, the others in the text's
#   colour; any other agent the spark in the accent
FN acp_icon_of
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    lea rbx, [rip + mark_tbl]
1:  mov rsi, [rbx]
    test rsi, rsi
    jz 8f
    mov rdi, r12
    call has_sub
    test eax, eax
    jnz 2f
    test r13, r13
    jz 3f
    mov rdi, r13
    mov rsi, [rbx]
    call has_sub
    test eax, eax
    jnz 2f
3:  add rbx, 16
    jmp 1b
2:  mov eax, [rbx + 8]
    EPILOGUE
8:  mov eax, (IC_SPARK + 1) | (T_ACCENT << 16)
    EPILOGUE

# FN acp_icon_named(name cstr) -> eax the mark of the agent the config names so (acp_icon_of)
FN acp_icon_named
    PROLOGUE
    mov rbx, rdi
    call acp_agent_named
    xor esi, esi
    test rax, rax
    jz 1f
    mov rsi, [rax + ACA_cmd]
1:  mov rdi, rbx
    call acp_icon_of
    EPILOGUE

# has_sub(text cstr, word cstr lowercase) -> eax 1 when word is in text, case aside
has_sub:
1:  xor ecx, ecx
2:  movzx eax, byte ptr [rsi + rcx]
    test eax, eax
    jz 7f
    movzx edx, byte ptr [rdi + rcx]
    test edx, edx
    jz 8f
    cmp edx, 'A'
    jb 3f
    cmp edx, 'Z'
    ja 3f
    or edx, 0x20
3:  cmp eax, edx
    jne 4f
    inc ecx
    jmp 2b
4:  cmp byte ptr [rdi], 0
    je 8f
    inc rdi
    jmp 1b
7:  mov eax, 1
    ret
8:  xor eax, eax
    ret

# pick_agent(i): new threads are of agent i; one starts
pick_agent:
    PROLOGUE
    mov rbx, rdi
    call acp_agent_at
    test rax, rax
    jz 9f
    mov [rip + acp_pick], rbx
    call agtab_cmd_new
9:  EPILOGUE

# add_preset(i): from the menu: it goes into the config, a thread of it starts
add_preset:
    PROLOGUE
    call acp_preset_add
    test eax, eax
    jz 9f
    call agtab_cmd_new
9:  EPILOGUE

# FN acp_preset_add(i) -> eax 1: well-known agent i as [agents] acp.NAME (kept when the config names it), saved
FN acp_preset_add
    PROLOGUE
    xor eax, eax
    cmp rdi, NPRESET
    jae 9f
    imul r15, rdi, 24
    lea rax, [rip + presets]
    add r15, rax
    xor ebx, ebx                # its index when the config has it
1:  mov rdi, rbx
    call acp_agent_at
    test rax, rax
    jz 3f
    mov rdi, [rax + ACA_name]
    mov rsi, [r15]
    call strcmp_eq
    test eax, eax
    jnz 5f
    inc rbx
    jmp 1b
3:  xor eax, eax
    cmp rbx, 32
    jae 9f
    lea rdi, [rip + acp_agents]
    mov esi, ACA_SIZE
    call vec_push
    mov r12, rax
    mov rdi, [r15]
    call strlen
    mov rsi, rax
    mov rdi, [r15]
    call mem_dup
    mov [r12 + ACA_name], rax
    mov rdi, [r15 + 16]
    call strlen
    mov rsi, rax
    mov rdi, [r15 + 16]
    call mem_dup
    mov [r12 + ACA_cmd], rax
    call config_save
5:  mov [rip + acp_pick], rbx
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
9:  EPILOGUE

# FN acp_pick_agent_named(ptr, len) -> eax 1: the picker's row of that agent, as a click takes it
FN acp_pick_agent_named
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    xor ebx, ebx
1:  mov rdi, rbx
    call acp_agent_at
    test rax, rax
    jz 8f
    mov rdx, [rax + ACA_name]
    mov rdi, r12
    mov rsi, r13
    call str_eq_cstr
    test eax, eax
    jnz 2f
    inc rbx
    jmp 1b
2:  mov rdi, rbx
    call pick_agent
    mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN acp_preset_named(ptr, len) -> eax the well-known agent of that config name, or -1
FN acp_preset_named
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    xor ebx, ebx
1:  cmp rbx, NPRESET
    jae 8f
    imul rax, rbx, 24
    lea rcx, [rip + presets]
    mov rdx, [rcx + rax]
    mov rdi, r12
    mov rsi, r13
    call str_eq_cstr
    test eax, eax
    jnz 2f
    inc rbx
    jmp 1b
2:  mov eax, ebx
    EPILOGUE
8:  mov eax, -1
    EPILOGUE

# FN acp_empty_cta(x, y, w): an accent button, its label's width and MI_32 wide, at x, y
FN acp_empty_cta
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    lea r12, [rip + .Lnew]
    call acp_agent_count
    test rax, rax
    jnz 1f
    lea r12, [rip + .Lsetup]
1:  mov rdi, r12
    call strlen
    mov rdx, rax
    mov rdi, [rip + ag_fsmall]
    mov rsi, r12
    call text_width
    add eax, [rip + g_pmt + 4*MI_32]
    cmp eax, [rsp + 8]
    jle 2f
    mov eax, [rsp + 8]
2:  mov [rsp + 12], eax         # its width
    PM eax, MI_28
    mov [rsp + 16], eax         # its height
    mov edi, ID_ACPK
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8d, [rsp + 16]
    call ui_hbtn
    mov r13d, eax
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 12]
    mov ecx, [rsp + 16]
    PM r8d, MI_RADIUS
    COLOR r9d, T_ACCENT
    test r13d, UB_HOVER
    jz 3f
    COLOR r9d, T_FG
3:  call gfx_round_rect
    mov rdi, [rip + ag_fsmall]
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    mov r8d, [rsp + 16]
    mov r9, r12
    COLOR eax, T_BG
    push rax
    push rax
    call ui_text_center
    add rsp, 16
    test r13d, UB_CLICK
    jz 9f
    mov eax, [rsp]              # the picker, under the button, whatever the agents: one picks which (or adds one)
    mov [rip + pick_at], eax
    mov eax, [rsp + 4]
    add eax, [rsp + 16]
    mov [rip + pick_at + 4], eax
    mov dword ptr [rip + pick_at + 8], 1
    call acp_pick_menu
9:  EPILOGUE

# FN acp_pick_dump(sb)
FN acp_pick_dump
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + .Ld_agents]
    call sb_push_cstr
    call acp_agent_count
    mov rdi, rbx
    mov rsi, rax
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_pick]
    call sb_push_cstr
    mov rdi, [rip + acp_pick]
    call acp_agent_at
    lea rsi, [rip + .Ldash]
    test rax, rax
    jz 1f
    mov rsi, [rax + ACA_name]
1:  mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    xor r12d, r12d
2:  cmp r12, NPRESET
    jae 9f
    imul r15, r12, 24
    lea rax, [rip + presets]
    add r15, rax
    mov rdi, rbx
    lea rsi, [rip + .Ld_preset]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [r15]
    call sb_push_cstr
    mov rdi, [r15]
    call acp_agent_named
    lea rsi, [rip + .Ld_off]
    test rax, rax
    jz 3f
    lea rsi, [rip + .Ld_on]
3:  mov rdi, rbx
    call sb_push_cstr
    inc r12
    jmp 2b
9:  xor r12d, r12d              # each well-known agent's mark: "mark NAME ICON" (acp_icon_of's icon number)
4:  cmp r12, NPRESET
    jae 8f
    imul r15, r12, 24
    lea rax, [rip + presets]
    add r15, rax
    mov rdi, rbx
    lea rsi, [rip + .Ld_mark]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [r15]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    mov rdi, [r15]
    mov rsi, [r15 + 16]
    call acp_icon_of
    movzx esi, ax
    dec esi
    mov rdi, rbx
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    inc r12
    jmp 4b
8:  mov rdi, rbx                # what else the picker offers: "terminal COMMAND|-", "local on|off"
    lea rsi, [rip + .Ld_term]
    call sb_push_cstr
    mov rsi, [rip + cfg_agents_term_cmd]
    cmp byte ptr [rsi], 0
    jne 81f
    lea rsi, [rip + .Ldash]
81: mov rdi, rbx
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Ld_local]
    call sb_push_cstr
    call acp_local_on
    lea rsi, [rip + .Ld_off]
    test eax, eax
    jz 82f
    lea rsi, [rip + .Ld_on]
82: mov rdi, rbx
    call sb_push_cstr
    EPILOGUE

p_0:
    mov edi, 0
    jmp pick_agent

p_1:
    mov edi, 1
    jmp pick_agent

p_2:
    mov edi, 2
    jmp pick_agent

p_3:
    mov edi, 3
    jmp pick_agent

p_4:
    mov edi, 4
    jmp pick_agent

p_5:
    mov edi, 5
    jmp pick_agent

p_6:
    mov edi, 6
    jmp pick_agent

p_7:
    mov edi, 7
    jmp pick_agent

p_8:
    mov edi, 8
    jmp pick_agent

p_9:
    mov edi, 9
    jmp pick_agent

p_10:
    mov edi, 10
    jmp pick_agent

p_11:
    mov edi, 11
    jmp pick_agent

p_12:
    mov edi, 12
    jmp pick_agent

p_13:
    mov edi, 13
    jmp pick_agent

p_14:
    mov edi, 14
    jmp pick_agent

p_15:
    mov edi, 15
    jmp pick_agent

a_0:
    mov edi, 0
    jmp add_preset

a_1:
    mov edi, 1
    jmp add_preset

a_2:
    mov edi, 2
    jmp add_preset

a_3:
    mov edi, 3
    jmp add_preset

a_4:
    mov edi, 4
    jmp add_preset

a_5:
    mov edi, 5
    jmp add_preset

a_6:
    mov edi, 6
    jmp add_preset

a_7:
    mov edi, 7
    jmp add_preset

a_8:
    mov edi, 8
    jmp add_preset

a_9:
    mov edi, 9
    jmp add_preset

a_10:
    mov edi, 10
    jmp add_preset

a_11:
    mov edi, 11
    jmp add_preset

a_12:
    mov edi, 12
    jmp add_preset

a_13:
    mov edi, 13
    jmp add_preset

a_14:
    mov edi, 14
    jmp add_preset

a_15:
    mov edi, 15
    jmp add_preset

.section .rodata
.p2align 3
pick_handlers:
    .quad p_0, p_1, p_2, p_3, p_4, p_5, p_6, p_7, p_8, p_9, p_10, p_11, p_12, p_13, p_14, p_15
add_ops: .quad add_act, add_free
add_handlers:
    .quad a_0, a_1, a_2, a_3, a_4, a_5, a_6, a_7, a_8, a_9, a_10, a_11, a_12, a_13, a_14, a_15
# a word in an agent's name or command, its mark (opencode before codex: "opencode" holds no "codex", but
#   order the specific first)
mark_tbl:
    .quad acp_term_name
    .long (IC_TERMINAL + 1) | (T_FG << 16), 0
    .quad .Lw_opencode
    .long (IC_OPENCODE + 1) | (T_FG << 16), 0
    .quad .Lw_claude
    .long (IC_CLAUDE + 1) | (T_WARNING << 16), 0
    .quad .Lw_codex
    .long (IC_OPENAI + 1) | (T_FG << 16), 0
    .quad .Lw_openai
    .long (IC_OPENAI + 1) | (T_FG << 16), 0
    .quad .Lw_grok
    .long (IC_GROK + 1) | (T_FG << 16), 0
    .quad .Lw_gemini
    .long (IC_GEMINI + 1) | (T_ACCENT << 16), 0
    .quad .Lw_cursor
    .long (IC_CURSOR + 1) | (T_FG << 16), 0
    .quad .Lw_devin
    .long (IC_DEVIN + 1) | (T_FG << 16), 0
    .quad .Lw_copilot
    .long (IC_GITHUBCOPILOT + 1) | (T_FG << 16), 0
    .quad .Lw_cline
    .long (IC_CLINE + 1) | (T_FG << 16), 0
    .quad .Lw_qwen
    .long (IC_QWEN + 1) | (T_FG << 16), 0
    .quad .Lw_kimi
    .long (IC_KIMI + 1) | (T_FG << 16), 0
    .quad .Lw_goose
    .long (IC_GOOSE + 1) | (T_FG << 16), 0
    .quad .Lw_kiro
    .long (IC_KIRO + 1) | (T_FG << 16), 0
    .quad .Lw_junie
    .long (IC_JUNIE + 1) | (T_FG << 16), 0
    .quad .Lw_mistral
    .long (IC_MISTRAL + 1) | (T_WARNING << 16), 0
    .quad .Lw_vibe
    .long (IC_MISTRAL + 1) | (T_WARNING << 16), 0
    .quad .Lw_antigravity
    .long (IC_ANTIGRAVITY + 1) | (T_FG << 16), 0
    .quad 0
.Lw_opencode: .asciz "opencode"
.Lw_claude: .asciz "claude"
.Lw_codex: .asciz "codex"
.Lw_openai: .asciz "openai"
.Lw_grok: .asciz "grok"
.Lw_gemini: .asciz "gemini"
.Lw_cursor: .asciz "cursor"
.Lw_devin: .asciz "devin"
.Lw_copilot: .asciz "copilot"
.Lw_cline: .asciz "cline"
.Lw_qwen: .asciz "qwen"
.Lw_kimi: .asciz "kimi"
.Lw_goose: .asciz "goose"
.Lw_kiro: .asciz "kiro"
.Lw_junie: .asciz "junie"
.Lw_mistral: .asciz "mistral"
.Lw_vibe: .asciz "vibe"
.Lw_antigravity: .asciz "antigravity"
# the well-known agents (the ACP registry, agentclientprotocol/registry), most used first: config name, menu label,
#   command line (adapters run through npx fetch on first use)
presets:
    .quad .Ln0, .Ll0, .Lc0
    .quad .Ln1, .Ll1, .Lc1
    .quad .Ln2, .Ll2, .Lc2
    .quad .Ln3, .Ll3, .Lc3
    .quad .Ln4, .Ll4, .Lc4
    .quad .Ln5, .Ll5, .Lc5
    .quad .Ln6, .Ll6, .Lc6
    .quad .Ln7, .Ll7, .Lc7
    .quad .Ln8, .Ll8, .Lc8
    .quad .Ln9, .Ll9, .Lc9
    .quad .Ln10, .Ll10, .Lc10
    .quad .Ln11, .Ll11, .Lc11
    .quad .Ln12, .Ll12, .Lc12
    .quad .Ln13, .Ll13, .Lc13
    .quad .Ln14, .Ll14, .Lc14
    .quad .Ln15, .Ll15, .Lc15
.Ln0: .asciz "claude"
.Ll0: .asciz "Claude Agent"
.Lc0: .asciz "npx -y @agentclientprotocol/claude-agent-acp"
.Ln1: .asciz "codex"
.Ll1: .asciz "Codex"
.Lc1: .asciz "npx -y @agentclientprotocol/codex-acp"
.Ln2: .asciz "gemini"
.Ll2: .asciz "Gemini CLI"
.Lc2: .asciz "npx -y @google/gemini-cli --acp"
.Ln3: .asciz "copilot"
.Ll3: .asciz "GitHub Copilot"
.Lc3: .asciz "npx -y @github/copilot --acp"
.Ln4: .asciz "cursor"
.Ll4: .asciz "Cursor"
.Lc4: .asciz "cursor-agent acp"         # Cursor's CLI (also installed as agent): its own ACP server
.Ln5: .asciz "opencode"
.Ll5: .asciz "OpenCode"
.Lc5: .asciz "opencode acp"
.Ln6: .asciz "cline"
.Ll6: .asciz "Cline"
.Lc6: .asciz "npx -y cline --acp"
.Ln7: .asciz "devin"
.Ll7: .asciz "Devin"
.Lc7: .asciz "devin acp"         # Devin's CLI: its own ACP server
.Ln8: .asciz "qwen"
.Ll8: .asciz "Qwen Code"
.Lc8: .asciz "npx -y @qwen-code/qwen-code --acp"
.Ln9: .asciz "grok"
.Ll9: .asciz "Grok"
.Lc9: .asciz "npx -y @xai-official/grok agent stdio"
.Ln10: .asciz "kimi"
.Ll10: .asciz "Kimi Code"
.Lc10: .asciz "npx -y @moonshot-ai/kimi-code acp"
.Ln11: .asciz "goose"
.Ll11: .asciz "Goose"
.Lc11: .asciz "goose acp"         # Block's goose CLI
.Ln12: .asciz "kiro"
.Ll12: .asciz "Kiro"
.Lc12: .asciz "kiro-cli acp"         # Kiro's CLI
.Ln13: .asciz "junie"
.Ll13: .asciz "Junie"
.Lc13: .asciz "junie --acp=true"         # JetBrains' Junie CLI
.Ln14: .asciz "mistral"
.Ll14: .asciz "Mistral Vibe"
.Lc14: .asciz "vibe-acp"         # Mistral Vibe's ACP program
.Ln15: .asciz "antigravity"
.Ll15: .asciz "Antigravity"
.Lc15: .asciz "antigravity acp --process-per-session"         # Google Antigravity's CLI
.Lon: .asciz "\342\234\223 "
.Loff: .asciz "    "
.Lline: .asciz "-"
.Ladd: .asciz "Add "
.Lsettings: .asciz "Agent settings"
.Lset_q: .asciz "agents."
.Lh_start: .asciz "START A THREAD WITH"
.Lterminal: .asciz "Terminal"
.Llocal_title: .asciz "Local model"
.Llocal_add: .asciz "Local model\342\200\246"
.Lset_local: .asciz "agents.local"
.Lh_add: .asciz "ADD AN AGENT"
.Lcheck: .asciz "\342\234\223"
.Lnpx: .asciz "via npx"
.Lcustom: .asciz "Custom command\342\200\246"
.Lask: .asciz "Add an agent: NAME = command line (a program that speaks ACP)"
.Ldlg_name: .asciz "add-agent"
.Ldlg_title: .asciz "Add an agent"
.Ldlg_about: .asciz "Any program that speaks ACP on its standard input and output. Saved as acp.NAME in your config."
.Ldlg_lname: .asciz "Name"
.Ldlg_pname: .asciz "my-agent"
.Ldlg_lcmd: .asciz "Command"
.Ldlg_pcmd: .asciz "npx -y my-agent --acp"
.Ldlg_cancel: .asciz "Cancel"
.Ldlg_add: .asciz "Add and start"
.Ldlg_need: .asciz "Give both a name and a command."
.Lmcp_name: .asciz "add-mcp"
.Lmcp_title: .asciz "Add MCP server"
.Lmcp_pname: .asciz "linear"
.Lmcp_kinds: .asciz "stdio\037URL"
.Lmcp_lurl: .asciz "URL"
.Lmcp_pcmd: .asciz "npx -y @modelcontextprotocol/server-filesystem ."
.Lmcp_purl: .asciz "https://mcp.linear.app/sse"
.Lmcp_hargs: .asciz "Its arguments after it, separated by spaces."
.Lmcp_lenv: .asciz "Environment variables"
.Lmcp_penv: .asciz "API_KEY=value, one a line"
.Lmcp_henv: .asciz "A URL server gets them as HTTP headers."
.Lmcp_http: .asciz "http://"
.Lmcp_https: .asciz "https://"
.Lmcp_badurl: .asciz "A URL starts with http:// or https://."
.Lmcp_isurl: .asciz "That is a URL: pick URL above."
.Lmcp_add: .asciz "Add server"
.Lmcp_need: .asciz "Give both a name and a command or URL."
.Leq_sp: .asciz " = "
.Lbad: .asciz "Give a name, then the command: my-agent = npx -y my-agent --acp"
.Lsetup: .asciz "Set up an agent"
.Lresume: .asciz "Resume an agent's session\xe2\x80\xa6"
.Lnew: .asciz "New thread"
.Lnew_short: .asciz "New"
.La_title: .asciz "Connect an agent"
.La_desc1: .asciz "flint talks to coding agents over ACP."
.La_desc2: .asciz "Pick one to add it to your config."
.La_more: .asciz "Add another command\342\200\246"
.La_others: .asciz "More agents\342\200\246"
.Lb_title: .asciz "No threads yet"
.Lb_ask: .asciz "Ask "
.Lb_about: .asciz " about this project."
.Lb_an: .asciz "an agent"
.Lb_ph: .asciz "\342\200\246  @ files, / commands"
.Lb_k1: .asciz "toggle panel"
.Lb_k2: .asciz "send selection"
.Lb_desc2: .asciz "Threads are kept per project."
.Lnpx_short: .asciz "npx"
.Ld_agents: .asciz "agents="
.Ld_pick: .asciz " pick="
.Ldash: .asciz "-"
.Ld_mark: .asciz "mark "
.Ld_preset: .asciz "preset "
.Ld_term: .asciz "terminal "
.Ld_local: .asciz "\nlocal"
.Ld_on: .asciz " on\n"
.Ld_off: .asciz " off\n"
