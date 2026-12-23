# diff notes (feature diff-notes, flint-personal): an extension's notes on lines of flint's own diff view,
#   the one its git-diff-open made (gitdata.s), and the comments asked on those lines. The protocol's
#   decorate refuses diff views (they are read-only and their lines are not the file's), so a code review
#   extension (GitHub, GitLab) puts its review threads here instead.
#
#   ID diff-notes REV1 REV2 PATHLEN N LEN + body (gitdata_h_diff_notes): the extension's notes for the diff of
#   PATH from REV1 to REV2 (REV2 "-": the work tree), all replaced. The body is the path, then N records
#   "SIDE LINE STATE KEYLEN TEXTLEN\n" KEY TEXT: SIDE old|new, LINE that side's line (from 1), STATE
#   open|resolved|pending, KEY 1..64 bytes without spaces, TEXT one line (drawn up to 200 bytes). N 0 clears
#   them and leaves the diff registered: it takes comments.
#
#   A diff view of a registered (REV1, REV2, PATH), unified or side by side (diffsplit.s), shows on each noted
#   line a dot at the gutter's left (accent: open, muted: resolved, git's modified colour: pending) and the
#   first note's text after the line's own text. A click on either sends "0 diff-note KEY". Hovering a line
#   without notes shows a + where the dot would be; its click, and Alt+C (Comment for the Agent, agentcomment.s) on the caret's or
#   the selection's lines, send "0 diff-comment REV1 REV2 SIDE L1 L2 PATH" (PATH to the line's end, spaces
#   and all; not sent for a path with a control character): the lines of the side
#   the caret is on (side by side: the side clicked last; unified: old on a deleted line, else new).
#
#   dnotes_set(ext, rev1, rev2 or 0, path, recs, len) -> rax notes stored, -1 syntax, -2 no room
#   dnotes_ext_gone(ext)                            its notes go (gitdata.s scm_ext_gone)
#   dnotes_line(doc, line, y, h)                    a diff line's dot, text and + (diffview_line)
#   dnotes_comment(doc) -> eax 1 when it was a registered diff (the comment went to its extension)
#   dnotes_rows_before(doc, line), dnotes_rows_draw(doc, line, y), dnotes_key, dnotes_field, dnotes_paste,
#   dnotes_blocks_editor()                          the comment box (feature diff-compose), further down
#   dnotes_dump(sb)                                 print-diff-notes (scmctl.s)
.include "flint.inc"

.equ DN_SLOTS, 64               # registered diffs, all extensions together
.equ DN_MAX, 2000               # notes of one diff
.equ DN_KEY_MAX, 64
.equ DN_TEXT_MAX, 200           # drawn
.equ DN_HITS, 64                # the dots and texts drawn last, for print-diff-notes
.equ ID_DN, 0x5f8000            # + (line & 0xfff) | side << 12 | what << 13 (0 the dot or +, 1 the text)
.equ ID_DC, 0x5fc000            # the comment box's text; + 1 .. 3 its buttons
.equ DC_TEXT_MAX, 16000         # bytes of a comment sent (an event's line holds 64 KiB)
.equ DC_ROWS_MIN, 3             # rows of text the box shows
.equ DC_ROWS_MAX, 10

STRUCT
F DNT_ext, 8
F DNT_rev1, 8                   # owned cstrs; rev2 0 for the work tree
F DNT_rev2, 8
F DNT_path, 8
F DNT_notes, 8                  # DNN array
F DNT_n, 8
F DNT_blob, 8                   # the records as sent: keys and texts point into it
F DNT_pad, 8
ENDSTRUCT DNT_SIZE

STRUCT
F DNN_side, 4                   # 0 old, 1 new
F DNN_line, 4
F DNN_state, 4                  # 0 open, 1 resolved, 2 pending
F DNN_klen, 4
F DNN_koff, 4
F DNN_tlen, 4
F DNN_toff, 4
F DNN_pad, 4
ENDSTRUCT DNN_SIZE

STRUCT
F DNH_doc, 8
F DNH_line, 8
F DNH_x, 4                      # the text's box (its click), or the dot's when there is no text
F DNH_y, 4
F DNH_w, 4
F DNH_h, 4
F DNH_px, 4                     # the dot's (and the +'s) box
F DNH_py, 4
F DNH_pw, 4
F DNH_ph, 4
ENDSTRUCT DNH_SIZE

.bss
.p2align 3
dn_tab: .zero DN_SLOTS * DNT_SIZE
dn_hits: .zero DN_HITS * DNH_SIZE
dn_hnext: .quad 0
dn_rec: .zero DNN_SIZE          # the record being read
dn_sb: .zero SB_SIZE            # an event being written
dc_doc: .quad 0                 # the comment box: the document it is in (compared, read only while shown)
dc_dv: .quad 0                  #   its diff (side by side: the one both sides show)
dc_la: .quad 0                  #   the document's lines the comment is on
dc_lb: .quad 0
dc_at: .quad 0                  #   the line its rows sit before
dc_tf: .zero TF_SIZE            #   its text
.globl g_dn_box
g_dn_box: .long 0               #   1 while it is open (fold.s rows_mode: the view goes by rows)
dc_side: .long 0                #   the side asked: -1 unified, 0 old, 1 new
dc_nrows: .long 0               #   the rows it takes
dc_tah: .long 0                 #   its text area's height
dc_mode: .long 0                #   being sent: 1 single, 2 review (send_comment writes diff-comment-text)
dc_seen: .long 0                #   the frame it was drawn in
dc_rect: .zero 16               #   where

.text

# ---------------- the notes ----------------

# FN dnotes_set(ext, rev1 cstr, rev2 cstr or 0, path cstr, recs, len) -> rax the notes stored, -1 when the
#   records do not parse, -2 when no diff can be registered any more
FN dnotes_set
    PROLOGUE 48
    mov [rsp], rdi
    mov [rsp + 8], rsi
    mov [rsp + 16], rdx
    mov [rsp + 24], rcx
    mov r12, r8                 # records
    mov r13, r9                 # their length
    # count them (and check them)
    xor r14d, r14d
    xor r15d, r15d              # offset
1:  cmp r15, r13
    jae 2f
    mov rdi, r12
    mov rsi, r15
    mov rdx, r13
    call parse_rec
    test rax, rax
    js 8f
    mov r15, rax
    inc r14
    cmp r14, DN_MAX
    ja 8f
    jmp 1b
2:  mov [rsp + 32], r14
    # its slot: the same diff's, else a free one
    mov rdi, [rsp]
    mov rsi, [rsp + 8]
    mov rdx, [rsp + 16]
    mov rcx, [rsp + 24]
    call find_slot
    test rax, rax
    jnz 3f
    lea rbx, [rip + dn_tab]
    xor ecx, ecx
21: cmp ecx, DN_SLOTS
    jae 7f
    cmp qword ptr [rbx + DNT_ext], 0
    je 4f
    add rbx, DNT_SIZE
    inc ecx
    jmp 21b
3:  mov rbx, rax
    mov rdi, [rbx + DNT_notes]  # the old notes go; the diff stays
    call mem_free
    mov rdi, [rbx + DNT_blob]
    call mem_free
    mov qword ptr [rbx + DNT_notes], 0
    mov qword ptr [rbx + DNT_blob], 0
    jmp 5f
