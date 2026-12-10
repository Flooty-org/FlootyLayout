# FlootyLayout - Panel primitive (2D layout engine core)
#
# A rounded-rect container in world units (Y-down). `text` is wrapped to
# the panel's content box (width minus padding), respects padding on all
# sides, and toggles a scroll bar when the wrapped text is taller than
# the content box. Pure CPU geometry — the caller renders the resulting
# rects and text blocks.

# ── Word wrap ─────────────────────────────────────────────────────────
# Wrap `text` to `maxWidth` (world units) using the font's monospace
# advance. TextWrap does the word-boundary work (hyphens, long words,
# whitespace); the width is converted from display columns to world units
# via the per-character advance.
function wrapText(metrics::FontMetrics, text::String, maxWidth::Float32)::Vector{String}
    maxChars = max(1, floor(Int, maxWidth / max(metrics.advance, 0.000001f0)))
    wrapped = TextWrap.wrap(text; width=maxChars, break_long_words=true)
    return split(wrapped, '\n')
end

# ── Panel ─────────────────────────────────────────────────────────────
mutable struct Panel
    x::Float32
    y::Float32
    w::Float32
    h::Float32
    padding::Float32
    cornerRadius::Float32
    text::String
    lines::Vector{String}
    lineHeight::Float32
    ascent::Float32
    scrollOffset::Float32
    scrollable::Bool
    contentHeight::Float32
    maxScroll::Float32
end

function Panel(x::Real, y::Real, w::Real, h::Real;
               padding::Real=0.02f0, cornerRadius::Real=0.03f0, text::String="")
    return Panel(Float32(x), Float32(y), Float32(w), Float32(h),
                 Float32(padding), Float32(cornerRadius), text, String[],
                 0.0f0, 0.0f0, 0.0f0, false, 0.0f0, 0.0f0)
end

# Wrap the panel's text and compute the scroll state.
function layoutPanel!(panel::Panel, metrics::FontMetrics)
    contentW = panel.w - 2 * panel.padding
    contentH = panel.h - 2 * panel.padding
    panel.lines = wrapText(metrics, panel.text, contentW)
    panel.lineHeight = metrics.lineHeight
    panel.ascent = metrics.ascent
    panel.contentHeight = length(panel.lines) * panel.lineHeight
    panel.scrollable = panel.contentHeight > contentH
    panel.maxScroll = max(0.0f0, panel.contentHeight - contentH)
    panel.scrollOffset = clamp(panel.scrollOffset, 0.0f0, panel.maxScroll)
    return panel
end

# Scroll by `delta` world units (positive = down), clamped to [0, maxScroll].
function scrollPanel!(panel::Panel, delta::Float32)
    panel.scrollOffset = clamp(panel.scrollOffset + delta, 0.0f0, panel.maxScroll)
    return panel
end

# The visible text as (text, x, y) blocks in world units (Y-down). The
# caller clips to the content box (scissor) so partial lines are cut.
function visibleTextBlocks(panel::Panel)::Vector{Tuple{String, Float32, Float32}}
    blocks = Tuple{String, Float32, Float32}[]
    isempty(panel.lines) && return blocks
    firstLine = clamp(floor(Int, panel.scrollOffset / max(panel.lineHeight, 0.000001f0)) + 1,
                      1, length(panel.lines))
    y = panel.y + panel.padding + panel.ascent - panel.scrollOffset + (firstLine - 1) * panel.lineHeight
    for i in firstLine:length(panel.lines)
        push!(blocks, (panel.lines[i], panel.x + panel.padding, y))
        y += panel.lineHeight
    end
    return blocks
end

# The panel's content box in PHYSICAL pixels (for the scissor rect).
function panelScissor(panel::Panel, logicalSize, fbSize; worldScale::Float32=0.001f0)::NTuple{4, Int}
    sx = fbSize[1] / logicalSize[1]
    sy = fbSize[2] / logicalSize[2]
    x = round(Int, (panel.x + panel.padding) / worldScale * sx)
    y = round(Int, (panel.y + panel.padding) / worldScale * sy)
    w = round(Int, (panel.w - 2 * panel.padding) / worldScale * sx)
    h = round(Int, (panel.h - 2 * panel.padding) / worldScale * sy)
    # Clamp to the framebuffer: the scissor must be contained in the
    # render target (the surface can be a different size than the GLFW
    # framebuffer during a resize).
    x = clamp(x, 0, fbSize[1] - 1)
    y = clamp(y, 0, fbSize[2] - 1)
    w = clamp(w, 0, fbSize[1] - x)
    h = clamp(h, 0, fbSize[2] - y)
    return (x, y, w, h)
end

# Does the panel contain the point (world units)?
function containsPanel(panel::Panel, wx::Float32, wy::Float32)::Bool
    return wx >= panel.x && wx <= panel.x + panel.w && wy >= panel.y && wy <= panel.y + panel.h
end
