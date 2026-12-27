# the project's own tasks: PROJECT/.flint/tasks.ini, read by flint itself and kept in the registry
# extensions publish to (tasks.s), under a record of flint's own (flint/project), so Run Task, the
# build and test commands, dependencies, background tasks, matchers and a debug configuration's
# before and after find them as they find a published task. One approval per project, as for an
# extension's tasks (runallow.s), kept in extensions.ini under [flint/project].
#
#   [NAME]                      the task's label; its id is NAME in a-z 0-9 _ . - (others become -)
#   cmd = COMMAND               a shell command (command = the same); a section without one is no task
#   cwd = FOLDER                where it runs; the project without it
#   detail = TEXT               shown in lists in place of the command
#   group = build | test        default = yes: the one ctrl+shift+b (or Run Test Task) runs
#   depends = A, B              tasks that run first, by name; order = sequence (default) | parallel
#   matcher = go, eslint        built-in problem matchers for its output
#   ready = PATTERN             a background task: ready when a line matches; busy = PATTERN: busy again
#   reveal = show | focus | silent
#   env.NAME = VALUE
#
# launch.ini's own tasks (task = shell | node | python, debugcfg.s) are listed with them, as the
# programs dcfg_task makes of them, unless tasks.ini has a task of that name: so Run Task shows them
# and a tasks.ini task may depend on one. The debugger still runs its before and after tasks itself.
#
# Detected tasks follow, for what the project's folder holds, unless a task above has the name:
#   package.json    its scripts, as "npm: NAME" (pnpm, yarn or bun when their lock file is there)
#   Makefile        its targets, as "make: NAME";  justfile: its recipes, as "just: NAME"
#   Cargo.toml      cargo: build, check, test, run, clippy;  go.mod: go: build, test, vet
#
#   projtasks_ext() -> rax      flint's own record for them (never started, never sent to)
#   projtasks_refresh()         the file read again when it changed on disk (cheap: a stat)
#   projtasks_reset()           another project: nothing is loaded
.include "flint.inc"

.equ PT_FILE_MAX, 262144
.equ PT_ID_MAX, 64
.equ PT_DETECT_MAX, 60          # tasks from one file
# where a task came from (projtasks_kind)
.equ PT_TASKS, 0                # tasks.ini
.equ PT_LAUNCH, 1               # launch.ini
.equ PT_DETECTED, 2             # found in the project

.bss
.p2align 3
.globl g_project_ext
g_project_ext: .zero EXT_SIZE
ext_ready: .long 0
loaded: .long 0                 # 1: the registry holds what the file at `stamp` gave
.p2align 3
stamp: .quad 0                  # tasks.ini's (0 without one)
lstamp: .quad 0                 # launch.ini's
dstamp: .quad 0                 # the detected files', mixed
labelb: .zero SB_SIZE           # a detected task's label
kinds: .zero SB_SIZE            # a PT_* byte per task made so far, as ids
d_matcher: .quad 0              # a detected task's matcher (cstr), or 0
d_group: .long 0                # and its group: 0, 1 build, 2 test
d_count: .long 0                # tasks detected in the current file
kind: .long 0                   # PT_* of the tasks being made
names: .zero SB_SIZE            # launch.ini's task names, a LF after each
nameb: .zero SB_SIZE            # one of them, NUL-terminated
cmdb: .zero SB_SIZE             # its arguments, each with its NUL
ids: .zero SB_SIZE              # the ids made so far, a LF after each
pathb: .zero SB_SIZE
defs: .zero SB_SIZE             # the definitions, as tasks-set carries them
extra: .zero SB_SIZE            # the current task's records
deps: .zero SB_SIZE             # its depends, as ids separated by spaces
out: .zero SB_SIZE              # "N" LF + defs
it: .zero INI_SIZE
sec: .quad 0                    # the current section's name
seclen: .quad 0
cmd: .quad 0
cmdlen: .quad 0
cwd: .quad 0
cwdlen: .quad 0
ntasks: .quad 0
order: .long 0                  # 1 sequence, 2 parallel
form: .long 0                   # 0 shell, 1 argv
slug: .zero PT_ID_MAX + 8
msg: .zero 1400

.text

# projtasks_ext() -> rax: flint's record for the project's tasks
FN projtasks_ext
    lea rax, [rip + g_project_ext]
    cmp dword ptr [rip + ext_ready], 0
    jne 9f
    mov dword ptr [rip + ext_ready], 1
    lea rcx, [rip + .Lowner]
    mov [rax + EXT_owner], rcx
    mov [rax + EXT_mowner], rcx
    lea rcx, [rip + .Lname]
    mov [rax + EXT_name], rcx
    mov [rax + EXT_mname], rcx
    lea rcx, [rip + .Ltitle]
    mov [rax + EXT_title], rcx
    mov dword ptr [rax + EXT_needs], NEEDS_TERM_RUN | NEEDS_TERM_OUTPUT
    mov dword ptr [rax + EXT_status], ES_STOPPED
    mov dword ptr [rax + EXT_in], -1
    mov dword ptr [rax + EXT_out], -1
    mov dword ptr [rax + EXT_log], -1
9:  ret