4:  mov rax, [rsp]
    mov [rbx + DNT_ext], rax
    mov rdi, [rsp + 8]
    call dup_cstr
    mov [rbx + DNT_rev1], rax
    mov rdi, [rsp + 16]
    call dup_cstr
    mov [rbx + DNT_rev2], rax
    mov rdi, [rsp + 24]
    call dup_cstr
    mov [rbx + DNT_path], rax
5:  mov rdi, r12
    mov rsi, r13
    call mem_dup
    mov [rbx + DNT_blob], rax
    mov rax, [rsp + 32]
    mov [rbx + DNT_n], rax
    lea rdi, [rax + 1]
    imul rdi, rdi, DNN_SIZE
    call mem_alloc
    mov [rbx + DNT_notes], rax
    mov r14, rax                # the next note
    xor r15d, r15d
6:  cmp r15, r13
    jae 61f
    mov rdi, r12
    mov rsi, r15
    mov rdx, r13
    call parse_rec
    mov r15, rax
    mov rdi, r14
    lea rsi, [rip + dn_rec]
    mov ecx, DNN_SIZE
    rep movsb
    add r14, DNN_SIZE
    jmp 6b
61: mov dword ptr [rip + g_dirty], 1
    mov rax, [rsp + 32]
    EPILOGUE
7:  mov rax, -2
    EPILOGUE
8:  mov rax, -1
    EPILOGUE

# dup_cstr(cstr or 0) -> an owned copy, or 0
dup_cstr:
    test rdi, rdi
    jz 9f
    push rbx
    mov rbx, rdi
    call strlen
    mov rdi, rbx
    mov rsi, rax
    call mem_dup
    pop rbx
    ret
9:  xor eax, eax
    ret

# same_cstr(a or 0, b or 0) -> eax 1 when both are none or equal
same_cstr:
    test rdi, rdi
    jnz 1f
    xor eax, eax
    test rsi, rsi
    setz al
    ret
1:  xor eax, eax
    test rsi, rsi
    jz 9f
    jmp strcmp_eq
9:  ret

# find_slot(ext or 0, rev1, rev2, path) -> rax the registered diff (any extension's when ext is 0), or 0
find_slot:
    PROLOGUE 32
    mov [rsp], rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    test r14, r14
    jz 8f
    lea rbx, [rip + dn_tab]
    xor r15d, r15d
1:  cmp r15d, DN_SLOTS
    jae 8f
    mov rax, [rbx + DNT_ext]
    test rax, rax
    jz 2f
    mov rcx, [rsp]
    test rcx, rcx
    jz 11f
    cmp rax, rcx
    jne 2f
11: mov rdi, [rbx + DNT_rev1]
    mov rsi, r12
    call same_cstr
    test eax, eax
    jz 2f
    mov rdi, [rbx + DNT_rev2]
    mov rsi, r13
    call same_cstr
    test eax, eax
    jz 2f
    mov rdi, [rbx + DNT_path]
    mov rsi, r14
    call strcmp_eq
    test eax, eax
    jz 2f
    mov rax, rbx
    EPILOGUE
2:  add rbx, DNT_SIZE
    inc r15d
    jmp 1b
8:  xor eax, eax
    EPILOGUE

# parse_rec(recs, off, len) -> rax the offset after the record at off (dn_rec filled), or -1
parse_rec:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea r14, [rip + dn_rec]
    # SIDE
    call dn_word
    js 8f
    cmp rdx, 3
    jne 8f
    movzx ecx, word ptr [rbx + rax]
    movzx r8d, byte ptr [rbx + rax + 2]
    shl r8d, 16
    or ecx, r8d
    xor r8d, r8d
    cmp ecx, 0x646c6f           # "old"
    je 1f
    inc r8d
    cmp ecx, 0x77656e           # "new"
    jne 8f
1:  mov [r14 + DNN_side], r8d
    # LINE
    call dn_word
    js 8f
    call number
    js 8f
    test eax, eax
    jz 8f
    mov [r14 + DNN_line], eax
    # STATE
    call dn_word
    js 8f
    lea rdi, [rbx + rax]
    mov rsi, rdx
    call state_of
    test eax, eax
    js 8f
    mov [r14 + DNN_state], eax
    # KEYLEN TEXTLEN, the line's end
    call dn_word
    js 8f
    call number
    js 8f
    test eax, eax
    jz 8f
    cmp eax, DN_KEY_MAX
    ja 8f
    mov [r14 + DNN_klen], eax
    call dn_word
    js 8f
    call number
    js 8f
    mov [r14 + DNN_tlen], eax
    cmp r12, r13
    jae 8f
    cmp byte ptr [rbx + r12], 10
    jne 8f
    inc r12
    # KEY: no spaces, no line ends
    mov [r14 + DNN_koff], r12d
    mov ecx, [r14 + DNN_klen]
    lea rax, [r12 + rcx]
    cmp rax, r13
    ja 8f
2:  test ecx, ecx
    jz 3f
    movzx eax, byte ptr [rbx + r12]
    cmp eax, ' '
    jbe 8f
    inc r12
    dec ecx
    jmp 2b
3:  # TEXT
    mov [r14 + DNN_toff], r12d
    mov ecx, [r14 + DNN_tlen]
    lea rax, [r12 + rcx]
    cmp rax, r13
    ja 8f
    mov r12, rax
    mov rax, r12
    EPILOGUE
8:  mov rax, -1
    EPILOGUE
# dn_word: r12's next word (ended by a space, which it skips, or by the line's end, which it leaves) -> rax its
#   offset, rdx its length; sign set when there is none
dn_word:
    mov rax, r12
1:  cmp r12, r13
    jae 2f
    movzx ecx, byte ptr [rbx + r12]
    cmp ecx, ' '
    je 3f
    cmp ecx, 10
    je 2f
    inc r12
    jmp 1b
3:  mov rdx, r12
    sub rdx, rax
    inc r12
    jmp 4f
2:  mov rdx, r12
    sub rdx, rax
4:  test rdx, rdx
    jz 8f
    xor ecx, ecx                # sign clear
    test ecx, ecx
    ret
8:  mov ecx, -1
    test ecx, ecx
    ret
# number: the word rax (rdx bytes) of rbx as a decimal below 2^31 -> eax; sign set when it is not one
number:
    cmp rdx, 9
    ja 8f
    lea rsi, [rbx + rax]
    xor eax, eax
1:  test rdx, rdx
    jz 2f
    movzx ecx, byte ptr [rsi]
    sub ecx, '0'
    cmp ecx, 9
    ja 8f
    imul eax, eax, 10
    add eax, ecx
    inc rsi
    dec rdx
    jmp 1b
2:  test eax, eax           # sign clear (below 10^9)
    ret
8:  mov eax, -1
    test eax, eax
    ret

# state_of(ptr, len) -> eax 0 open, 1 resolved, 2 pending, -1 none
state_of:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    xor r13d, r13d
    lea r14, [rip + .Lstates]
1:  cmp byte ptr [r14], 0
    je 8f
    mov rdi, r14
    call strlen
    mov r15, rax
    cmp rax, r12
    jne 2f
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r12
    call memeq
    test eax, eax
    jz 2f
    mov eax, r13d
    EPILOGUE
2:  lea r14, [r14 + r15 + 1]
    inc r13d
    jmp 1b
