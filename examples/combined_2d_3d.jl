# FlootyLayout example — Blender-like 2D UI on top of a 3D scene.
#
#   * 3D scene: axis + rotating cube (the axisCombo pattern) — the
#     viewport content is live 3D behind the UI.
#   * 2D UI: FlootyLayout panels (Column / Row / Stack arrangements) —
#     glass quads with wrapped text, docked over the viewport.
#   * 3D panes: LLM-agent interaction panes in a receding arc
#     (FlootyLayout.Pane3D + layoutPaneArc! + depthOrder) — the newest
#     interaction sits nearest the camera, older ones recede and fade.
#
# Run:  julia --project=examples examples/combined_2d_3d.jl

using WGPUCore
using WGPUCanvas
using WGPUgfx
using WGPUFontRenderer
using FlootyLayout
using GLFW
using GLFW: WindowShouldClose, PollEvents
using LinearAlgebra

WGPUCore.SetLogLevel(WGPUCore.WGPULogLevel_Off)

const WS = 0.001f0          # world scale: 1 world unit = 1000 px
const WINDOW_W = 1600
const WINDOW_H = 900
const FONT_WORLD_SIZE = 0.014f0
const FONT_PATH = joinpath(pkgdir(WGPUgfx), "assets", "JuliaMono", "JuliaMono-Medium.ttf")

# ═══════════════════════════════════════════════════════════════════════
# Glass panel quad (custom RenderableUI)
# ═══════════════════════════════════════════════════════════════════════
# A screen-space rounded rect with a semi-transparent fill and a bright
# rim on the inside edge — the "liquid glass" look without a backdrop
# grab: the 3D scene shows through the transparency. Premultiplied output
# (the RenderableUI pipeline blends One, OneMinusSrcAlpha).
#
# Uniform layout (48 floats, column-major, matches UIPanel):
#     position[0] = (x, y, w, h)                 # screen-space rect
#     position[1] = (win_w, win_h, z_offset, corner_radius)
#     position[2] = (rim_width, fill.r, fill.g, fill.b)
#     position[3] = (fill.a, rim.r, rim.g, rim.b)
const GLASS_PANEL_SHADER = """
struct GlassPanelUniform {
    viewMatrix: mat4x4<f32>,
    projMatrix: mat4x4<f32>,
    position: mat4x4<f32>,
};
@group(0) @binding(0) var<uniform> GlassPanel0: GlassPanelUniform;

struct VertexInput {
    @location(0) position: vec4<f32>,
    @location(1) color: vec4<f32>,
};
struct VertexOutput {
    @builtin(position) position: vec4<f32>,
    @location(0) color: vec4<f32>,
    @location(1) uv: vec2<f32>,
};

@vertex
fn vs_main(input: VertexInput) -> VertexOutput {
    var output: VertexOutput;
    let x = GlassPanel0.position[0][0];
    let y = GlassPanel0.position[0][1];
    let w = GlassPanel0.position[0][2];
    let h = GlassPanel0.position[0][3];
    let win_w = GlassPanel0.position[1][0];
    let win_h = GlassPanel0.position[1][1];
    let z_off = GlassPanel0.position[1][2];
    // Screen-space (top-left origin) -> NDC.
    let ndc_x = (x + (input.position.x * 0.5 + 0.5) * w) / win_w * 2.0 - 1.0;
    let ndc_y = 1.0 - (y + (1.0 - (input.position.y * 0.5 + 0.5)) * h) / win_h * 2.0;
    output.position = vec4<f32>(ndc_x, ndc_y, z_off, 1.0);
    output.color = input.color;
    output.uv = vec2<f32>(input.position.x * 0.5 + 0.5, 1.0 - (input.position.y * 0.5 + 0.5));
    return output;
}

@fragment
fn fs_main(input: VertexOutput) -> @location(0) vec4<f32> {
    let w = GlassPanel0.position[0][2];
    let h = GlassPanel0.position[0][3];
    let corner_radius = GlassPanel0.position[1][3];
    let rim_width = GlassPanel0.position[2][0];
    let fill_color = vec4<f32>(
        GlassPanel0.position[2][1],
        GlassPanel0.position[2][2],
        GlassPanel0.position[2][3],
        GlassPanel0.position[3][0]);
    let rim_color = vec4<f32>(
        GlassPanel0.position[3][1],
        GlassPanel0.position[3][2],
        GlassPanel0.position[3][3],
        1.0);

    // Pixel position within the quad (top-left origin, y-down).
    let px = input.uv.x * w;
    let py = input.uv.y * h;

    // Rounded-rectangle SDF (Zed "The Videogame" / Inigo Quilez).
    let half = vec2<f32>(w, h) * 0.5;
    let center = vec2<f32>(px, py) - half;
    let q = abs(center) - (half - vec2<f32>(corner_radius));
    let d = length(max(q, vec2<f32>(0.0))) - corner_radius;

    // Antialiased coverage of the rounded rect (edge ~1.5px).
    let aa = 1.5;
    let inside = 1.0 - smoothstep(0.0, aa, d);

    // Rim: a bright band just INSIDE the rounded edge (fresnel-ish).
    let rim_mask = select(0.0,
        (1.0 - smoothstep(0.0, aa, -d - rim_width)) * inside,
        rim_width > 0.0);

    let color = mix(fill_color, rim_color, rim_mask);
    let alpha = mix(fill_color.a, rim_color.a, rim_mask) * inside;

    // Premultiplied alpha: the RenderableUI pipeline blends with
    // (One, OneMinusSrcAlpha), so color must be scaled by alpha.
    return vec4<f32>(color.rgb * alpha, alpha);
}
"""

