/*
 * LIF-16 input stage
 * Copyright (c) 2026 Anuj Gite
 * SPDX-License-Identifier: MIT
 *
 * The always-on front end of LIF-16:
 *   - the input register (Edge 0): every pin is sampled on every clock
 *   - the slow-mode synchroniser and rising-edge detectors
 *   - command decode: event, tick, output handshake, configuration write
 *   - the configuration registers THRESH, LEAK_REFR and CTRL, and the CLEAR pulse
 *
 * Everything here runs on the main clock. All outputs come from registers or
 * from small logic on registers, so the neuron clock-gate enables built from
 * them never see a raw input pin.
 */

`default_nettype none

module lif16_ctrl (
    input  wire       clk,
    input  wire       rst_n,      // reset pin, active low, asynchronous to clk

    input  wire [7:0] ui_in,      // event address/weight, config data, peek address
    input  wire [6:0] uio_in,     // [0] IN_VALID  [1] OUT_READY  [2] CFG_WE
                                  // [4:3] CFG_ADDR  [5] TICK  [6] PEEK

    output wire       rst,        // synchronised reset, active high

    // Command for this clock
    output wire       ev,         // an accepted input event
    output wire [15:0] ev_sel,    // its target neuron, one-hot (0 when no event)
    output wire [3:0] ev_w,       // its weight, 4-bit two's complement
    output wire       tick,       // one timestep: leak and refractory count-down
    output wire       take,       // the host takes the spike shown on OUT_ADDR
    output wire       peek_show,  // uo_out shows V instead of the flags
    output wire [3:0] peek_addr,  // neuron whose V is sampled for PEEK

    // Configuration
    output reg  [7:0] theta,      // THRESH[7:0]      firing threshold
    output reg  [3:0] leak,       // LEAK_REFR[3:0]   leak per tick
    output reg  [1:0] refr,       // LEAK_REFR[5:4]   refractory ticks
    output reg        gate_en,    // CTRL[0]          per-neuron clock gating on
    output reg        clear       // CTRL[2]          one-clock CLEAR pulse
);

  // ---------------------------------------------------------------------------
  // Reset synchroniser. rst_n can change at any time relative to clk; the
  // design uses a synchronous reset, two clocks after rst_n goes low.
  // ---------------------------------------------------------------------------
  reg [1:0] rst_sync;
  always @(posedge clk) rst_sync <= {rst_sync[0], ~rst_n};
  assign rst = rst_sync[1];

  // ---------------------------------------------------------------------------
  // Edge 0: the input register captures every pin on every clock.
  // ---------------------------------------------------------------------------
  reg [7:0] d1;
  reg [1:0] ca1;
  reg       iv1, rd1, we1, tk1, pk1;

  always @(posedge clk) begin
    d1  <= ui_in;
    iv1 <= uio_in[0];
    rd1 <= uio_in[1];
    we1 <= uio_in[2];
    ca1 <= uio_in[4:3];
    tk1 <= uio_in[5];
    pk1 <= uio_in[6];
  end

  // ---------------------------------------------------------------------------
  // Slow mode: the second synchroniser flop, then the previous value for
  // rising-edge detection. The data bits travel alongside the strobes, so an
  // action always uses the data that was on the pins when its strobe was first
  // seen high, even if the host changes ui_in right after the strobe falls.
  // ---------------------------------------------------------------------------
  reg [7:0] d2;
  reg [1:0] ca2;
  reg       iv2, rd2, we2, tk2, pk2;
  reg       iv3, rd3, we3, tk3;

  always @(posedge clk) begin
    d2  <= d1;
    ca2 <= ca1;
    iv2 <= iv1;
    rd2 <= rd1;
    we2 <= we1;
    tk2 <= tk1;
    pk2 <= pk1;
    iv3 <= iv2;
    rd3 <= rd2;
    we3 <= we2;
    tk3 <= tk2;
  end

  // ---------------------------------------------------------------------------
  // Command decode
  //   FAST = 1: strobes are levels, sampled on every clock from the input
  //             register: high for n clocks means n events, writes or ticks.
  //   FAST = 0: each strobe acts once per rising edge, after the synchroniser.
  // While PEEK is high, events and configuration writes are ignored. While
  // uo_out shows V, OUT_ADDR is hidden, so no spike is taken either.
  // ---------------------------------------------------------------------------
  reg fast;  // CTRL[1]

  wire       s_ev   = fast ? (iv1 & ~pk1) : (iv2 & ~iv3 & ~pk2);
  wire       s_we   = fast ? (we1 & ~pk1) : (we2 & ~we3 & ~pk2);
  wire       s_tick = fast ?  tk1         : (tk2 & ~tk3);
  wire       s_take = fast ?  rd1         : (rd2 & ~rd3);
  wire [7:0] cdata  = fast ? d1  : d2;
  wire [1:0] caddr  = fast ? ca1 : ca2;

  // Reset overrides every register that these strobes feed, so the strobes that
  // fan out to the neurons and the datapath (tick, ev_sel) are not gated with
  // it: that keeps the heavily loaded reset net off the integrate-and-fire path.
  assign ev        = s_ev   & ~rst;
  assign tick      = s_tick;
  assign take      = s_take & ~pk2 & ~rst;
  assign ev_w      = cdata[7:4];

  // One-hot target of the event. Both input registers are decoded side by side
  // and the mode picks one, so the decoder does not wait for the mode mux; the
  // select reaches the sixteen neurons a few gates after the clock edge.
  wire [15:0] oh1 = 16'd1 << d1[3:0];
  wire [15:0] oh2 = 16'd1 << d2[3:0];
  wire        ev1 = iv1 & ~pk1;
  wire        ev2 = iv2 & ~iv3 & ~pk2;
  assign ev_sel = fast ? (oh1 & {16{ev1}}) : (oh2 & {16{ev2}});
  assign peek_show = pk2;
  assign peek_addr = d1[3:0];

  wire cfg_we = s_we & ~rst;

  // ---------------------------------------------------------------------------
  // Configuration registers. Writes take effect after the clock edge, so an
  // event in the same clock still sees the old values. Reserved bits and
  // address 3 are not stored.
  // ---------------------------------------------------------------------------
  always @(posedge clk) begin
    if (rst) begin
      theta   <= 8'd64;
      leak    <= 4'd1;
      refr    <= 2'd1;
      gate_en <= 1'b1;
      fast    <= 1'b0;
      clear   <= 1'b0;
    end else begin
      clear <= 1'b0;  // CLEAR is self-clearing: high for exactly one clock
      if (cfg_we) begin
        case (caddr)
          2'd0: theta <= cdata;
          2'd1: begin
            leak <= cdata[3:0];
            refr <= cdata[5:4];
          end
          2'd2: begin
            gate_en <= cdata[0];
            fast    <= cdata[1];
            clear   <= cdata[2];
          end
          default: ;  // address 3 is reserved: writes are ignored
        endcase
      end
    end
  end

endmodule
