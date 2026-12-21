# file previews: a Markdown file rendered (markdown.s, through a doc view of rdoc.s), a CSV or TSV file as
#   a table. A text tab of such a file (.md .markdown .mdown .mkd; .csv .tsv .tab .psv) has an eye button
#   floating at the editor's top right (under the find bar while that is open): it opens the preview in
#   that same tab, where [editor] preview_layout says: beside the text, the editor's area halved (the
#   default), or in the text's place, the whole tab. The preview has two buttons at its top right: the
#   first moves it to the other layout (and keeps that as the setting), the eye closes it. It shows the
#   document as it is typed, unsaved text too, and goes when its document does.
#
#   Markdown: as a doc view shows it, its ```mermaid blocks drawn (mermaid.s); a .mmd or .mermaid file is
#   one diagram, previewed as a Markdown file whose text it is.
#   Markdown: as a doc view shows it. Beside the text it follows the editor's top line, and a double click
#   on a block moves the editor there; dragging selects, Copy takes the selection. A table: a bar with its
#   size and a search of all its columns, the column names kept at the top with a filter under each, the
#   records they keep numbered at the left, a foot with its size and delimiter; the wheel and the
#   scrollbars scroll; a double click on a record's number moves the editor to its line. A click selects
#   a cell, a double click (Enter, F2, typing) edits it in a field over it, Enter or Tab writes it into
#   the document, re-quoted, as one step to undo (edit_commit). In the text's place the keys scroll (the arrows, Page Up/Down, Home, End), Escape shows the text
#   again and nothing typed reaches the hidden text. The delimiter is the tab for .tsv and .tab, the bar
#   for .psv, else whichever of , ; tab | the first line has most of outside quotes. Quoted fields may hold
#   delimiters, line breaks and doubled quotes. The first 16 MB of a file are shown (4 MB of Markdown).
#
#   preview_editor_begin() -> eax    center_draw, before a text tab's editor is drawn: the split narrows
#                                    g_editor_rect; 1 when the preview takes the text's place (the editor
#                                    is not drawn); else the eye's place
#   preview_editor_end()             after it: the preview, or the eye
#   preview_blocks_editor() -> eax   1 when the pointer is over the eye (find_blocks_editor's)
#   preview_key(keysym, cp, mods) -> eax   1 when a preview in the text's place took the key
#   preview_doc_gone(doc)            doc_free's
#   preview_clip(kind) -> eax        1 when the preview took Copy or Select All
#   cmd_toggle_preview(), cmd_preview_layout()
#   preview_ctl                      headless: print-preview
#   A table's cells, their numbers and the field a cell is edited in are in the editor's face, so they
#   follow [editor] font and font_size; its bar, search and filters in the interface's.
.include "flint.inc"

.equ PV_MAX, 8
.equ PVK_MD, 1
.equ PVK_TABLE, 2
.equ PVM_SPLIT, 1
.equ PVM_FULL, 2
.equ PV_SLOT, 95                # the doc view slot its Markdown draws as (rdoc.s's ids): the last one
.equ PV_TEXT_MAX, 16777216      # bytes of a table's file shown
.equ PV_MD_MAX, 4194304         # of a Markdown file
.equ PV_MEASURE_ROWS, 2000      # records whose cells size the columns
.equ PV_CELL_MAX, 400           # bytes of a cell measured and drawn
.equ ID_PV, 0x6ca000            # the eye; + 1 the layout, + 2 close, + 3 a table's area, + 4, + 5 its scrollbars,
                                #   + 6 the field a cell is edited in, + 7 the search, + 0x100 + n column n's
                                #   filter,
                                #   + 8 + n a Mermaid diagram's full-screen button

STRUCT
F PV_doc, 8             # DOC*, 0 once it went
F PV_docid, 8
F PV_ver, 8             # the DOC_version shown, -1 none yet
F PV_dc, 8              # Markdown: its doc view
F PV_tsb, SB_SIZE       # a table: the cells' text
F PV_cells, VEC_SIZE    # each cell: u32 offset, u32 length (in PV_tsb), u32 its first byte in the file, u32 the byte
                        #   after it (quotes included; -1 -1: the line saying the rest is not shown)
F PV_rows, VEC_SIZE     # each record: u32 first cell, u32 cells, u32 its line (from 1), u32 unused
F PV_colw, VEC_SIZE     # each column's width, u32
F PV_vis, VEC_SIZE      # the records shown under the column names, u32 each: those the search and the
                        #   filters keep, in order (and the line saying the rest is not shown)
F PV_ftf, VEC_SIZE      # each column's filter field, TF_SIZE each
F PV_fkey, 8            # the filters' revisions together when PV_vis was made, -1 to make again
F PV_stf, TF_SIZE       # the field searching all columns
F PV_used, 4
F PV_kind, 4            # PVK_*
F PV_mode, 4            # PVM_*
F PV_delim, 4           # the delimiter its extension names, 0: found in the first line
F PV_mmkey, 4           # Markdown: the width (by 128 pixels) | the scale % << 16 its diagrams were drawn for
F PV_ncols, 4
F PV_scroll, 4          # a table's scroll, px
F PV_sx, 4
F PV_gen, 4             # g_ui_faces_gen when the columns were sized, -1 not yet
F PV_cut, 4             # the file is longer than what is shown
F PV_totw, 4            # the columns' widths together
F PV_pad, 4
F PV_dl, 4              # a table: the delimiter its cells are read with
F PV_selr, 4            # its selected cell: the record + 1 (1 the column names), 0 none
F PV_selc, 4            #   and its column
F PV_ffld, 4            # its field with the keys: 0 none, 1 the search, 2 + n column n's filter
F PV_filt, 4            # the search or a filter has text
ENDSTRUCT PV_SIZE

.bss
.p2align 3
pvs: .zero PV_SIZE * PV_MAX
ed_doc: .quad 0                 # the document the editor draws this frame, when it can be previewed
ed_pv: .quad 0                  # its preview beside the text
focus_pv: .quad 0               # the pane beside the text was pressed last
numsb: .zero SB_SIZE
ed_rect: .zero 16               # the eye over the editor this frame: x, y, w, h (h 0: none)
pane_rect: .zero 16             # the pane beside the text
btn_rect: .zero 16              # a preview's two buttons, last drawn
row_h: .long 0                  # a table's row height, and the color of the row being drawn
frow_h: .long 0                 # its filters' row's
row_fg: .long 0
row_bold: .long 0
pend: .long 0                   # a preview's button clicked this frame: 2 the layout, 3 close
.p2align 3
etf: .zero TF_SIZE              # the field a table's cell is edited in
esb: .zero SB_SIZE              # the cell's text as the file is to have it
epv: .quad 0                    # the preview whose cell it edits, 0 none
erow: .long 0                   #   that cell's record and column
ecol: .long 0
efr: .zero 16                   # the field, last drawn: x, y, w, h (h 0: not drawn)
lay: .zero 32                   # the table last drawn: its column names' y, its body's x, y, w, h, its
                                #   filters' y, the records' height drawn
fpv: .quad 0                    # the preview whose search or filter has the keys (PV_ffld)
lsb: .zero SB_SIZE              # a line of the table's bar or foot

.globl cfg_preview_layout
.data
.p2align 2
cfg_preview_layout: .long 0     # 0 beside the text, 1 in the text's place

.section .rodata
.p2align 3
# an extension, its kind | its delimiter << 8 (0x902: a table, the tab; 0x7c02: a table, the bar)
ext_table:
    .quad .Lx_md, PVK_MD, .Lx_md2, PVK_MD, .Lx_markdown, PVK_MD, .Lx_mdown, PVK_MD, .Lx_mkd, PVK_MD
    .quad .Lx_csv, PVK_TABLE, .Lx_csv2, PVK_TABLE
    .quad .Lx_tsv, 0x902, .Lx_tsv2, 0x902, .Lx_tab, 0x902
    .quad .Lx_psv, 0x7c02
    .quad .Lx_mmd, 0x101, .Lx_mermaid, 0x101    # Markdown, the delimiter 1: all of it one diagram
    .quad 0, 0
.globl preview_ctl
preview_ctl:
    .quad .Lc_print_preview, c_print_preview
    .quad 0, 0
.Lc_print_preview: .asciz "print-preview"
.Lx_md: .asciz "md"
.Lx_md2: .asciz "MD"
.Lx_markdown: .asciz "markdown"
.Lx_mdown: .asciz "mdown"
.Lx_mkd: .asciz "mkd"
.Lx_csv: .asciz "csv"
.Lx_csv2: .asciz "CSV"
.Lx_tsv: .asciz "tsv"
.Lx_tsv2: .asciz "TSV"
.Lx_tab: .asciz "tab"
.Lx_psv: .asciz "psv"
.Lx_mmd: .asciz "mmd"
.Lx_mermaid: .asciz "mermaid"
.Lempty: .asciz ""
.Lt_open: .asciz "Open Preview"
.Lt_close: .asciz "Close Preview"
.Lt_fullscreen: .asciz "Full Screen"
.Lt_split: .asciz "Show Beside the Text"
.Lt_full: .asciz "Show Only the Preview"
.Lt_cut: .asciz "The rest of the file is not shown"
.Lt_none: .asciz "Nothing to show"
.Lt_preview: .asciz "Preview"
.Lt_rows_x: .asciz " rows \303\227 "
.Lt_columns: .asciz " columns"
.Lt_of: .asciz " of "
.Lt_rows: .asciz " rows"
.Lt_shown: .asciz " shown"
.Lt_dot: .asciz " \302\267 "
.Lt_search: .asciz "Search all columns\342\200\246"
.Lt_filter: .asciz "Filter\342\200\246"
.Lt_hash: .asciz "#"
.Lt_bullet: .asciz "\342\227\217"
.Lt_hint: .asciz "Double-click a cell, or select it and press Enter, to edit it"
.Lt_row: .asciz "Row "
.Lt_comma: .asciz "comma-separated"
.Lt_tabsep: .asciz "tab-separated"
.Lt_semi: .asciz "semicolon-separated"
.Lt_pipe: .asciz "pipe-separated"
.Ld_preview: .asciz "preview doc="
.Ld_kind: .asciz " kind="
.Ld_md: .asciz "markdown"
.Ld_table: .asciz "table"
.Ld_mode: .asciz " mode="
.Ld_split: .asciz "split"
.Ld_full: .asciz "full"
.Ld_rows: .asciz " rows="
.Ld_cols: .asciz " cols="
.Ld_eye: .asciz "eye="
.Ld_pane: .asciz "pane="
.Ld_buttons: .asciz "buttons="
.Ld_layout: .asciz "layout="
.Ld_row: .asciz "row "
.Ld_sep: .asciz " | "
.Ld_line: .asciz " line="
.Ld_grid: .asciz "grid="
.Ld_colw: .asciz "colw="
.Ld_shown: .asciz "shown="
.Ld_sel: .asciz "sel="
.Ld_edit: .asciz " edit="

.text

# ---------------- the previews ----------------

# doc_kind(doc) -> eax its kind | its delimiter << 8 by its name's extension, 0 not one to preview
doc_kind:
    PROLOGUE
    xor ebx, ebx
    mov r12, [rdi + DOC_name]
    test r12, r12
    jz 9f
    mov rdi, r12
    call strlen
    mov rdi, r12
    mov rsi, rax
    call path_ext
    mov r12, rax
    mov r13, rdx
    test r13, r13
    jz 9f
    lea r14, [rip + ext_table]
1:  mov rdx, [r14]
    test rdx, rdx
    jz 9f
    mov rdi, r12
    mov rsi, r13
    call str_eq_cstr
    test eax, eax
    jnz 2f
    add r14, 16
    jmp 1b
2:  mov ebx, [r14 + 8]
9:  mov eax, ebx
    EPILOGUE

# pv_find(doc) -> rax its preview, or 0
pv_find:
    lea rax, [rip + pvs]
    xor ecx, ecx
1:  cmp ecx, PV_MAX
    jae 8f
    cmp dword ptr [rax + PV_used], 0
    je 2f
    cmp [rax + PV_doc], rdi
    je 9f
2:  add rax, PV_SIZE
    inc ecx
    jmp 1b
8:  xor eax, eax
9:  ret

# pv_free(pv): what it holds, the slot empty
pv_free:
    PROLOGUE
    mov rbx, rdi
    cmp rbx, [rip + focus_pv]
    jne 1f
    mov qword ptr [rip + focus_pv], 0
1:  cmp rbx, [rip + epv]
    jne 2f
    mov qword ptr [rip + epv], 0
2:  cmp rbx, [rip + fpv]
    jne 21f
    mov qword ptr [rip + fpv], 0
21: lea rdi, [rbx + PV_stf + TF_sb]
    call sb_free
    xor r12d, r12d
22: cmp r12, [rbx + PV_ftf + VEC_len]
    jae 23f
    imul rdi, r12, TF_SIZE
    add rdi, [rbx + PV_ftf + VEC_ptr]
    add rdi, TF_sb
    call sb_free
    inc r12
    jmp 22b
23: lea rdi, [rbx + PV_ftf]
    call vec_free
    lea rdi, [rbx + PV_vis]
    call vec_free
    mov rdi, [rbx + PV_dc]
    test rdi, rdi
    jz 3f
    call mdview_free
3:  lea rdi, [rbx + PV_tsb]
    call sb_free
    lea rdi, [rbx + PV_cells]
    call vec_free
    lea rdi, [rbx + PV_rows]
    call vec_free
    lea rdi, [rbx + PV_colw]
    call vec_free
    mov rdi, rbx
    xor esi, esi
    mov edx, PV_SIZE
    call memset
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# FN preview_doc_gone(doc): its preview goes with it
FN preview_doc_gone
    PROLOGUE
    call pv_find
    test rax, rax
    jz 9f
    mov rdi, rax
    call pv_free
9:  EPILOGUE

# show_doc(pv): its document's tab shown, the keyboard in its text
show_doc:
    PROLOGUE
    mov rdi, [rdi + PV_docid]
    call app_doc_tab
    test rax, rax
    js 9f
    cmp rax, [rip + g_tab_cur]
    je 1f
    mov rdi, rax
    call app_activate_tab
1:  mov dword ptr [rip + g_focus], FOCUS_EDITOR
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# set_mode(pv, mode): shown beside its document's text, or in its place
set_mode:
    PROLOGUE
    mov rbx, rdi
    mov [rbx + PV_mode], esi
    call show_doc
    mov rdi, [rbx + PV_dc]
    test rdi, rdi
    jz 9f
    xor esi, esi                # beside the text it follows the editor's top line
    cmp dword ptr [rbx + PV_mode], PVM_SPLIT
    jne 1f
    mov rsi, [rbx + PV_docid]
1:  call mdview_set_follow
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# preview_open(doc): its preview shown where the setting says (one open already is shown)
preview_open:
    PROLOGUE
    mov r12, rdi
    call doc_kind
    test eax, eax
    jz 9f
    mov r13d, eax
    mov rdi, r12
    call pv_find
    mov rbx, rax
    test rbx, rbx
    jnz 4f
    lea rbx, [rip + pvs]
    xor ecx, ecx
