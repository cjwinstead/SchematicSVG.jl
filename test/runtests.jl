using SchematicSVG
using Test
using Unitful          # loads SchematicSVGUnitfulExt

# Stand-ins for the user's element structs
struct Res; name::String; value::Float64; end
struct Fet; name::String; model::String; end

nfind(pat, s) = length(findall(pat, s))
near(a::Pt, b::Pt) = isapprox(a.x, b.x; atol=1e-9) && isapprox(a.y, b.y; atol=1e-9)
count_of(T, s::Schematic) = count(x -> x isa T, s.items)
bipoles(s::Schematic) = filter(x -> x isa Bipole, s.items)

@testset "SchematicSVG" begin

    @testset "geometry and pins" begin
        @test Pt(1, 2) + Pt(3, 4) == Pt(4, 6)
        @test 2 * Pt(1, 2) == Pt(2, 4)

        q = Transistor(:npn, "Q1", Pt(0, 0))
        @test pin(q, :B) == Pt(-0.5, 0)
        @test pin(q, :C) == Pt(0, 0.5)
        @test pin(q, :E) == Pt(0, -0.5)

        m = Transistor(:pmos, "M1", Pt(1, 1); xflip=true, yflip=true)
        @test pin(m, :G) == Pt(1.5, 1)
        @test pin(m, :S) == Pt(1, 1.5)       # source on top when flipped
        @test_throws ErrorException pin(m, :X)

        o = SchematicSVG.Opamp("OA1", Pt(0, 0))
        @test pin(o, :inp) == Pt(-0.5, 0.2)
        @test pin(o, :out) == Pt(0.5, 0)
    end

    @testset "labels" begin
        markup, n = SchematicSVG.texlabel(raw"$R_{C}$")
        @test n == 2
        @test occursin("<tspan dy=\"4\"", markup)
        @test SchematicSVG.texlabel(raw"$\beta$")[1] == "β"
        @test SchematicSVG.texlabel("a<b")[1] == "a&lt;b"
        # text after a subscript is shifted back up to the baseline
        @test occursin("<tspan dy=\"-4\">", SchematicSVG.texlabel("g_m v")[1])
    end

    @testset "SVG output" begin
        s = Schematic([
            Bipole(:V, Pt(0, 1), Pt(0, 0), raw"$v_{in}$"), Ground(Pt(0, 0)),
            Wire(Pt(0, 1), PinRef("Q1", :B)),
            Transistor(:npn, "Q1", Pt(1, 1)),
            Bipole(:R, Pt(1, 2.5), Pt(1, 1.5), "R"), Wire(Pt(1, 1.5), PinRef("Q1", :C)),
            Supply(Pt(1, 2.5), "V_{CC}", true),
            Port(Pt(2, 1), "out", :right), Dot(Pt(1, 1.5)),
        ])
        svg = to_svg(s)
        @test startswith(svg, "<svg")
        @test endswith(svg, "</svg>")
        @test occursin("polyline", svg)
        @test occursin("viewBox", svg)
        @test sprint(show, MIME("image/svg+xml"), s) == svg
        @test showable(MIME("image/svg+xml"), s)
        # every bipole kind renders
        for k in (:R, :C, :L, :D, :V, :I, :cV, :cI, :open, :short)
            @test occursin("<svg", to_svg(Schematic([Bipole(k, Pt(0, 0), Pt(2, 0), "X")])))
        end
        for k in (:npn, :pnp, :nmos, :pmos)
            @test occursin("<svg", to_svg(Schematic([Transistor(k, "T", Pt(0, 0))])))
        end
        @test_throws ErrorException to_svg(Schematic([Bipole(:Z, Pt(0, 0), Pt(1, 0))]))
    end

    @testset "PNG output" begin
        s = Schematic([Bipole(:R, Pt(0, 0), Pt(2, 0), "R_1"), Ground(Pt(0, 0)), Port(Pt(2, 0), "out", :right)])
        pngsize(b) = (ntoh(reinterpret(UInt32, b[17:20])[1]), ntoh(reinterpret(UInt32, b[21:24])[1]))
        b = to_png(s)
        @test b[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        # same pixel size as the SVG's width × height
        m = match(r"width=\"([0-9.]+)\" height=\"([0-9.]+)\"", to_svg(s))
        w, h = parse.(Float64, m.captures)
        @test pngsize(b) == (ceil(Int, w), ceil(Int, h))
        @test pngsize(to_png(s; scale=2)) == (ceil(Int, 2w), ceil(Int, 2h))
        # the drawing is really there: not all one colour
        @test length(unique(b)) > 50
        # notebooks get it next to the SVG, unless it's turned off
        @test showable(MIME("image/png"), s)
        @test sprint(show, MIME("image/png"), s) == String(copy(b))
        SchematicSVG.png_output(false)
        @test !showable(MIME("image/png"), s)
        @test showable(MIME("image/svg+xml"), s)
        SchematicSVG.png_output(true; scale=1.5)
        @test showable(MIME("image/png"), s)
        @test pngsize(codeunits(sprint(show, MIME("image/png"), s))) == (ceil(Int, 1.5w), ceil(Int, 1.5h))
        SchematicSVG.png_output(true; scale=1)
        @test_throws ArgumentError SchematicSVG.png_output(true; scale=0)
        # transparent background and the empty schematic still work
        @test to_png(Schematic(s; background="none"))[1:4] == UInt8[0x89, 0x50, 0x4e, 0x47]
        @test to_png(Schematic(SchematicSVG.Placed[]))[1:4] == UInt8[0x89, 0x50, 0x4e, 0x47]
    end

    @testset "ASCII: polarity markers" begin
        b = only(bipoles(ascii_schematic("a--D1>--b")))
        @test b.kind == :D && b.a.x < b.b.x        # cathode (b) on the right
        b = only(bipoles(ascii_schematic("a--<D1--b")))
        @test b.a.x > b.b.x                         # cathode on the left
        b = only(bipoles(ascii_schematic(" |\n V1\n |")))
        @test b.kind == :V && b.a.y > b.b.y         # '+' (a) on top by default
        b = only(bipoles(ascii_schematic(" |\n V1v\n |")))
        @test b.a.y < b.b.y                         # '+' at the bottom
        b = only(bipoles(ascii_schematic(" |\n I1\n |")))
        @test b.a.y > b.b.y                         # arrow a→b points down
        b = only(bipoles(ascii_schematic(" |\n D1^\n |")))
        @test b.b.y > b.a.y                         # cathode on top
        @test only(bipoles(ascii_schematic("a--G1--b"))).kind == :cI
        @test only(bipoles(ascii_schematic("a--E1--b"))).kind == :cV
    end

    @testset "ASCII: labels and spacing" begin
        b = only(bipoles(ascii_schematic("a--RD--b")))
        @test b.label == "R_{D}"
        b = only(bipoles(ascii_schematic("a--R1--b"; labels=Dict("R1" => "10k"))))
        @test b.label == "10k"
        b = only(bipoles(ascii_schematic("a--R1--b"; dx=1.0)))
        @test b.b.x - b.a.x == 3.0                 # from cell 3 to cell 6
        s = ascii_schematic("a--R1--b"; scale=30.0, background="none")
        @test s.scale == 30.0 && s.background == "none"
    end

    @testset "ASCII: inverting amplifier" begin
        s = schem"""
                    +--gnd
                    |
                    OA1-------+---vout
                    |         |
          vin--R1---+---R2----+
        """
        @test s isa Schematic
        @test count_of(SchematicSVG.Opamp, s) == 1
        @test count_of(Bipole, s) == 2
        @test count_of(Port, s) == 2
        @test count_of(Ground, s) == 1
        @test count_of(Dot, s) == 2
        @test occursin("<svg", to_svg(s))
    end

    @testset "ASCII: sources, BJT, supplies" begin
        s = schem"""
            vdd             vdd
             |               |
             I1              RC
             |               |
             +-----+         +--vo
             |     |         |
             D1v   C2  in--|Q1
             |     |         |
            gnd   gnd        G1
                             |
                            vss
        """
        @test count_of(Bipole, s) == 5
        @test count_of(Transistor, s) == 1
        @test count_of(Supply, s) == 3
        @test count_of(Ground, s) == 2
        @test count_of(Port, s) == 2
        @test count_of(Dot, s) == 2
        @test any(x -> x isa Supply && x.label == "V_{SS}" && !x.up, s.items)
    end

    @testset "ASCII: CMOS, mirrored gates, crossing" begin
        s = schem"""
                   vdd           vdd
                    |             |
              +---|P1     +------P2|--+
              |     |     |       |   |
          in--*     *-----)-------*   |
              |     |     |       |   |
              +---|N1     |      N2|--+
                    |     |       |
                   gnd    |      gnd
                          |
              vb---<D1----+---E1----out
        """
        ts = filter(x -> x isa Transistor, s.items)
        @test length(ts) == 4
        @test count(t -> t.xflip, ts) == 2         # P2 and N2 have the gate on the right
        @test all(t -> t.yflip == (t.kind == :pmos), ts)
        @test count_of(Dot, s) == 4                 # the ')' crossing gets no dot
        @test count_of(Port, s) == 3
        @test count_of(Supply, s) == 2
    end

    @testset "ASCII: diagnostics" begin
        @test_logs (:warn,) ascii_schematic("R1")
        @test isempty(ascii_schematic("").items)
        @test startswith(to_svg(Schematic()), "<svg")
    end

    @testset "symbols" begin
        # '+' and '−' are drawn upright: for a vertical source both bars are horizontal
        svg = to_svg(Schematic([Bipole(:V, Pt(0, 1), Pt(0, 0))]))
        @test nfind("h7.0", svg) == 2 && nfind("v7.0", svg) == 1
        svg = to_svg(Schematic([Bipole(:cV, Pt(0, 0), Pt(2, 0))]))
        @test nfind("h6.0", svg) == 2
        @test !occursin("h6.0", to_svg(Schematic([Bipole(:cI, Pt(0, 0), Pt(2, 0))])))
    end

    @testset "SI formatting" begin
        @test si(4700, "Ω") == "4.7 kΩ"
        @test si(2.2e-9, "F") == "2.2 nF"
        @test si(1e-6, "F") == "1 µF"
        @test si(1.25, "V") == "1.25 V"
        @test si(-0.005, "A") == "-5 mA"
        @test si(10) == "10"
        @test si(0, "V") == "0 V"
    end

    @testset "annotations" begin
        art = """
             vdd
              |
              R1
              |
              +--@vx--o1
              |
        in--|N1
              |
             gnd
        """
        s = ascii_schematic(art; elements=[Res("r1", 4700), Fet("N1", "nmos_lv"), Res("R9", 1)],
                            nodes=Dict("vx" => 1.5, "in" => raw"$v_{in}$"))
        r = only(bipoles(s))
        @test r.name == "R1" && r.label == "R_{1}" && r.note == "4.7 kΩ"   # case-insensitive
        t = only(filter(x -> x isa Transistor, s.items))
        @test t.note == "nmos_lv"
        @test occursin(">nmos_lv<", to_svg(s))                 # underscore kept literally
        n = only(filter(x -> x isa NodeLabel, s.items))
        @test n.name == "vx" && n.label == "vx = 1.5 V" && n.side == :above
        @test any(x -> x isa Port && x.name == "in" && x.label == raw"$v_{in}$", s.items)
        @test any(x -> x isa Port && x.name == "o1" && x.label == "o1", s.items)

        s = ascii_schematic(art; elements=[(name="R1", value=4700), (name="N1", model="nmos_lv")],
                            style=:inline)
        @test only(bipoles(s)).label == "R_{1} = 4.7 kΩ"
        @test only(filter(x -> x isa Transistor, s.items)).label == "N_{1}: nmos\\_lv"
        @test occursin("nmos_lv", to_svg(s))

        s = ascii_schematic(art; elements=Dict("R1" => "10k"), style=:value)
        @test only(bipoles(s)).label == "10k" && only(bipoles(s)).note == ""

        # annotate also works on hand-placed primitives, by name
        s = annotate(Schematic([Bipole(:C, Pt(0, 0), Pt(1, 0), "C"; name="C3")]), Dict("C3" => 1e-12))
        @test only(bipoles(s)).note == "1 pF"
        @test_throws ArgumentError annotate(s, (); style=:bogus)
        @test annotate(s).items == s.items
    end

    @testset "ASCII: node tags" begin
        # inline tag: the wire passes through and the name sits above it
        s = ascii_schematic("a--@vx--b")
        @test any(x -> x isa Wire && x.pts == [Pt(1, 0), Pt(3, 0)], s.items)
        @test only(filter(x -> x isa NodeLabel, s.items)).side == :above
        # tag at the end of a wire, and under a wire
        @test only(filter(x -> x isa NodeLabel, ascii_schematic("a---@n_1").items)).name == "n_1"
        nl = only(filter(x -> x isa NodeLabel, ascii_schematic("a-----b\n  @3").items))
        @test nl.name == "3" && nl.side == :below
        @test_logs (:warn,) ascii_schematic("@lonely")
    end

    @testset "CircuiTikZ" begin
        src = raw"""
        \begin{circuitikz}
          % a comment; with a semicolon
          \draw (0,0) node[ground]{} to[V, l=$v_{in}$] (0,2) to[R=$R_1$, *-] (3,2) coordinate (out);
          \draw (out) to[C, l_=$C_1$, a=10<\micro F>] ++(0,-2) -- (0,0);
          \draw (5,2) node[nmos, anchor=D](M1){$M_1$};
          \draw (M1.S) node[ground]{} (M1.G) -- ++(-1,0) node[left]{$v_g$};
          \draw (8,0) node[op amp](OA){} (OA.out) to[short, -o] ++(1,0);
        \end{circuitikz}
        """
        s = tikz_schematic(src)
        bs = bipoles(s)
        v = only(filter(b -> b.kind == :V, bs))
        @test near(v.a, Pt(0, 0)) && near(v.b, Pt(0, 2))          # '+' at the path start, as in CircuiTikZ
        @test v.label == raw"$v_{in}$" && v.side == :left && v.name == "vin"
        r = only(filter(b -> b.kind == :R, bs))
        @test r.name == "R1" && r.label == raw"$R_1$" && r.side == :left
        c = only(filter(b -> b.kind == :C, bs))
        @test c.side == :right && c.note == "10 µF" && near(c.b, Pt(3, 0))
        @test count_of(Dot, s) == 1 && count_of(Ground, s) == 2 && count_of(Port, s) == 1

        m = only(filter(x -> x isa Transistor, s.items))
        @test m.w == 0.98 && m.h == 0.77                 # CircuiTikZ dimensions
        @test near(pin(m, :D), Pt(5, 2))                      # anchor=D lands on the path point
        @test any(x -> x isa Ground && near(x.at, pin(m, :S)), s.items)
        @test any(x -> x isa Wire && near(x.pts[end], pin(m, :G) + Pt(-1, 0)), s.items)
        @test any(x -> x isa NodeLabel && x.label == raw"$v_g$" && x.side == :left, s.items)

        o = only(filter(x -> x isa SchematicSVG.Opamp, s.items))
        @test o.inv_up && near(pin(o, :inn), Pt(8 - 1.19, 0.49)) && near(pin(o, :out), Pt(9.19, 0))
        @test occursin("<svg", to_svg(s))

        # relative coordinates: + keeps the reference point, ++ moves it
        w = [x.pts for x in tikz_schematic(raw"\draw (0,0) -- +(1,0) -- +(0,1) -- ++(2,2) -- +(1,0);").items]
        @test [p[end] for p in w] == [Pt(1, 0), Pt(0, 1), Pt(2, 2), Pt(3, 2)]
        # perpendicular coordinates and -| / |- paths
        w = [x.pts for x in tikz_schematic(raw"\coordinate (A) at (1,3); \draw (0,0) -- (A |- 0,0) -- (A); \draw (4,1) -| (A);").items]
        @test w[1][end] == Pt(1, 0) && w[3] == [Pt(4, 1), Pt(1, 1), Pt(1, 3)]
        # invert flips the symbol; the label stays on the same side of the path
        d = only(bipoles(tikz_schematic(raw"\draw (0,0) to[D, invert, l=$D$] (0,2);")))
        @test d.a == Pt(0, 2) && d.b == Pt(0, 0) && d.side == :right
        # environment scale applies to coordinates; sinusoidal sources
        s2 = tikz_schematic(raw"\begin{circuitikz}[scale=2] \draw (0,0) to[sV] (1,0); \node[ground] at (1,0) {}; \end{circuitikz}")
        @test only(bipoles(s2)).kind == :sV && only(filter(x -> x isa Ground, s2.items)).at == Pt(2, 0)
        # p-type devices: source/emitter on top; op amp + up when flipped
        p = only(tikz_schematic(raw"\draw (0,0) node[pmos](P){};").items)
        @test near(pin(p, :S), Pt(0, 0.77)) && near(pin(p, :D), Pt(0, -0.77))
        @test !only(tikz_schematic(raw"\draw (0,0) node[op amp, noinv input up](O){};").items).inv_up
        # annotations by name, and the string macro
        s3 = tikz_schematic(raw"\draw (0,0) to[R=$R_1$] (2,0);"; elements=Dict("R1" => 1e3))
        @test only(bipoles(s3)).note == "1 kΩ"
        @test tikz"\draw (0,0) to[R] (2,0);" isa Schematic
        # unsupported input warns instead of drawing something wrong
        @test_logs (:warn, r"circle") tikz_schematic(raw"\draw (0,0) circle (1);")
        @test_logs (:warn, r"unknown element") match_mode=:any tikz_schematic(raw"\draw (0,0) to[spark] (2,0);")
        @test_logs (:warn, r"calc") tikz_schematic(raw"\draw ($(0,0)!0.5!(1,0)$) -- (1,1);")
        @test_logs (:warn, r"rotate") tikz_schematic(raw"\draw (0,0) node[nmos, rotate=90]{};")
    end

    @testset "TeX labels" begin
        @test first(SchematicSVG.texlabel(raw"$\mu v_1$")) == "μv<tspan dy=\"4\" font-size=\"10.5\">1</tspan>"
        @test first(SchematicSVG.texlabel(raw"$\Delta V_{\text{out}}$")) == "ΔV<tspan dy=\"4\" font-size=\"10.5\">out</tspan>"
        @test SchematicSVG.siunitx(raw"4.7<\kilo\ohm>") == "4.7 kΩ"
    end

    @testset "netlist" begin
        cmos = """
                     vdd
                      |
                +---|P1
                |     |
          in----*     +--@out--+
                |     |        |
                +---|N1        CL
                |     |        |
                V1   gnd      gnd
                |
               gnd
        """
        n = schematic_netlist(ascii_schematic(cmos); elements=Dict("V1" => 0, "CL" => 1e-12),
                              supplies=Dict("vdd" => 5))
        dev(nm) = only(filter(d -> d.name == nm, n.devices))
        @test dev("P1").kind == :pmos && dev("P1").nodes == ["out", "in", "vdd"]   # D, G, S
        @test dev("N1").kind == :nmos && dev("N1").nodes == ["out", "in", "0"]
        @test dev("CL").nodes == ["out", "0"] && dev("V1").nodes == ["in", "0"]
        @test n.supplies == ["vdd" => 5]
        txt = sprint(print, n)
        @test occursin("VDD vdd 0 DC 5\n", txt)
        @test occursin("MP1 out in vdd vdd ald1105p\n", txt)                       # body = source
        @test occursin("MN1 out in 0 0 ald1105n\n", txt)
        @test occursin("CL out 0 1.0e-12\n", txt) && occursin("V1 in 0 DC 0\n", txt)
        # supplies given but not drawn (used only inside subcircuits) still get sources
        n2 = schematic_netlist(ascii_schematic(cmos); elements=Dict("V1" => 0, "CL" => 1e-12),
                               supplies=Dict("vdd" => 5, "vss" => -5))
        @test n2.supplies == ["vdd" => 5, "vss" => -5]
        @test occursin("VSS vss 0 DC -5\n", sprint(print, n2))
        n3 = schematic_netlist(ascii_schematic("in---R1---out"); elements=Dict("R1" => 1e3),
                               supplies=Dict("VDD" => 3, "vss" => -3), external=["in", "out", "vss"])
        @test n3.supplies == ["vdd" => 3]                  # external ones still left out
        sp = spice_netlist(ascii_schematic(cmos); title="inv", include="lib.sp",
                           elements=Dict("V1" => 0, "CL" => 1e-12), supplies=Dict("vdd" => 5))
        @test startswith(sp, "* inv\n.include lib.sp\n") && endswith(sp, ".end\n")

        # crossings don't connect; a wire carrying two names warns
        cross = """
               vdd
                |
                R1
                |
          a-----)-----b
                |
                R2
                |
               gnd
        """
        n = @test_logs (:warn, r"two names") match_mode=:any schematic_netlist(ascii_schematic(cross);
                        elements=Dict("R1" => 1e3, "R2" => 1e3), supplies=Dict("vdd" => 2))
        @test [d.nodes for d in n.devices] == [["vdd", "n1"], ["n1", "0"]]

        # CircuiTikZ: values read from the drawing, two V_CC symbols are one node
        amp = raw"""
        \begin{circuitikz}
          \draw (0,0) node[ground]{} to[V, l=$v_{in}$] (0,2) to[C=$C_1$, a=10<\micro F>] (2,2) coordinate(B)
                to[R=$R_{B1}$, a=47<\kilo\ohm>, *-] (2,5) node[vcc]{$V_{CC}$};
          \draw (B) to[R=$R_{B2}$, a=10<\kilo\ohm>] (2,0) node[ground]{};
          \draw (B) -- (3.5,2) node[npn, anchor=B](Q1){$Q_1$};
          \draw (Q1.C) to[R=$R_C$, a=4.7k] ++(0,2.23) node[vcc]{$V_{CC}$};
          \draw (Q1.E) to[R=$R_E$, a=1k] ++(0,-1.23) node[ground]{};
          \draw (Q1.C) to[short, *-o] ++(1.5,0) node[right]{$v_o$};
        \end{circuitikz}"""
        n = schematic_netlist(tikz_schematic(amp); elements=Dict("vin" => 0), supplies=Dict("vcc" => 12))
        @test dev("C1").value == 1e-5 && dev("RB1").value == 47e3 && dev("RC").value == 4700
        @test dev("Q1").kind == :npn && dev("Q1").nodes == ["vo", "n2", "n3"]        # C, B, E
        @test dev("RB1").nodes == ["n2", "vcc"] && dev("RC").nodes == ["vo", "vcc"]
        @test dev("vin").nodes == ["0", "n1"]                    # '+' at the path start
        @test n.supplies == ["vcc" => 12]
        @test occursin("Q1 vo n2 n3 Q2N3904\n", sprint(print, n))

        # dependent sources need (gain, control); polarity follows the drawing
        dep = """
          +---V1---+---R1---+--@x
          |                 |
         gnd                R2
                            |
                           gnd
                                 +---E1---+--@y
                                 |        |
                                gnd       R3
                                          |
                                         gnd
        """
        vals = Dict("V1" => 2, "R1" => 1e3, "R2" => 1e3, "R3" => 1e3)
        n = schematic_netlist(ascii_schematic(dep); elements=merge(vals, Dict("E1" => (10, ("x", "0")))))
        @test occursin("E1 0 y x 0 10\n", sprint(print, n))
        @test occursin("H1 0 y Vsense 5\n", sprint(print, schematic_netlist(
            ascii_schematic(replace(dep, "E1" => "H1")); elements=merge(vals, Dict("H1" => (5, "Vsense"))))))
        @test_throws ArgumentError schematic_netlist(ascii_schematic(dep); elements=merge(vals, Dict("E1" => 10)))

        # values: elements given at annotation time are kept; missing ones become {name}
        rc = """
          in--R1--+--out
                  |
                  C1
                  |
                 gnd
        """
        s = ascii_schematic(rc; elements=[Res("R1", 4700)])
        n = @test_logs (:warn, r"no value for C1") match_mode=:any schematic_netlist(s)
        @test only(filter(d -> d.name == "R1", n.devices)).value isa Res
        @test occursin("R1 in out 4700\n", sprint(print, n)) && occursin("C1 out 0 {C1}\n", sprint(print, n))
        @test only(filter(d -> d.name == "C1", schematic_netlist(s; elements=Dict("C1" => 1e-9)).devices)).value == 1e-9

        # a dangling pin warns
        @test_logs (:warn, r"not connected") match_mode=:any schematic_netlist(
            ascii_schematic("  a--R1--b\n\n  R2\n  |\n gnd"); elements=Dict("R1" => 1, "R2" => 1))

        @test parse_value("4.7 kΩ") == 4700 && parse_value("10µF") == 1e-5 && parse_value("2.2n") == 2.2e-9
        @test parse_value("1e3") == 1000 && parse_value("5 V") == 5 && parse_value("1 MΩ") == 1e6
        @test parse_value("1meg") == 1e6 && parse_value("-3 mA") == -3e-3 && parse_value("R1") === nothing

        @test_throws ArgumentError to_microelectronics(ascii_schematic(rc))   # extension not loaded
    end

    @testset "DC paths to ground" begin
        # capacitor-coupled input and output: both nodes float at DC
        amp = """
                 vdd               vdd
                  |                 |
                  RB1               RC
                  |                 |
                  |                 +---C2---vo
                  |                 |
           in--C1-+--@vb-----------|Q1
                  |                 |
                  RB2               RE
                  |                 |
                 gnd               gnd
        """
        vals = Dict("RB1" => 47e3, "RB2" => 10e3, "RC" => 4.7e3, "RE" => 1e3,
                    "C1" => 10e-6, "C2" => 2.2e-6, "Q1" => "Q2N3904")
        @test_logs((:warn, r"node vo has no DC path to ground.*load resistor between vo and ground"),
                   (:warn, r"node in has no DC path to ground.*load resistor between in and ground"),
                   schematic_netlist(ascii_schematic(amp); elements=vals, supplies=Dict("vdd" => 12)))
        # adding the load resistors silences it
        fixed = """
                 vdd               vdd
                  |                 |
                  RB1               RC
                  |                 |
                  |                 +---C2---+---vo
                  |                 |        |
          in-+-C1-+--@vb-----------|Q1       RL
             |    |                 |        |
             RI   RB2               RE      gnd
             |    |                 |
            gnd  gnd               gnd
        """
        @test_logs schematic_netlist(ascii_schematic(fixed); elements=merge(vals, Dict("RL" => 1e4, "RI" => 1e6)),
                                     supplies=Dict("vdd" => 12))
        # a MOSFET gate reached only through a capacitor needs a bias resistor
        gate = """
                vdd
                 |
                 RD
                 |
          +--C1-|N1
          |      |
          VS    gnd
          |
         gnd
        """
        @test_logs (:warn, r"no DC path.*bias resistor between n\d+ and ground") schematic_netlist(
            ascii_schematic(gate); elements=Dict("RD" => 1e4, "C1" => 1e-6, "VS" => 0), supplies=Dict("vdd" => 5))
        # op-amp outputs are driven; inputs are not
        oa = """
                    +--gnd
                    |
                    OA1-------+---vout
                    |         |
          vin--C1---+---R2----+
        """
        @test_logs (:warn, r"node vin has no DC path.*load resistor between vin") schematic_netlist(
            ascii_schematic(oa); elements=Dict("C1" => 1e-6, "R2" => 1e4))
        g, hz = SchematicSVG.dc_floating_groups(
            [NetDevice("R1", :R, ["a", "b"], 1), NetDevice("C1", :C, ["b", "0"], 1)], String[])
        @test g == [["a", "b"]]
        @test_logs (:warn, r"no ground symbol") schematic_netlist(ascii_schematic("  a--R1--b"); elements=Dict("R1" => 1))
        # subcircuits needn't have a ground
        @test_logs spice_subcircuit(ascii_schematic("  a--R1--b"); name="r", terminals=["a", "b"],
                                    elements=Dict("R1" => 1))
    end

    @testset "subcircuits" begin
        cs = """
                                 vdd
                                  |
                                  RD
                                  |
                                  +-@d-CC2----+--out
                                  |           |
          in----CC1--@g----+-----|N1          RL
                           |      |           |
                           RG     +-@s-+     gnd
                           |      |    |
                          gnd     I1   CB
                                  |    |
                                 vss  gnd
        """
        vals = Dict("RD" => 20e3, "RG" => 1e6, "RL" => 1e5, "CC1" => 1e-5, "CC2" => 1e-5,
                    "CB" => 1e-4, "I1" => 1e-4, "N1" => (model="ald1105n", W=20e-6, L=10e-6))
        # terminals and supplies are external: no DC-path or supply warnings
        sub = @test_logs spice_subcircuit(ascii_schematic(cs; elements=vals); name="cs_nmos",
                                         terminals=["in", "out"], rename=Dict("vdd" => "vdd!", "vss" => "vss!"))
        @test startswith(sub, ".subckt cs_nmos in out\n") && endswith(sub, ".ends cs_nmos\n")
        @test occursin("RD vdd! d 20000\n", sub) && occursin("I1 s vss! DC 0.0001\n", sub)
        @test occursin("MN1 d g s s ald1105n W=2.0e-5 L=1.0e-5\n", sub)
        @test occursin("CC1 in g 1.0e-5\n", sub) && occursin("CB s 0 0.0001\n", sub)
        @test occursin(" params: Rx=5", spice_subcircuit(ascii_schematic(cs; elements=vals);
                       name="x", terminals=["in", "out"], params=["Rx" => 5]))
        @test_throws ArgumentError spice_subcircuit(ascii_schematic(cs; elements=vals); name="x", terminals=["in", "vo"])
        # rename and external on a plain netlist
        n = schematic_netlist(ascii_schematic(cs; elements=vals); rename=Dict("vdd" => "vdd!"),
                              external=["in", "vdd", "vss"])
        @test "vdd!" in n.nets && isempty(n.supplies)
        @test_throws ArgumentError to_subcircuit(ascii_schematic(cs); name="x", terminals=["in"])   # extension not loaded

        # drawn terminals: named circles left to right (in before out, though out is higher)
        cs_s = ascii_schematic(cs; elements=vals)
        @test schematic_netlist(cs_s).terminals == ["in", "out"]
        @test spice_subcircuit(cs_s; name="cs_nmos", rename=Dict("vdd" => "vdd!", "vss" => "vss!")) == sub
        @test startswith(spice_subcircuit(cs_s; name="x", terminals=["out", "in"]), ".subckt x out in\n")
        @test startswith(spice_subcircuit(cs_s; name="x", rename=Dict("out" => "vo")), ".subckt x in vo\n")
        # a terminal drawn twice counts once; then top to bottom at the same x
        hp = ascii_schematic("""
           g        +------+------d
                    |      |
           Ovgs     G1     RO
                    |      |
           s--------+------+------s
        """)
        @test schematic_netlist(hp; elements=Dict("G1" => (1e-3, ("g", "s")), "RO" => 1e5)).terminals ==
              ["g", "s", "d"]
        # node tags are not terminals
        t = ascii_schematic("""
           a--R1--+--@m--R2--b
                  |
                  R3
                  |
                 gnd
        """)
        @test schematic_netlist(t).terminals == ["a", "b"]
        # CircuiTikZ: an ocirc named by a text node at the same point; an unnamed one on ground is not a terminal
        tk = tikz_schematic(raw"""
          \draw (0,0) node[ocirc]{} node[left]{in} to[R=1<\kilo\ohm>] (2,0) node[ocirc]{} node[right]{out};
          \draw (2,0) to[R=1<\kilo\ohm>] (2,-2) node[ground]{};
          \draw (4,0) to[short, o-] (4,-2) node[ground]{};
        """)
        @test schematic_netlist(tk).terminals == ["in", "out"]
        @test_throws ArgumentError spice_subcircuit(ascii_schematic("  gnd--R1--gnd"); name="x")
    end

    @testset "voltage marks" begin
        hybridpi = """
           g        +------+------d
                    |      |
           Ovgs     G1     RO
                    |      |
           s--------+------+------s
        """
        s = ascii_schematic(hybridpi; labels=Dict("G1" => raw"$g_mv_{gs}$", "RO" => raw"$r_o$"))
        v = only(filter(x -> x isa Voltage, s.items))
        @test v.label == "v_{gs}" && v.kind == :open && v.plus.y > v.minus.y     # '+' at the gate
        # the open circuit reaches its terminals across blank cells: g and s sit at its ends
        g = only(filter(x -> x isa Port && x.name == "g", s.items))
        s1 = first(sort(filter(x -> x isa Port && x.name == "s", s.items); by=x -> x.at.x))
        @test g.at == v.plus && s1.at == v.minus && g.side == :left && s1.side == :left
        @test !any(w -> w isa Wire && any(==(g.at), w.pts), s.items)              # no wire to g
        # an old-style drawing with connecting wires still works
        old = ascii_schematic("""
           g        +------+------d
           |        |      |
           Ovgs     G1     RO
           |        |      |
           +--------+------+------s
        """)
        @test only(filter(x -> x isa Voltage, old.items)).label == "v_{gs}"
        @test [d.name => d.nodes for d in schematic_netlist(old; elements=Dict("G1" => (1e-3, ("g", "s")), "RO" => 1e5)).devices] ==
              ["G1" => ["d", "s"], "RO" => ["d", "s"]]
        # a dangling wire end reached across a gap gets a terminal circle; a corner doesn't
        gap = ascii_schematic("""
           +-------R1-----+
                          |
           Ova            R2
                          |
           +--------------+
           |
          gnd
        """)
        @test count(x -> x isa Port && x.name == "", gap.items) == 1
        @test only(filter(x -> x isa Bipole && x.kind == :open, s.items)).label == ""
        @test only(filter(x -> x isa Bipole && x.name == "G1", s.items)).label == raw"$g_mv_{gs}$"
        svg = to_svg(s)
        @test occursin(">v<tspan dy=\"4\" font-size=\"10.5\">gs</tspan>", svg)
        n = schematic_netlist(s; elements=Dict("G1" => (1e-3, ("g", "s")), "RO" => 1e5), external=["g", "d"])
        @test [d.name => d.nodes for d in n.devices] == ["G1" => ["d", "s"], "RO" => ["d", "s"]]
        @test isempty(only(filter(x -> x isa Voltage, ascii_schematic("  a--O1--b").items)).label)

        # CircuiTikZ v= options
        vm(src) = only(filter(x -> x isa Voltage, tikz_schematic(src).items))
        v = vm(raw"\draw (0,2) to[open, v=$v_{gs}$] (0,0);")
        @test v.plus == Pt(0, 2) && v.minus == Pt(0, 0) && v.side == :right && v.kind == :open
        v = vm(raw"\draw (0,2) to[open, v<=$v$] (0,0);")
        @test v.plus == Pt(0, 0) && v.side == :left                 # reversed, same side of the path
        @test vm(raw"\draw (0,0) to[R, v^=$v_R$] (2,0);").side == :left
        @test vm(raw"\draw (0,0) to[R, v=$v_R$] (2,0);").kind == :R
        @test !any(x -> x isa Voltage, tikz_schematic(raw"\draw (0,0) to[V, v=$V_s$] (0,2);").items)  # a source's label
        @test occursin("<svg", to_svg(tikz_schematic(raw"\draw (0,0) to[C, v=$v_C$] (2,0);")))
    end

    @testset "current arrows" begin
        kcl = """
           in--~i1>--*--~i2>--R1--out
                     |
                    ~i3v
                     |
                     R2
                     |
                    gnd
        """
        s = ascii_schematic(kcl; labels=Dict("i2" => raw"$i_{R1}$"))
        cs = filter(x -> x isa Current, s.items)
        @test [c.label for c in cs] == ["i_{1}", raw"$i_{R1}$", "i_{3}"]
        @test all(c -> !c.into && c.kind == :short, cs)
        @test cs[1].b.x > cs[1].a.x && cs[3].b.y < cs[3].a.y           # right, and down
        n = schematic_netlist(s; elements=Dict("R1" => 1e3, "R2" => 2e3))
        @test [d.name => d.nodes for d in n.devices] == ["R1" => ["in", "out"], "R2" => ["in", "0"]]
        @test count(x -> x isa Dot, s.items) == 1
        svg = to_svg(s)
        @test occursin(">i<tspan dy=\"4\" font-size=\"10.5\">3</tspan>", svg)
        rev = ascii_schematic("""
           a--<~ia--+------+
                    |      |
                    ~ib^   R1
                    |      |
                   gnd    gnd
        """)
        ia, ib = filter(x -> x isa Current, rev.items)
        @test ia.into && ib.into                                       # left, and up
        @test_logs (:warn, r"not inline") ascii_schematic("  a--~i1")

        # CircuiTikZ i= keys: arrow mid-wire on short, on a lead of a component
        cm(src) = only(filter(x -> x isa Current, tikz_schematic(src).items))
        c = cm(raw"\draw (0,0) to[short, i=$i$] (2,0);")
        @test c.pos == 0.5 && c.side == :left && !c.into && c.kind == :short
        c = cm(raw"\draw (0,0) to[R, i_=$i$] (3,0);")
        @test c.pos == 1.0 && c.side == :right && c.kind == :R
        c = cm(raw"\draw (0,0) to[R, i<=$i$] (3,0);")
        @test c.pos == 0.0 && c.into                                     # before the symbol, reversed
        @test cm(raw"\draw (0,0) to[R, i>_=$i$] (3,0);").pos == 0.0
        @test cm(raw"\draw (0,0) to[R, i^<=$i$] (3,0);").pos == 1.0
        @test occursin("<polygon", to_svg(tikz_schematic(raw"\draw (0,0) to[C, i=$i_C$] (2,0);")))

        # placed: currents branching at a node
        node = Pt(0, 0)
        p = Schematic([Wire(Pt(-1, 0), Pt(1, 0)), Wire(node, Pt(0, -1)), Dot(node),
                       Current(node, Pt(-1, 0), "i_1"; into=true, pos=0.4),
                       Current(node, Pt(1, 0), "i_2"; pos=0.4), Current(node, Pt(0, -1), "i_3"; pos=0.4)])
        @test length(collect(eachmatch(r"<polygon", to_svg(p)))) == 3
    end

    @testset "layout: compacting and supply rails" begin
        A = """
             vdd
              |
              R1
              |
              +---out
              |
              R2
              |
             vss
        """
        B = """
                  vdd
                   |
                   |
                   |
                   R4
                   |
           in------+
                   |
                   R3
                   |
                   |
                   |
                  vss
        """
        rv = Dict("R1" => 1, "R2" => 1, "R3" => 1, "R4" => 1)
        circuit(s) = Dict(d.name => d.nodes for d in schematic_netlist(s; elements=rv).devices)
        rail(s, up) = [x.at.y for x in s.items if x isa Supply && x.up == up]
        spread(s) = maximum(rail(s, true)) - minimum(rail(s, false))
        level(v) = maximum(v) - minimum(v) < 1e-9                       # all at one height
        c = [(1, "out") => (2, "in")]
        L = layout(A, B; connect=c)
        old = layout(A, B; connect=c, compact=false, rails=false)
        @test circuit(L) == circuit(old) ==
              Dict("R1" => ["vdd", "out"], "R2" => ["out", "vss"], "R4" => ["vdd", "out"], "R3" => ["out", "vss"])
        @test level(rail(L, true)) && level(rail(L, false))      # V_DD and V_SS on one line each
        @test !level(rail(old, true)) && !level(rail(old, false))
        @test spread(L) < spread(old) - 2                              # long vertical runs shortened
        w = L.items[end-1]                                             # the drawn connection
        @test w isa Wire && w.pts[1].y ≈ w.pts[2].y
        # each step on its own
        R = layout(A, B; connect=c, rails=false)
        @test spread(R) < spread(old) && !level(rail(R, false))
        @test level(rail(layout(A, B; connect=c, compact=false), true))
        # a single drawing is compacted too
        b = ascii_schematic(B)
        @test spread(layout(b)) < spread(b) && circuit(layout(b)) == circuit(b)

        # a second V_DD lower in its part: lifted on its own wire to the rail
        C = """
             vdd
              |
              R1       vdd
              |         |
              +---------+---out
              |
              R2
              |
             vss
        """
        @test !level(rail(ascii_schematic(C), true))
        @test level(rail(layout(C, A), true))
        cv = Dict("R1_1" => 1, "R2_1" => 1, "R1_2" => 1, "R2_2" => 1)
        cc(s) = Dict(d.name => d.nodes for d in schematic_netlist(s; elements=cv).devices)
        @test cc(layout(C, A)) == cc(layout(C, A; rails=false, compact=false))

        # columns: each stage's supplies on its own lines, stages `gap` apart from one
        # stage's V_SS line to the next stage's V_DD line, then squeezed
        for g in (1.5, 2.0)
            col = layout(C, A; direction=:column, gap=g)
            tops, bots = sort(rail(col, true)), sort(rail(col, false))
            @test tops[2] ≈ tops[3] > tops[1]                   # C's two V_DD on one line
            @test bots[2] - tops[1] ≈ g                          # C's V_SS to A's V_DD
        end
        col, oldcol = layout(A, B; direction=:column), layout(A, B; direction=:column, compact=false, rails=false)
        @test spread(col) < spread(oldcol) - 2 && circuit(col) == circuit(oldcol)

        # a column where a lower stage's V_DD has a clear way up beside the stage above:
        # it goes to the top rail, and both V_SS share the bottom one
        src = """
        vdd
         |
         SVsig
         |
         sig
        """
        mirror = """
        vdd    in
         |      |
        P1|-*--|P2
         |  |   |
         *--+   RD
         |      |
         RS     vss
         |
        vss
        """
        mv = Dict("RD" => 1e3, "RS" => 1e3, "Vsig" => "SIN(0 1 1k)")
        mc(s) = Dict(d.name => d.nodes for d in schematic_netlist(s; elements=mv).devices)
        M = layout(src, mirror; direction=:column, connect=[(1, "sig") => (2, "in")])
        @test level(rail(M, true)) && level(rail(M, false)) && length(rail(M, true)) == 2
        Mold = layout(src, mirror; direction=:column, connect=[(1, "sig") => (2, "in")], rails=false, compact=false)
        @test mc(M) == mc(Mold) && !level(rail(Mold, true))
    end

    @testset "node labels" begin
        div = """
           vin--R1--+--R2--+
                    |      |
                    R3     C1
                    |      |
                   gnd    gnd
        """
        vals = Dict("R1" => 1e3, "R2" => 1e3, "R3" => 1e3, "C1" => 1e-9)
        nodes(s) = Dict(d.name => d.nodes for d in schematic_netlist(s; elements=vals).devices)
        names(s) = sort([x.name for x in s.items if x isa NodeLabel])
        s = ascii_schematic(div)
        @test nodes(s) == Dict("R1" => ["vin", "n1"], "R2" => ["n1", "n2"], "R3" => ["n1", "0"], "C1" => ["n2", "0"])
        L = label_nodes(s)
        @test names(L) == ["n1", "n2"]                       # vin already shows its name
        @test nodes(L) == nodes(s)        # labelling doesn't change the circuit (a label off its
                                          # node's wire would start a new node and rename them)
        @test names(label_nodes(s; nodes=:all)) == ["0", "0", "n1", "n2"]   # one per ground symbol
        @test names(ascii_schematic(div; nodelabels=true)) == names(L)
        @test names(ascii_schematic(div; nodelabels=:all)) == ["0", "0", "n1", "n2"]
        @test names(label_nodes(s; rename=Dict("n1" => "mid"))) == ["mid", "n2"]
        # never on another node's wire: a label at the crossing would join the two nodes
        cross = ascii_schematic("""
                    gnd
                     |
                     R1
                     |
            gnd--R2--)--R3--gnd
                     |
                     R4
                     |
                    gnd
        """)
        cv = Dict("R1" => 1, "R2" => 1, "R3" => 1, "R4" => 1)
        cn(s) = Dict(d.name => d.nodes for d in schematic_netlist(s; elements=cv).devices)
        @test cn(label_nodes(cross)) == cn(cross) && names(label_nodes(cross)) == ["n1", "n2"]
        # CircuiTikZ
        tk = tikz_schematic(raw"\draw (0,0) node[ground]{} to[V=1] (0,2) to[R=1k] (2,2) to[R=2k] (2,0) node[ground]{};";
                            nodelabels=true)
        @test names(tk) == ["n1", "n2"]
        @test_throws ArgumentError label_nodes(s; nodes=:some)

        # layouts: label the combined circuit, including the joined node of a drawn
        # connection (named out_1 but not shown)
        visible(s) = sort([x.label for x in s.items if x isa NodeLabel && !isempty(x.label)])
        lp = """
          in--R1--+--out
                  |
                  C1
                  |
                 gnd
        """
        two = layout(lp, lp; connect=[(1, "out") => (2, "in")], nodelabels=true)
        @test visible(two) == ["out_1"]
        lv = Dict("R1_1" => 1, "R1_2" => 1, "C1_1" => 1, "C1_2" => 1)
        @test Dict(d.name => d.nodes for d in schematic_netlist(two; elements=lv).devices) ==
              Dict(d.name => d.nodes for d in schematic_netlist(layout(lp, lp; connect=[(1, "out") => (2, "in")]);
                                                                elements=lv).devices)
        @test visible(layout(div, div; nodelabels=true)) == ["n1", "n2", "n3", "n4"]
        @test visible(label_nodes(layout(div, div))) == ["n1", "n2", "n3", "n4"]
        # chained joins: a name taken over by another join doesn't count as in use, so the
        # joined nodes keep their plain names (b, c), not b_1
        L3 = layout("a-R1-b", "b-R1-c", "b-R3-d"; connect=[(1, "b") => (2, "b"), (2, "c") => (3, "b")],
                    nodelabels=true)
        @test Dict(d.name => d.nodes for d in schematic_netlist(L3; elements=Dict("R1_1" => 1, "R1_2" => 1, "R3" => 1)).devices) ==
              Dict("R1_1" => ["a", "b"], "R1_2" => ["b", "c"], "R3" => ["c", "d"])
        @test visible(L3) == ["b", "c"]
    end

    @testset "sinusoidal sources" begin
        art = """
           +--@in--RS--+--out
           |           |
           SVsig       RL
           |           |
          gnd         gnd
        """
        s = ascii_schematic(art; elements=Dict("Vsig" => (amplitude=10e-3, frequency=1e3),
                                               "RS" => 50, "RL" => 1e3))
        v = only(filter(x -> x isa Bipole && x.kind == :sV, s.items))
        @test v.name == "Vsig" && v.label == "V_{sig}" && v.note == "10 mV, 1 kHz"
        @test v.a.y > v.b.y                                   # '+' (SPICE n+) at the top
        n = schematic_netlist(s)
        d = only(filter(d -> d.name == "Vsig", n.devices))
        @test d.kind == :sV && d.nodes == ["in", "0"]
        @test occursin("Vsig in 0 SIN(0 0.01 1000)\n", sprint(print, n))
        # SPICE text, direction markers, current sources
        flipped = ascii_schematic(replace(art, "SVsig " => "SV1v  "); elements=Dict("V1" => "SIN(1 0.1 60)"))
        @test occursin("V1 0 in SIN(1 0.1 60)\n", sprint(print, schematic_netlist(flipped)))   # '+' at the bottom
        cur = ascii_schematic(replace(art, "SVsig" => "SIb  ");
                              elements=Dict("Ib" => (amplitude=2e-3, frequency=50, offset=1e-3)))
        i = only(filter(x -> x isa Bipole && x.kind == :sV, cur.items))
        @test i.name == "Ib" && i.note == "2 mA, 50 Hz, offset 1 mA"
        di = only(filter(d -> d.name == "Ib", schematic_netlist(cur).devices))
        @test di.kind == :sI && di.nodes == ["in", "0"]
        h = ascii_schematic("  a--SVx>--b")
        hv = only(filter(x -> x isa Bipole, h.items))
        @test hv.kind == :sV && hv.name == "Vx" && hv.a.x > hv.b.x   # '+' on the right
    end

    @testset "captions" begin
        art = """
           in--R1--+--out
                   |
                  gnd
          "RC stage"   <"a-b R2 ~i1"   "\$A_v\$">
        """
        s = ascii_schematic(art)
        caps = filter(x -> x isa Caption, s.items)
        @test [c.text for c in caps] == ["RC stage", "a-b R2 ~i1", raw"$A_v$"]
        @test [c.align for c in caps] == [:center, :left, :right]
        @test caps[1].at.x ≈ (2 + 11) / 2 * 0.5 && caps[1].at.y ≈ -3 * 0.8   # centred on the quotes
        @test caps[2].at.x ≈ (17 - 1) * 0.5                          # the opening quote
        # nothing inside the quotes is parsed
        @test count(x -> x isa Bipole, s.items) == 1 && !any(x -> x isa Current, s.items)
        svg = to_svg(s)
        @test occursin(">RC stage</text>", svg) && occursin("text-anchor=\"start\"", svg)
        @test occursin("A<tspan", svg)                                 # math in a caption
        @test occursin(">x_1</text>", to_svg(Schematic([Caption(Pt(0, 0), "x_1")])))  # plain text as written
    end

    @testset "xscale / yscale" begin
        art = """
               out
                |
          in--|N1
                |
               gnd
        """
        s = ascii_schematic(art)
        w(svg) = parse(Float64, match(r"width=\"([0-9.]+)\"", svg).captures[1])
        wide = Schematic(s; xscale=2)
        @test wide.xscale == 2 && wide.items === s.items
        @test w(to_svg(wide)) > w(to_svg(s))
        # symbols keep their size: the same transistor markup, plus extra leads to the pins
        body(svg) = match(r"<g transform=\"translate\([^)]*\) (scale\([^)]*\))", svg).captures[1]
        @test body(to_svg(wide)) == body(to_svg(s))
        @test occursin("M-50.0,0 H-14", to_svg(wide))                    # the gate lead stretches
        # squeezed, the PMOS gate lead stops short of its bubble and the gate wire ends there
        pm = ascii_schematic(replace(art, "N1" => "P1"))
        narrow = Schematic(pm; xscale=0.5)
        svg = to_svg(narrow)
        @test occursin("M-23.0,0 H-20", svg)
        C = SchematicSVG.px(narrow, only(filter(x -> x isa Transistor, pm.items)).at)
        @test occursin("$(SchematicSVG.f(C.x - 23)),$(SchematicSVG.f(C.y))", svg)
        @test occursin("V-25.0", svg)                                    # drain/source unchanged
        @test occursin("V-12.0", to_svg(Schematic(pm; yscale=0.3)))      # … or stopped at the channel
        # squeezed op-amp: the inputs stay put and the symbol slides right
        o = SchematicSVG.Opamp("A", Pt(0, 0))
        so = Schematic([o, Wire(Pt(-1, 0.2), PinRef("A", :inp)), Wire(PinRef("A", :out), Pt(1, 0))]; xscale=0.5)
        a, b = SchematicSVG.pinpx(so, o, :inp), SchematicSVG.px(so, pin(o, :inp))
        @test a.x ≈ b.x && a.y ≈ b.y
        @test occursin("translate(7.5,", to_svg(so))
        r(svg) = match(r"<polyline points=\"-20,0[^\"]*\"", svg).match
        rc = ascii_schematic("  a--R1--b")
        @test r(to_svg(rc)) == r(to_svg(Schematic(rc; xscale=1.7, yscale=0.6)))
        # ends closer than the symbol is long: it shrinks and keeps a short lead each side
        # (3 cells × 25 px × 0.3 = 22.5 px apart; the resistor is 40 px long)
        tight = to_svg(Schematic(rc; xscale=0.3))
        @test occursin("scale(0.36)", tight) && occursin("<line x1=\"0\" y1=\"0\" x2=\"4.0\"", tight)
        @test !occursin(r"translate\([^)]*\) scale", to_svg(rc))      # normal spacing: full size
        @test ascii_schematic(art; yscale=1.5).yscale == 1.5
        @test_throws ArgumentError Schematic(s; xscal=2)
        # border: on by default, inset by half its width, background rounded to match
        @test occursin(r"<rect [^>]*rx=\"10.0\" fill=\"none\" stroke=\"#9a9a9a\" stroke-width=\"3.0\"", to_svg(s))
        @test occursin("rx=\"11.5\" fill=\"white\"", to_svg(s))
        @test !occursin("stroke-width=\"3.0\"", to_svg(Schematic(s; border=false)))
        @test !occursin("rx=", to_svg(ascii_schematic(art; border=false)))
        @test count("<rect", to_svg(Schematic(s; background="none"))) == 1
        # annotations keep the settings
        @test annotate(wide, Dict("N1" => "nch")).xscale == 2
        # CircuiTikZ environment xscale/yscale, combined with the keywords
        t = tikz_schematic(raw"\begin{circuitikz}[xscale=2, yscale=0.5] \draw (0,0) to[R] (2,0); \end{circuitikz}";
                           xscale=1.5)
        @test t.xscale == 3 && t.yscale == 0.5
        @test_logs (:warn, r"mirroring") tikz_schematic(raw"\begin{circuitikz}[xscale=-1] \draw (0,0) to[R] (2,0); \end{circuitikz}")
    end

    @testset "layout" begin
        lp = """
          in--R1--+--out
                  |
                  C1
                  |
                 gnd
        """
        nodes(s) = Dict(d.name => d.nodes for d in schematic_netlist(s).devices)
        # drawn connection: one wire, terminals in/out, clashing names numbered
        L = layout(lp, lp; connect=[(1, "out") => (2, "in")])
        @test nodes(L) == Dict("R1_1" => ["in", "out_1"], "C1_1" => ["out_1", "0"],
                               "R1_2" => ["out_1", "out"], "C1_2" => ["out", "0"])
        @test schematic_netlist(L).terminals == ["in", "out"]
        @test count(x -> x isa Port, L.items) == 2
        r1, r2 = (only(filter(x -> x isa Bipole && x.name == n, L.items)) for n in ("R1_1", "R1_2"))
        @test r2.a.x > r1.b.x && r2.a.y == r1.a.y
        @test any(x -> x isa NodeLabel && x.name == "out_1" && isempty(x.label), L.items)  # named, not shown
        @test nodes(layout(lp, lp; connect=[(2, "in") => (1, "out")])) == nodes(L)   # either order
        # no connection: every clashing name gets its part number, labels too
        P = layout(lp, lp)
        @test schematic_netlist(P).terminals == ["in_1", "out_1", "in_2", "out_2"]
        @test occursin(">in<tspan", to_svg(P))
        # shared by name: both terminals stay, with one name
        S = layout(lp, lp; share=[(1, "out") => (2, "in")])
        @test nodes(S) == nodes(L)
        @test [p.label for p in filter(x -> x isa Port, S.items)] == ["in", "out_1", "out_1", "out"]
        tagged = """
          in--R1--@vb--R2--out
        """
        @test nodes(layout(tagged, tagged; share=["vb"]))["R1_2"] == ["in_2", "vb"]
        # column: stacked top to bottom, left edges aligned
        C = layout(lp, lp; direction=:column)
        ys(k) = [x.a.y for x in C.items if x isa Bipole && endswith(x.name, "_$k")]
        @test maximum(ys(2)) < minimum(ys(1))
        @test only(filter(x -> x isa Port && x.name == "in_1", C.items)).at.x ==
              only(filter(x -> x isa Port && x.name == "in_2", C.items)).at.x
        # parts keep their values; settings come from the first part or the keywords
        s1 = ascii_schematic(lp; elements=Dict("R1" => 1e3, "C1" => 1e-9), xscale=1.5)
        s2 = ascii_schematic(lp; elements=Dict("R1" => 2e3, "C1" => 1e-9))
        V = layout(s1, s2; connect=[(1, "out") => (2, "in")], border=false)
        @test Dict(d.name => d.value for d in schematic_netlist(V).devices)["R1_2"] == 2e3
        @test V.xscale == 1.5 && !V.border
        @test nodes([s1 s2]) == nodes(layout(s1, s2)) && [s1; s2] isa Schematic
        # nested layouts and errors
        @test length(schematic_netlist(layout(L, lp)).devices) == 6
        @test_throws ArgumentError layout(lp, lp, lp; connect=[(1, "out") => (3, "in")])
        @test_throws ArgumentError layout(lp, lp; connect=[(1, "vo") => (2, "in")])
        @test_throws ArgumentError layout(lp, lp; direction=:diagonal)
        @test_throws ArgumentError layout(lp, lp; align=:left)
    end

    @testset "quantities in SPICE text" begin
        # shortest text for plain numbers, on every Julia version
        sv = SchematicSVG.spicevalue
        @test sv(1e-12) == "1.0e-12" && sv(2.2e-6) == "2.2e-6" && sv(4700.0) == "4700"
        @test sv(0.1 + 0.2) == "0.3" && sv(1e-5) == "1.0e-5" && sv(-3.3e-9) == "-3.3e-9"
        rc = """
          in--R1--+--out
                  |
                  C1
                  |
                 gnd
        """
        s = ascii_schematic(rc; elements=Dict("R1" => 4.7u"kΩ", "C1" => 10u"μF"))
        @test only(filter(b -> b isa Bipole && b.name == "R1", s.items)).note == "4.7 kΩ"   # drawing keeps units
        txt = spice_netlist(s; external=["in"])
        @test occursin("R1 in out 4700\n", txt) && occursin("C1 out 0 1.0e-5\n", txt)
        @test !occursin("Ω", txt) && !occursin("μ", txt)
        # supplies, MOSFET sizes, sine parameters, gains and subcircuit parameters too
        inv = """
                 vdd
                  |
            +---|P1
            |     |
      in----*     +--out
            |     |
            +---|N1
                  |
                 gnd
        """
        txt = spice_netlist(ascii_schematic(inv); external=["in", "out"], supplies=Dict("vdd" => 5u"V"),
                            elements=Dict("N1" => (model="ald1105n", W=20u"μm", L=10u"μm")))
        @test occursin("VDD vdd 0 DC 5\n", txt) && occursin("MN1 out in 0 0 ald1105n W=2.0e-5 L=1.0e-5\n", txt)
        g = SchematicSVG.spiceline(NetDevice("G1", :G, ["a", "0"], (2u"mS", ("x", "0"))))
        @test g == "G1 a 0 x 0 0.002"
        s1 = SchematicSVG.spiceline(NetDevice("V1", :sV, ["a", "0"], (amplitude=10u"mV", frequency=1u"kHz")))
        @test s1 == "V1 a 0 SIN(0 0.01 1000)"
        # phase: the sixth SIN argument, in degrees (after zero delay and damping)
        s2 = SchematicSVG.spiceline(NetDevice("V1", :sV, ["a", "0"], (amplitude=10u"mV", frequency=1u"kHz", phase=90u"°")))
        @test s2 == "V1 a 0 SIN(0 0.01 1000 0 0 90)"
        s3 = SchematicSVG.spiceline(NetDevice("V1", :sV, ["a", "0"], (amplitude=1, frequency=50, phase=π/2*u"rad")))
        @test s3 == "V1 a 0 SIN(0 1 50 0 0 90)"
        @test SchematicSVG.spiceline(NetDevice("V1", :sV, ["a", "0"], (amplitude=1, phase=-30))) ==
              "V1 a 0 SIN(0 1 1000 0 0 -30)"
        @test SchematicSVG.valuetext((amplitude=10u"mV", frequency=1u"kHz", phase=90u"°"), "Vsig") |>
              t -> endswith(t, ", 90°")
        @test SchematicSVG.paramtext("Rx" => 4.7u"kΩ") == "Rx=4700"
    end
end

@testset "subcircuit blocks" begin
    art = """
a----[p                  s]--R1--gnd
b----[q X1/my_subcircuit  ]
     [                   o]--R2--gnd
"""
    vals = Dict("R1" => 1e3, "R2" => 2e3)
    s = ascii_schematic(art; elements=vals)
    b = only(filter(x -> x isa Block, s.items))
    @test (b.name, b.note, b.label) == ("X1", "my_subcircuit", "X_{1}")
    @test [(p.name, p.side) for p in b.pins] == [("p", :left), ("q", :left), ("s", :right), ("o", :right)]
    @test pin(b, :q) == b.pins[2].at && pin(b, "S") == b.pins[3].at
    @test b.lo.y < minimum(p.at.y for p in b.pins) && b.hi.y > maximum(p.at.y for p in b.pins)
    # nodes in drawing order: left pins top to bottom, then right
    @test occursin("X1 a b n1 n2 my_subcircuit\n", spice_netlist(s))
    svg = to_svg(s)
    @test occursin("<rect", svg) && occursin("my_subcircuit", svg) && occursin(">q</text>", svg)

    # terminal order from the definition: SPICE text, a NamedTuple or a vector
    order(v) = only(filter(startswith("X1"), split(spice_netlist(s; elements=merge(vals, Dict("X1" => v))), '\n')))
    @test order(".subckt my_subcircuit o s q p params: g=2\n.ends") == "X1 n2 n1 b a my_subcircuit"
    @test order((model="other", terminals=["s", "o", "p", "q"], gain=3)) == "X1 n1 n2 a b other gain=3"
    @test order(["q", "p", "o", "s"]) == "X1 b a n2 n1 my_subcircuit"
    @test order("amp2") == "X1 a b n1 n2 amp2"
    @test_throws ArgumentError spice_netlist(s; elements=Dict("X1" => ["p", "q", "s"]))       # o isn't one
    @test_throws ArgumentError spice_netlist(s; elements=Dict("X1" => ["p", "q", "s", "o", "t"]))  # t not drawn
    # annotating with a definition shows its name; a list of terminals keeps the drawn one
    @test only(filter(x -> x isa Block, annotate(s, Dict("X1" => ".subckt amp9 p q s o")).items)).note == "amp9"
    @test only(filter(x -> x isa Block, annotate(s, Dict("X1" => ["p", "q", "s", "o"])).items)).note == "my_subcircuit"

    # only a model, an unnamed (wired) pin, a named but unwired pin; no instance name
    s2 = ascii_schematic("""
  in----[  amp   y]---out
        [      ref]
  """)
    b2 = only(filter(x -> x isa Block, s2.items))
    @test (b2.name, b2.note) == ("", "amp") && [p.name for p in b2.pins] == ["", "y", "ref"]
    txt = @test_logs (:warn, r"not connected") match_mode=:any spice_netlist(s2)
    @test occursin(r"X1 in out n\d+ amp", txt)

    # a missing model name warns; misaligned rows warn; '[' inside a caption is just text
    @test_logs (:warn, r"no subcircuit name") match_mode=:any schematic_netlist(ascii_schematic("a--[p X3 q]--b"))
    @test_logs (:warn, r"same column") match_mode=:any ascii_schematic("a--[p X1  q]--b\nc--[r X2 s]--d")
    cap = ascii_schematic("a--R1--b\n \"[not a box]\"")
    @test !any(x -> x isa Block, cap.items) && any(x -> x isa Caption && x.text == "[not a box]", cap.items)

    # layout: renamed, moved and joined like any other part
    stage = """
in---[a X1/amp_v2  y]---out
bb---[b             ]
     [             z]--+
                       |
                      gnd
"""
    two = layout(stage, stage; connect=[(1, "out") => (2, "in")])
    @test spice_netlist(two) == "* schematic\nX1_1 in bb_1 out_1 0 amp_v2\nX1_2 out_1 bb_2 out 0 amp_v2\n.end\n"
    bs = filter(x -> x isa Block, two.items)
    @test all(b -> b.hi.y - b.lo.y ≈ 3 * 0.8, bs)                   # compacting leaves the box alone
    @test spice_subcircuit(ascii_schematic(stage); name="pair") ==
          ".subckt pair in bb out\nX1 in bb out 0 amp_v2\n.ends pair\n"

    # placed directly, with PinRefs
    blk = Block("X2", Pt(2, 0); left=["in"], right=["out", "fb"], model="buf")
    @test [p.at for p in blk.pins] == [Pt(1, 0.4), Pt(3, 0.4), Pt(3, -0.4)]
    s3 = Schematic([blk, Wire(Pt(0, 0.4), PinRef("X2", :in)), Port(Pt(0, 0.4), "vi", :left),
                    Wire(PinRef("X2", :out), Pt(4, 0.4)), Ground(Pt(4, 0.4)),
                    Wire(pin(blk, :fb), Pt(3.5, -0.4), Pt(3.5, -1)), Ground(Pt(3.5, -1))])
    @test spice_netlist(s3) == "* schematic\nX2 vi 0 0 buf\n.end\n"
    @test_throws ErrorException pin(blk, :nope)
end

@testset "logic gates" begin
    # kinds from names: gate words win over the first-letter kinds
    @test SchematicSVG.kindof("NOR1") == :gate && SchematicSVG.kindof("INV2") == :gate
    @test SchematicSVG.kindof("TG1") == :gate && SchematicSVG.kindof("XNOR3") == :gate
    @test SchematicSVG.kindof("N1") == :nmos && SchematicSVG.kindof("ORx") == :open

    # pins and netlist order
    near(ps, qs) = all(isapprox(p.x, q.x; atol=1e-9) && isapprox(p.y, q.y; atol=1e-9) for (p, q) in zip(ps, qs))
    g = Gate(:nand, "NAND1", Pt(0, 0); n=3)
    @test near([pin(g, p) for p in (:a, :b, :c, :out)], [Pt(-0.5, 0.3), Pt(-0.5, 0), Pt(-0.5, -0.3), Pt(0.5, 0)])
    @test SchematicSVG.gatepinnames(Gate(:inv, "I", Pt(0, 0))) == ["in", "out"]
    tg = Gate(:tg, "TG1", Pt(1, 1))
    @test near([pin(tg, p) for p in (:a, :b, :ng, :pg)], [Pt(0.5, 1), Pt(1.5, 1), Pt(1, 0.6), Pt(1, 1.4)])
    @test_throws ErrorException pin(g, :d)
    @test_throws ArgumentError Gate(:mux, "M", Pt(0, 0))

    # ASCII: inputs from above, the left and below (in that order), output to the right
    s = ascii_schematic("""
        a
        |
    b---NAND1---INV1---y
        |
        c

        pg
        |
    x---TG1---z
        |
        ng
    """)
    gates = filter(x -> x isa Gate, s.items)
    @test [(x.kind, x.n) for x in gates] == [(:nand, 3), (:inv, 1), (:tg, 1)]
    @test spice_netlist(s) == "* schematic\nXNAND1 a b c n1 nand3\nXINV1 n1 y inv\nXTG1 x z ng pg tg\n.end\n"
    svg = to_svg(s)
    @test count("<circle", svg) >= 3                      # NAND, INV and TG bubbles (+ ports)
    @test occursin(" A", svg)                             # the AND-shape arc

    # every shape renders; inverting ones carry a bubble
    for k in SchematicSVG.GATE_KINDS
        x = Gate(k, "G", Pt(0, 0))
        out = to_svg(Schematic([x]))
        @test occursin("<path", out) || occursin("<polygon", out)
        @test occursin("<circle", out) == (SchematicSVG.isinverting(x) || k == :tg)
    end

    # crossbar: ')' crosses without connecting, '*' connects
    dec = ascii_schematic("""
       a1   a0   a0n
       |    |    |
       *----)----)----+
       |    |    |    |
       |    |    *----NAND1---wl
    """)
    @test spice_netlist(dec) == "* schematic\nXNAND1 a1 a0n wl nand2\n.end\n"

    # subcircuits: by elements, matched by pin name or by position
    s2 = ascii_schematic("a---INV1---y"; elements=Dict("INV1" => ".subckt myinv out in"))
    @test spice_netlist(s2) == "* schematic\nXINV1 y a myinv\n.end\n"
    s3 = ascii_schematic("a---INV1---y"; elements=Dict("INV1" => ".subckt inv x z Wp=4u"))
    @test spice_netlist(s3) == "* schematic\nXINV1 a y inv\n.end\n"
    @test_throws ArgumentError schematic_netlist(ascii_schematic("a---INV1---y";
                                                 elements=Dict("INV1" => ".subckt inv x")))
    s4 = ascii_schematic("a---INV1---y"; elements=Dict("INV1" => (model="inv", Wp="6u")))
    @test spice_netlist(s4) == "* schematic\nXINV1 a y inv Wp=6u\n.end\n"

    # a MOSFET's body from elements (tied to the source otherwise)
    sw = ascii_schematic("""
          bl
          |
   wl---|N1
          |
          sn
    """; elements=Dict("N1" => (model="ami06N", W=1.2e-6, body="0")))
    @test spice_netlist(sw) == "* schematic\nMN1 bl wl sn 0 ami06N W=1.2e-6\n.end\n"

    # layout carries gates through
    two = layout("a---INV1---y", "a---INV1---y"; connect=[(1, "y") => (2, "a")])
    @test spice_netlist(two) == "* schematic\nXINV1_1 a y_1 inv\nXINV1_2 y_1 y inv\n.end\n"
end

# The Microelectronics.jl extension, when that package is available.
if Base.find_package("Microelectronics") !== nothing
    include("microelectronics.jl")
end
