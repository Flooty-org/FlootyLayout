# FlootyLayout
#
# A 2D layout engine for the Flooty native UI, designed for Blender-like
# 2D UI on top of a 3D scene:
#
#   * `Panel` — the UI primitive: a rounded-rect container with
#     font-metric word wrap, padding, and a scroll bar on overflow.
#   * `Column` / `Row` / `Stack` — Blender-like arrangements that dock
#     panels over the 3D viewport.
#   * `Pane3D` — 3D depth ordering of panes for LLM-agent interactions:
#     each interaction recedes in Z, the newest nearest the camera.
#
# The engine is pure CPU geometry in world units (Y-down). It is
# deliberately decoupled from any renderer: the caller measures their
# font into a `FontMetrics` and renders the resulting rects/text blocks
# with whatever pipeline they use (WGPUgfx + WGPUFontRenderer, etc.).

module FlootyLayout

using TextWrap

export FontMetrics,
       Panel,
       wrapText, layoutPanel!, scrollPanel!, visibleTextBlocks,
       panelScissor, containsPanel,
       Arrangement, Column, Row, Stack, layoutPanels!, splitRegion,
       Pane3D, interactionDepth, layoutPaneArc!, depthOrder,
       bringToFront!, alphaAtDepth,
       AbstractSessionLayout, SessionPanel, SessionLayout,
       CHAT_LAYOUT, TERMINAL_LAYOUT, BROWSER_LAYOUT,
       layoutForSessionKind, layoutForSession, layoutPanels,
       workspaceVisible, terminalVisible

include("metrics.jl")
include("panel.jl")
include("layout.jl")
include("depth.jl")
include("session_layout.jl")

end # module FlootyLayout