1:  cmp ecx, PV_MAX
    jae 9f
    cmp dword ptr [rbx + PV_used], 0
    je 2f
    add rbx, PV_SIZE
    inc ecx
    jmp 1b
2:  mov rdi, rbx
    xor esi, esi
    mov edx, PV_SIZE
    call memset
    mov dword ptr [rbx + PV_used], 1
    mov [rbx + PV_doc], r12
    mov rax, [r12 + DOC_id]
    mov [rbx + PV_docid], rax
    mov qword ptr [rbx + PV_ver], -1
    mov dword ptr [rbx + PV_gen], -1
    mov eax, r13d
    and eax, 0xff
    mov [rbx + PV_kind], eax
    mov eax, r13d
    shr eax, 8
    mov [rbx + PV_delim], eax
    cmp dword ptr [rbx + PV_kind], PVK_MD
    jne 4f
    mov edi, PV_SLOT
    xor esi, esi
    call mdview_new
    mov [rbx + PV_dc], rax
4:  mov esi, PVM_SPLIT
    cmp dword ptr [rip + cfg_preview_layout], 0
    je 5f
    mov esi, PVM_FULL
5:  mov rdi, rbx
    call set_mode
9:  EPILOGUE

# preview_close(pv): gone, its document's text shown
preview_close:
    PROLOGUE
    mov rbx, rdi
    cmp qword ptr [rbx + PV_doc], 0
    je 2f
    call show_doc
2:  mov rdi, rbx
    call pv_free
    EPILOGUE

# toggle_layout(pv or 0): the other layout, kept as the setting; the preview takes it
toggle_layout:
    PROLOGUE
    mov rbx, rdi
    mov eax, [rip + cfg_preview_layout]
    xor eax, 1
    mov [rip + cfg_preview_layout], eax
    call config_save
    test rbx, rbx
    jz 9f
    mov esi, PVM_SPLIT
    cmp dword ptr [rip + cfg_preview_layout], 0
    je 1f
    mov esi, PVM_FULL
1:  mov rdi, rbx
    call set_mode
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# cur_pv() -> rax the preview of the text tab shown, rdx its document when it has none, else 0
cur_pv:
    PROLOGUE
    xor ebx, ebx
    xor r12d, r12d
    mov rdi, [rip + g_tab_cur]
    test rdi, rdi
    js 9f
    cmp rdi, [rip + g_tabs + VEC_len]
    jae 9f
    call tab_at
    cmp qword ptr [rax + TAB_kind], TAB_DOC
    jne 9f
    mov r13, [rax + TAB_doc]
    test r13, r13
    jz 9f
    cmp r13, [rip + g_doc]
    jne 9f
    mov rdi, r13
    call pv_find
    mov rbx, rax
    test rbx, rbx
    jnz 9f
    mov r12, r13
9:  mov rax, rbx
    mov rdx, r12
    EPILOGUE

# FN cmd_toggle_preview(): Preview: Toggle: the preview of the file shown opens, or closes
FN cmd_toggle_preview
    PROLOGUE
    call cur_pv
    test rax, rax
    jz 1f
    mov rdi, rax
    call preview_close
    jmp 9f
1:  test rdx, rdx
    jz 9f
    cmp qword ptr [rdx + DOC_diff], 0
    jne 9f
    mov rdi, rdx
    call preview_open
9:  EPILOGUE

# FN cmd_preview_layout(): Preview: Switch Layout: beside the text, or in its place
FN cmd_preview_layout
    PROLOGUE
    call cur_pv
    mov rdi, rax
    call toggle_layout
    EPILOGUE

# ---------------- its content ----------------

# sync(pv): what it shows is its document's text as it is now
sync:
    PROLOGUE 16
    mov rbx, rdi
    mov r12, [rbx + PV_doc]
    mov rax, [r12 + DOC_version]
    cmp rax, [rbx + PV_ver]
    je 9f
    mov [rbx + PV_ver], rax
    mov rdi, r12
    call doc_len
    mov r13, rax
    mov dword ptr [rbx + PV_cut], 0
    mov eax, PV_TEXT_MAX
    cmp dword ptr [rbx + PV_kind], PVK_MD
    jne 1f
    mov eax, PV_MD_MAX
1:  cmp r13, rax
    jbe 2f
    mov r13, rax
    mov dword ptr [rbx + PV_cut], 1
2:  lea rdi, [r13 + 1]
    call mem_alloc
    mov r14, rax
    mov rdi, r12
    xor esi, esi
    mov rdx, r13
    mov rcx, r14
    call doc_copy
    cmp dword ptr [rbx + PV_kind], PVK_MD
    jne 5f
    mov rdi, r14                # its diagrams drawn (mermaid.s); PV_delim 1: a .mmd file, one diagram
    mov rsi, r13
    mov edx, [rbx + PV_delim]
    call mermaid_rewrite
    mov [rsp + 8], rax
    mov r15, rdx
    mov rdi, r14
    call mem_free
    mov r14, [rsp + 8]
    mov r13, r15
    xor eax, eax                # relative links and images: the folder of its path
    mov [rsp], rax
    mov r15, [r12 + DOC_path]
    test r15, r15
    jz 4f
    mov rdi, r15
    call strlen
3:  test rax, rax
    jz 4f
    dec rax
    cmp byte ptr [r15 + rax], '/'
    jne 3b
    mov [rsp], rax
4:  mov rdi, [rbx + PV_dc]
    mov rsi, r14
    mov rdx, r13
    mov rcx, r15
    mov r8, [rsp]
    call mdview_set_text
    jmp 8f
5:  mov rdi, rbx
    mov rsi, r14
    mov rdx, r13
    call table_parse
8:  mov rdi, r14
    call mem_free
    mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# full_buttons(): above each Mermaid picture the preview drew (markdown.s's md_dev; mermaid.s leaves a
#   line there), at its right edge, a button with four corners: a click opens the picture whole in an image tab (mermaid_open; its Back
#   comes back). Locals: [rsp] the picture, +8 its index, +12 the side, +16 x, +20 y, +24 UB bits
full_buttons:
    PROLOGUE 32
    xor r12d, r12d
1:  cmp r12d, [rip + md_dev_n]
    jae 9f
    imul eax, r12d, 32
    lea rbx, [rip + md_dev]
    add rbx, rax
    M eax, MI_28
    mov [rsp + 12], eax
    mov ecx, [rbx + 8]          # not by a picture narrower than it
    cmp ecx, eax
    jl 8f
    mov ecx, [rbx]
    add ecx, [rbx + 8]
    sub ecx, eax
    mov [rsp + 16], ecx
    mov ecx, [rbx + 4]
    sub ecx, eax
    sub ecx, [rip + g_mt + 4*MI_4]
    mov [rsp + 20], ecx
    mov ecx, [rsp + 16]         # a picture reaching under the preview's own buttons (btn_rect, drawn
    add ecx, eax                # over it): left of them, MI_4 apart, and on their row when within half
    add ecx, [rip + g_mt + 4*MI_4]  # a button of it
    cmp ecx, [rip + btn_rect]
    jle 3f
    mov ecx, [rip + btn_rect]
    sub ecx, eax
    sub ecx, [rip + g_mt + 4*MI_4]
    mov [rsp + 16], ecx
    mov ecx, [rsp + 20]
    sub ecx, [rip + btn_rect + 4]
    mov edx, ecx
    sar edx, 31
    xor ecx, edx
    sub ecx, edx
    shr eax, 1
    cmp ecx, eax
    jge 3f
    mov ecx, [rip + btn_rect + 4]
    mov [rsp + 20], ecx
3:  COLOR eax, T_POPUP          # its ground, as the preview's own buttons have
    push rax
    push rax
    mov edi, [rsp + 16 + 16]
    mov esi, [rsp + 16 + 20]
    mov edx, [rsp + 16 + 12]
    mov ecx, edx
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    mov edi, r12d
    add edi, ID_PV + 8
    mov esi, [rsp + 16]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 12]
    mov r8d, ecx
    mov r9d, IC_PV_FULL
    call ui_icon_btn
    mov [rsp + 24], eax
    test eax, UB_HOVER          # in the theme's purple while the pointer is elsewhere
    jnz 2f
    mov edi, IC_PV_FULL
    mov esi, [rsp + 16]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 12]
    mov r8d, ecx
    COLOR r9d, T_ICON + 5
    call ui_icon_center
2:  mov edi, r12d
    add edi, ID_PV + 8
    mov esi, [rsp + 16]
    mov edx, [rsp + 20]
    add edx, [rsp + 12]
    mov ecx, [rsp + 12]
    mov r8d, [rsp + 24]
    lea r9, [rip + .Lt_fullscreen]
    call tip_note_text
    test dword ptr [rsp + 24], UB_CLICK
    jz 8f
    mov rdi, [rbx + 24]         # its picture's path: the image's link
    mov esi, [rbx + 16]
    call md_link
    test rdx, rdx
    jz 8f
    mov rdi, rax
    mov rsi, rdx
    call mermaid_open
8:  inc r12d
    cmp r12d, 16
    jb 1b
9:  EPILOGUE

# FN preview_refresh_all(): every Markdown preview reads its document again (a diagram was drawn)
FN preview_refresh_all
    lea rax, [rip + pvs]
    xor ecx, ecx
1:  cmp ecx, PV_MAX
    jae 9f
    cmp dword ptr [rax + PV_used], 0
    je 2f
    cmp dword ptr [rax + PV_kind], PVK_MD
    jne 2f
    mov qword ptr [rax + PV_ver], -1
2:  add rax, PV_SIZE
    inc ecx
    jmp 1b
9:  mov dword ptr [rip + g_dirty], 1
    ret

# sniff(ptr, len) -> eax the delimiter: whichever of , ; tab | the first line has most of outside quotes
sniff:
    xor r8d, r8d
    xor r9d, r9d
    xor r10d, r10d
    xor r11d, r11d
    xor ecx, ecx
    xor edx, edx
1:  cmp rcx, rsi
    jae 5f
    movzx eax, byte ptr [rdi + rcx]
    inc rcx
    cmp eax, 34
    jne 2f
    xor edx, 1
    jmp 1b
2:  test edx, edx
    jnz 1b
    cmp eax, 10
    je 5f
    cmp eax, 44
    jne 3f
    inc r8d
    jmp 1b
3:  cmp eax, 59
    jne 4f
    inc r9d
    jmp 1b
4:  cmp eax, 9
    jne 41f
    inc r10d
    jmp 1b
41: cmp eax, 124
    jne 1b
    inc r11d
    jmp 1b
5:  mov eax, 44
    mov ecx, r8d
    cmp r9d, ecx
    jbe 6f
    mov eax, 59
    mov ecx, r9d
6:  cmp r10d, ecx
    jbe 7f
    mov eax, 9
    mov ecx, r10d
7:  cmp r11d, ecx
    jbe 8f
    mov eax, 124
8:  ret

# table_parse(pv, ptr, len): the text's records and their cells. Locals: [rsp] the record's first cell,
#   +4 the line, +8 the cell's offset, +12 the record's line, +16 where a run ends, +24 where the cell
#   starts in the text
table_parse:
    PROLOGUE 32
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rdi, [rbx + PV_tsb]
    call sb_clear
    mov qword ptr [rbx + PV_cells + VEC_len], 0
    mov qword ptr [rbx + PV_rows + VEC_len], 0
    mov dword ptr [rbx + PV_ncols], 0
    mov dword ptr [rbx + PV_gen], -1
    mov qword ptr [rbx + PV_fkey], -1
    mov r15d, [rbx + PV_delim]
    test r15d, r15d
    jnz 1f
    mov rdi, r12
    mov rsi, r13
    call sniff
    mov r15d, eax
1:  mov [rbx + PV_dl], r15d
    xor r14d, r14d
    mov dword ptr [rsp + 4], 1
.Ltp_row:
    cmp r14, r13
    jae .Ltp_done
    mov rax, [rbx + PV_cells + VEC_len]
    mov [rsp], eax
    mov eax, [rsp + 4]
    mov [rsp + 12], eax
.Ltp_cell:
    mov rax, [rbx + PV_tsb + SB_len]
    mov [rsp + 8], eax
    mov [rsp + 24], r14d
    cmp r14, r13
    jae .Ltp_cell_end
    cmp byte ptr [r12 + r14], 34
    jne .Ltp_plain
    inc r14
.Ltp_quoted:                    # inside quotes: up to the next quote
    mov rcx, r14
2:  cmp rcx, r13
    jae 4f
    movzx eax, byte ptr [r12 + rcx]
    cmp eax, 34
    je 4f
    cmp eax, 10
    jne 3f
    inc dword ptr [rsp + 4]
3:  inc rcx
    jmp 2b
4:  mov [rsp + 16], rcx
    lea rdi, [rbx + PV_tsb]
    lea rsi, [r12 + r14]
    mov rdx, rcx
    sub rdx, r14
    call sb_push
    mov r14, [rsp + 16]
    cmp r14, r13
    jae .Ltp_cell_end
    inc r14
    cmp r14, r13
    jae .Ltp_cell_end
    cmp byte ptr [r12 + r14], 34
    jne .Ltp_plain              # the closing quote: what follows up to the delimiter as it is
    lea rdi, [rbx + PV_tsb]     # a doubled quote is one
    mov esi, 34
    call sb_push_byte
    inc r14
    jmp .Ltp_quoted
.Ltp_plain:
    mov rcx, r14
5:  cmp rcx, r13
    jae 6f
    movzx eax, byte ptr [r12 + rcx]
    cmp eax, r15d
    je 6f
    cmp eax, 10
    je 6f
    cmp eax, 13
    je 6f
    inc rcx
    jmp 5b
6:  mov [rsp + 16], rcx
    lea rdi, [rbx + PV_tsb]
    lea rsi, [r12 + r14]
    mov rdx, rcx
    sub rdx, r14
    call sb_push
    mov r14, [rsp + 16]
.Ltp_cell_end:
    lea rdi, [rbx + PV_cells]
    mov esi, 16
    call vec_push
    mov ecx, [rsp + 8]
    mov [rax], ecx
    mov rdx, [rbx + PV_tsb + SB_len]
    sub edx, ecx
    mov [rax + 4], edx
    mov ecx, [rsp + 24]
    mov [rax + 8], ecx
    mov [rax + 12], r14d
    cmp r14, r13
    jae .Ltp_row_end
    movzx eax, byte ptr [r12 + r14]
    inc r14
    cmp eax, r15d
    je .Ltp_cell                # (a delimiter at the very end: one more cell, empty)
    cmp eax, 13                 # CR LF is one line end
    jne 7f
    cmp r14, r13
    jae 7f
    cmp byte ptr [r12 + r14], 10
    jne 7f
    inc r14
7:  inc dword ptr [rsp + 4]
.Ltp_row_end:
    lea rdi, [rbx + PV_rows]
    mov esi, 16
    call vec_push
    mov ecx, [rsp]
    mov [rax], ecx
    mov rdx, [rbx + PV_cells + VEC_len]
    sub edx, ecx
    mov [rax + 4], edx
    mov ecx, [rsp + 12]
    mov [rax + 8], ecx
    cmp edx, [rbx + PV_ncols]
    jbe .Ltp_row
    mov [rbx + PV_ncols], edx
    jmp .Ltp_row
