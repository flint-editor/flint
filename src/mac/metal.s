// flint on macOS: the GPU draws the frames (Metal)
//
// gpu.s lists a frame's drawing as instances; this draws the list into a texture with one instanced
// call: four vertices an instance, the shaders below working out each pixel's coverage from the
// instance (a box, a box with round corners, a mask's texel, an image's). The window's frames go into
// its IOSurfaces as before, through a texture made on each (metal_surface_draw), so showing a frame is
// cocoa.s's as ever; a headless flint asked for the GPU draws into a texture of its own and reads the
// pixels back (gpu_backend_frame). The two textures a frame's masks and images are in (g_gpu_a8,
// g_gpu_px) are filled from gpu.s's copies before the draw.
.include "mac.inc"

.equ FMT_R8, 10
.equ FMT_BGRA8, 80
.equ NTEX, 4                    // surfaces whose textures are kept
.equ PK_buf, 0                  // gpu.s's PK_*
.equ PK_used, 20
.equ PK_w, 28

.macro SEL reg, name
    adrp \reg, Ls_\name@PAGE
    ldr \reg, [\reg, Ls_\name@PAGEOFF]
.endm
.macro CLS reg, name
    adrp \reg, Lc_\name@PAGE
    ldr \reg, [\reg, Lc_\name@PAGEOFF]
.endm
.macro LDX reg, sym
    adrp \reg, \sym@PAGE
    ldr \reg, [\reg, \sym@PAGEOFF]
.endm
.macro STX reg, sym, tmp=x16
    adrp \tmp, \sym@PAGE
    str \reg, [\tmp, \sym@PAGEOFF]
.endm
.macro LDW reg, sym
    adrp x16, \sym@PAGE
    ldr \reg, [x16, \sym@PAGEOFF]
.endm
.macro STW reg, sym
    adrp x16, \sym@PAGE
    str \reg, [x16, \sym@PAGEOFF]
.endm
.macro MSG sel
    SEL x1, \sel
    bl _objc_msgSend
.endm

// metal_init() -> w0 1 when the GPU can draw frames; the device, its queue and the pipeline are made
// the first time, and a failure is remembered
FN metal_init
    ENTER 16
    LDW w0, m_state
    cbnz w0, 8f
    bl _objc_autoreleasePoolPush
    str x0, [sp]
    bl _MTLCreateSystemDefaultDevice
    cbz x0, 7f
    STX x0, m_dev
    // a frame is waited for before the next is listed, so one command buffer is ever in flight: the
    // default queue's room for 64 keeps some 90 MB of the driver's pool in use
    mov x2, #2
    MSG newCommandQueueWithMaxCommandBufferCount_
    cbz x0, 7f
    STX x0, m_queue
    CLS x0, NSString
    ADR x2, shader_src
    MSG stringWithUTF8String_
    mov x2, x0
    LDX x0, m_dev
    mov x3, #0
    mov x4, #0
    MSG newLibraryWithSource_options_error_
    cbz x0, 7f
    mov x20, x0
    CLS x0, NSString
    ADR x2, n_vs
    MSG stringWithUTF8String_
    mov x2, x0
    mov x0, x20
    MSG newFunctionWithName_
    cbz x0, 7f
    mov x21, x0
    CLS x0, NSString
    ADR x2, n_fs
    MSG stringWithUTF8String_
    mov x2, x0
    mov x0, x20
    MSG newFunctionWithName_
    cbz x0, 7f
    mov x22, x0
    CLS x0, MTLRenderPipelineDescriptor
    MSG new
    mov x23, x0
    mov x2, x21
    MSG setVertexFunction_
    mov x0, x23
    mov x2, x22
    MSG setFragmentFunction_
    mov x0, x23
    MSG colorAttachments
    mov x2, #0
    MSG objectAtIndexedSubscript_
    mov x24, x0
    mov x2, #FMT_BGRA8
    MSG setPixelFormat_
    // what is drawn is premultiplied: color + what is there * (1 - alpha)
    mov x0, x24
    mov x2, #1
    MSG setBlendingEnabled_
    mov x0, x24
    mov x2, #1
    MSG setSourceRGBBlendFactor_
    mov x0, x24
    mov x2, #5
    MSG setDestinationRGBBlendFactor_
    mov x0, x24
    mov x2, #1
    MSG setSourceAlphaBlendFactor_
    mov x0, x24
    mov x2, #5
    MSG setDestinationAlphaBlendFactor_
    LDX x0, m_dev
    mov x2, x23
    mov x3, #0
    MSG newRenderPipelineStateWithDescriptor_error_
    cbz x0, 7f
    STX x0, m_pipe
    mov x0, x23
    MSG release
    mov w19, #1
    b 6f