8:  mov eax, -1
    EPILOGUE

# FN dnotes_ext_gone(ext): the diffs it registered, and their notes, go
FN dnotes_ext_gone
    PROLOGUE
    mov r12, rdi
    lea rbx, [rip + dn_tab]
    xor r13d, r13d
1:  cmp r13d, DN_SLOTS
    jae 9f
    test r12, r12
    jz 2f
    cmp [rbx + DNT_ext], r12
    jne 3f
2:  cmp qword ptr [rbx + DNT_ext], 0
    je 3f
    mov rdi, [rbx + DNT_rev1]
    call mem_free
    mov rdi, [rbx + DNT_rev2]
    call mem_free
    mov rdi, [rbx + DNT_path]
    call mem_free
    mov rdi, [rbx + DNT_notes]
    call mem_free
    mov rdi, [rbx + DNT_blob]
    call mem_free
    mov rdi, rbx
    xor eax, eax
    mov ecx, DNT_SIZE
    rep stosb
    mov dword ptr [rip + g_dirty], 1
3:  add rbx, DNT_SIZE
    inc r13d
    jmp 1b
9:  EPILOGUE

# ---------------- a diff view's notes ----------------

# source(doc) -> rax the registered diff the document shows (a side of one side by side too), or 0; edx -1
#   for a unified diff, 0 its old side, 1 its new side
source:
    PROLOGUE
    mov rbx, rdi
    mov r12, [rbx + DOC_diff]
    test r12, r12
    jz 8f
    mov r13d, -1
    test dword ptr [r12 + DV_flags], DVF_SIDE
    jz 1f
    mov rdi, rbx                # a side: of the diff side by side (diffsplit.s)
    call diffsplit_owner
    test rax, rax
    jz 8f
    mov r12, rax
    mov r13d, edx
1:  test dword ptr [r12 + DV_flags], DVF_OWN | DVF_CHANGES | DVF_MERGE | DVF_HISTORY | DVF_AGENT
    jnz 8f
    cmp dword ptr [r12 + DV_two], 0
    je 8f
    cmp qword ptr [r12 + DV_review], 0
    jne 8f
    xor edi, edi
    mov rsi, [r12 + DV_rev]
    mov rdx, [r12 + DV_rev2]
    mov rcx, [r12 + DV_path]
    call find_slot
    mov edx, r13d
    EPILOGUE
8:  xor eax, eax
    mov edx, -1
    EPILOGUE

# note_at(slot, old, new) -> rax the first note on a line with those numbers (0 none), edx the line's
#   state: 0 when any is open, else 2 when any is pending, else 1
note_at:
    PROLOGUE
    mov rbx, [rdi + DNT_notes]
    mov r12, [rdi + DNT_n]
    xor eax, eax
    mov r13d, 3                 # no state yet
1:  test r12, r12
    jz 5f
    mov ecx, [rbx + DNN_line]
    cmp dword ptr [rbx + DNN_side], 0
    jne 2f
    test esi, esi
    jz 4f
    cmp ecx, esi
    jne 4f
    jmp 3f
2:  test edx, edx
    jz 4f
    cmp ecx, edx
    jne 4f
3:  test rax, rax
    jnz 31f
    mov rax, rbx
31: mov ecx, [rbx + DNN_state]
    test ecx, ecx
    jnz 32f
    xor r13d, r13d              # open wins
    jmp 4f
32: cmp ecx, 2
    jne 33f
    test r13d, r13d
    jz 4f
    mov r13d, 2
    jmp 4f
33: cmp r13d, 3
    jne 4f
    mov r13d, 1
4:  add rbx, DNN_SIZE
    dec r12
    jmp 1b
5:  mov edx, r13d
    EPILOGUE

# FN dnotes_line(doc, line, y, h): on a line of a registered diff: its notes' dot and text, or a + while the
#   pointer is on a line without notes; their clicks
FN dnotes_line
    PROLOGUE 80
    mov rbx, rdi
    mov r12, rsi
    mov [rsp], edx              # y
    mov eax, [rip + g_lh]
    mov [rsp + 4], eax          # one row's height
    call source
    test rax, rax
    jz 9f
    mov r15, rax
    mov [rsp + 8], edx          # the side (-1 unified)
    mov r13, [rbx + DOC_diff]
    cmp r12, [r13 + DV_n]
    jae 9f
    imul rax, r12, DL_SIZE
    add rax, [r13 + DV_lines]
    mov ecx, [rax + DL_kind]
    mov [rsp + 12], ecx
    cmp ecx, DK_DEL
    ja 9f                       # headers, notes, padding: nothing
    mov ecx, [rax + DL_old]
    mov [rsp + 16], ecx
    mov ecx, [rax + DL_new]
    mov [rsp + 20], ecx
    # the dot's (and the +'s) box: a square at the gutter's left, 16 a side (less in a lower row),
    # in the row's middle
    mov eax, [rsp + 4]
    sub eax, [rip + g_mt + 4*MI_4]
    mov ecx, [rip + g_mt + 4*MI_16]
    cmp eax, ecx
    cmovg eax, ecx
    mov [rsp + 32], eax         # its size
    mov ecx, [rip + g_ed_x]
    add ecx, [rip + g_mt + 4*MI_2]
    mov [rsp + 24], ecx         # x
    mov ecx, [rsp + 4]
    sub ecx, eax
    sar ecx, 1
    add ecx, [rsp]
    mov [rsp + 28], ecx         # y
    # the line's ids: side bit 12
    mov eax, r12d
    and eax, 0xfff
    add eax, ID_DN
    cmp dword ptr [rsp + 8], 0
    jle 1f
    or eax, 1 << 12
1:  mov [rsp + 36], eax
    # its notes
    mov rdi, r15
    mov esi, [rsp + 16]
    mov edx, [rsp + 20]
    call note_at
    mov [rsp + 40], rax
    mov [rsp + 48], edx
    # the pointer on the line: its + (comment), over the dot
    mov edi, [rip + g_ed_x]
    mov esi, [rsp]
    mov edx, [rip + g_ed_w]
    mov ecx, [rsp + 4]
    call ui_in
    mov [rsp + 52], eax
    test eax, eax
    jz 3f
    cmp qword ptr [rsp + 40], 0 # a noted line keeps its dot: its click opens the note
    jne 3f
    mov edi, [rsp + 36]
    mov esi, [rsp + 24]
    mov edx, [rsp + 28]
    mov ecx, [rsp + 32]
    mov r8d, ecx
    call ui_hbtn
    mov [rsp + 56], eax
    mov edi, IC_PLUS            # a bare + in the accent: no ground under it
    mov esi, [rsp + 24]
    mov edx, [rsp + 28]
    mov ecx, [rsp + 32]
    mov r8d, ecx
    COLOR r9d, T_ACCENT
    call ui_icon_center
    test dword ptr [rsp + 56], UB_CLICK
    jz 4f
    mov rdi, rbx                # a comment on this line
    mov rsi, r12
    mov rdx, r12
    mov ecx, [rsp + 8]
    call comment_asked
    jmp 4f
