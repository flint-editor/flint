# flint on Windows: the GPU draws the frames (Direct3D 11)
#
# gpu.s lists a frame's drawing as instances; this draws the list into the window's swap chain with one
# instanced call, four vertices an instance, the shaders below (the same arithmetic as metal.s's) working
# out each pixel from the instance. d3d11.dll and d3dcompiler_47.dll are loaded when the GPU is first
# asked for, not imported: a Windows without them, or without a level 11 GPU, keeps drawing on the CPU
# (window.s). Nothing here reads a frame back, so a frame a script wants a screenshot of is drawn on the
# CPU.
#
#   d3d_init(hwnd) -> 1 when frames can be drawn into that window by the GPU
#   d3d_frame(w, h) -> 1 when the frame gpu.s listed was drawn and shown, 0 when the GPU failed
.include "win.inc"

.equ PK_buf, 0                  # gpu.s's PK_*
.equ PK_used, 20
.equ PK_w, 28
.equ FMT_R8, 61
.equ FMT_BGRA8, 87

# a method of a COM object: the object in rcx, its other arguments as an API's
.macro COM index
    mov rax, [rcx]
    call [rax + 8 * \index]
.endm

.bss
.p2align 3
d_create: .quad 0               # D3D11CreateDeviceAndSwapChain
d_compile: .quad 0              # D3DCompile
d_dev: .quad 0
d_ctx: .quad 0
d_swap: .quad 0
d_rtv: .quad 0                  # the swap chain's buffer as a target, for d_w x d_h
d_vs: .quad 0
d_ps: .quad 0
d_blend: .quad 0
d_rast: .quad 0
d_cb: .quad 0                   # the viewport's size, for the vertex shader
d_ibuf: .quad 0                 # the instances
d_isrv: .quad 0
d_icap: .quad 0                 #   bytes it holds
d_a8: .quad 0, 0, 0             # the masks' texture, its view, its height
d_px: .quad 0, 0, 0             # the images'
d_w: .long 0
d_h: .long 0
d_state: .long 0                # 1 ready, 2 no GPU

.section .rdata, "dr"
.Ld3d11: .asciz "d3d11.dll"
.Lcreate: .asciz "D3D11CreateDeviceAndSwapChain"
.Lcompiler: .asciz "d3dcompiler_47.dll"
.Lcompile: .asciz "D3DCompile"
.Lvs: .asciz "vs"
.Lps: .asciz "ps"
.Lvs_5: .asciz "vs_5_0"
.Lps_5: .asciz "ps_5_0"
.p2align 3
.Liid_tex: .long 0x6f15aaf2     # ID3D11Texture2D
    .short 0xd208, 0x4e89
    .byte 0x9a, 0xb4, 0x48, 0x95, 0x35, 0xd3, 0x4f, 0x9c
