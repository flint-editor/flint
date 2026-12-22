# the Color Scheme page (a tab): every color key a .theme file can set, by group, with a picker
# (saturation and brightness, hue, opacity; Hex, RGB, RGBA or HSL fields that take any of those
# notations) and a preview whose parts name the key that paints them. Edits show at once in every
# window (theme_live); Save writes the .theme file, a built-in or an extension's theme as a copy
# in ~/.config/flint/themes that then becomes the theme. Closing the tab unsaved puts the file's
# colors back.
.include "flint.inc"

# each key's sample: its words and how they are drawn, defined before their first use (llvm-mc on Windows takes no forward value as a byte immediate) (KT words in the color, KS and a dotted line,
#   KG words on a ground of the color, KA on the accent in accent_fg, KV a caret or guide, KH a rule,
#   KB a scrollbar thumb, KI an icon's square)
.equ KT, 0
.equ KS, 1
.equ KG, 2
.equ KA, 3
.equ KV, 4
.equ KH, 5
.equ KB, 6
.equ KI, 7
.equ ID_CS, 0x910000            # + 1 Save, + 2 Revert, + 3 Pick, + 5 Use derived,
                                #   + 6 Undo, + 7 the swatch, + 8 Done, + 9 the picker's ground,
                                #   + 0xa the square, + 0xb hue, + 0xc opacity, + 0x10 + i a group,
                                #   + 0x18 + i a format, + 0x30 + i a field, + 0x40 + i a swatch,
                                #   + 0x100 + slot a key's row, + 0x400 + i a preview piece
.equ CS_GROUPS, 7
.equ CS_FIELDS, 4
.equ CS_SWATCHES, 20
.equ CS_SV_MAX, 900 * 500       # the square's pixels at most
.equ NO, 0xff

.bss
.p2align 3
cs_vals: .zero 4 * T_COUNT      # the theme being edited: its colors (the file's, the rest derived)
cs_def: .zero 16                #   and which ones its file gives
cs_saved: .zero 4 * T_COUNT     # what the file holds
cs_saved_def: .zero 16
cs_real: .zero 4 * T_COUNT      # the colors shown, derived ones too (g_theme without a blink)
cs_dark: .long 0
cs_saved_dark: .long 0
cs_loaded: .long 0
cs_live: .long 0                # g_theme shows edits the file has not
cs_group: .long 0
cs_sel: .long 0                 # the key chosen
cs_kscroll: .long 0
cs_klh: .long 0                 # the key list's height, last frame
cs_pk_open: .long 0             # the picker
cs_pk_orig: .long 0             # the key's color when the picker opened on it (Undo)
cs_pk_odef: .long 0             #   and whether the file gave it
cs_fmt: .long 0                 # 0 Hex, 1 RGB, 2 RGBA, 3 HSL
cs_fld: .long 0                 # the field with the keys
cs_hue: .long 0                 # the picker's hue (0..1535), kept for grey colors
cs_tf_color: .long 0            # what the fields show
cs_svb_w: .long 0
cs_svb_h: .long 0
cs_pk_x: .long 0                # the picker's rectangle, last frame (0 width: closed)
cs_pk_y: .long 0
cs_pk_w: .long 0
cs_pk_h: .long 0
cs_tf: .zero CS_FIELDS * TF_SIZE
cs_sb: .zero SB_SIZE
cs_file: .zero SB_SIZE
cs_path: .zero SB_SIZE
cs_dump: .zero SB_SIZE          # what the last frame drew where (print-color-page)
cs_out: .quad 0
cs_pp: .quad 0                  # the parser's position
cs_pe: .quad 0                  #   and end
cs_numbuf: .zero 16
# the layout of the frame being drawn
cs_left: .long 0
cs_top: .long 0
cs_right: .long 0
cs_bottom: .long 0
cs_by: .long 0                  # the columns' top
cs_gx: .long 0
cs_gw: .long 0
cs_kx: .long 0
cs_kw: .long 0
cs_rx: .long 0
cs_rw: .long 0
cs_cy: .long 0                  # the key card's top
cs_cardh: .long 0               # and its height
cs_pin_n: .long 0               # labels drawn this frame (their ids)
cs_narrow: .long 0              # the groups as a strip above the keys (a narrow page)
cs_ox: .long 0                  # the preview's origin
cs_oy: .long 0
cs_curx: .long 0
cs_swatch_n: .long 0
cs_swatches: .zero 4 * CS_SWATCHES
.p2align 4
cs_svbuf: .zero 4 * CS_SV_MAX

.data
.p2align 3
cs_pk_slot: .long -1            # the key cs_pk_orig is for
cs_theme: .quad -1              # the registry index edited
cs_hue_slot: .long -1
cs_tf_fmt: .long -1
cs_tf_slot: .long -1
cs_svb_hue: .long -1            # the square's pixels: for this hue and size

.text

# ---------------- the theme being edited ----------------

# cs_load(index): that registry theme, as its file has it
cs_load:
    PROLOGUE
    mov rbx, rdi
    mov rdi, rbx
    lea rsi, [rip + cs_vals]
    lea rdx, [rip + cs_def]
    lea rcx, [rip + cs_dark]
    call theme_parse_entry
    mov [rip + cs_theme], rbx
    mov dword ptr [rip + cs_loaded], 1
    call cs_mark_saved
    mov dword ptr [rip + cs_tf_slot], -1
    mov dword ptr [rip + cs_hue_slot], -1
    call cs_apply
    EPILOGUE

# cs_mark_saved(): what is edited is what the file holds
cs_mark_saved:
    PROLOGUE
    lea rdi, [rip + cs_saved]
    lea rsi, [rip + cs_vals]
    mov edx, 4 * T_COUNT
    call memcpy
    mov rax, [rip + cs_def]
    mov [rip + cs_saved_def], rax
    mov rax, [rip + cs_def + 8]
    mov [rip + cs_saved_def + 8], rax
    mov eax, [rip + cs_dark]
    mov [rip + cs_saved_dark], eax
    EPILOGUE

# cs_apply(): the edits show in every window
cs_apply:
    PROLOGUE
    lea rdi, [rip + cs_vals]
    lea rsi, [rip + cs_def]
    mov edx, [rip + cs_dark]
    call theme_live
    lea rdi, [rip + cs_real]
    lea rsi, [rip + g_theme]
    mov edx, 4 * T_COUNT
    call memcpy
    call cs_dirty
    mov [rip + cs_live], eax
    EPILOGUE

# cs_sync(): the page edits the theme shown; another theme picked meanwhile is loaded (edits to the
#   one before are dropped)
cs_sync:
    PROLOGUE
    call theme_shown_index
    cmp dword ptr [rip + cs_loaded], 0
    je 1f
    cmp rax, [rip + cs_theme]
    je 9f
1:  mov rdi, rax
    call cs_load
9:  EPILOGUE

# cs_slot_dirty(slot) -> eax 1 when the slot differs from the file
cs_slot_dirty:
    xor eax, eax
    xor ecx, ecx
    xor edx, edx
    bt qword ptr [rip + cs_def + 8 * 0], rdi       # bt on memory takes the bit offset as is
    setc cl
    bt qword ptr [rip + cs_saved_def + 8 * 0], rdi
    setc dl
    cmp ecx, edx
    jne 1f
    test ecx, ecx
    jz 2f
    lea rcx, [rip + cs_vals]
    mov ecx, [rcx + rdi*4]
    lea rdx, [rip + cs_saved]
    cmp ecx, [rdx + rdi*4]
    je 2f
1:  mov eax, 1
2:  ret

# cs_dirty() -> eax the number of keys that differ from the file
cs_dirty:
    PROLOGUE
    xor ebx, ebx
    xor r12d, r12d
1:  cmp ebx, T_COUNT
    jae 9f
    mov edi, ebx
    call cs_slot_dirty
    add r12d, eax
    inc ebx
    jmp 1b
9:  mov eax, r12d
    EPILOGUE

# cs_set(slot, argb): the key's color, given in the file from now on
cs_set:
    PROLOGUE
    lea rax, [rip + cs_vals]
    mov [rax + rdi*4], esi
    bts qword ptr [rip + cs_def], rdi
    call cs_apply
    EPILOGUE

# cs_set_color(argb): the chosen key's color, when it changes
cs_set_color:
    PROLOGUE
    mov ebx, edi
    mov edi, [rip + cs_sel]
    lea rax, [rip + cs_real]
    cmp [rax + rdi*4], ebx
    jne 1f
    bt qword ptr [rip + cs_def], rdi
    jc 9f
1:  mov esi, ebx
    call cs_set
9:  EPILOGUE

# cs_revert(): the file's colors again
cs_revert:
    PROLOGUE
    lea rdi, [rip + cs_vals]
    lea rsi, [rip + cs_saved]
    mov edx, 4 * T_COUNT
    call memcpy
    mov rax, [rip + cs_saved_def]
    mov [rip + cs_def], rax
    mov rax, [rip + cs_saved_def + 8]
    mov [rip + cs_def + 8], rax
    mov eax, [rip + cs_saved_dark]
    mov [rip + cs_dark], eax
    mov dword ptr [rip + cs_tf_slot], -1
    call cs_apply
    EPILOGUE

# cs_undo_slot(slot): that key as the file has it
cs_undo_slot:
    PROLOGUE
    lea rax, [rip + cs_saved]
    mov ecx, [rax + rdi*4]
    lea rax, [rip + cs_vals]
    mov [rax + rdi*4], ecx
    btr qword ptr [rip + cs_def], rdi
    bt qword ptr [rip + cs_saved_def], rdi
    jnc 1f
    bts qword ptr [rip + cs_def], rdi
1:  mov dword ptr [rip + cs_tf_slot], -1
    call cs_apply
    EPILOGUE

# cs_derive_slot(slot): the file leaves the key out; it is derived from the others
cs_derive_slot:
    PROLOGUE
    btr qword ptr [rip + cs_def], rdi
    mov dword ptr [rip + cs_tf_slot], -1
    call cs_apply
    EPILOGUE

# group_of(slot) -> eax its group
group_of:
    lea rcx, [rip + gslots]
    xor edx, edx
1:  cmp edx, T_COUNT
    jae 8f
    movzx eax, byte ptr [rcx + rdx]
    cmp eax, edi
    je 2f
    inc edx
    jmp 1b
8:  xor edx, edx
2:  lea rcx, [rip + gstart]
    mov eax, CS_GROUPS - 1
3:  movzx r8d, byte ptr [rcx + rax]
    cmp edx, r8d
    jae 9f
    dec eax
    jmp 3b
9:  ret

# cs_select(slot): the key chosen, its group shown, its row in view
cs_select:
    PROLOGUE
    mov ebx, edi
    cmp ebx, T_COUNT
    jae 9f
    mov [rip + cs_sel], ebx
    call group_of
    cmp eax, [rip + cs_group]
    je 1f
    mov [rip + cs_group], eax
    mov dword ptr [rip + cs_kscroll], 0
1:  mov edi, eax
    mov esi, ebx
    call row_index                  # eax the row
    mov r12d, eax
    mov edi, 36
    call sc
    mov r13d, eax                   # a row's height
    imul r12d, r13d
    cmp r12d, [rip + cs_kscroll]
    jge 2f
    mov [rip + cs_kscroll], r12d
2:  add r12d, r13d
    mov eax, r12d
    sub eax, [rip + cs_klh]
    cmp eax, [rip + cs_kscroll]
    jle 3f
    mov [rip + cs_kscroll], eax
3:  mov dword ptr [rip + cs_tf_slot], -1
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# row_index(group, slot) -> eax its row in the group's list
row_index:
    lea rax, [rip + gstart]
    movzx ecx, byte ptr [rax + rdi]
    xor eax, eax
    lea rdx, [rip + gslots]
1:  movzx r8d, byte ptr [rdx + rcx]
    cmp r8d, esi
    je 9f
    inc ecx
    inc eax
    cmp eax, 64
    jb 1b
    xor eax, eax
9:  ret

# FN cspage_tick(): once per frame: closing the tab unsaved puts the file's colors back
FN cspage_tick
    PROLOGUE
    cmp dword ptr [rip + cs_live], 0
    je 9f
    call cs_tab_index
    test rax, rax
    jns 9f
    call cs_revert
9:  EPILOGUE

# cs_tab_index() -> rax the page's tab, or -1
cs_tab_index:
    PROLOGUE
    xor ebx, ebx
1:  cmp rbx, [rip + g_tabs + VEC_len]
    jae 8f
    mov rdi, rbx
    call tab_at
    cmp qword ptr [rax + TAB_kind], TAB_COLORS
    je 9f
    inc rbx
    jmp 1b
8:  mov rbx, -1
9:  mov rax, rbx
    EPILOGUE

# FN cmd_color_scheme(): the Color Scheme page, in its tab (focused if it is open)
FN cmd_color_scheme
    PROLOGUE
    call cs_sync
    call cs_tab_index
    test rax, rax
    js 1f
    mov rdi, rax
    call app_activate_tab
    jmp 9f
1:  xor edi, edi
    mov esi, TAB_COLORS
    call app_add_tab
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# ---------------- saving ----------------

# is_user_theme(TH*) -> eax 1 when its file is in ~/.config/flint/themes (saved in place)
is_user_theme:
    PROLOGUE
    mov rbx, [rdi + TH_path]
    test rbx, rbx
    jz 8f
    lea rdi, [rip + cs_path]
    call sb_clear
    call config_dir
    lea rdi, [rip + cs_path]
    mov rsi, rax
    call sb_push_cstr
    lea rdi, [rip + cs_path]
    lea rsi, [rip + .Ls_themes_dir]
    call sb_push_cstr
    mov rcx, [rip + cs_path + SB_len]
    mov rsi, [rip + cs_path + SB_ptr]
    xor edx, edx
1:  cmp rdx, rcx
    jae 9f
    mov al, [rbx + rdx]
    cmp al, [rsi + rdx]
    jne 8f
    inc rdx
    jmp 1b
8:  xor eax, eax
    EPILOGUE
9:  mov eax, 1
    EPILOGUE

# push_key(slot): "key            = #rrggbb\n" into cs_file
push_key:
    PROLOGUE
    mov ebx, edi
    call theme_slot_name
    mov r12, rax
    lea rdi, [rip + cs_file]
    mov rsi, r12
    call sb_push_cstr
    mov rdi, r12
    call strlen
    mov r13, rax
1:  cmp r13, 15
    jae 2f
    lea rdi, [rip + cs_file]
    mov esi, ' '
    call sb_push_byte
    inc r13
    jmp 1b
2:  lea rdi, [rip + cs_file]
    lea rsi, [rip + .Ls_eq]
    call sb_push_cstr
    lea rax, [rip + cs_vals]
    mov esi, [rax + rbx*4]
    lea rdi, [rip + cs_file]
    call push_hex
    lea rdi, [rip + cs_file]
    mov esi, 10
    call sb_push_byte
    EPILOGUE

# push_range(first, end, header cstr or 0): the defined keys of [first, end), after the header when
#   there are any
push_range:
    PROLOGUE
    mov ebx, edi
    mov r12d, esi
    mov r13, rdx
1:  cmp ebx, r12d
    jae 9f
    bt qword ptr [rip + cs_def], rbx
    jnc 3f
    test r13, r13
    jz 2f
    lea rdi, [rip + cs_file]
    mov rsi, r13
    call sb_push_cstr
    xor r13d, r13d
2:  mov edi, ebx
    call push_key
3:  inc ebx
    jmp 1b
9:  EPILOGUE

# cs_save(): the .theme file written (a copy for a built-in or an extension's theme, which then
#   becomes the theme), and the page's colors become the saved ones
cs_save:
    PROLOGUE
    mov rdi, [rip + cs_theme]
    call theme_entry
    mov rbx, rax
    mov rdi, rbx
    call is_user_theme
    mov r12d, eax
    lea rdi, [rip + cs_file]
    call sb_clear
    lea rdi, [rip + cs_file]
    lea rsi, [rip + .Ls_name_eq]
    call sb_push_cstr
    lea rdi, [rip + cs_file]
    mov rsi, [rbx + TH_name]
    call sb_push_cstr
    test r12d, r12d
    jnz 1f
    lea rdi, [rip + cs_file]
    lea rsi, [rip + .Ls_custom_name]
    call sb_push_cstr
1:  lea rdi, [rip + cs_file]
    lea rsi, [rip + .Ls_kind_dark]
    cmp dword ptr [rip + cs_dark], 0
    jne 2f
    lea rsi, [rip + .Ls_kind_light]
2:  call sb_push_cstr
    xor edi, edi
    mov esi, T_SYN
    xor edx, edx
    call push_range
    mov edi, T_TERM + 16
    mov esi, T_COUNT
    xor edx, edx
    call push_range
    mov edi, T_SYN
    mov esi, T_TERM
    lea rdx, [rip + .Ls_syntax_hdr]
    call push_range
    mov edi, T_TERM
    mov esi, T_TERM + 16
    lea rdx, [rip + .Ls_terminal_hdr]
    call push_range
    # where
    lea rdi, [rip + cs_path]
    call sb_clear
    test r12d, r12d
    jz 3f
    lea rdi, [rip + cs_path]
    mov rsi, [rbx + TH_path]
    call sb_push_cstr
    jmp 4f
3:  call config_dir
    lea rdi, [rip + cs_path]
    mov rsi, rax
    call sb_push_cstr
    lea rdi, [rip + cs_path]
    lea rsi, [rip + .Ls_themes_dir]
    call sb_push_cstr
    lea rdi, [rip + cs_path]
    mov rsi, [rbx + TH_id]
    call sb_push_cstr
    lea rdi, [rip + cs_path]
    lea rsi, [rip + .Ls_custom_file]
    call sb_push_cstr
4:  lea rdi, [rip + cs_path]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + cs_path + SB_ptr]
    call mkdir_parent
    mov rdi, [rip + cs_path + SB_ptr]
    mov rsi, [rip + cs_file + SB_ptr]
    mov rdx, [rip + cs_file + SB_len]
    call file_write_all
    test rax, rax
    jns 5f
    lea rdi, [rip + .Ls_not_saved]
    call app_toast
    jmp 9f
5:  test r12d, r12d
    jnz 6f
    mov rdi, [rip + cs_path + SB_ptr]
    call theme_register_file
    mov r13, rax
    call theme_slot
    mov rdi, rax
    mov rsi, r13
    call theme_set
    mov [rip + cs_theme], r13
    mov rdi, r13
    call theme_apply
6:  call cs_mark_saved
    call cs_apply
    lea rdi, [rip + cs_sb]
    call sb_clear
    lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_saved_to]
    call sb_push_cstr
    lea rdi, [rip + cs_sb]
    mov rsi, [rip + cs_path + SB_ptr]
    call sb_push_cstr
    lea rdi, [rip + cs_sb]
    xor esi, esi
    call sb_push_byte
    mov rdi, [rip + cs_sb + SB_ptr]
    call app_toast
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# ---------------- colors: text and math ----------------

# push_hex(sb, argb): "#rrggbb", "#rrggbbaa" when not opaque
push_hex:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov esi, '#'
    call sb_push_byte
    mov r13d, 20
1:  mov eax, r12d
    mov ecx, r13d
    shr eax, cl
    and eax, 15
    lea rcx, [rip + hexdig]
    movzx esi, byte ptr [rcx + rax]
    mov rdi, rbx
    call sb_push_byte
    sub r13d, 4
    jns 1b
    mov eax, r12d
    shr eax, 24
    cmp eax, 0xff
    je 9f
    mov r13d, 28
2:  mov eax, r12d
    mov ecx, r13d
    shr eax, cl
    and eax, 15
    lea rcx, [rip + hexdig]
    movzx esi, byte ptr [rcx + rax]
    mov rdi, rbx
    call sb_push_byte
    sub r13d, 4
    cmp r13d, 24
    jae 2b
9:  EPILOGUE

# push_int(sb, int): a signed decimal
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

# push_alpha(sb, alpha 0..255): "1", "0" or "0.NN"
push_alpha:
    PROLOGUE
    mov rbx, rdi
    mov eax, esi
    imul eax, eax, 100
    add eax, 127
    xor edx, edx
    mov ecx, 255
    div ecx
    mov r12d, eax                   # hundredths
    cmp r12d, 100
    jb 1f
    mov esi, '1'
    call sb_push_byte
    jmp 9f
1:  mov rdi, rbx
    mov esi, '0'
    call sb_push_byte
    test r12d, r12d
    jz 9f
    mov rdi, rbx
    mov esi, '.'
    call sb_push_byte
    mov eax, r12d
    xor edx, edx
    mov ecx, 10
    div ecx
    mov r13d, edx
    lea esi, [rax + '0']
    mov rdi, rbx
    call sb_push_byte
    test r13d, r13d
    jz 9f
    lea esi, [r13 + '0']
    mov rdi, rbx
    call sb_push_byte
9:  EPILOGUE

