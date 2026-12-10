# FlootyLayout - Font metrics
#
# The only font information the layout engine needs. FlootyLayout is
# deliberately decoupled from any font renderer: the caller measures
# their font (monospace advance, line height, ascender — all in world
# units) and builds a `FontMetrics`. The 2D layout engine then wraps
# text and lays out panels without knowing what drew the glyphs.

struct FontMetrics
    advance::Float32     # monospace advance per character (world units)
    lineHeight::Float32  # baseline-to-baseline distance (world units)
    ascent::Float32      # ascender height above the baseline (world units)
end

function FontMetrics(; advance::Real, lineHeight::Real, ascent::Real)
    return FontMetrics(Float32(advance), Float32(lineHeight), Float32(ascent))
end