mutable struct GlassPanel <: WGPUgfx.RenderableUI
    gpuDevice; topology; vertexData; colorData; indexData; uvData
    uniformData; uniformBuffer; indexBuffer; vertexBuffer
    textureData; texture; textureView; sampler
    pipelineLayouts; renderPipelines; cshaders; shaderCode
    time::Float32; size::WGPUgfx.Vec2{Float32}; mouse::WGPUgfx.Vec4{Float32}

    component::WGPUgfx.UIComponent
    fill_color::NTuple{4,Float32}
    rim_color::NTuple{4,Float32}
    rim_width::Float32
    corner_radius::Float32
    window_width::Float32
    window_height::Float32
end

function GlassPanel(id::String;
                    x=0.0f0, y=0.0f0, width=200.0f0, height=100.0f0,
                    fill_color=(0.10f0, 0.12f0, 0.18f0, 0.55f0),
                    rim_color=(0.55f0, 0.75f0, 0.95f0, 0.5f0),
                    rim_width=1.5f0, corner_radius=12.0f0,
                    window_width=800.0f0, window_height=600.0f0,
                    z_order=0, z_offset=0.0f0)
    comp = WGPUgfx.UIComponent(id; x, y, width, height,
                               z_order=z_order, z_offset=z_offset)
    quad = GlassPanel(
        nothing, "TriangleList", nothing, nothing, nothing, nothing,
        nothing, nothing, nothing, nothing,
        nothing, nothing, nothing, nothing,
        Dict(), Dict(), Dict(), GLASS_PANEL_SHADER,
        0.0f0, WGPUgfx.Vec2{Float32}(window_width, window_height),
        WGPUgfx.Vec4{Float32}(0, 0, 0, 0),
        comp, fill_color, rim_color, rim_width, corner_radius,
        window_width, window_height,
    )
    # Reuse the exact unit-quad vertex data from `defaultQuad`/`UIPanel`.
    quad.vertexData = cat([[1,-1,0,1],[1,1,0,1],[-1,-1,0,1],
                           [-1,-1,0,1],[1,1,0,1],[-1,1,0,1]]..., dims=2) .|> Float32
    quad.colorData = repeat(reshape(Float32[fill_color...], 4, 1), 1, 6)
    quad.indexData = UInt32[0, 1, 2, 3, 4, 5]
    quad.uvData = cat([[1,0],[1,1],[0,0],[0,0],[1,1],[0,1]]..., dims=2) .|> Float32
    quad.uniformData = WGPUgfx.computeUniformData(quad)
    return quad
end