# hsv2rgb(h 0..1535, s 0..255, v 0..255) -> eax 0xffrrggbb
hsv2rgb:
    push rbx
    push r12
    push r13
    mov r8d, edx                    # v
    mov r9d, esi                    # s
    mov eax, edi
    shr eax, 8
    mov r10d, eax                   # the sixth
    mov r11d, edi
    and r11d, 255                   # f
    # p = v (255 - s) / 255
    mov eax, 255
    sub eax, r9d
    imul eax, r8d
    xor edx, edx
    mov ecx, 255
    div ecx
    mov ebx, eax                    # p
    # q = v (255 - s f / 255) / 255
    mov eax, r9d
    imul eax, r11d
    xor edx, edx
    div ecx
    mov edx, 255
    sub edx, eax
    mov eax, edx
    imul eax, r8d
    xor edx, edx
    div ecx
    mov r12d, eax                   # q
    # t = v (255 - s (255 - f) / 255) / 255
    mov eax, 255
    sub eax, r11d
    imul eax, r9d
    xor edx, edx
    div ecx
    mov edx, 255
    sub edx, eax
    mov eax, edx
    imul eax, r8d
    xor edx, edx
    div ecx
    mov r13d, eax                   # t
    # (r, g, b) by the sixth: v t p, q v p, p v t, p q v, t p v, v p q
    cmp r10d, 0
    jne 1f
    mov eax, r8d
    mov ecx, r13d
    mov edx, ebx
    jmp 7f
1:  cmp r10d, 1
    jne 2f
    mov eax, r12d
    mov ecx, r8d
    mov edx, ebx
    jmp 7f
2:  cmp r10d, 2
    jne 3f
    mov eax, ebx
    mov ecx, r8d
    mov edx, r13d
    jmp 7f
3:  cmp r10d, 3
    jne 4f
    mov eax, ebx
    mov ecx, r12d
    mov edx, r8d
    jmp 7f
4:  cmp r10d, 4
    jne 5f
    mov eax, r13d
    mov ecx, ebx
    mov edx, r8d
    jmp 7f
5:  mov eax, r8d
    mov ecx, ebx
    mov edx, r12d
7:  shl eax, 16
    shl ecx, 8
    or eax, ecx
    or eax, edx
    or eax, 0xff000000
    pop r13
    pop r12
    pop rbx
    ret

# rgb2hsv(argb) -> eax h 0..1535, edx s 0..255, ecx v 0..255
rgb2hsv:
    push rbx
    push r12
    push r13
    mov r8d, edi
    shr r8d, 16
    and r8d, 255                    # r
    mov r9d, edi
    shr r9d, 8
    and r9d, 255                    # g
    mov r10d, edi
    and r10d, 255                   # b
    mov ebx, r8d                    # max
    cmp r9d, ebx
    cmova ebx, r9d
    cmp r10d, ebx
    cmova ebx, r10d
    mov r12d, r8d                   # min
    cmp r9d, r12d
    cmovb r12d, r9d
    cmp r10d, r12d
    cmovb r12d, r10d
    mov r13d, ebx
    sub r13d, r12d                  # d
    xor r11d, r11d                  # s
    test ebx, ebx
    jz 1f
    mov eax, r13d
    imul eax, eax, 255
    xor edx, edx
    div ebx
    mov r11d, eax
1:  xor eax, eax
    test r13d, r13d
    jz 6f
    cmp ebx, r8d
    jne 2f
    mov eax, r9d                    # 256 (g - b) / d
    sub eax, r10d
    shl eax, 8
    cdq
    idiv r13d
    jmp 5f
2:  cmp ebx, r9d
    jne 3f
    mov eax, r10d                   # 512 + 256 (b - r) / d
    sub eax, r8d
    shl eax, 8
    cdq
    idiv r13d
    add eax, 512
    jmp 5f
3:  mov eax, r8d                    # 1024 + 256 (r - g) / d
    sub eax, r9d
    shl eax, 8
    cdq
    idiv r13d
    add eax, 1024
5:  test eax, eax
    jns 51f
    add eax, 1536
51: cmp eax, 1536
    jb 6f
    sub eax, 1536
6:  mov edx, r11d
    mov ecx, ebx
    pop r13
    pop r12
    pop rbx
    ret

# hsl2rgb(h 0..359, s 0..100, l 0..100) -> eax 0xffrrggbb
hsl2rgb:
    PROLOGUE
    mov ebx, edi
    imul r12d, edx, 10              # L
    imul r13d, esi, 10              # S
    mov ecx, 1000
    sub ecx, r12d
    cmp ecx, r12d
    cmova ecx, r12d
    mov eax, r13d
    imul eax, ecx
    xor edx, edx
    mov ecx, 1000
    div ecx
    add eax, r12d
    mov r14d, eax                   # V
    xor r15d, r15d
    test r14d, r14d
    jz 1f
    mov eax, r14d
    sub eax, r12d
    imul eax, eax, 2000
    xor edx, edx
    div r14d
    mov r15d, eax                   # Sv
1:  mov eax, ebx
    imul eax, eax, 1536
    xor edx, edx
    mov ecx, 360
    div ecx
    cmp eax, 1535
    jbe 2f
    mov eax, 1535
2:  mov ebx, eax
    mov eax, r15d
    imul eax, eax, 255
    xor edx, edx
    mov ecx, 1000
    div ecx
    cmp eax, 255
    jbe 3f
    mov eax, 255
3:  mov esi, eax
    mov eax, r14d
    imul eax, eax, 255
    xor edx, edx
    div ecx
    cmp eax, 255
    jbe 4f
    mov eax, 255
4:  mov edx, eax
    mov edi, ebx
    call hsv2rgb
    EPILOGUE

# hsl_of(argb) -> eax h 0..359, edx s 0..100, ecx l 0..100
hsl_of:
    PROLOGUE
    call rgb2hsv                    # eax h 0..1535, edx s, ecx v (0..255)
    mov ebx, eax
    mov r13d, edx
    imul eax, ecx, 1000
    xor edx, edx
    mov ecx, 255
    div ecx
    mov r12d, eax                   # V 0..1000
    imul eax, r13d, 1000
    xor edx, edx
    div ecx
    mov r13d, eax                   # Sv 0..1000
    mov eax, 2000                   # L = V (2000 - Sv) / 2000
    sub eax, r13d
    imul eax, r12d
    xor edx, edx
    mov ecx, 2000
    div ecx
    mov r14d, eax                   # L
    mov ecx, 1000
    sub ecx, r14d
    cmp ecx, r14d
    cmova ecx, r14d                 # min(L, 1000 - L)
    xor r15d, r15d
    test ecx, ecx
    jz 1f
    mov eax, r12d                   # Sl = (V - L) 1000 / min
    sub eax, r14d
    imul eax, eax, 1000
    xor edx, edx
    div ecx
    mov r15d, eax
1:  imul eax, ebx, 360              # h 0..359
    xor edx, edx
    mov ecx, 1536
    div ecx
    mov ebx, eax
    lea eax, [r15 + 5]
    xor edx, edx
    mov ecx, 10
    div ecx
    cmp eax, 100
    jbe 2f
    mov eax, 100
2:  mov r15d, eax
    lea eax, [r14 + 5]
    xor edx, edx
    div ecx
    mov ecx, eax
    mov eax, ebx
    mov edx, r15d
    EPILOGUE

# ---------------- parsing what is typed ----------------

# skip_sep(): past spaces, commas and slashes
skip_sep:
    mov rax, [rip + cs_pp]
1:  cmp rax, [rip + cs_pe]
    jae 9f
    movzx ecx, byte ptr [rax]
    cmp ecx, ' '
    je 2f
    cmp ecx, ','
    je 2f
    cmp ecx, '/'
    je 2f
    cmp ecx, 9
    jne 9f
2:  inc rax
    jmp 1b
9:  mov [rip + cs_pp], rax
    ret

# read_num() -> eax the number times 1000, edx 1 when a % followed, ecx 1 when there was one
read_num:
    PROLOGUE
    call skip_sep
    mov rbx, [rip + cs_pp]
    xor r12d, r12d                  # the value * 1000
    xor r13d, r13d                  # digits seen
    mov r14d, 1000                  # after the point: the weight
    xor r15d, r15d                  # a point seen
1:  cmp rbx, [rip + cs_pe]
    jae 5f
    movzx eax, byte ptr [rbx]
    cmp eax, '.'
    jne 2f
    mov r15d, 1
    inc rbx
    jmp 1b
2:  sub eax, '0'
    cmp eax, 9
    ja 5f
    inc r13d
    test r15d, r15d
    jnz 3f
    imul r12d, r12d, 10
    imul eax, eax, 1000
    add r12d, eax
    jmp 4f
3:  mov ecx, r14d
    push rax
    mov eax, r14d
    xor edx, edx
    mov ecx, 10
    div ecx
    mov r14d, eax
    pop rax
    imul eax, r14d
    add r12d, eax
4:  inc rbx
    cmp r12d, 100000000
    jb 1b
    jmp 5f
5:  xor edx, edx
    cmp rbx, [rip + cs_pe]
    jae 6f
    cmp byte ptr [rbx], '%'
    jne 6f
    mov edx, 1
    inc rbx
6:  cmp rbx, [rip + cs_pe]          # deg after a hue
    jae 7f
    cmp byte ptr [rbx], 'd'
    jne 7f
    add rbx, 3
    cmp rbx, [rip + cs_pe]
    jbe 7f
    mov rbx, [rip + cs_pe]
7:  mov [rip + cs_pp], rbx
    mov eax, r12d
    xor ecx, ecx
    test r13d, r13d
    setnz cl
    EPILOGUE

# clamp255(v1000 eax) -> eax 0..255
clamp255:
    xor edx, edx
    mov ecx, 1000
    div ecx
    cmp eax, 255
    jbe 1f
    mov eax, 255
1:  ret

# read_alpha() -> eax 0..255 (255 when none)
read_alpha:
    PROLOGUE
    call read_num
    test ecx, ecx
    jnz 1f
    mov eax, 255
    EPILOGUE
1:  test edx, edx
    jz 2f
    imul eax, eax, 255              # percent * 1000, rounded
    add eax, 50000
    xor edx, edx
    mov ecx, 100000
    div ecx
    jmp 3f
2:  imul eax, eax, 255
    add eax, 500
    xor edx, edx
    mov ecx, 1000
    div ecx
3:  cmp eax, 255
    jbe 4f
    mov eax, 255
4:  EPILOGUE

# starts(prefix cstr) -> eax 1 when the text at cs_pp begins with it (case ignored); it is passed
starts:
    mov rsi, [rip + cs_pp]
    xor ecx, ecx
1:  movzx eax, byte ptr [rdi + rcx]
    test eax, eax
    jz 8f
    lea rdx, [rsi + rcx]
    cmp rdx, [rip + cs_pe]
    jae 9f
    movzx edx, byte ptr [rdx]
    or edx, 0x20
    cmp eax, edx
    jne 9f
    inc ecx
    jmp 1b
8:  add rsi, rcx
    mov [rip + cs_pp], rsi
    mov eax, 1
    ret
9:  xor eax, eax
    ret

# cs_parse(ptr, len) -> eax argb, edx 1 when it is a color: #rrggbb, #rrggbbaa, rrggbb, rgb(r, g, b),
#   rgba(r, g, b, a), hsl(h, s%, l%), hsla(...); commas, spaces or a slash between
cs_parse:
    PROLOGUE
    lea rax, [rdi + rsi]
    mov [rip + cs_pe], rax
    mov [rip + cs_pp], rdi
    call skip_sep
    mov rax, [rip + cs_pe]          # trailing spaces off
1:  cmp rax, [rip + cs_pp]
    jbe 2f
    cmp byte ptr [rax - 1], ' '
    jne 2f
    dec rax
    jmp 1b
2:  mov [rip + cs_pe], rax
    lea rdi, [rip + .Ls_rgba]
    call starts
    test eax, eax
    jnz .Lp_rgb
    lea rdi, [rip + .Ls_rgb]
    call starts
    test eax, eax
    jnz .Lp_rgb
    lea rdi, [rip + .Ls_hsla]
    call starts
    test eax, eax
    jnz .Lp_hsl
    lea rdi, [rip + .Ls_hsl]
    call starts
    test eax, eax
    jnz .Lp_hsl
    # hex, with or without its #
    mov rsi, [rip + cs_pp]
    mov rdx, [rip + cs_pe]
    sub rdx, rsi
    cmp rdx, 0
    je 8f
    cmp byte ptr [rsi], '#'
    jne 3f
    inc rsi
    dec rdx
3:  cmp rdx, 6
    je 4f
    cmp rdx, 8
    jne 8f
4:  mov r12, rdx
    mov byte ptr [rip + cs_numbuf], '#'
    lea rdi, [rip + cs_numbuf + 1]
    mov rcx, rdx
    rep movsb
    lea rdi, [rip + cs_numbuf]
    lea rsi, [r12 + 1]
    call parse_color
    test edx, edx
    jz 8f
    EPILOGUE
.Lp_rgb:
    call read_num
    call clamp255
    mov ebx, eax
    call read_num
    call clamp255
    mov r12d, eax
    call read_num
    test ecx, ecx
    jz 8f
    call clamp255
    mov r13d, eax
    call read_alpha
    shl eax, 24
    shl ebx, 16
    shl r12d, 8
    or eax, ebx
    or eax, r12d
    or eax, r13d
    mov edx, 1
    EPILOGUE
.Lp_hsl:
    call read_num
    xor edx, edx
    mov ecx, 1000
    div ecx
    xor edx, edx
    mov ecx, 360
    div ecx
    mov ebx, edx                    # h mod 360
    call read_num
    xor edx, edx
    mov ecx, 1000
    div ecx
    cmp eax, 100
    jbe 6f
    mov eax, 100
6:  mov r12d, eax
    call read_num
    test ecx, ecx
    jz 8f
    xor edx, edx
    mov ecx, 1000
    div ecx
    cmp eax, 100
    jbe 7f
    mov eax, 100
7:  mov r13d, eax
    call read_alpha
    mov r14d, eax
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    call hsl2rgb
    and eax, 0x00ffffff
    shl r14d, 24
    or eax, r14d
    mov edx, 1
    EPILOGUE
8:  xor eax, eax
    xor edx, edx
    EPILOGUE

# ---------------- small drawing pieces ----------------

# dump_at(prefix cstr, name cstr or 0, x, y, w, h): "PREFIX[ NAME] at=X,Y,W,H" into the dump
dump_at:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov [rsp], edx
    mov [rsp + 4], ecx
    mov r13d, r8d
    mov r14d, r9d
    lea rdi, [rip + cs_dump]
    mov rsi, rbx
    call sb_push_cstr
    test r12, r12
    jz 1f
    lea rdi, [rip + cs_dump]
    mov esi, ' '
    call sb_push_byte
    lea rdi, [rip + cs_dump]
    mov rsi, r12
    call sb_push_cstr
1:  lea rdi, [rip + cs_dump]
    lea rsi, [rip + .Ls_at]
    call sb_push_cstr
    lea rdi, [rip + cs_dump]
    mov esi, [rsp]
    call push_int
    lea rdi, [rip + cs_dump]
    mov esi, ','
    call sb_push_byte
    lea rdi, [rip + cs_dump]
    mov esi, [rsp + 4]
    call push_int
    lea rdi, [rip + cs_dump]
    mov esi, ','
    call sb_push_byte
    lea rdi, [rip + cs_dump]
    mov esi, r13d
    call push_int
    lea rdi, [rip + cs_dump]
    mov esi, ','
    call sb_push_byte
    lea rdi, [rip + cs_dump]
    mov esi, r14d
    call push_int
    lea rdi, [rip + cs_dump]
    mov esi, 10
    call sb_push_byte
    EPILOGUE

# sbz() -> cstr: cs_sb's bytes with a NUL after them
sbz:
    PROLOGUE
    lea rdi, [rip + cs_sb]
    xor esi, esi
    call sb_push_byte
    dec qword ptr [rip + cs_sb + SB_len]
    mov rax, [rip + cs_sb + SB_ptr]
    EPILOGUE

# text_w(face, cstr) -> eax its width
text_w:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rsi
    call strlen
    mov rdi, rbx
    mov rsi, r12
    mov rdx, rax
    call text_width
    EPILOGUE

# label_w(cstr) -> a button's width for it
label_w:
    PROLOGUE
    mov rsi, rdi
    lea rdi, [rip + g_face_ui]
    call text_w
    add eax, [rip + g_mt + 4*MI_24]
    EPILOGUE

# btn(id, x, y, label, style) -> eax UB bits, edx its width: 28 high, style 0 plain, 1 the accent,
#   3 chosen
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
    M r8d, MI_28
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
    M ecx, MI_28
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
    M r8d, MI_28
    mov r9, r14
    call ui_text_center
    add rsp, 16
    lea rdi, [rip + .Ls_button]
    mov rsi, r14
    mov edx, r12d
    mov ecx, r13d
    mov r8d, r15d
    M r9d, MI_28
    call dump_at
    test dword ptr [rsp + 4], UB_CLICK
    jz 6f
    mov dword ptr [rip + g_dirty], 1
6:  mov eax, [rsp + 4]
    mov edx, r15d
    EPILOGUE

# outline(x, y, w, h, argb): a 2 px frame without a ground
outline:
    PROLOGUE 16
    mov [rsp], edi
    mov [rsp + 4], esi
    mov r12d, edx
    mov r13d, ecx
    mov r14d, r8d
    M r15d, MI_2
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, r12d
    mov ecx, r15d
    mov r8d, r14d
    call gfx_fill
    mov edi, [rsp]
    mov esi, [rsp + 4]
    add esi, r13d
    sub esi, r15d
    mov edx, r12d
    mov ecx, r15d
    mov r8d, r14d
    call gfx_fill
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, r15d
    mov ecx, r13d
    mov r8d, r14d
    call gfx_fill
    mov edi, [rsp]
    add edi, r12d
    sub edi, r15d
    mov esi, [rsp + 4]
    mov edx, r15d
    mov ecx, r13d
    mov r8d, r14d
    call gfx_fill
    EPILOGUE

# txt(face, x, y, h, cstr, argb) -> eax the x after it
txt:
    jmp ui_text_c

# real(slot) -> eax the color shown (no blink)
.macro REAL reg, slotreg
    lea r11, [rip + cs_real]
    mov \reg, [r11 + \slotreg * 4]
.endm

# ---------------- the page ----------------

# FN cspage_draw(x, y, w, h)
FN cspage_draw
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    call cs_sync
    lea rdi, [rip + cs_dump]
    call sb_clear
    mov dword ptr [rip + cs_pin_n], 0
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
    mov eax, [rsp]
    add eax, [rip + g_mt + 4*MI_32]
    mov [rip + cs_left], eax
    mov eax, [rsp + 4]
    add eax, [rip + g_mt + 4*MI_24]
    mov [rip + cs_top], eax
    mov eax, [rsp]
    add eax, [rsp + 8]
    sub eax, [rip + g_mt + 4*MI_32]
    mov [rip + cs_right], eax
    mov eax, [rsp + 4]
    add eax, [rsp + 12]
    sub eax, [rip + g_mt + 4*MI_16]
    mov [rip + cs_bottom], eax
    call draw_header
    mov eax, [rip + cs_top]
    add eax, [rip + g_mt + 4*MI_40]
    add eax, [rip + g_mt + 4*MI_20]
    add eax, [rip + g_mt + 4*MI_20]
    mov [rip + cs_by], eax
    mov eax, [rip + cs_left]
    mov [rip + cs_gx], eax
    mov edi, 170
    call sc
    mov [rip + cs_gw], eax
    mov edi, 330
    call sc
    mov [rip + cs_kw], eax
    # room for groups, keys and the preview side by side? Otherwise the groups go above the keys
    mov edi, 520
    call sc
    mov ebx, eax
    add ebx, [rip + cs_gw]
    add ebx, [rip + cs_kw]
    add ebx, [rip + g_mt + 4*MI_40]
    mov ecx, [rip + cs_right]
    sub ecx, [rip + cs_left]
    xor eax, eax
    cmp ecx, ebx
    setl al
    mov [rip + cs_narrow], eax
    test eax, eax
    jz 1f
    call draw_group_strip
    M eax, MI_28
    add eax, [rip + g_mt + 4*MI_12]
    add [rip + cs_by], eax
    mov eax, [rip + cs_left]
    mov [rip + cs_kx], eax
    mov edi, 520                    # the keys narrower, down to 240, before the preview is cut
    call sc
    mov ecx, [rip + cs_right]
    sub ecx, [rip + cs_left]
    sub ecx, eax
    sub ecx, [rip + g_mt + 4*MI_24]
    cmp ecx, [rip + cs_kw]
    jge 2f
    mov [rip + cs_kw], ecx
    mov edi, 240
    call sc
    cmp [rip + cs_kw], eax
    jge 2f
    mov [rip + cs_kw], eax
    jmp 2f
1:  mov eax, [rip + cs_gx]
    add eax, [rip + cs_gw]
    add eax, [rip + g_mt + 4*MI_16]
    mov [rip + cs_kx], eax
    call draw_groups
