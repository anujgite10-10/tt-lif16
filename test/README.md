# LIF-16 testbench

Plain Verilog, run with [Icarus Verilog](https://steveicarus.github.io/iverilog/). No cocotb or Python.

| File | What it is |
|---|---|
| `tb.v` | self-checking testbench: tests 1-15 of the spec, the measurement workloads and the trace |
| `lif16_model.v` | cycle-accurate reference model, written from the spec with integer arithmetic |
| `lif16_clkgate_model.v` | behavioural model of `src/lif16_clkgate.v` for RTL simulation |
| `Makefile` | the targets below |

The model runs beside the chip and must agree with it on `uo_out` on every clock. In RTL simulation
every neuron's V and r are compared on every clock as well, and each directed test also checks
hand-computed results.

## How to run

```sh
make                 # RTL simulation, tests 1-15; writes results.xml and tb.fst
make GATES=yes       # the same tests on gate_level_netlist.v (test 16)
make workload        # 5 / 25 / 100 % input activity, clock gating on and off: events, spikes, clock edges
make workload VCD=1  # the same, dumping workload_<activity>_gate<0|1>.vcd for power analysis
make trace           # trace.csv: the first 4,000 clocks of the 25 % workload
make clean
```

`make` fails if any test fails. For the gate-level run, harden the project and copy
`runs/wokwi/final/pnl/tt_um_anujgite10_10_lif16.pnl.v` to `test/gate_level_netlist.v`, with
`PDK_ROOT` pointing at a sky130A install; the Tiny Tapeout GL test action does this on GitHub.

## Waveforms

`tb.fst` holds the directed tests 1-13 (the random tests are not dumped, to keep it small):

```sh
gtkwave tb.fst tb.gtkw
surfer tb.fst
```