.Ltp_done:
    cmp dword ptr [rbx + PV_cut], 0
    je 9f
    mov rax, [rbx + PV_tsb + SB_len]    # a last record says so
    mov [rsp + 8], eax
    lea rdi, [rbx + PV_tsb]
    lea rsi, [rip + .Lt_cut]
    call sb_push_cstr
    lea rdi, [rbx + PV_cells]
    mov esi, 16
    call vec_push
    mov ecx, [rsp + 8]
    mov [rax], ecx
    mov rdx, [rbx + PV_tsb + SB_len]
    sub edx, ecx
    mov [rax + 4], edx
    mov dword ptr [rax + 8], -1
    mov dword ptr [rax + 12], -1
    lea rdi, [rbx + PV_rows]
    mov esi, 16
    call vec_push
    mov rdx, [rbx + PV_cells + VEC_len]
    dec edx
    mov [rax], edx
    mov dword ptr [rax + 4], 1
    mov ecx, [rsp + 4]
    mov [rax + 8], ecx
9:  EPILOGUE

# cell_text(pv, row, col) -> rax ptr, rdx len (0 when the record has no such cell), at most PV_CELL_MAX
#   bytes of it, whole characters
cell_text:
    PROLOGUE
    mov rbx, rdi
    xor r12d, r12d
    xor r13d, r13d
    mov eax, esi
    shl rax, 4
    add rax, [rbx + PV_rows + VEC_ptr]
    cmp edx, [rax + 4]
    jae 9f
    add edx, [rax]
    shl rdx, 4
    mov rcx, [rbx + PV_cells + VEC_ptr]
    add rcx, rdx
    mov r12d, [rcx]
    add r12, [rbx + PV_tsb + SB_ptr]
    mov r13d, [rcx + 4]
    cmp r13d, PV_CELL_MAX
    jbe 9f
    mov edi, r13d
    mov rsi, r12
    mov edx, PV_CELL_MAX
    call utf8_cut
    mov r13, rax
9:  mov rax, r12
    mov rdx, r13
    EPILOGUE

# faces_key() -> eax what a table's columns were sized for: the interface's faces (its filters) and the
#   editor's (its cells: their size and metrics)
faces_key:
    mov eax, [rip + g_face_code + FACE_px]
    shl eax, 8
    xor eax, [rip + g_face_code + FACE_lineh]
    shl eax, 8
    xor eax, [rip + g_face_code + FACE_cellw]
    shl eax, 8
    xor eax, [rip + g_ui_faces_gen]
    and eax, 0x7fffffff         # never -1, not sized yet
    ret

# measure(pv): each column as wide as the widest cell of its first records, within bounds
measure:
    PROLOGUE 16
    mov rbx, rdi
    call faces_key
    mov [rbx + PV_gen], eax
    mov qword ptr [rbx + PV_colw + VEC_len], 0
    xor r12d, r12d
1:  cmp r12d, [rbx + PV_ncols]
    jae 2f
    lea rdi, [rbx + PV_colw]
    mov esi, 4
    call vec_push
    M ecx, MI_48
    mov [rax], ecx
    inc r12d
    jmp 1b
2:  xor r12d, r12d
3:  cmp r12, [rbx + PV_rows + VEC_len]
    jae 6f
    cmp r12d, PV_MEASURE_ROWS
    jae 6f
    xor r15d, r15d
4:  cmp r15d, [rbx + PV_ncols]
    jae 5f
    mov rdi, rbx
    mov esi, r12d
    mov edx, r15d
    call cell_text
    test rdx, rdx
    jz 41f
    lea rdi, [rip + g_face_code]
    mov rsi, rax
    call text_width
    add eax, [rip + g_mt + 4*MI_28]  # room either side of its text
    mov rcx, [rbx + PV_colw + VEC_ptr]
    cmp eax, [rcx + r15*4]
    jle 41f
    mov [rcx + r15*4], eax
41: inc r15d
    jmp 4b
5:  inc r12
    jmp 3b
6:  lea rdi, [rip + g_face_ui]  # no narrower than its filter's placeholder
    lea rsi, [rip + .Lt_filter]
    mov edx, 9
    call text_width
    add eax, [rip + g_mt + 4*MI_40]
    mov r12d, eax
    M r13d, MI_64               # no wider than this
    imul r13d, r13d, 6
    xor r14d, r14d
    xor r15d, r15d
7:  cmp r15d, [rbx + PV_ncols]
    jae 8f
    mov rcx, [rbx + PV_colw + VEC_ptr]
    mov eax, [rcx + r15*4]
    cmp eax, r12d
    jge 70f
    mov eax, r12d
70: cmp eax, r13d
    jle 71f
    mov eax, r13d
71: mov [rcx + r15*4], eax
    add r14d, eax
    inc r15d
    jmp 7b
8:  mov [rbx + PV_totw], r14d
    EPILOGUE

# draw_row(pv, row, x, y, clip x, clip w): the record's cells from x on, each cut at its column's
#   width; row_h high, in row_fg, bold when row_bold says so
draw_row:
    PROLOGUE 48
    mov rbx, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    mov [rsp + 12], r8d
    add r9d, r8d
    mov [rsp + 16], r9d         # the clip's right end
    mov edi, r8d
    mov esi, ecx
    mov edx, r9d
    sub edx, r8d
    mov ecx, [rip + row_h]
    call gfx_clip_push
    xor r15d, r15d
1:  cmp r15d, [rbx + PV_ncols]
    jae 9f
    mov rcx, [rbx + PV_colw + VEC_ptr]
    mov r14d, [rcx + r15*4]     # its width
    mov eax, [rsp + 4]
    cmp eax, [rsp + 16]         # right of the view: so are the rest
    jge 9f
    add eax, r14d
    cmp eax, [rsp + 12]
    jle 4f
    mov rdi, rbx
    mov esi, [rsp]
    mov edx, r15d
    call cell_text
    test rdx, rdx
    jz 3f
    mov r12, rax
    mov r13, rdx
    mov edi, [rsp + 4]
    mov esi, [rsp + 8]
    mov edx, r14d
    sub edx, [rip + g_mt + 4*MI_12]
    mov ecx, [rip + row_h]
    call gfx_clip_push
    mov eax, [rip + row_fg]
    lea rdi, [rip + g_face_code]
    mov esi, [rsp + 4]
    add esi, [rip + g_mt + 4*MI_12]
    mov edx, [rsp + 8]
    mov ecx, [rip + row_h]
    mov r8, r12
    mov r9, r13
    push rax
    push rax
    call ui_text_v
    add rsp, 16
    cmp dword ptr [rip + row_bold], 0
    je 2f
    mov eax, [rip + row_fg]     # bold, as Markdown's: again a pixel to the right
    lea rdi, [rip + g_face_code]
    mov esi, [rsp + 4]
    add esi, [rip + g_mt + 4*MI_12]
    inc esi
    mov edx, [rsp + 8]
    mov ecx, [rip + row_h]
    mov r8, r12
    mov r9, r13
    push rax
    push rax
    call ui_text_v
    add rsp, 16
2:  call gfx_clip_pop
3:
4:  add [rsp + 4], r14d
    inc r15d
    jmp 1b
9:  call gfx_clip_pop
    EPILOGUE

# table_draw(pv, x, y, w, h): the table: a bar with its size and a search of all its columns, the column
#   names with a filter under each, the records the search and filters keep, numbered, with lines
#   between the columns and under each record, and a foot with its size and delimiter. Locals: [rsp] x,
#   +4 y, +8 w, +12 h, +16 the gutter's width, +20 the body's x, +24 its y, +28 its width, +32 its
#   height, +36 the records' height together, +40 the area's UB bits, +44 the record being drawn (where it
#   is shown), +48 its y, +52 the records, +56 the record pressed, +60 its column, +64 the bar's height,
#   +68 the column names' y, +72 the filters' y, +76 the foot's y, +80 a record
table_draw:
    PROLOGUE 96
    mov rbx, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    mov [rsp + 12], r8d
    mov rax, [rbx + PV_rows + VEC_len]
    mov [rsp + 52], eax
    test eax, eax
    jnz 1f
    lea rdi, [rip + g_face_ui]  # an empty file
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 12]
    lea r9, [rip + .Lt_none]
    COLOR eax, T_MUTED
    push rax
    push rax
    call ui_text_center
    add rsp, 16
    EPILOGUE
1:  call faces_key
    cmp eax, [rbx + PV_gen]
    je 2f
    mov rdi, rbx
    call measure
2:  mov eax, [rip + g_face_code + FACE_lineh]    # a row: its text with room above and below
    add eax, [rip + g_mt + 4*MI_14]
    mov [rip + row_h], eax
    mov eax, [rip + g_face_ui + FACE_lineh]     # the filters' row: theirs, in the interface's face,
    add eax, [rip + g_mt + 4*MI_14]             # with the same room, and room around their fields
    add eax, [rip + g_mt + 4*MI_16]
    mov [rip + frow_h], eax
    mov rdi, rbx
    call apply_filter
    lea rdi, [rip + numsb]      # the gutter: as wide as the last record's number
    call sb_clear
    lea rdi, [rip + numsb]
    mov esi, [rsp + 52]
    call sb_push_u64
    lea rdi, [rip + g_face_code]
    mov rsi, [rip + numsb + SB_ptr]
    mov rdx, [rip + numsb + SB_len]
    call text_width
    add eax, [rip + g_mt + 4*MI_16]
    mov [rsp + 16], eax
    add eax, [rsp]
    mov [rsp + 20], eax
    M eax, MI_28                # the bar, the column names, the filters, the records, the foot
    add eax, [rip + g_mt + 4*MI_16]
    mov [rsp + 64], eax
    add eax, [rsp + 4]
    mov [rsp + 68], eax
    add eax, [rip + row_h]
    mov [rsp + 72], eax
    add eax, [rip + frow_h]
    mov [rsp + 24], eax
    mov eax, [rsp + 4]
    add eax, [rsp + 12]
    sub eax, [rip + row_h]
    mov [rsp + 76], eax
    mov eax, [rsp + 8]
    sub eax, [rsp + 16]
    sub eax, [rip + g_mt + 4*MI_12]
    cmp eax, 1
    jge 3f
    mov eax, 1
3:  mov [rsp + 28], eax
    mov eax, [rsp + 76]
    sub eax, [rip + g_mt + 4*MI_12]
    sub eax, [rsp + 24]
    cmp eax, 1
    jge 4f
    mov eax, 1
4:  mov [rsp + 32], eax
    mov eax, [rbx + PV_vis + VEC_len]
    mov ecx, [rip + row_h]
    imul eax, ecx
    mov [rsp + 36], eax
    mov eax, [rsp + 68]         # where it is, for the cells' editing
    mov [rip + lay], eax
    mov eax, [rsp + 20]
    mov [rip + lay + 4], eax
    mov eax, [rsp + 24]
    mov [rip + lay + 8], eax
    mov eax, [rsp + 28]
    mov [rip + lay + 12], eax
    mov eax, [rsp + 32]
    mov [rip + lay + 16], eax
    mov eax, [rsp + 72]
    mov [rip + lay + 20], eax
    mov eax, [rsp + 36]
    cmp eax, [rsp + 32]
    jle 41f
    mov eax, [rsp + 32]
41: mov [rip + lay + 24], eax
    # the area: the wheel; a press selects a cell, a double click edits it; a double click on a
    # record's number moves the editor to its line
    mov edi, ID_PV + 3
    mov esi, [rsp]
    mov edx, [rsp + 68]
    mov ecx, [rsp + 8]
    sub ecx, [rip + g_mt + 4*MI_12]
    mov r8d, [rsp + 76]
    sub r8d, [rip + g_mt + 4*MI_12]
    sub r8d, [rsp + 68]
    call ui_btn
    mov [rsp + 40], eax
    test eax, UB_HOVER
    jz 5f
    mov eax, [rip + g_scroll_y]
    add [rbx + PV_scroll], eax
    mov eax, [rip + g_scroll_x]
    add [rbx + PV_sx], eax
5:  mov eax, [rsp + 36]         # the scroll within the content
    sub eax, [rsp + 32]
    jns 51f
    xor eax, eax
51: cmp [rbx + PV_scroll], eax
    jle 52f
    mov [rbx + PV_scroll], eax
52: cmp dword ptr [rbx + PV_scroll], 0
    jge 53f
    mov dword ptr [rbx + PV_scroll], 0
53: mov eax, [rbx + PV_totw]
    sub eax, [rsp + 28]
    jns 54f
    xor eax, eax
54: cmp [rbx + PV_sx], eax
    jle 55f
    mov [rbx + PV_sx], eax
55: cmp dword ptr [rbx + PV_sx], 0
    jge 56f
    mov dword ptr [rbx + PV_sx], 0
56: test dword ptr [rsp + 40], UB_PRESS
    jz 6f
    mov eax, [rip + g_my]       # the filters' row is theirs
    cmp eax, [rsp + 72]
    jl 560f
    cmp eax, [rsp + 24]
    jl 6f
560: cmp rbx, [rip + epv]       # a press in the field a cell is edited in is the field's
    jne 561f
    cmp dword ptr [rip + efr + 12], 0
    je 561f
    mov edi, [rip + efr]
    mov esi, [rip + efr + 4]
    mov edx, [rip + efr + 8]
    mov ecx, [rip + efr + 12]
    call ui_in
    test eax, eax
    jnz 6f
561: mov dword ptr [rbx + PV_ffld], 0  # the search and the filters give the keys back
    mov rdi, rbx
    call hit
    mov [rsp + 56], eax
    mov [rsp + 60], edx
    mov rdi, rbx                # a cell edited is written
    call edit_commit
    mov eax, [rsp + 56]
    test eax, eax
    js 562f
    cmp dword ptr [rsp + 60], 0
    jl 563f
    inc eax
    mov [rbx + PV_selr], eax
    mov eax, [rsp + 60]
    mov [rbx + PV_selc], eax
    mov dword ptr [rip + g_dirty], 1
    test dword ptr [rsp + 40], UB_DOUBLE
    jz 6f
    mov rdi, rbx
    mov esi, [rsp + 56]
    mov edx, [rsp + 60]
    xor ecx, ecx
    call edit_begin
    jmp 6f
562: mov dword ptr [rbx + PV_selr], 0
    jmp 6f
563: mov dword ptr [rbx + PV_selr], 0   # its number: a double click, the editor goes to its line
    test dword ptr [rsp + 40], UB_DOUBLE
    jz 6f
    mov eax, [rsp + 56]
    test eax, eax
    jz 6f
    mov rcx, [rbx + PV_doc]
    cmp rcx, [rip + g_doc]
    jne 6f
    shl rax, 4
    add rax, [rbx + PV_rows + VEC_ptr]
    mov edi, [rax + 8]
    mov esi, 1
    call app_goto_line
