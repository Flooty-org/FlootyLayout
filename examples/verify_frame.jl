# One-frame render + framebuffer readback verification for the
# combined_2d_3d example. Renders a single frame into an offscreen
# texture (the surface texture lacks COPY_SRC), copies it to a CPU
# buffer, and reports sampled pixel colors so we can confirm the 3D
# scene, the glass panels, and the text all drew.
#
# Run:  julia --project=examples examples/verify_frame.jl

using WGPUCore
using WGPUCanvas
using WGPUgfx
using WGPUFontRenderer
using FlootyLayout
using GLFW
using LinearAlgebra

include("combined_2d_3d.jl")

app = DemoApp()
init_app(app)
r = app.renderer
WGPUgfx.init(r)

# ── Offscreen render target ──
# The surface texture lacks COPY_SRC, so render the frame into an
# offscreen texture (RENDER_ATTACHMENT | COPY_SRC) and read that back.
# The pass begun by init targets the surface; end it, swap the color
# attachment to the offscreen view, and begin a fresh pass.
w, h = r.presentContext.physicalSize
offscreen = WGPUCore.createTexture(r.scene.gpuDevice, "offscreen",
    (w, h, 1), 1, 1, WGPUCore.WGPUTextureDimension_2D, r.renderTextureFormat,
    WGPUCore.WGPUTextureUsage(
        Int(WGPUCore.getEnum(WGPUCore.WGPUTextureUsage, "RenderAttachment")) |
        Int(WGPUCore.getEnum(WGPUCore.WGPUTextureUsage, "CopySrc"))))
offscreenView = WGPUCore.createView(offscreen)
WGPUCore.endEncoder(r.renderPass)
rpo = r.renderPassOptions
att = rpo[1][2][1][2][1][2]
for (i, pr) in enumerate(att)
    pr.first == :view && (att[i] = :view => offscreenView)
end
r.renderPass = WGPUCore.beginRenderPass(r.cmdEncoder, rpo |> Ref;
                                        label="OFFSCREEN PASS")

WGPUgfx.render(r)
render_text!(app, r.renderPass)
WGPUCore.endEncoder(r.renderPass)

# ── Readback ──
bytesPerRow = (w * 4 + 255) ÷ 256 * 256
buf = WGPUCore.createBuffer("readback", r.scene.gpuDevice, h * bytesPerRow,
                            ["CopyDst", "MapRead"], false)
WGPUCore.copyTextureToBuffer(r.cmdEncoder,
    Dict{Symbol, Any}(:texture => offscreen),
    Dict{Symbol, Any}(:buffer => buf,
        :layout => Dict{Symbol, Any}(:offset => 0, :bytesPerRow => bytesPerRow,
                                     :rowsPerImage => h)),
    Dict{Symbol, Int64}(:width => w, :height => h, :depthOrArrayLayers => 1))
WGPUCore.submit(r.scene.gpuDevice.queue, [WGPUCore.finish(r.cmdEncoder)])
data = WGPUCore.mapRead(buf)

function px(x::Int, y::Int)
    i = y * bytesPerRow + x * 4 + 1
    # The surface format is BGRA8Unorm on macOS — swap R and B.
    return (Int(data[i+2]), Int(data[i+1]), Int(data[i]), Int(data[i+3]))
end

println("framebuffer: $(w)x$(h)")
sx = w / WINDOW_W
sy = h / WINDOW_H
samples = [
    ("3D scene center (cube)",      round(Int, 0.50 * WINDOW_W * sx), round(Int, 0.50 * WINDOW_H * sy)),
    ("3D scene left (axis/space)",  round(Int, 0.15 * WINDOW_W * sx), round(Int, 0.50 * WINDOW_H * sy)),
    ("sidebar panel 1 (glass)",     round(Int, 0.10 * WINDOW_W * sx), round(Int, 0.10 * WINDOW_H * sy)),
    ("sidebar panel 2 (glass)",     round(Int, 0.10 * WINDOW_W * sx), round(Int, 0.30 * WINDOW_H * sy)),
    ("floating panel (glass)",      round(Int, 0.90 * WINDOW_W * sx), round(Int, 0.10 * WINDOW_H * sy)),
    ("status strip (glass)",        round(Int, 0.50 * WINDOW_W * sx), round(Int, 0.90 * WINDOW_H * sy)),
    ("3D pane 1 (interaction arc)", round(Int, 0.55 * WINDOW_W * sx), round(Int, 0.45 * WINDOW_H * sy)),
]
# Text pixels: scan a horizontal band inside sidebar panel 1 for any
# bright (white-ish) pixel — the wrapped text. (Wrapped in a function so
# the loop counter is not soft-scope shadowed at top level.)
function count_bright_text()
    panel1 = app.panels[1]
    x0 = round(Int, (panel1.x + panel1.padding) / WS * sx)
    x1 = round(Int, (panel1.x + panel1.w - panel1.padding) / WS * sx)
    y0 = round(Int, (panel1.y + panel1.padding) / WS * sy)
    y1 = round(Int, (panel1.y + panel1.h - panel1.padding) / WS * sy)
    bright = 0
    for yy in y0:4:y1, xx in x0:4:x1
        c = px(xx, yy)
        if max(c[1], c[2], c[3]) > 200
            bright += 1
        end
    end
    return bright
end
println("bright text pixels in sidebar panel 1: ", count_bright_text())

# 3D pane text: the newest pane (index 4, z=0) is nearest the camera and
# its label/body draw in the pane's cyan color near the screen center.
function count_pane_text()
    n = 0
    for yy in 0:2:1798, xx in 0:2:3198
        c = px(xx, yy)
        # cyan-ish: high G and B, low R (pane 4 color 0.1,0.8,0.8)
        if c[2] > 150 && c[3] > 150 && c[1] < 80
            n += 1
        end
    end
    return n
end
println("cyan pane-text pixels (newest interaction): ", count_pane_text())

WGPUCore.destroyWindow(app.scene.canvas)