2:  mov eax, [rip + cs_kx]
    add eax, [rip + cs_kw]
    add eax, [rip + g_mt + 4*MI_24]
    mov [rip + cs_rx], eax
    mov ecx, [rip + cs_right]
    sub ecx, eax
    mov [rip + cs_rw], ecx
    call draw_keys
    call draw_card
    mov eax, [rip + cs_sel]
    lea rcx, [rip + key_comp_a]
    cmp byte ptr [rcx + rax], NO
    je 3f
    call draw_components
    jmp 4f
3:  call draw_samples
4:
    cmp dword ptr [rip + cs_pk_open], 0
    je 1f
    call draw_picker
    jmp 2f
1:  mov dword ptr [rip + cs_pk_w], 0
2:  call gfx_clip_pop
    EPILOGUE

# draw_header(): the title, which theme and its file, Revert and Save
draw_header:
    PROLOGUE 16
    lea rdi, [rip + g_face_big]
    mov esi, [rip + cs_left]
    mov edx, [rip + cs_top]
    M ecx, MI_40
    lea r8, [rip + .Lt_title]
    COLOR r9d, T_FG
    call txt
    # "NAME · its file" (or that Save keeps a copy)
    lea rdi, [rip + cs_sb]
    call sb_clear
    mov rdi, [rip + cs_theme]
    call theme_entry
    mov rbx, rax
    lea rdi, [rip + cs_sb]
    mov rsi, [rbx + TH_name]
    call sb_push_cstr
    lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_sep]
    call sb_push_cstr
    mov rdi, rbx
    call is_user_theme
    test eax, eax
    jz 1f
    lea rdi, [rip + cs_sb]
    mov rsi, [rbx + TH_path]
    call sb_push_cstr
    jmp 2f
1:  lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_copy_note]
    call sb_push_cstr
2:  lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_live_note]
    call sb_push_cstr
    call sbz
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rip + cs_left]
    mov edx, [rip + cs_top]
    add edx, [rip + g_mt + 4*MI_40]
    M ecx, MI_20
    COLOR r9d, T_MUTED
    call txt
    # Save and Revert, right-aligned
    call cs_dirty
    mov r12d, eax
    lea r13, [rip + .Lb_saved]
    xor r14d, r14d
    test r12d, r12d
    jz 3f
    lea r13, [rip + .Lb_save]
    mov r14d, 1
3:  mov rdi, r13
    call label_w
    mov r15d, [rip + cs_right]
    sub r15d, eax
    mov edi, ID_CS + 1
    mov esi, r15d
    mov edx, [rip + cs_top]
    add edx, [rip + g_mt + 4*MI_6]
    mov rcx, r13
    mov r8d, r14d
    call btn
    test eax, UB_CLICK
    jz 4f
    test r12d, r12d
    jz 4f
    call cs_save
4:  lea rdi, [rip + .Lb_revert]
    call label_w
    sub r15d, eax
    sub r15d, [rip + g_mt + 4*MI_8]
    mov edi, ID_CS + 2
    mov esi, r15d
    mov edx, [rip + cs_top]
    add edx, [rip + g_mt + 4*MI_6]
    lea rcx, [rip + .Lb_revert]
    xor r8d, r8d
    call btn
    test eax, UB_CLICK
    jz 5f
    test r12d, r12d
    jz 5f
    call cs_revert
5:  EPILOGUE

# draw_groups(): the groups, with how many keys each has and how many are edited
draw_groups:
    PROLOGUE 16
    xor ebx, ebx
1:  cmp ebx, CS_GROUPS
    jae 9f
    M eax, MI_32
    imul eax, ebx
    add eax, [rip + cs_by]
    mov r12d, eax                   # y
    lea edi, [rbx + ID_CS + 0x10]
    mov esi, [rip + cs_gx]
    mov edx, r12d
    mov ecx, [rip + cs_gw]
    M r8d, MI_28
    call ui_hbtn
    mov r13d, eax
    test r13d, UB_CLICK
    jz 2f
    lea rax, [rip + gstart]
    movzx edi, byte ptr [rax + rbx]
    lea rax, [rip + gslots]
    movzx edi, byte ptr [rax + rdi]
    mov [rip + cs_group], ebx
    mov dword ptr [rip + cs_kscroll], 0
    mov [rip + cs_sel], edi
    mov dword ptr [rip + cs_tf_slot], -1
    mov dword ptr [rip + g_dirty], 1
2:  xor eax, eax
    cmp ebx, [rip + cs_group]
    jne 3f
    COLOR eax, T_ACTIVE
    jmp 4f
3:  test r13d, UB_HOVER
    jz 5f
    COLOR eax, T_HOVER
4:  mov r9d, eax
    mov edi, [rip + cs_gx]
    mov esi, r12d
    mov edx, [rip + cs_gw]
    M ecx, MI_28
    M r8d, MI_6
    call gfx_round_rect
5:  lea rax, [rip + group_names]
    mov r14, [rax + rbx*8]
    lea rdi, [rip + g_face_ui]
    mov esi, [rip + cs_gx]
    add esi, [rip + g_mt + 4*MI_10]
    mov edx, r12d
    M ecx, MI_28
    mov r8, r14
    COLOR r9d, T_FG
    call txt
    lea rdi, [rip + .Ls_group]
    mov rsi, r14
    mov edx, [rip + cs_gx]
    mov ecx, r12d
    mov r8d, [rip + cs_gw]
    M r9d, MI_28
    call dump_at
    # the count, and the edited ones
    lea rdi, [rip + cs_sb]
    call sb_clear
    lea rax, [rip + gstart]
    movzx r14d, byte ptr [rax + rbx]
    movzx r15d, byte ptr [rax + rbx + 1]
    xor ecx, ecx
    mov [rsp], ecx
6:  cmp r14d, r15d
    jae 7f
    lea rax, [rip + gslots]
    movzx edi, byte ptr [rax + r14]
    call cs_slot_dirty
    add [rsp], eax
    inc r14d
    jmp 6b
7:  cmp dword ptr [rsp], 0
    je 8f
    lea rdi, [rip + cs_sb]
    mov esi, [rsp]
    call push_int
    lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_edited_sep]
    call sb_push_cstr
8:  lea rcx, [rip + gstart]
    movzx eax, byte ptr [rcx + rbx + 1]
    movzx ecx, byte ptr [rcx + rbx]
    sub eax, ecx
    lea rdi, [rip + cs_sb]
    mov esi, eax
    call push_int
    call sbz
    mov r14, rax
    lea rdi, [rip + g_face_small]
    mov rsi, r14
    call text_w
    mov esi, [rip + cs_gx]
    add esi, [rip + cs_gw]
    sub esi, [rip + g_mt + 4*MI_10]
    sub esi, eax
    lea rdi, [rip + g_face_small]
    mov edx, r12d
    M ecx, MI_28
    mov r8, r14
    COLOR r9d, T_MUTED
    cmp dword ptr [rsp], 0
    je 81f
    COLOR r9d, T_ACCENT
81: call txt
    inc ebx
    jmp 1b
9:  EPILOGUE

# draw_group_strip(): the groups as a row of buttons ("Syntax 20"), for a narrow page
draw_group_strip:
    PROLOGUE 16
    mov r12d, [rip + cs_left]
    xor ebx, ebx
1:  cmp ebx, CS_GROUPS
    jae 9f
    lea rdi, [rip + cs_sb]
    call sb_clear
    lea rax, [rip + group_names]
    mov rsi, [rax + rbx*8]
    lea rdi, [rip + cs_sb]
    call sb_push_cstr
    lea rdi, [rip + cs_sb]
    mov esi, ' '
    call sb_push_byte
    lea rcx, [rip + gstart]
    movzx eax, byte ptr [rcx + rbx + 1]
    movzx ecx, byte ptr [rcx + rbx]
    sub eax, ecx
    lea rdi, [rip + cs_sb]
    mov esi, eax
    call push_int
    call sbz
    mov rcx, rax
    xor r8d, r8d
    cmp ebx, [rip + cs_group]
    jne 2f
    mov r8d, 3
2:  lea edi, [rbx + ID_CS + 0x10]
    mov esi, r12d
    mov edx, [rip + cs_by]
    call btn
    add edx, [rip + g_mt + 4*MI_6]
    add r12d, edx
    test eax, UB_CLICK
    jz 3f
    lea rax, [rip + gstart]
    movzx edi, byte ptr [rax + rbx]
    lea rax, [rip + gslots]
    movzx edi, byte ptr [rax + rdi]
    mov [rip + cs_group], ebx
    mov dword ptr [rip + cs_kscroll], 0
    mov [rip + cs_sel], edi
    mov dword ptr [rip + cs_tf_slot], -1
3:  inc ebx
    jmp 1b
9:  EPILOGUE

# draw_keys(): the group's keys: swatch, key, what it colors, its value, derived or edited
draw_keys:
    PROLOGUE 32
    mov eax, [rip + cs_bottom]
    sub eax, [rip + cs_by]
    mov [rip + cs_klh], eax
    push rax
    push rax
    COLOR eax, T_BG
    mov [rsp], rax
    mov edi, [rip + cs_kx]
    mov esi, [rip + cs_by]
    mov edx, [rip + cs_kw]
    mov ecx, [rip + cs_klh]
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    mov edi, 36
    call sc
    mov [rsp + 16], eax             # a row's height
    # the wheel
    mov edi, [rip + cs_kx]
    mov esi, [rip + cs_by]
    mov edx, [rip + cs_kw]
    mov ecx, [rip + cs_klh]
    call ui_in
    test eax, eax
    jz 1f
    mov eax, [rip + g_scroll_y]
    add [rip + cs_kscroll], eax
1:  mov ebx, [rip + cs_group]
    lea rax, [rip + gstart]
    movzx r12d, byte ptr [rax + rbx]
    movzx r13d, byte ptr [rax + rbx + 1]
    mov eax, r13d
    sub eax, r12d
    imul eax, [rsp + 16]
    add eax, [rip + g_mt + 4*MI_8]
    sub eax, [rip + cs_klh]
    jns 2f
    xor eax, eax
2:  cmp [rip + cs_kscroll], eax
    jle 3f
    mov [rip + cs_kscroll], eax
3:  cmp dword ptr [rip + cs_kscroll], 0
    jge 4f
    mov dword ptr [rip + cs_kscroll], 0
4:  mov edi, [rip + cs_kx]
    mov esi, [rip + cs_by]
    add esi, [rip + g_mt + 4*MI_1]
    mov edx, [rip + cs_kw]
    mov ecx, [rip + cs_klh]
    sub ecx, [rip + g_mt + 4*MI_2]
    call gfx_clip_push
    mov eax, [rip + cs_by]
    add eax, [rip + g_mt + 4*MI_4]
    sub eax, [rip + cs_kscroll]
    mov r14d, eax                   # the row's y
5:  cmp r12d, r13d
    jae 9f
    lea rax, [rip + gslots]
    movzx r15d, byte ptr [rax + r12]    # the slot
    mov eax, r14d
    add eax, [rsp + 16]
    cmp eax, [rip + cs_by]
    jle 8f
    mov eax, [rip + cs_by]
    add eax, [rip + cs_klh]
    cmp r14d, eax
    jge 8f
    mov edi, r15d
    mov esi, r14d
    mov edx, [rsp + 16]
    call key_row
8:  add r14d, [rsp + 16]
    inc r12d
    jmp 5b
9:  call gfx_clip_pop
    EPILOGUE

# key_row(slot, y, h): one key's row
key_row:
    PROLOGUE 32
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    mov r14d, [rip + cs_kx]
    add r14d, [rip + g_mt + 4*MI_4]     # x
    mov r15d, [rip + cs_kw]
    sub r15d, [rip + g_mt + 4*MI_8]     # w
    lea edi, [rbx + ID_CS + 0x100]
    mov esi, r14d
    mov edx, r12d
    mov ecx, r15d
    mov r8d, r13d
    call ui_hbtn
    mov [rsp], eax
    test eax, UB_CLICK
    jz 1f
    mov edi, ebx
    call cs_select
1:  xor eax, eax
    cmp ebx, [rip + cs_sel]
    jne 2f
    COLOR eax, T_ACTIVE
    jmp 3f
2:  test dword ptr [rsp], UB_HOVER
    jz 4f
    COLOR eax, T_HOVER
3:  mov r9d, eax
    mov edi, r14d
    mov esi, r12d
    mov edx, r15d
    mov ecx, r13d
    M r8d, MI_6
    call gfx_round_rect
4:  mov edi, ebx
    call theme_slot_name
    mov [rsp + 8], rax
    lea rdi, [rip + .Ls_key]
    mov rsi, rax
    mov edx, r14d
    mov ecx, r12d
    mov r8d, r15d
    mov r9d, r13d
    call dump_at
    # the swatch
    REAL eax, rbx
    push rax
    push rax
    mov edi, r14d
    add edi, [rip + g_mt + 4*MI_8]
    mov esi, r13d
    sub esi, [rip + g_mt + 4*MI_20]
    sar esi, 1
    add esi, r12d
    M edx, MI_20
    M ecx, MI_20
    M r8d, MI_4
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    # the value, right; derived or edited under it
    lea rdi, [rip + cs_sb]
    call sb_clear
    REAL esi, rbx
    lea rdi, [rip + cs_sb]
    call push_hex
    call sbz
    mov [rsp + 16], rax
    lea rdi, [rip + g_face_small]
    mov rsi, rax
    call text_w
    mov ecx, r14d
    add ecx, r15d
    sub ecx, [rip + g_mt + 4*MI_10]
    sub ecx, eax
    mov [rsp + 24], ecx             # where the value starts
    lea rdi, [rip + g_face_small]
    mov esi, ecx
    mov edx, r12d
    mov ecx, r13d
    shr ecx, 1
    mov r8, [rsp + 16]
    COLOR r9d, T_FG
    call txt
    lea r8, [rip + .Ls_derived]
    COLOR r9d, T_MUTED
    bt qword ptr [rip + cs_def], rbx
    jnc 5f
    xor r8d, r8d
5:  mov edi, ebx
    push r8
    push r9
    call cs_slot_dirty
    pop r9
    pop r8
    test eax, eax
    jz 6f
    lea r8, [rip + .Ls_edited]
    COLOR r9d, T_ACCENT
6:  test r8, r8
    jz 7f
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 24]
    mov edx, r13d
    shr edx, 1
    add edx, r12d
    mov ecx, r13d
    shr ecx, 1
    call txt
7:  # key and what it colors, clipped short of the value
    mov edi, r14d
    mov esi, r12d
    mov edx, [rsp + 24]
    sub edx, r14d
    sub edx, [rip + g_mt + 4*MI_8]
    mov ecx, r13d
    call gfx_clip_push
    mov esi, r14d
    add esi, [rip + g_mt + 4*MI_8]
    add esi, [rip + g_mt + 4*MI_20]
    add esi, [rip + g_mt + 4*MI_10]
    mov [rsp + 28], esi
    lea rdi, [rip + g_face_ui]
    mov edx, r12d
    add edx, [rip + g_mt + 4*MI_2]
    mov ecx, r13d
    shr ecx, 1
    mov r8, [rsp + 8]
    COLOR r9d, T_FG
    call txt
    lea rax, [rip + slot_descs]
    mov r8, [rax + rbx*8]
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 28]
    mov edx, r13d
    shr edx, 1
    add edx, r12d
    mov ecx, r13d
    shr ecx, 1
    sub ecx, [rip + g_mt + 4*MI_2]
    COLOR r9d, T_MUTED
    call txt
    call gfx_clip_pop
    EPILOGUE

# draw_card(): the chosen key: its swatch (opens the picker), key and group, what it colors, whether
#   the file gives it, contrast; Pick, Use derived, Undo
draw_card:
    PROLOGUE 32
    mov eax, [rip + cs_by]
    mov [rip + cs_cy], eax
    mov edi, 146
    call sc
    mov [rip + cs_cardh], eax
    COLOR eax, T_PANEL
    push rax
    push rax
    mov edi, [rip + cs_rx]
    mov esi, [rip + cs_cy]
    mov edx, [rip + cs_rw]
    mov ecx, [rip + cs_cardh]
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    mov edi, [rip + cs_rx]
    mov esi, [rip + cs_cy]
    mov edx, [rip + cs_rw]
    mov ecx, [rip + cs_cardh]
    call gfx_clip_push
    mov ebx, [rip + cs_sel]
    mov r12d, [rip + cs_rx]
    add r12d, [rip + g_mt + 4*MI_16]    # x
    mov r13d, [rip + cs_cy]
    add r13d, [rip + g_mt + 4*MI_16]    # y
    mov edi, 56
    call sc
    mov r14d, eax                   # the swatch's size
    mov edi, ID_CS + 7
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    mov r8d, r14d
    call ui_hbtn
    test eax, UB_CLICK
    jz 1f
    xor dword ptr [rip + cs_pk_open], 1
    mov dword ptr [rip + cs_tf_slot], -1
1:  lea rdi, [rip + .Ls_swatch]
    xor esi, esi
    mov edx, r12d
    mov ecx, r13d
    mov r8d, r14d
    mov r9d, r14d
    call dump_at
    REAL eax, rbx
    push rax
    push rax
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, r14d
    M r8d, MI_8
    COLOR r9d, T_BORDER
    cmp dword ptr [rip + cs_pk_open], 0
    je 2f
    COLOR r9d, T_ACCENT
2:  call gfx_frame
    add rsp, 16
    # four lines beside the swatch: key and group, what it colors, where it comes from, contrast
    mov eax, r12d
    add eax, r14d
    add eax, [rip + g_mt + 4*MI_16]
    mov [rsp + 16], eax
    mov edi, ebx
    call theme_slot_name
    mov r8, rax
    lea rdi, [rip + g_face_big]
    mov esi, [rsp + 16]
    mov edx, r13d
    M ecx, MI_24
    COLOR r9d, T_FG
    call txt
    mov [rsp + 12], eax
    mov edi, ebx
    call group_of
    lea rcx, [rip + group_names]
    mov r8, [rcx + rax*8]
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 12]
    add esi, [rip + g_mt + 4*MI_10]
    mov edx, r13d
    M ecx, MI_24
    COLOR r9d, T_MUTED
    call txt
    lea rax, [rip + slot_descs]
    mov r8, [rax + rbx*8]
    lea rdi, [rip + g_face_ui]
    mov esi, [rsp + 16]
    mov edx, r13d
    add edx, [rip + g_mt + 4*MI_24]
    M ecx, MI_20
    COLOR r9d, T_FG
    call txt
    lea r8, [rip + .Ls_from_file]
    bt qword ptr [rip + cs_def], rbx
    jc 3f
    lea r8, [rip + .Ls_from_derive]
3:  lea rdi, [rip + g_face_small]
    mov esi, [rsp + 16]
    mov edx, r13d
    add edx, [rip + g_mt + 4*MI_24]
    add edx, [rip + g_mt + 4*MI_20]
    M ecx, MI_16
    COLOR r9d, T_MUTED
    call txt
    call contrast_text
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 16]
    mov edx, r13d
    add edx, [rip + g_mt + 4*MI_24]
    add edx, [rip + g_mt + 4*MI_20]
    add edx, [rip + g_mt + 4*MI_16]
    M ecx, MI_16
    COLOR r9d, T_MUTED
    call txt
    # the buttons: the value (opens the picker), Use derived, Undo
    mov edi, 84
    call sc
    add eax, r13d
    mov [rsp + 24], eax
    mov [rsp + 28], r12d
    lea rdi, [rip + cs_sb]
    call sb_clear
    REAL esi, rbx
    lea rdi, [rip + cs_sb]
    call push_hex
    lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_pick_tail]
    call sb_push_cstr
    call sbz
    mov rcx, rax
    mov edi, ID_CS + 3
    mov esi, [rsp + 28]
    mov edx, [rsp + 24]
    xor r8d, r8d
    cmp dword ptr [rip + cs_pk_open], 0
    je 4f
    mov r8d, 3
4:  call btn
    add edx, [rip + g_mt + 4*MI_8]
    add [rsp + 28], edx
    test eax, UB_CLICK
    jz 5f
    xor dword ptr [rip + cs_pk_open], 1
    mov dword ptr [rip + cs_tf_slot], -1
5:
6:  bt qword ptr [rip + cs_def], rbx
    jnc 7f
    mov edi, ID_CS + 5
    mov esi, [rsp + 28]
    mov edx, [rsp + 24]
    lea rcx, [rip + .Lb_derive]
    xor r8d, r8d
    call btn
    add edx, [rip + g_mt + 4*MI_8]
    add [rsp + 28], edx
    test eax, UB_CLICK
    jz 7f
    mov edi, ebx
    call cs_derive_slot
7:  mov edi, ebx
    call cs_slot_dirty
    test eax, eax
    jz 8f
    mov edi, ID_CS + 6
    mov esi, [rsp + 28]
    mov edx, [rsp + 24]
    lea rcx, [rip + .Lb_undo]
    xor r8d, r8d
    call btn
    test eax, UB_CLICK
    jz 8f
    mov edi, ebx
    call cs_undo_slot