6:  mov rdi, rbx                # the bar
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 64]
    call draw_bar
    mov edi, [rsp]              # the column names' and the filters' ground
    mov esi, [rsp + 68]
    mov edx, [rsp + 8]
    mov ecx, [rip + row_h]
    add ecx, [rip + frow_h]
    COLOR r8d, T_CODE_BG        # (a Markdown table's)
    call gfx_fill
    lea rdi, [rip + g_face_code]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_8]
    mov edx, [rsp + 68]
    mov ecx, [rip + row_h]
    lea r8, [rip + .Lt_hash]
    COLOR r9d, T_LINENO
    call ui_text_c
    # the records shown
    mov edi, [rsp]
    mov esi, [rsp + 24]
    mov edx, [rsp + 8]
    sub edx, [rip + g_mt + 4*MI_12]
    mov ecx, [rsp + 32]
    call gfx_clip_push
    mov eax, [rbx + PV_scroll]
    xor edx, edx
    div dword ptr [rip + row_h]
    mov [rsp + 44], eax
    mov eax, [rsp + 24]
    sub eax, edx
    mov [rsp + 48], eax
7:  mov eax, [rsp + 44]
    cmp rax, [rbx + PV_vis + VEC_len]
    jae 8f
    mov eax, [rsp + 24]
    add eax, [rsp + 32]
    cmp [rsp + 48], eax
    jge 8f
    mov rcx, [rbx + PV_vis + VEC_ptr]
    mov edx, [rsp + 44]
    mov eax, [rcx + rdx*4]
    mov [rsp + 80], eax
    test dword ptr [rsp + 40], UB_HOVER  # the one under the pointer
    jz 71f
    mov eax, [rip + g_my]
    cmp eax, [rsp + 48]
    jl 71f
    sub eax, [rip + row_h]
    cmp eax, [rsp + 48]
    jge 71f
    mov edi, [rsp]
    mov esi, [rsp + 48]
    mov edx, [rsp + 8]
    mov ecx, [rip + row_h]
    COLOR r8d, T_LINE_HL
    call gfx_fill
71: mov edi, [rsp]              # a thin line under each record
    mov esi, [rsp + 48]
    add esi, [rip + row_h]
    dec esi
    mov edx, [rsp + 8]
    mov ecx, 1
    COLOR r8d, T_BORDER
    call gfx_fill
    lea rdi, [rip + numsb]      # its number
    call sb_clear
    lea rdi, [rip + numsb]
    mov esi, [rsp + 80]
    call sb_push_u64
    COLOR eax, T_LINENO
    lea rdi, [rip + g_face_code]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_8]
    mov edx, [rsp + 48]
    mov ecx, [rip + row_h]
    mov r8, [rip + numsb + SB_ptr]
    mov r9, [rip + numsb + SB_len]
    push rax
    push rax
    call ui_text_v
    add rsp, 16
    COLOR eax, T_FG
    mov [rip + row_fg], eax
    mov dword ptr [rip + row_bold], 0
    mov rdi, rbx
    mov esi, [rsp + 80]
    mov edx, [rsp + 20]
    sub edx, [rbx + PV_sx]
    mov ecx, [rsp + 48]
    mov r8d, [rsp + 20]
    mov r9d, [rsp + 28]
    call draw_row
    mov eax, [rip + row_h]
    add [rsp + 48], eax
    inc dword ptr [rsp + 44]
    jmp 7b
8:  call gfx_clip_pop
    mov edi, [rsp + 20]         # the lines between the columns, the gutter's
    dec edi
    mov esi, [rsp + 68]
    mov edx, 1
    mov ecx, [rsp + 24]
    add ecx, [rip + lay + 24]
    sub ecx, esi
    COLOR r8d, T_BORDER
    call gfx_fill
    mov rdi, rbx
    call draw_col_lines
    mov edi, [rsp + 20]         # the cell selected, or edited
    mov esi, [rsp + 24]
    mov edx, [rsp + 28]
    mov ecx, [rsp + 32]
    call gfx_clip_push
    mov rdi, rbx
    xor esi, esi
    call draw_sel
    call gfx_clip_pop
    # the column names, the filters under them
    COLOR eax, T_FG
    mov [rip + row_fg], eax
    mov dword ptr [rip + row_bold], 1
    mov rdi, rbx
    xor esi, esi
    mov edx, [rsp + 20]
    sub edx, [rbx + PV_sx]
    mov ecx, [rsp + 68]
    mov r8d, [rsp + 20]
    mov r9d, [rsp + 28]
    call draw_row
    mov rdi, rbx
    call draw_filters
    mov edi, [rsp]              # a line under them
    mov esi, [rsp + 24]
    dec esi
    mov edx, [rsp + 8]
    mov ecx, 1
    COLOR r8d, T_BORDER
    call gfx_fill
    mov edi, [rsp + 20]         # one of them selected, or edited
    mov esi, [rsp + 68]
    mov edx, [rsp + 28]
    mov ecx, [rip + row_h]
    call gfx_clip_push
    mov rdi, rbx
    mov esi, 1
    call draw_sel
    call gfx_clip_pop
    # the scrollbars
    mov eax, [rsp + 32]
    push rax
    mov eax, [rsp + 8 + 36]
    push rax
    mov edi, ID_PV + 4
    mov esi, [rsp + 16]
    add esi, [rsp + 16 + 8]
    sub esi, [rip + g_mt + 4*MI_12]
    mov edx, [rsp + 16 + 24]
    M ecx, MI_12
    mov r8d, [rsp + 16 + 32]
    lea r9, [rbx + PV_scroll]
    call ui_scrollbar
    add rsp, 16
    mov eax, [rsp + 28]
    push rax
    mov eax, [rbx + PV_totw]
    push rax
    mov edi, ID_PV + 5
    mov esi, [rsp + 16 + 20]
    mov edx, [rsp + 16 + 76]
    sub edx, [rip + g_mt + 4*MI_12]
    mov ecx, [rsp + 16 + 28]
    M r8d, MI_12
    lea r9, [rbx + PV_sx]
    call ui_hscrollbar
    add rsp, 16
    mov rdi, rbx                # the foot
    mov esi, [rsp]
    mov edx, [rsp + 76]
    mov ecx, [rsp + 8]
    mov r8d, [rip + row_h]
    call draw_foot
    EPILOGUE

# draw_col_lines(pv): a line at the right of each column, from the column names to the last record's foot
draw_col_lines:
    PROLOGUE
    mov rbx, rdi
    mov edi, [rip + lay + 4]
    mov esi, [rip + lay]
    mov edx, [rip + lay + 12]
    mov ecx, [rip + lay + 8]
    add ecx, [rip + lay + 16]
    sub ecx, esi
    call gfx_clip_push
    mov r13d, [rip + lay + 4]
    sub r13d, [rbx + PV_sx]
    xor r12d, r12d
1:  cmp r12d, [rbx + PV_ncols]
    jae 9f
    cmp r12, [rbx + PV_colw + VEC_len]
    jae 9f
    mov rax, [rbx + PV_colw + VEC_ptr]
    add r13d, [rax + r12*4]
    mov eax, [rip + lay + 4]
    add eax, [rip + lay + 12]
    cmp r13d, eax
    jg 9f
    lea edi, [r13 - 1]
    mov esi, [rip + lay]
    mov edx, 1
    mov ecx, [rip + lay + 8]
    add ecx, [rip + lay + 24]
    sub ecx, esi
    COLOR r8d, T_BORDER
    call gfx_fill
    inc r12d
    jmp 1b
9:  call gfx_clip_pop
    EPILOGUE

# draw_filters(pv): under each column name in view, its filter field; a press there gives it the keys
draw_filters:
    PROLOGUE 16
    mov rbx, rdi
    mov edi, [rip + lay + 4]
    mov esi, [rip + lay + 20]
    mov edx, [rip + lay + 12]
    mov ecx, [rip + frow_h]
    call gfx_clip_push
    mov r13d, [rip + lay + 4]
    sub r13d, [rbx + PV_sx]
    xor r12d, r12d
1:  cmp r12d, [rbx + PV_ncols]
    jae 9f
    cmp r12, [rbx + PV_colw + VEC_len]
    jae 9f
    cmp r12, [rbx + PV_ftf + VEC_len]
    jae 9f
    mov rax, [rbx + PV_colw + VEC_ptr]
    mov r14d, [rax + r12*4]
    mov eax, [rip + lay + 4]
    add eax, [rip + lay + 12]
    cmp r13d, eax
    jge 9f
    mov eax, r13d
    add eax, r14d
    cmp eax, [rip + lay + 4]
    jle 8f
    mov rdi, rbx
    mov rsi, r12
    call ftf_at
    mov r15, rax
    xor r9d, r9d
    cmp rbx, [rip + fpv]
    jne 2f
    mov eax, [rbx + PV_ffld]
    sub eax, 2
    cmp eax, r12d
    jne 2f
    mov r9d, 1
2:  lea rax, [rip + .Lt_filter]
    push rax
    push rax
    mov rdi, r15                # padded: 8 from the column's lines, 6 above and below
    mov esi, r13d
    add esi, [rip + g_mt + 4*MI_8]
    mov edx, [rip + lay + 20]
    add edx, [rip + g_mt + 4*MI_6]
    mov ecx, r14d
    sub ecx, [rip + g_mt + 4*MI_16]
    cmp ecx, 8
    jge 3f
    mov ecx, 8
3:  mov r8d, [rip + frow_h]
    sub r8d, [rip + g_mt + 4*MI_12]
    call ui_textfield
    add rsp, 16
    test eax, UB_PRESS
    jz 8f
    mov rdi, rbx
    lea esi, [r12 + 2]
    call focus_fld
8:  add r13d, r14d
    inc r12d
    jmp 1b
9:  call gfx_clip_pop
    EPILOGUE

# push_size(sb, pv): "N rows × M columns"
push_size:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    mov rdi, r12
    call last_row
    test rax, rax
    jz 1f
    dec rax
1:  mov rdi, rbx
    mov rsi, rax
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lt_rows_x]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [r12 + PV_ncols]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Lt_columns]
    call sb_push_cstr
    EPILOGUE

# draw_bar(pv, x, y, w, h): "Preview", its size in a chip, the field searching all its columns and how
#   many records it keeps; left of the preview's two buttons. Locals: [rsp] x, +4 y, +8 w, +12 h, +16
#   the x drawn up to, +20 the right end, +24 a chip's width, +28 its height
draw_bar:
    PROLOGUE 32
    mov rbx, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    mov [rsp + 12], r8d
    mov edi, esi                # a line under it
    mov esi, edx
    add esi, r8d
    dec esi
    mov edx, ecx
    mov ecx, 1
    COLOR r8d, T_BORDER
    call gfx_fill
    lea rdi, [rip + g_face_ui]  # its name, bold as Markdown's: again a pixel to the right
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    inc esi
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    lea r8, [rip + .Lt_preview]
    COLOR r9d, T_FG
    call ui_text_c
    lea rdi, [rip + g_face_ui]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    lea r8, [rip + .Lt_preview]
    COLOR r9d, T_FG
    call ui_text_c
    add eax, [rip + g_mt + 4*MI_12]
    mov [rsp + 16], eax
    mov eax, [rsp]              # the right end: left of the two buttons
    add eax, [rsp + 8]
    sub eax, [rip + g_mt + 4*MI_20]
    sub eax, [rip + g_mt + 4*MI_28]
    sub eax, [rip + g_mt + 4*MI_28]
    sub eax, [rip + g_mt + 4*MI_16]
    mov [rsp + 20], eax
    lea rdi, [rip + lsb]        # the chip
    call sb_clear
    lea rdi, [rip + lsb]
    mov rsi, rbx
    call push_size
    lea rdi, [rip + g_face_small]
    mov rsi, [rip + lsb + SB_ptr]
    mov rdx, [rip + lsb + SB_len]
    call text_width
    add eax, [rip + g_mt + 4*MI_16]
    mov [rsp + 24], eax
    add eax, [rsp + 16]
    cmp eax, [rsp + 20]
    jg 9f
    M eax, MI_24
    mov [rsp + 28], eax
    COLOR eax, T_CODE_BG
    push rax
    push rax
    mov edi, [rsp + 16 + 16]
    mov esi, [rsp + 16 + 12]
    sub esi, [rsp + 16 + 28]
    sar esi, 1
    add esi, [rsp + 16 + 4]
    mov edx, [rsp + 16 + 24]
    mov ecx, [rsp + 16 + 28]
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 16 + 16]
    add esi, [rip + g_mt + 4*MI_8]
    mov edx, [rsp + 16 + 4]
    mov ecx, [rsp + 16 + 12]
    mov r8, [rip + lsb + SB_ptr]
    mov r9, [rip + lsb + SB_len]
    call ui_text_v
    add rsp, 16
    mov eax, [rsp + 24]
    add eax, [rip + g_mt + 4*MI_16]
    add [rsp + 16], eax
    # the search: at most 5 times 64 wide, room left for its count
    M eax, MI_64
    mov ecx, eax
    shl eax, 2
    add eax, ecx
    mov ecx, [rsp + 20]
    sub ecx, [rsp + 16]
    M edx, MI_64
    add edx, edx
    sub ecx, edx
    cmp eax, ecx
    jle 1f
    mov eax, ecx
1:  M ecx, MI_64
    add ecx, ecx
    cmp eax, ecx
    jl 9f
    mov [rsp + 24], eax
    mov dword ptr [rbx + PV_stf + TF_id], ID_PV + 7
    xor r9d, r9d
    cmp rbx, [rip + fpv]
    jne 2f
    cmp dword ptr [rbx + PV_ffld], 1
    jne 2f
    mov r9d, 1
2:  lea rax, [rip + .Lt_search]
    push rax
    push rax
    lea rdi, [rbx + PV_stf]
    mov esi, [rsp + 16 + 16]
    M r8d, MI_28
    mov edx, [rsp + 16 + 12]
    sub edx, r8d
    sar edx, 1
    add edx, [rsp + 16 + 4]
    mov ecx, [rsp + 16 + 24]
    call ui_textfield
    add rsp, 16
    test eax, UB_PRESS
    jz 3f
    mov rdi, rbx
    mov esi, 1
    call focus_fld
3:  mov eax, [rsp + 24]
    add eax, [rip + g_mt + 4*MI_12]
    add [rsp + 16], eax
    lea rdi, [rip + lsb]        # "K of N rows"
    call sb_clear
    mov rdi, rbx
    call vis_edit
    lea rdi, [rip + lsb]
    mov rsi, rax
    call sb_push_u64
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lt_of]
    call sb_push_cstr
    mov rdi, rbx
    call last_row
    test rax, rax
    jz 4f
    dec rax
4:  lea rdi, [rip + lsb]
    mov rsi, rax
    call sb_push_u64
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lt_rows]
    call sb_push_cstr
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, [rsp + 16 + 16]
    mov edx, [rsp + 16 + 4]
    mov ecx, [rsp + 16 + 12]
    mov r8, [rip + lsb + SB_ptr]
    mov r9, [rip + lsb + SB_len]
    call ui_text_v
    add rsp, 16
