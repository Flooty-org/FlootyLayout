# FlootyLayout - 3D depth ordering of panes
#
# Each interaction with the LLM agent (user message + agent response)
# becomes a pane in a receding arc: the newest interaction sits nearest
# the camera (z = 0), older ones recede (z < 0). `depthOrder` gives the
# painter's-algorithm render order (farthest first) so nearer panes draw
# over farther ones.
mutable struct Pane3D
    x::Float32
    y::Float32
    z::Float32
    w::Float32
    h::Float32
    color::NTuple{4, Float32}
    label::String
    text::String
end

function Pane3D(; x::Real=0.0f0, y::Real=0.0f0, z::Real=0.0f0,
                w::Real=1.0f0, h::Real=0.5f0,
                color::NTuple{4, Float32}=(0.2f0, 0.3f0, 0.5f0, 1.0f0),
                label::String="", text::String="")
    return Pane3D(Float32(x), Float32(y), Float32(z), Float32(w), Float32(h),
                  color, label, text)
end

# Z depth of interaction `i` of `n` (1-based; `n` = newest). The newest
# interaction is at z = 0; each older one recedes by `depthStep`.
function interactionDepth(i::Int, n::Int; depthStep::Float32=0.55f0)::Float32
    return -(n - i) * depthStep
end

# Layout the panes in a receding arc: X spreads them (sin + parity
# offset), Y stacks them in rows, Z recedes older interactions. The
# newest pane (last in the vector) is nearest the camera.
function layoutPaneArc!(panes::Vector{Pane3D}; spread::Float32=0.3f0,
                         rowH::Float32=0.62f0, depthStep::Float32=0.55f0,
                         rows::Int=3)
    n = length(panes)
    for (i, p) in enumerate(panes)
        p.z = interactionDepth(i, n; depthStep=depthStep)
        p.x = Float32(sin(i)) * spread + (i % 2 == 0 ? spread : -spread) * 0.5f0
        p.y = -((i - 1) % rows) * rowH
    end
    return panes
end

# Painter's-algorithm render order: farthest (most negative z) first.
function depthOrder(panes::Vector{Pane3D})::Vector{Int}
    return sortperm(panes, by=p -> p.z)
end

# Bring interaction `i` to the front: re-stack so it is nearest the
# camera (z = 0) and every other pane recedes behind it.
function bringToFront!(panes::Vector{Pane3D}, i::Int; depthStep::Float32=0.55f0)
    n = length(panes)
    (1 <= i <= n) || return panes
    order = [j for j in 1:n if j != i]
    push!(order, i)
    for (k, j) in enumerate(order)
        panes[j].z = -(n - k) * depthStep
    end
    return panes
end

# Depth fade: alpha for a pane at `z` (0 = nearest → 1.0; receding panes
# fade toward `floor`). Mirrors the app's depth_alpha behaviour.
function alphaAtDepth(z::Float32; floor::Float32=0.28f0, fade::Float32=0.35f0)::Float32
    return clamp(1.0f0 - (0.0f0 - z) * fade, floor, 1.0f0)
end