# projtasks_reset(): the registry was emptied (another project)
FN projtasks_reset
    mov dword ptr [rip + loaded], 0
    mov qword ptr [rip + stamp], 0
    mov qword ptr [rip + lstamp], 0
    mov qword ptr [rip + dstamp], 0
    ret

# detect_stamp() -> rax: the detected files' stamps mixed (0 with none of them)
detect_stamp:
    PROLOGUE
    xor r12d, r12d
    lea rbx, [rip + detect_files]
1:  mov rdi, [rbx]
    test rdi, rdi
    jz 9f
    add rbx, 8
    call project_file
    rol r12, 7
    xor r12, rax
    jmp 1b
9:  mov rax, r12
    EPILOGUE

# project_file(name cstr) -> rax its stamp (0 when missing), PROJECT + name in pathb
project_file:
    PROLOGUE
    mov rbx, rdi
    lea rdi, [rip + pathb]
    call sb_clear
    lea rdi, [rip + pathb]
    mov rsi, [rip + g_project]
    call sb_push_cstr
    lea rdi, [rip + pathb]
    mov rsi, rbx
    call sb_push_cstr
    lea rdi, [rip + pathb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + pathb + SB_ptr]
    call vfs_stamp
    EPILOGUE

# projtasks_refresh(): the two files' tasks are the registry's, read again when either changed
FN projtasks_refresh
    PROLOGUE
    cmp qword ptr [rip + g_project], 0
    je .Lrf_none
    call dbgx_lt_waiting        # a launch.ini task waits for its approval: dcfg_task is not ours now
    test eax, eax
    jnz 9f
    lea rdi, [rip + .Lf_launch]
    call project_file
    mov r13, rax
    lea rdi, [rip + .Lf_tasks]
    call project_file           # (pathb: tasks.ini)
    mov r14, rax
    call detect_stamp
    mov r15, rax
    lea rdi, [rip + .Lf_tasks]
    call project_file           # (pathb: tasks.ini again)
    cmp dword ptr [rip + loaded], 0
    je 1f
    cmp r14, [rip + stamp]
    jne 1f
    cmp r15, [rip + dstamp]
    jne 1f
    cmp r13, [rip + lstamp]
    je 9f
1:  mov [rip + stamp], r14
    mov [rip + lstamp], r13
    mov [rip + dstamp], r15
    mov dword ptr [rip + loaded], 1
    xor r12d, r12d
    xor esi, esi
    test r14, r14
    jz 2f
    mov rdi, [rip + pathb + SB_ptr]
    mov esi, PT_FILE_MAX
    call vfs_read_limited
    mov r12, rax
    mov rsi, rdx
    test rax, rax
    jnz 2f
    xor esi, esi
2:  mov rdi, r12
    call build
    test r12, r12
    jz 3f
    mov rdi, r12
    call mem_free
3:  cmp qword ptr [rip + ntasks], 0
    je .Lrf_forget
    mov rdi, [rip + out + SB_ptr]
    mov rsi, [rip + out + SB_len]
    call tasks_set_project
    test eax, eax
    jz 9f
    # refused whole: the tasks it had stay, the reason is said
    lea rdi, [rip + msg]
    lea rsi, [rip + .Lm_file]
    call cstr_copy
    mov rdi, rax
    lea rsi, [rip + g_tasks_err]
    call cstr_copy
    lea rdi, [rip + msg]
    call app_toast
    EPILOGUE
.Lrf_none:
    cmp dword ptr [rip + loaded], 0
    je 9f
    call projtasks_reset
.Lrf_forget:
    call projtasks_ext
    mov rdi, rax
    call tasks_forget
9:  EPILOGUE

# build(ptr, len): the file's sections into out
build:
    PROLOGUE
    mov r12, rdi
    mov r13, rsi
    lea rdi, [rip + defs]
    call sb_clear
    lea rdi, [rip + ids]
    call sb_clear
    lea rdi, [rip + kinds]
    call sb_clear
    mov dword ptr [rip + kind], PT_TASKS
    mov qword ptr [rip + ntasks], 0
    mov dword ptr [rip + form], 0
    mov qword ptr [rip + sec], 0
    mov qword ptr [rip + seclen], 0
    lea rdi, [rip + it]
    mov rsi, r12
    mov rdx, r13
    call ini_init
1:  lea rdi, [rip + it]
    call ini_next
    test eax, eax
    jz 8f
    mov rax, [rip + it + INI_sec]
    cmp rax, [rip + sec]
    je 2f
    call flush
    mov rax, [rip + it + INI_sec]
    mov [rip + sec], rax
    mov rax, [rip + it + INI_seclen]
    mov [rip + seclen], rax
    mov qword ptr [rip + cmdlen], 0
    mov qword ptr [rip + cwdlen], 0
    mov dword ptr [rip + order], 1
    lea rdi, [rip + extra]
    call sb_clear
    lea rdi, [rip + deps]
    call sb_clear
2:  cmp qword ptr [rip + seclen], 0
    je 1b                       # before the first section
    call key
    jmp 1b
8:  call flush
    mov dword ptr [rip + kind], PT_LAUNCH
    call launch_tasks
    mov dword ptr [rip + kind], PT_DETECTED
    call detect_tasks
    lea rdi, [rip + out]
    call sb_clear
    lea rdi, [rip + out]
    mov rsi, [rip + ntasks]
    call sb_push_u64
    lea rdi, [rip + out]
    mov esi, 10
    call sb_push_byte
    lea rdi, [rip + out]
    mov rsi, [rip + defs + SB_ptr]
    mov rdx, [rip + defs + SB_len]
    call sb_push
    EPILOGUE