9:  EPILOGUE

# draw_foot(pv, x, y, w, h): its size, its delimiter and how many records the filters keep; at the right
#   the cell selected, else how to edit one. Locals: [rsp] x, +4 y, +8 w, +12 h
draw_foot:
    PROLOGUE 16
    mov rbx, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    mov [rsp + 12], r8d
    mov edi, esi                # a line above it
    mov esi, edx
    mov edx, ecx
    mov ecx, 1
    COLOR r8d, T_BORDER
    call gfx_fill
    lea rdi, [rip + g_face_small]
    mov esi, [rsp]
    add esi, [rip + g_mt + 4*MI_16]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 12]
    lea r8, [rip + .Lt_bullet]
    COLOR r9d, T_SUCCESS
    call ui_text_c
    add eax, [rip + g_mt + 4*MI_8]
    mov r12d, eax
    lea rdi, [rip + lsb]
    call sb_clear
    lea rdi, [rip + lsb]
    mov rsi, rbx
    call push_size
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lt_dot]
    call sb_push_cstr
    mov eax, [rbx + PV_dl]
    lea rsi, [rip + .Lt_comma]
    cmp eax, 9
    jne 1f
    lea rsi, [rip + .Lt_tabsep]
1:  cmp eax, 59
    jne 2f
    lea rsi, [rip + .Lt_semi]
2:  cmp eax, 124
    jne 3f
    lea rsi, [rip + .Lt_pipe]
3:  lea rdi, [rip + lsb]
    call sb_push_cstr
    cmp dword ptr [rbx + PV_filt], 0
    je 4f
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lt_dot]
    call sb_push_cstr
    mov rdi, rbx
    call vis_edit
    lea rdi, [rip + lsb]
    mov rsi, rax
    call sb_push_u64
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lt_shown]
    call sb_push_cstr
4:  COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov esi, r12d
    mov edx, [rsp + 16 + 4]
    mov ecx, [rsp + 16 + 12]
    mov r8, [rip + lsb + SB_ptr]
    mov r9, [rip + lsb + SB_len]
    call ui_text_v
    add rsp, 16
    lea rdi, [rip + lsb]        # at the right
    call sb_clear
    mov eax, [rbx + PV_selr]
    test eax, eax
    jnz 5f
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lt_hint]
    call sb_push_cstr
    jmp 7f
5:  cmp eax, 1
    je 6f
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lt_row]
    call sb_push_cstr
    mov esi, [rbx + PV_selr]
    dec esi
    lea rdi, [rip + lsb]
    call sb_push_u64
    lea rdi, [rip + lsb]
    lea rsi, [rip + .Lt_dot]
    call sb_push_cstr
6:  mov rdi, rbx
    xor esi, esi
    mov edx, [rbx + PV_selc]
    call cell_text
    lea rdi, [rip + lsb]
    mov rsi, rax
    call sb_push
7:  lea rdi, [rip + g_face_small]
    mov rsi, [rip + lsb + SB_ptr]
    mov rdx, [rip + lsb + SB_len]
    call text_width
    mov esi, [rsp]
    add esi, [rsp + 8]
    sub esi, [rip + g_mt + 4*MI_16]
    sub esi, [rip + g_mt + 4*MI_12]
    sub esi, eax
    cmp esi, r12d
    jle 9f
    COLOR eax, T_MUTED
    push rax
    push rax
    lea rdi, [rip + g_face_small]
    mov edx, [rsp + 16 + 4]
    mov ecx, [rsp + 16 + 12]
    mov r8, [rip + lsb + SB_ptr]
    mov r9, [rip + lsb + SB_len]
    call ui_text_v
    add rsp, 16
9:  EPILOGUE

# ---------------- a table's search and filters ----------------

# ftf_at(pv, n) -> rax column n's filter field
ftf_at:
    imul rax, rsi, TF_SIZE
    add rax, [rdi + PV_ftf + VEC_ptr]
    ret

# ftf_grow(pv): a filter field for each of its columns
ftf_grow:
    PROLOGUE
    mov rbx, rdi
1:  mov eax, [rbx + PV_ncols]
    cmp rax, [rbx + PV_ftf + VEC_len]
    jbe 9f
    mov r12, [rbx + PV_ftf + VEC_len]
    lea rdi, [rbx + PV_ftf]
    mov esi, TF_SIZE
    call vec_push
    lea ecx, [r12 + 0x100]
    add ecx, ID_PV
    mov [rax + TF_id], ecx
    mov dword ptr [rax + TF_prefx], -1
    jmp 1b
9:  EPILOGUE

# fld_at(pv, n) -> rax its field n (PV_ffld: 1 the search, 2 + c column c's filter), 0 none
fld_at:
    xor eax, eax
    test esi, esi
    jz 9f
    lea rax, [rdi + PV_stf]
    cmp esi, 1
    je 9f
    sub esi, 2
    cmp rsi, [rdi + PV_ftf + VEC_len]
    jae 8f
    jmp ftf_at
8:  xor eax, eax
9:  ret

# ci_has(hay, hlen, needle, nlen) -> eax 1 when the needle is in the hay, ASCII letters either case
ci_has:
    mov eax, 1
    test rcx, rcx
    jz 9f
    xor eax, eax
    cmp rsi, rcx
    jb 9f
    sub rsi, rcx                # the last place it could start
    xor r8d, r8d
1:  cmp r8, rsi
    ja 7f
    xor r9d, r9d
2:  cmp r9, rcx
    jae 8f
    lea r10, [r8 + r9]
    movzx r10d, byte ptr [rdi + r10]
    lea r11d, [r10 - 65]
    cmp r11d, 25
    ja 3f
    add r10d, 32
3:  movzx r11d, byte ptr [rdx + r9]
    lea eax, [r11 - 65]
    cmp eax, 25
    ja 4f
    add r11d, 32
4:  cmp r10d, r11d
    jne 5f
    inc r9
    jmp 2b
5:  inc r8
    jmp 1b
7:  xor eax, eax
    ret
8:  mov eax, 1
9:  ret

# rec_keep(pv, rec) -> eax 1 when the search is in one of its cells and each filter in its column's
rec_keep:
    PROLOGUE 16
    mov rbx, rdi
    mov r12d, esi
    mov rdx, [rbx + PV_stf + TF_sb + SB_len]
    test rdx, rdx
    jz 3f
    mov eax, r12d               # the search: any cell
    shl rax, 4
    add rax, [rbx + PV_rows + VEC_ptr]
    mov r13d, [rax]
    mov r14d, [rax + 4]
    add r14d, r13d
1:  cmp r13d, r14d
    jae 8f
    mov rax, r13
    shl rax, 4
    add rax, [rbx + PV_cells + VEC_ptr]
    mov edi, [rax]
    add rdi, [rbx + PV_tsb + SB_ptr]
    mov esi, [rax + 4]
    mov rdx, [rbx + PV_stf + TF_sb + SB_ptr]
    mov rcx, [rbx + PV_stf + TF_sb + SB_len]
    call ci_has
    test eax, eax
    jnz 3f
    inc r13d
    jmp 1b
3:  xor r13d, r13d              # each filter: its column's cell
4:  cmp r13, [rbx + PV_ftf + VEC_len]
    jae 7f
    cmp r13d, [rbx + PV_ncols]
    jae 7f
    mov rdi, rbx
    mov rsi, r13
    call ftf_at
    mov r15, rax
    cmp qword ptr [r15 + TF_sb + SB_len], 0
    je 6f
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    call cell_ent
    xor esi, esi
    xor edi, edi
    test rax, rax
    jz 5f
    mov edi, [rax]
    add rdi, [rbx + PV_tsb + SB_ptr]
    mov esi, [rax + 4]
5:  mov rdx, [r15 + TF_sb + SB_ptr]
    mov rcx, [r15 + TF_sb + SB_len]
    call ci_has
    test eax, eax
    jz 8f
6:  inc r13
    jmp 4b
7:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE

# apply_filter(pv): PV_vis made again when the records or a filter changed
apply_filter:
    PROLOGUE
    mov rbx, rdi
    call ftf_grow
    mov r12, [rbx + PV_stf + TF_revision]     # the filters' revisions together
    xor ecx, ecx
    xor r13d, r13d                            # one has text
    cmp qword ptr [rbx + PV_stf + TF_sb + SB_len], 0
    je 1f
    mov r13d, 1
1:  cmp rcx, [rbx + PV_ftf + VEC_len]
    jae 2f
    imul rax, rcx, TF_SIZE
    add rax, [rbx + PV_ftf + VEC_ptr]
    add r12, [rax + TF_revision]
    cmp qword ptr [rax + TF_sb + SB_len], 0
    je 11f
    mov r13d, 1
11: inc rcx
    jmp 1b
2:  cmp qword ptr [rbx + PV_fkey], -1
    je 3f
    cmp r12, [rbx + PV_fkey]
    je 9f
3:  mov [rbx + PV_fkey], r12
    mov [rbx + PV_filt], r13d
    mov qword ptr [rbx + PV_vis + VEC_len], 0
    mov rdi, rbx
    call last_row
    mov r14, rax
    mov r15d, 1
4:  cmp r15, [rbx + PV_rows + VEC_len]
    jae 8f
    cmp r15, r14                # the line saying the rest is not shown: always
    jae 5f
    test r13d, r13d
    jz 5f
    mov rdi, rbx
    mov esi, r15d
    call rec_keep
    test eax, eax
    jz 6f
5:  lea rdi, [rbx + PV_vis]
    mov esi, 4
    call vec_push
    mov [rax], r15d
6:  inc r15
    jmp 4b
8:  mov dword ptr [rip + g_dirty], 1
9:  EPILOGUE

# disp_of(pv, rec) -> eax where the record is shown under the column names (0 the first), -1 not shown
disp_of:
    mov rcx, [rdi + PV_vis + VEC_ptr]
    mov r8, [rdi + PV_vis + VEC_len]
    xor eax, eax
1:  cmp rax, r8
    jae 8f
    cmp [rcx + rax*4], esi
    je 9f
    inc rax
    jmp 1b
8:  mov eax, -1
9:  ret

# vis_edit(pv) -> rax the records shown that can be selected (not the line saying the rest is not shown)
vis_edit:
    mov rax, [rdi + PV_vis + VEC_len]
    cmp dword ptr [rdi + PV_cut], 0
    je 1f
    test rax, rax
    jz 1f
    dec rax
1:  ret

# filt_key(pv, keysym, cp, mods) -> eax 1 taken: the keys of its search or a filter. Escape empties it,
#   or when empty gives the keys back to the table; Enter or Down too, and selects the first record shown;
#   Tab goes to the next of them (Shift+Tab the one before); the rest are the field's
filt_key:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    mov esi, [rbx + PV_ffld]
    call fld_at
    mov r15, rax
    test r15, r15
    jz 7f
    test r14d, MOD_CTRL | MOD_ALT | MOD_SUPER
    jnz 6f
    cmp r12d, KEY_ESCAPE
    jne 2f
    cmp qword ptr [r15 + TF_sb + SB_len], 0
    je 7f
    mov rdi, r15
    call tf_clear
    jmp 8f
2:  cmp r12d, KEY_RETURN
    je 21f
    cmp r12d, KEY_KP_ENTER
    je 21f
    cmp r12d, KEY_DOWN
    jne 3f
21: mov eax, [rbx + PV_ffld]    # the column: the filter's, else the one selected
    sub eax, 2
    js 22f
    mov [rbx + PV_selc], eax
22: mov dword ptr [rbx + PV_ffld], 0
    mov rdi, rbx
    call vis_edit
    test rax, rax
    jz 8f
    mov rax, [rbx + PV_vis + VEC_ptr]
    mov eax, [rax]
    inc eax
    mov [rbx + PV_selr], eax
    mov dword ptr [rbx + PV_scroll], 0
    mov rdi, rbx
    xor esi, esi
    xor edx, edx
    call sel_move
    jmp 8f
3:  xor edx, edx
    cmp r12d, KEY_ISO_LEFT_TAB
    jne 31f
    mov edx, -1
    jmp 4f
31: cmp r12d, KEY_TAB
    jne 6f
    mov edx, 1
    test r14d, MOD_SHIFT
    jz 4f
    mov edx, -1
4:  mov eax, [rbx + PV_ffld]    # 1 .. ncols + 1, round
    add eax, edx
    mov ecx, [rbx + PV_ncols]
    inc ecx
    cmp eax, ecx
    jle 41f
    mov eax, 1
41: cmp eax, 1
    jge 42f
    mov eax, ecx
42: mov [rbx + PV_ffld], eax
    cmp eax, 2
    jl 8f
    sub eax, 2                  # its column in view
    mov [rbx + PV_selc], eax
    cmp dword ptr [rbx + PV_selr], 0
    jne 43f
    mov rdi, rbx
    call reveal_col
    jmp 8f
43: mov rdi, rbx
    call reveal
    jmp 8f
6:  mov rdi, r15
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call tf_key
    test eax, eax
    jnz 8f
    test r14d, MOD_CTRL | MOD_ALT | MOD_SUPER
    jz 8f
    xor eax, eax
    EPILOGUE
7:  mov dword ptr [rbx + PV_ffld], 0
8:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE

# focus_fld(pv, n): its field n has the keys (a cell edited is written first)
focus_fld:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov rdi, [rip + epv]
    call edit_commit
    mov [rbx + PV_ffld], r12d
    mov [rip + fpv], rbx
    mov qword ptr [rip + focus_pv], rbx
    mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# ---------------- editing a table's cells ----------------

# cell_ent(pv, row, col) -> rax that cell's entry in PV_cells, 0 when the record has no such cell
cell_ent:
    mov eax, esi
    cmp rax, [rdi + PV_rows + VEC_len]
    jae 8f
    shl rax, 4
    add rax, [rdi + PV_rows + VEC_ptr]
    cmp edx, [rax + 4]
    jae 8f
    mov ecx, [rax]
    add ecx, edx
    shl rcx, 4
    mov rax, [rdi + PV_cells + VEC_ptr]
    add rax, rcx
    ret
8:  xor eax, eax
    ret

# last_row(pv) -> rax the records that can be edited: all but the line saying the rest is not shown
last_row:
    mov rax, [rdi + PV_rows + VEC_len]
    cmp dword ptr [rdi + PV_cut], 0
    je 1f
    test rax, rax
    jz 1f
    dec rax
1:  ret

# col_x(pv, col) -> eax the columns' widths left of it together
col_x:
    xor eax, eax
    xor ecx, ecx
    mov r8, [rdi + PV_colw + VEC_ptr]
1:  cmp ecx, esi
    jae 9f
    add eax, [r8 + rcx*4]
    inc ecx
    jmp 1b
9:  ret

