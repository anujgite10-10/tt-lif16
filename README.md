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

**LIF-16** is a 16-neuron leaky integrate-and-fire (LIF) spiking neural network chip, written in
Verilog for the SkyWater 130 nm process and built through [Tiny Tapeout](https://tinytapeout.com).
Input spikes arrive as address events (a neuron address and a 4-bit signed weight); each neuron
integrates them into an 8-bit membrane potential with a programmable threshold, a linear leak and a
refractory period, and output spikes leave as neuron addresses through a round-robin arbiter. Every
neuron sits behind its own clock gate, so a neuron with nothing to do receives no clock edges. The
design fits two Tiny Tapeout tiles (161 × 226 µm) and meets timing at 50 MHz in all nine timing
corners.

<p align="center">
  <img src="docs/images/chip_annotated.png" alt="GDS render of LIF-16 with the input stage, integrate-and-fire datapath, spike arbiter, 16 neurons, clock gates and I/O pins marked" width="90%">
</p>

<p align="center"><b>3D view:</b> <a href="https://anujgite10-10.github.io/tt-lif16/">anujgite10-10.github.io/tt-lif16</a></p>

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

<p align="center">
  <img src="docs/images/lif16_dynamics.png" alt="Raster of input events and output spikes for 16 neurons, and membrane potential traces of three neurons" width="92%">
</p>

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

### 💤 Clock gating

```
en_i = !GATE_EN | reset | clear | hit_i | (tick & ((L != 0 & V_i != 0) | r_i != 0))
```

<p align="center">
  <img src="docs/images/lif16_clock_gating.png" alt="Neuron clock edges with clock gating on and off at three input event rates" width="88%">
</p>

---

## 🔬 The chip

<p align="center">
  <img src="docs/images/chip_layout_modules.png" alt="Placed and routed LIF-16 with every cell coloured by RTL module, and a bar chart of cell area by module" width="96%">
</p>

| Floorplan and I/O pins | Clock tree (CTS) | Standard-cell density |
|:---:|:---:|:---:|
| <img src="docs/images/chip_floorplan.png" alt="Floorplan with power straps and I/O pins" width="260"> | <img src="docs/images/chip_clock_tree.png" alt="Clock tree with 87 buffers and 16 clock gates" width="260"> | <img src="docs/images/chip_density.png" alt="Standard-cell density heat map" width="260"> |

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

| Build (1x2 tiles unless noted) | Setup slack, tt | Setup slack, ss at max RC |
|---|---|---|
| First build | +7.89 ns | −3.88 ns |
| Timing repair after global routing | +8.49 ns | −2.89 ns |
| 2x2 tiles | +8.60 ns | −2.40 ns |
| Delay cells excluded from place and route | +8.31 ns | −3.62 ns |
| Shorter integrate-and-fire path, with repair after global routing | +6.85 ns | −4.93 ns |
| **Shorter path, reset off the strobes, delay cells excluded (this design)** | **+8.98 ns** | **+1.03 ns** |

| | |
|---|---|
| **Process** | SkyWater 130 nm, `sky130_fd_sc_hd` standard cells |
| **Flow** | Tiny Tapeout `ttsky27a` template, LibreLane 3.0.17 |
| **Tiles** | 1x2 (161.00 × 225.76 µm) |
| **Top module** | `tt_um_anujgite10_10_lif16` |
| **Clock** | 50 MHz (`clock_hz = 50000000`) |

---

## 🔌 Interface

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

### Configuration registers

| Addr | Name | Bits | Field | Reset |
|---|---|---|---|---|
| 0 | THRESH | [7:0] | θ, firing threshold | `0x40` (64) |
| 1 | LEAK_REFR | [3:0] | L, leak per tick | 1 |
| 1 | LEAK_REFR | [5:4] | R, refractory ticks | 1 |
| 1 | LEAK_REFR | [7:6] | reserved | 0 |
| 2 | CTRL | [0] | GATE_EN: 1 = per-neuron clock gating on | 1 |
| 2 | CTRL | [1] | FAST: 1 = strobes level-sensitive, one event per clock | 0 |
| 2 | CTRL | [2] | CLEAR: 1 zeroes every V, r, pending spike and OVERFLOW; self-clearing | 0 |
| 2 | CTRL | [7:3] | reserved | 0 |
| 3 | — | — | reserved | — |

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

---

## 🧪 Verification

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

---

## 📊 Results

| Metric | Value | Source |
|---|---|---|
| Area | 25,173 µm² of logic in 2,437 cells; 75 % core utilisation on 1x2 tiles, tap cells included | post-route metrics |
| Top event rate | 50 M events/s at 50 MHz (one event and one spike per clock); f<sub>max</sub> ≈ 91 MHz typical, ≈ 53 MHz at the slow corner | tests 7 and 14; post-route STA |
| Event-to-spike latency | 2 clocks (fast mode), 3 clocks (slow mode) | test 2, RTL and gate level |
| Neuron clock edges, gating on | 1.25 % / 2.47 % / 6.26 % of ungated at 5 / 25 / 100 % input | RTL simulation, 100,000 clocks per run |

---

<p align="center">
  <sub>Designed by <b>Anuj Gite</b> · <a href="https://tinytapeout.com">Tiny Tapeout</a> · SkyWater 130 nm · MIT license</sub>
</p>