3:  # the dot
    cmp qword ptr [rsp + 40], 0
    je 9f
    mov eax, [rsp + 32]
    sar eax, 1
    mov ecx, [rip + g_mt + 4*MI_3]
    mov [rsp + 60], ecx         # its radius
    mov edi, [rsp + 24]
    add edi, eax
    sub edi, ecx
    mov esi, [rsp + 28]
    add esi, eax
    sub esi, ecx
    lea edx, [rcx + rcx]
    mov r8d, ecx
    mov ecx, edx
    COLOR r9d, T_ACCENT
    mov eax, [rsp + 48]
    cmp eax, 1
    jne 31f
    COLOR r9d, T_MUTED
31: cmp eax, 2
    jne 32f
    COLOR r9d, T_GIT_MOD
32: call gfx_round_rect
    mov edi, [rsp + 36]
    mov esi, [rsp + 24]
    mov edx, [rsp + 28]
    mov ecx, [rsp + 32]
    mov r8d, ecx
    call ui_hbtn
    test eax, UB_CLICK
    jz 4f
    mov rdi, r15
    mov rsi, [rsp + 40]
    call send_note
4:  # the first note's text after the line's own
    mov rax, [rsp + 40]
    test rax, rax
    jz 8f
    mov rdi, rbx
    mov rsi, r12
    call doc_line_text
    mov r14, rdx
    mov rdi, rbx
    mov rsi, r12
    call doc_line_start
    lea rsi, [rax + r14]
    mov rdi, rbx
    call doc_col_of
    imul eax, [rip + g_cw]
    add eax, [rip + g_ed_tx]
    sub eax, [rbx + DOC_scrollx]
    add eax, [rip + g_mt + 4*MI_24]
    mov [rsp + 64], eax         # x
    mov rax, [rsp + 40]         # the text: to its first line end, at most DN_TEXT_MAX
    mov ecx, [rax + DNN_toff]
    add rcx, [r15 + DNT_blob]
    mov [rsp + 72], rcx
    mov edx, [rax + DNN_tlen]
    cmp edx, DN_TEXT_MAX
    jbe 41f
    mov edx, DN_TEXT_MAX
41: xor r14d, r14d
42: cmp r14d, edx
    jae 43f
    cmp byte ptr [rcx + r14], 10
    je 43f
    cmp byte ptr [rcx + r14], 13
    je 43f
    inc r14d
    jmp 42b
43: test r14d, r14d
    jz 8f
    lea rdi, [rip + g_face_code]
    mov rsi, [rsp + 72]
    mov rdx, r14
    call text_width
    mov [rsp + 68], eax         # its width
    mov edi, [rip + g_ed_tx]
    mov esi, [rip + g_ed_y]
    mov edx, [rip + g_ed_x]
    add edx, [rip + g_ed_w]
    sub edx, edi
    mov ecx, [rip + g_ed_h]
    call gfx_clip_push
    lea rdi, [rip + g_face_code]
    mov esi, [rsp + 64]
    mov edx, [rsp]
    add edx, [rip + g_base]
    mov rcx, [rsp + 72]
    mov r8, r14
    COLOR r9d, T_MUTED
    call text_draw
    mov edi, [rsp + 36]
    or edi, 1 << 13
    mov esi, [rsp + 64]
    mov edx, [rsp]
    mov ecx, [rsp + 68]
    mov r8d, [rsp + 4]
    call ui_hbtn
    mov [rsp + 56], eax
    call gfx_clip_pop
    test dword ptr [rsp + 56], UB_CLICK
    jz 5f
    mov rdi, r15
    mov rsi, [rsp + 40]
    call send_note
5:  # remembered for print-diff-notes: the same line's entry, else the next one
    lea rcx, [rip + dn_hits]
    xor edx, edx
51: cmp edx, DN_HITS
    jae 52f
    cmp [rcx + DNH_doc], rbx
    jne 53f
    cmp [rcx + DNH_line], r12
    je 54f
53: add rcx, DNH_SIZE
    inc edx
    jmp 51b
52: mov rax, [rip + dn_hnext]
    inc qword ptr [rip + dn_hnext]
    xor edx, edx
    mov ecx, DN_HITS
    div rcx
    imul rax, rdx, DNH_SIZE
    lea rcx, [rip + dn_hits]
    add rcx, rax
54:
    mov [rcx + DNH_doc], rbx
    mov [rcx + DNH_line], r12
    mov eax, [rsp + 64]
    mov [rcx + DNH_x], eax
    mov eax, [rsp]
    mov [rcx + DNH_y], eax
    mov eax, [rsp + 68]
    mov [rcx + DNH_w], eax
    mov eax, [rsp + 4]
    mov [rcx + DNH_h], eax
    mov eax, [rsp + 24]
    mov [rcx + DNH_px], eax
    mov eax, [rsp + 28]
    mov [rcx + DNH_py], eax
    mov eax, [rsp + 32]
    mov [rcx + DNH_pw], eax
    mov [rcx + DNH_ph], eax
    jmp 9f
8:  cmp dword ptr [rsp + 52], 0
9:  EPILOGUE

# send_note(slot, note): "0 diff-note KEY" to the diff's extension
send_note:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rip + dn_sb]
    call sb_clear
    lea rdi, [rip + dn_sb]
    lea rsi, [rip + .Lev_note]
    call sb_push_cstr
    mov esi, [r12 + DNN_koff]
    add rsi, [rbx + DNT_blob]
    mov edx, [r12 + DNN_klen]
    lea rdi, [rip + dn_sb]
    call sb_push
    lea rdi, [rip + dn_sb]
    mov esi, 10
    call sb_push_byte
    mov rdi, [rbx + DNT_ext]
    mov rsi, [rip + dn_sb + SB_ptr]
    mov rdx, [rip + dn_sb + SB_len]
    call xp_send
    EPILOGUE

# send_comment(doc, line a, line b, side -1|0|1): "0 diff-comment ..." for those lines of the document (a
#   diff view or one of its sides); eax 1 when the document is a registered diff
send_comment:
    PROLOGUE 32
    mov rbx, rdi
    mov [rsp], rsi
    mov [rsp + 8], rdx
    mov [rsp + 16], ecx
    call source
    test rax, rax
    jz 8f
    mov r15, rax
    mov r13, [rbx + DOC_diff]
    # the side: a side's own, else the first line's (old for a deleted one)
    mov ecx, [rsp + 16]
    test ecx, ecx
    jns 2f
    mov rax, [rsp]
    cmp rax, [r13 + DV_n]
    jae 7f
    imul rax, rax, DL_SIZE
    add rax, [r13 + DV_lines]
    mov ecx, 1
    cmp dword ptr [rax + DL_kind], DK_DEL
    jne 2f
    xor ecx, ecx
2:  mov [rsp + 16], ecx
    # the side's numbers of the first and last lines that have one
    mov rdi, r13
    mov rsi, [rsp]
    mov rdx, [rsp + 8]
    mov ecx, [rsp + 16]
    call first_no
    test eax, eax
    jz 7f                       # no line of the file there: nothing to say, still the extension's
    mov [rsp + 24], eax
    mov rdi, r13
    mov rsi, [rsp + 8]
    mov rdx, [rsp]
    mov ecx, [rsp + 16]
    call last_no
    mov [rsp + 28], eax
    cmp eax, [rsp + 24]
    jae 3f
    mov eax, [rsp + 24]
    mov [rsp + 28], eax