.Lclear: .float 0, 0, 0, 1
.Lshader:
    .ascii "struct Inst { uint p0, p1, c0, c1, color, uv, kr, pad; };\n"
    .ascii "StructuredBuffer<Inst> insts : register(t0);\n"
    .ascii "Texture2D<float> masks : register(t1);\n"
    .ascii "Texture2D<float4> images : register(t2);\n"
    .ascii "cbuffer C : register(b0) { float2 vp; float2 unused; };\n"
    .ascii "struct VOut { float4 pos : SV_Position; nointerpolation float4 color : COLOR0; nointerpolation float4 box : TEXCOORD0; nointerpolation float2 uv : TEXCOORD1; nointerpolation uint kind : TEXCOORD2; nointerpolation float radius : TEXCOORD3; };\n"
    .ascii "float2 pair(uint v) { return float2(float(int(v << 16) >> 16), float(int(v) >> 16)); }\n"
    .ascii "VOut vs(uint vid : SV_VertexID, uint iid : SV_InstanceID) {\n"
    .ascii "  Inst i = insts[iid];\n"
    .ascii "  float2 unit = float2(float(vid & 1u), float(vid >> 1u));\n"
    .ascii "  float2 p0 = pair(i.p0), p1 = pair(i.p1);\n"
    .ascii "  float2 p = clamp(lerp(p0, p1, unit), pair(i.c0), pair(i.c1));\n"
    .ascii "  VOut o;\n"
    .ascii "  o.pos = float4(p.x / vp.x * 2.0 - 1.0, 1.0 - p.y / vp.y * 2.0, 0.0, 1.0);\n"
    .ascii "  uint c = i.color;\n"
    .ascii "  o.color = float4(float((c >> 16) & 255u), float((c >> 8) & 255u), float(c & 255u), float(c >> 24)) / 255.0;\n"
    .ascii "  o.box = float4(p0, p1);\n"
    .ascii "  o.uv = float2(float(i.uv & 65535u), float(i.uv >> 16));\n"
    .ascii "  o.kind = i.kr & 65535u;\n"
    .ascii "  o.radius = float(i.kr >> 16);\n"
    .ascii "  return o;\n"
    .ascii "}\n"
    .ascii "float4 ps(VOut i) : SV_Target {\n"
    .ascii "  float2 l = i.pos.xy - i.box.xy;\n"
    .ascii "  float a = i.color.a;\n"
    .ascii "  if (i.kind == 1u) {\n"
    .ascii "    float r = i.radius;\n"
    .ascii "    float2 size = i.box.zw - i.box.xy;\n"
    .ascii "    float2 d = float2(0.0, 0.0);\n"
    .ascii "    if (l.x < r) d.x = r - l.x; else if (l.x > size.x - r) d.x = l.x - (size.x - r);\n"
    .ascii "    if (l.y < r) d.y = r - l.y; else if (l.y > size.y - r) d.y = l.y - (size.y - r);\n"
    .ascii "    if (d.x > 0.0 && d.y > 0.0) a *= clamp(r + 0.5 - length(d), 0.0, 1.0);\n"
    .ascii "  } else if (i.kind == 3u) {\n"
    .ascii "    a *= masks.Load(int3(int2(i.uv + floor(l)), 0));\n"
    .ascii "  } else if (i.kind == 4u) {\n"
    .ascii "    return images.Load(int3(int2(i.uv + floor(l)), 0));\n"
    .ascii "  } else if (i.kind == 5u) {\n"
    .ascii "    return float4(images.Load(int3(int2(i.uv + floor(l)), 0)).rgb, 1.0);\n"
    .ascii "  }\n"
    .ascii "  return float4(i.color.rgb * a, a);\n"
    .ascii "}\n"
.Lshader_end:
.equ SHADER_LEN, .Lshader_end - .Lshader

.text