.macro KEY name, target
    mov rdi, rbx
    lea rsi, [rip + \name]
    call ini_key_is
    test eax, eax
    jnz \target
.endm

# val_is(cstr) -> eax 1 when the iterator's value is that word
val_is:
    mov rdx, rdi
    mov rdi, [rip + it + INI_val]
    mov rsi, [rip + it + INI_vallen]
    jmp str_eq_cstr

# rec(name cstr, arg ptr, arg len, data ptr, data len): "NAME[ ARG] LEN" LF + data, into extra
rec:
    PROLOGUE
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    mov rsi, rdi
    lea rdi, [rip + extra]
    call sb_push_cstr
    test r13, r13
    jz 1f
    lea rdi, [rip + extra]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + extra]
    mov rsi, r12
    mov rdx, r13
    call sb_push
1:  lea rdi, [rip + extra]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + extra]
    mov rsi, r15
    call sb_push_u64
    lea rdi, [rip + extra]
    mov esi, 10
    call sb_push_byte
    test r15, r15
    jz 9f
    lea rdi, [rip + extra]
    mov rsi, r14
    mov rdx, r15
    call sb_push
9:  EPILOGUE

# key(): the iterator's key = value, for the current task
key:
    PROLOGUE
    lea rbx, [rip + it]
    mov r12, [rbx + INI_val]
    mov r13, [rbx + INI_vallen]
    KEY .Lk_cmd, .Lky_cmd
    KEY .Lk_command, .Lky_cmd
    KEY .Lk_cwd, .Lky_cwd
    KEY .Lk_group, .Lky_group
    KEY .Lk_default, .Lky_default
    KEY .Lk_order, .Lky_order
    KEY .Lk_depends, .Lky_depends
    KEY .Lk_matcher, .Lky_matcher
    KEY .Lk_ready, .Lky_ready
    KEY .Lk_busy, .Lky_busy
    KEY .Lk_detail, .Lky_detail
    KEY .Lk_reveal, .Lky_reveal
    # env.NAME
    mov rax, [rbx + INI_keylen]
    cmp rax, 4
    jbe 9f
    mov rcx, [rbx + INI_key]
    cmp dword ptr [rcx], 0x2e766e65     # "env."
    jne 9f
    lea rdi, [rip + .Lk_env]
    lea rsi, [rcx + 4]
    lea rdx, [rax - 4]
    mov rcx, r12
    mov r8, r13
    call rec
9:  EPILOGUE
.Lky_cmd:
    mov [rip + cmd], r12
    mov [rip + cmdlen], r13
    EPILOGUE
.Lky_cwd:
    mov [rip + cwd], r12
    mov [rip + cwdlen], r13
    EPILOGUE
.Lky_group:
    lea rdi, [rip + .Lv_build]
    call val_is
    test eax, eax
    jnz 1f
    lea rdi, [rip + .Lv_test]
    call val_is
    test eax, eax
    jz 9b
1:  lea rdi, [rip + .Lk_group]
    mov rsi, r12
    mov rdx, r13
    xor ecx, ecx
    xor r8d, r8d
    call rec
    EPILOGUE
.Lky_default:
    lea rdi, [rip + .Lv_yes]
    call val_is
    test eax, eax
    jnz 1f
    lea rdi, [rip + .Lv_true]
    call val_is
    test eax, eax
    jz 9b
1:  lea rdi, [rip + .Lk_default]
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call rec
    EPILOGUE
.Lky_order:
    lea rdi, [rip + .Lv_parallel]
    call val_is
    mov ecx, 1
    add ecx, eax
    mov [rip + order], ecx
    EPILOGUE
.Lky_ready:
    lea rdi, [rip + .Lk_ready]
    jmp 1f
.Lky_busy:
    lea rdi, [rip + .Lk_busy]
    jmp 1f
.Lky_detail:
    lea rdi, [rip + .Lk_detail]
1:  test r13, r13
    jz 9b
    xor esi, esi
    xor edx, edx
    mov rcx, r12
    mov r8, r13
    call rec
    EPILOGUE
.Lky_reveal:
    test r13, r13
    jz 9b
    lea rdi, [rip + .Lk_reveal]
    mov rsi, r12
    mov rdx, r13
    xor ecx, ecx
    xor r8d, r8d
    call rec
    EPILOGUE
.Lky_depends:
    xor r15d, r15d
    jmp .Lky_list
.Lky_matcher:
    mov r15d, 1
.Lky_list:
    # the value's items, separated by commas
    test r13, r13
    jz 9b
    xor ecx, ecx
4:  cmp rcx, r13
    jae 5f
    cmp byte ptr [r12 + rcx], ','
    je 5f
    inc rcx
    jmp 4b
5:  mov r14, rcx
    mov rdi, r12
    mov rsi, r14
    call trim
    add r12, r14
    sub r13, r14
    jz 6f
    inc r12                     # the comma
    dec r13
