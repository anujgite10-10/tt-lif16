/*
 * LIF-16 neuron
 * Copyright (c) 2026 Anuj Gite
 * SPDX-License-Identifier: MIT
 *
 * One leaky integrate-and-fire neuron. Its membrane potential V (8-bit) and
 * refractory counter r (2-bit) are clocked through the neuron's own clock
 * gate, so a neuron with nothing to do receives no clock edges at all.
 *
 * On a clock where it is enabled, the neuron does, in order:
 *   leak       V1 = tick ? max(V - L, 0) : V
 *   integrate  V2 = hit  ? min(max(V1 + w, 0), 255) : V1
 *   fire       spike = hit & (V2 >= theta);  V' = spike ? 0 : V2
 *   refractory r' = spike ? R : (tick & r > 0) ? r - 1 : r
 * where hit is an accepted input event for this neuron while r = 0.
 *
 * At most one event arrives per clock, so integrate and fire are computed once,
 * for the addressed neuron, in project.v. They come back here already resolved:
 * vw is the V that the event leaves behind (0 if the neuron fires, else V2) and
 * rw the r (R if it fires, else 0), so the neuron only chooses between them and
 * its own leak with hit, which is known early in the clock. The leak itself is
 * per neuron, since a tick reaches all sixteen.
 */

`default_nettype none

module lif16_neuron (
    input  wire       clk,         // main clock; reaches V and r only through the gate
    input  wire       rst,         // synchronous reset (forces the gate open)
    input  wire       clear,       // CLEAR pulse (forces the gate open)
    input  wire       gate_en,     // CTRL.GATE_EN; 0 keeps the gate open on every clock
    input  wire       hit,         // an accepted input event for this neuron (r = 0)
    input  wire       tick,        // timestep: leak and refractory count-down
    input  wire [3:0] leak,        // L, subtracted on each tick
    input  wire [7:0] vw,          // V after this clock's event: spike ? 0 : V2
    input  wire [1:0] rw,          // r after this clock's event: spike ? R : 0
    output wire [7:0] v,           // membrane potential V
    output wire       refractory,  // r > 0: input events to this neuron are dropped
    output wire       work         // the neuron changes state at the next clock edge
);

  reg [7:0] v_q;
  reg [1:0] r_q;

  assign refractory = |r_q;

  // Work for this clock: an accepted event, or a tick that can still lower V
  // or count r down. A neuron at rest (V = 0, r = 0) has no work, so its clock
  // stops; with a linear leak every neuron reaches rest within ceil(V/L) ticks.
  assign work = hit | (tick & (((|leak) & (|v_q)) | refractory));

  // Clock enable, built only from registers: the input stage, the configuration
  // registers, and this neuron's own V and r. Reset and CLEAR force it on, since
  // a gated neuron would otherwise never see the synchronous reset.
  wire en = ~gate_en | rst | clear | work;

  wire gclk;
  lif16_clkgate u_cg (
      .clk (clk),
      .en  (en),
      .gclk(gclk)
  );

  // Leak: V1 = max(V - L, 0) on a tick. A hit never happens while r > 0, and on
  // a hit the event's result (vw, rw) already includes this clock's leak.
  wire [8:0] v_sub = {1'b0, v_q} - {5'b0, leak};
  wire [7:0] v1    = tick ? (v_sub[8] ? 8'd0 : v_sub[7:0]) : v_q;

  wire [7:0] v_next = hit ? vw : v1;
  wire [1:0] r_next = hit ? rw : ((tick & refractory) ? r_q - 2'd1 : r_q);

  always @(posedge gclk) begin
    if (rst | clear) begin
      v_q <= 8'd0;
      r_q <= 2'd0;
    end else begin
      v_q <= v_next;
      r_q <= r_next;
    end
  end

  assign v = v_q;

endmodule
