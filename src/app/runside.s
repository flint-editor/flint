# the Run sidebar: a rail view listing what the project can run: the tasks that run now, the
# project's own (tasks.ini, launch.ini), the detected ones (package.json, Makefile, ...), those
# extensions publish, and launch.ini's debug configurations. A click or Enter on a row runs it (a
# task that runs already shows its tab; a configuration starts debugging); + adds a task.
#
#   runside_init()          the rail entry, after places_init
#   cmd_focus_run()         Focus Run: the view, with the keyboard
#   runside_dump(sb)        print-run: "run items=N", then the tree's rows
.include "flint.inc"

.equ ID_RS_ADD, 0x5e9000
.equ ID_RS_REFRESH, 0x5e9001
.equ RS_EVERY, 1000             # ms between looks at the tasks while it shows
.equ NGROUPS, 5

STRUCT
F RI_ext, 8                     # the task's extension, 0 for a debug configuration
F RI_id, 8                      # offset into rs_text: its id (a configuration: its name), NUL-terminated
F RI_label, 8                   # offset: its label
F RI_desc, 8                    # offset: its detail or command ("" none)
F RI_group, 4                   # G_*
F RI_running, 4
ENDSTRUCT RI_SIZE

.equ G_PROJECT, 1
.equ G_DETECTED, 2
.equ G_EXT, 3
.equ G_DEBUG, 4

.data
.p2align 2
rs_place: .long -1

.bss
.p2align 3
rs_tree: .quad 0
rs_dirty: .long 0
rs_last: .quad 0                # time_ms of the last build
rs_items: .zero VEC_SIZE        # RI
rs_text: .zero SB_SIZE
rs_buf: .zero SB_SIZE           # an id, the configurations' names
rs_gnode: .zero 4 * NGROUPS

.text

FN runside_init
    PROLOGUE
    cmp dword ptr [rip + rs_place], 0
    jge 9f
    lea rdi, [rip + tree_ops]
    xor esi, esi
    call tree_new
    mov [rip + rs_tree], rax
    mov edi, PLACE_RAIL
    lea rsi, [rip + .Lname]
    lea rdx, [rip + .Ltitle]
    lea rcx, [rip + place_ops]
    xor r8d, r8d
    call place_add
    mov [rip + rs_place], eax
    test eax, eax
    js 9f
    mov edi, eax
    mov esi, IC_PLAY
    call place_set_icon
    mov dword ptr [rip + rs_dirty], 1
9:  EPILOGUE

FN cmd_focus_run
    PROLOGUE
    call runside_init
    mov edi, [rip + rs_place]
    test edi, edi
    js 9f
    mov dword ptr [rip + cfg_sidebar], 1
    mov esi, 1
    call place_show
    mov dword ptr [rip + rs_dirty], 1
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# text(cstr) -> rax its offset in rs_text
text:
    push rbx
    mov rsi, rdi
    mov rbx, [rip + rs_text + SB_len]
    lea rdi, [rip + rs_text]
    call sb_push_cstr
    lea rdi, [rip + rs_text]
    xor esi, esi
    call sb_push_byte
    mov rax, rbx
    pop rbx
    ret

# item(cookie, ext, DF*, running): a task (tasks_each)
item:
    PROLOGUE
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    lea rdi, [rip + rs_items]
    mov esi, RI_SIZE
    call vec_push
    mov rbx, rax
    sub rbx, [rip + rs_items + VEC_ptr]      # (text may move nothing of the items; kept as an offset anyway)
    mov rdi, [r13 + DF_id]
    call text
    mov r15, rax
    mov rax, [rip + rs_items + VEC_ptr]
    mov [rax + rbx + RI_id], r15
    mov [rax + rbx + RI_ext], r12
    mov [rax + rbx + RI_running], r14d
    mov rdi, [r13 + DF_label]
    call text
    mov rcx, [rip + rs_items + VEC_ptr]
    mov [rcx + rbx + RI_label], rax
    mov rdi, [r13 + DF_detail]
    cmp byte ptr [rdi], 0
    jne 1f
    lea rdi, [rip + .Lempty]
    cmp dword ptr [r13 + DF_form], 0
    jne 1f
    mov rdi, [r13 + DF_cmd]