# FN d3d_init(hwnd) -> eax 1 when the GPU can draw that window's frames; tried once
FN d3d_init
    PROLOGUE 400
    mov eax, [rip + d_state]
    test eax, eax
    jnz 8f
    mov r12, rdi
    mov dword ptr [rip + d_state], 2
    lea rcx, [rip + .Ld3d11]
    API LoadLibraryA
    test rax, rax
    jz 7f
    mov rcx, rax
    lea rdx, [rip + .Lcreate]
    API GetProcAddress
    test rax, rax
    jz 7f
    mov [rip + d_create], rax
    lea rcx, [rip + .Lcompiler]
    API LoadLibraryA
    test rax, rax
    jz 7f
    mov rcx, rax
    lea rdx, [rip + .Lcompile]
    API GetProcAddress
    test rax, rax
    jz 7f
    mov [rip + d_compile], rax
    # the device, its context and a swap chain on the window: one buffer the window's size, BGRA
    lea rdi, [rsp + 112]        # DXGI_SWAP_CHAIN_DESC
    xor esi, esi
    mov edx, 272
    call memset
    mov dword ptr [rsp + 112 + 16], FMT_BGRA8
    mov dword ptr [rsp + 112 + 28], 1           # samples
    mov dword ptr [rsp + 112 + 36], 0x20        # drawn into
    mov dword ptr [rsp + 112 + 40], 1           # buffers
    mov [rsp + 112 + 48], r12
    mov dword ptr [rsp + 112 + 56], 1           # windowed
    xor ecx, ecx
    mov edx, 1                  # the hardware
    xor r8d, r8d
    xor r9d, r9d
    mov qword ptr [rsp + 32], 0
    mov qword ptr [rsp + 40], 0
    mov qword ptr [rsp + 48], 7 # D3D11_SDK_VERSION
    lea rax, [rsp + 112]
    mov [rsp + 56], rax
    lea rax, [rip + d_swap]
    mov [rsp + 64], rax
    lea rax, [rip + d_dev]
    mov [rsp + 72], rax
    mov qword ptr [rsp + 80], 0
    lea rax, [rip + d_ctx]
    mov [rsp + 88], rax
    call [rip + d_create]
    test eax, eax
    js 7f
    # the two shaders
    lea rdi, [rip + .Lvs]
    lea rsi, [rip + .Lvs_5]
    call compile
    test rax, rax
    jz 7f
    mov rbx, rax
    mov rcx, rbx
    COM 3                       # GetBufferPointer
    mov r13, rax
    mov rcx, rbx
    COM 4                       # GetBufferSize
    mov r8, rax
    mov rcx, [rip + d_dev]
    mov rdx, r13
    xor r9d, r9d
    lea rax, [rip + d_vs]
    mov [rsp + 32], rax
    COM 12                      # CreateVertexShader
    mov r14d, eax
    mov rcx, rbx
    COM 2                       # Release
    test r14d, r14d
    js 7f
    lea rdi, [rip + .Lps]
    lea rsi, [rip + .Lps_5]
    call compile
    test rax, rax
    jz 7f
    mov rbx, rax
    mov rcx, rbx
    COM 3
    mov r13, rax
    mov rcx, rbx
    COM 4
    mov r8, rax
    mov rcx, [rip + d_dev]
    mov rdx, r13
    xor r9d, r9d
    lea rax, [rip + d_ps]
    mov [rsp + 32], rax
    COM 15                      # CreatePixelShader
    mov r14d, eax
    mov rcx, rbx
    COM 2
    test r14d, r14d
    js 7f
    # what is drawn is premultiplied: color + what is there * (1 - alpha)
    lea rdi, [rsp + 112]        # D3D11_BLEND_DESC
    xor esi, esi
    mov edx, 272
    call memset
    mov dword ptr [rsp + 112 + 8], 1            # blending
    mov dword ptr [rsp + 112 + 12], 2           # the color: one
    mov dword ptr [rsp + 112 + 16], 6           # what is there: 1 - alpha
    mov dword ptr [rsp + 112 + 20], 1           # added
    mov dword ptr [rsp + 112 + 24], 2
    mov dword ptr [rsp + 112 + 28], 6
    mov dword ptr [rsp + 112 + 32], 1
    mov byte ptr [rsp + 112 + 36], 15
    mov rcx, [rip + d_dev]
    lea rdx, [rsp + 112]
    lea r8, [rip + d_blend]
    COM 20                      # CreateBlendState
    test eax, eax
    js 7f
    lea rdi, [rsp + 112]        # D3D11_RASTERIZER_DESC: filled, both faces
    xor esi, esi
    mov edx, 48
    call memset
    mov dword ptr [rsp + 112], 3
    mov dword ptr [rsp + 112 + 4], 1
    mov dword ptr [rsp + 112 + 24], 1
    mov rcx, [rip + d_dev]
    lea rdx, [rsp + 112]
    lea r8, [rip + d_rast]
    COM 22                      # CreateRasterizerState
    test eax, eax
    js 7f
    lea rdi, [rsp + 112]        # D3D11_BUFFER_DESC: 16 bytes of constants
    xor esi, esi
    mov edx, 24
    call memset
    mov dword ptr [rsp + 112], 16
    mov dword ptr [rsp + 112 + 8], 4
    mov rcx, [rip + d_dev]
    lea rdx, [rsp + 112]
    xor r8d, r8d
    lea r9, [rip + d_cb]
    COM 3                       # CreateBuffer
    test eax, eax
    js 7f
    mov dword ptr [rip + d_state], 1
7:  mov eax, [rip + d_state]
8:  cmp eax, 1
    sete al
    movzx eax, al
    EPILOGUE