# Pack the style fields into the free slots of the `position` matrix
# (indices 40-48) so the standard 48-float RenderableUI buffer carries
# everything the shader needs.
function WGPUgfx.computeUniformData(quad::GlassPanel)
    comp = quad.component
    uniformData = zeros(Float32, 48)
    # view matrix (identity)
    uniformData[1] = 1.0f0; uniformData[6] = 1.0f0
    uniformData[11] = 1.0f0; uniformData[16] = 1.0f0
    # proj matrix (identity)
    uniformData[17] = 1.0f0; uniformData[22] = 1.0f0
    uniformData[27] = 1.0f0; uniformData[32] = 1.0f0
    # position matrix
    uniformData[33] = comp.x
    uniformData[34] = comp.y
    uniformData[35] = comp.width
    uniformData[36] = comp.height
    uniformData[37] = quad.window_width
    uniformData[38] = quad.window_height
    uniformData[39] = comp.z_offset
    # style (free slots)
    uniformData[40] = quad.corner_radius
    uniformData[41] = quad.rim_width
    uniformData[42] = quad.fill_color[1]
    uniformData[43] = quad.fill_color[2]
    uniformData[44] = quad.fill_color[3]
    uniformData[45] = quad.fill_color[4]
    uniformData[46] = quad.rim_color[1]
    uniformData[47] = quad.rim_color[2]
    uniformData[48] = quad.rim_color[3]
    return uniformData
end

# ═══════════════════════════════════════════════════════════════════════
# App
# ═══════════════════════════════════════════════════════════════════════
mutable struct DemoApp
    scene
    renderer
    camera
    font_renderer
    cube_wo
    panels::Vector{FlootyLayout.Panel}
    glass_quads::Vector{GlassPanel}
    panes3d::Vector{FlootyLayout.Pane3D}
    pane_quads::Vector{Any}
    start_time::Float64
    text_keepalive::Any
end
DemoApp() = DemoApp(nothing, nothing, nothing, nothing, nothing,
                    FlootyLayout.Panel[], GlassPanel[], FlootyLayout.Pane3D[],
                    Any[], 0.0, nothing)

# Font metrics from the WGPUFontRenderer font (duck-typed: glyphs, emSize,
# worldSize, face). FlootyLayout itself only needs the three numbers.
function font_metrics(fr)
    font = fr.font
    glyph = get(font.glyphs, UInt32('M'), font.glyphs[UInt32(0)])
    advance = Float32(glyph.advance) / font.emSize * font.worldSize
    faceRec = font.face |> unsafe_load
    lineHeight = Float32(faceRec.height) / font.emSize * font.worldSize
    ascent = Float32(faceRec.ascender) / font.emSize * font.worldSize
    return FlootyLayout.FontMetrics(advance=advance, lineHeight=lineHeight,
                                    ascent=ascent)
end

# Orthographic projection with WHITE text color (the stock
# `setOrthoUniforms` uses gray 0.3 — too dim for dark glass panels).
function setWhiteOrthoUniforms(renderer::FontRenderer; worldScale=WS)
    w = renderer.windowWidth
    h = renderer.windowHeight
    left = 0.0f0
    right = w * worldScale
    bottom = 0.0f0
    top = h * worldScale
    near = -1.0f0
    far = 1.0f0

    view = (
        2.0f0 / (right - left), 0.0f0, 0.0f0, 0.0f0,
        0.0f0, -2.0f0 / (top - bottom), 0.0f0, 0.0f0,
        0.0f0, 0.0f0, 1.0f0 / (far - near), 0.0f0,
        -(right + left) / (right - left), (top + bottom) / (top - bottom), -near / (far - near), 1.0f0
    )
    identity = (
        1.0f0, 0.0f0, 0.0f0, 0.0f0,
        0.0f0, 1.0f0, 0.0f0, 0.0f0,
        0.0f0, 0.0f0, 1.0f0, 0.0f0,
        0.0f0, 0.0f0, 0.0f0, 1.0f0
    )

    uniforms = FontUniforms(
        (1.0f0, 1.0f0, 1.0f0, 1.0f0),
        identity, view, identity,
        1.0f0, 1, 0, 0
    )
    uniformBytes = Vector{UInt8}(undef, sizeof(FontUniforms))
    ptr = Ptr{FontUniforms}(pointer(uniformBytes))
    unsafe_store!(ptr, uniforms)

    if renderer.uniformBuffer !== nothing
        WGPUCore.writeBuffer(renderer.queue, renderer.uniformBuffer, uniformBytes)
    end
end

