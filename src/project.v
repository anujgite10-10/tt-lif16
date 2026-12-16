/*
 * LIF-16: event-driven spiking neuron array
 * Copyright (c) 2026 Anuj Gite
 * SPDX-License-Identifier: MIT
 *
 * Sixteen leaky integrate-and-fire neurons for SkyWater 130 nm through Tiny
 * Tapeout. Spikes enter and leave as address events, and each neuron's clock
 * runs only on the clocks where that neuron has work to do.
 *
 *   ui_in[3:0]   EV_ADDR     target neuron / config data [3:0] / peek address
 *   ui_in[7:4]   EV_WEIGHT   signed event weight / config data [7:4]
 *   uio_in[0]    IN_VALID    an input event is on ui_in
 *   uio_in[1]    OUT_READY   the host takes the spike on OUT_ADDR
 *   uio_in[2]    CFG_WE      write ui_in into the register at CFG_ADDR
 *   uio_in[4:3]  CFG_ADDR    configuration register select
 *   uio_in[5]    TICK        one timestep: leak and refractory count-down
 *   uio_in[6]    PEEK        uo_out shows V of neuron ui_in[3:0]
 *   uo_out[3:0]  OUT_ADDR    address of the spike being sent
 *   uo_out[4]    OUT_VALID   a spike is on OUT_ADDR
 *   uo_out[5]    DROP        the last input event reached a refractory neuron
 *   uo_out[6]    OVERFLOW    a neuron fired again before its last spike was sent
 *   uo_out[7]    ACTIVE      at least one neuron has work this clock
 */