6:  test rdx, rdx
    jz .Lky_list
    test r15d, r15d
    jnz 7f
    # a dependency: its id
    mov rdi, rax
    mov rsi, rdx
    call slugify
    mov r14, rax
    mov rbx, rdx
    cmp qword ptr [rip + deps + SB_len], 0
    je 61f
    lea rdi, [rip + deps]
    mov esi, ' '
    call sb_push_byte
61: lea rdi, [rip + deps]
    mov rsi, r14
    mov rdx, rbx
    call sb_push
    jmp .Lky_list
7:  lea rdi, [rip + .Lk_matcher]
    mov rsi, rax
    xor ecx, ecx
    xor r8d, r8d
    call rec
    jmp .Lky_list

# slugify(ptr, len) -> rax, rdx: the name as a task id, in slug
slugify:
    lea r8, [rip + slug]
    xor ecx, ecx
    xor edx, edx
1:  cmp rcx, rsi
    jae 8f
    cmp edx, PT_ID_MAX
    jae 8f
    movzx eax, byte ptr [rdi + rcx]
    inc rcx
    lea r9d, [rax - 'A']
    cmp r9d, 25
    ja 2f
    add eax, 32
    jmp 5f
2:  lea r9d, [rax - 'a']
    cmp r9d, 25
    jbe 5f
    lea r9d, [rax - '0']
    cmp r9d, 9
    jbe 5f
    cmp eax, '_'
    je 4f
    cmp eax, '.'
    je 4f
    mov eax, '-'
4:  test edx, edx
    jz 1b                       # an id begins with a letter or a digit
    cmp eax, '-'
    jne 5f
    cmp byte ptr [r8 + rdx - 1], '-'
    je 1b
5:  mov [r8 + rdx], al
    inc edx
    jmp 1b
8:  test edx, edx
    jnz 9f
    mov dword ptr [r8], 0x6b736174      # "task"
    mov edx, 4
9:  mov rax, r8
    ret

# num(value): " N" into defs
num:
    push rbx
    mov rbx, rdi
    lea rdi, [rip + defs]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + defs]
    mov rsi, rbx
    call sb_push_u64
    pop rbx
    ret

# flush(): the current section, when it has a command, as one more definition
flush:
    PROLOGUE
    cmp qword ptr [rip + seclen], 0
    je 9f
    cmp qword ptr [rip + cmdlen], 0
    je 9f
    cmp qword ptr [rip + deps + SB_len], 0
    je 1f
    lea rsi, [rip + .Lv_sequence]
    mov edx, 8
    cmp dword ptr [rip + order], 2
    jne 0f
    lea rsi, [rip + .Lv_parallel]
0:  lea rdi, [rip + .Lk_depends]
    mov rcx, [rip + deps + SB_ptr]
    mov r8, [rip + deps + SB_len]
    call rec
1:  mov rdi, [rip + sec]
    mov rsi, [rip + seclen]
    call slugify
    mov r12, rax
    mov r13, rdx
    lea rdi, [rip + ids]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rdi, [rip + ids]
    mov esi, 10
    call sb_push_byte
    lea rdi, [rip + kinds]
    mov esi, [rip + kind]
    call sb_push_byte
    lea rdi, [rip + defs]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    lea rsi, [rip + .Lw_shell]
    cmp dword ptr [rip + form], 0
    je 11f
    lea rsi, [rip + .Lw_argv]
11: lea rdi, [rip + defs]
    call sb_push_cstr
    mov rdi, [rip + seclen]
    call num
    mov rdi, [rip + cmdlen]
    call num
    mov rdi, [rip + cwdlen]
    call num
    mov rdi, [rip + extra + SB_len]
    call num
    lea rdi, [rip + defs]
    mov esi, 10
    call sb_push_byte
    lea rdi, [rip + defs]
    mov rsi, [rip + sec]
    mov rdx, [rip + seclen]
    call sb_push
    lea rdi, [rip + defs]
    mov rsi, [rip + cmd]
    mov rdx, [rip + cmdlen]
    call sb_push
    mov rdx, [rip + cwdlen]
    test rdx, rdx
    jz 2f
    lea rdi, [rip + defs]
    mov rsi, [rip + cwd]
    call sb_push
2:  mov rdx, [rip + extra + SB_len]
    test rdx, rdx
    jz 3f
    lea rdi, [rip + defs]
    mov rsi, [rip + extra + SB_ptr]
    call sb_push
3:  inc qword ptr [rip + ntasks]
9:  EPILOGUE

# has_id(ptr, len) -> eax 1 when a task made so far has that id
has_id:
    mov r8, [rip + ids + SB_ptr]
    mov r9, [rip + ids + SB_len]
    add r9, r8
1:  cmp r8, r9
    jae 8f
    xor ecx, ecx                # this entry's length
2:  cmp byte ptr [r8 + rcx], 10
    je 3f
    inc rcx
    jmp 2b
3:  cmp rcx, rsi
    jne 6f
    xor edx, edx
4:  cmp rdx, rcx
    jae 7f
    mov al, [r8 + rdx]
    cmp al, [rdi + rdx]
    jne 6f
    inc rdx
    jmp 4b
6:  lea r8, [r8 + rcx + 1]
    jmp 1b
7:  mov eax, 1
    ret
8:  xor eax, eax
    ret