function init_app(app::DemoApp)
    scene = WGPUgfx.Scene((WINDOW_W, WINDOW_H))
    app.scene = scene
    renderer = WGPUgfx.getRenderer(scene)
    app.renderer = renderer
    camera = WGPUgfx.defaultCamera(eye=[0.0, 0.0, 3.5] .|> Float32)
    app.camera = camera
    camSys = WGPUgfx.CameraSystem()
    WGPUgfx.addCamera!(camSys, camera)   # sets camera.id = 1
    scene.cameraSystem = camSys
    # ── 3D scene: axis + rotating cube ──
    axis = WGPUgfx.defaultAxis(; len=2.0)
    WGPUgfx.addObject!(renderer, axis)
    cube = WGPUgfx.defaultWGPUMesh("$(pkgdir(WGPUgfx))/assets/cube.obj";
        color=[0.3, 0.4, 0.5, 0.6], swapMatrix=WGPUgfx.BLENDER_TO_WGPU)
    cube_wo = WGPUgfx.WorldObject(cube,
        WGPUgfx.RenderType(WGPUgfx.VISIBLE | WGPUgfx.SURFACE),
        nothing, nothing, nothing, nothing)
    WGPUgfx.addObject!(renderer, cube_wo)
    app.cube_wo = cube_wo

    # ── Font renderer (needed for the panel text metrics) ──
    fr = WGPUFontRenderer.createFontRenderer(scene.gpuDevice, scene.gpuDevice.queue)
    fr.windowWidth = Float32(WINDOW_W)
    fr.windowHeight = Float32(WINDOW_H)
    fmt = WGPUCore.getPreferredFormat(scene.canvas)
    WGPUFontRenderer.initializeRenderer(fr, fmt)
    WGPUFontRenderer.loadFont(fr, FONT_PATH,
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 .,;:!?()[]{}\"'-`—…/_\\|<>=+*#@~";
        worldSize=FONT_WORLD_SIZE)
    WGPUFontRenderer.setOrthoUniforms(fr; worldScale=WS)
    WGPUFontRenderer.createGPUBuffers(fr)
    WGPUFontRenderer.createBindGroup(fr)
    app.font_renderer = fr
    metrics = font_metrics(fr)

    # ── 2D UI: FlootyLayout panels → glass quads ──
    # Left sidebar: a Column of three panels (Blender-style docked stack).
    sidebar = [
        FlootyLayout.Panel(0.0f0, 0.0f0, 0.30f0, 0.20f0;
            padding=0.015f0, cornerRadius=0.012f0,
            text="FlootyLayout — a 2D layout engine for Blender-like UI on top of a 3D scene."),
        FlootyLayout.Panel(0.0f0, 0.0f0, 0.30f0, 0.25f0;
            padding=0.015f0, cornerRadius=0.012f0,
            text="Panels are the UI primitive: text wraps to the content box, respects padding, and toggles a scroll bar on overflow."),
        FlootyLayout.Panel(0.0f0, 0.0f0, 0.30f0, 0.15f0;
            padding=0.015f0, cornerRadius=0.012f0,
            text="The 3D scene rotates behind the UI — the panes recede in Z as the conversation grows."),
    ]
    col = FlootyLayout.Column(sidebar; spacing=0.01f0, padding=0.01f0)
    FlootyLayout.layoutPanels!(col, 0.01f0, 0.01f0, 0.32f0, 0.88f0)

    # Bottom status strip: a Row of two panels.
    status = [
        FlootyLayout.Panel(0.0f0, 0.0f0, 0.5f0, 0.05f0;
            padding=0.008f0, cornerRadius=0.008f0,
            text="3D scene: axis + cube (rotating)"),
        FlootyLayout.Panel(0.0f0, 0.0f0, 0.5f0, 0.05f0;
            padding=0.008f0, cornerRadius=0.008f0,
            text="2D UI: FlootyLayout panels"),
    ]
    row = FlootyLayout.Row(status; spacing=0.01f0, padding=0.0f0)
    FlootyLayout.layoutPanels!(row, 0.35f0, 0.84f0, 1.24f0, 0.05f0)

    # Floating panel (Stack arrangement) top-right.
    floating = FlootyLayout.Panel(0.0f0, 0.0f0, 0.28f0, 0.12f0;
        padding=0.012f0, cornerRadius=0.01f0,
        text="Floating panel — Stack arrangement. The 3D panes behind it recede with each agent interaction.")
    st = FlootyLayout.Stack([floating])
    FlootyLayout.layoutPanels!(st, 1.30f0, 0.02f0, 0.28f0, 0.12f0)

    all_panels = [sidebar; status; [floating]]
    for p in all_panels
        FlootyLayout.layoutPanel!(p, metrics)
    end
    app.panels = all_panels

    # Glass quads for each panel (world → px).
    for p in all_panels
        gq = GlassPanel("panel_$(length(app.glass_quads))";
            x=p.x / WS, y=p.y / WS, width=p.w / WS, height=p.h / WS,
            corner_radius=p.cornerRadius / WS,
            fill_color=(0.10f0, 0.12f0, 0.18f0, 0.55f0),
            rim_color=(0.55f0, 0.75f0, 0.95f0, 0.5f0),
            rim_width=1.5f0,
            window_width=Float32(WINDOW_W), window_height=Float32(WINDOW_H))
        WGPUgfx.addObject!(renderer, gq)
        push!(app.glass_quads, gq)
    end

    # ── 3D panes: LLM-agent interaction arc ──
    interactions = [
        ("You",    "What is the layout engine here?"),
        ("Flooty", "FlootyLayout — a 2D layout engine for Blender-like UI on top of a 3D scene."),
        ("You",    "Can you work on the FlootyLayout package?"),
        ("Flooty", "Done — panels, arrangements, and 3D depth ordering for agent interactions."),
    ]
    colors = [(0.20f0, 0.50f0, 0.95f0, 1.0f0), (0.10f0, 0.80f0, 0.80f0, 1.0f0),
              (0.20f0, 0.50f0, 0.95f0, 1.0f0), (0.10f0, 0.80f0, 0.80f0, 1.0f0)]
    panes3d = [FlootyLayout.Pane3D(w=1.1f0, h=0.55f0, color=colors[i],
                                   label=interactions[i][1], text=interactions[i][2])
               for i in 1:length(interactions)]
    FlootyLayout.layoutPaneArc!(panes3d)
    app.panes3d = panes3d

    # GPU quads for the panes (farthest first → painter's order). Each is
    # an XY plane facing −Z (camera), baked position/scale (proven pattern
    # from the app's `_ensure_3d_quads!`).
    for idx in FlootyLayout.depthOrder(panes3d)
        p = panes3d[idx]
        pl = WGPUgfx.defaultPlane(; width=1, height=1,
            color=[Float64(p.color[1]), Float64(p.color[2]), Float64(p.color[3]), 1.0])
        vd = pl.vertexData
        for j in 1:size(vd, 2)
            y_orig = vd[2, j]; z_orig = vd[3, j]
            vd[2, j] = z_orig
            vd[3, j] = -y_orig
        end
        pl.normalData .= 0.0f0
        pl.normalData[3, :] .= -1.0f0
        for j in 1:size(vd, 2)
            vd[1, j] = vd[1, j] * (p.w / 2) + p.x
            vd[2, j] = vd[2, j] * (p.h / 2) + p.y
            vd[3, j] = vd[3, j] + p.z
        end
        wo = WGPUgfx.WorldObject(pl,
            WGPUgfx.RenderType(WGPUgfx.VISIBLE | WGPUgfx.SURFACE),
            nothing, nothing, nothing, nothing)
        WGPUgfx.addObject!(renderer, wo)
        push!(app.pane_quads, wo)
    end

    app.start_time = time()
    return app
