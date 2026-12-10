using Test
using FlootyLayout

@testset "FlootyLayout" begin

    @testset "wrapText" begin
        m = FontMetrics(advance=0.0084f0, lineHeight=0.017f0, ascent=0.013f0)
        lines = wrapText(m, "hello world", 0.1f0)
        @test lines isa Vector{String}
        @test !isempty(lines)
        # long word breaks across lines
        lines2 = wrapText(m, "supercalifragilisticexpialidocious", 0.05f0)
        @test length(lines2) > 1
        # empty text -> single empty line
        @test wrapText(m, "", 0.1f0) == [""]
    end

    @testset "Panel layout + scroll" begin
        m = FontMetrics(advance=0.0084f0, lineHeight=0.017f0, ascent=0.013f0)
        long = "The quick brown fox jumps over the lazy dog. " ^ 12
        p = Panel(0.0f0, 0.0f0, 0.5f0, 0.2f0;
                  padding=0.02f0, text=long)
        layoutPanel!(p, m)
        @test p.scrollable
        @test p.maxScroll > 0
        @test p.scrollOffset == 0
        scrollPanel!(p, 100.0f0)
        @test p.scrollOffset == p.maxScroll
        scrollPanel!(p, -100.0f0)
        @test p.scrollOffset == 0
        blocks = visibleTextBlocks(p)
        @test !isempty(blocks)
        @test containsPanel(p, 0.25f0, 0.1f0)
        @test !containsPanel(p, 0.6f0, 0.1f0)
        # short text -> not scrollable
        q = Panel(0.0f0, 0.0f0, 0.5f0, 0.2f0; text="hi")
        layoutPanel!(q, m)
        @test !q.scrollable
        @test q.maxScroll == 0
    end

    @testset "panelScissor clamps to framebuffer" begin
        m = FontMetrics(advance=0.0084f0, lineHeight=0.017f0, ascent=0.013f0)
        p = Panel(-0.1f0, -0.1f0, 0.5f0, 0.2f0)
        layoutPanel!(p, m)
        s = panelScissor(p, (1600, 900), (3200, 1800))
        @test s[1] >= 0 && s[2] >= 0
        @test s[1] + s[3] <= 3200
        @test s[2] + s[4] <= 1800
    end

    @testset "Column / Row / Stack" begin
        m = FontMetrics(advance=0.0084f0, lineHeight=0.017f0, ascent=0.013f0)
        a = Panel(0, 0, 0.4f0, 0.1f0; text="A")
        b = Panel(0, 0, 0.4f0, 0.2f0; text="B")
        col = Column([a, b]; spacing=0.02f0, padding=0.01f0)
        layoutPanels!(col, 0.0f0, 0.0f0, 0.5f0, 0.5f0)
        @test a.x == 0.01f0
        @test a.y == 0.01f0
        @test b.y ≈ a.y + a.h + 0.02f0
        # Row: fill height, keep width, lay out left-to-right
        c = Panel(0, 0, 0.2f0, 0.1f0; text="C")
        d = Panel(0, 0, 0.3f0, 0.1f0; text="D")
        row = Row([c, d]; spacing=0.01f0, padding=0.0f0)
        layoutPanels!(row, 0.0f0, 0.0f0, 0.6f0, 0.2f0)
        @test d.x ≈ c.x + c.w + 0.01f0
        @test c.h == 0.2f0
        # Stack: all panels at the region origin
        e = Panel(0, 0, 0.1f0, 0.1f0; text="E")
        f = Panel(0, 0, 0.2f0, 0.2f0; text="F")
        st = Stack([e, f])
        layoutPanels!(st, 0.3f0, 0.4f0, 0.5f0, 0.5f0)
        @test e.x == 0.3f0 && e.y == 0.4f0
        @test f.x == 0.3f0 && f.y == 0.4f0
    end

    @testset "splitRegion" begin
        (l, r) = splitRegion(0.0f0, 0.0f0, 1.0f0, 1.0f0, 0.5f0, :h)
        @test l[3] ≈ 0.5f0 && r[1] ≈ 0.5f0
        (t, b) = splitRegion(0.0f0, 0.0f0, 1.0f0, 1.0f0, 0.25f0, :v)
        @test t[4] ≈ 0.25f0 && b[2] ≈ 0.25f0
        # frac clamped to [0.05, 0.95]
        (l2, r2) = splitRegion(0.0f0, 0.0f0, 1.0f0, 1.0f0, 0.0f0, :h)
        @test l2[3] ≈ 0.05f0
    end

    @testset "3D depth ordering" begin
        panes = [Pane3D(label="p$i", text="t$i") for i in 1:4]
        layoutPaneArc!(panes)
        # newest (index 4) nearest the camera, older recede
        @test panes[4].z == 0.0f0
        @test panes[1].z < panes[2].z < panes[3].z < panes[4].z
        # depth order: farthest first
        order = depthOrder(panes)
        @test order[1] == 1
        @test order[end] == 4
        # bring to front re-stacks
        bringToFront!(panes, 2)
        @test panes[2].z == 0.0f0
        @test panes[4].z < 0.0f0
        # alpha fade: nearest opaque, far fades to floor
        @test alphaAtDepth(0.0f0) == 1.0f0
        @test alphaAtDepth(-10.0f0) == 0.28f0
        # interactionDepth: newest at 0
        @test interactionDepth(3, 3) == 0.0f0
        @test interactionDepth(1, 3) == -2f0 * 0.55f0
    end

end