# launch_tasks(): launch.ini's tasks whose names tasks.ini left free, each as the program dcfg_task
#   makes of it (its interpreter, arguments, cwd and env, variables replaced as of now)
launch_tasks:
    PROLOGUE 16
    lea rdi, [rip + names]
    call sb_clear
    lea rdi, [rip + names]
    call dcfg_task_names
    xor r12d, r12d
1:  cmp r12, [rip + names + SB_len]
    jae 9f
    mov rbx, [rip + names + SB_ptr]
    add rbx, r12
    mov rcx, [rip + names + SB_len]
    sub rcx, r12
    xor r13d, r13d
2:  cmp r13, rcx
    jae 3f
    cmp byte ptr [rbx + r13], 10
    je 3f
    inc r13
    jmp 2b
3:  lea r12, [r12 + r13 + 1]
    test r13, r13
    jz 1b
    mov rdi, rbx
    mov rsi, r13
    call slugify
    mov rdi, rax
    mov rsi, rdx
    call has_id
    test eax, eax
    jnz 1b
    lea rdi, [rip + nameb]
    call sb_clear
    lea rdi, [rip + nameb]
    mov rsi, rbx
    mov rdx, r13
    call sb_push
    lea rdi, [rip + nameb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + nameb + SB_ptr]
    call dcfg_task
    cmp eax, 1
    jne 1b
    mov [rip + sec], rbx
    mov [rip + seclen], r13
    mov dword ptr [rip + form], 1
    mov dword ptr [rip + order], 1
    lea rdi, [rip + extra]
    call sb_clear
    lea rdi, [rip + deps]
    call sb_clear
    lea rdi, [rip + cmdb]
    call sb_clear
    mov r14, [rip + g_lt_pgm + PGM_argv]
4:  mov rsi, [r14]
    test rsi, rsi
    jz 5f
    lea rdi, [rip + cmdb]
    call sb_push_cstr
    lea rdi, [rip + cmdb]
    xor esi, esi
    call sb_push_byte
    add r14, 8
    jmp 4b
5:  mov r14, [rip + g_lt_pgm + PGM_sets]
    test r14, r14
    jz 7f
6:  mov r15, [r14]
    test r15, r15
    jz 7f
    add r14, 8
    xor ecx, ecx
61: movzx eax, byte ptr [r15 + rcx]
    test eax, eax
    jz 6b                       # no "=": not a variable
    cmp eax, '='
    je 62f
    inc rcx
    jmp 61b
62: mov [rsp], rcx
    lea rdi, [r15 + rcx + 1]
    call strlen
    mov r8, rax
    mov rdx, [rsp]
    lea rcx, [r15 + rdx + 1]
    mov rsi, r15
    lea rdi, [rip + .Lk_env]
    call rec
    jmp 6b
7:  mov qword ptr [rip + cwdlen], 0
    mov rdi, [rip + g_lt_pgm + PGM_cwd]
    test rdi, rdi
    jz 8f
    mov [rip + cwd], rdi
    call strlen
    mov [rip + cwdlen], rax
8:  mov rax, [rip + cmdb + SB_ptr]
    mov [rip + cmd], rax
    mov rax, [rip + cmdb + SB_len]
    mov [rip + cmdlen], rax
    call flush
    jmp 1b
9:  EPILOGUE

# ---------------- detected tasks ----------------

# read_project(name cstr) -> rax the file's bytes (owned), rdx its length; rax 0 without it
read_project:
    PROLOGUE
    call project_file
    test rax, rax
    jz 9f
    mov rdi, [rip + pathb + SB_ptr]
    mov esi, PT_FILE_MAX
    call vfs_read_limited
9:  EPILOGUE

# det(prefix cstr, name ptr, name len, command cstr, tail cstr or 0): the task "PREFIX: NAME" running
#   COMMAND + NAME (or COMMAND + TAIL), in d_group with d_matcher, unless a task has that id
det:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    cmp dword ptr [rip + d_count], PT_DETECT_MAX
    jae 9f
    lea rdi, [rip + labelb]
    call sb_clear
    lea rdi, [rip + labelb]
    mov rsi, rbx
    call sb_push_cstr
    lea rdi, [rip + labelb]
    lea rsi, [rip + .Lw_colon]
    call sb_push_cstr
    lea rdi, [rip + labelb]
    mov rsi, r12
    mov rdx, r13
    call sb_push
    mov rdi, [rip + labelb + SB_ptr]
    mov rsi, [rip + labelb + SB_len]
    call slugify
    mov rdi, rax
    mov rsi, rdx
    call has_id
    test eax, eax
    jnz 9f
    inc dword ptr [rip + d_count]
    mov rax, [rip + labelb + SB_ptr]
    mov [rip + sec], rax
    mov rax, [rip + labelb + SB_len]
    mov [rip + seclen], rax
    lea rdi, [rip + cmdb]
    call sb_clear
    lea rdi, [rip + cmdb]
    mov rsi, r14
    call sb_push_cstr
    test r15, r15
    jz 1f
    lea rdi, [rip + cmdb]
    mov rsi, r15
    call sb_push_cstr
    jmp 2f
1:  lea rdi, [rip + cmdb]
    mov rsi, r12
    mov rdx, r13
    call sb_push