end

# ── Text ──────────────────────────────────────────────────────────────
# 2D panel text (ortho) + 3D pane text (camera view/proj, depth-ordered).
function render_text!(app::DemoApp, pass)
    fr = app.font_renderer
    fr.pipeline === nothing && return
    # Keep every GPU buffer the font renderer re-creates per draw alive
    # until the frame is submitted (dropped buffers can be destroyed by GC
    # while the GPU still references them in the pending draw).
    keepalive = Any[]
    setWhiteOrthoUniforms(fr; worldScale=WS)
    # 2D UI text: ortho projection, panel text blocks in world units.
    for p in app.panels
        for (text, x, y) in FlootyLayout.visibleTextBlocks(p)
            WGPUFontRenderer.setPosition(fr, text, x, y)
            push!(keepalive, fr.vertexBuffer)
            WGPUFontRenderer.renderText(fr, pass)
        end
    end

    # 3D pane text: world space under the camera, farthest first so nearer
    # panes draw over farther ones (painter's algorithm on top of the
    # depth-tested quads). Each pane draw uses its OWN uniform buffer (the
    # renderer's single buffer is shared with the 2D text above).
    cam = app.camera
    viewMat = Tuple(WGPUgfx.lookAtRightHanded(cam).linear)
    projMat = Tuple(WGPUgfx.perspectiveMatrix(cam).linear)
    for idx in FlootyLayout.depthOrder(app.panes3d)
        p = app.panes3d[idx]
        a = FlootyLayout.alphaAtDepth(p.z)
        _draw_pane_text!(fr, pass, viewMat, projMat, p, a, keepalive)
    end
    app.text_keepalive = keepalive
    return nothing