# compile(entry, target) -> rax the blob of that shader, 0 when it does not compile
compile:
    PROLOGUE 112
    mov qword ptr [rsp + 96], 0
    lea rcx, [rip + .Lshader]
    mov edx, SHADER_LEN
    xor r8d, r8d
    xor r9d, r9d
    mov qword ptr [rsp + 32], 0
    mov [rsp + 40], rdi
    mov [rsp + 48], rsi
    mov qword ptr [rsp + 56], 0
    mov qword ptr [rsp + 64], 0
    lea rax, [rsp + 96]
    mov [rsp + 72], rax
    mov qword ptr [rsp + 80], 0
    call [rip + d_compile]
    test eax, eax
    mov rax, [rsp + 96]
    jns 9f
    xor eax, eax
9:  EPILOGUE

# release(slot): the COM object in the slot goes and the slot is 0
release:
    PROLOGUE 32
    mov rcx, [rdi]
    mov qword ptr [rdi], 0
    test rcx, rcx
    jz 9f
    COM 2
9:  EPILOGUE

# target(w, h) -> eax 1 with d_rtv the swap chain's buffer at that size
target:
    PROLOGUE 64
    mov r12d, edi
    mov r13d, esi
    cmp qword ptr [rip + d_rtv], 0
    je 1f
    cmp r12d, [rip + d_w]
    jne 1f
    cmp r13d, [rip + d_h]
    je 8f
1:  mov rcx, [rip + d_ctx]      # nothing holds the buffer while it is resized
    xor edx, edx
    xor r8d, r8d
    xor r9d, r9d
    COM 33                      # OMSetRenderTargets
    lea rdi, [rip + d_rtv]
    call release
    mov rcx, [rip + d_swap]
    xor edx, edx
    mov r8d, r12d
    mov r9d, r13d
    mov qword ptr [rsp + 32], 0
    mov qword ptr [rsp + 40], 0
    COM 13                      # ResizeBuffers
    test eax, eax
    js 7f
    mov qword ptr [rsp + 48], 0
    mov rcx, [rip + d_swap]
    xor edx, edx
    lea r8, [rip + .Liid_tex]
    lea r9, [rsp + 48]
    COM 9                       # GetBuffer
    test eax, eax
    js 7f
    mov rcx, [rip + d_dev]
    mov rdx, [rsp + 48]
    xor r8d, r8d
    lea r9, [rip + d_rtv]
    COM 9                       # CreateRenderTargetView
    mov ebx, eax
    lea rdi, [rsp + 48]
    call release
    test ebx, ebx
    js 7f
    mov [rip + d_w], r12d
    mov [rip + d_h], r13d
8:  mov eax, 1
    EPILOGUE
7:  xor eax, eax
    EPILOGUE

# atlas(slot: texture, view, height; PK*, format) -> eax 1 with the slot's texture holding the PK's used
#   rows (made again, taller, when it is too short)
atlas:
    PROLOGUE 144
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14d, [r12 + PK_used]
    cmp qword ptr [rbx], 0
    je 1f
    cmp r14d, [rbx + 16]
    jbe 3f
1:  lea rdi, [rbx + 8]
    call release
    mov rdi, rbx
    call release
    mov r15d, 256
2:  cmp r15d, r14d
    jae 2f
    shl r15d, 1
    jmp 2b
2:  mov [rbx + 16], r15d
    lea rdi, [rsp + 64]         # D3D11_TEXTURE2D_DESC
    xor esi, esi
    mov edx, 48
    call memset
    mov eax, [r12 + PK_w]
    mov [rsp + 64], eax
    mov [rsp + 64 + 4], r15d
    mov dword ptr [rsp + 64 + 8], 1
    mov dword ptr [rsp + 64 + 12], 1
    mov [rsp + 64 + 16], r13d
    mov dword ptr [rsp + 64 + 20], 1
    mov dword ptr [rsp + 64 + 32], 8            # read by shaders
    mov rcx, [rip + d_dev]
    lea rdx, [rsp + 64]
    xor r8d, r8d
    mov r9, rbx
    COM 5                       # CreateTexture2D
    test eax, eax
    js 7f
    mov rcx, [rip + d_dev]
    mov rdx, [rbx]
    xor r8d, r8d
    lea r9, [rbx + 8]
    COM 7                       # CreateShaderResourceView
    test eax, eax
    js 7f