8:  call gfx_clip_pop
    EPILOGUE

# contrast_text() -> cstr "Contrast N.N:1 with bg" (with fg for a ground)
contrast_text:
    PROLOGUE
    mov ebx, [rip + cs_sel]
    mov r12d, T_BG
    lea rax, [rip + grounds]
1:  movzx ecx, byte ptr [rax]
    cmp ecx, NO
    je 2f
    inc rax
    cmp ecx, ebx
    jne 1b
    mov r12d, T_FG
2:  cmp ebx, T_BG
    jne 3f
    mov r12d, T_FG
3:  REAL edi, rbx
    call theme_luma
    mov r13d, eax
    REAL edi, r12
    call theme_luma
    mov ecx, eax
    cmp r13d, ecx
    jae 4f
    xchg r13d, ecx
4:  mov eax, r13d
    add rax, 829069
    imul rax, rax, 10
    add rcx, 829069
    xor edx, edx
    div rcx
    mov r13d, eax                   # tenths
    lea rdi, [rip + cs_sb]
    call sb_clear
    lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_contrast]
    call sb_push_cstr
    mov eax, r13d
    xor edx, edx
    mov ecx, 10
    div ecx
    mov r14d, edx
    lea rdi, [rip + cs_sb]
    mov esi, eax
    call push_int
    lea rdi, [rip + cs_sb]
    mov esi, '.'
    call sb_push_byte
    lea rdi, [rip + cs_sb]
    mov esi, r14d
    call push_int
    lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_contrast_with]
    call sb_push_cstr
    mov edi, r12d
    call theme_slot_name
    lea rdi, [rip + cs_sb]
    mov rsi, rax
    call sb_push_cstr
    call sbz
    EPILOGUE

# ---------------- the preview ----------------

# draw_samples(): a line per key of the group, each drawn in its own color (a text key's words in it,
#   a ground's words on it); the chosen key's line has a band tinted with its color, a click on a
#   line chooses its key
draw_samples:
    PROLOGUE 48
    mov ebx, [rip + cs_cy]
    add ebx, [rip + cs_cardh]
    add ebx, [rip + g_mt + 4*MI_16]
    lea rdi, [rip + g_face_small]
    mov esi, [rip + cs_rx]
    mov edx, ebx
    M ecx, MI_20
    lea r8, [rip + .Ls_preview_cap]
    COLOR r9d, T_MUTED
    call txt
    add ebx, [rip + g_mt + 4*MI_24]
    mov [rip + cs_oy], ebx
    mov edi, 24
    call sc
    mov [rsp + 16], eax             # a line's height
    mov ecx, [rip + cs_group]
    lea rax, [rip + gstart]
    movzx r12d, byte ptr [rax + rcx]
    movzx r13d, byte ptr [rax + rcx + 1]
    mov eax, r13d
    sub eax, r12d
    imul eax, [rsp + 16]
    add eax, [rip + g_mt + 4*MI_8]
    add eax, [rip + g_mt + 4*MI_8]
    mov ecx, [rip + cs_bottom]
    sub ecx, ebx
    cmp eax, ecx
    cmovg eax, ecx
    mov [rsp + 20], eax             # the box's height
    lea rax, [rip + cs_real]
    mov eax, [rax + 4*T_BG]
    push rax
    push rax
    mov edi, [rip + cs_rx]
    mov esi, ebx
    mov edx, [rip + cs_rw]
    mov ecx, [rsp + 36]
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    mov edi, [rip + cs_rx]
    mov esi, ebx
    mov edx, [rip + cs_rw]
    mov ecx, [rsp + 20]
    call gfx_clip_push
    mov r14d, ebx
    add r14d, [rip + g_mt + 4*MI_8]     # the line's y
    xor r15d, r15d                      # the line
1:  cmp r12d, r13d
    jae 9f
    lea rax, [rip + gslots]
    movzx ebx, byte ptr [rax + r12]
    lea edi, [r15 + ID_CS + 0x400]
    mov esi, [rip + cs_rx]
    mov edx, r14d
    mov ecx, [rip + cs_rw]
    mov r8d, [rsp + 16]
    call ui_hbtn
    mov [rsp + 24], eax
    call under_picker
    test eax, eax
    jz 2f
    mov dword ptr [rsp + 24], 0
2:  # the band: the chosen key's, tinted with its color; a lighter one under the pointer
    lea rax, [rip + cs_real]
    mov edi, [rax + 4*T_BG]
    cmp ebx, [rip + cs_sel]
    jne 3f
    mov esi, [rax + rbx*4]
    mov edx, 64
    jmp 4f
3:  test dword ptr [rsp + 24], UB_HOVER
    jz 5f
    mov esi, [rax + 4*T_FG]
    mov edx, 20
4:  or esi, 0xff000000
    call color_mix
    mov r8d, eax
    mov edi, [rip + cs_rx]
    add edi, [rip + g_mt + 4*MI_1]
    mov esi, r14d
    mov edx, [rip + cs_rw]
    sub edx, [rip + g_mt + 4*MI_2]
    mov ecx, [rsp + 16]
    call gfx_fill
5:  mov edi, ebx
    mov esi, [rip + cs_rx]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, r14d
    mov ecx, [rsp + 16]
    call draw_sample
    cmp ebx, [rip + cs_sel]
    jne 51f
    lea rax, [rip + sample_kind]
    cmp byte ptr [rax + rbx], KG
    jne 51f
    lea rax, [rip + cs_real]
    mov r8d, [rax + 4*T_ACCENT]
    mov edi, [rip + cs_rx]
    add edi, [rip + g_mt + 4*MI_1]
    mov esi, r14d
    M edx, MI_4
    mov ecx, [rsp + 16]
    call gfx_fill
51: mov edi, ebx
    call theme_slot_name
    mov rsi, rax
    lea rdi, [rip + .Ls_sample]
    mov edx, [rip + cs_rx]
    mov ecx, r14d
    mov r8d, [rip + cs_rw]
    mov r9d, [rsp + 16]
    call dump_at
    test dword ptr [rsp + 24], UB_CLICK
    jz 6f
    mov edi, ebx
    call cs_select
6:  add r14d, [rsp + 16]
    inc r12d
    inc r15d
    jmp 1b
9:  call gfx_clip_pop
    EPILOGUE

# ---------------- components: what a key colors, drawn as flint draws it ----------------
.equ CP_SIZE, 24                # a component: shapes, pins, w h (shorts), shapes' and pins' counts
.equ SH_SIZE, 24                # a shape: text, x y w h (shorts), fill, text slot, flags
.equ SF_CENTER, 1
.equ SF_ROUND, 2
.equ SF_FRAME, 4
.equ SF_FLOW, 8                 # x is a gap after the shape before (w 0: the words' width)
.equ SF_CODE, 16
.equ SF_SMALL, 32
.equ SF_PAD, 64                 # the words 12 in from the ground's left
.equ CP_PINS_ALL, 6             # a component with more pins labels only the chosen key's part

# draw_components(): the component (or two) the chosen key colors, centered, its parts labelled with
#   their keys; a label's click chooses its key
draw_components:
    PROLOGUE 48
    mov ebx, [rip + cs_cy]
    add ebx, [rip + cs_cardh]
    add ebx, [rip + g_mt + 4*MI_16]
    # "Preview · NAME[ and NAME], as flint draws it"
    lea rdi, [rip + cs_sb]
    call sb_clear
    lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_preview_of]
    call sb_push_cstr
    mov ecx, [rip + cs_sel]
    lea rax, [rip + key_comp_a]
    movzx r12d, byte ptr [rax + rcx]
    lea rax, [rip + key_comp_b]
    movzx r13d, byte ptr [rax + rcx]
    lea rax, [rip + comp_names]
    mov rsi, [rax + r12*8]
    lea rdi, [rip + cs_sb]
    call sb_push_cstr
    cmp r13d, NO
    je 1f
    lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_and]
    call sb_push_cstr
    lea rax, [rip + comp_names]
    mov rsi, [rax + r13*8]
    lea rdi, [rip + cs_sb]
    call sb_push_cstr
1:  lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_as_drawn]
    call sb_push_cstr
    call sbz
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rip + cs_rx]
    mov edx, ebx
    M ecx, MI_20
    COLOR r9d, T_MUTED
    call txt
    add ebx, [rip + g_mt + 4*MI_24]
    mov [rip + cs_oy], ebx
    # the stage
    mov eax, [rip + cs_bottom]
    sub eax, ebx
    mov [rsp + 16], eax             # its height
    lea rax, [rip + cs_real]
    mov edi, [rax + 4*T_BG]
    mov esi, 0xff000000
    mov edx, 70
    call color_mix
    push rax
    push rax
    mov edi, [rip + cs_rx]
    mov esi, ebx
    mov edx, [rip + cs_rw]
    mov ecx, [rsp + 32]
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    mov edi, [rip + cs_rx]
    mov esi, ebx
    mov edx, [rip + cs_rw]
    mov ecx, [rsp + 16]
    call gfx_clip_push
    # the components' heights (their labels included), then each centered
    mov edi, r12d
    call comp_extent                # eax lx, edx rx, ecx ty, r8d by, r9d w, r10d h
    lea eax, [rcx + r8]
    add eax, r10d
    mov [rsp + 20], eax
    xor eax, eax
    cmp r13d, NO
    je 2f
    mov edi, r13d
    call comp_extent
    lea eax, [rcx + r8]
    add eax, r10d
    add eax, [rip + g_mt + 4*MI_28]
2:  add eax, [rsp + 20]
    mov ecx, [rsp + 16]
    sub ecx, eax
    sar ecx, 1
    add ecx, ebx
    mov [rsp + 24], ecx             # the first one's top (its labels' top)
    mov dword ptr [rsp + 28], 0     # labels drawn, for their ids
    mov edi, r12d
    lea rsi, [rsp + 24]
    call comp_draw
    cmp r13d, NO
    je 3f
    mov eax, [rsp + 24]
    add eax, [rip + g_mt + 4*MI_28]
    mov [rsp + 24], eax
    mov edi, r13d
    lea rsi, [rsp + 24]
    call comp_draw
3:  call gfx_clip_pop
    EPILOGUE

# pin_shown(pin*, npins) -> eax 1 when the label is drawn: all of a small component's, only the chosen
#   key's in a large one
pin_shown:
    mov eax, 1
    cmp esi, CP_PINS_ALL
    jbe 1f
    movzx ecx, byte ptr [rdi + 4]
    cmp ecx, [rip + cs_sel]
    sete al
    movzx eax, al
1:  ret

# pin_w(slot) -> eax a label's width
pin_w:
    PROLOGUE
    call theme_slot_name
    lea rdi, [rip + g_face_small]
    mov rsi, rax
    call text_w
    add eax, [rip + g_mt + 4*MI_12]
    EPILOGUE

# comp_extent(id) -> eax lx, edx rx, ecx ty, r8d by (how far its labels reach past it), r9d w, r10d h
comp_extent:
    PROLOGUE 32
    imul rax, rdi, CP_SIZE
    lea rbx, [rip + comps]
    add rbx, rax
    movzx edi, word ptr [rbx + 16]
    call sc
    mov [rsp], eax                  # w
    movzx edi, word ptr [rbx + 18]
    call sc
    mov [rsp + 4], eax              # h
    xor r12d, r12d                  # lx
    xor r13d, r13d                  # rx
    xor r14d, r14d                  # ty
    xor r15d, r15d                  # by
    mov dword ptr [rsp + 8], 0
1:  movzx eax, word ptr [rbx + 22]
    cmp [rsp + 8], eax
    jae 9f
    mov rcx, [rbx + 8]
    mov eax, [rsp + 8]
    lea rdi, [rcx + rax*8]
    mov [rsp + 16], rdi
    movzx esi, word ptr [rbx + 22]
    call pin_shown
    test eax, eax
    jz 8f
    mov rdi, [rsp + 16]
    movsx edi, word ptr [rdi]
    call sc
    mov [rsp + 12], eax             # x
    neg eax
    cmp eax, r12d
    cmovg r12d, eax
    mov rdi, [rsp + 16]
    movzx edi, byte ptr [rdi + 4]
    call pin_w
    add eax, [rsp + 12]
    sub eax, [rsp]
    cmp eax, r13d
    cmovg r13d, eax
    mov rdi, [rsp + 16]
    movsx edi, word ptr [rdi + 2]
    call sc
    mov ecx, eax
    neg ecx
    cmp ecx, r14d
    cmovg r14d, ecx
    add eax, [rip + g_mt + 4*MI_20]
    sub eax, [rsp + 4]
    cmp eax, r15d
    cmovg r15d, eax
8:  inc dword ptr [rsp + 8]
    jmp 1b
9:  mov eax, r12d
    mov edx, r13d
    mov ecx, r14d
    mov r8d, r15d
    mov r9d, [rsp]
    mov r10d, [rsp + 4]
    EPILOGUE

# comp_draw(id, *top): the component centered across the stage, its top past its labels at *top;
#   *top moves past it
comp_draw:
    PROLOGUE 48
    mov ebx, edi
    mov [rsp + 40], rsi
    call comp_extent
    mov [rsp], eax                  # lx
    mov [rsp + 4], edx              # rx
    mov [rsp + 8], ecx              # ty
    mov [rsp + 12], r8d             # by
    mov [rsp + 16], r9d             # w
    mov [rsp + 20], r10d            # h
    mov eax, [rsp]
    add eax, [rsp + 4]
    add eax, r9d
    mov ecx, [rip + cs_rw]
    sub ecx, eax
    sar ecx, 1
    add ecx, [rip + cs_rx]
    mov eax, [rip + cs_rx]
    add eax, [rip + g_mt + 4*MI_8]
    cmp ecx, eax
    cmovl ecx, eax
    add ecx, [rsp]
    mov r14d, ecx                   # x0
    mov rax, [rsp + 40]
    mov r15d, [rax]
    add r15d, [rsp + 8]             # y0
    mov eax, r15d
    add eax, [rsp + 20]
    add eax, [rsp + 12]
    mov rcx, [rsp + 40]
    mov [rcx], eax
    imul rax, rbx, CP_SIZE
    lea r12, [rip + comps]
    add r12, rax
    # the shapes
    mov [rip + cs_curx], r14d
    mov r13, [r12]
    xor ebx, ebx
1:  movzx eax, word ptr [r12 + 20]
    cmp ebx, eax
    jae 2f
    mov rdi, r13
    mov esi, r14d
    mov edx, r15d
    call shape_draw
    add r13, SH_SIZE
    inc ebx
    jmp 1b
2:  # the labels
    mov r13, [r12 + 8]
    xor ebx, ebx
3:  movzx eax, word ptr [r12 + 22]
    cmp ebx, eax
    jae 9f
    lea rdi, [r13 + rbx*8]
    movzx esi, word ptr [r12 + 22]
    call pin_shown
    test eax, eax
    jz 4f
    lea rdi, [r13 + rbx*8]
    mov esi, r14d
    mov edx, r15d
    call pin_draw
4:  inc ebx
    jmp 3b
9:  EPILOGUE

# shape_draw(shape*, x0, y0): its ground and words
shape_draw:
    PROLOGUE 32
    mov r12, rdi
    mov r13d, esi
    mov [rsp + 24], edx
    lea r14, [rip + g_face_ui]
    test byte ptr [r12 + 18], SF_SMALL
    jz 1f
    lea r14, [rip + g_face_small]
1:  test byte ptr [r12 + 18], SF_CODE
    jz 2f
    lea r14, [rip + g_face_code]
2:  movsx edi, word ptr [r12 + 8]
    call sc
    mov ebx, eax
    test byte ptr [r12 + 18], SF_FLOW
    jz 3f
    add ebx, [rip + cs_curx]
    jmp 4f
3:  add ebx, r13d                   # x
4:  movsx edi, word ptr [r12 + 10]
    call sc
    add eax, [rsp + 24]
    mov [rsp], eax                  # y
    movsx edi, word ptr [r12 + 14]
    call sc
    mov [rsp + 4], eax              # h
    xor eax, eax
    cmp qword ptr [r12], 0
    je 5f
    cmp byte ptr [r12 + 16], NO
    je 5f
    cmp word ptr [r12 + 12], 0
    jne 5f
    M eax, MI_3
5:  mov [rsp + 8], eax              # padding
    movsx edi, word ptr [r12 + 12]
    test edi, edi
    jz 6f
    call sc
    mov r15d, eax
    jmp 7f
6:  xor r15d, r15d
    cmp qword ptr [r12], 0
    je 61f
    mov rdi, r14
    mov rsi, [r12]
    call text_w
    mov r15d, eax
61: mov eax, [rsp + 8]
    lea r15d, [r15 + rax*2]
7:  lea eax, [rbx + r15]
    mov [rip + cs_curx], eax
    # the ground
    movzx eax, byte ptr [r12 + 16]
    cmp eax, NO
    je 10f
    lea rcx, [rip + cs_real]
    mov eax, [rcx + rax*4]
    or eax, 0xff000000
    test byte ptr [r12 + 18], SF_FRAME
    jz 8f
    push rax
    push rax
    mov edi, ebx
    mov esi, [rsp + 16]
    mov edx, r15d
    mov ecx, [rsp + 20]
    M r8d, MI_6
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    jmp 10f
8:  mov r9d, eax
    test byte ptr [r12 + 18], SF_ROUND
    jz 9f
    mov edi, ebx
    mov esi, [rsp]
    mov edx, r15d
    mov ecx, [rsp + 4]
    M r8d, MI_4
    call gfx_round_rect
    jmp 10f
9:  mov r8d, r9d
    mov edi, ebx
    mov esi, [rsp]
    mov edx, r15d
    mov ecx, [rsp + 4]
    call gfx_fill
10: # the words
    mov r9, [r12]
    test r9, r9
    jz 19f
    movzx eax, byte ptr [r12 + 17]
    lea rcx, [rip + cs_real]
    mov eax, [rcx + rax*4]
    or eax, 0xff000000
    test byte ptr [r12 + 18], SF_CENTER
    jz 11f
    push rax
    push rax
    mov rdi, r14
    mov esi, ebx
    mov edx, [rsp + 16]
    mov ecx, r15d
    mov r8d, [rsp + 20]
    call ui_text_center
    add rsp, 16
    jmp 19f
11: mov r8, r9
    mov r9d, eax
    mov esi, ebx
    add esi, [rsp + 8]
    test byte ptr [r12 + 18], SF_PAD
    jz 12f
    add esi, [rip + g_mt + 4*MI_12]
12: mov rdi, r14
    mov edx, [rsp]
    mov ecx, [rsp + 4]
    call txt
19: EPILOGUE

# pin_draw(pin*, x0, y0): a key's label at its part; the chosen key's lit; a click chooses it
pin_draw:
    PROLOGUE 32
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    movzx ebx, byte ptr [r12 + 4]
    movsx edi, word ptr [r12]
    call sc
    add r13d, eax                   # x
    movsx edi, word ptr [r12 + 2]
    call sc
    add r14d, eax                   # y
    mov edi, ebx
    call pin_w
    mov r15d, eax                   # w
    mov eax, [rip + cs_pin_n]
    inc dword ptr [rip + cs_pin_n]
    and eax, 0xff
    lea edi, [rax + ID_CS + 0x400]
    mov esi, r13d
    mov edx, r14d
    mov ecx, r15d
    M r8d, MI_20
    call ui_hbtn
    mov [rsp], eax
    mov r9d, 0xff0e0f12
    mov eax, 0xffe8e9ec
    cmp ebx, [rip + cs_sel]
    jne 1f
    mov r9d, 0xffffcc4d
    mov eax, 0xff1a1400
1:  mov [rsp + 4], eax
    mov edi, r13d
    mov esi, r14d
    mov edx, r15d
    M ecx, MI_20
    M r8d, MI_4
    call gfx_round_rect
    mov edi, ebx
    call theme_slot_name
    mov [rsp + 8], rax
    mov eax, [rsp + 4]
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, r13d
    mov edx, r14d
    mov ecx, r15d
    M r8d, MI_20
    mov r9, [rsp + 24]
    call ui_text_center
    add rsp, 16
    lea rdi, [rip + .Ls_pin]
    mov rsi, [rsp + 8]
    mov edx, r13d
    mov ecx, r14d
    mov r8d, r15d
    M r9d, MI_20
    call dump_at
    test dword ptr [rsp], UB_CLICK
    jz 9f
    mov edi, ebx
    call cs_select
9:  EPILOGUE

# under_picker() -> eax 1 when the pointer is on the open picker (last frame's rectangle)
under_picker:
    cmp dword ptr [rip + cs_pk_w], 0
    je 1f
    mov edi, [rip + cs_pk_x]
    mov esi, [rip + cs_pk_y]
    mov edx, [rip + cs_pk_w]
    mov ecx, [rip + cs_pk_h]
    jmp ui_in
1:  xor eax, eax
    ret