3:  lea r14, [rip + dn_sb]
    mov rdi, r14
    call sb_clear
    mov rdi, r14
    lea rsi, [rip + .Lev_comment]
    cmp dword ptr [rip + dc_mode], 0
    je 31f
    lea rsi, [rip + .Lev_ctext] # the box's text goes with it
31: call sb_push_cstr
    mov rdi, r14
    mov rsi, [r15 + DNT_rev1]
    call sb_push_cstr
    mov rdi, r14
    mov esi, ' '
    call sb_push_byte
    mov rsi, [r15 + DNT_rev2]
    test rsi, rsi
    jnz 4f
    lea rsi, [rip + .Ldash]
4:  mov rdi, r14
    call sb_push_cstr
    lea rsi, [rip + .Lsp_old]
    cmp dword ptr [rsp + 16], 0
    je 5f
    lea rsi, [rip + .Lsp_new]
5:  mov rdi, r14
    call sb_push_cstr
    mov rdi, r14
    mov esi, [rsp + 24]
    call sb_push_u64
    mov rdi, r14
    mov esi, ' '
    call sb_push_byte
    mov rdi, r14
    mov esi, [rsp + 28]
    call sb_push_u64
    mov rdi, r14
    mov esi, ' '
    call sb_push_byte
    cmp dword ptr [rip + dc_mode], 0
    je 59f
    lea rsi, [rip + .Lm_single] # the box's: how it is added, then its text as Base64
    cmp dword ptr [rip + dc_mode], 1
    je 58f
    lea rsi, [rip + .Lm_review]
58: mov rdi, r14
    call sb_push_cstr
    lea rdi, [rip + dc_tf]
    call tf_text
    cmp rdx, DC_TEXT_MAX
    jbe 57f
    mov rdx, DC_TEXT_MAX
56: mov cl, [rax + rdx]         # not cut inside a character
    and cl, 0xc0
    cmp cl, 0x80
    jne 57f
    dec rdx
    jnz 56b
57: mov rdi, r14
    mov rsi, rax
    call b64_encode
    mov rdi, r14
    mov esi, ' '
    call sb_push_byte
59: mov rsi, [r15 + DNT_path]   # the path, to the line's end: none with a control character goes
    xor ecx, ecx
6:  movzx eax, byte ptr [rsi + rcx]
    test eax, eax
    jz 61f
    cmp eax, ' '
    jb 7f
    cmp eax, 0x7f
    je 7f
    inc rcx
    jmp 6b
61: mov rdi, r14
    call sb_push_cstr
    mov rdi, r14
    mov esi, 10
    call sb_push_byte
    mov rdi, [r15 + DNT_ext]
    mov rsi, [r14 + SB_ptr]
    mov rdx, [r14 + SB_len]
    call xp_send
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# first_no(dv, from, to, side 0|1): the side's number of the first line in from..to that has one -> eax,
#   0 none. last_no(dv, from, down to, side): the last's
first_no:
    mov r8d, 1
    jmp scan_no
last_no:
    mov r8d, -1
scan_no:
    mov r9, rsi
1:  cmp r9, [rdi + DV_n]
    jae 7f
    imul rax, r9, DL_SIZE
    add rax, [rdi + DV_lines]
    mov r10d, [rax + DL_old]
    test ecx, ecx
    jz 2f
    mov r10d, [rax + DL_new]
2:  cmp dword ptr [rax + DL_kind], DK_DEL
    ja 7f
    test r10d, r10d
    jz 7f
    mov eax, r10d
    ret
7:  cmp r9, rdx
    je 8f
    movsxd rax, r8d
    add r9, rax
    jmp 1b
8:  xor eax, eax
    ret

# FN dnotes_comment(doc) -> eax 1 when the document is a registered diff: Alt+C's comment on the caret's or
#   the selection's lines went to its extension (side by side: on the side clicked last)
FN dnotes_comment
    PROLOGUE 16
    mov rbx, rdi
    mov r13d, -1
    call diffsplit_shown
    test eax, eax
    jz 1f
    call diffsplit_focus
    test rax, rax
    jz 1f
    mov rbx, rax
    mov r13d, edx
1:  mov rdi, rbx
    call source
    test rax, rax
    jz 8f
    mov r12, [rbx + DOC_cur]    # the selection's lines, in order
    mov r14, [rbx + DOC_anchor]
    cmp r12, r14
    jbe 2f
    xchg r12, r14
2:  mov rdi, rbx
    mov rsi, r12
    call doc_line_of
    mov r12, rax
    mov rdi, rbx
    mov rsi, r14
    call doc_line_of
    mov r15, rax
    cmp r15, r12                # a selection ending at a line's start does not take that line
    jbe 3f
    mov rdi, rbx
    mov rsi, r15
    call doc_line_start
    cmp rax, r14
    jne 3f
    dec r15
3:  mov rdi, rbx
    mov rsi, r12
    mov rdx, r15
    mov ecx, r13d
    call comment_asked
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# ---------------- the comment box ----------------
# (feature diff-compose) A comment asked on lines of a registered diff, by the + or Alt+C, is written where
# it is asked: a box in rows of its own under the last of those lines (lens.s's rows before the next line:
# dnotes_rows_before counts them, dnotes_rows_draw draws them; side by side both sides get the rows and the
# side asked gets the box): a band across the diff with a text area, then Cancel, Add single comment and
# Add to review at its right. Escape cancels,
# Ctrl+Return (Cmd on macOS) adds to the review. What is sent:
#   "0 diff-comment-text REV1 REV2 SIDE L1 L2 single|review BASE64 PATH" (the text as Base64, at most
#   DC_TEXT_MAX bytes of it; PATH to the line's end as diff-comment's)
# An extension without diff-compose gets "0 diff-comment" as before and asks for the text itself.

# dc_owner(doc) -> rax the diff the document shows: its DV, or side by side the DV whose side it is; 0 none
dc_owner:
    xor eax, eax
    test rdi, rdi
    jz 9f
    mov rax, [rdi + DOC_diff]
    test rax, rax
    jz 9f
    test dword ptr [rax + DV_flags], DVF_SIDE
    jz 9f
    sub rsp, 8
    call diffsplit_owner
    add rsp, 8
9:  ret

# dc_fit(text rows) -> eax the editor rows the box takes with that many rows of text (DC_ROWS_MIN ..
#   DC_ROWS_MAX of them show); dc_tah the text area's height
dc_fit:
    push rbx
    mov ebx, edi
    cmp ebx, DC_ROWS_MIN
    jge 1f
    mov ebx, DC_ROWS_MIN
1:  cmp ebx, DC_ROWS_MAX
    jle 2f
    mov ebx, DC_ROWS_MAX
2:  lea rdi, [rip + dc_tf]
    call ta_line_h_of
    imul eax, ebx
    add eax, [rip + g_mt + 4*MI_12]
    mov esi, [rip + g_mt + 4*MI_6]      # around the text: 6 above it, 6 under it, the buttons' 24, 6 under
    lea esi, [rsi + rsi*2]              #   them
    add esi, [rip + g_mt + 4*MI_24]
    add eax, esi
    mov ecx, [rip + g_lh]
    test ecx, ecx
    jnz 3f
    mov ecx, 1
3:  add eax, ecx
    dec eax
    cdq
    idiv ecx
    mov edx, eax                # the text takes what the rows leave: no room is left over
    imul edx, ecx
    sub edx, esi
    mov [rip + dc_tah], edx
    pop rbx
    ret