3:  test r14d, r14d
    jz 8f
    mov dword ptr [rsp + 64], 0 # D3D11_BOX: the used rows
    mov dword ptr [rsp + 64 + 4], 0
    mov dword ptr [rsp + 64 + 8], 0
    mov eax, [r12 + PK_w]
    mov [rsp + 64 + 12], eax
    mov [rsp + 64 + 16], r14d
    mov dword ptr [rsp + 64 + 20], 1
    mov rcx, [rip + d_ctx]
    mov rdx, [rbx]
    xor r8d, r8d
    lea r9, [rsp + 64]
    mov rax, [r12 + PK_buf]
    mov [rsp + 32], rax
    mov eax, [r12 + PK_w]
    cmp r13d, FMT_R8
    je 4f
    shl eax, 2
4:  mov [rsp + 40], rax
    mov qword ptr [rsp + 48], 0
    COM 48                      # UpdateSubresource
8:  mov eax, 1
    EPILOGUE
7:  xor eax, eax
    EPILOGUE

# instances() -> eax 1 with d_ibuf holding the frame's instances
instances:
    PROLOGUE 112
    mov r12, [rip + g_gpu_inst + VEC_len]
    shl r12, 5
    cmp r12, [rip + d_icap]
    jbe 2f
    lea rdi, [rip + d_isrv]
    call release
    lea rdi, [rip + d_ibuf]
    call release
    lea r13, [r12 + r12]
    mov eax, 1 << 20
    cmp r13, rax
    cmovb r13, rax
    mov qword ptr [rip + d_icap], 0
    lea rdi, [rsp + 64]         # D3D11_BUFFER_DESC: written every frame, read by the vertex shader
    xor esi, esi
    mov edx, 48
    call memset
    mov [rsp + 64], r13d
    mov dword ptr [rsp + 64 + 4], 2
    mov dword ptr [rsp + 64 + 8], 8
    mov dword ptr [rsp + 64 + 12], 0x10000
    mov dword ptr [rsp + 64 + 16], 0x40         # structures
    mov dword ptr [rsp + 64 + 20], 32
    mov rcx, [rip + d_dev]
    lea rdx, [rsp + 64]
    xor r8d, r8d
    lea r9, [rip + d_ibuf]
    COM 3                       # CreateBuffer
    test eax, eax
    js 7f
    mov dword ptr [rsp + 64], 0 # D3D11_SHADER_RESOURCE_VIEW_DESC: all of the buffer
    mov dword ptr [rsp + 64 + 4], 1
    mov dword ptr [rsp + 64 + 8], 0
    mov rax, r13
    shr rax, 5
    mov [rsp + 64 + 12], eax
    mov rcx, [rip + d_dev]
    mov rdx, [rip + d_ibuf]
    lea r8, [rsp + 64]
    lea r9, [rip + d_isrv]
    COM 7
    test eax, eax
    js 7f
    mov [rip + d_icap], r13
2:  test r12, r12
    jz 8f
    mov rcx, [rip + d_ctx]
    mov rdx, [rip + d_ibuf]
    xor r8d, r8d
    mov r9d, 4                  # the old contents go
    mov qword ptr [rsp + 32], 0
    lea rax, [rsp + 64]
    mov [rsp + 40], rax
    COM 14                      # Map
    test eax, eax
    js 7f
    mov rdi, [rsp + 64]
    mov rsi, [rip + g_gpu_inst + VEC_ptr]
    mov rdx, r12
    call memcpy
    mov rcx, [rip + d_ctx]
    mov rdx, [rip + d_ibuf]
    xor r8d, r8d
    COM 15                      # Unmap
8:  mov eax, 1
    EPILOGUE
7:  xor eax, eax
    EPILOGUE