# draw_sample(slot, x, y, h): the key's sample, as its kind draws it
draw_sample:
    PROLOGUE 32
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    lea rax, [rip + sample_text]
    mov r15, [rax + rbx*8]
    lea rax, [rip + cs_real]
    mov eax, [rax + rbx*4]
    or eax, 0xff000000
    mov [rsp], eax                  # the key's color
    lea rax, [rip + cs_real]
    mov ecx, [rax + 4*T_FG]
    mov [rsp + 4], ecx              # the words on a ground
    lea rdi, [rip + g_face_code]
    mov rsi, r15
    call text_w
    mov [rsp + 8], eax              # their width
    lea rax, [rip + sample_kind]
    movzx eax, byte ptr [rax + rbx]
    cmp eax, KT
    je .Lsm_text
    cmp eax, KS
    je .Lsm_squiggle
    cmp eax, KG
    je .Lsm_ground
    cmp eax, KA
    je .Lsm_accent
    cmp eax, KV
    je .Lsm_vbar
    cmp eax, KH
    je .Lsm_hline
    cmp eax, KB
    je .Lsm_thumb
    # KI: an icon's square, then the words
    M ecx, MI_12
    mov esi, r14d
    sub esi, ecx
    sar esi, 1
    add esi, r13d
    mov edi, r12d
    mov edx, ecx
    M r8d, MI_3
    mov r9d, [rsp]
    call gfx_round_rect
    M eax, MI_20
    jmp .Lsm_words_after
.Lsm_text:
    mov r9d, [rsp]
    jmp .Lsm_words_at
.Lsm_squiggle:
    lea rdi, [rip + g_face_code]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    mov r8, r15
    mov r9d, [rsp]
    call txt
    M eax, MI_2
    mov [rsp + 12], eax
    mov [rsp + 16], r12d
1:  mov eax, r12d
    add eax, [rsp + 8]
    cmp [rsp + 16], eax
    jge 9f
    mov edi, [rsp + 16]
    mov esi, r13d
    add esi, r14d
    sub esi, [rip + g_mt + 4*MI_6]
    mov edx, [rsp + 12]
    mov ecx, [rsp + 12]
    mov r8d, [rsp]
    call gfx_fill
    mov eax, [rsp + 12]
    shl eax, 1
    add [rsp + 16], eax
    jmp 1b
.Lsm_accent:
    lea rax, [rip + cs_real]
    mov ecx, [rax + 4*T_ACCENT]
    mov [rsp], ecx
    mov ecx, [rax + 4*T_ACCENT_FG]
    mov [rsp + 4], ecx
    mov edi, r12d                   # KA: a button
    mov esi, r13d
    add esi, [rip + g_mt + 4*MI_3]
    M edx, MI_8
    add edx, edx
    add edx, [rsp + 8]
    mov ecx, r14d
    sub ecx, [rip + g_mt + 4*MI_6]
    M r8d, MI_4
    mov r9d, [rsp]
    call gfx_round_rect
    M eax, MI_8
    jmp .Lsm_words_after
.Lsm_ground:                        # KG: the whole line on the color, as the editor's own grounds are
    mov edi, [rip + cs_rx]
    add edi, [rip + g_mt + 4*MI_1]
    mov esi, r13d
    mov edx, [rip + cs_rw]
    sub edx, [rip + g_mt + 4*MI_2]
    mov ecx, r14d
    mov r8d, [rsp]
    call gfx_fill
    xor eax, eax
    jmp .Lsm_words_after
.Lsm_vbar:
    mov edi, r12d
    mov esi, r13d
    add esi, [rip + g_mt + 4*MI_4]
    M edx, MI_2
    mov ecx, r14d
    sub ecx, [rip + g_mt + 4*MI_8]
    mov r8d, [rsp]
    call gfx_fill
    M eax, MI_12
    jmp .Lsm_words_after
.Lsm_hline:
    mov edi, 40
    call sc
    mov edx, eax
    mov edi, r12d
    mov esi, r14d
    shr esi, 1
    add esi, r13d
    M ecx, MI_2
    mov r8d, [rsp]
    call gfx_fill
    mov edi, 52
    call sc
    jmp .Lsm_words_after
.Lsm_thumb:
    mov edi, 40
    call sc
    mov edx, eax
    mov edi, r12d
    mov esi, r14d
    shr esi, 1
    add esi, r13d
    sub esi, [rip + g_mt + 4*MI_3]
    M ecx, MI_6
    M r8d, MI_3
    mov r9d, [rsp]
    call gfx_round_rect
    mov edi, 52
    call sc
.Lsm_words_after:
    add r12d, eax
    mov r9d, [rsp + 4]
.Lsm_words_at:
    lea rdi, [rip + g_face_code]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    mov r8, r15
    call txt
9:  EPILOGUE

# ---------------- the picker ----------------

# draw_picker(): saturation and brightness, hue, opacity, the format's fields, the theme's colors, Done
draw_picker:
    PROLOGUE 64
    mov ebx, [rip + cs_sel]
    cmp ebx, [rip + cs_pk_slot]
    je 10f
    mov [rip + cs_pk_slot], ebx
    lea rax, [rip + cs_vals]
    mov eax, [rax + rbx*4]
    mov [rip + cs_pk_orig], eax
    xor eax, eax
    bt qword ptr [rip + cs_def], rbx
    setc al
    mov [rip + cs_pk_odef], eax
10:
    REAL eax, rbx
    mov [rsp + 40], eax             # the color
    # the hue: kept for the key while its color is grey or still has that hue
    mov edi, eax
    call rgb2hsv
    mov [rsp + 52], eax             # the color's own hue
    cmp [rip + cs_hue_slot], ebx
    jne 1f
    test edx, edx
    jz 2f
    mov edi, [rip + cs_hue]
    mov esi, edx
    mov edx, ecx
    call hsv2rgb
    xor eax, [rsp + 40]
    and eax, 0x00ffffff
    jz 2f
1:  mov eax, [rsp + 52]
    mov [rip + cs_hue], eax
    mov [rip + cs_hue_slot], ebx
2:  # the rectangle: under the card's swatch
    mov edi, 300
    call sc
    mov r12d, eax                   # w
    mov edi, 446
    call sc
    mov r13d, eax                   # h
    mov r14d, [rip + cs_rx]         # x, within the page
    mov eax, [rip + cs_right]
    sub eax, r12d
    cmp r14d, eax
    jle 21f
    mov r14d, eax
21: mov eax, [rip + cs_cy]
    add eax, [rip + cs_cardh]
    add eax, [rip + g_mt + 4*MI_4]
    mov r15d, eax                   # y
    mov eax, [rip + cs_bottom]
    sub eax, r13d
    cmp r15d, eax
    jle 3f
    mov r15d, eax
3:  mov [rip + cs_pk_x], r14d
    mov [rip + cs_pk_y], r15d
    mov [rip + cs_pk_w], r12d
    mov [rip + cs_pk_h], r13d
    # a press outside closes it
    test dword ptr [rip + g_pressed], 1 << BTN_LEFT
    jz 4f
    mov edi, r14d
    mov esi, r15d
    mov edx, r12d
    mov ecx, r13d
    call ui_in
    test eax, eax
    jnz 4f
    call over_openers
    test eax, eax
    jnz 4f
    call pk_close
4:  mov edi, ID_CS + 9              # the ground takes the clicks it is over
    mov esi, r14d
    mov edx, r15d
    mov ecx, r12d
    mov r8d, r13d
    call ui_btn
    lea rdi, [rip + .Ls_picker]
    xor esi, esi
    mov edx, r14d
    mov ecx, r15d
    mov r8d, r12d
    mov r9d, r13d
    call dump_at
    COLOR eax, T_POPUP
    push rax
    push rax
    mov edi, r14d
    mov esi, r15d
    mov edx, r12d
    mov ecx, r13d
    M r8d, MI_10
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    call picker_header
    add r15d, [rip + g_mt + 4*MI_40]
    M eax, MI_12
    add r14d, eax                   # the inside
    add r15d, eax
    sub r12d, eax
    sub r12d, eax
    mov [rsp], r14d
    mov [rsp + 4], r15d
    mov [rsp + 8], r12d
    # the square
    mov edi, 150
    call sc
    mov [rsp + 12], eax
    call draw_square
    mov eax, [rsp + 12]
    add eax, [rip + g_mt + 4*MI_12]
    add [rsp + 4], eax
    # the swatch and the two bars
    mov edi, 36
    call sc
    mov r13d, eax
    mov ecx, [rsp + 40]
    push rcx
    push rcx
    mov edi, [rsp + 16]
    mov esi, [rsp + 20]
    mov edx, r13d
    mov ecx, r13d
    mov r8d, r13d
    shr r8d, 1
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    mov edi, 48
    call sc
    mov [rsp + 16], eax
    call draw_hue
    call draw_alpha
    mov eax, r13d
    add eax, [rip + g_mt + 4*MI_12]
    add [rsp + 4], eax
    call draw_formats
    M eax, MI_24
    add eax, [rip + g_mt + 4*MI_10]
    add [rsp + 4], eax
    call draw_fields
    M eax, MI_16
    add eax, [rip + g_mt + 4*MI_28]
    add eax, [rip + g_mt + 4*MI_12]
    add [rsp + 4], eax
    call draw_swatches
    M eax, MI_20
    add eax, [rip + g_mt + 4*MI_6]
    add eax, eax
    add [rsp + 4], eax
    # a line, "Saved as …", Undo and Done
    mov edi, [rsp]
    sub edi, [rip + g_mt + 4*MI_12]
    mov esi, [rsp + 4]
    sub esi, [rip + g_mt + 4*MI_6]
    mov edx, [rsp + 8]
    add edx, [rip + g_mt + 4*MI_24]
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    lea rdi, [rip + cs_sb]
    call sb_clear
    lea rdi, [rip + cs_sb]
    lea rsi, [rip + .Ls_saved_as]
    call sb_push_cstr
    lea rdi, [rip + cs_sb]
    mov esi, [rsp + 40]
    call push_hex
    call sbz
    mov r8, rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    mov edx, [rsp + 4]
    M ecx, MI_28
    COLOR r9d, T_MUTED
    call txt
    lea rdi, [rip + .Lb_done]
    call label_w
    mov esi, [rsp]
    add esi, [rsp + 8]
    sub esi, eax
    mov edi, ID_CS + 8
    mov edx, [rsp + 4]
    lea rcx, [rip + .Lb_done]
    mov r8d, 1
    mov [rsp + 56], esi
    call btn
    test eax, UB_CLICK
    jz 8f
    call pk_close
    jmp 9f
8:  call pk_changed                 # Undo while the key differs from when the picker opened
    test eax, eax
    jz 9f
    lea rdi, [rip + .Lb_undo]
    call label_w
    mov esi, [rsp + 56]
    sub esi, eax
    sub esi, [rip + g_mt + 4*MI_8]
    mov edi, ID_CS + 0xe
    mov edx, [rsp + 4]
    lea rcx, [rip + .Lb_undo]
    xor r8d, r8d
    call btn
    test eax, UB_CLICK
    jz 9f
    call pk_undo
9:  EPILOGUE

# pk_close(): the picker closes, and its fields give the keys back
pk_close:
    mov dword ptr [rip + cs_pk_open], 0
    mov dword ptr [rip + cs_pk_slot], -1
    cmp dword ptr [rip + g_focus], FOCUS_CS_HEX
    jne 1f
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
1:  mov dword ptr [rip + g_dirty], 1
    ret

# pk_changed() -> eax 1 when the chosen key differs from when the picker opened on it
pk_changed:
    mov ecx, [rip + cs_sel]
    xor edx, edx
    bt qword ptr [rip + cs_def], rcx
    setc dl
    cmp edx, [rip + cs_pk_odef]
    jne 1f
    test edx, edx
    jz 2f
    lea rax, [rip + cs_vals]
    mov eax, [rax + rcx*4]
    cmp eax, [rip + cs_pk_orig]
    je 2f
1:  mov eax, 1
    ret
2:  xor eax, eax
    ret

# pk_undo(): the chosen key as it was when the picker opened
pk_undo:
    PROLOGUE
    mov ecx, [rip + cs_sel]
    mov eax, [rip + cs_pk_orig]
    lea rdx, [rip + cs_vals]
    mov [rdx + rcx*4], eax
    btr qword ptr [rip + cs_def], rcx
    cmp dword ptr [rip + cs_pk_odef], 0
    je 1f
    bts qword ptr [rip + cs_def], rcx
1:  mov dword ptr [rip + cs_tf_slot], -1
    call cs_apply
    EPILOGUE

# picker_header(): the key's swatch and name, Esc, and × to close (r14 x, r15 y, r12 w: the picker's)
picker_header:
    PROLOGUE 16
    mov ecx, [rip + cs_sel]
    REAL r9d, rcx
    mov edi, r14d
    add edi, [rip + g_mt + 4*MI_12]
    M esi, MI_40
    sub esi, [rip + g_mt + 4*MI_14]
    sar esi, 1
    add esi, r15d
    M edx, MI_14
    M ecx, MI_14
    M r8d, MI_3
    call gfx_round_rect
    mov edi, [rip + cs_sel]
    call theme_slot_name
    mov r8, rax
    lea rdi, [rip + g_face_ui]
    mov esi, r14d
    add esi, [rip + g_mt + 4*MI_12]
    add esi, [rip + g_mt + 4*MI_14]
    add esi, [rip + g_mt + 4*MI_8]
    mov edx, r15d
    M ecx, MI_40
    COLOR r9d, T_FG
    call txt
    lea rdi, [rip + .Lb_close]
    call label_w
    mov ebx, r14d
    add ebx, r12d
    sub ebx, [rip + g_mt + 4*MI_6]
    sub ebx, eax                    # ×'s x
    mov edi, ID_CS + 0xd
    mov esi, ebx
    M edx, MI_40
    sub edx, [rip + g_mt + 4*MI_28]
    sar edx, 1
    add edx, r15d
    lea rcx, [rip + .Lb_close]
    xor r8d, r8d
    call btn
    test eax, UB_CLICK
    jz 1f
    call pk_close
1:  lea rdi, [rip + g_face_small]
    lea rsi, [rip + .Ls_esc]
    call text_w
    mov esi, ebx
    sub esi, [rip + g_mt + 4*MI_8]
    sub esi, eax
    lea rdi, [rip + g_face_small]
    mov edx, r15d
    M ecx, MI_40
    lea r8, [rip + .Ls_esc]
    COLOR r9d, T_MUTED
    call txt
    mov edi, r14d
    mov esi, r15d
    add esi, [rip + g_mt + 4*MI_40]
    mov edx, r12d
    M ecx, MI_1
    COLOR r8d, T_BORDER
    call gfx_fill
    EPILOGUE

# over_openers() -> eax 1 when the pointer is on what opens the picker (the swatch or Pick)
over_openers:
    cmp dword ptr [rip + g_hot], ID_CS + 7
    je 1f
    cmp dword ptr [rip + g_hot], ID_CS + 3
    je 1f
    xor eax, eax
    ret
1:  mov eax, 1
    ret

# the picker's parts read its frame: [rbp+16..] is the caller's [rsp]: x, y, w, square h, bars' x
.macro PK reg, off
    mov \reg, [rbp + 16 + \off]
.endm

# draw_square(): saturation across, brightness down, for the hue; a press or drag sets both
draw_square:
    PROLOGUE 16
    PK r12d, 0
    PK r13d, 4
    PK r14d, 8                      # w
    PK r15d, 12                     # h
    # the pixels, made again when the hue or the size changes
    mov eax, r14d
    imul eax, r15d
    cmp eax, CS_SV_MAX
    ja 5f
    mov eax, [rip + cs_hue]
    cmp eax, [rip + cs_svb_hue]
    jne 1f
    cmp r14d, [rip + cs_svb_w]
    jne 1f
    cmp r15d, [rip + cs_svb_h]
    je 4f
1:  mov eax, [rip + cs_hue]
    mov [rip + cs_svb_hue], eax
    mov [rip + cs_svb_w], r14d
    mov [rip + cs_svb_h], r15d
    lea rbx, [rip + cs_svbuf]
    xor ecx, ecx                    # the row
    mov [rsp], ecx
2:  mov ecx, [rsp]
    cmp ecx, r15d
    jae 4f
    mov eax, ecx                    # v = 255 - row 255 / (h - 1)
    imul eax, eax, 255
    lea ecx, [r15 - 1]
    xor edx, edx
    div ecx
    mov edx, 255
    sub edx, eax
    mov [rsp + 4], edx
    xor ecx, ecx
    mov [rsp + 8], ecx
3:  mov ecx, [rsp + 8]
    cmp ecx, r14d
    jae 31f
    mov eax, ecx
    imul eax, eax, 255
    lea ecx, [r14 - 1]
    xor edx, edx
    div ecx
    mov esi, eax
    mov edi, [rip + cs_hue]
    mov edx, [rsp + 4]
    call hsv2rgb
    mov [rbx], eax
    add rbx, 4
    inc dword ptr [rsp + 8]
    jmp 3b
31: inc dword ptr [rsp]
    jmp 2b
4:  mov edi, r12d
    mov esi, r13d
    lea rdx, [rip + cs_svbuf]
    mov ecx, r14d
    mov r8d, r15d
    call gfx_blit
5:  lea rdi, [rip + .Ls_square]
    xor esi, esi
    mov edx, r12d
    mov ecx, r13d
    mov r8d, r14d
    mov r9d, r15d
    call dump_at
    mov edi, ID_CS + 0xa
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    mov r8d, r15d
    call ui_btn
    test eax, UB_PRESS | UB_HELD
    jz 6f
    mov eax, [rip + g_mx]
    sub eax, r12d
    call clamp_w                    # 0..w-1
    imul eax, eax, 255
    lea ecx, [r14 - 1]
    xor edx, edx
    div ecx
    mov [rsp], eax                  # s
    mov eax, [rip + g_my]
    sub eax, r13d
    mov ecx, r15d
    call clamp_to
    imul eax, eax, 255
    lea ecx, [r15 - 1]
    xor edx, edx
    div ecx
    mov edx, 255
    sub edx, eax                    # v
    mov esi, [rsp]
    mov edi, [rip + cs_hue]
    call hsv2rgb
    mov ecx, [rip + cs_sel]
    lea rdx, [rip + cs_real]
    mov ecx, [rdx + rcx*4]
    and ecx, 0xff000000
    and eax, 0x00ffffff
    or eax, ecx
    mov edi, eax
    call cs_set_color
    mov eax, [rip + cs_sel]
    mov [rip + cs_hue_slot], eax
6:  # the marker
    mov ecx, [rip + cs_sel]
    lea rax, [rip + cs_real]
    mov edi, [rax + rcx*4]
    call rgb2hsv
    mov ebx, edx                    # s
    mov [rsp + 4], ecx              # v
    mov eax, ebx
    lea ecx, [r14 - 1]
    imul eax, ecx
    xor edx, edx
    mov ecx, 255
    div ecx
    add eax, r12d
    mov [rsp], eax                  # the marker's x
    mov eax, 255
    sub eax, [rsp + 4]
    lea ecx, [r15 - 1]
    imul eax, ecx
    xor edx, edx
    mov ecx, 255
    div ecx
    add eax, r13d
    mov [rsp + 8], eax              # and y
    M ebx, MI_6
    mov edi, [rsp]
    sub edi, ebx
    sub edi, [rip + g_mt + 4*MI_1]
    mov esi, [rsp + 8]
    sub esi, ebx
    sub esi, [rip + g_mt + 4*MI_1]
    lea edx, [rbx*2]
    add edx, [rip + g_mt + 4*MI_2]
    mov ecx, edx
    mov r8d, edx
    shr r8d, 1
    mov r9d, 0x99000000
    call gfx_round_rect
    mov edi, [rsp]
    sub edi, ebx
    mov esi, [rsp + 8]
    sub esi, ebx
    lea edx, [rbx*2]
    mov ecx, edx
    mov r8d, ebx
    mov r9d, 0xffffffff
    call gfx_round_rect
    mov edi, [rsp]
    sub edi, ebx
    add edi, [rip + g_mt + 4*MI_2]
    mov esi, [rsp + 8]
    sub esi, ebx
    add esi, [rip + g_mt + 4*MI_2]
    lea edx, [rbx*2]
    sub edx, [rip + g_mt + 4*MI_4]
    mov ecx, edx
    mov r8d, edx
    shr r8d, 1
    mov r10d, [rip + cs_sel]
    lea rax, [rip + cs_real]
    mov r9d, [rax + r10*4]
    or r9d, 0xff000000
    call gfx_round_rect
    EPILOGUE

# clamp_w(eax, r14d w) -> eax within 0..w-1
clamp_w:
    mov ecx, r14d
# clamp_to(eax, ecx n) -> eax within 0..n-1
clamp_to:
    test eax, eax
    jns 1f
    xor eax, eax
1:  dec ecx
    cmp eax, ecx
    jle 2f
    mov eax, ecx
2:  ret