1:  call text
    mov rcx, [rip + rs_items + VEC_ptr]
    mov [rcx + rbx + RI_desc], rax
    mov r14d, G_EXT
    lea rax, [rip + g_project_ext]
    cmp r12, rax
    jne 2f
    mov rdi, [r13 + DF_id]
    call projtasks_kind
    mov r14d, G_PROJECT
    cmp eax, 2                  # PT_DETECTED
    jne 2f
    mov r14d, G_DETECTED
2:  mov rcx, [rip + rs_items + VEC_ptr]
    mov [rcx + rbx + RI_group], r14d
    EPILOGUE

# collect(): the items as they are now
collect:
    PROLOGUE
    mov qword ptr [rip + rs_items + VEC_len], 0
    lea rdi, [rip + rs_text]
    call sb_clear
    lea rdi, [rip + item]
    xor esi, esi
    call tasks_each
    # launch.ini's configurations
    lea rdi, [rip + rs_buf]
    call sb_clear
    lea rdi, [rip + rs_buf]
    call dcfg_names
    xor r12d, r12d
1:  cmp r12, [rip + rs_buf + SB_len]
    jae 9f
    mov r13, [rip + rs_buf + SB_ptr]
    add r13, r12
    xor r14d, r14d
2:  cmp byte ptr [r13 + r14], 10
    je 3f
    inc r14
    jmp 2b
3:  lea r12, [r12 + r14 + 1]
    test r14, r14
    jz 1b
    mov rbx, [rip + rs_text + SB_len]
    lea rdi, [rip + rs_text]
    mov rsi, r13
    mov rdx, r14
    call sb_push
    lea rdi, [rip + rs_text]
    xor esi, esi
    call sb_push_byte
    lea rdi, [rip + rs_items]
    mov esi, RI_SIZE
    call vec_push
    mov qword ptr [rax + RI_ext], 0
    mov [rax + RI_id], rbx
    mov [rax + RI_label], rbx
    lea rcx, [rbx + r14]        # its NUL: no description
    mov [rax + RI_desc], rcx
    mov dword ptr [rax + RI_group], G_DEBUG
    mov dword ptr [rax + RI_running], 0
    jmp 1b
9:  EPILOGUE

# rows(group, only running): the group's items under its node (ids "GROUP:OWNER:ID")
rows:
    PROLOGUE 16
    mov [rsp], edi
    mov [rsp + 4], esi
    lea rax, [rip + rs_gnode]
    mov esi, [rax + rdi*4]
    cmp esi, -1
    je 9f
    mov rdi, [rip + rs_tree]
    call tree_kids_begin
    xor ebx, ebx
1:  cmp rbx, [rip + rs_items + VEC_len]
    jae 8f
    imul r12, rbx, RI_SIZE
    add r12, [rip + rs_items + VEC_ptr]
    inc rbx
    cmp dword ptr [rsp + 4], 0
    je 2f
    cmp dword ptr [r12 + RI_running], 0
    je 1b
    jmp 3f
2:  mov eax, [rsp]
    cmp [r12 + RI_group], eax
    jne 1b
3:  lea rdi, [rip + rs_buf]
    call sb_clear
    lea rdi, [rip + rs_buf]
    mov esi, [rsp]
    add esi, '0'
    call sb_push_byte
    lea rdi, [rip + rs_buf]
    mov esi, ':'
    call sb_push_byte
    mov rdi, [r12 + RI_ext]
    test rdi, rdi
    jz 4f
    call ext_full_name
    lea rdi, [rip + rs_buf]
    mov rsi, rax
    call sb_push_cstr