`default_nettype none

module tt_um_anujgite10_10_lif16 (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  // All eight uio pins are inputs.
  assign uio_out = 8'h00;
  assign uio_oe  = 8'h00;

  // ---------------------------------------------------------------------------
  // Input stage and configuration (always on)
  // ---------------------------------------------------------------------------
  wire        rst, ev, tick, take, peek_show, gate_en, clear;
  wire [15:0] ev_sel;  // one-hot target of the accepted input event, 0 when none
  wire [3:0]  ev_w, peek_addr, leak;
  wire [7:0]  theta;
  wire [1:0]  refr;

  lif16_ctrl u_ctrl (
      .clk      (clk),
      .rst_n    (rst_n),
      .ui_in    (ui_in),
      .uio_in   (uio_in[6:0]),
      .rst      (rst),
      .ev       (ev),
      .ev_sel   (ev_sel),
      .ev_w     (ev_w),
      .tick     (tick),
      .take     (take),
      .peek_show(peek_show),
      .peek_addr(peek_addr),
      .theta    (theta),
      .leak     (leak),
      .refr     (refr),
      .gate_en  (gate_en),
      .clear    (clear)
  );

  // ---------------------------------------------------------------------------
  // Sixteen neurons, each behind its own clock gate
  // ---------------------------------------------------------------------------
  wire [127:0] v_all;       // V of every neuron
  wire [15:0]  refractory;  // r > 0, per neuron
  wire [15:0]  work;
  wire [7:0]   vw;          // V that the event leaves behind
  wire [1:0]   rw;          // r that the event leaves behind

  // An event hits its neuron unless that neuron is refractory; then it is dropped.
  wire [15:0] hit  = ev_sel & ~refractory;
  wire [15:0] drop = ev_sel & refractory;

  genvar i;
  generate
    for (i = 0; i < 16; i = i + 1) begin : g_neuron
      lif16_neuron u_neuron (
          .clk       (clk),
          .rst       (rst),
          .clear     (clear),
          .gate_en   (gate_en),
          .hit       (hit[i]),
          .tick      (tick),
          .leak      (leak),
          .vw        (vw),
          .rw        (rw),
          .v         (v_all[8*i+:8]),
          .refractory(refractory[i]),
          .work      (work[i])
      );
    end
  endgenerate

  // ---------------------------------------------------------------------------
  // Integrate and fire. At most one event arrives per clock, so this step is
  // computed once, for the addressed neuron, instead of sixteen times:
  //   V1 = tick ? max(V - L, 0) : V,  V2 = clamp(V1 + w, 0, 255),  fire = V2 >= theta
  // Everything that does not depend on V is prepared early in the clock, so
  // that once V has been selected, one add gives V2 and, in parallel, one add
  // gives fire: since theta <= 255, V2 >= theta exactly when theta = 0 or
  // V1 + w >= theta, without saturating first. All sums below are 10-bit two's
  // complement; every value they hold lies within -512 .. 511.
  // ---------------------------------------------------------------------------
  reg [7:0] v_sel;  // V of the addressed neuron (one-hot AND-OR select, 0 if none)
  integer k;
  always @* begin
    v_sel = 8'd0;
    for (k = 0; k < 16; k = k + 1) v_sel = v_sel | ({8{ev_sel[k]}} & v_all[8*k+:8]);
  end

  // Independent of V
  wire [3:0] l_eff   = tick ? leak : 4'd0;             // leak this clock
  wire [9:0] w_x     = {{6{ev_w[3]}}, ev_w};           // w, sign-extended
  wire [9:0] wl      = w_x - {6'd0, l_eff};            // w - L          (-23 .. 7)
  wire [9:0] wlt     = wl - {2'd0, theta};             // w - L - theta  (-278 .. 7)
  wire       th0     = (theta == 8'd0);
  wire [7:0] v2_lo   = ev_w[3] ? 8'd0 : {4'd0, ev_w};  // V2 when V1 = 0: clamp(w)
  wire       fire_lo = th0 | (~ev_w[3] & ({4'd0, ev_w} >= theta));  // fire when V1 = 0

  // Dependent on V
  wire       to_zero = (v_sel < {4'd0, l_eff});       // the leak takes V to 0: V1 = 0
  wire [9:0] s       = {2'd0, v_sel} + wl;             // V1 + w when V >= L   (-8 .. 262)
  /* verilator lint_off UNUSEDSIGNAL */
  wire [9:0] t       = {2'd0, v_sel} + wlt;            // V1 + w - theta: only its sign is used
  /* verilator lint_on UNUSEDSIGNAL */
  wire [7:0] v2_hi   = s[9] ? 8'd0 : (s[8] ? 8'd255 : s[7:0]);
  wire [7:0] v2      = to_zero ? v2_lo : v2_hi;
  wire       fire    = to_zero ? fire_lo : (th0 | ~t[9]);

  // The event's result goes back to the neurons as data; each neuron selects it
  // with its own hit, so fire does not have to fan out to every V and r flop.
  assign vw = fire ? 8'd0 : v2;
  assign rw = fire ? refr : 2'd0;

  // ---------------------------------------------------------------------------
  // Spike arbiter (always on)
  // ---------------------------------------------------------------------------
  wire       out_valid, overflow;
  wire [3:0] out_addr;

  lif16_arbiter u_arb (
      .clk      (clk),
      .rst      (rst),
      .clear    (clear),
      .hit      (hit),
      .fire     (fire),
      .take     (take),
      .out_valid(out_valid),
      .out_addr (out_addr),
      .overflow (overflow)
  );

  // ---------------------------------------------------------------------------
  // Status flags and the PEEK path (always on)
  // ---------------------------------------------------------------------------

  // DROP: the last input event reached a refractory neuron.
  reg drop_q;
  always @(posedge clk) begin
    if (rst) drop_q <= 1'b0;
    else if (ev & ~clear) drop_q <= |drop;
  end

  // ACTIVE: at least one neuron has work this clock (never during reset).
  wire active = ~rst & (|work);

  // PEEK: V of the addressed neuron, shown one clock after PEEK and the address
  // are captured.
  reg [7:0] v_peek;
  always @(posedge clk) v_peek <= v_all[8*peek_addr+:8];

  assign uo_out = peek_show ? v_peek : {active, overflow, drop_q, out_valid, out_addr};

  // List all unused inputs to prevent warnings
  wire _unused = &{ena, uio_in[7], 1'b0};

endmodule