7:  mov w19, #2
6:  STW w19, m_state
    ldr x0, [sp]
    bl _objc_autoreleasePoolPop
    mov w0, w19
8:  cmp w0, #1
    cset w0, eq
    LEAVE
    ret

// surf_tex(x0 surface, w1 width, w2 height) -> x0 the texture on that surface, made the first time and
// kept for the NTEX surfaces drawn into last
surf_tex:
    ENTER
    mov x19, x0
    mov w20, w1
    mov w21, w2
    ADR x22, m_tsurf
    mov x9, #0
1:  ldr x10, [x22, x9, lsl #3]
    cmp x10, x19
    b.eq 5f
    add x9, x9, #1
    cmp x9, #NTEX
    b.lo 1b
    // not there: the slot used longest ago
    LDW w23, m_tnext
    add w9, w23, #1
    cmp w9, #NTEX
    csel w9, wzr, w9, hs
    STW w9, m_tnext
    ADR x24, m_ttex
    ldr x0, [x24, x23, lsl #3]
    str xzr, [x24, x23, lsl #3]
    str xzr, [x22, x23, lsl #3]
    cbz x0, 2f
    MSG release
2:  CLS x0, MTLTextureDescriptor
    mov x2, #FMT_BGRA8
    mov x3, x20
    mov x4, x21
    mov x5, #0
    MSG texture2DDescriptorWithPixelFormat_width_height_mipmapped_
    mov x25, x0
    mov x2, #5                  // drawn into, and read
    MSG setUsage_
    LDX x0, m_dev
    mov x2, x25
    mov x3, x19
    mov x4, #0
    MSG newTextureWithDescriptor_iosurface_plane_
    str x0, [x24, x23, lsl #3]
    cbz x0, 9f
    str x19, [x22, x23, lsl #3]
    b 9f
5:  ADR x24, m_ttex
    ldr x0, [x24, x9, lsl #3]
9:  LEAVE
    ret

// atlas(x0 its slot: texture 8, height 4; w1 format, w2 width, w3 rows wanted) -> x0 the texture, at
// least that tall: made again, twice as tall, when it is not
atlas:
    ENTER
    mov x19, x0
    mov w20, w1
    mov w21, w2
    mov w22, w3
    ldr x0, [x19]
    cbz x0, 1f
    ldr w9, [x19, #8]
    cmp w9, w22
    b.hs 9f
    MSG release
    str xzr, [x19]
1:  mov w23, #256
2:  cmp w23, w22
    b.hs 3f
    lsl w23, w23, #1
    b 2b
3:  str w23, [x19, #8]
    CLS x0, MTLTextureDescriptor
    mov x2, x20
    mov x3, x21
    mov x4, x23
    mov x5, #0
    MSG texture2DDescriptorWithPixelFormat_width_height_mipmapped_
    mov x2, x0
    LDX x0, m_dev
    MSG newTextureWithDescriptor_
    str x0, [x19]
9:  LEAVE
    ret

// fill(x0 texture, x1 gpu.s's PK, w2 bytes a texel): its used rows go into the texture
fill:
    ENTER 64
    mov x19, x0
    ldr w9, [x1, #PK_used]
    cbz w9, 9f
    cbz x19, 9f
    ldr w10, [x1, #PK_w]
    ldr x4, [x1, #PK_buf]
    stp xzr, xzr, [sp]          // the region: origin 0, 0, 0
    str xzr, [sp, #16]
    str x10, [sp, #24]          // size: the width, the rows, 1
    str x9, [sp, #32]
    mov x11, #1
    str x11, [sp, #40]
    mul w5, w10, w2
    mov x0, x19
    mov x2, sp
    mov x3, #0
    MSG replaceRegion_mipmapLevel_withBytes_bytesPerRow_
9:  LEAVE
    ret

// metal_draw(x0 texture, w1 width, w2 height): the frame gpu.s listed, drawn into the texture; returns
// when the GPU has finished it
metal_draw:
    ENTER 48
    mov x19, x0
    mov w20, w1
    mov w21, w2
    bl _objc_autoreleasePoolPush
    str x0, [sp, #32]
    // the instances, into the buffer the shaders read
    ADR x9, g_gpu_inst
    ldr x22, [x9]
    ldr x23, [x9, #8]
    lsl x24, x23, #5
    LDX x9, m_icap
    cmp x9, x24
    b.hs 1f
    LDX x0, m_ibuf
    cbz x0, 0f
    MSG release
0:  lsl x25, x24, #1
    mov x9, #1 << 20
    cmp x25, x9
    csel x25, x9, x25, lo
    STX x25, m_icap
    LDX x0, m_dev
    mov x2, x25
    mov x3, #0
    MSG newBufferWithLength_options_
    STX x0, m_ibuf
1:  cbz x23, 2f
    LDX x0, m_ibuf
    MSG contents
    mov x1, x22
    mov x2, x24
    bl _memcpy
2:  // the frame's masks and images
    ADR x0, m_a8
    mov w1, #FMT_R8
    ADR x9, g_gpu_a8
    ldr w2, [x9, #PK_w]
    ldr w3, [x9, #PK_used]
    bl atlas
    ADR x1, g_gpu_a8
    mov w2, #1
    bl fill
    ADR x0, m_px
    mov w1, #FMT_BGRA8
    ADR x9, g_gpu_px
    ldr w2, [x9, #PK_w]
    ldr w3, [x9, #PK_used]
    bl atlas
    ADR x1, g_gpu_px
    mov w2, #4
    bl fill
    // one pass over the texture, cleared first
    CLS x0, MTLRenderPassDescriptor
    MSG renderPassDescriptor
    mov x25, x0
    MSG colorAttachments
    mov x2, #0
    MSG objectAtIndexedSubscript_
    mov x26, x0
    mov x2, x19
    MSG setTexture_
    mov x0, x26
    mov x2, #2
    MSG setLoadAction_
    mov x0, x26
    mov x2, #1
    MSG setStoreAction_
    mov x0, x26
    fmov d0, xzr
    fmov d1, xzr
    fmov d2, xzr
    fmov d3, #1.0
    MSG setClearColor_
    LDX x0, m_queue
    MSG commandBuffer
    mov x27, x0
    mov x2, x25
    MSG renderCommandEncoderWithDescriptor_
    mov x25, x0
    cbz x23, 3f
    LDX x2, m_pipe
    MSG setRenderPipelineState_
    mov x0, x25
    LDX x2, m_ibuf
    mov x3, #0
    mov x4, #0
    MSG setVertexBuffer_offset_atIndex_
    ucvtf s0, w20
    str s0, [sp]
    ucvtf s0, w21
    str s0, [sp, #4]
    mov x0, x25
    mov x2, sp
    mov x3, #8
    mov x4, #1
    MSG setVertexBytes_length_atIndex_
    mov x0, x25
    LDX x2, m_a8
    mov x3, #0
    MSG setFragmentTexture_atIndex_
    mov x0, x25
    LDX x2, m_px
    mov x3, #1
    MSG setFragmentTexture_atIndex_
    mov x0, x25
    mov x2, #4                  // a triangle strip: four vertices an instance
    mov x3, #0
    mov x4, #4
    mov x5, x23
    MSG drawPrimitives_vertexStart_vertexCount_instanceCount_
3:  mov x0, x25
    MSG endEncoding
    mov x0, x27
    MSG commit
    mov x0, x27
    MSG waitUntilCompleted
    ldr x0, [sp, #32]
    bl _objc_autoreleasePoolPop
    LEAVE
    ret

// metal_surfaces_drop(): the window's surfaces are being made again (cocoa.s, a resize): the textures on
// the old ones go, and the surfaces with them
FN metal_surfaces_drop
    ENTER
    ADR x19, m_tsurf
    ADR x20, m_ttex
    mov x21, #0
1:  ldr x0, [x20, x21, lsl #3]
    str xzr, [x20, x21, lsl #3]
    str xzr, [x19, x21, lsl #3]
    cbz x0, 2f
    MSG release
2:  add x21, x21, #1
    cmp x21, #NTEX
    b.lo 1b
    LEAVE
    ret

// metal_surface_draw(x0 surface, w1 width, w2 height) -> w0 1 when the listed frame is in the surface
FN metal_surface_draw
    ENTER
    mov w20, w1
    mov w21, w2
    bl surf_tex
    cbz x0, 9f
    mov w1, w20
    mov w2, w21
    bl metal_draw
    mov w0, #1
9:  LEAVE
    ret

// gpu_backend_frame(pixels, w, h) -> 1 when the listed frame was drawn by the GPU and read back into
// pixels (w x h, 4 bytes each): a headless flint's frame (headless.s). Called from translated code
FN gpu_backend_frame
    STX x28, g_xsp
    ENTER
    mov x19, x0
    mov w20, w1
    mov w21, w2
    mov x22, #0
    bl metal_init
    cbz w0, 9f
    // a texture of the size, kept while the size is
    LDX x0, m_htex
    cbz x0, 1f
    LDW w9, m_hw
    LDW w10, m_hh
    cmp w9, w20
    ccmp w10, w21, #0, eq
    b.eq 2f
    MSG release
    STX xzr, m_htex
1:  STW w20, m_hw
    STW w21, m_hh
    CLS x0, MTLTextureDescriptor
    mov x2, #FMT_BGRA8
    mov x3, x20
    mov x4, x21
    mov x5, #0
    MSG texture2DDescriptorWithPixelFormat_width_height_mipmapped_
    mov x23, x0
    mov x2, #5
    MSG setUsage_
    LDX x0, m_dev
    mov x2, x23
    MSG newTextureWithDescriptor_
    STX x0, m_htex
    cbz x0, 9f
2:  LDX x0, m_htex
    mov w1, w20
    mov w2, w21
    bl metal_draw
    // its pixels: getBytes:bytesPerRow:fromRegion:mipmapLevel:, the region by reference
    sub sp, sp, #48
    stp xzr, xzr, [sp]
    str xzr, [sp, #16]
    mov x9, x20
    str x9, [sp, #24]
    mov x9, x21
    str x9, [sp, #32]
    mov x9, #1
    str x9, [sp, #40]
    LDX x0, m_htex
    mov x2, x19
    lsl x3, x20, #2
    mov x4, sp
    mov x5, #0
    MSG getBytes_bytesPerRow_fromRegion_mipmapLevel_
    add sp, sp, #48
    mov x22, #1
9:  mov x8, x22
    LEAVE
    XRET

.section __TEXT,__cstring,cstring_literals
n_vs: .asciz "vs"
n_fs: .asciz "fs"
shader_src:
    .ascii "#include <metal_stdlib>\n"
    .ascii "using namespace metal;\n"
    .ascii "struct Inst { short x0, y0, x1, y1; short cx0, cy0, cx1, cy1; uint color; ushort u, v; ushort kind; ushort radius; uint pad; };\n"
    .ascii "struct VOut { float4 pos [[position]]; float4 color [[flat]]; float4 box [[flat]]; float2 uv [[flat]]; uint kind [[flat]]; float radius [[flat]]; };\n"
    .ascii "vertex VOut vs(uint vid [[vertex_id]], uint iid [[instance_id]], const device Inst *insts [[buffer(0)]], constant float2 &vp [[buffer(1)]]) {\n"
    .ascii "  Inst i = insts[iid];\n"
    .ascii "  float2 unit = float2(float(vid & 1u), float(vid >> 1u));\n"
    .ascii "  float2 p0 = float2(float(i.x0), float(i.y0)), p1 = float2(float(i.x1), float(i.y1));\n"
    .ascii "  float2 p = clamp(mix(p0, p1, unit), float2(float(i.cx0), float(i.cy0)), float2(float(i.cx1), float(i.cy1)));\n"
    .ascii "  VOut o;\n"
    .ascii "  o.pos = float4(p.x / vp.x * 2.0 - 1.0, 1.0 - p.y / vp.y * 2.0, 0.0, 1.0);\n"
    .ascii "  uint c = i.color;\n"
    .ascii "  o.color = float4(float((c >> 16) & 255u), float((c >> 8) & 255u), float(c & 255u), float(c >> 24)) / 255.0;\n"
    .ascii "  o.box = float4(p0, p1);\n"
    .ascii "  o.uv = float2(float(i.u), float(i.v));\n"
    .ascii "  o.kind = uint(i.kind);\n"
    .ascii "  o.radius = float(i.radius);\n"
    .ascii "  return o;\n"
    .ascii "}\n"
    .ascii "fragment float4 fs(VOut in [[stage_in]], texture2d<float> masks [[texture(0)]], texture2d<float> images [[texture(1)]]) {\n"
    .ascii "  float2 l = in.pos.xy - in.box.xy;\n"
    .ascii "  float a = in.color.a;\n"
    .ascii "  if (in.kind == 1u) {\n"
    .ascii "    float r = in.radius;\n"
    .ascii "    float2 size = in.box.zw - in.box.xy;\n"
    .ascii "    float2 d = float2(0.0);\n"
    .ascii "    if (l.x < r) d.x = r - l.x; else if (l.x > size.x - r) d.x = l.x - (size.x - r);\n"
    .ascii "    if (l.y < r) d.y = r - l.y; else if (l.y > size.y - r) d.y = l.y - (size.y - r);\n"
    .ascii "    if (d.x > 0.0 && d.y > 0.0) a *= clamp(r + 0.5 - length(d), 0.0, 1.0);\n"
    .ascii "  } else if (in.kind == 3u) {\n"
    .ascii "    a *= masks.read(uint2(in.uv + floor(l))).r;\n"
    .ascii "  } else if (in.kind == 4u) {\n"
    .ascii "    return images.read(uint2(in.uv + floor(l)));\n"
    .ascii "  } else if (in.kind == 5u) {\n"
    .ascii "    return float4(images.read(uint2(in.uv + floor(l))).rgb, 1.0);\n"
    .ascii "  }\n"
    .ascii "  return float4(in.color.rgb * a, a);\n"
    .asciz "}\n"

.macro DEFSEL name, str
    .section __TEXT,__objc_methname,cstring_literals
Lsn_\name: .asciz "\str"
    .section __DATA,__objc_selrefs,literal_pointers,no_dead_strip
    .p2align 3
Ls_\name: .quad Lsn_\name
.endm
DEFSEL new, "new"
DEFSEL release, "release"
DEFSEL contents, "contents"
DEFSEL stringWithUTF8String_, "stringWithUTF8String:"
DEFSEL newCommandQueueWithMaxCommandBufferCount_, "newCommandQueueWithMaxCommandBufferCount:"
DEFSEL newLibraryWithSource_options_error_, "newLibraryWithSource:options:error:"
DEFSEL newFunctionWithName_, "newFunctionWithName:"
DEFSEL setVertexFunction_, "setVertexFunction:"
DEFSEL setFragmentFunction_, "setFragmentFunction:"
DEFSEL colorAttachments, "colorAttachments"
DEFSEL objectAtIndexedSubscript_, "objectAtIndexedSubscript:"
DEFSEL setPixelFormat_, "setPixelFormat:"
DEFSEL setBlendingEnabled_, "setBlendingEnabled:"
DEFSEL setSourceRGBBlendFactor_, "setSourceRGBBlendFactor:"
DEFSEL setDestinationRGBBlendFactor_, "setDestinationRGBBlendFactor:"
DEFSEL setSourceAlphaBlendFactor_, "setSourceAlphaBlendFactor:"
DEFSEL setDestinationAlphaBlendFactor_, "setDestinationAlphaBlendFactor:"
DEFSEL newRenderPipelineStateWithDescriptor_error_, "newRenderPipelineStateWithDescriptor:error:"
DEFSEL texture2DDescriptorWithPixelFormat_width_height_mipmapped_, "texture2DDescriptorWithPixelFormat:width:height:mipmapped:"
DEFSEL setUsage_, "setUsage:"
DEFSEL newTextureWithDescriptor_iosurface_plane_, "newTextureWithDescriptor:iosurface:plane:"
DEFSEL newTextureWithDescriptor_, "newTextureWithDescriptor:"
DEFSEL replaceRegion_mipmapLevel_withBytes_bytesPerRow_, "replaceRegion:mipmapLevel:withBytes:bytesPerRow:"
DEFSEL getBytes_bytesPerRow_fromRegion_mipmapLevel_, "getBytes:bytesPerRow:fromRegion:mipmapLevel:"
DEFSEL newBufferWithLength_options_, "newBufferWithLength:options:"
DEFSEL renderPassDescriptor, "renderPassDescriptor"
DEFSEL setTexture_, "setTexture:"
DEFSEL setLoadAction_, "setLoadAction:"
DEFSEL setStoreAction_, "setStoreAction:"
DEFSEL setClearColor_, "setClearColor:"
DEFSEL commandBuffer, "commandBuffer"
DEFSEL renderCommandEncoderWithDescriptor_, "renderCommandEncoderWithDescriptor:"
DEFSEL setRenderPipelineState_, "setRenderPipelineState:"
DEFSEL setVertexBuffer_offset_atIndex_, "setVertexBuffer:offset:atIndex:"
DEFSEL setVertexBytes_length_atIndex_, "setVertexBytes:length:atIndex:"
DEFSEL setFragmentTexture_atIndex_, "setFragmentTexture:atIndex:"
DEFSEL drawPrimitives_vertexStart_vertexCount_instanceCount_, "drawPrimitives:vertexStart:vertexCount:instanceCount:"
DEFSEL endEncoding, "endEncoding"
DEFSEL commit, "commit"
DEFSEL waitUntilCompleted, "waitUntilCompleted"

.macro DEFCLS name
    .section __DATA,__objc_classrefs,regular,no_dead_strip
    .p2align 3
Lc_\name: .quad _OBJC_CLASS_$_\name
.endm
DEFCLS NSString
DEFCLS MTLRenderPipelineDescriptor
DEFCLS MTLTextureDescriptor
DEFCLS MTLRenderPassDescriptor

.section __DATA,__data
.p2align 3
m_dev: .quad 0
m_queue: .quad 0
m_pipe: .quad 0
m_ibuf: .quad 0                 // the instances as the shaders read them
m_icap: .quad 0
m_a8: .quad 0, 0                // the masks' texture and its height
m_px: .quad 0, 0                // the images'
m_tsurf: .quad 0, 0, 0, 0       // surfaces and the textures on them
m_ttex: .quad 0, 0, 0, 0
m_htex: .quad 0                 // a headless flint's frame
m_tnext: .long 0
m_state: .long 0                // 1 ready, 2 no GPU
m_hw: .long 0
m_hh: .long 0