4:  lea rdi, [rip + rs_buf]
    mov esi, ':'
    call sb_push_byte
    mov r13, [rip + rs_text + SB_ptr]
    lea rdi, [rip + rs_buf]
    mov rsi, [r12 + RI_id]
    add rsi, r13
    call sb_push_cstr
    mov r14, [r12 + RI_label]
    add r14, r13
    mov rdi, r14
    call strlen
    mov r8, rax
    mov rdi, [rip + rs_tree]
    mov rsi, [rip + rs_buf + SB_ptr]
    mov rdx, [rip + rs_buf + SB_len]
    mov rcx, r14
    mov r9d, KIDS_LEAF
    call tree_kid
    cmp eax, -1
    je 1b
    mov r15d, eax
    mov rdi, [rip + rs_tree]
    mov esi, r15d
    mov rdx, rbx                # the item's index + 1
    call tree_set_user
    mov edx, IC_DBG_BUG
    cmp qword ptr [r12 + RI_ext], 0
    je 5f
    mov edx, IC_PLAY
5:  mov ecx, T_MUTED
    cmp dword ptr [r12 + RI_running], 0
    je 6f
    mov ecx, T_SUCCESS
6:  mov rdi, [rip + rs_tree]
    mov esi, r15d
    call tree_set_icon
    mov r14, [r12 + RI_desc]
    add r14, [rip + rs_text + SB_ptr]
    mov rdi, r14
    call strlen
    mov rcx, rax
    mov rdi, [rip + rs_tree]
    mov esi, r15d
    mov rdx, r14
    call tree_set_desc
    jmp 1b
8:  mov rdi, [rip + rs_tree]
    xor esi, esi
    call tree_kids_end
9:  EPILOGUE

# has(group, only running) -> eax 1 when the group has an item
has:
    xor ecx, ecx
    mov r8, [rip + rs_items + VEC_ptr]
1:  cmp rcx, [rip + rs_items + VEC_len]
    jae 8f
    imul rax, rcx, RI_SIZE
    inc rcx
    test esi, esi
    jz 2f
    cmp dword ptr [r8 + rax + RI_running], 0
    je 1b
    jmp 7f
2:  cmp [r8 + rax + RI_group], edi
    jne 1b
7:  mov eax, 1
    ret
8:  xor eax, eax
    ret

# build(): the tree from the items: a group for each kind that has any
build:
    PROLOGUE
    call time_ms
    mov [rip + rs_last], rax
    mov dword ptr [rip + rs_dirty], 0
    call collect
    mov rdi, [rip + rs_tree]
    xor esi, esi
    call tree_kids_begin
    xor ebx, ebx
1:  cmp ebx, NGROUPS
    jae 3f
    lea rax, [rip + rs_gnode]
    mov dword ptr [rax + rbx*4], -1
    mov edi, ebx
    xor esi, esi
    test ebx, ebx
    setz sil
    call has
    test eax, eax
    jz 2f
    lea rax, [rip + group_titles]
    mov r12, [rax + rbx*8]
    mov rdi, r12
    call strlen
    mov r8, rax
    mov rdi, [rip + rs_tree]
    mov rsi, r12                # the title is its id too
    mov rdx, r8
    mov rcx, r12
    mov r9d, KIDS_OPEN
    call tree_kid
    lea rcx, [rip + rs_gnode]
    mov [rcx + rbx*4], eax
2:  inc ebx
    jmp 1b
3:  mov rdi, [rip + rs_tree]
    xor esi, esi
    call tree_kids_end
    xor ebx, ebx
4:  cmp ebx, NGROUPS
    jae 9f
    mov edi, ebx
    xor esi, esi
    test ebx, ebx
    setz sil
    call rows
    inc ebx
    jmp 4b
9:  EPILOGUE