# draw_hue(): the hue bar; a press or drag keeps saturation and brightness
draw_hue:
    PROLOGUE 16
    PK r12d, 0
    PK eax, 16
    add r12d, eax                   # x
    PK r13d, 4                      # y
    PK r14d, 8
    sub r14d, eax                   # w
    M r15d, MI_12
    xor ebx, ebx
1:  cmp ebx, r14d
    jae 2f
    mov eax, ebx
    imul eax, eax, 1535
    lea ecx, [r14 - 1]
    xor edx, edx
    div ecx
    mov edi, eax
    mov esi, 255
    mov edx, 255
    call hsv2rgb
    mov r8d, eax
    lea edi, [r12 + rbx]
    mov esi, r13d
    mov edx, 1
    mov ecx, r15d
    call gfx_fill
    inc ebx
    jmp 1b
2:  lea rdi, [rip + .Ls_hue]
    xor esi, esi
    mov edx, r12d
    mov ecx, r13d
    mov r8d, r14d
    mov r9d, r15d
    call dump_at
    mov edi, ID_CS + 0xb
    mov esi, r12d
    mov edx, r13d
    sub edx, [rip + g_mt + 4*MI_4]
    mov ecx, r14d
    mov r8d, r15d
    add r8d, [rip + g_mt + 4*MI_8]
    call ui_btn
    test eax, UB_PRESS | UB_HELD
    jz 3f
    mov eax, [rip + g_mx]
    sub eax, r12d
    call clamp_w
    imul eax, eax, 1535
    lea ecx, [r14 - 1]
    xor edx, edx
    div ecx
    mov [rip + cs_hue], eax
    mov ecx, [rip + cs_sel]
    mov [rip + cs_hue_slot], ecx
    lea rdx, [rip + cs_real]
    mov edi, [rdx + rcx*4]
    mov [rsp], edi
    call rgb2hsv
    mov esi, edx
    mov edx, ecx
    mov edi, [rip + cs_hue]
    call hsv2rgb
    mov ecx, [rsp]
    and ecx, 0xff000000
    and eax, 0x00ffffff
    or eax, ecx
    mov edi, eax
    call cs_set_color
    mov dword ptr [rip + g_dirty], 1
3:  mov eax, [rip + cs_hue]
    lea ecx, [r14 - 1]
    imul eax, ecx
    xor edx, edx
    mov ecx, 1535
    div ecx
    lea edi, [r12 + rax]
    sub edi, [rip + g_mt + 4*MI_4]
    mov esi, r13d
    sub esi, [rip + g_mt + 4*MI_3]
    M edx, MI_8
    mov ecx, r15d
    add ecx, [rip + g_mt + 4*MI_6]
    mov eax, 0xfff2f3f5
    push rax
    push rax
    M r8d, MI_3
    mov r9d, 0xff000000
    call gfx_frame
    add rsp, 16
    EPILOGUE

# draw_alpha(): the opacity bar over a checkerboard
draw_alpha:
    PROLOGUE 16
    PK r12d, 0
    PK eax, 16
    add r12d, eax
    PK r13d, 4
    add r13d, [rip + g_mt + 4*MI_20]
    PK r14d, 8
    sub r14d, eax
    M r15d, MI_12
    mov ecx, [rip + cs_sel]
    lea rax, [rip + cs_real]
    mov eax, [rax + rcx*4]
    mov [rsp + 8], eax
    xor ebx, ebx
1:  cmp ebx, r14d
    jae 3f
    mov eax, ebx
    imul eax, eax, 255
    lea ecx, [r14 - 1]
    xor edx, edx
    div ecx
    mov [rsp], eax                  # the opacity here
    xor ecx, ecx                    # two halves, the checker's squares MI_6 wide
2:  cmp ecx, 2
    jae 21f
    mov [rsp + 4], ecx
    mov eax, ebx
    xor edx, edx
    mov r8d, [rip + g_mt + 4*MI_6]
    div r8d
    add eax, [rsp + 4]
    and eax, 1
    mov edi, 0xff999999
    mov edx, 0xff666666
    test eax, eax
    cmovnz edi, edx
    mov esi, [rsp + 8]
    or esi, 0xff000000
    mov edx, [rsp]
    call color_mix
    mov r8d, eax
    lea edi, [r12 + rbx]
    mov esi, r15d
    shr esi, 1
    imul esi, [rsp + 4]
    add esi, r13d
    mov edx, 1
    mov ecx, r15d
    shr ecx, 1
    call gfx_fill
    mov ecx, [rsp + 4]
    inc ecx
    jmp 2b
21: inc ebx
    jmp 1b
3:  lea rdi, [rip + .Ls_alpha]
    xor esi, esi
    mov edx, r12d
    mov ecx, r13d
    mov r8d, r14d
    mov r9d, r15d
    call dump_at
    mov edi, ID_CS + 0xc
    mov esi, r12d
    mov edx, r13d
    sub edx, [rip + g_mt + 4*MI_4]
    mov ecx, r14d
    mov r8d, r15d
    add r8d, [rip + g_mt + 4*MI_8]
    call ui_btn
    test eax, UB_PRESS | UB_HELD
    jz 4f
    mov eax, [rip + g_mx]
    sub eax, r12d
    call clamp_w
    imul eax, eax, 255
    lea ecx, [r14 - 1]
    xor edx, edx
    div ecx
    shl eax, 24
    mov ecx, [rsp + 8]
    and ecx, 0x00ffffff
    or eax, ecx
    mov edi, eax
    call cs_set_color
4:  mov eax, [rsp + 8]
    shr eax, 24
    lea ecx, [r14 - 1]
    imul eax, ecx
    xor edx, edx
    mov ecx, 255
    div ecx
    lea edi, [r12 + rax]
    sub edi, [rip + g_mt + 4*MI_4]
    mov esi, r13d
    sub esi, [rip + g_mt + 4*MI_3]
    M edx, MI_8
    mov ecx, r15d
    add ecx, [rip + g_mt + 4*MI_6]
    mov eax, 0xfff2f3f5
    push rax
    push rax
    M r8d, MI_3
    mov r9d, 0xff000000
    call gfx_frame
    add rsp, 16
    EPILOGUE

# draw_formats(): Hex, RGB, RGBA, HSL
draw_formats:
    PROLOGUE 16
    PK r12d, 0
    PK r13d, 4
    PK r14d, 8
    COLOR r9d, T_INPUT
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    M ecx, MI_24
    M r8d, MI_6
    call gfx_round_rect
    mov eax, r14d
    shr eax, 2
    mov r15d, eax                   # a format's width
    xor ebx, ebx
1:  cmp ebx, 4
    jae 9f
    mov eax, r15d
    imul eax, ebx
    add eax, r12d
    mov [rsp], eax
    lea edi, [rbx + ID_CS + 0x18]
    mov esi, eax
    mov edx, r13d
    mov ecx, r15d
    M r8d, MI_24
    call ui_hbtn
    test eax, UB_CLICK
    jz 2f
    mov [rip + cs_fmt], ebx
    mov dword ptr [rip + cs_tf_slot], -1
    cmp dword ptr [rip + g_focus], FOCUS_CS_HEX
    jne 2f
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
2:  cmp ebx, [rip + cs_fmt]
    jne 3f
    COLOR r9d, T_ACTIVE
    mov edi, [rsp]
    add edi, [rip + g_mt + 4*MI_2]
    mov esi, r13d
    add esi, [rip + g_mt + 4*MI_2]
    mov edx, r15d
    sub edx, [rip + g_mt + 4*MI_4]
    M ecx, MI_20
    M r8d, MI_4
    call gfx_round_rect
3:  lea rax, [rip + fmt_names]
    mov r9, [rax + rbx*8]
    mov [rsp + 8], r9
    COLOR eax, T_FG
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 16]
    mov edx, r13d
    mov ecx, r15d
    M r8d, MI_24
    call ui_text_center
    add rsp, 16
    lea rdi, [rip + .Ls_format]
    mov rsi, [rsp + 8]
    mov edx, [rsp]
    mov ecx, r13d
    mov r8d, r15d
    M r9d, MI_24
    call dump_at
    inc ebx
    jmp 1b
9:  EPILOGUE

# field_count() -> eax the format's fields
field_count:
    mov eax, [rip + cs_fmt]
    lea rcx, [rip + fmt_fields]
    movzx eax, byte ptr [rcx + rax]
    ret

# field_text(i, argb): the field's text for the color, into cs_sb
field_text:
    PROLOGUE
    mov ebx, edi
    mov r12d, esi
    lea rdi, [rip + cs_sb]
    call sb_clear
    mov eax, [rip + cs_fmt]
    test eax, eax
    jnz 1f
    lea rdi, [rip + cs_sb]
    mov esi, r12d
    call push_hex
    EPILOGUE
1:  cmp eax, 3
    je 3f
    cmp ebx, 3
    je 2f
    mov ecx, 2                      # R G B: the byte at 16, 8, 0
    sub ecx, ebx
    shl ecx, 3
    mov eax, r12d
    shr eax, cl
    and eax, 255
    lea rdi, [rip + cs_sb]
    mov esi, eax
    call push_int
    EPILOGUE
2:  mov esi, r12d
    shr esi, 24
    lea rdi, [rip + cs_sb]
    call push_alpha
    EPILOGUE
3:  mov edi, r12d
    call hsl_of
    cmp ebx, 1
    cmove eax, edx
    cmp ebx, 2
    cmove eax, ecx
    lea rdi, [rip + cs_sb]
    mov esi, eax
    call push_int
    EPILOGUE

# field_apply(i): what the field says, as the color (a channel, or any notation in Hex)
field_apply:
    PROLOGUE 16
    mov ebx, edi
    mov ecx, [rip + cs_sel]
    lea rax, [rip + cs_real]
    mov r12d, [rax + rcx*4]
    imul rdi, rbx, TF_SIZE
    lea rax, [rip + cs_tf]
    add rdi, rax
    call tf_text
    mov r13, rax
    mov r14, rdx
    test r14, r14
    jz 9f
    mov eax, [rip + cs_fmt]
    test eax, eax
    jnz 1f
    mov rdi, r13
    mov rsi, r14
    call cs_parse
    test edx, edx
    jz 9f
    mov edi, eax
    call cs_set_color
    EPILOGUE
1:  # a number
    mov [rip + cs_pp], r13
    lea rax, [r13 + r14]
    mov [rip + cs_pe], rax
    mov r15d, [rip + cs_fmt]
    cmp r15d, 3
    je 4f
    cmp ebx, 3
    je 3f
    call read_num
    test ecx, ecx
    jz 9f
    call clamp255
    mov ecx, 2
    sub ecx, ebx
    shl ecx, 3
    shl eax, cl
    mov edx, 255
    shl edx, cl
    not edx
    and r12d, edx
    or r12d, eax
    mov edi, r12d
    call cs_set_color
    EPILOGUE
3:  call read_alpha
    shl eax, 24
    and r12d, 0x00ffffff
    or eax, r12d
    mov edi, eax
    call cs_set_color
    EPILOGUE
4:  call read_num
    test ecx, ecx
    jz 9f
    xor edx, edx
    mov ecx, 1000
    div ecx
    mov [rsp], eax                  # the number typed
    mov edi, r12d
    call hsl_of
    mov [rsp + 4], eax
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov eax, [rsp]
    test ebx, ebx
    jnz 5f
    xor edx, edx
    mov ecx, 360
    div ecx
    mov [rsp + 4], edx
    jmp 7f
5:  cmp eax, 100
    jbe 6f
    mov eax, 100
6:  lea rcx, [rsp + 4]
    mov [rcx + rbx*4], eax
7:  mov edi, [rsp + 4]
    mov esi, [rsp + 8]
    mov edx, [rsp + 12]
    call hsl2rgb
    and eax, 0x00ffffff
    and r12d, 0xff000000
    or eax, r12d
    mov edi, eax
    call cs_set_color
9:  EPILOGUE

# draw_fields(): the format's fields, labelled; the one with the keys keeps its text
draw_fields:
    PROLOGUE 32
    PK r12d, 0
    PK r13d, 4
    PK r14d, 8
    call field_count
    mov r15d, eax
    mov ecx, [rip + cs_sel]
    lea rax, [rip + cs_real]
    mov eax, [rax + rcx*4]
    mov [rsp + 16], eax
    # the texts follow the color, but not in the field being typed in
    cmp eax, [rip + cs_tf_color]
    jne 1f
    mov eax, [rip + cs_fmt]
    cmp eax, [rip + cs_tf_fmt]
    jne 1f
    mov eax, [rip + cs_sel]
    cmp eax, [rip + cs_tf_slot]
    je 3f
1:  xor ebx, ebx
2:  cmp ebx, r15d
    jae 21f
    cmp dword ptr [rip + g_focus], FOCUS_CS_HEX
    jne 22f
    cmp ebx, [rip + cs_fld]
    jne 22f
    mov eax, [rip + cs_sel]
    cmp eax, [rip + cs_tf_slot]
    jne 22f
    mov eax, [rip + cs_fmt]
    cmp eax, [rip + cs_tf_fmt]
    je 23f
22: mov edi, ebx
    mov esi, [rsp + 16]
    call field_text
    imul rdi, rbx, TF_SIZE
    lea rax, [rip + cs_tf]
    add rdi, rax
    mov rsi, [rip + cs_sb + SB_ptr]
    mov rdx, [rip + cs_sb + SB_len]
    call tf_set
23: inc ebx
    jmp 2b
21: mov eax, [rsp + 16]
    mov [rip + cs_tf_color], eax
    mov eax, [rip + cs_fmt]
    mov [rip + cs_tf_fmt], eax
    mov eax, [rip + cs_sel]
    mov [rip + cs_tf_slot], eax
3:  # the boxes
    lea eax, [r15 - 1]
    imul eax, [rip + g_mt + 4*MI_6]
    mov ecx, r14d
    sub ecx, eax
    mov eax, ecx
    xor edx, edx
    div r15d
    mov [rsp + 20], eax             # a field's width
    xor ebx, ebx
4:  cmp ebx, r15d
    jae 9f
    mov eax, [rsp + 20]
    add eax, [rip + g_mt + 4*MI_6]
    imul eax, ebx
    add eax, r12d
    mov [rsp + 24], eax
    mov eax, [rip + cs_fmt]
    shl eax, 2
    add eax, ebx
    lea rcx, [rip + field_labels]
    mov r8, [rcx + rax*8]
    mov [rsp + 8], r8
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 40]
    mov edx, r13d
    mov ecx, [rsp + 36]
    M r8d, MI_16
    mov r9, [rsp + 24]
    call ui_text_center
    add rsp, 16
    imul rdi, rbx, TF_SIZE
    lea rax, [rip + cs_tf]
    add rdi, rax
    mov [rsp], rdi
    lea eax, [rbx + ID_CS + 0x30]
    mov [rdi + TF_id], eax
    xor r9d, r9d
    cmp dword ptr [rip + g_focus], FOCUS_CS_HEX
    jne 5f
    cmp ebx, [rip + cs_fld]
    jne 5f
    mov r9d, 1
5:  lea rax, [rip + .Ls_empty]
    push rax
    push rax
    mov esi, [rsp + 40]
    mov edx, r13d
    add edx, [rip + g_mt + 4*MI_16]
    mov ecx, [rsp + 36]
    M r8d, MI_28
    call ui_textfield
    add rsp, 16
    test eax, UB_PRESS
    jz 6f
    mov [rip + cs_fld], ebx
    mov dword ptr [rip + g_focus], FOCUS_CS_HEX
    mov dword ptr [rip + g_dirty], 1
6:  lea rdi, [rip + .Ls_field]
    mov rsi, [rsp + 8]
    mov edx, [rsp + 24]
    mov ecx, r13d
    add ecx, [rip + g_mt + 4*MI_16]
    mov r8d, [rsp + 20]
    M r9d, MI_28
    call dump_at
    inc ebx
    jmp 4b
9:  EPILOGUE

# draw_swatches(): the colors the theme's file gives, two rows of ten; a click takes one
draw_swatches:
    PROLOGUE 32
    PK r12d, 0
    PK r13d, 4
    PK r14d, 8
    # the distinct colors the file gives, in key order
    mov dword ptr [rip + cs_swatch_n], 0
    xor ebx, ebx
1:  cmp ebx, T_COUNT
    jae 4f
    cmp dword ptr [rip + cs_swatch_n], CS_SWATCHES
    jae 4f
    bt qword ptr [rip + cs_def], rbx
    jnc 3f
    lea rax, [rip + cs_vals]
    mov eax, [rax + rbx*4]
    xor ecx, ecx
    lea rdx, [rip + cs_swatches]
2:  cmp ecx, [rip + cs_swatch_n]
    jae 21f
    cmp [rdx + rcx*4], eax
    je 3f
    inc ecx
    jmp 2b
21: mov [rdx + rcx*4], eax
    inc dword ptr [rip + cs_swatch_n]
3:  inc ebx
    jmp 1b
4:  M eax, MI_6
    imul eax, eax, 9
    mov ecx, r14d
    sub ecx, eax
    mov eax, ecx
    xor edx, edx
    mov ecx, 10
    div ecx
    mov r15d, eax                   # a swatch's width
    xor ebx, ebx
5:  cmp ebx, [rip + cs_swatch_n]
    jae 9f
    mov eax, ebx
    xor edx, edx
    mov ecx, 10
    div ecx
    mov [rsp], eax                  # row
    mov eax, r15d
    add eax, [rip + g_mt + 4*MI_6]
    imul eax, edx
    add eax, r12d
    mov [rsp + 4], eax              # x
    M eax, MI_20
    add eax, [rip + g_mt + 4*MI_6]
    imul eax, [rsp]
    add eax, r13d
    mov [rsp + 8], eax              # y
    lea edi, [rbx + ID_CS + 0x40]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, r15d
    M r8d, MI_20
    call ui_hbtn
    test eax, UB_CLICK
    jz 6f
    lea rax, [rip + cs_swatches]
    mov edi, [rax + rbx*4]
    call cs_set_color
6:  lea rax, [rip + cs_swatches]
    mov eax, [rax + rbx*4]
    push rax
    push rax
    mov edi, [rsp + 20]
    mov esi, [rsp + 24]
    mov edx, r15d
    M ecx, MI_20
    M r8d, MI_4
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    inc ebx
    jmp 5b
9:  EPILOGUE

# ---------------- the fields' keys ----------------

# FN cspage_field() -> the field with the keyboard
FN cspage_field
    mov eax, [rip + cs_fld]
    and eax, CS_FIELDS - 1
    imul rax, rax, TF_SIZE
    lea rcx, [rip + cs_tf]
    add rax, rcx
    ret

# FN cspage_key(keysym, char, mods) -> eax 1 when handled: Esc closes the picker, Enter and Tab end
#   the field (Tab moves to the next), the rest edits it and a color it makes shows at once
FN cspage_key
    PROLOGUE
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    cmp r12d, KEY_ESCAPE
    jne 1f
    call pk_close
    jmp 2f
1:  cmp r12d, KEY_RETURN
    je 3f
    cmp r12d, KEY_KP_ENTER
    je 3f
    cmp r12d, KEY_TAB
    jne 4f
    mov edi, [rip + cs_fld]
    call field_apply
    mov eax, [rip + cs_fld]
    inc eax
    mov ebx, eax
    call field_count
    cmp ebx, eax
    jb 11f
    xor ebx, ebx
11: mov [rip + cs_fld], ebx
    mov dword ptr [rip + cs_tf_slot], -1
    jmp 8f
3:  mov edi, [rip + cs_fld]
    call field_apply
2:  mov dword ptr [rip + g_focus], FOCUS_EDITOR
    mov dword ptr [rip + cs_tf_slot], -1
    jmp 8f
4:  call cspage_field
    mov rdi, rax
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call tf_key
    test eax, eax
    jz 9f
    mov edi, [rip + cs_fld]
    call field_apply
8:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
9:  EPILOGUE

# ---------------- headless commands ----------------

# color-page: open the page
c_page:
    PROLOGUE
    call cmd_color_scheme
    xor eax, eax
    EPILOGUE

# slot_of(ptr, len) -> eax the key's slot, or -1
slot_of:
    jmp theme_slot_find

# word(ptr, len) -> rax len of the first word (to a space)
word_len:
    xor eax, eax
1:  cmp rax, rsi
    jae 2f
    cmp byte ptr [rdi + rax], ' '
    je 2f
    inc rax
    jmp 1b
2:  ret

# color-page-select KEY
c_select:
    PROLOGUE
    mov rdi, rsi
    mov rsi, rdx
    call slot_of
    test eax, eax
    js 9f
    mov edi, eax
    call cs_select
9:  xor eax, eax
    EPILOGUE

# color-page-set KEY COLOR: COLOR in any notation the fields take
c_set:
    PROLOGUE
    mov rbx, rsi
    mov r12, rdx
    call cs_sync
    mov rdi, rbx
    mov rsi, r12
    call word_len
    mov r13, rax
    mov rdi, rbx
    mov rsi, r13
    call slot_of
    test eax, eax
    js 9f
    mov r14d, eax
    lea rdi, [rbx + r13]
    mov rsi, r12
    sub rsi, r13
    call cs_parse
    test edx, edx
    jz 9f
    mov edi, r14d
    mov esi, eax
    call cs_set