# dc_touch(): the rows changed: the diff's documents are laid out again
dc_touch:
    sub rsp, 8
    call diffsplit_touch
    mov rdi, [rip + g_doc]
    test rdi, rdi
    jz 1f
    call pres_touch
1:  mov dword ptr [rip + g_dirty], 1
    add rsp, 8
    ret

# dc_open_box(doc, line a, line b, side): the box under line b, with the keyboard; asked again on the same
#   lines it keeps what was written
dc_open_box:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    call dc_owner
    mov r15, rax
    cmp dword ptr [rip + g_dn_box], 0
    je 1f
    cmp rbx, [rip + dc_doc]
    jne 1f
    cmp r12, [rip + dc_la]
    jne 1f
    cmp r13, [rip + dc_lb]
    je 2f
1:  lea rdi, [rip + dc_tf]
    call tf_clear
2:  mov [rip + dc_doc], rbx
    mov [rip + dc_la], r12
    mov [rip + dc_lb], r13
    mov [rip + dc_side], r14d
    mov [rip + dc_dv], r15
    lea rax, [r13 + 1]          # its rows sit before the next line (the last line: before itself)
    cmp rax, [rbx + DOC_nlines]
    jb 3f
    mov rax, r13
3:  mov [rip + dc_at], rax
    mov dword ptr [rip + g_dn_box], 1
    mov dword ptr [rip + dc_tf + TF_id], ID_DC
    mov edi, DC_ROWS_MIN
    call dc_fit
    mov [rip + dc_nrows], eax
    mov dword ptr [rip + g_focus], FOCUS_DIFFNOTE
    call dc_touch
    EPILOGUE

# dc_close(): the box goes; the keyboard is the editor's again
dc_close:
    cmp dword ptr [rip + g_dn_box], 0
    je 9f
    mov dword ptr [rip + g_dn_box], 0
    cmp dword ptr [rip + g_focus], FOCUS_DIFFNOTE
    jne 1f
    mov dword ptr [rip + g_focus], FOCUS_EDITOR
1:  jmp dc_touch
9:  ret

# dc_submit(mode 1 single | 2 review): the text goes to the diff's extension and the box closes; nothing
#   while it is blank
dc_submit:
    PROLOGUE
    mov ebx, edi
    lea rdi, [rip + dc_tf]
    call tf_text
    xor ecx, ecx
1:  cmp rcx, rdx
    jae 9f
    cmp byte ptr [rax + rcx], ' '
    ja 2f
    inc rcx
    jmp 1b
2:  mov [rip + dc_mode], ebx
    mov rdi, [rip + dc_doc]
    mov rsi, [rip + dc_la]
    mov rdx, [rip + dc_lb]
    mov ecx, [rip + dc_side]
    call send_comment
    mov dword ptr [rip + dc_mode], 0
    call dc_close
9:  EPILOGUE

# comment_asked(doc, line a, line b, side -1|0|1) -> eax 1 when the document is a registered diff: the box
#   opens under the lines when its extension agreed diff-compose, else "0 diff-comment" goes (send_comment)
comment_asked:
    PROLOGUE 32
    mov rbx, rdi
    mov [rsp], rsi
    mov [rsp + 8], rdx
    mov [rsp + 16], ecx
    call source
    test rax, rax
    jz 8f
    mov rax, [rax + DNT_ext]
    FEAT_TEST rax, FEAT_DIFF_COMPOSE
    jz 5f
    mov r13, [rbx + DOC_diff]   # on a line of the file (a header's lines have no number to comment on)
    mov rax, [rsp + 8]
    cmp rax, [r13 + DV_n]
    jae 5f
    imul rax, rax, DL_SIZE
    add rax, [r13 + DV_lines]
    cmp dword ptr [rax + DL_kind], DK_DEL
    ja 5f
    mov rdi, rbx
    mov rsi, [rsp]
    mov rdx, [rsp + 8]
    mov ecx, [rsp + 16]
    call dc_open_box
    mov eax, 1
    EPILOGUE
5:  mov rdi, rbx
    mov rsi, [rsp]
    mov rdx, [rsp + 8]
    mov ecx, [rsp + 16]
    call send_comment
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# FN dnotes_rows_before(doc, line) -> eax the box's rows that sit before this line of the document (0 none)
FN dnotes_rows_before
    xor eax, eax
    cmp dword ptr [rip + g_dn_box], 0
    je 9f
    cmp rsi, [rip + dc_at]
    jne 9f
    push rdi
    call dc_owner
    pop rdi
    cmp rax, [rip + dc_dv]
    mov eax, 0
    jne 9f
    mov eax, [rip + dc_nrows]
9:  ret

# dc_btn_w(label cstr) -> eax a button's width
dc_btn_w:
    push rbx
    mov rbx, rdi
    call strlen
    mov rdx, rax
    mov rsi, rbx
    lea rdi, [rip + g_face_ui]
    call text_width
    add eax, [rip + g_mt + 4*MI_24]
    pop rbx
    ret

# dc_btn(id, x, y, w, label cstr, kind 0 quiet | 1 the main one | 2 text alone) -> eax UB_* bits
dc_btn:
    PROLOGUE 32
    mov [rsp], edi
    mov [rsp + 4], esi
    mov [rsp + 8], edx
    mov [rsp + 12], ecx
    mov r12, r8
    mov r13d, r9d
    mov r8d, [rip + g_mt + 4*MI_24]
    call ui_hbtn
    mov r14d, eax
    COLOR r9d, T_ACCENT
    COLOR r15d, T_ACCENT_FG
    cmp r13d, 1
    je 2f
    COLOR r9d, T_HOVER
    COLOR r15d, T_FG
    cmp r13d, 2
    jne 2f
    COLOR r15d, T_MUTED
    test r14d, UB_HOVER
    jz 3f
2:  mov edi, [rsp + 4]
    mov esi, [rsp + 8]
    mov edx, [rsp + 12]
    mov ecx, [rip + g_mt + 4*MI_24]
    mov r8d, [rip + g_mt + 4*MI_6]
    call gfx_round_rect
3:  lea rdi, [rip + g_face_ui]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    mov r8d, [rip + g_mt + 4*MI_24]
    mov r9, r12
    push r15
    push r15
    call ui_text_center
    add rsp, 16
    mov eax, r14d
    EPILOGUE