end

# Pane text model matrix: translate to the pane center, Y-flip (text is
# generated Y-up; the pane is Y-down in world space).
function _pane_text_model(p::FlootyLayout.Pane3D)
    M = Matrix{Float32}(undef, 4, 4)
    M[:, 1] = [1.0f0, 0.0f0, 0.0f0, 0.0f0]
    M[:, 2] = [0.0f0, -1.0f0, 0.0f0, 0.0f0]
    M[:, 3] = [0.0f0, 0.0f0, 1.0f0, 0.0f0]
    M[:, 4] = [p.x, p.y, p.z, 1.0f0]
    return M
end
function _draw_pane_text!(fr, pass, viewMat, projMat, p::FlootyLayout.Pane3D,
                          alpha::Float32, keepalive::Vector{Any})
    body = first(split(p.text, '\n'))
    WGPUFontRenderer.generateVertexData(fr, p.label * "  " * body, 0.0f0, 0.0f0)
    WGPUFontRenderer.createGPUBuffers(fr)
    model = Tuple(_pane_text_model(p))
    rgba = (p.color[1], p.color[2], p.color[3], alpha)
    uniforms = WGPUFontRenderer.FontUniforms(
        rgba, projMat, viewMat, model,
        1.0f0, UInt32(1), UInt32(0), UInt32(0))
    ub = Vector{UInt8}(undef, sizeof(WGPUFontRenderer.FontUniforms))
    ptr = Ptr{WGPUFontRenderer.FontUniforms}(pointer(ub))
    unsafe_store!(ptr, uniforms)
    # The font renderer has ONE uniform buffer shared by every draw, and a
    # queue write before the submit wins for all of them — so 2D-ortho and
    # 3D-world text cannot share it in one frame. Give the pane text its own
    # uniform buffer + bind group (same layout; only binding 2 is swapped).
    paneBuffer = WGPUCore.createBufferWithData(fr.device, "Pane Uniform Buffer",
                                               ub, ["Uniform", "CopyDst"])[1]
    entries = [
        WGPUCore.GPUBuffer => [:binding => 0, :buffer => fr.glyphBuffer,
                               :offset => 0, :size => fr.glyphBuffer.size],
        WGPUCore.GPUBuffer => [:binding => 1, :buffer => fr.curveBuffer,
                               :offset => 0, :size => fr.curveBuffer.size],
        WGPUCore.GPUBuffer => [:binding => 2, :buffer => paneBuffer,
                               :offset => 0, :size => paneBuffer.size],
    ]
    paneBG = WGPUCore.createBindGroup("Pane Font Bind Group", fr.device,
                                      fr.bindGroupLayout,
                                      WGPUCore.makeBindGroupEntryList(entries))
    push!(keepalive, paneBuffer)
    oldBG = fr.bindGroup
    fr.bindGroup = paneBG
    WGPUFontRenderer.renderText(fr, pass)
    fr.bindGroup = oldBG
    return nothing
end

# ── Frame ─────────────────────────────────────────────────────────────
function render_frame(app::DemoApp)
    r = app.renderer
    # Rotate the cube (the 3D scene is live behind the 2D UI).
    t = time() - app.start_time
    θ = Float32(t * 0.6)
    ca = cos(θ); sa = sin(θ)
    M = Matrix{Float32}(undef, 4, 4)
    M[:, 1] = [ca, 0.0f0, sa, 0.0f0]
    M[:, 2] = [0.0f0, 1.0f0, 0.0f0, 0.0f0]
    M[:, 3] = [-sa, 0.0f0, ca, 0.0f0]
    M[:, 4] = [0.0f0, 0.0f0, 0.0f0, 1.0f0]
    app.cube_wo.uniformData = M

    WGPUgfx.init(r)
    WGPUgfx.render(r)
    render_text!(app, r.renderPass)
    WGPUgfx.deinit(r)
    return nothing
end

function run_demo()
    app = DemoApp()
    init_app(app)
    try
        while !WindowShouldClose(app.scene.canvas.windowRef[])
            render_frame(app)
            PollEvents()
        end
    finally
        WGPUCore.destroyWindow(app.scene.canvas)
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    run_demo()
end
