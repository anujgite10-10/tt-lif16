/*
 * LIF-16 reference model
 * Copyright (c) 2026 Anuj Gite
 * SPDX-License-Identifier: MIT
 *
 * Cycle-accurate behavioural model of the chip's pins, written from the spec
 * with plain integer arithmetic. It shares no code with ../src: there is no
 * 9-bit saturation trick, no clock gating and no bit-level arbiter here, just
 * the spec's equations evaluated one clock at a time.
 *
 * The testbench compares uo_out with the chip on every clock and, in RTL
 * simulation, every neuron's V and r as well (v_flat, r_flat).
 */

`default_nettype none
`timescale 1ns / 1ps

module lif16_model (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] ui_in,
    input  wire [7:0] uio_in,
    output reg  [7:0] uo_out
);

  // ---------------------------------------------------------------- state
  // Pin samples (Edge 0), the slow-mode synchroniser, and edge detection
  integer s1_d, s1_ca, s1_iv, s1_rd, s1_we, s1_tk, s1_pk;
  integer s2_d, s2_ca, s2_iv, s2_rd, s2_we, s2_tk, s2_pk;
  integer s3_iv, s3_rd, s3_we, s3_tk;
  integer rs1, rs2;  // two-flop reset synchroniser

  // Configuration registers
  integer theta, L, R, gate_en, fast, clr;

  // Neurons
  integer V [0:15];
  integer r [0:15];

  // Spike arbiter and flags
  integer pend [0:15];
  integer out_valid, out_addr, overflow, drop, vpeek;

  // Flattened neuron state for the testbench
  reg [127:0] v_flat;
  reg [31:0]  r_flat;

  // What happened at the last clock edge, and running totals since reset
  integer fired;       // bit mask of the neurons that fired
  integer xfer;        // 1 if the host took a spike
  integer xfer_addr;   // the address it took
  integer n_events;    // accepted input events (dropped ones included)
  integer n_drops;     // events that reached a refractory neuron
  integer n_spikes;    // spikes fired
  integer n_xfers;     // spikes handed to the host
  integer n_merged;    // spikes merged into a pending one (OVERFLOW)
  integer n_ticks;

  // ---------------------------------------------------------------- command
  integer c_ev, c_we, c_tk, c_take, c_d, c_ca;

  task decode;
    begin
      if (fast == 1) begin
        // Fast mode: strobes are levels sampled every clock from Edge 0.
        c_ev   = (s1_iv == 1) && (s1_pk == 0);
        c_we   = (s1_we == 1) && (s1_pk == 0);
        c_tk   = (s1_tk == 1);
        c_take = (s1_rd == 1);
        c_d    = s1_d;
        c_ca   = s1_ca;
      end else begin
        // Slow mode: one action per rising edge, after the synchroniser.
        c_ev   = (s2_iv == 1) && (s3_iv == 0) && (s2_pk == 0);
        c_we   = (s2_we == 1) && (s3_we == 0) && (s2_pk == 0);
        c_tk   = (s2_tk == 1) && (s3_tk == 0);
        c_take = (s2_rd == 1) && (s3_rd == 0);
        c_d    = s2_d;
        c_ca   = s2_ca;
      end
      // No spike is taken while uo_out shows V instead of OUT_ADDR.
      c_take = c_take && (s2_pk == 0);
      if (rs2 != 0) begin
        c_ev   = 0;
        c_we   = 0;
        c_tk   = 0;
        c_take = 0;
      end
    end
  endtask

  // ---------------------------------------------------------------- outputs
  integer i, act, hx;

  task compute_out;
    begin
      decode;  // the command the chip sees during the coming clock
      act = 0;
      for (i = 0; i < 16; i = i + 1) begin
        hx = c_ev && ((c_d % 16) == i) && (r[i] == 0);
        if (hx || (c_tk && (((L != 0) && (V[i] != 0)) || (r[i] != 0)))) act = 1;
        v_flat[8*i+:8] = V[i];
        r_flat[2*i+:2] = r[i];
      end
      if (s2_pk == 1) uo_out = vpeek;
      else uo_out = {act[0], overflow[0], drop[0], out_valid[0], out_addr[3:0]};
    end
  endtask

  // ---------------------------------------------------------------- one clock
  integer a, w, v1, v2, hit, sp, any, pick, k, j, done, vp;

  always @(posedge clk) begin
    decode;
    vp    = V[s1_d % 16];  // PEEK samples V of the address captured last clock
    fired = 0;
    xfer  = 0;

    if (rs2 == 1) begin
      theta     = 64;
      L         = 1;
      R         = 1;
      gate_en   = 1;
      fast      = 0;
      clr       = 0;
      out_valid = 0;
      out_addr  = 0;
      overflow  = 0;
      drop      = 0;
      for (i = 0; i < 16; i = i + 1) begin
        V[i]    = 0;
        r[i]    = 0;
        pend[i] = 0;
      end
      n_events = 0;
      n_drops  = 0;
      n_spikes = 0;
      n_xfers  = 0;
      n_merged = 0;
      n_ticks  = 0;
    end else begin
      a = c_d % 16;
      w = c_d / 16;
      if (w >= 8) w = w - 16;  // 4-bit two's complement

      // ---- neurons: leak, then integrate, then fire
      if (clr == 1) begin
        for (i = 0; i < 16; i = i + 1) begin
          V[i] = 0;
          r[i] = 0;
        end
      end else begin
        if (c_ev) begin
          drop     = (r[a] != 0);
          n_events = n_events + 1;
          if (r[a] != 0) n_drops = n_drops + 1;
        end
        if (c_tk) n_ticks = n_ticks + 1;
        for (i = 0; i < 16; i = i + 1) begin
          hit = c_ev && (i == a) && (r[i] == 0);
          v1  = V[i];
          if (c_tk) begin
            v1 = v1 - L;
            if (v1 < 0) v1 = 0;
          end
          v2 = v1;
          if (hit) begin
            v2 = v1 + w;
            if (v2 > 255) v2 = 255;
            if (v2 < 0) v2 = 0;
          end
          sp = hit && (v2 >= theta);
          if (sp) begin
            V[i]  = 0;
            r[i]  = R;
            fired = fired | (1 << i);
          end else begin
            V[i] = v2;
            if (c_tk && (r[i] > 0)) r[i] = r[i] - 1;
          end
        end
      end

      // ---- spike arbiter
      if (clr == 1) begin
        for (i = 0; i < 16; i = i + 1) pend[i] = 0;
        out_valid = 0;
        overflow  = 0;
      end else begin
        any  = 0;
        pick = 0;
        for (k = 1; k <= 16; k = k + 1) begin
          j = (out_addr + k) % 16;
          if (!any && pend[j]) begin
            any  = 1;
            pick = j;
          end
        end
        done = -1;
        if (out_valid && c_take) begin
          xfer      = 1;
          xfer_addr = out_addr;
          n_xfers   = n_xfers + 1;
        end
        if (any && (!out_valid || xfer)) begin
          out_valid = 1;
          out_addr  = pick;
          done      = pick;
        end else if (xfer) begin
          out_valid = 0;
        end
        for (i = 0; i < 16; i = i + 1) begin
          if (i == done) pend[i] = 0;
          if (fired & (1 << i)) begin
            n_spikes = n_spikes + 1;
            if (pend[i]) begin
              overflow = 1;
              n_merged = n_merged + 1;
            end
            pend[i] = 1;
          end
        end
      end

      // ---- configuration writes take effect after this edge
      clr = 0;
      if (c_we) begin
        case (c_ca)
          0: theta = c_d;
          1: begin
            L = c_d % 16;
            R = (c_d / 16) % 4;
          end
          2: begin
            gate_en = c_d % 2;
            fast    = (c_d / 2) % 2;
            clr     = (c_d / 4) % 2;
          end
          default: ;
        endcase
      end
    end

    // ---- pipeline: edge history, synchroniser, input register, reset sync
    s3_iv = s2_iv;
    s3_rd = s2_rd;
    s3_we = s2_we;
    s3_tk = s2_tk;
    s2_d  = s1_d;
    s2_ca = s1_ca;
    s2_iv = s1_iv;
    s2_rd = s1_rd;
    s2_we = s1_we;
    s2_tk = s1_tk;
    s2_pk = s1_pk;
    s1_d  = ui_in;
    s1_ca = uio_in[4:3];
    s1_iv = uio_in[0];
    s1_rd = uio_in[1];
    s1_we = uio_in[2];
    s1_tk = uio_in[5];
    s1_pk = uio_in[6];
    rs2   = rs1;
    rs1   = (rst_n == 1'b0);
    vpeek = vp;

    compute_out;
  end

endmodule
