/*
 * LIF-16 clock gate wrapper
 * Copyright (c) 2026 Anuj Gite
 * SPDX-License-Identifier: MIT
 *
 * Instantiates sky130_fd_sc_hd__dlclkp by name, so synthesis can neither swap
 * nor remove it. The cell is an integrated clock gate of type latch_posedge:
 * GATE is latched while CLK is low and GCLK = CLK & latched GATE, so GCLK
 * cannot glitch while CLK is high.
 *
 * RTL simulation uses test/lif16_clkgate_model.v, a behavioural model of this
 * same wrapper; gate-level simulation uses the PDK's model of the cell.
 */

`default_nettype none

module lif16_clkgate (
    input  wire clk,
    input  wire en,
    output wire gclk
);

  sky130_fd_sc_hd__dlclkp_2 u_icg (
      .CLK (clk),
      .GATE(en),
      .GCLK(gclk)
  );

endmodule