# hit(pv) -> eax the record under the pointer in the table last drawn (0 the column names), -1 none (or
#   a filter);
#   edx its column, -1 the numbers at the left or right of the last column
hit:
    PROLOGUE
    mov rbx, rdi
    mov eax, [rip + g_my]
    cmp eax, [rip + lay]
    jl 8f
    mov ecx, [rip + lay + 8]
    add ecx, [rip + lay + 16]
    cmp eax, ecx
    jge 8f
    xor r12d, r12d
    cmp eax, [rip + lay + 20]   # above the filters: the column names
    jl 2f
    sub eax, [rip + lay + 8]
    js 8f                       # the filters are theirs
    add eax, [rbx + PV_scroll]
    xor edx, edx
    div dword ptr [rip + row_h]
    mov r13d, eax
    mov rdi, rbx
    call vis_edit
    cmp r13, rax
    jae 8f
    mov rax, [rbx + PV_vis + VEC_ptr]
    mov r12d, [rax + r13*4]
2:  mov rdi, rbx
    call last_row
    cmp r12, rax
    jae 8f
    mov r13d, -1
    mov eax, [rip + g_mx]
    sub eax, [rip + lay + 4]
    js 7f
    cmp eax, [rip + lay + 12]
    jge 8f
    add eax, [rbx + PV_sx]
    xor ecx, ecx
    mov r8, [rbx + PV_colw + VEC_ptr]
4:  cmp ecx, [rbx + PV_ncols]
    jae 7f
    cmp rcx, [rbx + PV_colw + VEC_len]
    jae 7f
    sub eax, [r8 + rcx*4]
    js 5f
    inc ecx
    jmp 4b
5:  mov r13d, ecx
7:  mov eax, r12d
    mov edx, r13d
    EPILOGUE
8:  mov eax, -1
    mov edx, -1
    EPILOGUE

# reveal(pv): its selected cell scrolled into the table last drawn
reveal:
    PROLOGUE
    mov rbx, rdi
    mov esi, [rbx + PV_selr]
    sub esi, 1                  # the column names stay in view
    jle 2f
    call disp_of
    test eax, eax
    js 2f
    mov ecx, [rip + row_h]
    imul eax, ecx
    cmp eax, [rbx + PV_scroll]
    jge 1f
    mov [rbx + PV_scroll], eax
    jmp 2f
1:  add eax, [rip + row_h]
    sub eax, [rip + lay + 16]
    cmp eax, [rbx + PV_scroll]
    jle 2f
    mov [rbx + PV_scroll], eax
2:  mov rdi, rbx
    call reveal_col
    EPILOGUE

# reveal_col(pv): its selected cell's column scrolled into view
reveal_col:
    PROLOGUE
    mov rbx, rdi
    mov r12d, [rbx + PV_selc]
    cmp r12, [rbx + PV_colw + VEC_len]
    jae 9f
    mov rdi, rbx
    mov esi, r12d
    call col_x
    mov rcx, [rbx + PV_colw + VEC_ptr]
    mov edx, [rcx + r12*4]
    add edx, eax
    sub edx, [rip + lay + 12]
    cmp edx, [rbx + PV_sx]
    jle 3f
    mov [rbx + PV_sx], edx
3:  cmp eax, [rbx + PV_sx]
    jge 9f
    mov [rbx + PV_sx], eax
9:  mov dword ptr [rip + g_dirty], 1
    EPILOGUE

# sel_move(pv, rows, cols): its selected cell that far away among the records shown (the column names
#   above them), within the table, and in view
sel_move:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov esi, [rbx + PV_selr]    # where it is shown: -1 the column names
    dec esi
    mov eax, -1
    test esi, esi
    jle 1f
    mov rdi, rbx
    call disp_of
1:  add eax, r12d
    mov r14d, eax
    mov rdi, rbx
    call vis_edit
    mov rcx, rax
    dec ecx
    cmp r14d, ecx
    jle 2f
    mov r14d, ecx
2:  cmp r14d, -1
    jge 3f
    mov r14d, -1
3:  xor eax, eax
    test r14d, r14d
    js 4f
    mov rax, [rbx + PV_vis + VEC_ptr]
    mov eax, [rax + r14*4]
4:  inc eax
    mov [rbx + PV_selr], eax
    mov ecx, [rbx + PV_ncols]
    dec ecx
    js 9f
    mov eax, [rbx + PV_selc]
    add eax, r13d
    cmp eax, ecx
    jle 3f
    mov eax, ecx
3:  test eax, eax
    jns 4f
    xor eax, eax
4:  mov [rbx + PV_selc], eax
    mov rdi, rbx
    call reveal
9:  EPILOGUE

# edit_begin(pv, row, col, empty): that cell selected and edited in a field over it, with its text or
#   (empty 1) none; not in a read-only document. A cell edited elsewhere is written first
edit_begin:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    mov rax, [rbx + PV_doc]
    test rax, rax
    jz 9f
    test dword ptr [rax + DOC_flags], DF_READONLY
    jnz 9f
    mov rdi, rbx
    call last_row
    cmp r12, rax
    jae 9f
    cmp r13d, [rbx + PV_ncols]
    jae 9f
    mov rdi, [rip + epv]
    test rdi, rdi
    jz 1f
    call edit_commit
1:  mov dword ptr [rip + etf + TF_id], ID_PV + 6
    test r14d, r14d
    jnz 2f
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    call cell_ent
    test rax, rax
    jz 2f
    mov esi, [rax]
    add rsi, [rbx + PV_tsb + SB_ptr]
    mov edx, [rax + 4]
    lea rdi, [rip + etf]
    call tf_set
    jmp 3f
2:  lea rdi, [rip + etf]
    call tf_clear
3:  mov [rip + epv], rbx
    mov dword ptr [rbx + PV_ffld], 0
    mov [rip + erow], r12d
    mov [rip + ecol], r13d
    lea eax, [r12 + 1]
    mov [rbx + PV_selr], eax
    mov [rbx + PV_selc], r13d
    mov dword ptr [rip + efr + 12], 0
    mov rdi, rbx
    call reveal
9:  EPILOGUE

# edit_cancel(): the cell edited keeps its text
edit_cancel:
    mov qword ptr [rip + epv], 0
    mov dword ptr [rip + efr + 12], 0
    mov dword ptr [rip + g_dirty], 1
    ret

# edit_commit(pv): when one of its cells is edited, the field's text is that cell's in the document, as
#   one step to undo: quoted when it holds the delimiter, a quote or a line break, or was quoted, its
#   quotes doubled; a cell past the record's last one gets the delimiters before it. The same text
#   changes nothing. Locals: [rsp] where the cell starts in the file, +8 its entry, +16 its length
#   there, +24 it was quoted
edit_commit:
    PROLOGUE 32
    mov rbx, rdi
    test rbx, rbx
    jz 9f
    cmp rbx, [rip + epv]
    jne 9f
    call edit_cancel
    mov r12, [rbx + PV_doc]
    test r12, r12
    jz 9f
    test dword ptr [r12 + DOC_flags], DF_READONLY
    jnz 9f
    mov rax, [r12 + DOC_version]    # the document changed meanwhile: its cells read again
    cmp rax, [rbx + PV_ver]
    je 1f
    mov rdi, rbx
    call sync
1:  mov r13d, [rip + erow]
    mov rdi, rbx
    call last_row
    cmp r13, rax
    jae 9f
    lea rdi, [rip + etf]
    call tf_text
    mov r14, rax
    mov r15, rdx
    lea rdi, [rip + esb]
    call sb_clear
    mov qword ptr [rsp + 16], 0
    mov dword ptr [rsp + 24], 0
    mov rax, r13
    shl rax, 4
    add rax, [rbx + PV_rows + VEC_ptr]
    mov ecx, [rip + ecol]
    cmp ecx, [rax + 4]
    jb 3f
    test r15, r15               # past the record's last cell: its delimiters, then the text
    jz 9f
    mov edx, [rax + 4]
    sub ecx, edx
    inc ecx
    mov [rsp + 8], ecx
    mov ecx, [rax]
    add ecx, edx
    dec ecx
    shl rcx, 4
    add rcx, [rbx + PV_cells + VEC_ptr]
    mov eax, [rcx + 12]
    mov [rsp], rax
2:  lea rdi, [rip + esb]
    mov esi, [rbx + PV_dl]
    call sb_push_byte
    dec dword ptr [rsp + 8]
    jnz 2b
    jmp 5f
3:  mov edx, [rax]
    add edx, ecx
    shl rdx, 4
    add rdx, [rbx + PV_cells + VEC_ptr]
    mov [rsp + 8], rdx
    mov ecx, [rdx + 4]          # the same text: nothing to do
    cmp rcx, r15
    jne 4f
    test r15, r15
    jz 9f
    mov edi, [rdx]
    add rdi, [rbx + PV_tsb + SB_ptr]
    mov rsi, r14
    mov rdx, r15
    call memeq
    test eax, eax
    jnz 9f
4:  mov rdx, [rsp + 8]
    mov eax, [rdx + 8]
    mov [rsp], rax
    mov ecx, [rdx + 12]
    sub ecx, eax
    mov [rsp + 16], rcx
    test ecx, ecx
    jz 5f
    mov rdi, r12
    mov rsi, rax
    call doc_byte
    cmp eax, 34
    jne 5f
    mov dword ptr [rsp + 24], 1
5:  xor ecx, ecx                # quoted?
    cmp dword ptr [rsp + 24], 0
    jne 7f
51: cmp rcx, r15
    jae 6f
    movzx eax, byte ptr [r14 + rcx]
    inc rcx
    cmp eax, 34
    je 7f
    cmp eax, 10
    je 7f
    cmp eax, 13
    je 7f
    cmp eax, [rbx + PV_dl]
    je 7f
    jmp 51b
6:  lea rdi, [rip + esb]
    mov rsi, r14
    mov rdx, r15
    call sb_push
    jmp 8f
7:  lea rdi, [rip + esb]
    mov esi, 34
    call sb_push_byte
    xor r13d, r13d
71: cmp r13, r15
    jae 73f
    movzx esi, byte ptr [r14 + r13]
    inc r13
    cmp esi, 34
    jne 72f
    lea rdi, [rip + esb]
    call sb_push_byte
    mov esi, 34
72: lea rdi, [rip + esb]
    call sb_push_byte
    jmp 71b
73: lea rdi, [rip + esb]
    mov esi, 34
    call sb_push_byte
8:  mov rdi, r12
    call doc_begin_group
    mov rdi, r12
    mov rsi, [rsp]
    mov rdx, [rsp + 16]
    mov ecx, EK_OTHER
    call doc_delete
    mov rdi, r12
    mov rsi, [rsp]
    mov rdx, [rip + esb + SB_ptr]
    mov rcx, [rip + esb + SB_len]
    xor r8d, r8d
    call doc_insert
    mov rdi, r12
    call doc_end_group
    mov rax, [rsp]              # the text's cursor after it
    add rax, [rip + esb + SB_len]
    mov [r12 + DOC_cur], rax
    mov [r12 + DOC_anchor], rax
    mov qword ptr [r12 + DOC_prefx], -1
    cmp r12, [rip + g_doc]
    jne 9f
    call ed_touch
9:  EPILOGUE

# draw_sel(pv, names): its selected cell, when it is among the column names (names 1) or the records
#   (0): framed in the accent, or the field it is edited in, inside the cell's lines. Locals: [rsp] its
#   width, +4 a line's thickness (the field's height)
draw_sel:
    PROLOGUE 16
    mov rbx, rdi
    mov eax, [rbx + PV_selr]
    test eax, eax
    jz 9f
    dec eax
    mov r12d, eax
    test esi, esi
    jz 1f
    test r12d, r12d
    jnz 9f
    jmp 2f
1:  test r12d, r12d
    jz 9f
2:  mov r13d, [rbx + PV_selc]
    cmp r13d, [rbx + PV_ncols]
    jae 9f
    cmp r13, [rbx + PV_colw + VEC_len]
    jae 9f
    mov r14d, [rip + lay]
    test r12d, r12d
    jz 3f
    mov rdi, rbx
    mov esi, r12d
    call disp_of
    test eax, eax
    js 9f
    mov ecx, [rip + row_h]
    imul eax, ecx
    add eax, [rip + lay + 8]
    sub eax, [rbx + PV_scroll]
    mov r14d, eax
3:  mov rdi, rbx
    mov esi, r13d
    call col_x
    add eax, [rip + lay + 4]
    sub eax, [rbx + PV_sx]
    mov r15d, eax
    mov rcx, [rbx + PV_colw + VEC_ptr]
    mov eax, [rcx + r13*4]
    mov [rsp], eax
    cmp rbx, [rip + epv]
    jne 5f
    cmp r12d, [rip + erow]
    jne 5f
    cmp r13d, [rip + ecol]
    jne 5f
    mov eax, [rip + g_mt + 4*MI_2]  # the field: in the cell, inside its lines
    add r15d, eax
    add r14d, eax
    add eax, eax
    sub [rsp], eax
    mov ecx, [rip + row_h]
    sub ecx, eax
    mov [rsp + 4], ecx
    mov [rip + efr], r15d
    mov [rip + efr + 4], r14d
    mov eax, [rsp]
    mov [rip + efr + 8], eax
    mov [rip + efr + 12], ecx
    lea rax, [rip + .Lempty]
    push rax
    push rax
    lea rax, [rip + g_face_code]    # in the cells' face
    mov [rip + g_tf_face], rax
    lea rdi, [rip + etf]
    mov esi, r15d
    mov edx, r14d
    mov ecx, [rsp + 16]
    mov r8d, [rsp + 16 + 4]
    mov r9d, 1
    call ui_textfield
    add rsp, 16
    mov qword ptr [rip + g_tf_face], 0
    jmp 9f
5:  mov eax, [rip + g_mt + 4*MI_2]
    mov [rsp + 4], eax
    mov edi, r15d               # top
    mov esi, r14d
    mov edx, [rsp]
    mov ecx, [rsp + 4]
    COLOR r8d, T_ACCENT
    call gfx_fill
    mov edi, r15d               # bottom
    mov esi, r14d
    add esi, [rip + row_h]
    sub esi, [rsp + 4]
    mov edx, [rsp]
    mov ecx, [rsp + 4]
    COLOR r8d, T_ACCENT
    call gfx_fill
    mov edi, r15d               # left
    mov esi, r14d
    mov edx, [rsp + 4]
    mov ecx, [rip + row_h]
    COLOR r8d, T_ACCENT
    call gfx_fill
    mov edi, r15d               # right
    add edi, [rsp]
    sub edi, [rsp + 4]
    mov esi, r14d
    mov edx, [rsp + 4]
    mov ecx, [rip + row_h]
    COLOR r8d, T_ACCENT
    call gfx_fill
9:  EPILOGUE

# edit_key(pv, keysym, cp, mods) -> eax 1 taken: the keys of the field a cell is edited in. Escape keeps
#   the cell's text; Enter writes it and selects the cell below (Shift+Enter above), Tab the one at the
#   right (Shift+Tab left), the up and down arrows the one above or below; the rest are the field's. A
#   key with Ctrl, Alt or Super the field does not take writes the cell and goes on (Save, Undo)
edit_key:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    test r14d, MOD_CTRL | MOD_ALT | MOD_SUPER
    jnz 7f
    cmp r12d, KEY_ESCAPE
    jne 1f
    call edit_cancel
    jmp 8f