2:  mov rax, [rip + cmdb + SB_ptr]
    mov [rip + cmd], rax
    mov rax, [rip + cmdb + SB_len]
    mov [rip + cmdlen], rax
    mov qword ptr [rip + cwdlen], 0
    mov dword ptr [rip + form], 0
    mov dword ptr [rip + order], 1
    lea rdi, [rip + extra]
    call sb_clear
    lea rdi, [rip + deps]
    call sb_clear
    mov eax, [rip + d_group]
    test eax, eax
    jz 4f
    lea rsi, [rip + .Lv_build]
    mov edx, 5
    cmp eax, 1
    je 3f
    lea rsi, [rip + .Lv_test]
    mov edx, 4
3:  lea rdi, [rip + .Lk_group]
    xor ecx, ecx
    xor r8d, r8d
    call rec
4:  mov rdi, [rip + d_matcher]
    test rdi, rdi
    jz 5f
    call strlen
    mov rdx, rax
    mov rsi, [rip + d_matcher]
    lea rdi, [rip + .Lk_matcher]
    xor ecx, ecx
    xor r8d, r8d
    call rec
5:  call flush
9:  EPILOGUE

# name_byte(al) -> eax 1 for a byte of a script, target or recipe name: A-Z a-z 0-9 _ . - :
name_byte:
    movzx eax, al
    cmp eax, '_'
    je 1f
    cmp eax, '.'
    je 1f
    cmp eax, '-'
    je 1f
    cmp eax, ':'
    je 1f
    lea ecx, [rax - '0']
    cmp ecx, 9
    jbe 1f
    or eax, 32
    lea ecx, [rax - 'a']
    cmp ecx, 25
    jbe 1f
    xor eax, eax
    ret
1:  mov eax, 1
    ret

# skip_ws(r12 at, r13 end) -> r12 past blanks, line ends and commas
skip_ws:
1:  cmp r12, r13
    jae 9f
    movzx eax, byte ptr [r12]
    cmp eax, ' '
    jbe 2f
    cmp eax, ','
    jne 9f
2:  inc r12
    jmp 1b
9:  ret

# skip_string(r12 at an opening quote, r13 end) -> r12 past the closing one; eax 1 when it had no
#   escape and ended
skip_string:
    mov eax, 1
    inc r12
1:  cmp r12, r13
    jae 8f
    movzx ecx, byte ptr [r12]
    inc r12
    cmp ecx, '"'
    je 9f
    cmp ecx, 92
    jne 1b
    xor eax, eax
    inc r12
    jmp 1b
8:  xor eax, eax
9:  ret

# package_json(): the scripts of the project's package.json
package_json:
    PROLOGUE 32
    lea rdi, [rip + .Lf_package]
    call read_project
    test rax, rax
    jz 9f
    mov rbx, rax
    mov r12, rax
    lea r13, [rax + rdx]
    # the runner: the lock file's
    lea r14, [rip + .Lw_npm]
    lea r15, [rip + .Lc_npm]
    lea rdi, [rip + .Lf_pnpm]
    call project_file
    test rax, rax
    jz 1f
    lea r14, [rip + .Lw_pnpm]
    lea r15, [rip + .Lc_pnpm]
    jmp 4f
1:  lea rdi, [rip + .Lf_yarn]
    call project_file
    test rax, rax
    jz 2f
    lea r14, [rip + .Lw_yarn]
    lea r15, [rip + .Lc_yarn]
    jmp 4f
2:  lea rdi, [rip + .Lf_bunb]
    call project_file
    test rax, rax
    jnz 3f
    lea rdi, [rip + .Lf_bun]
    call project_file
    test rax, rax
    jz 4f
3:  lea r14, [rip + .Lw_bun]
    lea r15, [rip + .Lc_bun]
4:  # "scripts" : {
    lea rax, [r12 + 9]
    cmp rax, r13
    ja 8f
    mov rax, 0x7374706972637322        # "scripts
    cmp [r12], rax
    jne 5f
    cmp byte ptr [r12 + 8], '"'
    je 6f
5:  inc r12
    jmp 4b
6:  add r12, 9
    call skip_ws
    cmp r12, r13
    jae 8f
    cmp byte ptr [r12], ':'
    jne 4b
    inc r12
    call skip_ws
    cmp r12, r13
    jae 8f
    cmp byte ptr [r12], '{'
    jne 4b
    inc r12
7:  # "NAME" : "COMMAND"
    call skip_ws
    cmp r12, r13
    jae 8f
    cmp byte ptr [r12], '"'
    jne 8f
    lea rax, [r12 + 1]
    mov [rsp], rax              # the name
    call skip_string
    mov [rsp + 16], eax
    lea rax, [r12 - 1]
    sub rax, [rsp]
    mov [rsp + 8], rax          # its length
    call skip_ws
    cmp r12, r13
    jae 8f
    cmp byte ptr [r12], ':'
    jne 8f
    inc r12
    call skip_ws
    cmp r12, r13
    jae 8f
    cmp byte ptr [r12], '"'
    jne 8f
    call skip_string
    cmp dword ptr [rsp + 16], 0
    je 7b
    # a plain name only: it goes into a shell command
    mov rdx, [rsp + 8]
    test rdx, rdx
    jz 7b
    cmp rdx, 80
    ja 7b
    mov rsi, [rsp]
    xor edi, edi