# FN d3d_frame(w, h) -> eax 1 when the frame gpu.s listed is in the window
FN d3d_frame
    PROLOGUE 112
    mov r12d, edi
    mov r13d, esi
    call target
    test eax, eax
    jz 7f
    call instances
    test eax, eax
    jz 7f
    lea rdi, [rip + d_a8]
    lea rsi, [rip + g_gpu_a8]
    mov edx, FMT_R8
    call atlas
    test eax, eax
    jz 7f
    lea rdi, [rip + d_px]
    lea rsi, [rip + g_gpu_px]
    mov edx, FMT_BGRA8
    call atlas
    test eax, eax
    jz 7f
    mov rbx, [rip + d_ctx]
    # the viewport's size, to the vertex shader and to the rasterizer
    cvtsi2ss xmm0, r12d
    cvtsi2ss xmm1, r13d
    mov qword ptr [rsp + 64], 0
    mov qword ptr [rsp + 72], 0
    mov qword ptr [rsp + 80], 0
    movss [rsp + 64], xmm0
    movss [rsp + 68], xmm1
    mov rcx, rbx
    mov rdx, [rip + d_cb]
    xor r8d, r8d
    xor r9d, r9d
    lea rax, [rsp + 64]
    mov [rsp + 32], rax
    mov qword ptr [rsp + 40], 0
    mov qword ptr [rsp + 48], 0
    COM 48                      # UpdateSubresource
    cvtsi2ss xmm0, r12d
    cvtsi2ss xmm1, r13d
    mov qword ptr [rsp + 64], 0 # D3D11_VIEWPORT: 0, 0, w, h, depth 0 to 1
    movss [rsp + 72], xmm0
    movss [rsp + 76], xmm1
    mov dword ptr [rsp + 80], 0
    mov dword ptr [rsp + 84], 0x3f800000
    mov rcx, rbx
    mov edx, 1
    lea r8, [rsp + 64]
    COM 44                      # RSSetViewports
    mov rcx, rbx
    mov edx, 1
    lea r8, [rip + d_rtv]
    xor r9d, r9d
    COM 33                      # OMSetRenderTargets
    mov rcx, rbx
    mov rdx, [rip + d_rtv]
    lea r8, [rip + .Lclear]
    COM 50                      # ClearRenderTargetView
    cmp qword ptr [rip + g_gpu_inst + VEC_len], 0
    je 5f
    mov rcx, rbx
    mov rdx, [rip + d_blend]
    xor r8d, r8d
    mov r9d, -1
    COM 35                      # OMSetBlendState
    mov rcx, rbx
    mov rdx, [rip + d_rast]
    COM 43                      # RSSetState
    mov rcx, rbx
    mov edx, 5                  # a triangle strip
    COM 24                      # IASetPrimitiveTopology
    mov rcx, rbx
    mov rdx, [rip + d_vs]
    xor r8d, r8d
    xor r9d, r9d
    COM 11                      # VSSetShader
    mov rcx, rbx
    mov rdx, [rip + d_ps]
    xor r8d, r8d
    xor r9d, r9d
    COM 9                       # PSSetShader
    mov rcx, rbx
    xor edx, edx
    mov r8d, 1
    lea r9, [rip + d_cb]
    COM 7                       # VSSetConstantBuffers
    mov rcx, rbx
    xor edx, edx
    mov r8d, 1
    lea r9, [rip + d_isrv]
    COM 25                      # VSSetShaderResources
    mov rax, [rip + d_a8 + 8]   # the masks at 1, the images at 2
    mov [rsp + 64], rax
    mov rax, [rip + d_px + 8]
    mov [rsp + 72], rax
    mov rcx, rbx
    mov edx, 1
    mov r8d, 2
    lea r9, [rsp + 64]
    COM 8                       # PSSetShaderResources
    mov rcx, rbx
    mov edx, 4                  # four vertices an instance
    mov r8, [rip + g_gpu_inst + VEC_len]
    xor r9d, r9d
    mov qword ptr [rsp + 32], 0
    COM 21                      # DrawInstanced
5:  mov rcx, [rip + d_swap]
    xor edx, edx
    xor r8d, r8d
    COM 8                       # Present
    test eax, eax
    js 7f
    mov eax, 1
    EPILOGUE
7:  xor eax, eax
    EPILOGUE