# FN dnotes_rows_draw(doc, line, y) -> eax the box's rows before this line, drawn from y: the box in the
#   document asked, bare rows in the other side's
FN dnotes_rows_draw
    PROLOGUE 64
    mov rbx, rdi
    mov r12d, edx
    call dnotes_rows_before
    test eax, eax
    jz 9f
    mov [rsp + 56], eax
    cmp rbx, [rip + dc_doc]
    jne 8f
    # a band across the diff, a hairline above and under it; the text from the code's left
    mov eax, [rip + g_ed_tx]
    mov [rsp], eax              # x
    mov eax, [rip + g_ed_x]
    add eax, [rip + g_ed_w]
    sub eax, [rip + g_mt + 4*MI_16]
    sub eax, [rsp]
    mov ecx, [rip + g_mt + 4*MI_64]
    lea ecx, [rcx + rcx*2]      # at least 192 wide
    cmp eax, ecx
    cmovl eax, ecx
    mov [rsp + 8], eax          # w
    mov [rsp + 4], r12d         # y
    mov eax, [rsp + 56]
    imul eax, [rip + g_lh]
    mov [rsp + 12], eax         # h
    mov eax, [rip + g_ed_x]
    mov [rip + dc_rect], eax
    mov [rip + dc_rect + 4], r12d
    mov eax, [rip + g_ed_w]
    mov [rip + dc_rect + 8], eax
    mov eax, [rsp + 12]
    mov [rip + dc_rect + 12], eax
    mov eax, [rip + g_frame_seq]
    mov [rip + dc_seen], eax
    mov dword ptr [rsp + 24], 0 # what was clicked
    xor eax, eax
    cmp dword ptr [rip + g_focus], FOCUS_DIFFNOTE
    sete al
    mov [rsp + 28], eax         # it has the keyboard
    mov edi, [rip + g_ed_x]
    mov esi, r12d
    mov edx, [rip + g_ed_w]
    mov ecx, [rsp + 12]
    COLOR r8d, T_PANEL
    call gfx_fill
    mov edi, [rip + g_ed_x]
    mov esi, r12d
    mov edx, [rip + g_ed_w]
    mov ecx, 1
    COLOR r8d, T_BORDER
    call gfx_fill
    mov edi, [rip + g_ed_x]
    mov esi, r12d
    add esi, [rsp + 12]
    dec esi
    mov edx, [rip + g_ed_w]
    mov ecx, 1
    COLOR r8d, T_BORDER
    call gfx_fill
    # the text
    lea rax, [rip + .Ldc_hint]
    push rax
    push rax
    lea rdi, [rip + dc_tf]
    mov dword ptr [rdi + TF_id], ID_DC
    mov esi, [rsp + 16]
    mov edx, [rsp + 16 + 4]
    add edx, [rip + g_mt + 4*MI_6]
    mov ecx, [rsp + 16 + 8]
    mov r8d, [rip + dc_tah]
    mov r9d, [rsp + 16 + 28]
    call ui_textarea
    add rsp, 16
    test eax, UB_PRESS
    jz 2f
    mov dword ptr [rip + g_focus], FOCUS_DIFFNOTE
2:  # the buttons, from the right: Add to review, Add single comment, Cancel
    mov eax, [rsp + 4]
    add eax, [rip + g_mt + 4*MI_12]
    add eax, [rip + dc_tah]
    mov [rsp + 16], eax         # their y
    mov eax, [rsp]
    add eax, [rsp + 8]
    mov [rsp + 20], eax         # the next one's right edge
    xor r13d, r13d
3:  cmp r13d, 3
    jae 5f
    lea rax, [rip + dc_labels]
    mov r14, [rax + r13*8]
    mov rdi, r14
    call dc_btn_w
    mov r15d, eax
    sub [rsp + 20], eax
    lea edi, [r13 + ID_DC + 1]
    mov esi, [rsp + 20]
    mov edx, [rsp + 16]
    mov ecx, r15d
    mov r8, r14
    lea rax, [rip + dc_kinds]
    movzx r9d, byte ptr [rax + r13]
    call dc_btn
    test eax, UB_CLICK
    jz 4f
    lea eax, [r13 + 1]
    mov [rsp + 24], eax
4:  mov eax, [rip + g_mt + 4*MI_8]
    sub [rsp + 20], eax
    inc r13d
    jmp 3b
5:  # as tall as its text, up to DC_ROWS_MAX rows
    lea rdi, [rip + dc_tf]
    mov esi, [rsp + 8]
    call ta_layout
    mov edi, eax
    call dc_fit
    cmp eax, [rip + dc_nrows]
    je 6f
    mov [rip + dc_nrows], eax
    call dc_touch
6:  mov eax, [rsp + 24]
    cmp eax, 1                  # Add to review
    jne 61f
    mov edi, 2
    call dc_submit
    jmp 8f
61: cmp eax, 2                  # Add single comment
    jne 62f
    mov edi, 1
    call dc_submit
    jmp 8f
62: cmp eax, 3
    jne 8f
    call dc_close
8:  mov eax, [rsp + 56]
9:  EPILOGUE

# FN dnotes_key(keysym, cp, mods) -> eax 1 taken: the box's keys while it has the keyboard (FOCUS_DIFFNOTE)
FN dnotes_key
    PROLOGUE
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    cmp dword ptr [rip + g_dn_box], 0
    je 8f
    mov rdi, [rip + g_doc]      # only while its diff shows
    cmp rdi, [rip + dc_doc]
    je 1f
    call dc_owner
    test rax, rax
    jz 8f
    cmp rax, [rip + dc_dv]
    jne 8f
1:  cmp r12d, KEY_ESCAPE
    jne 2f
    call dc_close
    jmp 7f
2:  cmp r12d, KEY_RETURN
    je 3f
    cmp r12d, KEY_KP_ENTER
    jne 4f
3:  test r14d, MOD_CTRL
    jz 4f
    mov edi, 2
    call dc_submit
    jmp 7f
4:  lea rdi, [rip + dc_tf]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call ta_key
    test eax, eax
    jz 9f
7:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE
8:  mov dword ptr [rip + g_focus], FOCUS_EDITOR
9:  xor eax, eax
    EPILOGUE

# FN dnotes_field() -> rax the box's text field (typed text goes to it, app.s)
FN dnotes_field
    lea rax, [rip + dc_tf]
    ret

# FN dnotes_paste(ptr, len): into the box
FN dnotes_paste
    mov rdx, rsi
    mov rsi, rdi
    lea rdi, [rip + dc_tf]
    jmp ta_insert

# FN dnotes_blocks_editor() -> eax 1 while the pointer is on the box (the editor leaves its presses alone)
FN dnotes_blocks_editor
    xor eax, eax
    cmp dword ptr [rip + g_dn_box], 0
    je 9f
    mov ecx, [rip + g_frame_seq]
    sub ecx, [rip + dc_seen]
    cmp ecx, 1                  # drawn in this frame or the one before
    ja 9f
    mov edi, [rip + dc_rect]
    mov esi, [rip + dc_rect + 4]
    mov edx, [rip + dc_rect + 8]
    mov ecx, [rip + dc_rect + 12]
    jmp ui_in
9:  ret

# FN dnotes_box_dump(sb): print-diff-notes' line of the box: "box LINE ROWS at X Y W H" and its text's bytes
FN dnotes_box_dump
    cmp dword ptr [rip + g_dn_box], 0
    je 9f
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + .Lp_box]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + dc_at]
    call sb_push_u64
    mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    mov rdi, rbx
    mov esi, [rip + dc_nrows]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lp_at]
    call sb_push_cstr
    xor r12d, r12d
1:  mov rdi, rbx
    mov esi, ' '
    call sb_push_byte
    lea rax, [rip + dc_rect]
    mov esi, [rax + r12*4]
    mov rdi, rbx
    call sb_push_u64
    inc r12d
    cmp r12d, 4
    jb 1b
    mov rdi, rbx
    lea rsi, [rip + .Lp_text]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [rip + dc_tf + TF_sb + SB_len]
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    EPILOGUE
9:  ret

# ---------------- print-diff-notes ----------------