71: mov al, [rsi + rdi]
    call name_byte
    test eax, eax
    jz 7b
    inc rdi
    cmp rdi, rdx
    jb 71b
    mov rdi, r14
    mov rcx, r15
    xor r8d, r8d
    call det
    jmp 7b
8:  mov rdi, rbx
    call mem_free
9:  EPILOGUE

# targets(file cstr, prefix cstr, command cstr, just): a Makefile's targets ("NAME:" at a line's
#   start, not "NAME :=") or a justfile's recipes ("NAME ARGS...:"; none from _ or a setting)
targets:
    PROLOGUE 32
    mov [rsp], rsi
    mov [rsp + 8], rdx
    mov [rsp + 16], ecx
    call read_project
    test rax, rax
    jz 9f
    mov rbx, rax
    mov r12, rax
    lea r13, [rax + rdx]
1:  cmp r12, r13
    jae 8f
    mov r14, r12                # the line
2:  cmp r12, r13
    jae 3f
    cmp byte ptr [r12], 10
    je 3f
    inc r12
    jmp 2b
3:  mov r15, r12                # its end
    cmp r12, r13
    jae 4f
    inc r12
4:  cmp dword ptr [rsp + 16], 0
    je 5f
    cmp r14, r15
    jae 1b
    cmp byte ptr [r14], '@'
    jne 5f
    inc r14
5:  # the name
    mov rdx, r14
6:  cmp rdx, r15
    jae 1b                      # no colon
    mov al, [rdx]
    cmp al, ':'
    je 7f
    call name_byte
    test eax, eax
    jz 7f
    inc rdx
    jmp 6b
7:  mov rsi, rdx
    sub rsi, r14                # the name's length
    jz 1b
    movzx eax, byte ptr [r14]
    cmp eax, '.'
    je 1b
    cmp eax, '_'
    je 1b
    cmp eax, '-'
    je 1b
    # to the colon: blanks (a justfile: anything)
71: cmp rdx, r15
    jae 1b
    movzx eax, byte ptr [rdx]
    cmp eax, ':'
    je 72f
    inc rdx
    cmp dword ptr [rsp + 16], 0
    jne 71b
    cmp eax, ' '
    je 71b
    cmp eax, 9
    je 71b
    jmp 1b
72: lea rax, [rdx + 1]
    cmp rax, r15
    jae 73f
    cmp byte ptr [rax], '='
    je 1b                       # an assignment
    cmp byte ptr [rax], ':'
    jne 73f
    lea rax, [rdx + 2]
    cmp rax, r15
    jae 73f
    cmp byte ptr [rax], '='
    je 1b
73: mov rdi, [rsp]
    mov rdx, rsi
    mov rsi, r14
    mov rcx, [rsp + 8]
    xor r8d, r8d
    call det
    jmp 1b
8:  mov rdi, rbx
    call mem_free
9:  EPILOGUE

# fixed(file cstr, table): a tool's usual tasks when its file is in the project; the table's rows are
#   prefix, name, command, group, matcher (cstr or 0), ended by a 0
fixed:
    PROLOGUE
    mov rbx, rsi
    call project_file
    test rax, rax
    jz 9f
1:  mov rdi, [rbx]
    test rdi, rdi
    jz 9f
    mov rax, [rbx + 24]
    mov [rip + d_group], eax
    mov rax, [rbx + 32]
    mov [rip + d_matcher], rax
    mov r12, [rbx + 8]
    mov rdi, r12
    call strlen
    mov rdx, rax
    mov rsi, r12
    mov rdi, [rbx]
    mov rcx, [rbx + 16]
    lea r8, [rip + .Lempty]
    call det
    add rbx, 40
    jmp 1b
9:  EPILOGUE

# detect_tasks(): what the project's folder shows it can run
detect_tasks:
    PROLOGUE
    mov dword ptr [rip + d_group], 0
    mov qword ptr [rip + d_matcher], 0
    mov dword ptr [rip + d_count], 0
    call package_json
    mov dword ptr [rip + d_count], 0
    lea rdi, [rip + .Lf_makefile]
    lea rsi, [rip + .Lw_make]
    lea rdx, [rip + .Lc_make]
    xor ecx, ecx
    call targets
    lea rdi, [rip + .Lf_makefile2]
    lea rsi, [rip + .Lw_make]
    lea rdx, [rip + .Lc_make]
    xor ecx, ecx
    call targets
    mov dword ptr [rip + d_count], 0
    lea rdi, [rip + .Lf_just]
    lea rsi, [rip + .Lw_just]
    lea rdx, [rip + .Lc_just]
    mov ecx, 1
    call targets
    lea rdi, [rip + .Lf_just2]
    lea rsi, [rip + .Lw_just]
    lea rdx, [rip + .Lc_just]
    mov ecx, 1
    call targets
    mov dword ptr [rip + d_count], 0
    lea rdi, [rip + .Lf_cargo]
    lea rsi, [rip + cargo_tasks]
    call fixed
    lea rdi, [rip + .Lf_gomod]
    lea rsi, [rip + go_tasks]
    call fixed
    EPILOGUE

# projtasks_kind(id cstr) -> eax PT_* of the project's task with that id (PT_TASKS when unknown)
FN projtasks_kind
    PROLOGUE
    mov rbx, rdi
    call strlen
    mov rsi, rax
    mov r8, [rip + ids + SB_ptr]
    mov r9, [rip + ids + SB_len]
    add r9, r8
    xor r10d, r10d              # the task's index