9:  xor eax, eax
    EPILOGUE

# color-page-save, color-page-revert
c_save:
    PROLOGUE
    call cs_save
    xor eax, eax
    EPILOGUE

c_revert:
    PROLOGUE
    call cs_revert
    xor eax, eax
    EPILOGUE

# color-page-picker: open or close the picker; color-page-format hex|rgb|rgba|hsl
c_picker:
    PROLOGUE
    xor dword ptr [rip + cs_pk_open], 1
    mov dword ptr [rip + g_dirty], 1
    xor eax, eax
    EPILOGUE

c_format:
    PROLOGUE
    mov rbx, rsi
    mov r12, rdx
    xor r13d, r13d
1:  cmp r13d, 4
    jae 9f
    lea rax, [rip + fmt_words]
    mov rdx, [rax + r13*8]
    mov rdi, rbx
    mov rsi, r12
    call str_eq_cstr
    test eax, eax
    jnz 2f
    inc r13d
    jmp 1b
2:  mov [rip + cs_fmt], r13d
    mov dword ptr [rip + cs_tf_slot], -1
    mov dword ptr [rip + g_dirty], 1
9:  xor eax, eax
    EPILOGUE

# print-color-page: "theme=ID sel=KEY value=#hex dirty=N picker=0|1 fmt=…", what the last frame drew,
#   and each field's text
c_print:
    mov [rip + cs_out], rdi
    PROLOGUE
    call cs_sync
    mov rdi, [rip + cs_out]
    lea rsi, [rip + .Ls_p_theme]
    call sb_push_cstr
    mov rdi, [rip + cs_theme]
    call theme_entry
    mov rsi, [rax + TH_id]
    mov rdi, [rip + cs_out]
    call sb_push_cstr
    mov rdi, [rip + cs_out]
    lea rsi, [rip + .Ls_p_sel]
    call sb_push_cstr
    mov edi, [rip + cs_sel]
    call theme_slot_name
    mov rdi, [rip + cs_out]
    mov rsi, rax
    call sb_push_cstr
    mov rdi, [rip + cs_out]
    lea rsi, [rip + .Ls_p_value]
    call sb_push_cstr
    mov ecx, [rip + cs_sel]
    lea rax, [rip + cs_real]
    mov esi, [rax + rcx*4]
    mov rdi, [rip + cs_out]
    call push_hex
    mov rdi, [rip + cs_out]
    lea rsi, [rip + .Ls_p_dirty]
    call sb_push_cstr
    call cs_dirty
    mov rdi, [rip + cs_out]
    mov esi, eax
    call push_int
    mov rdi, [rip + cs_out]
    lea rsi, [rip + .Ls_p_picker]
    call sb_push_cstr
    mov rdi, [rip + cs_out]
    mov esi, [rip + cs_pk_open]
    call push_int
    mov rdi, [rip + cs_out]
    lea rsi, [rip + .Ls_p_fmt]
    call sb_push_cstr
    mov eax, [rip + cs_fmt]
    lea rcx, [rip + fmt_words]
    mov rsi, [rcx + rax*8]
    mov rdi, [rip + cs_out]
    call sb_push_cstr
    mov rdi, [rip + cs_out]
    mov esi, 10
    call sb_push_byte
    mov rdi, [rip + cs_out]
    mov rsi, [rip + cs_dump + SB_ptr]
    mov rdx, [rip + cs_dump + SB_len]
    call sb_push
    cmp dword ptr [rip + cs_pk_open], 0
    je 9f
    xor ebx, ebx
1:  call field_count
    cmp ebx, eax
    jae 9f
    mov rdi, [rip + cs_out]
    lea rsi, [rip + .Ls_p_text]
    call sb_push_cstr
    imul rdi, rbx, TF_SIZE
    lea rax, [rip + cs_tf]
    add rdi, rax
    call tf_text
    mov rdi, [rip + cs_out]
    mov rsi, rax
    call sb_push
    mov rdi, [rip + cs_out]
    mov esi, 10
    call sb_push_byte
    inc ebx
    jmp 1b
9:  xor eax, eax
    EPILOGUE

.section .rodata
hexdig: .ascii "0123456789abcdef"
.Lt_title: .asciz "Color Scheme"
.Ls_sep: .asciz " \xc2\xb7 "
.Ls_copy_note: .asciz "built-in: Save keeps a copy in ~/.config/flint/themes"
.Ls_live_note: .asciz " \xc2\xb7 edits show in every window at once"
.Ls_themes_dir: .asciz "/themes/"
.Ls_custom_file: .asciz "-custom.theme"
.Ls_custom_name: .asciz " (custom)"
.Ls_name_eq: .asciz "name = "
.Ls_kind_dark: .asciz "\nkind = dark\n\n"
.Ls_kind_light: .asciz "\nkind = light\n\n"
.Ls_syntax_hdr: .asciz "\n[syntax]\n"
.Ls_terminal_hdr: .asciz "\n[terminal]\n"
.Ls_eq: .asciz "= "
.Ls_not_saved: .asciz "The theme could not be saved"
.Ls_saved_to: .asciz "Saved to "
.Lb_save: .asciz "Save"
.Lb_saved: .asciz "Saved"
.Lb_revert: .asciz "Revert"
.Lb_derive: .asciz "Use derived"
.Lb_undo: .asciz "Undo"
.Lb_done: .asciz "Done"
.Lb_close: .asciz "\xc3\x97"
.Ls_esc: .asciz "Esc"
.Ls_edited_sep: .asciz " edited \xc2\xb7 "
.Ls_derived: .asciz "derived"
.Ls_edited: .asciz "edited"
.Ls_from_file: .asciz "Set in the theme file"
.Ls_from_derive: .asciz "Not in the theme file: derived from the others"
.Ls_pick_tail: .asciz "  Pick\xe2\x80\xa6"
.Ls_contrast: .asciz "Contrast "
.Ls_contrast_with: .asciz ":1 with "
.Ls_preview_cap: .asciz "Preview \xc2\xb7 each key in its color; click a line to choose its key"
.Ls_saved_as: .asciz "Saved as "
.Ls_empty: .asciz ""
.Ls_rgba: .asciz "rgba("
.Ls_rgb: .asciz "rgb("
.Ls_hsla: .asciz "hsla("
.Ls_hsl: .asciz "hsl("
.Ls_at: .asciz " at="
.Ls_button: .asciz "button"
.Ls_group: .asciz "group"
.Ls_key: .asciz "key"
.Ls_swatch: .asciz "swatch"
.Ls_sample: .asciz "sample"
.Ls_picker: .asciz "picker"
.Ls_square: .asciz "square"
.Ls_hue: .asciz "hue"
.Ls_alpha: .asciz "alpha"
.Ls_format: .asciz "format"
.Ls_field: .asciz "field"
.Ls_p_theme: .asciz "theme="
.Ls_p_sel: .asciz " sel="
.Ls_p_value: .asciz " value="
.Ls_p_dirty: .asciz " dirty="
.Ls_p_picker: .asciz " picker="
.Ls_p_fmt: .asciz " fmt="
.Ls_p_text: .asciz "text "
.Lc_page: .asciz "color-page"
.Lc_select: .asciz "color-page-select"
.Lc_set: .asciz "color-page-set"
.Lc_save: .asciz "color-page-save"
.Lc_revert: .asciz "color-page-revert"
.Lc_picker: .asciz "color-page-picker"
.Lc_format: .asciz "color-page-format"
.Lc_print: .asciz "print-color-page"
.Lg0: .asciz "Editor"
.Lg1: .asciz "Interface"
.Lg2: .asciz "Diagnostics"
.Lg3: .asciz "Syntax"
.Lg4: .asciz "Terminal"
.Lg5: .asciz "Git"
.Lg6: .asciz "File icons"
.Lf0: .asciz "Hex"
.Lf1: .asciz "RGB"
.Lf2: .asciz "RGBA"
.Lf3: .asciz "HSL"
.Lw0: .asciz "hex"
.Lw1: .asciz "rgb"
.Lw2: .asciz "rgba"
.Lw3: .asciz "hsl"
.Ll_hex: .asciz "Hex, rgb(), rgba() or hsl()"
.Ll_r: .asciz "R"
.Ll_g: .asciz "G"
.Ll_b: .asciz "B"
.Ll_a: .asciz "A"
.Ll_h: .asciz "H"
.Ll_s: .asciz "S %"
.Ll_l: .asciz "L %"
# what each key colors, in slot order
.Ld0: .asciz "Editor and terminal background"
.Ld1: .asciz "Default text"
.Ld2: .asciz "Active tab line, buttons, links, focus"
.Ld3: .asciz "Sidebar and panels"
.Ld4: .asciz "Title bar"
.Ld5: .asciz "Lines between areas"
.Ld6: .asciz "Secondary text"
.Ld7: .asciz "Line numbers"
.Ld8: .asciz "The cursor line's number"
.Ld9: .asciz "The line the cursor is on"
.Ld10: .asciz "Selected text"
.Ld11: .asciz "The caret"
.Ld12: .asciz "The row under the pointer"
.Ld13: .asciz "The chosen row in lists and menus"
.Ld14: .asciz "Completion, hover cards and menus"
.Ld15: .asciz "Text fields"
.Ld16: .asciz "Scrollbar thumbs"
.Ld17: .asciz "Status bar"
.Ld18: .asciz "Tab strip and the other tabs"
.Ld19: .asciz "The current tab"
.Ld20: .asciz "Errors: squiggles and counts"
.Ld21: .asciz "Warnings"
.Ld22: .asciz "Running, passed, done"
.Ld23: .asciz "Find matches"
.Ld24: .asciz "Indent guides"
.Ld25: .asciz "Text on the accent"
.Ld26: .asciz "Sidebar text"
.Lds0: .asciz "Plain code"
.Lds1: .asciz "func, return, if"
.Lds2: .asciz "Type names"
.Lds3: .asciz "Functions and calls"
.Lds4: .asciz "Strings"
.Lds5: .asciz "Numbers"
.Lds6: .asciz "Comments"
.Lds7: .asciz "Constants"
.Lds8: .asciz "+ = :="
.Lds9: .asciz "Brackets and commas"
.Lds10: .asciz "#include, build tags"
.Lds11: .asciz "Variables and fields"
.Lds12: .asciz "int, len, true"
.Lds13: .asciz "Attributes and struct tags"
.Lds14: .asciz "HTML and XML tags"
.Lds15: .asciz "Markdown headings"
.Lds16: .asciz "Added lines in diffs"
.Lds17: .asciz "Removed lines in diffs"
.Lds18: .asciz "\\n and other escapes"
.Lds19: .asciz "Links"
.Ldt0: .asciz "Terminal color 0, black"
.Ldt1: .asciz "Terminal color 1, red"
.Ldt2: .asciz "Terminal color 2, green"
.Ldt3: .asciz "Terminal color 3, yellow"
.Ldt4: .asciz "Terminal color 4, blue"
.Ldt5: .asciz "Terminal color 5, magenta"
.Ldt6: .asciz "Terminal color 6, cyan"
.Ldt7: .asciz "Terminal color 7, white"
.Ldt8: .asciz "Terminal color 8, bright black"
.Ldt9: .asciz "Terminal color 9, bright red"
.Ldt10: .asciz "Terminal color 10, bright green"
.Ldt11: .asciz "Terminal color 11, bright yellow"
.Ldt12: .asciz "Terminal color 12, bright blue"
.Ldt13: .asciz "Terminal color 13, bright magenta"
.Ldt14: .asciz "Terminal color 14, bright cyan"
.Ldt15: .asciz "Terminal color 15, bright white"
.Ldg0: .asciz "Added files and gutter marks"
.Ldg1: .asciz "Modified files and gutter marks"
.Ldg2: .asciz "Deleted lines in the gutter"
.Ldi0: .asciz "File icons: Ruby, Git files"
.Ldi1: .asciz "File icons: Makefile, Rust, HTML"
.Ldi2: .asciz "File icons: JSON, JavaScript"
.Ldi3: .asciz "File icons: shell scripts, Vue"
.Ldi4: .asciz "File icons: folders, Markdown, TypeScript"
.Ldi5: .asciz "File icons: go.mod, C#"
.Ldi6: .asciz "File icons: Sass, CSS"
.Ldi7: .asciz "File icons: Go, Docker"
.Ldi8: .asciz "File icons: config and dotfiles"
.Ldi9: .asciz "File icons: license, plain text"
.Ldp0: .asciz "Inlay hint text"
.Ldp1: .asciz "Inlay hint background"
.Ldp2: .asciz "Inline completion text"
.Ldp3: .asciz "Code lens"
.Ldp4: .asciz "Other uses of the symbol at the cursor"
.Ldp5: .asciz "Writes to that symbol"
.Ldp6: .asciz "Info diagnostics"
.Ldp7: .asciz "Hint diagnostics"
.Ldp8: .asciz "Rules in Markdown and hover cards"
.Ldp9: .asciz "Code in Markdown and chat"
.Ldp10: .asciz "Your messages in the agents panel"
.Ldp11: .asciz "The agents panel's message box"
.p2align 3
group_names: .quad .Lg0, .Lg1, .Lg2, .Lg3, .Lg4, .Lg5, .Lg6
fmt_names: .quad .Lf0, .Lf1, .Lf2, .Lf3
fmt_words: .quad .Lw0, .Lw1, .Lw2, .Lw3
fmt_fields: .byte 1, 3, 4, 3
.p2align 3
field_labels:
    .quad .Ll_hex, 0, 0, 0
    .quad .Ll_r, .Ll_g, .Ll_b, 0
    .quad .Ll_r, .Ll_g, .Ll_b, .Ll_a
    .quad .Ll_h, .Ll_s, .Ll_l, 0
slot_descs:
    .quad .Ld0, .Ld1, .Ld2, .Ld3, .Ld4, .Ld5, .Ld6, .Ld7, .Ld8, .Ld9, .Ld10, .Ld11, .Ld12, .Ld13
    .quad .Ld14, .Ld15, .Ld16, .Ld17, .Ld18, .Ld19, .Ld20, .Ld21, .Ld22, .Ld23, .Ld24, .Ld25, .Ld26
    .quad .Lds0, .Lds1, .Lds2, .Lds3, .Lds4, .Lds5, .Lds6, .Lds7, .Lds8, .Lds9, .Lds10, .Lds11
    .quad .Lds12, .Lds13, .Lds14, .Lds15, .Lds16, .Lds17, .Lds18, .Lds19
    .quad .Ldt0, .Ldt1, .Ldt2, .Ldt3, .Ldt4, .Ldt5, .Ldt6, .Ldt7, .Ldt8, .Ldt9, .Ldt10, .Ldt11
    .quad .Ldt12, .Ldt13, .Ldt14, .Ldt15
    .quad .Ldg0, .Ldg1, .Ldg2
    .quad .Ldi0, .Ldi1, .Ldi2, .Ldi3, .Ldi4, .Ldi5, .Ldi6, .Ldi7, .Ldi8, .Ldi9
    .quad .Ldp0, .Ldp1, .Ldp2, .Ldp3, .Ldp4, .Ldp5, .Ldp6, .Ldp7, .Ldp8, .Ldp9, .Ldp10, .Ldp11
# the groups: their first entry in gslots (and the end)
gstart: .byte 0, 16, 34, 39, 59, 75, 78, 88
gslots:
    .byte T_BG, T_FG, T_LINE_HL, T_LINENO, T_LINENO_ACTIVE, T_SELECTION, T_CURSOR, T_MATCH
    .byte T_GUIDE, T_HIGHLIGHT, T_HIGHLIGHT_WRITE, T_INLAY, T_INLAY_BG, T_GHOST, T_CODELENS, T_RULE
    .byte T_ACCENT, T_ACCENT_FG, T_TITLEBAR, T_PANEL, T_PANEL_FG, T_BORDER, T_MUTED, T_HOVER
    .byte T_ACTIVE, T_POPUP, T_INPUT, T_SCROLLBAR, T_STATUS, T_TAB, T_TAB_ACTIVE, T_CODE_BG
    .byte T_PROMPT_BG, T_AGENT_INPUT
    .byte T_ERROR, T_WARNING, T_SUCCESS, T_INFO, T_HINT
    .byte T_SYN + 0, T_SYN + 1, T_SYN + 2, T_SYN + 3, T_SYN + 4, T_SYN + 5, T_SYN + 6, T_SYN + 7
    .byte T_SYN + 8, T_SYN + 9, T_SYN + 10, T_SYN + 11, T_SYN + 12, T_SYN + 13, T_SYN + 14
    .byte T_SYN + 15, T_SYN + 16, T_SYN + 17, T_SYN + 18, T_SYN + 19
    .byte T_TERM + 0, T_TERM + 1, T_TERM + 2, T_TERM + 3, T_TERM + 4, T_TERM + 5, T_TERM + 6
    .byte T_TERM + 7, T_TERM + 8, T_TERM + 9, T_TERM + 10, T_TERM + 11, T_TERM + 12, T_TERM + 13
    .byte T_TERM + 14, T_TERM + 15
    .byte T_GIT_ADD, T_GIT_MOD, T_GIT_DEL
    .byte T_ICON + 0, T_ICON + 1, T_ICON + 2, T_ICON + 3, T_ICON + 4, T_ICON + 5, T_ICON + 6
    .byte T_ICON + 7, T_ICON + 8, T_ICON + 9
# grounds: contrast is measured against fg for these
grounds:
    .byte T_PANEL, T_TITLEBAR, T_BORDER, T_HOVER, T_ACTIVE, T_POPUP, T_INPUT, T_STATUS, T_TAB
    .byte T_TAB_ACTIVE, T_SELECTION, T_LINE_HL, T_MATCH, T_GUIDE, T_INLAY_BG, T_HIGHLIGHT
    .byte T_HIGHLIGHT_WRITE, T_CODE_BG, T_PROMPT_BG, T_AGENT_INPUT, T_SCROLLBAR, NO

sample_kind:
    .byte KG, KT, KA, KG, KG, KH, KT, KT, KT, KG, KG, KV, KG, KG, KG, KG, KB, KG, KG, KG
    .byte KS, KS, KT, KG, KV, KA, KT
    .byte KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT
    .byte KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT, KT
    .byte KT, KT, KT
    .byte KI, KI, KI, KI, KI, KI, KI, KI, KI, KI
    .byte KT, KG, KT, KT, KG, KG, KS, KS, KH, KG, KG, KG
.p2align 3
sample_text:
    .quad .Le0, .Le1, .Le2, .Le3, .Le4, .Le5, .Le6, .Le7, .Le8, .Le9, .Le10, .Le11, .Le12, .Le13
    .quad .Le14, .Le15, .Le16, .Le17, .Le18, .Le19, .Le20, .Le21, .Le22, .Le23, .Le24, .Le25, .Le26
    .quad .Les0, .Les1, .Les2, .Les3, .Les4, .Les5, .Les6, .Les7, .Les8, .Les9, .Les10, .Les11
    .quad .Les12, .Les13, .Les14, .Les15, .Les16, .Les17, .Les18, .Les19
    .quad .Let0, .Let1, .Let2, .Let3, .Let4, .Let5, .Let6, .Let7, .Let8, .Let9, .Let10, .Let11
    .quad .Let12, .Let13, .Let14, .Let15
    .quad .Leg0, .Leg1, .Leg2
    .quad .Ldi0 + 12, .Ldi1 + 12, .Ldi2 + 12, .Ldi3 + 12, .Ldi4 + 12, .Ldi5 + 12, .Ldi6 + 12
    .quad .Ldi7 + 12, .Ldi8 + 12, .Ldi9 + 12
    .quad .Lep0, .Lep1, .Lep2, .Lep3, .Lep4, .Lep5, .Lep6, .Lep7, .Lep8, .Lep9, .Lep10, .Lep11
