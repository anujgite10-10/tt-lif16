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
  wire       rst, ev, tick, take, peek_show, gate_en, clear;
  wire [3:0] ev_w, peek_addr, leak;
  wire [15:0] ev_sel;  // one-hot target of the input event this clock
  wire [7:0] theta;
  wire [1:0] refr;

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
  wire [127:0] v_all;  // V of every neuron
  wire [15:0]  spike, drop, work;
  wire [7:0]   v2;
  wire         fire;

  genvar i;
  generate
    for (i = 0; i < 16; i = i + 1) begin : g_neuron
      lif16_neuron u_neuron (
          .clk    (clk),
          .rst    (rst),
          .clear  (clear),
          .gate_en(gate_en),
          .sel    (ev_sel[i]),
          .tick   (tick),
          .leak   (leak),
          .refr   (refr),
          .v2     (v2),
          .fire   (fire),
          .v      (v_all[8*i+:8]),
          .spike  (spike[i]),
          .drop   (drop[i]),
          .work   (work[i])
      );
    end
  endgenerate

  // ---------------------------------------------------------------------------
  // Integrate and fire. At most one event arrives per clock, so this step is
  // computed once, for the addressed neuron, instead of sixteen times.
  // ---------------------------------------------------------------------------
  reg [7:0] v_sel;  // V of the addressed neuron (one-hot AND-OR select)
  integer k;
  always @* begin
    v_sel = 8'd0;
    for (k = 0; k < 16; k = k + 1) v_sel = v_sel | ({8{ev_sel[k]}} & v_all[8*k+:8]);
  end

  // Leak, integrate and fire for the addressed neuron, without three carry
  // chains in a row. With L' = (tick ? L : 0):
  //   under:  V < L', so the leak floors V1 at 0 and V1 + w = w
  //   s = V - L' + w           V1 + w when not under; V2 = clamp(s, 0, 255)
  //   t = V - L' + w - theta   t >= 0 exactly when V2 >= theta (not under)
  //   u = w - theta            u >= 0 exactly when V2 >= theta (under)
  // A threshold of 0 fires on every accepted event. s and t are sums of
  // several operands computed side by side, so fire no longer waits for V2.
  wire [3:0]        l_eff = tick ? leak : 4'd0;
  wire              under = (v_sel < {4'd0, l_eff});
  wire signed [9:0] w10   = {{6{ev_w[3]}}, ev_w};
  wire signed [9:0] s     = $signed({2'b00, v_sel}) - $signed({6'd0, l_eff}) + w10;
  wire signed [9:0] t     = $signed({2'b00, v_sel}) - $signed({6'd0, l_eff}) + w10 - $signed({2'b00, theta});
  wire signed [9:0] u     = w10 - $signed({2'b00, theta});

  assign v2   = under ? (ev_w[3] ? 8'd0 : {4'd0, ev_w})
                      : (s[9] ? 8'd0 : (s[8] ? 8'd255 : s[7:0]));
  assign fire = (theta == 8'd0) | (under ? ~u[9] : ~t[9]);

  // ---------------------------------------------------------------------------
  // Spike arbiter (always on)
  // ---------------------------------------------------------------------------
  wire       out_valid, overflow;
  wire [3:0] out_addr;

  lif16_arbiter u_arb (
      .clk      (clk),
      .rst      (rst),
      .clear    (clear),
      .spike    (spike),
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

  // ACTIVE: at least one neuron has work this clock (none during reset).
  wire active = (|work) & ~rst;

  // PEEK: V of the addressed neuron, shown one clock after PEEK and the address
  // are captured.
  reg [7:0] v_peek;
  always @(posedge clk) v_peek <= v_all[8*peek_addr+:8];

  assign uo_out = peek_show ? v_peek : {active, overflow, drop_q, out_valid, out_addr};

  // List all unused inputs to prevent warnings
  wire _unused = &{ena, uio_in[7], t[8:0], u[8:0], 1'b0};  // only the sign bits of t and u are needed

endmodule
