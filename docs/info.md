<!---

This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

LIF-16 is an array of 16 leaky integrate-and-fire (LIF) neurons. Spikes go in and come out as
address events: the host sends "neuron *n*, weight *w*" and receives "neuron *n* fired". Each
neuron's registers sit behind their own sky130 clock-gate cell, so a neuron receives clock edges
only on the clocks where it has work to do.

**Neuron.** Each neuron holds an 8-bit membrane potential V (0 to 255, saturating) and a 2-bit
refractory counter r. On a clock where it is enabled it does, in this order:

```
leak       V1 = tick ? max(V - L, 0) : V
integrate  V2 = hit  ? min(max(V1 + w, 0), 255) : V1
fire       spike = hit and V2 >= theta;   V' = spike ? 0 : V2
refractory r' = spike ? R : (tick and r > 0) ? r - 1 : r
```

`hit` is an accepted input event for this neuron while r = 0. An event that reaches a neuron with
r > 0 is dropped and sets DROP. The weight w is 4-bit two's complement (-8 to +7) and comes with
each event; the threshold theta (8-bit), the leak L (0 to 15 per tick) and the refractory period R
(0 to 3 ticks) are shared configuration registers. A tick (one timestep) only lowers V, so spikes
follow input events only. With a linear leak an idle neuron always returns to V = 0, and then its
clock stops.

**Datapath.** One event arrives per clock at most, so the integrate-and-fire step (select the
addressed neuron's V, apply the leak and w with saturation, compare with theta) is computed once and
shared; the neuron that the event hits takes the result. The leak is also computed in every neuron,
since a tick reaches all sixteen.

**Clock gating.** Each neuron's V and r registers are clocked by a `sky130_fd_sc_hd__dlclkp`
integrated clock gate, enabled only for an accepted event, a tick that can still lower V or count r
down, reset or CLEAR. The input stage, configuration registers, spike arbiter and PEEK path run on
the main clock. Writing CTRL.GATE_EN = 0 opens every gate, for comparison; the outputs are
identical either way.

**Spike output.** A spike sets the neuron's pending flag. A round-robin arbiter moves one pending
address per clock to OUT_ADDR with OUT_VALID = 1 and holds it until the host takes it with
OUT_READY. A neuron that fires again while its flag is still pending sets OVERFLOW (sticky); one
spike is sent for both.

**Timing.** In fast mode an event captured on one clock edge can have its spike on OUT_ADDR two
edges later. In slow mode (the reset default) every strobe passes a two-flop synchroniser and acts
once per rising edge, so a microcontroller can drive the pins at any speed; the latency is then 3
clocks.

### Configuration registers

Write: put the value on ui_in, the address on CFG_ADDR, and pulse CFG_WE.

| Addr | Name      | Bits  | Field                                                          | Reset |
|------|-----------|-------|----------------------------------------------------------------|-------|
| 0    | THRESH    | [7:0] | theta, firing threshold                                        | 64    |
| 1    | LEAK_REFR | [3:0] | L, leak per tick                                               | 1     |
| 1    | LEAK_REFR | [5:4] | R, refractory ticks                                            | 1     |
| 2    | CTRL      | [0]   | GATE_EN: 1 = per-neuron clock gating on                        | 1     |
| 2    | CTRL      | [1]   | FAST: 1 = strobes level-sensitive, one event per clock         | 0     |
| 2    | CTRL      | [2]   | CLEAR: 1 zeroes every V, r, pending spike and OVERFLOW         | 0     |
| 3    | -         | -     | reserved, writes ignored                                       | -     |

Reserved bits are ignored. Nothing is read back except through behaviour and PEEK.

### Pins

| Pin         | Name      | Function                                                          |
|-------------|-----------|-------------------------------------------------------------------|
| ui_in[3:0]  | EV_ADDR   | target neuron of an input event; config data [3:0]; peek address  |
| ui_in[7:4]  | EV_WEIGHT | signed weight of the event; config data [7:4]                      |
| uio_in[0]   | IN_VALID  | an input event is on ui_in                                         |
| uio_in[1]   | OUT_READY | the host takes the spike on OUT_ADDR                               |
| uio_in[2]   | CFG_WE    | write ui_in into the register at CFG_ADDR                          |
| uio_in[4:3] | CFG_ADDR  | configuration register select                                      |
| uio_in[5]   | TICK      | one timestep: leak and refractory count-down                       |
| uio_in[6]   | PEEK      | uo_out shows V of neuron ui_in[3:0]; events and writes are ignored |
| uo_out[3:0] | OUT_ADDR  | address of the spike being sent                                    |
| uo_out[4]   | OUT_VALID | a spike is on OUT_ADDR                                             |
| uo_out[5]   | DROP      | the last input event reached a refractory neuron                   |
| uo_out[6]   | OVERFLOW  | a neuron fired again before its last spike was sent (sticky)       |
| uo_out[7]   | ACTIVE    | at least one neuron has work this clock                            |

All uio pins are inputs. While PEEK is high, uo_out[7:0] carries V of the selected neuron one clock
later instead of the flags, and OUT_READY is ignored so that no spike leaves unseen.

## How to test

After reset the chip is in slow mode with theta = 64, L = 1, R = 1 and clock gating on, so it can
be driven directly from the RP2040 on the demo board (or any microcontroller). In slow mode, hold
each strobe high for at least 2 clocks and low for at least 2 clocks, and keep ui_in stable while
IN_VALID or CFG_WE is high.

1. **Reset**: hold rst_n low for at least 10 clocks. uo_out reads 0x00.
2. **Integrate**: set ui_in = 0x73 (neuron 3, weight +7) and pulse IN_VALID nine times. Set
   PEEK = 1 with ui_in[3:0] = 3: uo_out reads 63. Set PEEK = 0.
3. **Fire**: send one more event with weight +1 (ui_in = 0x13). V reaches theta = 64, the neuron
   fires, and uo_out shows OUT_VALID = 1 with OUT_ADDR = 3. Pulse OUT_READY to take the spike.
4. **Refractory**: send another event to neuron 3. DROP goes high: with R = 1 the neuron ignores
   input until the next TICK.
5. **Leak**: write LEAK_REFR = 0x13 (L = 3), give a neuron some potential, pulse TICK and PEEK
   at it: V falls by 3 per tick and stops at 0.
6. **Fast mode**: write CTRL = 0x03. Strobes are now sampled every clock, so an FPGA or a PIO state
   machine can stream one event per clock and receive one spike per clock.

## External hardware

None. The Tiny Tapeout demo board's RP2040 can drive all inputs and read all outputs.
