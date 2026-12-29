# Changelog

All notable changes to SchematicSVG.jl. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/) (before 1.0, minor versions may change
behaviour).

## Unreleased

Changes since v0.7.2.

### Added

- **Microelectronics.jl 2** is supported, as well as version 1.
- **PNG copies for untrusted notebooks**: every schematic now also displays as
  `image/png`, rasterized from its SVG with librsvg. Jupyter shows SVG output only in
  trusted notebooks, so schematics in a notebook from someone else (a submitted
  assignment) used to be missing until its cells were re-run; now an untrusted notebook
  falls back to the PNG, while a trusted one still shows the SVG. `to_png(s; scale)` gives
  the PNG bytes; `SchematicSVG.png_output(false)` turns the copy off and
  `png_output(true; scale=2)` sets its resolution. New dependencies: `Librsvg_jll`,
  `Cairo_jll`, `Glib_jll` (binary libraries, installed automatically).
- **Logic gates**: IEEE symbols for `INV`, `BUF`, `AND`, `NAND`, `OR`, `NOR`, `XOR`,
  `XNOR` (any number of inputs) and the CMOS transmission gate `TG`, as the `Gate`
  primitive and as ASCII words (`NAND1`, `TG1`, …) whose inputs come from the wires
  above, to the left of and below the word. Netlists write them as `X` instances of
  transistor-level subcircuits (`inv`, `nand2`, `tg`, … by default, or as set through
  `elements`); `to_microelectronics` gives `Subckt`s. With `)` crossings and `*`
  junctions this draws crossbar decoders. Gate words are recognized before the
  first-letter kinds, so `NOR1`, `INV1` and `OR1` are now gates rather than an NMOS, a
  current source and an open circuit.
- MOSFET values may give the body node, `(model=…, body="0")`, in SPICE text as well as
  in `to_microelectronics` (it was written as a `BODY=` parameter).
- **Subcircuit instances**: in ASCII drawings a box with `[` and `]` edges, pins named
  inside it beside the brackets, and the instance and subcircuit names in the middle
  (`[p X1/amp s]`); the `Block` primitive elsewhere. Netlists write an `X` line with the
  nodes in the subcircuit's terminal order, taken from a Microelectronics `Subcircuit`,
  `.subckt` text or a list of terminals given in `elements`, or from the drawing (left
  pins, then right pins, top to bottom). `to_microelectronics` gives a `Subckt`.
- **`layout`** combines drawings (ASCII strings or `Schematic`s) in a row or a column.
  Parts join at their terminals with a drawn wire (`connect`) or by name (`share`);
  element and node names used in more than one part get the part number, and supplies
  and ground stay common. `[s1 s2]` and `[s1; s2]` lay out `Schematic`s.
- **Voltage marks**: `+`, `−` and a label across a component or an open circuit. ASCII
  `O` elements (`Ovgs`) reach across blank cells to the terminals or wires at each end;
  CircuiTikZ `v=`, `v^=`, `v<=` and `to[open, v=…]`; the `Voltage` primitive.
- **Current arrows**: ASCII `~i1>`, `<~i1`, `~i1^`, `~i1v` inside a wire; CircuiTikZ `i=`
  and its variants (`i_=`, `i<=`, `i>_=`, …) placed as CircuiTikZ places them; the
  `Current` primitive.
- `layout` names joined nodes after working out every join, so chained joins keep plain
  names (joining `b`–`b` and then `c`–`b` gives nodes `b` and `c`, not `b_1`).
- **Supply rails and compacting in `layout`**: in a row, the parts' V_DD (and other top
  supplies) line up at the top of the figure and V_SS at the bottom, by lengthening the
  vertical wires that lead to them. In a column, each stage's supplies line up on its own
  top and bottom lines, and stages stack `gap` apart from one stage's V_SS line to the next
  stage's V_DD line; a supply with a clear way up (or down) beside the other stages goes on
  to the figure's top (or bottom) rail. Long runs of vertical wire are shortened to one row, before placing
  and again in the finished figure. `rails=false` and `compact=false` turn these off.