1:  xor esi, esi                # rows, cols to move after writing it
    xor edx, edx
    cmp r12d, KEY_RETURN
    je 11f
    cmp r12d, KEY_KP_ENTER
    jne 2f
11: mov esi, 1
    test r14d, MOD_SHIFT
    jz 6f
    mov esi, -1
    jmp 6f
2:  cmp r12d, KEY_ISO_LEFT_TAB
    jne 21f
    mov edx, -1
    jmp 6f
21: cmp r12d, KEY_TAB
    jne 3f
    mov edx, 1
    test r14d, MOD_SHIFT
    jz 6f
    mov edx, -1
    jmp 6f
3:  cmp r12d, KEY_UP
    jne 4f
    mov esi, -1
    jmp 6f
4:  cmp r12d, KEY_DOWN
    jne 7f
    mov esi, 1
6:  mov r12d, esi
    mov r13d, edx
    mov rdi, rbx
    call edit_commit
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    call sel_move
    jmp 8f
7:  lea rdi, [rip + etf]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call tf_key
    test eax, eax
    jnz 8f
    test r14d, MOD_CTRL | MOD_ALT | MOD_SUPER
    jz 8f
    mov rdi, rbx
    call edit_commit
    xor eax, eax
    EPILOGUE
8:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
    EPILOGUE

# sel_key(pv, keysym, cp, mods) -> eax 1 taken: a table's keys while a cell is selected. The arrows and
#   Tab move it; Enter or F2 edits it; typing, Backspace or Delete edits it from empty; Escape unselects
sel_key:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    xor r15d, r15d
    test r14d, MOD_CTRL | MOD_ALT | MOD_SUPER
    jnz 9f
    mov r15d, 1
    cmp r12d, KEY_ESCAPE
    jne 1f
    mov dword ptr [rbx + PV_selr], 0
    mov dword ptr [rip + g_dirty], 1
    jmp 9f
1:  cmp r12d, KEY_RETURN
    je 11f
    cmp r12d, KEY_KP_ENTER
    je 11f
    cmp r12d, KEY_F1 + 1
    jne 2f
11: xor ecx, ecx
    jmp 13f
2:  cmp r12d, KEY_BACKSPACE
    je 12f
    cmp r12d, KEY_DELETE
    je 12f
    jmp 3f
12: mov ecx, 1
13: mov rdi, rbx
    mov esi, [rbx + PV_selr]
    dec esi
    mov edx, [rbx + PV_selc]
    call edit_begin
    jmp 9f
3:  xor esi, esi
    xor edx, edx
    cmp r12d, KEY_UP
    jne 31f
    mov esi, -1
    jmp 5f
31: cmp r12d, KEY_DOWN
    jne 32f
    mov esi, 1
    jmp 5f
32: cmp r12d, KEY_LEFT
    jne 33f
    mov edx, -1
    jmp 5f
33: cmp r12d, KEY_RIGHT
    jne 34f
    mov edx, 1
    jmp 5f
34: cmp r12d, KEY_ISO_LEFT_TAB
    jne 35f
    mov edx, -1
    jmp 5f
35: cmp r12d, KEY_TAB
    jne 4f
    mov edx, 1
    test r14d, MOD_SHIFT
    jz 5f
    mov edx, -1
    jmp 5f
4:  cmp r13d, 32                # typed: the cell edited from empty, with it
    jb 8f
    cmp r13d, 127
    je 8f
    mov rdi, rbx
    mov esi, [rbx + PV_selr]
    dec esi
    mov edx, [rbx + PV_selc]
    mov ecx, 1
    call edit_begin
    cmp rbx, [rip + epv]
    jne 9f
    lea rdi, [rip + etf]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call tf_key
    jmp 9f
5:  mov rdi, rbx
    call sel_move
    jmp 9f
8:  xor r15d, r15d
9:  mov eax, r15d
    EPILOGUE

# FN preview_field() -> rax the field a cell of the shown tab's table is edited in, or its search or
#   filter with the keys, else vim's (its
#   command line): the keyboard's field in the editor (app.s focused_field, for Paste)
FN preview_field
    sub rsp, 8
    call cur_pv
    add rsp, 8
    test rax, rax
    jz vim_field
    cmp rax, [rip + epv]
    jne 1f
    lea rax, [rip + etf]
    ret
1:  cmp rax, [rip + fpv]
    jne vim_field
    mov rdi, rax
    mov esi, [rax + PV_ffld]
    sub rsp, 8
    call fld_at
    add rsp, 8
    test rax, rax
    jz vim_field
    ret

# table_key(pv, keysym, mods) -> eax 1 when the key scrolled the table
table_key:
    xor eax, eax
    test edx, MOD_CTRL | MOD_ALT | MOD_SUPER
    jnz 9f
    M ecx, MI_64
    cmp esi, KEY_DOWN
    jne 1f
    mov eax, [rip + row_h]
    add [rdi + PV_scroll], eax
    jmp 8f
1:  cmp esi, KEY_UP
    jne 2f
    mov eax, [rip + row_h]
    sub [rdi + PV_scroll], eax
    jmp 8f
2:  cmp esi, KEY_RIGHT
    jne 3f
    add [rdi + PV_sx], ecx
    jmp 8f
3:  cmp esi, KEY_LEFT
    jne 4f
    sub [rdi + PV_sx], ecx
    jmp 8f
4:  shl ecx, 3
    cmp esi, KEY_PAGEDOWN
    jne 5f
    add [rdi + PV_scroll], ecx
    jmp 8f
5:  cmp esi, KEY_PAGEUP
    jne 6f
    sub [rdi + PV_scroll], ecx
    jmp 8f
6:  cmp esi, KEY_HOME
    jne 7f
    mov dword ptr [rdi + PV_scroll], 0
    jmp 8f
7:  cmp esi, KEY_END
    jne 9f
    mov dword ptr [rdi + PV_scroll], 0x3fffffff
8:  mov dword ptr [rip + g_dirty], 1
    mov eax, 1
9:  ret

# ---------------- the pane ----------------

# draw_pane(pv, x, y, w, h): the preview and its two buttons at its top right; a button clicked is acted
#   on after the drawing. Locals: [rsp] x, +4 y, +8 w, +12 h, +16 the buttons' x, +20 their y, +24 a
#   button's side, +28 this pane set the hole, +32 a button's UB bits
draw_pane:
    PROLOGUE 48
    mov rbx, rdi
    mov [rsp], esi
    mov [rsp + 4], edx
    mov [rsp + 8], ecx
    mov [rsp + 12], r8d
    mov dword ptr [rip + pend], 0
    mov dword ptr [rsp + 28], 0
    cmp qword ptr [rbx + PV_doc], 0
    je 9f
    mov eax, [rsp + 8]          # its diagrams are drawn for the text's width as mdview_draw lays it
    cmp dword ptr [rbx + PV_mode], PVM_SPLIT    # out (rounded down to 128 pixels) and the window's
    jne 70f                                     # scale (mermaid.s); either changed: read again
    dec eax
70: sub eax, [rip + g_mt + 4*MI_16]
    sub eax, [rip + g_mt + 4*MI_16]
    sub eax, [rip + g_mt + 4*MI_12]
    and eax, -128
    cmp eax, 128
    jge 71f
    mov eax, 128
71: mov [rsp + 36], eax
    mov edi, 100
    call sc
    mov [rsp + 40], eax
    shl eax, 16
    or eax, [rsp + 36]
    cmp eax, [rbx + PV_mmkey]
    je 72f
    mov [rbx + PV_mmkey], eax
    mov qword ptr [rbx + PV_ver], -1
72: mov edi, [rsp + 36]
    mov esi, [rsp + 40]
    call mermaid_set_view
    mov rdi, rbx
    call sync
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    COLOR r8d, T_BG
    call gfx_fill
    cmp dword ptr [rbx + PV_mode], PVM_SPLIT
    jne 1f
    mov edi, [rsp]              # a line between the text and it
    mov esi, [rsp + 4]
    mov edx, 1
    mov ecx, [rsp + 12]
    COLOR r8d, T_BORDER
    call gfx_fill
    inc dword ptr [rsp]
    dec dword ptr [rsp + 8]
1:  mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call gfx_clip_push
    test dword ptr [rip + g_pressed], 1 << BTN_LEFT     # a press here: Copy is its selection's
    jz 2f
    mov edi, [rsp]
    mov esi, [rsp + 4]
    mov edx, [rsp + 8]
    mov ecx, [rsp + 12]
    call ui_in
    xor ecx, ecx
    test eax, eax
    jz 11f
    mov rcx, rbx
11: mov [rip + focus_pv], rcx
2:  M eax, MI_28                # the buttons: left of the scrollbar
    mov [rsp + 24], eax
    mov ecx, [rsp]
    add ecx, [rsp + 8]
    sub ecx, [rip + g_mt + 4*MI_20]
    sub ecx, eax
    sub ecx, eax
    mov [rsp + 16], ecx
    mov ecx, [rsp + 4]
    add ecx, [rip + g_mt + 4*MI_8]
    mov [rsp + 20], ecx
    mov eax, [rsp + 16]
    mov [rip + btn_rect], eax
    mov eax, [rsp + 20]
    mov [rip + btn_rect + 4], eax
    mov eax, [rsp + 24]
    mov [rip + btn_rect + 12], eax
    add eax, eax
    mov [rip + btn_rect + 8], eax
    cmp dword ptr [rip + g_hole2 + 12], 0   # what is drawn under them leaves the pointer there alone
    jne 3f
    mov eax, [rip + btn_rect]
    mov [rip + g_hole2], eax
    mov eax, [rip + btn_rect + 4]
    mov [rip + g_hole2 + 4], eax
    mov eax, [rip + btn_rect + 8]
    mov [rip + g_hole2 + 8], eax
    mov eax, [rip + btn_rect + 12]
    mov [rip + g_hole2 + 12], eax
    mov dword ptr [rsp + 28], 1
3:  mov rdi, rbx
    mov esi, [rsp]
    mov edx, [rsp + 4]
    mov ecx, [rsp + 8]
    mov r8d, [rsp + 12]
    cmp dword ptr [rbx + PV_kind], PVK_MD
    jne 4f
    mov dword ptr [rip + md_dev_n], 0   # the Mermaid pictures it draws, for their buttons
    mov rdi, [rbx + PV_dc]
    xor r9d, r9d
    call mdview_draw
    call full_buttons
    jmp 5f
4:  call table_draw
5:  cmp dword ptr [rsp + 28], 0
    je 6f
    mov dword ptr [rip + g_hole2 + 12], 0
6:  # the buttons' ground
    COLOR eax, T_POPUP
    push rax
    push rax
    mov edi, [rsp + 16 + 16]
    mov esi, [rsp + 16 + 20]
    mov edx, [rsp + 16 + 24]
    add edx, edx
    mov ecx, [rsp + 16 + 24]
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    # the other layout
    mov edi, ID_PV + 1
    mov esi, [rsp + 16]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    mov r8d, ecx
    mov r9d, IC_PV_SPLIT
    cmp dword ptr [rbx + PV_mode], PVM_FULL
    je 61f
    mov r9d, IC_PV_TAB
61: call ui_icon_btn
    mov [rsp + 32], eax
    mov r8d, eax
    mov edi, ID_PV + 1
    mov esi, [rsp + 16]
    mov edx, [rsp + 20]
    add edx, [rsp + 24]
    mov ecx, [rsp + 24]
    lea r9, [rip + .Lt_split]
    cmp dword ptr [rbx + PV_mode], PVM_FULL
    je 62f
    lea r9, [rip + .Lt_full]
62: call tip_note_text
    test dword ptr [rsp + 32], UB_CLICK
    jz 7f
    mov dword ptr [rip + pend], 2
7:  # the eye, lit: close
    mov edi, ID_PV + 2
    mov esi, [rsp + 16]
    add esi, [rsp + 24]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    mov r8d, ecx
    mov r9d, IC_PV_EYE
    call ui_icon_btn
    mov [rsp + 32], eax
    test eax, UB_HOVER
    jnz 71f
    mov edi, IC_PV_EYE             # in the accent while the pointer is elsewhere
    mov esi, [rsp + 16]
    add esi, [rsp + 24]
    mov edx, [rsp + 20]
    mov ecx, [rsp + 24]
    mov r8d, ecx
    COLOR r9d, T_ACCENT
    call ui_icon_center
71: mov r8d, [rsp + 32]
    mov edi, ID_PV + 2
    mov esi, [rsp + 16]
    add esi, [rsp + 24]
    mov edx, [rsp + 20]
    add edx, [rsp + 24]
    mov ecx, [rsp + 24]
    lea r9, [rip + .Lt_close]
    call tip_note_text
    test dword ptr [rsp + 32], UB_CLICK
    jz 8f
    mov dword ptr [rip + pend], 3
8:  call gfx_clip_pop
    mov eax, [rip + pend]       # after the drawing
    mov dword ptr [rip + pend], 0
    cmp eax, 2
    jne 81f
    mov rdi, rbx
    call toggle_layout
    jmp 9f
81: cmp eax, 3
    jne 9f
    mov rdi, rbx
    call preview_close
9:  EPILOGUE

# FN preview_key(keysym, cp, mods) -> eax 1 taken: a preview in the text's place has the tab's keys: the
#   ones that scroll it, Escape shows the text again, and what would be typed goes nowhere. A table in
#   the text's place, or beside it and pressed last, first: the keys of its search or a filter
#   (filt_key; Ctrl+F gives the search them), else of the field a cell is edited in (edit_key), else of
#   the cell selected (sel_key)
FN preview_key
    PROLOGUE
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    xor r15d, r15d
    cmp dword ptr [rip + g_focus], FOCUS_EDITOR
    jne 9f
    call cur_pv
    mov rbx, rax
    test rbx, rbx
    jz 9f
    cmp dword ptr [rbx + PV_kind], PVK_TABLE
    jne 20f
    cmp dword ptr [rbx + PV_mode], PVM_FULL     # a table has the keys in the text's place, or beside
    je 11f                                      # it pressed last
    cmp rbx, [rip + focus_pv]
    je 11f
    mov rdi, rbx                # the text has them: a cell edited is written, a filter gives them back
    call edit_commit
    mov dword ptr [rbx + PV_ffld], 0
    jmp 20f
11: cmp rbx, [rip + fpv]        # the search or a filter
    jne 111f
    cmp dword ptr [rbx + PV_ffld], 0
    je 111f
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call filt_key
    mov r15d, eax
    jmp 9f
111: cmp r12d, 'f'              # Ctrl+F (Command+F): its search
    jne 112f
    mov eax, r14d
    and eax, MOD_CTRL | MOD_ALT | MOD_SUPER | MOD_SHIFT
    cmp eax, MOD_CTRL
    jne 112f
    mov rdi, rbx
    mov esi, 1
    call focus_fld
    mov r15d, 1
    jmp 9f
112: cmp rbx, [rip + epv]
    jne 12f
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call edit_key
    mov r15d, eax
    jmp 9f
12: cmp dword ptr [rbx + PV_selr], 0
    je 20f
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call sel_key
    mov r15d, eax
    test eax, eax
    jnz 9f