1:  cmp r8, r9
    jae 8f
    xor ecx, ecx
2:  cmp byte ptr [r8 + rcx], 10
    je 3f
    inc rcx
    jmp 2b
3:  cmp rcx, rsi
    jne 6f
    xor edx, edx
4:  cmp rdx, rcx
    jae 7f
    mov al, [r8 + rdx]
    cmp al, [rbx + rdx]
    jne 6f
    inc rdx
    jmp 4b
6:  lea r8, [r8 + rcx + 1]
    inc r10
    jmp 1b
7:  mov rax, [rip + kinds + SB_ptr]
    movzx eax, byte ptr [rax + r10]
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

.data
.p2align 3
detect_files:
    .quad .Lf_package, .Lf_pnpm, .Lf_yarn, .Lf_bunb, .Lf_bun, .Lf_makefile, .Lf_makefile2
    .quad .Lf_just, .Lf_just2, .Lf_cargo, .Lf_gomod, 0
cargo_tasks:
    .quad .Lw_cargo, .Ln_build, .Lc_cargo_build, 1, .Lm_rustc
    .quad .Lw_cargo, .Ln_check, .Lc_cargo_check, 0, .Lm_rustc
    .quad .Lw_cargo, .Ln_test, .Lc_cargo_test, 2, .Lm_rustc
    .quad .Lw_cargo, .Ln_run, .Lc_cargo_run, 0, .Lm_rustc
    .quad .Lw_cargo, .Ln_clippy, .Lc_cargo_clippy, 0, .Lm_rustc
    .quad 0
go_tasks:
    .quad .Lw_go, .Ln_build, .Lc_go_build, 1, .Lm_go
    .quad .Lw_go, .Ln_test, .Lc_go_test, 2, .Lm_go
    .quad .Lw_go, .Ln_vet, .Lc_go_vet, 0, .Lm_go
    .quad 0

.section .rodata
.Lempty: .asciz ""
.Lw_colon: .asciz ": "
.Lf_package: .asciz "/package.json"
.Lf_pnpm: .asciz "/pnpm-lock.yaml"
.Lf_yarn: .asciz "/yarn.lock"
.Lf_bunb: .asciz "/bun.lockb"
.Lf_bun: .asciz "/bun.lock"
.Lf_makefile: .asciz "/Makefile"
.Lf_makefile2: .asciz "/makefile"
.Lf_just: .asciz "/justfile"
.Lf_just2: .asciz "/Justfile"
.Lf_cargo: .asciz "/Cargo.toml"
.Lf_gomod: .asciz "/go.mod"
.Lw_npm: .asciz "npm"
.Lw_pnpm: .asciz "pnpm"
.Lw_yarn: .asciz "yarn"
.Lw_bun: .asciz "bun"
.Lw_make: .asciz "make"
.Lw_just: .asciz "just"
.Lw_cargo: .asciz "cargo"
.Lw_go: .asciz "go"
.Lc_npm: .asciz "npm run "
.Lc_pnpm: .asciz "pnpm run "
.Lc_yarn: .asciz "yarn run "
.Lc_bun: .asciz "bun run "
.Lc_make: .asciz "make "
.Lc_just: .asciz "just "
.Ln_build: .asciz "build"
.Ln_check: .asciz "check"
.Ln_test: .asciz "test"
.Ln_run: .asciz "run"
.Ln_clippy: .asciz "clippy"
.Ln_vet: .asciz "vet"
.Lc_cargo_build: .asciz "cargo build"
.Lc_cargo_check: .asciz "cargo check"
.Lc_cargo_test: .asciz "cargo test"
.Lc_cargo_run: .asciz "cargo run"
.Lc_cargo_clippy: .asciz "cargo clippy"
.Lc_go_build: .asciz "go build ./..."
.Lc_go_test: .asciz "go test ./..."
.Lc_go_vet: .asciz "go vet ./..."
.Lm_rustc: .asciz "rustc"
.Lm_go: .asciz "go"
.Lowner: .asciz "flint"
.Lname: .asciz "project"
.Ltitle: .asciz "Project tasks"
.Lf_tasks: .asciz "/.flint/tasks.ini"
.Lm_file: .asciz "tasks.ini: "
.Lf_launch: .asciz "/.flint/launch.ini"
.Lw_shell: .asciz " shell"
.Lw_argv: .asciz " argv"
.Lk_cmd: .asciz "cmd"
.Lk_command: .asciz "command"
.Lk_cwd: .asciz "cwd"
.Lk_group: .asciz "group"
.Lk_default: .asciz "default"
.Lk_order: .asciz "order"
.Lk_depends: .asciz "depends"
.Lk_matcher: .asciz "matcher"
.Lk_ready: .asciz "ready"
.Lk_busy: .asciz "busy"
.Lk_detail: .asciz "detail"
.Lk_reveal: .asciz "reveal"
.Lk_env: .asciz "env"
.Lv_build: .asciz "build"
.Lv_test: .asciz "test"
.Lv_yes: .asciz "yes"
.Lv_true: .asciz "true"
.Lv_sequence: .asciz "sequence"
.Lv_parallel: .asciz "parallel"