.section .rodata
.Le0: .asciz "Editor background"
.Le1: .asciz "Default text"
.Le2: .asciz "Accent button"
.Le3: .asciz "Sidebar"
.Le4: .asciz "Title bar"
.Le5: .asciz "Border"
.Le6: .asciz "Muted text"
.Le7: .asciz "  42  line number"
.Le8: .asciz "  43  cursor line's number"
.Le9: .asciz "The line the cursor is on"
.Le10: .asciz "Selected text"
.Le11: .asciz "Caret"
.Le12: .asciz "Hovered row"
.Le13: .asciz "Chosen row"
.Le14: .asciz "Completion popup"
.Le15: .asciz "Text field"
.Le16: .asciz "Scrollbar"
.Le17: .asciz "Status bar"
.Le18: .asciz "Tab"
.Le19: .asciz "Current tab"
.Le20: .asciz "undefined: greet"
.Le21: .asciz "declared and not used"
.Le22: .asciz "\xe2\x9c\x93 tests passed"
.Le23: .asciz "Find match"
.Le24: .asciz "Indent guide"
.Le25: .asciz "Text on accent"
.Le26: .asciz "Sidebar text"
.Les0: .asciz "Plain text"
.Les1: .asciz "func return if"
.Les2: .asciz "Greeter"
.Les3: .asciz "greet()"
.Les4: .asciz "'String \\n'"
.Les5: .asciz "12345"
.Les6: .asciz "// A comment"
.Les7: .asciz "MAX_SIZE"
.Les8: .asciz "+ - = :="
.Les9: .asciz "( ) { } ,"
.Les10: .asciz "#include"
.Les11: .asciz "count"
.Les12: .asciz "len int true"
.Les13: .asciz "@Override"
.Les14: .asciz "<div>"
.Les15: .asciz "# Heading"
.Les16: .asciz "+ added line"
.Les17: .asciz "- removed line"
.Les18: .asciz "\\n \\t"
.Les19: .asciz "https://example.com"
.Let0: .asciz "black"
.Let1: .asciz "red"
.Let2: .asciz "green"
.Let3: .asciz "yellow"
.Let4: .asciz "blue"
.Let5: .asciz "magenta"
.Let6: .asciz "cyan"
.Let7: .asciz "white"
.Let8: .asciz "bright black"
.Let9: .asciz "bright red"
.Let10: .asciz "bright green"
.Let11: .asciz "bright yellow"
.Let12: .asciz "bright blue"
.Let13: .asciz "bright magenta"
.Let14: .asciz "bright cyan"
.Let15: .asciz "bright white"
.Leg0: .asciz "added.go"
.Leg1: .asciz "modified.go"
.Leg2: .asciz "deleted line"
.Lep0: .asciz "name: inlay hint"
.Lep1: .asciz "Inlay hint background"
.Lep2: .asciz "ghost completion"
.Lep3: .asciz "3 references"
.Lep4: .asciz "Symbol highlight"
.Lep5: .asciz "Write highlight"
.Lep6: .asciz "info: a note"
.Lep7: .asciz "hint: a suggestion"
.Lep8: .asciz "Rule"
.Lep9: .asciz "code block"
.Lep10: .asciz "Your message"
.Lep11: .asciz "Message box"

# ---------------- the components ----------------
.macro SH t, x, y, w, h, fill, ts, flags
    .quad \t
    .short \x, \y, \w, \h
    .byte \fill, \ts, \flags, 0
    .long 0
.endm
.macro PIN x, y, slot
    .short \x, \y
    .byte \slot, 0, 0, 0
.endm
.equ FT, T_SYN + C_TEXT
.p2align 3
# by slot: the component(s) a key is shown in (NO: its sample line instead)
key_comp_a:
    .byte 9, 9, 3, 1, 0, 2, 6, 9, 9, 9, 9, 9, 1, 1, 4, 7, 5, 6, 3, 3
    .byte NO, NO, NO, 9, 9, 7, 1
    .byte NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO
    .byte 9, 9, 9, 9, 9, 9, NO, NO, 10, 8, 8, 8
key_comp_b:
    .byte NO, NO, 7, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, 4, NO, NO, NO, NO, NO, NO
    .byte NO, NO, NO, NO, NO, NO, NO
    .byte NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO
    .byte NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO
.p2align 3
comps:
    .quad c0_sh, c0_pin
    .short 520, 40, 6, 2
    .quad c1_sh, c1_pin
    .short 260, 184, 9, 4
    .quad c2_sh, c2_pin
    .short 420, 180, 5, 2
    .quad c3_sh, c3_pin
    .short 400, 40, 6, 4
    .quad c4_sh, c4_pin
    .short 300, 114, 14, 4
    .quad c5_sh, c5_pin
    .short 380, 150, 5, 1
    .quad c6_sh, c6_pin
    .short 400, 30, 6, 2
    .quad c7_sh, c7_pin
    .short 320, 78, 4, 3
    .quad c8_sh, c8_pin
    .short 400, 196, 5, 3
    .quad c9_sh, c9_pin
    .short 440, 186, 38, 15
    .quad c10_sh, c10_pin
    .short 360, 104, 4, 1
comp_names: .quad .Lcn0, .Lcn1, .Lcn2, .Lcn3, .Lcn4, .Lcn5, .Lcn6, .Lcn7, .Lcn8, .Lcn9, .Lcn10
# the title bar
c0_sh:
    SH 0, 0, 0, 520, 40, T_TITLEBAR, NO, SF_ROUND
    SH 0, 14, 14, 11, 11, T_ERROR, NO, SF_ROUND
    SH 0, 31, 14, 11, 11, T_WARNING, NO, SF_ROUND
    SH 0, 48, 14, 11, 11, T_SUCCESS, NO, SF_ROUND
    SH .Lk_title, 0, 0, 520, 40, NO, T_MUTED, SF_CENTER
    SH 0, 0, 39, 520, 1, T_BORDER, NO, 0
c0_pin:
    PIN 70, -24, T_TITLEBAR
    PIN 300, -24, T_MUTED
# the sidebar
c1_sh:
    SH 0, 0, 0, 260, 184, T_PANEL, NO, SF_ROUND
    SH 0, 0, 36, 260, 28, T_ACTIVE, NO, 0
    SH 0, 0, 120, 260, 28, T_HOVER, NO, 0
    SH .Lk_app, 14, 8, 0, 28, NO, T_PANEL_FG, 0
    SH .Lk_main, 30, 36, 0, 28, NO, T_PANEL_FG, 0
    SH .Lk_theme, 30, 64, 0, 28, NO, T_PANEL_FG, 0
    SH .Lk_cspage, 30, 92, 0, 28, NO, T_PANEL_FG, 0
    SH .Lk_make, 14, 120, 0, 28, NO, T_PANEL_FG, 0
    SH .Lk_readme, 14, 148, 0, 28, NO, T_PANEL_FG, 0
c1_pin:
    PIN 270, 40, T_ACTIVE
    PIN 270, 68, T_PANEL_FG
    PIN 270, 124, T_HOVER
    PIN 270, 158, T_PANEL
# two panes and the line between
c2_sh:
    SH 0, 0, 0, 170, 180, T_PANEL, NO, 0
    SH .Lk_explorer, 14, 8, 0, 24, NO, T_PANEL_FG, 0
    SH 0, 170, 0, 1, 180, T_BORDER, NO, 0
    SH 0, 171, 0, 249, 180, T_BG, NO, 0
    SH .Lk_main, 186, 8, 0, 24, NO, T_FG, 0
c2_pin:
    PIN 180, 80, T_BORDER
    PIN 14, 150, T_PANEL
# the tab strip
c3_sh:
    SH 0, 0, 0, 400, 40, T_TAB, NO, 0
    SH 0, 0, 39, 400, 1, T_BORDER, NO, 0
    SH .Lk_main, 0, 0, 110, 40, T_TAB_ACTIVE, T_FG, SF_CENTER
    SH 0, 0, 0, 110, 2, T_ACCENT, NO, 0
    SH .Lk_theme, 110, 0, 110, 39, NO, T_MUTED, SF_CENTER
    SH .Lk_readme, 220, 0, 120, 39, NO, T_MUTED, SF_CENTER
c3_pin:
    PIN 10, -24, T_ACCENT
    PIN 10, 46, T_TAB_ACTIVE
    PIN 130, 46, T_MUTED
    PIN 346, 10, T_TAB
# the completion popup
c4_sh:
    SH 0, 0, 0, 300, 114, T_POPUP, NO, SF_FRAME
    SH 0, 5, 5, 290, 26, T_ACTIVE, NO, SF_ROUND
    SH .Lk_sprintf, 14, 5, 0, 26, NO, T_FG, SF_CODE
    SH .Lk_spr, 14, 5, 0, 26, NO, T_ACCENT, SF_CODE
    SH .Lk_string, 230, 5, 0, 26, NO, T_MUTED, SF_CODE
    SH .Lk_sprint, 14, 31, 0, 26, NO, T_FG, SF_CODE
    SH .Lk_spr, 14, 31, 0, 26, NO, T_ACCENT, SF_CODE
    SH .Lk_string, 230, 31, 0, 26, NO, T_MUTED, SF_CODE
    SH .Lk_sprintln, 14, 57, 0, 26, NO, T_FG, SF_CODE
    SH .Lk_spr, 14, 57, 0, 26, NO, T_ACCENT, SF_CODE
    SH .Lk_string, 230, 57, 0, 26, NO, T_MUTED, SF_CODE
    SH .Lk_sscan, 14, 83, 0, 26, NO, T_FG, SF_CODE
    SH .Lk_s, 14, 83, 0, 26, NO, T_ACCENT, SF_CODE
    SH .Lk_int, 230, 83, 0, 26, NO, T_MUTED, SF_CODE
c4_pin:
    PIN 310, 8, T_ACTIVE
    PIN 310, 36, T_MUTED
    PIN 310, 88, T_POPUP
    PIN -64, 8, T_ACCENT
# a scrolled editor
c5_sh:
    SH 0, 0, 0, 380, 150, T_BG, NO, SF_ROUND
    SH .Lk_c1, 16, 14, 0, 22, NO, FT, SF_CODE
    SH .Lk_c2, 16, 36, 0, 22, NO, FT, SF_CODE
    SH .Lk_c3, 16, 58, 0, 22, NO, FT, SF_CODE
    SH 0, 368, 20, 6, 70, T_SCROLLBAR, NO, SF_ROUND
c5_pin:
    PIN 388, 40, T_SCROLLBAR
# the status bar
c6_sh:
    SH 0, 0, 0, 400, 30, T_STATUS, NO, 0
    SH 0, 0, 0, 400, 1, T_BORDER, NO, 0
    SH .Lk_branch, 12, 0, 0, 30, NO, T_MUTED, 0
    SH .Lk_pos, 210, 0, 0, 30, NO, T_MUTED, 0
    SH .Lk_utf8, 310, 0, 0, 30, NO, T_MUTED, 0
    SH .Lk_go, 370, 0, 0, 30, NO, T_MUTED, 0
c6_pin:
    PIN 12, -24, T_STATUS
    PIN 210, 36, T_MUTED
# a field and buttons
c7_sh:
    SH 0, 0, 0, 320, 34, T_INPUT, NO, SF_FRAME
    SH .Lk_search, 0, 0, 320, 34, NO, T_MUTED, SF_PAD
    SH .Lk_save, 0, 46, 80, 32, T_ACCENT, T_ACCENT_FG, SF_ROUND | SF_CENTER
    SH .Lk_cancel, 90, 46, 90, 32, T_BG, T_FG, SF_FRAME | SF_CENTER
c7_pin:
    PIN 330, 8, T_INPUT
    PIN 190, 40, T_ACCENT
    PIN 190, 62, T_ACCENT_FG
# the agents panel
c8_sh:
    SH 0, 0, 0, 400, 196, T_BG, NO, SF_ROUND
    SH .Lk_prompt, 220, 14, 166, 32, T_PROMPT_BG, T_FG, SF_ROUND | SF_PAD
    SH .Lk_changed, 14, 56, 0, 22, NO, T_FG, 0
    SH .Lk_hsl, 14, 86, 372, 30, T_CODE_BG, T_FG, SF_ROUND | SF_PAD | SF_CODE
    SH .Lk_ask, 14, 148, 372, 34, T_AGENT_INPUT, T_MUTED, SF_ROUND | SF_PAD
c8_pin:
    PIN 410, 20, T_PROMPT_BG
    PIN 410, 92, T_CODE_BG
    PIN 410, 156, T_AGENT_INPUT
# a code editor
c9_sh:
    SH 0, 0, 0, 440, 186, T_BG, NO, SF_ROUND
    SH 0, 0, 70, 440, 22, T_LINE_HL, NO, 0
    SH .Lk_refs, 50, 4, 0, 20, NO, T_CODELENS, SF_SMALL
    SH .Lk_n1, 8, 26, 28, 22, NO, T_LINENO, SF_CENTER | SF_CODE
    SH .Lk_n2, 8, 48, 28, 22, NO, T_LINENO, SF_CENTER | SF_CODE
    SH .Lk_n3, 8, 70, 28, 22, NO, T_LINENO_ACTIVE, SF_CENTER | SF_CODE
    SH .Lk_n4, 8, 92, 28, 22, NO, T_LINENO, SF_CENTER | SF_CODE
    SH .Lk_n5, 8, 114, 28, 22, NO, T_LINENO, SF_CENTER | SF_CODE
    SH .Lk_n6, 8, 136, 28, 22, NO, T_LINENO, SF_CENTER | SF_CODE
    SH .Lk_n7, 8, 158, 28, 22, NO, T_LINENO, SF_CENTER | SF_CODE
    SH 0, 52, 48, 1, 66, T_GUIDE, NO, 0
    SH .Lk_func, 50, 26, 0, 22, NO, T_SYN + C_KEYWORD, SF_CODE
    SH .Lk_hello, 0, 26, 0, 22, NO, T_SYN + C_FUNCTION, SF_CODE | SF_FLOW
    SH .Lk_name_sp, 0, 26, 0, 22, NO, T_FG, SF_CODE | SF_FLOW
    SH .Lk_string, 0, 26, 0, 22, NO, T_SYN + C_BUILTIN, SF_CODE | SF_FLOW
    SH .Lk_open, 0, 26, 0, 22, NO, T_FG, SF_CODE | SF_FLOW
    SH .Lk_indent, 50, 48, 0, 22, NO, T_FG, SF_CODE
    SH .Lk_msg, 0, 50, 0, 18, T_HIGHLIGHT_WRITE, T_FG, SF_CODE | SF_FLOW
    SH .Lk_assign, 0, 48, 0, 22, NO, T_FG, SF_CODE | SF_FLOW
    SH .Lk_hi, 0, 48, 0, 22, NO, T_SYN + C_STRING, SF_CODE | SF_FLOW
    SH .Lk_indent, 50, 70, 0, 22, NO, T_FG, SF_CODE
    SH .Lk_fmt, 0, 70, 0, 22, NO, T_FG, SF_CODE | SF_FLOW
    SH .Lk_println, 0, 70, 0, 22, NO, T_SYN + C_FUNCTION, SF_CODE | SF_FLOW
    SH .Lk_lparen, 0, 70, 0, 22, NO, T_FG, SF_CODE | SF_FLOW
    SH .Lk_a, 2, 73, 0, 16, T_INLAY_BG, T_INLAY, SF_SMALL | SF_FLOW | SF_ROUND
    SH .Lk_msg, 3, 72, 0, 18, T_HIGHLIGHT, T_FG, SF_CODE | SF_FLOW
    SH 0, 0, 72, 2, 18, T_CURSOR, NO, SF_FLOW
    SH .Lk_rparen, 0, 70, 0, 22, NO, T_FG, SF_CODE | SF_FLOW
    SH .Lk_indent, 50, 92, 0, 22, NO, T_FG, SF_CODE
    SH .Lk_return, 0, 92, 0, 22, NO, T_SYN + C_KEYWORD, SF_CODE | SF_FLOW
    SH .Lk_name, 0, 94, 0, 18, T_SELECTION, T_FG, SF_CODE | SF_FLOW
    SH .Lk_close, 50, 114, 0, 22, NO, T_FG, SF_CODE
    SH .Lk_cmt, 50, 136, 0, 22, NO, T_SYN + C_COMMENT, SF_CODE
    SH .Lk_todo, 0, 138, 0, 18, T_MATCH, T_SYN + C_COMMENT, SF_CODE | SF_FLOW
    SH .Lk_tidy, 0, 136, 0, 22, NO, T_SYN + C_COMMENT, SF_CODE | SF_FLOW
    SH .Lk_const, 50, 158, 0, 22, NO, T_SYN + C_KEYWORD, SF_CODE
    SH .Lk_max, 0, 158, 0, 22, NO, T_FG, SF_CODE | SF_FLOW
    SH .Lk_ghost, 0, 158, 0, 22, NO, T_GHOST, SF_CODE | SF_FLOW
c9_pin:
    PIN 340, 4, T_BG
    PIN 160, 4, T_CODELENS
    PIN 320, 28, T_FG
    PIN 340, 72, T_LINE_HL
    PIN 340, 72, T_LINENO_ACTIVE
    PIN 340, 72, T_CURSOR
    PIN 340, 72, T_HIGHLIGHT
    PIN 340, 72, T_INLAY
    PIN 340, 72, T_INLAY_BG
    PIN 70, 116, T_LINENO
    PIN 70, 116, T_GUIDE
    PIN 300, 50, T_HIGHLIGHT_WRITE
    PIN 220, 94, T_SELECTION
    PIN 280, 138, T_MATCH
    PIN 320, 160, T_GHOST
# a hover card's rule
c10_sh:
    SH 0, 0, 0, 360, 104, T_POPUP, NO, SF_FRAME
    SH .Lk_sig, 14, 10, 0, 24, NO, T_FG, SF_CODE
    SH 0, 14, 44, 332, 1, T_RULE, NO, 0
    SH .Lk_doc, 14, 56, 0, 24, NO, T_FG, 0
c10_pin:
    PIN 250, 34, T_RULE
.section .rodata
.Lcn0: .asciz "the title bar"
.Lcn1: .asciz "the sidebar"
.Lcn2: .asciz "two panes and the line between"
.Lcn3: .asciz "the tab strip"
.Lcn4: .asciz "the completion popup"
.Lcn5: .asciz "a scrolled editor"
.Lcn6: .asciz "the status bar"
.Lcn7: .asciz "a field and buttons"
.Lcn8: .asciz "the agents panel"
.Lcn9: .asciz "the editor"
.Lcn10: .asciz "a hover card"
.Ls_preview_of: .asciz "Preview \xc2\xb7 "
.Ls_and: .asciz " and "
.Ls_as_drawn: .asciz ", as flint draws it; click a label to choose its key"
.Ls_pin: .asciz "pin"
.Lk_title: .asciz "flint \xe2\x80\x94 main.go"
.Lk_app: .asciz "\xe2\x96\xbe app"
.Lk_main: .asciz "main.go"
.Lk_theme: .asciz "theme.go"
.Lk_cspage: .asciz "cspage.go"
.Lk_make: .asciz "Makefile"
.Lk_readme: .asciz "README.md"
.Lk_explorer: .asciz "EXPLORER"
.Lk_sprintf: .asciz "Sprintf"
.Lk_sprint: .asciz "Sprint"
.Lk_sprintln: .asciz "Sprintln"
.Lk_sscan: .asciz "Sscan"
.Lk_spr: .asciz "Spr"
.Lk_s: .asciz "S"
.Lk_string: .asciz "string"
.Lk_int: .asciz "int"
.Lk_c1: .asciz "func Hello(n int) {"
.Lk_c2: .asciz "    return fmt.Sprint(n)"
.Lk_c3: .asciz "}"
.Lk_branch: .asciz "main"
.Lk_pos: .asciz "Ln 5, Col 22"
.Lk_utf8: .asciz "UTF-8"
.Lk_go: .asciz "Go"
.Lk_search: .asciz "Search files"
.Lk_save: .asciz "Save"
.Lk_cancel: .asciz "Cancel"
.Lk_prompt: .asciz "Fix the loader"
.Lk_changed: .asciz "Changed theme_parse to read hsl():"
.Lk_hsl: .asciz "hsl(120, 100%, 50%)"
.Lk_ask: .asciz "Ask anything\xe2\x80\xa6"
.Lk_refs: .asciz "2 references"
.Lk_n1: .asciz "1"
.Lk_n2: .asciz "2"
.Lk_n3: .asciz "3"
.Lk_n4: .asciz "4"
.Lk_n5: .asciz "5"
.Lk_n6: .asciz "6"
.Lk_n7: .asciz "7"
.Lk_func: .asciz "func"
.Lk_hello: .asciz " Hello"
.Lk_name_sp: .asciz "(name "
.Lk_open: .asciz ") {"
.Lk_indent: .asciz "    "
.Lk_msg: .asciz "msg"
.Lk_assign: .asciz " := "
.Lk_hi: .asciz "\"hi \" + name"
.Lk_fmt: .asciz "fmt."
.Lk_println: .asciz "Println"
.Lk_lparen: .asciz "("
.Lk_a: .asciz "a:"
.Lk_rparen: .asciz ")"
.Lk_return: .asciz "return "
.Lk_name: .asciz "name"
.Lk_close: .asciz "}"
.Lk_cmt: .asciz "// "
.Lk_todo: .asciz "TODO"
.Lk_tidy: .asciz ": tidy up"
.Lk_const: .asciz "const"
.Lk_max: .asciz " Max = 42"
.Lk_ghost: .asciz "  // a suggestion"
.Lk_sig: .asciz "func Hello(name string)"
.Lk_doc: .asciz "Hello says hello to name."
.data
.p2align 3
.globl cspage_ctl
cspage_ctl:
    .quad .Lc_page, c_page, .Lc_select, c_select, .Lc_set, c_set, .Lc_save, c_save
    .quad .Lc_revert, c_revert, .Lc_picker, c_picker, .Lc_format, c_format, .Lc_print, c_print
    .quad 0, 0
