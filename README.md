# LIF-16: event-driven spiking neuron array

<p align="center">
  <a href="https://github.com/anujgite10-10/tt-lif16/actions/workflows/test.yaml"><img src="https://github.com/anujgite10-10/tt-lif16/actions/workflows/test.yaml/badge.svg" alt="test"></a>
  <a href="https://github.com/anujgite10-10/tt-lif16/actions/workflows/gds.yaml"><img src="https://github.com/anujgite10-10/tt-lif16/actions/workflows/gds.yaml/badge.svg" alt="gds"></a>
  <a href="https://github.com/anujgite10-10/tt-lif16/actions/workflows/docs.yaml"><img src="https://github.com/anujgite10-10/tt-lif16/actions/workflows/docs.yaml/badge.svg" alt="docs"></a>
  <img src="https://img.shields.io/badge/PDK-SkyWater%20130%20nm-22D3EE" alt="SkyWater 130 nm">
  <img src="https://img.shields.io/badge/Tiny%20Tapeout-1x2%20tiles-A78BFA" alt="Tiny Tapeout 1x2">
  <img src="https://img.shields.io/badge/HDL-Verilog-F472B6" alt="Verilog">
  <img src="https://img.shields.io/badge/license-MIT-8B949E" alt="MIT license">
</p>

> *Sixteen silicon neurons that sleep until a spike arrives.*

