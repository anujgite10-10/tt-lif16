/*
 * LIF-16 spike arbiter
 * Copyright (c) 2026 Anuj Gite
 * SPDX-License-Identifier: MIT
 *
 * Always on (main clock). A spike sets its neuron's pending flag (Edge 1); the
 * arbiter moves one pending address per clock into the output register behind
 * OUT_ADDR / OUT_VALID (Edge 2), round-robin from the address after the last
 * one sent, and holds it there until the host takes it.
 *
 *   - A neuron that fires while its flag is still pending sets OVERFLOW
 *     (sticky until CLEAR or reset); one spike is sent for both.
 *   - A neuron that fires in the clock its flag is cleared keeps the new
 *     spike: set wins over clear.
 */

`default_nettype none

module lif16_arbiter (
    input  wire        clk,
    input  wire        rst,
    input  wire        clear,
    input  wire [15:0] hit,        // the neuron that this clock's event reaches (one-hot or 0)
    input  wire        fire,       // ... and it fires: spike = hit & fire
    input  wire        take,       // host handshake this clock
    output reg         out_valid,
    output reg  [3:0]  out_addr,
    output reg         overflow
);

  reg [15:0] pend;

  // Neurons firing at this clock edge. fire is the last signal of the clock to
  // settle, so it is applied last: OVERFLOW is fire AND (the hit neuron is still
  // pending), not an OR over sixteen spikes.
  wire [15:0] spike = hit & {16{fire}};

  // Lowest set bit of a 16-bit vector: {found, index}.
  function [4:0] first_set;
    input [15:0] x;
    integer i;
    begin
      first_set = 5'd0;
      for (i = 15; i >= 0; i = i - 1)
        if (x[i]) first_set = {1'b1, i[3:0]};
    end
  endfunction

  // Round robin: prefer the pending flags above the last address sent, then
  // wrap around to the lowest one.
  wire [15:0] above;
  assign above[0] = 1'b0;  // no address is below 0
  genvar g;
  generate
    for (g = 1; g < 16; g = g + 1) begin : g_above
      localparam [3:0] IDX = g;
      assign above[g] = (IDX > out_addr);
    end
  endgenerate

  wire [4:0] pick_hi  = first_set(pend & above);
  wire [4:0] pick_all = first_set(pend);
  wire [3:0] pick     = pick_hi[4] ? pick_hi[3:0] : pick_all[3:0];
  wire       any      = pick_all[4];

  wire        xfer = out_valid & take;            // the host takes OUT_ADDR at this edge
  wire        load = any & (~out_valid | xfer);   // the next pending spike moves out
  wire [15:0] done = load ? (16'd1 << pick) : 16'd0;

  always @(posedge clk) begin
    if (rst | clear) begin
      pend      <= 16'd0;
      out_valid <= 1'b0;
      overflow  <= 1'b0;
      if (rst) out_addr <= 4'd0;
    end else begin
      pend <= (pend & ~done) | spike;  // set wins over clear
      if (fire & |(hit & pend & ~done)) overflow <= 1'b1;
      if (load) begin
        out_valid <= 1'b1;
        out_addr  <= pick;
      end else if (xfer) begin
        out_valid <= 1'b0;
      end
    end
  end

endmodule