- **Node labels**: `label_nodes(s)`, or `nodelabels=true` in `ascii_schematic` and
  `tikz_schematic`, labels every node that doesn't already show a name with its netlist
  name (`n1`, `n2`, …); `nodes=:all` / `nodelabels=:all` also labels ground and supplies.
  `layout(…; nodelabels=true)` labels the combined circuit, including joined nodes.
- **Sinusoidal sources in ASCII drawings**: `SVsig` is a sinusoidal voltage source named
  `Vsig` and `SIb` a sinusoidal current source named `Ib`, with the same direction markers
  as `V` and `I`. Give them `(amplitude=…, frequency=…, offset=…)` or SPICE text such as
  `"SIN(0 10m 1k)"`; the annotation shows "10 mV, 1 kHz".
- **Captions**: ASCII `"text"`, `<"text"` and `"text">`; the `Caption` primitive.
- **`xscale` / `yscale`** spread or tighten a drawing without resizing symbols or text,
  as keywords of `ascii_schematic`, `tikz_schematic` and `Schematic`, and from a
  CircuiTikZ environment's own `xscale=`/`yscale=`. `Schematic(s; kw...)` copies a
  drawing with new settings.
- **Border**: a thick gray frame with rounded corners around every figure, so a drawing
  that runs past the edge of a notebook window is easy to spot (`border=false` turns it
  off).
- **Inferred subcircuit terminals**: `to_subcircuit` and `spice_subcircuit` use the drawn
  terminals (named terminal circles, left to right) when `terminals` isn't given.
  `SchematicNetlist` has a new `terminals` field, and `:terminals` in `external` stands
  for them.
- Documentation site (Documenter.jl), this changelog, and GitHub Actions for tests and
  documentation.

### Changed

- When `xscale`/`yscale` squeeze a drawing, transistor and op-amp leads shorten without
  running into the symbol: a PMOS gate wire stops outside the bubble, and an op-amp keeps
  its inputs in place and slides right. Two-terminal symbols (resistors, capacitors,
  sources, …) whose ends are closer than the symbol is long, because of a small `scale`,
  `xscale` or `yscale`, shrink to fit with a short lead at each end.
- The examples notebook's amplifier subcircuits use inferred terminals (except the
  differential pair, which keeps its explicit order), and it adds a two-stage CS + SF
  amplifier built with `layout`.

### Fixed

- `to_subcircuit` and `spice_subcircuit` no longer warn that the drawing has no ground
  symbol: a subcircuit connects through its terminals and often has none.
- A sinusoid's `phase` (`(amplitude=…, frequency=…, phase=…)`) was dropped from SPICE text;
  it is now the sixth `SIN` argument, in degrees (a plain number is taken as degrees,
  quantities such as `π/2*u"rad"` are converted), and annotations show it ("…, 90°").
- `schematic_netlist`, `spice_netlist` and `to_microelectronics` give every supply in
  `supplies` its source, also one that isn't drawn: a circuit whose V_DD and V_SS are
  used only inside subcircuits (an op-amp drawn as `OA1`, say) lost them before.
- SPICE text no longer contains Unitful's unit strings (such as `4.7 kΩ`), which SPICE
  can't read: quantities are written as plain numbers, by Microelectronics' `qstr` when
  it is loaded and otherwise by a small Unitful extension.
- On Julia 1.13, some values gained rounding noise in SPICE text (`1e-12` became
  `1.0000000000000002e-12`); numbers are now written in their shortest form.
- Tests that used the unexported `Opamp` now use `SchematicSVG.Opamp`.
- Loading the Microelectronics extension could fail with
  ``UndefVarError: `SchematicSVGMicroelectronicsExt` not defined in `Main` ``, depending
  on how it was loaded; the extension modules no longer carry docstrings.