**LIF-16** is a 16-neuron **leaky integrate-and-fire** array for SkyWater 130 nm, built through
[Tiny Tapeout](https://tinytapeout.com). Spikes enter and leave as **address events**, the way
biological axons carry them, and every neuron sits behind **its own clock gate**: a neuron gets clock
edges only on the clocks where it has work to do, so an idle network costs almost nothing.

The goal is working GDSII plus three measured results (energy per spike, top event rate and area),
each with clock gating on and off.

---

## 🧠 At a glance

| | |
|---|---|
| **Neurons** | 16, addressed 0 to 15 |
| **Membrane potential V** | 8-bit unsigned, saturating at 0 and 255 |
| **Synaptic weight w** | 4-bit signed, −8 to +7, sent with each input event |
| **Threshold θ** | 8-bit, programmable, reset value 64 |
| **Leak** | linear, L = 0 to 15 subtracted on each tick |
| **After a spike** | V resets to 0, then R = 0 to 3 refractory ticks |
| **Input** | one event per clock (fast mode): neuron address + weight |
| **Output** | one spike address per clock, round-robin, valid/ready handshake |
| **Clock** | 50 MHz |
| **Clock gating** | one `sky130_fd_sc_hd__dlclkp` per neuron, switchable off for comparison |
| **Size** | 2,437 cells after place and route, 1x2 Tiny Tapeout tiles |

---

## ⚡ The neuron

Each neuron changes state only on a clock where it is enabled, and each change is **leak, then
integrate, then fire**, in a single cycle, in integers:

$$
V_1 = \begin{cases} \max(V - L,\ 0) & \text{on a tick} \\ V & \text{otherwise} \end{cases}
\qquad
V_2 = \begin{cases} \min(\max(V_1 + w,\ 0),\ 255) & \text{on a hit} \\ V_1 & \text{otherwise} \end{cases}
$$

$$
\text{spike} = \text{hit} \wedge (V_2 \ge \theta), \qquad
V' = \begin{cases} 0 & \text{if spike} \\ V_2 & \text{otherwise} \end{cases}, \qquad
r' = \begin{cases} R & \text{if spike} \\ r - 1 & \text{on a tick, if } r > 0 \\ r & \text{otherwise} \end{cases}
$$

A **hit** is an accepted input event for this neuron while r = 0; an event that reaches a refractory
neuron is dropped and raises `DROP`. A tick can only lower V, so spikes follow input events only.
The leak is **linear** on purpose: V reaches 0 within ⌈V/L⌉ ticks, so every idle neuron returns to
rest, and then its clock stops for good. (A shift leak, V − V≫k, stalls above zero once V≫k rounds
to 0.)

<p align="center">
  <img src="docs/images/lif16_dynamics.png" alt="Raster of input events and output spikes for 16 neurons, and membrane potential traces of three neurons" width="92%">
</p>

<sub>**RTL simulation of the chip, 25 % input activity** (`make trace`): every clock an event arrives
with probability 0.25 for a random neuron with weight +1 to +7; θ = 64, L = 1, R = 1, a tick every
100 clocks. **a**, input events (dots) and output spikes (bars) over the first 80 µs: 1,000 events
give 43 spikes. **b**, membrane potential of the three busiest neurons: a step up for each event, a
small step down on each tick, and back to 0 when V reaches θ. The reference model's V matched the
chip's on every clock.</sub>

---

## 🔭 Architecture

```mermaid
%%{init: {"theme": "base", "themeVariables": {"fontFamily": "Inter, Segoe UI, Helvetica, Arial, sans-serif", "fontSize": "14px", "primaryColor": "#ffffff", "primaryTextColor": "#1f2328", "primaryBorderColor": "#1f2328", "lineColor": "#57606a", "edgeLabelBackground": "#eaeef2", "tertiaryColor": "#f6f8fa"}}}%%
flowchart TB
    PIN_IN["<b>Host to chip</b><br/>ui_in[7:0] · IN_VALID · TICK<br/>CFG_WE · CFG_ADDR · PEEK · OUT_READY"]

    subgraph IN["Input stage · always on"]
        direction LR
        REG["Input register<br/>Edge 0, every clock"] --> SYNC["Slow-mode<br/>synchroniser"] --> DEC["Command decode<br/>event · tick · write · take"] --> CONF["Config registers<br/>THRESH · LEAK_REFR · CTRL"]
    end

    subgraph CORE["16 LIF neurons"]
        direction TB
        subgraph PER["per neuron, × 16"]
            direction LR
            ICG["Clock gate<br/>sky130_fd_sc_hd__dlclkp"] -->|gated clock| VR[("V 8 b · r 2 b")] --> LEAK["Leak<br/>max(V − L, 0)"]
        end
        subgraph SHARED["shared: one event per clock"]
            direction LR
            SEL["V of the<br/>addressed neuron"] --> ADD["− L on a tick, + w<br/>saturate 0 … 255"] --> CMP{"V2 ≥ θ ?"}
        end
        PER -->|"V, r > 0"| SHARED
        SHARED -.->|"V′, r′ as data"| PER
    end

    subgraph ARB["Spike arbiter · always on"]
        direction LR
        PEND["16 pending flags<br/>set wins over clear"] --> RR["Round-robin pick<br/>after the last one sent"] --> OREG["Output register<br/>valid / ready"]
    end

    PEEK["PEEK<br/>V of neuron ui_in[3:0]"]
    PIN_OUT["<b>Chip to host</b><br/>uo_out: OUT_ADDR · OUT_VALID<br/>DROP · OVERFLOW · ACTIVE"]

    PIN_IN --> IN
    IN -->|"event · tick · w · θ · L · R · clock enables"| CORE
    CORE -->|spikes| ARB
    CORE -->|V| PEEK
    ARB --> PIN_OUT
    PEEK --> PIN_OUT

    classDef pins fill:#eaeef2,stroke:#57606a,color:#1f2328
    classDef gate fill:#fff1db,stroke:#b35c00,color:#1f2328
    classDef spike fill:#fbe7f1,stroke:#a3166f,color:#1f2328
    classDef data fill:#e3eefa,stroke:#1f4e79,color:#1f2328
    classDef plain fill:#ffffff,stroke:#57606a,color:#1f2328
    class PIN_IN,PIN_OUT pins
    class ICG gate
    class PEND,RR,OREG spike
    class SEL,ADD,CMP data
    class REG,SYNC,DEC,CONF,VR,LEAK,PEEK plain
    style IN fill:#f6f8fa,stroke:#57606a,color:#1f2328
    style CORE fill:#fffaf3,stroke:#b35c00,color:#1f2328
    style PER fill:#ffffff,stroke:#d0a060,color:#1f2328
    style SHARED fill:#f3f8fd,stroke:#1f4e79,color:#1f2328
    style ARB fill:#fdf5f9,stroke:#a3166f,color:#1f2328
```

- **Input stage (always on).** Captures every pin on every clock (Edge 0). In slow mode each strobe
  goes through a two-flop synchroniser and acts once per rising edge; the data bits travel with the
  strobe, so an action always uses the data that was on the pins when its strobe was first seen.
  Holds the configuration registers and makes the one-clock CLEAR pulse.
- **Integrate and fire (shared).** At most one event arrives per clock, so the leak-add-saturate-compare
  step is built once for the addressed neuron instead of sixteen times. In Yosys this cut the cell
  area by 26 %, from 21,167 µm² to 15,634 µm², and it is what lets the design fit 1x2 tiles. The
  result goes back to the neurons as data (the V and r the event leaves behind), and each neuron
  takes it only if the event hit it.
- **16 neurons.** Each holds V (8 bits) and r (2 bits) behind its own `sky130_fd_sc_hd__dlclkp`
  integrated clock gate, plus its own leak subtractor, since a tick reaches all of them at once.
- **Spike arbiter (always on).** A spike sets its neuron's pending flag; the arbiter moves one pending
  address per clock to `OUT_ADDR`, round-robin from the address after the last one sent, and holds it
  until the host takes it.
- **PEEK.** Reads any neuron's V on `uo_out`, one clock after the request.

### 💤 Clock gating: idle neurons sleep

The enable for neuron *i* is built only from registers (the input stage, the configuration and the
neuron's own V and r), so it is settled long before the gate's latch closes:

```
en_i = !GATE_EN | reset | clear | hit_i | (tick & ((L != 0 & V_i != 0) | r_i != 0))
```

Reset and CLEAR force every gate open, since a gated neuron would otherwise never see the synchronous
reset. The cell is instantiated by name inside a small wrapper (`src/lif16_clkgate.v`), so synthesis
can neither swap nor remove it; RTL simulation uses a behavioural model of the same wrapper.

<p align="center">
  <img src="docs/images/lif16_clock_gating.png" alt="Neuron clock edges with clock gating on and off at three input event rates" width="88%">
</p>

<sub>**Clock edges that reach the neuron registers** (`make workload`, RTL simulation): 100,000
clocks per run, events on 5 %, 25 % or 100 % of clocks to random neurons with weight +1 to +7, θ = 64,
L = 1, R = 1, a tick every 100 clocks, the same stimulus with gating on and off. With gating on, the
16 neurons together see 1.25 %, 2.47 % and 6.26 % of the 1.6 million edges an ungated array gets:
80×, 41× and 16× fewer. The outputs are identical either way (test 15).</sub>

---

## 🔬 The chip

### Layout by RTL module

<p align="center">
  <img src="docs/images/chip_layout_modules.png" alt="Placed and routed LIF-16 with every cell coloured by RTL module, and a bar chart of cell area by module" width="96%">
</p>

<sub>**Placed and routed LIF-16 on SkyWater 130 nm** (Tiny Tapeout 1x2 tiles, 161 × 226 µm). Every
standard cell is drawn at its placed location and coloured by the RTL module it was synthesised
from; N0–N15 mark the centre of each neuron, and the 16 outlined yellow cells are the per-neuron
clock gates. Right: standard-cell area by module, fill, decap and tap cells excluded. The sixteen
neurons take 54 % of the 25,173 µm² of logic, the shared integrate-and-fire datapath with the flags
and PEEK mux 16 %.</sub>

| Floorplan and I/O pins | Clock tree (CTS) | Standard-cell density |
|:---:|:---:|:---:|
| <img src="docs/images/chip_floorplan.png" alt="Floorplan with power straps and I/O pins" width="260"> | <img src="docs/images/chip_clock_tree.png" alt="Clock tree with 87 buffers and 16 clock gates" width="260"> | <img src="docs/images/chip_density.png" alt="Standard-cell density heat map" width="260"> |
| 19 input and 24 output pins on the top edge; four VPWR and four VGND straps on met4 | 87 clock buffers (red) and 16 clock gates (orange) clock 244 flip-flops (yellow); each gate drives only its own neuron's V and r | Local utilisation in 10 µm bins: 0.73 on average, up to 1.0 |

<sub>All four figures are drawn with Python (matplotlib) from the final DEF of the Tiny Tapeout GDS
run, which the `gds` workflow publishes to the [`layout-data`](https://github.com/anujgite10-10/tt-lif16/tree/layout-data) branch with the
flow's metrics and timing reports. Cell sizes come from the `sky130_fd_sc_hd` LEF; each cell's module
comes from its instance name, kept by synthesising every module before flattening
(`SYNTH_HIERARCHY_MODE = deferred_flatten` in `src/config.json`).</sub>

### GDS render

<p align="center">
  <img src="docs/images/gds_render.png" alt="LIF-16 layout on two Tiny Tapeout tiles, rendered from the GDS" width="46%">
</p>

Rendered from the GDS by the Tiny Tapeout action and committed back to `docs/images/gds_render.png`
on every push to `main`. Explore the same GDS in 3D at
**[anujgite10-10.github.io/tt-lif16](https://anujgite10-10.github.io/tt-lif16/)**.

### Sign-off

| Check (Tiny Tapeout GDS run) | Result |
|---|---|
| DRC (Magic), routing DRC, LVS, antenna | 0 errors, 0 violations |
| Tiny Tapeout precheck | pass |
| Gate-level simulation of the routed netlist | tests 1–15 pass, 0 chip-model mismatches |
| Setup at 50 MHz, all 9 corners | **0 violations**, worst slack +1.03 ns |
| Hold, all 9 corners | **0 violations**, worst slack +0.12 ns |
| Typical corner (tt, 25 °C, 1.80 V) | setup slack +8.98 ns: f<sub>max</sub> ≈ 91 MHz |
| Slow corner (ss, 100 °C, 1.60 V) | setup slack +1.52 ns (+1.03 ns at maximum wire RC): f<sub>max</sub> ≈ 54 MHz (53 MHz) |
| Utilisation | 75 % of the 34,255 µm² core (2,437 logic cells) |
| Max-slew and max-capacitance checks | warnings only: 175 slew at the typical corner; 870 slew and 11 capacitance at the slow corner |

### Timing closure

The first build met 50 MHz at the typical corner but missed it at the slow corner by 3.9 ns. The
worst-path reports (published with the layout data) showed two causes. The path itself was long:
V gathered after the leak, then add, saturate and compare, then *fire* fanned out to 160
multiplexers. And the resizer had used the delay cell `clkdlybuf4s25_1` for 107 of its 115 fanout
buffers; four of them sat on the worst path, 4.4 ns of its 24.4 ns at the slow corner (nine, 12.0 ns
of 25.5 ns, in the build with only the shorter path). Each fix alone fell short; together they
closed it:

| Build (1x2 tiles unless noted) | Setup slack, tt | Setup slack, ss at max RC |
|---|---|---|
| First build | +7.89 ns | −3.88 ns |
| Timing repair after global routing | +8.49 ns | −2.89 ns |
| 2x2 tiles | +8.60 ns | −2.40 ns |
| Delay cells excluded from place and route | +8.31 ns | −3.62 ns |
| Shorter integrate-and-fire path, with repair after global routing | +6.85 ns | −4.93 ns |
| **Shorter path, reset off the strobes, delay cells excluded (this design)** | **+8.98 ns** | **+1.03 ns** |

- **Delay cells out.** `src/config.json` excludes `clkdlybuf4s*` and `dlymetal6s*` from synthesis
  and place and route (`EXTRA_EXCLUDED_CELLS`); hold fixing still has the `dlygate4sd*` cells.
- **A shorter path, with the same behaviour.** V is selected from its register instead of after the
  leak, the spike decision comes from one add beside the V2 add instead of after saturation, and it
  returns to the neurons as data rather than as the select of 160 multiplexers. TICK and the
  one-hot event select are no longer gated with reset, which kept the heavily loaded reset net on
  the path. Tests 1–15 compare every V and r with the reference model on every clock, before and
  after.

| | |
|---|---|
| **Process** | SkyWater 130 nm, `sky130_fd_sc_hd` standard cells |
| **Flow** | Tiny Tapeout `ttsky27a` template, LibreLane 3.0.17 |
| **Tiles** | 1x2 (161.00 × 225.76 µm) |
| **Top module** | `tt_um_anujgite10_10_lif16` |
| **Clock** | 50 MHz (`clock_hz = 50000000`) |

---

## 🔌 Talking to the array

### Pins

| Pin | Dir | Name | Function |
|---|---|---|---|
| `ui_in[3:0]` | in | EV_ADDR | target neuron of an input event; config data [3:0]; peek address |
| `ui_in[7:4]` | in | EV_WEIGHT | signed weight of the event; config data [7:4] |
| `uio_in[0]` | in | IN_VALID | an input event is on `ui_in` |
| `uio_in[1]` | in | OUT_READY | the host takes the spike on `OUT_ADDR` |
| `uio_in[2]` | in | CFG_WE | write `ui_in` into the register at `CFG_ADDR` |
| `uio_in[4:3]` | in | CFG_ADDR | configuration register select |
| `uio_in[5]` | in | TICK | one timestep: leak and refractory count-down |
| `uio_in[6]` | in | PEEK | `uo_out` shows V of neuron `ui_in[3:0]`; events and writes are ignored |
| `uio_in[7]` | in | — | unused |
| `uo_out[3:0]` | out | OUT_ADDR | address of the spike being sent |
| `uo_out[4]` | out | OUT_VALID | a spike is on `OUT_ADDR` |
| `uo_out[5]` | out | DROP | the last input event reached a refractory neuron |
| `uo_out[6]` | out | OVERFLOW | a neuron fired again before its last spike was sent; sticky until CLEAR or reset |
| `uo_out[7]` | out | ACTIVE | at least one neuron has work this clock |
| `uio_out`, `uio_oe` | out | — | tied to 0: all eight `uio` pins are inputs |

While PEEK is high, `uo_out[7:0]` carries V of the selected neuron instead of the flags, and
`OUT_READY` is ignored, so no spike leaves while `OUT_ADDR` is hidden.

### Configuration registers

| Addr | Name | Bits | Field | Reset |
|---|---|---|---|---|
| 0 | THRESH | [7:0] | θ, firing threshold | `0x40` (64) |
| 1 | LEAK_REFR | [3:0] | L, leak per tick | 1 |
| 1 | LEAK_REFR | [5:4] | R, refractory ticks | 1 |
| 1 | LEAK_REFR | [7:6] | reserved, write 0 | 0 |
| 2 | CTRL | [0] | GATE_EN: 1 = per-neuron clock gating on | 1 |
| 2 | CTRL | [1] | FAST: 1 = strobes level-sensitive, one event per clock | 0 |
| 2 | CTRL | [2] | CLEAR: write 1 to zero every V, r, pending spike and OVERFLOW; self-clearing | 0 |
| 2 | CTRL | [7:3] | reserved, write 0 | 0 |
| 3 | — | — | reserved; writes are ignored | — |

After reset `LEAK_REFR = 0x11` and `CTRL = 0x01`: gating on, slow mode, so a microcontroller can
drive the chip straight away.

### Timing

| Situation | Rule |
|---|---|
| Fast mode (`FAST = 1`) | `IN_VALID`, `CFG_WE`, `TICK` and `OUT_READY` are sampled every clock: high for *n* clocks means *n* actions |
| Slow mode (`FAST = 0`) | each strobe passes a two-flop synchroniser and acts once per rising edge, however long it stays high |
| Edge 0 | `ui_in` and the strobes are captured in the input register |
| Edge 1 | the addressed neuron leaks, integrates and fires; a spike sets its pending flag |
| Edge 2 | the arbiter puts the next pending address on `OUT_ADDR` with `OUT_VALID = 1` |
| Event-to-spike latency | **2 clocks** after capture in fast mode, **3 clocks** in slow mode (measured) |
| Event and tick in one clock | leak first, then integrate |
| `OUT_READY` low | `OUT_VALID` and `OUT_ADDR` hold until `OUT_READY` is high (fast) or rises (slow) |
| A neuron fires while its flag is pending | `OVERFLOW` is set; one spike is sent for both |
| A neuron fires in the clock its flag is cleared | the new spike is kept: set wins over clear |
| PEEK | `uo_out` shows V one clock after PEEK and the address are captured |

In slow mode hold each strobe high and low for at least 2 clocks, and keep `ui_in` stable while
`IN_VALID` or `CFG_WE` is high.

---

## 🧪 Verification

The tests are **plain Verilog**: a self-checking testbench (`test/tb.v`) and a cycle-accurate
reference model (`test/lif16_model.v`) written from the spec with integer arithmetic, sharing no code
with the RTL. The model runs beside the chip and the two must agree on `uo_out` **on every clock**;
in RTL simulation every neuron's V and r are compared on every clock too. Each directed test also
checks hand-computed answers.

| # | Test | What it checks | RTL | Gate level |
|---|---|---|---|---|
| 1 | reset | registers, V, r and flags after `rst_n`, also with the gates closed | ✅ | ✅ |
| 2 | integrate_fire | events summing to θ: exactly one spike, right address, V = 0 after; latency | ✅ | ✅ |
| 3 | saturation | +7 events past 255 saturate (and fire), −8 events hold V at 0 | ✅ | ✅ |
| 4 | leak_to_zero | V falls by L per tick, stops at 0, ACTIVE goes low | ✅ | ✅ |
| 5 | refractory | events during the R ticks after a spike are dropped, DROP set | ✅ | ✅ |
| 6 | same_clock | event and tick in one clock: leak before add, both modes | ✅ | ✅ |
| 7 | all_fire | all 16 neurons fire; 16 spikes leave on 16 consecutive clocks, round-robin | ✅ | ✅ |
| 8 | backpressure | `OUT_READY` low for 50 clocks: output holds, nothing lost | ✅ | ✅ |
| 9 | overflow | firing twice before the spike leaves sets OVERFLOW (sticky); set wins over clear | ✅ | ✅ |
| 10 | peek | PEEK on every neuron, one-clock timing; events and writes ignored | ✅ | ✅ |
| 11 | slow_strobes | strobes held 1 to 20 clocks in slow mode: one action per rising edge | ✅ | ✅ |
| 12 | config | every field of every register, reserved bits and address 3 | ✅ | ✅ |
| 13 | clear | CLEAR mid-run zeroes V, r, pending flags and OVERFLOW; config kept | ✅ | ✅ |
| 14 | random | 100,000 clocks of random events, ticks, writes, PEEKs and handshakes, 2 fixed seeds | ✅ | ✅ |
| 15 | gating_equivalence | test 14 with `GATE_EN = 0` and `1`: identical outputs, clock for clock | ✅ | ✅ |
| 16 | gate_level | tests 1–15 on the netlist | — | ✅ |

Over the 100,000 random clocks the stimulus produced 41,595 events (4,532 dropped by refractory
neurons), 3,038 ticks, 1,765 spikes and 39 merged spikes, with zero chip-model mismatches. Three
deliberately injected bugs (no saturation, a missing leak term in the clock enable, clear winning
over set in the arbiter) each failed several tests.

Run them with [Icarus Verilog](https://steveicarus.github.io/iverilog/):

```sh
cd test
make                 # RTL, tests 1-15, writes results.xml
make GATES=yes       # the same tests on gate_level_netlist.v (the GL test action copies it in)
make workload        # the six measurement workloads: 5/25/100 % activity, gating on and off
make trace           # trace.csv: inputs, spikes and V of every neuron for 4,000 clocks
```

On GitHub, `test` runs the RTL suite on every push, and `gds` hardens the design, runs the
Tiny Tapeout precheck and runs the same testbench on the routed gate-level netlist.

---

## 📊 Results so far

| Metric | Value | Source |
|---|---|---|
| Area | 25,173 µm² of logic in 2,437 cells; 75 % core utilisation on 1x2 tiles, tap cells included | post-route metrics |
| Top event rate | 50 M events/s at 50 MHz (one event and one spike per clock); f<sub>max</sub> ≈ 91 MHz typical, ≈ 53 MHz at the slow corner | tests 7 and 14; post-route STA |
| Event-to-spike latency | 2 clocks (fast mode), 3 clocks (slow mode) | test 2, RTL and gate level |
| Neuron clock edges, gating on | 1.25 % / 2.47 % / 6.26 % of ungated at 5 / 25 / 100 % input | `make workload` |

**Still to measure:** energy per spike and per input event, with gating on and off. `make workload
GATES=yes VCD=1` runs the three activity levels on the routed netlist and writes the VCD files for
OpenSTA's power analysis with the routed parasitics; the event and spike counts it prints are the
denominators. (The flow's own power report uses default switching activity, which ignores clock
gating, so it is not used here.)

---

## 🧩 Design notes

Where the implementation makes a choice the spec leaves open, or where a spec test had to be adapted:

- **Shared integrate-and-fire, built for timing.** The leak, add, saturate and compare are computed
  once per clock for the addressed neuron. Everything that does not depend on V (w − L and
  w − L − θ) is ready early in the clock, so once V is selected one add gives V2 and a second add,
  in parallel, gives the spike decision: since θ ≤ 255, V2 ≥ θ exactly when θ = 0 or V1 + w ≥ θ,
  with no need to saturate first. The spike decision then travels as data, not as the select of
  160 multiplexers. Behaviour is identical to computing it per neuron (tests 1–15 compare every V
  and r with the reference model on every clock); area drops 26 %.
- **V never rests at 255.** Since θ ≤ 255, a V that saturates at 255 always meets θ and fires. Test 3
  therefore checks upper saturation through the spike (a wrap would not fire) and checks V = 254
  just below θ = 255.
- **"All 16 neurons spike in one clock" cannot happen** with one input event per clock. Test 7 fires
  all 16 back to back with `OUT_READY` low, then checks that 16 spikes leave on 16 consecutive clocks
  in round-robin order.
- **Slow-mode latency is 3 clocks**, below the spec's estimate of about 5.
- **PEEK pauses the output handshake**, so a spike is never taken while `OUT_ADDR` is hidden.
- **CLEAR also drops a spike waiting on `OUT_ADDR`** (`OUT_VALID` goes low); it takes effect the
  clock after the write, and events in that clock are discarded. DROP is not cleared.
- **A hit uses r before the tick:** an event in the same clock as the tick that ends the refractory
  period is still dropped.
- **Reset is synchronised** with two flops, so it takes effect two clocks after `rst_n` falls. It
  overrides every register, so TICK and the event select are not gated with it; ACTIVE is held low
  during reset instead.
- **`IN_VALID` and `CFG_WE` in the same clock** both act on the same `ui_in` byte; avoid it.
- **Verilog-only verification.** The spec planned cocotb; this repository keeps everything in
  Verilog, and the CI checks `results.xml` without Python.

---

## 🗂️ Repository layout

```
src/
  project.v           top module tt_um_anujgite10_10_lif16: pins, shared datapath, flags, PEEK
  lif16_ctrl.v        input register, synchroniser, command decode, configuration registers
  lif16_neuron.v      one neuron: leak, V and r registers behind its clock gate
  lif16_clkgate.v     wrapper around sky130_fd_sc_hd__dlclkp_2
  lif16_arbiter.v     pending flags, round-robin pick, output register, OVERFLOW
  config.json         Tiny Tapeout / LibreLane configuration
test/
  tb.v                self-checking testbench, tests 1-15, workloads, trace
  lif16_model.v       cycle-accurate reference model
  lif16_clkgate_model.v  behavioural clock gate for RTL simulation
  Makefile            make / make GATES=yes / make workload / make trace
docs/
  info.md             Tiny Tapeout datasheet page
  images/             simulation figures, chip layout figures, GDS render
info.yaml             Tiny Tapeout project description and pinout
```

---

<p align="center">
  <sub>Designed by <b>Anuj Gite</b> · <a href="https://tinytapeout.com">Tiny Tapeout</a> · SkyWater 130 nm · MIT license</sub>
</p>