# activate(ctx, tr, node): the row's task runs (one that runs shows its tab); a configuration starts
activate:
    PROLOGUE
    mov rdi, rsi
    mov esi, edx
    call tree_user
    test rax, rax
    jz 9f
    cmp rax, [rip + rs_items + VEC_len]
    ja 9f
    lea rbx, [rax - 1]
    imul rbx, rbx, RI_SIZE
    add rbx, [rip + rs_items + VEC_ptr]
    mov r12, [rbx + RI_id]
    add r12, [rip + rs_text + SB_ptr]
    mov rdi, [rbx + RI_ext]
    test rdi, rdi
    jz 1f
    mov rsi, r12
    call tasks_run_user
    jmp 8f
1:  mov rdi, r12
    call debug_start_named
8:  mov dword ptr [rip + rs_dirty], 1
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# place_draw(ctx, x, y, w, h)
place_draw:
    PROLOGUE 16
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    mov [rsp + 12], r8d
    cmp dword ptr [rip + rs_dirty], 0
    jne 1f
    call time_ms
    sub rax, [rip + rs_last]
    cmp rax, RS_EVERY
    jb 2f
1:  call build
2:  cmp qword ptr [rip + rs_items + VEC_len], 0
    jne 3f
    lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_12]
    mov edx, [rsp + 4]
    M ecx, MI_ROW
    lea r8, [rip + .Lnone]
    COLOR r9d, T_MUTED
    call ui_text_c
    EPILOGUE
3:  call place_focused
    xor r9d, r9d
    cmp eax, [rip + rs_place]
    sete r9b
    mov rdi, [rip + rs_tree]
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 12]
    call tree_draw
    EPILOGUE

# place_key(ctx, keysym, cp, mods) -> eax taken
place_key:
    cmp esi, KEY_ESCAPE
    jne 1f
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
    mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    ret
1:  mov rdi, [rip + rs_tree]
    jmp tree_key

# place_actions(ctx, right, y, h) -> eax x left of its buttons: + (a new task), refresh
place_actions:
    PROLOGUE
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    M ecx, MI_24
    sub r12d, ecx
    mov edi, ID_RS_ADD
    mov esi, r12d
    mov edx, r13d
    mov r8d, r14d
    mov r9d, IC_PLUS
    call ui_icon_btn
    test eax, UB_CLICK
    jz 1f
    call cmd_debug_new_task
1:  M ecx, MI_24
    sub r12d, ecx
    mov edi, ID_RS_REFRESH
    mov esi, r12d
    mov edx, r13d
    mov r8d, r14d
    mov r9d, IC_REFRESH
    call ui_icon_btn
    test eax, UB_CLICK
    jz 2f
    mov dword ptr [rip + rs_dirty], 1
    mov dword ptr [rip + g_dirty], 1
2:  mov eax, r12d
    EPILOGUE

# runside_dump(sb): print-run
FN runside_dump
    PROLOGUE
    mov r12, rdi
    call runside_init
    call build
    mov rdi, r12
    lea rsi, [rip + .Ld_items]
    call sb_push_cstr
    mov rdi, r12
    mov rsi, [rip + rs_items + VEC_len]
    call sb_push_u64
    mov rdi, r12
    mov esi, 10
    call sb_push_byte
    mov rdi, [rip + rs_tree]
    mov rsi, r12
    call tree_dump
    EPILOGUE

.section .rodata
.p2align 3
place_ops: .quad place_draw, place_key, 0, 0, place_actions, 0
tree_ops: .quad activate, 0, 0, 0, 0, 0, 0, 0, 0
group_titles: .quad .Lg_running, .Lg_project, .Lg_detected, .Lg_ext, .Lg_debug
.Lname: .asciz "run"
.Ltitle: .asciz "Run"
.Lempty: .asciz ""
.Lnone: .asciz "No tasks. + adds one to this project."
.Lg_running: .asciz "Running"
.Lg_project: .asciz "Project"
.Lg_detected: .asciz "Detected"
.Lg_ext: .asciz "Extensions"
.Lg_debug: .asciz "Debug configurations"
.Ld_items: .asciz "run items="
