/*
 * LIF-16 clock gate wrapper: behavioural model for RTL simulation
 * Copyright (c) 2026 Anuj Gite
 * SPDX-License-Identifier: MIT
 *
 * Same module name and ports as src/lif16_clkgate.v, which instantiates
 * sky130_fd_sc_hd__dlclkp. Like that cell, the enable is latched while clk is
 * low and the gated clock is clk AND the latched enable.
 */

`default_nettype none
`timescale 1ns / 1ps

module lif16_clkgate (
    input  wire clk,
    input  wire en,
    output wire gclk
);

  reg en_latched;

  always @(clk or en) begin
    if (!clk) en_latched = en;  // transparent while clk is low
  end

  assign gclk = clk & en_latched;

endmodule