20: cmp dword ptr [rbx + PV_mode], PVM_FULL
    jne 9f
    test r14d, MOD_CTRL | MOD_ALT | MOD_SUPER
    jnz 9f
    mov r15d, 1
    cmp r12d, KEY_ESCAPE
    jne 1f
    mov rdi, rbx
    call preview_close
    jmp 9f
1:  cmp dword ptr [rbx + PV_kind], PVK_MD
    jne 2f
    mov rdi, [rbx + PV_dc]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call mdview_key
    jmp 3f
2:  mov rdi, rbx
    mov esi, r12d
    mov edx, r14d
    call table_key
3:  test eax, eax
    jnz 9f
    test r13d, r13d             # typed text, and the keys that edit: not into text that is not shown
    jnz 9f
    cmp r12d, KEY_RETURN
    je 9f
    cmp r12d, KEY_KP_ENTER
    je 9f
    cmp r12d, KEY_TAB
    je 9f
    cmp r12d, KEY_BACKSPACE
    je 9f
    cmp r12d, KEY_DELETE
    je 9f
    xor r15d, r15d
9:  mov eax, r15d
    EPILOGUE

# FN preview_clip(kind 0 copy, 1 cut, 2 select all) -> eax 1 when the Markdown preview took it: it is in
#   the text's place, or beside it, pressed last, and for a copy has text selected
FN preview_clip
    PROLOGUE
    mov r12d, edi
    xor r13d, r13d
    cmp dword ptr [rip + g_focus], FOCUS_EDITOR
    jne 9f
    call cur_pv
    mov rbx, rax
    test rbx, rbx
    jz 9f
    cmp dword ptr [rbx + PV_kind], PVK_MD
    jne 9f
    cmp dword ptr [rbx + PV_mode], PVM_FULL
    je 1f
    cmp rbx, [rip + focus_pv]
    jne 9f
    cmp r12d, 2
    je 1f
    mov rdi, [rbx + PV_dc]
    call mdview_md
    test rax, rax
    jz 9f
    mov rdi, rax
    call md_sel_end
    test eax, eax
    js 9f
1:  mov rdi, [rbx + PV_dc]
    mov esi, r12d
    call mdview_clip
    mov r13d, 1
9:  mov eax, r13d
    EPILOGUE

# ---------------- over the editor ----------------

# FN preview_editor_begin() -> eax 1 when the editor is not to be drawn: before a text tab's editor is
#   drawn: a preview beside the text takes the right half of g_editor_rect, one in the text's place all
#   of it; else the eye's place is set for preview_blocks_editor
FN preview_editor_begin
    PROLOGUE
    xor r13d, r13d
    mov qword ptr [rip + ed_doc], 0
    mov qword ptr [rip + ed_pv], 0
    mov dword ptr [rip + ed_rect + 12], 0
    mov rbx, [rip + g_doc]
    test rbx, rbx
    jz 9f
    cmp qword ptr [rbx + DOC_diff], 0
    jne 9f
    mov rdi, rbx
    call doc_kind
    test eax, eax
    jz 9f
    mov [rip + ed_doc], rbx
    mov rdi, rbx
    call pv_find
    test rax, rax
    jz 5f
    mov r12, rax
    cmp dword ptr [rax + PV_mode], PVM_SPLIT
    je 3f
    mov eax, [rip + g_editor_rect]      # in the text's place
    mov [rip + pane_rect], eax
    mov eax, [rip + g_editor_rect + 4]
    mov [rip + pane_rect + 4], eax
    mov eax, [rip + g_editor_rect + 8]
    mov [rip + pane_rect + 8], eax
    mov eax, [rip + g_editor_rect + 12]
    mov [rip + pane_rect + 12], eax
    mov [rip + ed_pv], r12
    mov r13d, 1
    jmp 9f
3:  mov eax, [rip + g_editor_rect + 8]
    cmp eax, [rip + g_mt + 4*MI_64]
    jl 5f
    mov ecx, eax
    sar ecx, 1
    sub eax, ecx
    mov [rip + g_editor_rect + 8], eax
    add eax, [rip + g_editor_rect]
    mov [rip + pane_rect], eax
    mov eax, [rip + g_editor_rect + 4]
    mov [rip + pane_rect + 4], eax
    mov [rip + pane_rect + 8], ecx
    mov eax, [rip + g_editor_rect + 12]
    mov [rip + pane_rect + 12], eax
    mov [rip + ed_pv], r12
    jmp 9f
5:  M ecx, MI_28                # the eye: at the top right, left of the scrollbar, under the find bar
    mov eax, [rip + g_editor_rect]
    add eax, [rip + g_editor_rect + 8]
    sub eax, [rip + g_mt + 4*MI_20]
    sub eax, ecx
    mov [rip + ed_rect], eax
    mov [rip + ed_rect + 8], ecx
    mov [rip + ed_rect + 12], ecx
    call find_bottom
    test eax, eax
    jnz 6f
    mov eax, [rip + g_editor_rect + 4]
6:  add eax, [rip + g_mt + 4*MI_8]
    mov [rip + ed_rect + 4], eax
9:  mov eax, r13d
    EPILOGUE

# FN preview_editor_end(): after the editor: the pane beside the text, or the eye
FN preview_editor_end
    PROLOGUE 16
    mov rbx, [rip + ed_doc]
    test rbx, rbx
    jz 9f
    mov qword ptr [rip + ed_doc], 0
    mov rdi, [rip + ed_pv]
    test rdi, rdi
    jz 1f
    mov esi, [rip + pane_rect]
    mov edx, [rip + pane_rect + 4]
    mov ecx, [rip + pane_rect + 8]
    mov r8d, [rip + pane_rect + 12]
    call draw_pane
    jmp 9f
1:  cmp dword ptr [rip + ed_rect + 12], 0
    je 9f
    COLOR eax, T_POPUP
    push rax
    push rax
    mov edi, [rip + ed_rect]
    mov esi, [rip + ed_rect + 4]
    mov edx, [rip + ed_rect + 8]
    mov ecx, [rip + ed_rect + 12]
    M r8d, MI_RADIUS
    COLOR r9d, T_BORDER
    call gfx_frame
    add rsp, 16
    mov edi, ID_PV
    mov esi, [rip + ed_rect]
    mov edx, [rip + ed_rect + 4]
    mov ecx, [rip + ed_rect + 8]
    mov r8d, [rip + ed_rect + 12]
    mov r9d, IC_PV_EYE
    call ui_icon_btn
    mov r12d, eax
    mov r8d, eax
    mov edi, ID_PV
    mov esi, [rip + ed_rect]
    mov edx, [rip + ed_rect + 4]
    add edx, [rip + ed_rect + 12]
    mov ecx, [rip + ed_rect + 8]
    lea r9, [rip + .Lt_open]
    call tip_note_text
    test r12d, UB_CLICK
    jz 9f
    mov rdi, rbx
    call preview_open
9:  EPILOGUE

# FN preview_blocks_editor() -> eax 1 when the pointer is over the eye drawn over the editor
FN preview_blocks_editor
    xor eax, eax
    cmp qword ptr [rip + ed_doc], 0
    je 1f
    cmp dword ptr [rip + ed_rect + 12], 0
    je 1f
    mov edi, [rip + ed_rect]
    mov esi, [rip + ed_rect + 4]
    mov edx, [rip + ed_rect + 8]
    mov ecx, [rip + ed_rect + 12]
    jmp ui_in
1:  ret

# ---------------- headless ----------------

# push_rect(sb, rect): "X,Y,W,H"
push_rect:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    xor r13d, r13d
1:  mov rdi, rbx
    mov esi, [r12 + r13*4]
    call sb_push_u64
    inc r13d
    cmp r13d, 4
    jae 9f
    mov rdi, rbx
    mov esi, 44
    call sb_push_byte
    jmp 1b
9:  EPILOGUE

# push_int(sb, i32): signed
push_int:
    PROLOGUE
    mov rbx, rdi
    mov r12d, esi
    test r12d, r12d
    jns 1f
    mov esi, 45
    call sb_push_byte
    neg r12d
1:  mov rdi, rbx
    mov esi, r12d
    call sb_push_u64
    EPILOGUE

# print_grid(sb, pv): print-preview's grid=, colw= and sel= lines for a table
print_grid:
    PROLOGUE
    mov rbx, rdi
    mov r12, rsi
    lea rsi, [rip + .Ld_grid]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [rip + lay]
    call push_int
    mov rdi, rbx
    mov esi, 44
    call sb_push_byte
    mov rdi, rbx
    mov esi, [rip + lay + 4]
    call push_int
    mov rdi, rbx
    mov esi, 44
    call sb_push_byte
    mov rdi, rbx
    mov esi, [rip + lay + 8]
    call push_int
    mov rdi, rbx
    mov esi, 44
    call sb_push_byte
    mov rdi, rbx
    mov esi, [rip + row_h]
    call push_int
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    mov rdi, rbx
    lea rsi, [rip + .Ld_shown]
    call sb_push_cstr
    mov rdi, r12
    call vis_edit
    mov rdi, rbx
    mov rsi, rax
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    mov rdi, rbx
    lea rsi, [rip + .Ld_colw]
    call sb_push_cstr
    xor r13d, r13d
1:  cmp r13, [r12 + PV_colw + VEC_len]
    jae 2f
    test r13d, r13d
    jz 11f
    mov rdi, rbx
    mov esi, 44
    call sb_push_byte
11: mov rax, [r12 + PV_colw + VEC_ptr]
    mov rdi, rbx
    mov esi, [rax + r13*4]
    call push_int
    inc r13d
    jmp 1b
2:  mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    mov rdi, rbx
    lea rsi, [rip + .Ld_sel]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [r12 + PV_selr]
    dec esi
    mov r13d, -1
    test esi, esi
    js 3f
    mov r13d, [r12 + PV_selc]
3:  call push_int
    mov rdi, rbx
    mov esi, 44
    call sb_push_byte
    mov rdi, rbx
    mov esi, r13d
    call push_int
    mov rdi, rbx
    lea rsi, [rip + .Ld_edit]
    call sb_push_cstr
    mov r13d, -1
    mov r14d, -1
    cmp r12, [rip + epv]
    jne 4f
    mov r13d, [rip + erow]
    mov r14d, [rip + ecol]
4:  mov rdi, rbx
    mov esi, r13d
    call push_int
    mov rdi, rbx
    mov esi, 44
    call sb_push_byte
    mov rdi, rbx
    mov esi, r14d
    call push_int
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    EPILOGUE

# print-preview: "layout=split|full", "eye=X,Y,W,H" (the eye over the editor, when it shows), then per
#   preview "preview doc=NAME kind=markdown|table mode=split|full rows=N cols=N", "pane=" its place beside
#   the text, "buttons=" its two buttons' place, and for a table "grid=" its column names' y, its body's
#   x and y, a row's height (as last drawn), "shown=" the records the search and filters keep, "colw="
#   its columns' widths, "sel=R,C edit=R,C" its cell
#   selected and the one edited (record and column, -1 -1 none), and its first 20 records, "row " + its
#   cells with " | " between them (a line feed in one as "\n") + " line=N"
c_print_preview:
    PROLOGUE 16
    mov rbx, rdi
    lea rsi, [rip + .Ld_layout]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Ld_split]
    cmp dword ptr [rip + cfg_preview_layout], 0
    je 1f
    lea rsi, [rip + .Ld_full]
1:  call sb_push_cstr
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    cmp dword ptr [rip + ed_rect + 12], 0
    je 2f
    mov rdi, rbx
    lea rsi, [rip + .Ld_eye]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + ed_rect]
    call push_rect
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
2:  lea r12, [rip + pvs]
    xor r13d, r13d
3:  cmp r13d, PV_MAX
    jae 9f
    cmp dword ptr [r12 + PV_used], 0
    je 8f
    cmp qword ptr [r12 + PV_doc], 0
    je 8f
    mov rdi, rbx
    lea rsi, [rip + .Ld_preview]
    call sb_push_cstr
    mov rax, [r12 + PV_doc]
    mov rdi, rbx
    mov rsi, [rax + DOC_name]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Ld_kind]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Ld_md]
    cmp dword ptr [r12 + PV_kind], PVK_MD
    je 4f
    lea rsi, [rip + .Ld_table]
4:  call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Ld_mode]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Ld_full]
    cmp dword ptr [r12 + PV_mode], PVM_FULL
    je 5f
    lea rsi, [rip + .Ld_split]
5:  call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + .Ld_rows]
    call sb_push_cstr
    mov rdi, rbx
    mov rsi, [r12 + PV_rows + VEC_len]
    call sb_push_u64
    mov rdi, rbx
    lea rsi, [rip + .Ld_cols]
    call sb_push_cstr
    mov rdi, rbx
    mov esi, [r12 + PV_ncols]
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    mov rdi, rbx
    lea rsi, [rip + .Ld_pane]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + pane_rect]
    call push_rect
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
6:  mov rdi, rbx
    lea rsi, [rip + .Ld_buttons]
    call sb_push_cstr
    mov rdi, rbx
    lea rsi, [rip + btn_rect]
    call push_rect
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    cmp dword ptr [r12 + PV_kind], PVK_TABLE
    jne 69f
    mov rdi, rbx
    mov rsi, r12
    call print_grid
69: xor r14d, r14d              # a table's first records
7:  cmp r14, [r12 + PV_rows + VEC_len]
    jae 8f
    cmp r14d, 20
    jae 8f
    mov rdi, rbx
    lea rsi, [rip + .Ld_row]
    call sb_push_cstr
    xor r15d, r15d
71: mov rax, r14
    shl rax, 4
    add rax, [r12 + PV_rows + VEC_ptr]
    cmp r15d, [rax + 4]
    jae 73f
    test r15d, r15d
    jz 72f
    mov rdi, rbx
    lea rsi, [rip + .Ld_sep]
    call sb_push_cstr
72: mov rdi, r12
    mov esi, r14d
    mov edx, r15d
    call cell_text
    mov [rsp], rax
    mov [rsp + 8], rdx
711: cmp qword ptr [rsp + 8], 0  # (a line feed in a cell as "\n")
    je 713f
    mov rax, [rsp]
    movzx esi, byte ptr [rax]
    inc qword ptr [rsp]
    dec qword ptr [rsp + 8]
    cmp esi, 10
    jne 712f
    mov rdi, rbx
    mov esi, 92
    call sb_push_byte
    mov esi, 110
712: mov rdi, rbx
    call sb_push_byte
    jmp 711b
713: inc r15d
    jmp 71b
73: mov rdi, rbx
    lea rsi, [rip + .Ld_line]
    call sb_push_cstr
    mov rax, r14
    shl rax, 4
    add rax, [r12 + PV_rows + VEC_ptr]
    mov rdi, rbx
    mov esi, [rax + 8]
    call sb_push_u64
    mov rdi, rbx
    mov esi, 10
    call sb_push_byte
    inc r14
    jmp 7b
8:  add r12, PV_SIZE
    inc r13d
    jmp 3b
9:  xor eax, eax
    EPILOGUE
