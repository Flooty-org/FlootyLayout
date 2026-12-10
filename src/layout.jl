# FlootyLayout - 2D arrangement (Blender-like)
#
# Panels are the UI primitive; they dock into columns/rows/stacks over
# the 3D viewport. All geometry is world units (Y-down), pure CPU — the
# caller renders the resulting rects.

abstract type Arrangement end

# Vertical stack: panels fill the column width, keep their height, and
# dock from the top (Blender's header/panel stacking).
struct Column <: Arrangement
    panels::Vector{Panel}
    spacing::Float32
    padding::Float32
end
Column(panels::Vector{Panel}; spacing::Real=0.0f0, padding::Real=0.0f0) =
    Column(panels, Float32(spacing), Float32(padding))

# Horizontal strip: panels fill the row height, keep their width.
struct Row <: Arrangement
    panels::Vector{Panel}
    spacing::Float32
    padding::Float32
end
Row(panels::Vector{Panel}; spacing::Real=0.0f0, padding::Real=0.0f0) =
    Row(panels, Float32(spacing), Float32(padding))

# Overlay: all panels share the region origin (floating panels / popovers).
struct Stack <: Arrangement
    panels::Vector{Panel}
end

# Position the panels inside the region (x, y, w, h) in world units
# (Y-down). Column: panels fill the width, stack from the top. Row:
# panels fill the height, lay out left-to-right. Stack: all panels at
# the region origin (caller sets z-order for the draw order).
function layoutPanels!(col::Column, x::Real, y::Real, w::Real, h::Real)
    contentW = Float32(w) - 2 * col.padding
    cy = Float32(y) + col.padding
    for p in col.panels
        p.x = Float32(x) + col.padding
        p.y = cy
        p.w = contentW
        cy += p.h + col.spacing
    end
    return col
end

function layoutPanels!(row::Row, x::Real, y::Real, w::Real, h::Real)
    contentH = Float32(h) - 2 * row.padding
    cx = Float32(x) + row.padding
    for p in row.panels
        p.x = cx
        p.y = Float32(y) + row.padding
        p.h = contentH
        cx += p.w + row.spacing
    end
    return row
end

function layoutPanels!(st::Stack, x::Real, y::Real, w::Real, h::Real)
    for p in st.panels
        p.x = Float32(x)
        p.y = Float32(y)
    end
    return st
end

# Blender-like area split: divide the region into two at `frac` along
# `axis` (:h = vertical divider → left/right; :v = horizontal divider →
# top/bottom). Returns ((x,y,w,h), (x,y,w,h)) for the two sub-regions.
function splitRegion(x::Real, y::Real, w::Real, h::Real, frac::Real, axis::Symbol)
    f = clamp(Float32(frac), 0.05f0, 0.95f0)
    if axis === :h
        return ((Float32(x), Float32(y), Float32(w) * f, Float32(h)),
                (Float32(x) + Float32(w) * f, Float32(y), Float32(w) * (1 - f), Float32(h)))
    else
        return ((Float32(x), Float32(y), Float32(w), Float32(h) * f),
                (Float32(x), Float32(y) + Float32(h) * f, Float32(w), Float32(h) * (1 - f)))
    end
end