# FN dnotes_dump(sb): the registered diffs and their notes; then the diff shown (or its sides) a line per noted
#   line: "DOC LINE old=O new=N STATE KEY TEXT", with "at X Y W H dot X Y W H" when it was drawn
FN dnotes_dump
    PROLOGUE 32
    mov r15, rdi
    call dnotes_box_dump        # the comment box, when one is open
    lea rbx, [rip + dn_tab]
    xor r12d, r12d
1:  cmp r12d, DN_SLOTS
    jae 3f
    cmp qword ptr [rbx + DNT_ext], 0
    je 2f
    mov rdi, r15
    lea rsi, [rip + .Lp_diff]
    call sb_push_cstr
    mov rdi, r15
    mov rsi, [rbx + DNT_rev1]
    call sb_push_cstr
    mov rdi, r15
    mov esi, ' '
    call sb_push_byte
    mov rsi, [rbx + DNT_rev2]
    test rsi, rsi
    jnz 11f
    lea rsi, [rip + .Ldash]
11: mov rdi, r15
    call sb_push_cstr
    mov rdi, r15
    mov esi, ' '
    call sb_push_byte
    mov rdi, r15
    mov rsi, [rbx + DNT_path]
    call sb_push_cstr
    mov rdi, r15
    mov esi, ' '
    call sb_push_byte
    mov rdi, r15
    mov rsi, [rbx + DNT_n]
    call sb_push_u64
    mov rdi, r15
    mov esi, 10
    call sb_push_byte
2:  add rbx, DNT_SIZE
    inc r12d
    jmp 1b
3:  # the diff shown, or its sides
    mov rbx, [rip + g_doc]
    test rbx, rbx
    jz 9f
    cmp qword ptr [rbx + DOC_diff], 0
    je 9f
    call diffsplit_shown
    test eax, eax
    jz 4f
    xor edi, edi
    call diffsplit_side
    mov rdi, r15
    lea rsi, [rip + .Lp_left]
    mov rdx, rax
    call dump_doc
    mov edi, 1
    call diffsplit_side
    mov rdi, r15
    lea rsi, [rip + .Lp_right]
    mov rdx, rax
    call dump_doc
    jmp 9f
4:  mov rdi, r15
    lea rsi, [rip + .Lp_unified]
    mov rdx, rbx
    call dump_doc
9:  xor eax, eax
    EPILOGUE

# dump_doc(sb, name, doc): its noted lines
dump_doc:
    PROLOGUE 48
    mov r15, rdi
    mov [rsp], rsi
    mov rbx, rdx
    test rbx, rbx
    jz 9f
    mov rdi, rbx
    call source
    test rax, rax
    jz 9f
    mov [rsp + 8], rax
    mov rax, [rbx + DOC_diff]
    mov [rsp + 32], rax
    xor r12d, r12d
1:  mov r13, [rsp + 32]
    cmp r12, [r13 + DV_n]
    jae 9f
    imul rax, r12, DL_SIZE
    add rax, [r13 + DV_lines]
    cmp dword ptr [rax + DL_kind], DK_DEL
    ja 8f
    mov ecx, [rax + DL_old]
    mov [rsp + 16], ecx
    mov ecx, [rax + DL_new]
    mov [rsp + 20], ecx
    mov rdi, [rsp + 8]
    mov esi, [rsp + 16]
    mov edx, [rsp + 20]
    call note_at
    test rax, rax
    jz 8f
    mov r14, rax
    mov [rsp + 24], edx
    mov rdi, r15
    mov rsi, [rsp]
    call sb_push_cstr
    mov rdi, r15
    mov esi, ' '
    call sb_push_byte
    mov rdi, r15
    lea rsi, [r12 + 1]
    call sb_push_u64
    mov rdi, r15
    lea rsi, [rip + .Lp_old]
    call sb_push_cstr
    mov rdi, r15
    mov esi, [rsp + 16]
    call sb_push_u64
    mov rdi, r15
    lea rsi, [rip + .Lp_new]
    call sb_push_cstr
    mov rdi, r15
    mov esi, [rsp + 20]
    call sb_push_u64
    mov rdi, r15
    mov esi, ' '
    call sb_push_byte
    lea rsi, [rip + .Lstates]   # the line's state's name
    mov ecx, [rsp + 24]
2:  test ecx, ecx
    jz 3f
21: cmp byte ptr [rsi], 0
    je 22f
    inc rsi
    jmp 21b
22: inc rsi
    dec ecx
    jmp 2b
3:  mov rdi, r15
    call sb_push_cstr
    mov rdi, r15
    mov esi, ' '
    call sb_push_byte
    mov rax, [rsp + 8]
    mov esi, [r14 + DNN_koff]
    add rsi, [rax + DNT_blob]
    mov edx, [r14 + DNN_klen]
    mov rdi, r15
    call sb_push
    mov rdi, r15
    mov esi, ' '
    call sb_push_byte
    mov rax, [rsp + 8]
    mov esi, [r14 + DNN_toff]
    add rsi, [rax + DNT_blob]
    mov edx, [r14 + DNN_tlen]
    mov rdi, r15
    call sb_push
    # where it was drawn last
    lea r14, [rip + dn_hits]
    xor edx, edx
4:  cmp edx, DN_HITS
    jae 7f
    cmp [r14 + DNH_doc], rbx
    jne 5f
    cmp [r14 + DNH_line], r12
    je 6f
5:  add r14, DNH_SIZE
    inc edx
    jmp 4b
6:  mov rdi, r15
    lea rsi, [rip + .Lp_at]
    call sb_push_cstr
    xor r13d, r13d              # the eight numbers, a space before each
61: mov rdi, r15
    mov esi, ' '
    call sb_push_byte
    mov esi, [r14 + DNH_x + r13*4]
    mov rdi, r15
    call sb_push_u64
    inc r13d
    cmp r13d, 4
    jne 62f
    mov rdi, r15
    lea rsi, [rip + .Lp_dot]
    call sb_push_cstr
62: cmp r13d, 8
    jb 61b
7:  mov rdi, r15
    mov esi, 10
    call sb_push_byte
8:  inc r12
    jmp 1b
9:  xor eax, eax
    EPILOGUE

.section .rodata
.Lstates: .asciz "open"
    .asciz "resolved"
    .asciz "pending"
    .byte 0
.Lev_note: .asciz "0 diff-note "
.Lev_comment: .asciz "0 diff-comment "
.Lev_ctext: .asciz "0 diff-comment-text "
.Lm_single: .asciz "single "
.Lm_review: .asciz "review "
.Ldc_hint: .asciz "Leave a comment"
.Ldc_review: .asciz "Add to review"
.Ldc_single: .asciz "Add single comment"
.Ldc_cancel: .asciz "Cancel"
.Lp_box: .asciz "box "
.Lp_text: .asciz " text "
.p2align 3
dc_labels: .quad .Ldc_review, .Ldc_single, .Ldc_cancel
dc_kinds: .byte 1, 0, 2
.Ldash: .asciz "-"
.Lsp_old: .asciz " old "
.Lsp_new: .asciz " new "
.Lp_diff: .asciz "diff "
.Lp_left: .asciz "left"
.Lp_right: .asciz "right"
.Lp_unified: .asciz "unified"
.Lp_old: .asciz " old="
.Lp_new: .asciz " new="
.Lp_at: .asciz " at"
.Lp_dot: .asciz " dot"
