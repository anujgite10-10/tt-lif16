/*
 * LIF-16 testbench
 * Copyright (c) 2026 Anuj Gite
 * SPDX-License-Identifier: MIT
 *
 * Self-checking, plain Verilog (Icarus Verilog). It runs the spec's tests 1-15
 * on the RTL, or on the gate-level netlist when compiled with GL_TEST (test 16).
 *
 * A cycle-accurate reference model (lif16_model.v) runs alongside the chip and
 * the two must agree on uo_out on every clock; in RTL simulation every neuron's
 * V and r are compared on every clock too. On top of that, each directed test
 * checks hand-computed results. Results go to results.xml (JUnit format).
 *
 * With WORKLOAD defined it instead runs one of the measurement workloads
 * (+activity=5|25|100 +gate=0|1) and reports event, spike and clock counts.
 */

`default_nettype none
`timescale 1ns / 1ps

module tb ();

  // ===========================================================================
  // Chip under test (same hookup as the Tiny Tapeout template)
  // ===========================================================================
  reg        clk;
  reg        rst_n;
  reg        ena;
  reg  [7:0] ui_in;
  reg  [7:0] uio_in;
  wire [7:0] uo_out;
  wire [7:0] uio_out;
  wire [7:0] uio_oe;
`ifdef GL_TEST
  wire VPWR = 1'b1;
  wire VGND = 1'b0;
`endif

  tt_um_anujgite10_10_lif16 user_project (
`ifdef GL_TEST
      .VPWR   (VPWR),
      .VGND   (VGND),
`endif
      .ui_in  (ui_in),
      .uo_out (uo_out),
      .uio_in (uio_in),
      .uio_out(uio_out),
      .uio_oe (uio_oe),
      .ena    (ena),
      .clk    (clk),
      .rst_n  (rst_n)
  );

  // Reference model on the same pins
  wire [7:0] model_out;
  lif16_model model (
      .clk   (clk),
      .rst_n (rst_n),
      .ui_in (ui_in),
      .uio_in(uio_in),
      .uo_out(model_out)
  );

  // 50 MHz clock
  initial clk = 1'b0;
  always #10 clk = ~clk;

  // Pins
  localparam integer IN_VALID = 0, OUT_READY = 1, CFG_WE = 2, TICK = 5, PEEK = 6;
  localparam [1:0] THRESH = 2'd0, LEAK_REFR = 2'd1, CTRL = 2'd2, RSVD = 2'd3;

  wire [3:0] out_addr  = uo_out[3:0];
  wire       out_valid = uo_out[4];
  wire       drop_f    = uo_out[5];
  wire       ovf_f     = uo_out[6];
  wire       active_f  = uo_out[7];

  // ===========================================================================
  // Waveform: everything in RTL, the pins in gate-level; random tests excluded
  // ===========================================================================
`ifndef WORKLOAD
  initial begin
    $dumpfile("tb.fst");
`ifdef GL_TEST
    $dumpvars(1, tb);
`else
    $dumpvars(0, tb);
`endif
  end
`endif

  // ===========================================================================
  // Chip vs model, every clock (sampled at the falling edge, outputs settled)
  // ===========================================================================
  reg     check_en;
  integer mismatches;

  initial begin
    check_en   = 1'b0;
    mismatches = 0;
  end

  always @(negedge clk) begin
    if (check_en) begin
      if (uo_out !== model_out) begin
        mismatches = mismatches + 1;
        if (mismatches <= 20)
          $display("      %0t ns: uo_out %b, model %b", $time, uo_out, model_out);
      end
      if (uio_oe !== 8'h00 || uio_out !== 8'h00) begin
        mismatches = mismatches + 1;
        if (mismatches <= 20) $display("      %0t ns: uio_oe/uio_out not zero", $time);
      end
    end
  end

`ifndef GL_TEST
  // Every neuron's V and r against the model, and its gated clock edges.
  integer gclk_edges[0:15];
  reg     count_en;
  initial count_en = 1'b0;

  genvar gi;
  generate
    for (gi = 0; gi < 16; gi = gi + 1) begin : g_state_chk
      always @(negedge clk) begin
        if (check_en) begin
          if (user_project.g_neuron[gi].u_neuron.v_q !== model.v_flat[8*gi+:8] ||
              user_project.g_neuron[gi].u_neuron.r_q !== model.r_flat[2*gi+:2]) begin
            mismatches = mismatches + 1;
            if (mismatches <= 20)
              $display("      %0t ns: neuron %0d V=%0d r=%0d, model V=%0d r=%0d", $time, gi,
                       user_project.g_neuron[gi].u_neuron.v_q, user_project.g_neuron[gi].u_neuron.r_q,
                       model.v_flat[8*gi+:8], model.r_flat[2*gi+:2]);
          end
        end
      end
      initial gclk_edges[gi] = 0;
      always @(posedge user_project.g_neuron[gi].u_neuron.gclk) begin
        if (count_en) gclk_edges[gi] = gclk_edges[gi] + 1;
      end
    end
  endgenerate
`endif

  integer clk_edges;
  initial clk_edges = 0;
  always @(posedge clk) begin
`ifndef GL_TEST
    if (count_en) clk_edges = clk_edges + 1;
`endif
  end

  // ===========================================================================
  // Bookkeeping
  // ===========================================================================
  localparam integer NTESTS = 15;
  reg [8*24-1:0] tname[1:NTESTS];
  reg [8*72-1:0] tmsg [1:NTESTS];
  integer        tfail[1:NTESTS];
  integer        tns  [1:NTESTS];
  integer        cur, cur_errs, cur_mm0, t0;

  task begin_test(input integer n, input [8*24-1:0] name);
    begin
      cur        = n;
      tname[n]   = name;
      tmsg[n]    = "";
      tfail[n]   = 0;
      cur_errs   = 0;
      cur_mm0    = mismatches;
      t0         = $time;
      $display("[%0d] %0s", n, name);
    end
  endtask

  task check(input ok, input [8*72-1:0] what);
    begin
      if (ok !== 1'b1) begin
        cur_errs = cur_errs + 1;
        if (cur_errs == 1) tmsg[cur] = what;
        $display("    FAIL: %0s (%0t ns)", what, $time);
      end
    end
  endtask

  task end_test;
    integer mm;
    begin
      mm = mismatches - cur_mm0;
      if (mm > 0 && cur_errs == 0) tmsg[cur] = "chip and reference model disagree";
      tfail[cur] = (cur_errs + mm) != 0;
      tns[cur]   = $time - t0;
      if (tfail[cur]) $display("    FAILED: %0d check(s), %0d model mismatch(es)", cur_errs, mm);
      else $display("    pass (%0d clocks)", tns[cur] / 20);
    end
  endtask

  // ===========================================================================
  // Host side: drive the pins like a microcontroller (slow) or an FPGA (fast)
  // ===========================================================================
  integer fast_mode;                       // what we wrote to CTRL.FAST
  localparam integer SLOW_HI = 3, SLOW_LO = 3;

  task step(input integer n);
    begin
      repeat (n) @(negedge clk);
    end
  endtask

  task do_reset;
    begin
      check_en = 1'b0;
      rst_n    = 1'b0;
      ui_in    = 8'h00;
      uio_in   = 8'h00;
      step(10);
      rst_n = 1'b1;
      step(3);
      fast_mode = 0;
      check_en  = 1'b1;
    end
  endtask

  // One action on strobe b: one clock in fast mode; in slow mode high then low
  // long enough for the synchroniser to see exactly one rising edge.
  task pulse(input integer b);
    begin
      uio_in[b] = 1'b1;
      if (fast_mode) begin
        step(1);
        uio_in[b] = 1'b0;
      end else begin
        step(SLOW_HI);
        uio_in[b] = 1'b0;
        step(SLOW_LO);
      end
    end
  endtask

  task send_event(input [3:0] n, input integer w);
    begin
      ui_in = {w[3:0], n};
      if (!fast_mode) step(1);             // data before strobe
      pulse(IN_VALID);
    end
  endtask

  task send_tick;
    begin
      pulse(TICK);
    end
  endtask

  task send_event_tick(input [3:0] n, input integer w);
    begin
      ui_in = {w[3:0], n};
      if (!fast_mode) step(1);
      uio_in[IN_VALID] = 1'b1;
      uio_in[TICK]     = 1'b1;
      if (fast_mode) step(1);
      else step(SLOW_HI);
      uio_in[IN_VALID] = 1'b0;
      uio_in[TICK]     = 1'b0;
      if (!fast_mode) step(SLOW_LO);
    end
  endtask

  task cfg_write(input [1:0] a, input [7:0] d);
    begin
      ui_in       = d;
      uio_in[4:3] = a;
      if (!fast_mode) step(1);
      pulse(CFG_WE);
      step(2);
      if (a == CTRL) fast_mode = d[1];
    end
  endtask

  // Drive neuron n from 0 to `target` with +7 events (theta must be above it)
  task set_v(input [3:0] n, input integer target);
    integer rem;
    begin
      rem = target;
      while (rem > 0) begin
        if (rem >= 7) begin
          send_event(n, 7);
          rem = rem - 7;
        end else begin
          send_event(n, rem);
          rem = 0;
        end
      end
    end
  endtask

  // V of neuron n through PEEK
  task peek_v(input [3:0] n, output [7:0] v);
    begin
      ui_in        = {4'h0, n};
      uio_in[PEEK] = 1'b1;
      step(2);
      v            = uo_out;
      uio_in[PEEK] = 1'b0;
      step(2);
    end
  endtask

  task expect_v(input [3:0] n, input integer want, input [8*72-1:0] what);
    reg [7:0] v;
    begin
      peek_v(n, v);
      check(v === want[7:0], what);
      if (v !== want[7:0]) $display("      neuron %0d: V = %0d, expected %0d", n, v, want);
    end
  endtask

  // Take one spike from OUT_ADDR with the handshake for the current mode
  task get_spike(output [3:0] n, output integer ok);
    integer t;
    begin
      ok = 0;
      n  = 4'h0;
      t  = 0;
      while (out_valid !== 1'b1 && t < 40) begin
        step(1);
        t = t + 1;
      end
      if (out_valid === 1'b1) begin
        ok = 1;
        n  = out_addr;
        uio_in[OUT_READY] = 1'b1;
        if (fast_mode) begin
          step(1);
          uio_in[OUT_READY] = 1'b0;
          step(2);
        end else begin
          step(SLOW_HI);
          uio_in[OUT_READY] = 1'b0;
          step(SLOW_LO);
        end
      end
    end
  endtask

  task expect_spike(input [3:0] want, input [8*72-1:0] what);
    reg [3:0] n;
    integer ok;
    begin
      get_spike(n, ok);
      check(ok == 1 && n == want, what);
      if (ok != 1) $display("      no spike, expected neuron %0d", want);
      else if (n != want) $display("      spike from neuron %0d, expected %0d", n, want);
    end
  endtask

  task expect_no_spike(input [8*72-1:0] what);
    begin
      step(4);
      check(out_valid === 1'b0, what);
    end
  endtask

  // ===========================================================================
  // 1. reset
  // ===========================================================================
  task test_reset;
    integer n, k;
    reg [7:0] v;
    begin
      begin_test(1, "reset");
      do_reset;
      check(uo_out === 8'h00, "uo_out is 0 after reset, OUT_VALID low");
      check(uio_oe === 8'h00 && uio_out === 8'h00, "all uio pins are inputs");
      // make a mess, then reset again with the clock gates closed
      cfg_write(CTRL, 8'h03);
      cfg_write(THRESH, 8'd3);
      cfg_write(LEAK_REFR, 8'h00);
      for (k = 0; k < 16; k = k + 1) send_event(k, 2);       // every V = 2
      send_event(4'd6, 7);                                    // 6 fires
      send_event(4'd6, 7);                                    // and again: OVERFLOW
      send_event(4'd6, 7);
      step(4);
      check(out_valid === 1'b1 && ovf_f === 1'b1, "state before the second reset");
      do_reset;
      check(uo_out === 8'h00, "uo_out is 0 after reset, OVERFLOW cleared");
`ifndef GL_TEST
      check(user_project.u_ctrl.theta == 8'd64, "THRESH resets to 64");
      check(user_project.u_ctrl.leak == 4'd1 && user_project.u_ctrl.refr == 2'd1,
            "LEAK_REFR resets to 0x11");
      check(user_project.u_ctrl.gate_en == 1'b1 && user_project.u_ctrl.fast == 1'b0 &&
            user_project.u_ctrl.clear == 1'b0, "CTRL resets to 0x01");
      check(user_project.u_arb.pend == 16'h0000, "no pending spikes");
`endif
      for (n = 0; n < 16; n = n + 1) begin
        peek_v(n, v);
        check(v === 8'd0, "every V is 0 after reset");
      end
      end_test;
    end
  endtask

  // ===========================================================================
  // 2. integrate_fire, and the event-to-spike latency in both modes
  // ===========================================================================
  integer slow_latency, fast_latency;

  task test_integrate_fire;
    integer k, lat;
    begin
      begin_test(2, "integrate_fire");
      do_reset;                                               // slow mode, theta = 64
      for (k = 0; k < 9; k = k + 1) send_event(4'd3, 7);      // V = 63
      expect_v(3, 63, "nine +7 events give V = 63");
      check(out_valid === 1'b0, "no spike below theta");
      send_event(4'd3, 1);                                    // V2 = 64 = theta
      expect_spike(3, "one spike, from neuron 3, when V reaches theta");
      expect_no_spike("exactly one spike");
      expect_v(3, 0, "V = 0 after the spike");

      // latency in slow mode: from the clock that captures the strobe's rising edge
      for (k = 0; k < 9; k = k + 1) send_event(4'd9, 7);
      ui_in = {4'd1, 4'd9};
      step(1);
      uio_in[IN_VALID] = 1'b1;
      step(1);
      lat = 0;
      while (out_valid !== 1'b1 && lat < 20) begin
        step(1);
        lat = lat + 1;
      end
      slow_latency = lat;
      check(lat == 3, "slow mode: spike on OUT_ADDR 3 clocks after capture");
      uio_in[IN_VALID] = 1'b0;
      step(SLOW_LO);
      expect_spike(9, "spike from neuron 9");

      // latency in fast mode
      cfg_write(CTRL, 8'h03);
      for (k = 0; k < 9; k = k + 1) send_event(4'd12, 7);
      ui_in = {4'd1, 4'd12};
      uio_in[IN_VALID] = 1'b1;
      step(1);
      uio_in[IN_VALID] = 1'b0;
      lat = 0;
      while (out_valid !== 1'b1 && lat < 20) begin
        step(1);
        lat = lat + 1;
      end
      fast_latency = lat;
      check(lat == 2, "fast mode: spike on OUT_ADDR 2 clocks after capture");
      expect_spike(12, "spike from neuron 12");
      end_test;
    end
  endtask

  // ===========================================================================
  // 3. saturation
  // ===========================================================================
  task test_saturation;
    integer k;
    begin
      begin_test(3, "saturation");
      do_reset;
      cfg_write(CTRL, 8'h03);
      cfg_write(THRESH, 8'd255);
      for (k = 0; k < 36; k = k + 1) send_event(4'd5, 7);     // 252
      expect_v(5, 252, "36 x +7 = 252");
      check(out_valid === 1'b0, "no spike at 252");
      send_event(4'd5, 7);                                    // 259 -> 255
      expect_spike(5, "+7 past 255 saturates at 255 and fires (a wrap to 3 would not)");
      expect_v(5, 0, "V = 0 after the spike");
      for (k = 0; k < 35; k = k + 1) send_event(4'd4, 7);     // 245
      send_event(4'd4, 5);                                    // 250
      send_event(4'd4, 4);                                    // 254
      expect_v(4, 254, "V reaches 254 just below theta = 255");
      check(out_valid === 1'b0, "no spike at 254");
      send_event(4'd6, -8);
      expect_v(6, 0, "-8 at V = 0 holds at 0");
      send_event(4'd6, 5);
      send_event(4'd6, -8);
      expect_v(6, 0, "5 - 8 holds at 0");
      send_event(4'd6, 2);
      expect_v(6, 2, "then +2 gives 2 (a wrap to 253 would give 255 and fire)");
      check(out_valid === 1'b0, "no spike");
      end_test;
    end
  endtask

  // ===========================================================================
  // 4. leak_to_zero
  // ===========================================================================
  task test_leak_to_zero;
    integer t, expv;
    reg act;
    begin
      begin_test(4, "leak_to_zero");
      do_reset;
      cfg_write(CTRL, 8'h03);
      cfg_write(THRESH, 8'd255);
      cfg_write(LEAK_REFR, 8'h13);                            // R = 1, L = 3
      send_event(4'd7, 7);
      send_event(4'd7, 7);
      send_event(4'd7, 6);
      expect_v(7, 20, "V = 20");
      check(active_f === 1'b0, "ACTIVE low with no work");
      expv = 20;
      for (t = 0; t < 9; t = t + 1) begin
        uio_in[TICK] = 1'b1;
        step(1);                     // the tick is in the input register: ACTIVE shows its work
        act = active_f;
        uio_in[TICK] = 1'b0;
        step(1);
        check(act === (expv > 0), "ACTIVE high on a tick exactly while V > 0");
        expv = (expv > 3) ? expv - 3 : 0;
        expect_v(7, expv, "V falls by L per tick and stops at 0");
      end
      check(active_f === 1'b0, "ACTIVE low at rest");
      end_test;
    end
  endtask

  // ===========================================================================
  // 5. refractory
  // ===========================================================================
  task test_refractory;
    begin
      begin_test(5, "refractory");
      do_reset;
      cfg_write(CTRL, 8'h03);
      cfg_write(THRESH, 8'd10);
      cfg_write(LEAK_REFR, 8'h21);                            // R = 2, L = 1
      send_event(4'd9, 7);
      send_event(4'd9, 7);                                    // 14: fires, r = 2
      expect_spike(9, "neuron 9 fires");
`ifndef GL_TEST
      check(user_project.g_neuron[9].u_neuron.r_q == 2'd2, "r = R after the spike");
`endif
      send_event(4'd9, 5);
      step(1);
      check(drop_f === 1'b1, "an event during refractory is dropped and sets DROP");
      expect_v(9, 0, "V unchanged");
      send_tick;                                              // r = 1
      send_event(4'd9, 5);
      step(1);
      check(drop_f === 1'b1, "still dropped after 1 of 2 ticks");
      expect_v(9, 0, "V unchanged");
      send_tick;                                              // r = 0
      send_event(4'd9, 5);
      step(1);
      check(drop_f === 1'b0, "accepted after R = 2 ticks, DROP clears");
      expect_v(9, 5, "V = 5");
      send_event(4'd9, 7);                                    // 12: fires again
      expect_spike(9, "fires again");
      send_event(4'd9, 1);
      step(1);
      check(drop_f === 1'b1, "dropped");
      send_event(4'd2, 1);
      step(1);
      check(drop_f === 1'b0, "DROP reports the last event only");
      end_test;
    end
  endtask

  // ===========================================================================
  // 6. same_clock: event and tick together, leak first
  // ===========================================================================
  task test_same_clock;
    begin
      begin_test(6, "same_clock");
      do_reset;
      cfg_write(CTRL, 8'h03);
      cfg_write(THRESH, 8'd255);
      cfg_write(LEAK_REFR, 8'h1F);                            // L = 15
      send_event(4'd2, 7);
      send_event(4'd2, 3);
      expect_v(2, 10, "V = 10");
      send_event_tick(4'd2, 7);                               // max(10-15,0)+7 = 7, not 2
      expect_v(2, 7, "event + tick: leak first, then add");
      cfg_write(LEAK_REFR, 8'h14);                            // L = 4
      send_tick;
      expect_v(2, 3, "V = 3");
      send_event_tick(4'd2, 2);                               // max(3-4,0)+2 = 2, not 1
      expect_v(2, 2, "leak first, second case");
      cfg_write(CTRL, 8'h01);                                 // slow mode
      cfg_write(LEAK_REFR, 8'h1F);
      send_event(4'd4, 7);
      send_event(4'd4, 3);
      expect_v(4, 10, "V = 10 in slow mode");
      send_event_tick(4'd4, 7);
      expect_v(4, 7, "same order in slow mode");
      end_test;
    end
  endtask

  // ===========================================================================
  // 7. all_fire: every neuron fires, then 16 spikes leave on 16 clocks
  // One event per clock means at most one new spike per clock, so all 16 fire
  // back to back with OUT_READY low and leave together once it goes high.
  // ===========================================================================
  integer order[0:15];

  task test_all_fire;
    integer k, ok_all;
    reg [3:0] want;
    begin
      begin_test(7, "all_fire");
      do_reset;
      cfg_write(CTRL, 8'h03);
      cfg_write(THRESH, 8'd0);                                // every accepted event fires
      cfg_write(LEAK_REFR, 8'h00);                            // R = 0, L = 0
      order[0]  = 5;  order[1]  = 12; order[2]  = 0;  order[3]  = 3;
      order[4]  = 15; order[5]  = 8;  order[6]  = 1;  order[7]  = 10;
      order[8]  = 6;  order[9]  = 14; order[10] = 2;  order[11] = 9;
      order[12] = 13; order[13] = 4;  order[14] = 11; order[15] = 7;
      for (k = 0; k < 16; k = k + 1) begin
        ui_in = {4'h0, order[k][3:0]};
        uio_in[IN_VALID] = 1'b1;
        step(1);
      end
      uio_in[IN_VALID] = 1'b0;
      step(4);
      check(out_valid === 1'b1 && out_addr === 4'd5, "the first spike waits on OUT_ADDR");
`ifndef GL_TEST
      check(user_project.u_arb.pend == 16'hFFDF, "the other 15 are pending");
`endif
      uio_in[OUT_READY] = 1'b1;
      step(1);
      ok_all = 1;
      for (k = 0; k < 16; k = k + 1) begin
        want = (5 + k) % 16;
        if (!(out_valid === 1'b1 && out_addr === want)) begin
          ok_all = 0;
          $display("      clock %0d: OUT_VALID %b OUT_ADDR %0d, expected %0d", k, out_valid,
                   out_addr, want);
        end
        step(1);
      end
      uio_in[OUT_READY] = 1'b0;
      check(ok_all == 1, "16 spikes on 16 consecutive clocks, round-robin order");
      step(3);
      check(out_valid === 1'b0, "none duplicated");
      check(ovf_f === 1'b0, "none lost");
      end_test;
    end
  endtask

  // ===========================================================================
  // 8. backpressure
  // ===========================================================================
  task test_backpressure;
    integer t, stable;
    begin
      begin_test(8, "backpressure");
      do_reset;
      cfg_write(CTRL, 8'h03);
      cfg_write(THRESH, 8'd0);
      cfg_write(LEAK_REFR, 8'h00);
      send_event(4'd4, 0);
      step(3);
      check(out_valid === 1'b1 && out_addr === 4'd4, "spike 4 on OUT_ADDR");
      stable = 1;
      for (t = 0; t < 50; t = t + 1) begin
        if (t == 10) send_event(4'd8, 0);
        else if (t == 20) send_event(4'd1, 0);
        else step(1);
        if (!(out_valid === 1'b1 && out_addr === 4'd4)) stable = 0;
      end
      check(stable == 1, "OUT_VALID and OUT_ADDR hold for 50 clocks with OUT_READY low");
      expect_spike(4, "spike 4 after release");
      expect_spike(8, "then 8 (round-robin from 5)");
      expect_spike(1, "then 1");
      expect_no_spike("nothing lost or duplicated");
      check(ovf_f === 1'b0, "no overflow");
      // slow mode: holding OUT_READY high is one handshake
      cfg_write(CTRL, 8'h01);
      send_event(4'd2, 0);
      send_event(4'd3, 0);
      step(4);
      check(out_valid === 1'b1 && out_addr === 4'd2, "slow mode: spike 2 waiting, 3 pending");
      uio_in[OUT_READY] = 1'b1;
      step(20);
      check(out_valid === 1'b1 && out_addr === 4'd3, "slow mode: OUT_READY high 20 clocks takes one");
      uio_in[OUT_READY] = 1'b0;
      step(SLOW_LO);
      expect_spike(3, "slow mode: the next rising edge takes spike 3");
      expect_no_spike("slow mode: nothing left");
      end_test;
    end
  endtask

  // ===========================================================================
  // 9. overflow
  // ===========================================================================
  task test_overflow;
    begin
      begin_test(9, "overflow");
      do_reset;
      cfg_write(CTRL, 8'h03);
      cfg_write(THRESH, 8'd0);
      cfg_write(LEAK_REFR, 8'h00);
      // a neuron that fires in the clock its flag is cleared keeps the new spike
      send_event(4'd2, 0);
      step(3);                                                // 2 waits on OUT_ADDR
      send_event(4'd6, 0);
      step(2);                                                // 6 pending
      ui_in = {4'h0, 4'd6};
      uio_in[IN_VALID]  = 1'b1;                               // 6 fires at the same edge
      uio_in[OUT_READY] = 1'b1;                               // that 2 leaves and 6 moves out
      step(1);
      uio_in[IN_VALID]  = 1'b0;
      uio_in[OUT_READY] = 1'b0;
      step(3);
      check(ovf_f === 1'b0, "set wins over clear: no OVERFLOW");
      expect_spike(6, "first spike from 6");
      expect_spike(6, "second spike from 6 is kept");
      expect_no_spike("nothing else");
      // a real overflow
      send_event(4'd2, 0);
      step(3);                                                // 2 waits on OUT_ADDR
      send_event(4'd6, 0);
      step(1);
      check(ovf_f === 1'b0, "one pending spike is fine");
      send_event(4'd6, 0);
      step(2);
      check(ovf_f === 1'b1, "6 fires again before its spike is sent: OVERFLOW");
      expect_spike(2, "spike 2");
      expect_spike(6, "one spike sent for both");
      expect_no_spike("the merged spike is not sent twice");
      check(ovf_f === 1'b1, "OVERFLOW is sticky");
      send_event(4'd6, 0);
      expect_spike(6, "neuron 6 again");
      check(ovf_f === 1'b1, "still set");
      end_test;
    end
  endtask

  // ===========================================================================
  // 10. peek
  // ===========================================================================
  task test_peek;
    integer n;
    begin
      begin_test(10, "peek");
      do_reset;
      cfg_write(CTRL, 8'h03);
      cfg_write(THRESH, 8'd255);
      cfg_write(LEAK_REFR, 8'h00);
      for (n = 0; n < 16; n = n + 1) set_v(n, 15 * n + 7);    // 7 .. 232
      for (n = 0; n < 16; n = n + 1) expect_v(n, 15 * n + 7, "PEEK shows V of every neuron");
      ui_in = {4'h0, 4'd5};
      uio_in[PEEK] = 1'b1;
      step(1);
      check(uo_out === 8'h00, "the clock after capture still shows the flags");
      step(1);
      check(uo_out === 8'd82, "one clock later uo_out = V[5] = 82");
      ui_in = {4'd7, 4'd5};
      uio_in[IN_VALID] = 1'b1;                                // 3 events, ignored
      step(3);
      uio_in[IN_VALID] = 1'b0;
      ui_in = 8'd0;
      uio_in[4:3] = THRESH;
      uio_in[CFG_WE] = 1'b1;                                  // THRESH = 0, ignored
      step(3);
      uio_in[CFG_WE] = 1'b0;
      ui_in = {4'h0, 4'd15};
      step(2);
      check(uo_out === 8'd232, "new address while PEEK stays high: V[15] a clock later");
      uio_in[PEEK] = 1'b0;
      step(2);
      expect_v(5, 82, "events during PEEK were ignored");
      send_event(4'd0, 0);
      expect_no_spike("the THRESH write during PEEK was ignored");
      end_test;
    end
  endtask

  // ===========================================================================
  // 11. slow_strobes: one action per rising edge, however long the strobe is
  // ===========================================================================
  task test_slow_strobes;
    integer n, k, ok_all;
    begin
      begin_test(11, "slow_strobes");
      do_reset;                                               // slow mode
      cfg_write(THRESH, 8'd255);
      cfg_write(LEAK_REFR, 8'h01);                            // R = 0, L = 1
      ui_in = {4'd1, 4'd0};
      step(1);
      for (n = 1; n <= 20; n = n + 1) begin
        uio_in[IN_VALID] = 1'b1;
        step(n);
        uio_in[IN_VALID] = 1'b0;
        step(1 + n % 3);
      end
      step(4);
      expect_v(0, 20, "IN_VALID high 1..20 clocks: one event each");
      for (n = 1; n <= 20; n = n + 1) begin
        uio_in[TICK] = 1'b1;
        step(n);
        uio_in[TICK] = 1'b0;
        step(1 + n % 3);
      end
      step(4);
      expect_v(0, 0, "TICK high 1..20 clocks: one tick each");
      uio_in[4:3] = THRESH;
      for (n = 1; n <= 20; n = n + 1) begin
        ui_in = n;
        step(1);
        uio_in[CFG_WE] = 1'b1;
        step(n);
        uio_in[CFG_WE] = 1'b0;
        step(1 + n % 3);
      end
      step(4);
      set_v(4'd1, 14);
      check(out_valid === 1'b0, "CFG_WE high 1..20 clocks: THRESH = 20, no spike at 14");
      send_event(4'd1, 6);
      expect_spike(1, "spike at 20");
      cfg_write(THRESH, 8'd0);
      for (k = 0; k < 16; k = k + 1) send_event(k, 0);       // 16 spikes
      step(4);
      ok_all = 1;
      for (n = 1; n <= 16; n = n + 1) begin
        if (!(out_valid === 1'b1 && out_addr === n - 1)) begin
          ok_all = 0;
          $display("      before pulse %0d: OUT_VALID %b OUT_ADDR %0d", n, out_valid, out_addr);
        end
        uio_in[OUT_READY] = 1'b1;
        step(n);
        uio_in[OUT_READY] = 1'b0;
        step(3 + n % 3);
      end
      check(ok_all == 1, "OUT_READY high 1..16 clocks: one spike each, in order");
      check(out_valid === 1'b0, "all 16 taken");
      end_test;
    end
  endtask

  // ===========================================================================
  // 12. config: every field of every register
  // ===========================================================================
  integer thetas[0:8];

  task test_config;
    integer k, t, lk, rf, th;
    begin
      begin_test(12, "config");
      do_reset;
      cfg_write(CTRL, 8'h03);
      cfg_write(LEAK_REFR, 8'h00);
      // THRESH: fire exactly when V2 reaches theta
      thetas[0] = 0;   thetas[1] = 1;   thetas[2] = 2;   thetas[3] = 63; thetas[4] = 64;
      thetas[5] = 128; thetas[6] = 200; thetas[7] = 254; thetas[8] = 255;
      for (k = 0; k < 9; k = k + 1) begin
        th = thetas[k];
        cfg_write(CTRL, 8'h07);                               // CLEAR (FAST, GATE_EN stay 1)
        cfg_write(THRESH, th);
        if (th == 0) begin
          send_event(4'd0, -8);
          expect_spike(0, "theta = 0: every accepted event fires, even w = -8");
        end else begin
          set_v(4'd0, th - 1);
          check(out_valid === 1'b0, "THRESH: no spike at theta - 1");
          send_event(4'd0, 1);
          expect_spike(0, "THRESH: spike when V2 = theta");
        end
      end
      // LEAK: one tick lowers V by L; a tick has work only if L != 0
      cfg_write(THRESH, 8'd255);
      for (lk = 0; lk < 16; lk = lk + 1) begin
        cfg_write(CTRL, 8'h07);
        cfg_write(LEAK_REFR, lk);                             // R = 0
        set_v(4'd1, 100);
        uio_in[TICK] = 1'b1;
        step(1);
        check(active_f === (lk != 0), "LEAK: ACTIVE on a tick only when L != 0");
        uio_in[TICK] = 1'b0;
        step(1);
        expect_v(1, 100 - lk, "LEAK: one tick lowers V by L");
      end
      // REFR: events are dropped for exactly R ticks after a spike
      cfg_write(THRESH, 8'd0);
      for (rf = 0; rf < 4; rf = rf + 1) begin
        cfg_write(CTRL, 8'h07);
        cfg_write(LEAK_REFR, rf * 16);                        // L = 0
        send_event(4'd3, 0);
        expect_spike(3, "REFR: fires");
        for (t = 0; t < rf; t = t + 1) begin
          send_event(4'd3, 0);
          step(1);
          check(drop_f === 1'b1, "REFR: dropped during the R ticks");
          send_tick;
        end
        send_event(4'd3, 0);
        step(1);
        check(drop_f === 1'b0, "REFR: accepted after R ticks");
        expect_spike(3, "REFR: and fires");
      end
      // GATE_EN
      cfg_write(CTRL, 8'h02);
`ifndef GL_TEST
      check(user_project.u_ctrl.gate_en == 1'b0, "GATE_EN = 0 written");
`endif
      send_event(4'd10, 0);
      expect_spike(10, "GATE_EN = 0: same behaviour");
      cfg_write(CTRL, 8'h03);
`ifndef GL_TEST
      check(user_project.u_ctrl.gate_en == 1'b1, "GATE_EN = 1 written");
`endif
      // FAST: a 3-clock strobe is 3 events in fast mode and 1 in slow mode
      cfg_write(CTRL, 8'h07);
      cfg_write(THRESH, 8'd255);
      cfg_write(LEAK_REFR, 8'h00);
      ui_in = {4'd2, 4'd5};
      uio_in[IN_VALID] = 1'b1;
      step(3);
      uio_in[IN_VALID] = 1'b0;
      step(3);
      expect_v(5, 6, "FAST = 1: IN_VALID high 3 clocks = 3 events");
      cfg_write(CTRL, 8'h01);
      ui_in = {4'd2, 4'd5};
      step(1);
      uio_in[IN_VALID] = 1'b1;
      step(3);
      uio_in[IN_VALID] = 1'b0;
      step(4);
      expect_v(5, 8, "FAST = 0: the same strobe = 1 event");
      cfg_write(CTRL, 8'h03);
      // reserved bits and address 3
      cfg_write(LEAK_REFR, 8'hC5);                            // [7:6] reserved: L = 5, R = 0
      set_v(4'd2, 50);
      send_tick;
      expect_v(2, 45, "LEAK_REFR[7:6] ignored: L = 5");
      cfg_write(CTRL, 8'hFB);                                 // [7:3] set, CLEAR = 0
      expect_v(2, 45, "CTRL[7:3] ignored: no CLEAR");
      cfg_write(RSVD, 8'h00);                                 // address 3
      send_event(4'd2, 1);
      expect_no_spike("address 3 is ignored: THRESH still 255");
      expect_v(2, 46, "V = 46");
      send_tick;
      expect_v(2, 41, "address 3 is ignored: L still 5");
      ui_in = {4'd1, 4'd2};
      uio_in[IN_VALID] = 1'b1;
      step(3);
      uio_in[IN_VALID] = 1'b0;
      step(2);
      expect_v(2, 44, "address 3 is ignored: still fast mode");
      end_test;
    end
  endtask

  // ===========================================================================
  // 13. clear
  // ===========================================================================
  task test_clear;
    integer n;
    reg [7:0] v;
    begin
      begin_test(13, "clear");
      do_reset;
      cfg_write(CTRL, 8'h03);
      cfg_write(THRESH, 8'd20);
      cfg_write(LEAK_REFR, 8'h00);                            // R = 0, L = 0
      set_v(4'd1, 10);
      set_v(4'd2, 11);
      set_v(4'd3, 12);
      set_v(4'd4, 13);
      set_v(4'd5, 21);                                        // fires, waits on OUT_ADDR
      step(3);
      set_v(4'd6, 21);                                        // fires, pending
      set_v(4'd6, 21);                                        // fires again: OVERFLOW
      cfg_write(LEAK_REFR, 8'h31);                            // R = 3, L = 1
      set_v(4'd7, 21);                                        // fires, r = 3, pending
      step(2);
      check(out_valid === 1'b1 && ovf_f === 1'b1, "before CLEAR: spike waiting, OVERFLOW set");
`ifndef GL_TEST
      check(user_project.g_neuron[7].u_neuron.r_q == 2'd3, "before CLEAR: neuron 7 refractory");
      check(user_project.u_arb.pend != 16'h0000, "before CLEAR: spikes pending");
`endif
      cfg_write(CTRL, 8'h07);                                 // CLEAR
      check(out_valid === 1'b0, "CLEAR drops the waiting spike");
      check(ovf_f === 1'b0, "CLEAR zeroes OVERFLOW");
`ifndef GL_TEST
      check(user_project.u_arb.pend == 16'h0000, "CLEAR zeroes every pending flag");
`endif
      for (n = 0; n < 16; n = n + 1) begin
        peek_v(n, v);
        check(v === 8'd0, "CLEAR zeroes every V");
      end
      uio_in[OUT_READY] = 1'b1;
      step(10);
      uio_in[OUT_READY] = 1'b0;
      step(2);
      check(out_valid === 1'b0, "no stale spike comes out");
      send_event(4'd7, 3);
      step(1);
      check(drop_f === 1'b0, "CLEAR zeroes r: neuron 7 accepts at once");
      expect_v(7, 3, "V = 3");
      send_event(4'd8, 7);
      send_event(4'd8, 7);
      expect_no_spike("configuration kept: 14 < THRESH = 20");
      send_event(4'd8, 6);
      expect_spike(8, "fires at 20");
      send_tick;
      expect_v(7, 2, "configuration kept: L = 1");
      send_event(4'd8, 5);
      step(1);
      check(drop_f === 1'b1, "configuration kept: R = 3");
      end_test;
    end
  endtask

  // ===========================================================================
  // 14/15. random, and the same run with clock gating off
  // ===========================================================================
  localparam integer NRAND  = 50000;               // per seed; two seeds = 100,000 clocks
  localparam integer SEED_A = 32'h1F16_0001;
  localparam integer SEED_B = 32'h5EED_00B7;
  reg [7:0] trace[0:2*NRAND-1];
  integer   trace_bad;
  integer   tot_events, tot_drops, tot_spikes, tot_xfers, tot_merged, tot_ticks;
  integer   gated_clocks;

  task random_run(input gate, input integer seed0, input integer base, input integer cmp);
    integer seed, c, r1, r2, r3, w, a, pk_left, pk_a, rdy, ev, tk, we, ca, d;
    begin
      seed = seed0;
      do_reset;
      cfg_write(CTRL, {6'b0, 1'b1, gate});
      cfg_write(THRESH, 8'd24);
      cfg_write(LEAK_REFR, 8'h11);
      pk_left = 0;
      pk_a    = 0;
      rdy     = 0;
`ifndef GL_TEST
      for (c = 0; c < 16; c = c + 1) gclk_edges[c] = 0;
      clk_edges = 0;
      count_en  = 1'b1;
`endif
      for (c = 0; c < NRAND; c = c + 1) begin
        r1 = $random(seed) & 32'h7FFF_FFFF;
        r2 = $random(seed) & 32'h7FFF_FFFF;
        r3 = $random(seed) & 32'h7FFF_FFFF;
        ev = (r1 % 100) < 45;                           // events on 45% of clocks
        tk = ((r1 / 128) % 100) < 3;                    // ticks on 3%
        we = (r2 % 1000) < 6;                           // writes on 0.6%
        ca = (r2 / 1024) % 4;
        a  = ((r2 / 4096) % 4 == 0) ? (r2 / 16384) % 16 : (r2 / 16384) % 4;  // 0..3 are hot
        w  = ((r3 % 10) < 7) ? 1 + (r3 / 16) % 7 : (r3 / 16) % 16 - 8;
        d  = (w & 15) * 16 + a;
        if (we) begin
          // An event in the clock of a CTRL write would read the GATE_EN bit as
          // part of its address, and then the two runs of test 15 would differ.
          if (ca == 2) ev = 0;
          case (ca)
            0: d = ((r3 / 256) % 4 == 0) ? (r3 / 1024) % 256 : (r3 / 1024) % 96;
            2: d = ((r3 / 256) % 32) * 8 + (((r3 / 8192) % 16) == 0) * 4 +
                   (((r3 / 131072) % 8) != 0) * 2 + gate;
            default: d = (r3 / 256) % 256;
          endcase
        end
        if (((r1 / 65536) % 100) < 15) rdy = !rdy;      // OUT_READY in bursts
        if (pk_left > 0) pk_left = pk_left - 1;
        else if (((r1 / 1048576) % 1000) < 4) begin
          pk_left = 1 + (r2 / 1048576) % 6;
          pk_a    = (r3 / 1048576) % 16;
        end
        if (pk_left > 0) d = (d & 8'hF0) | pk_a;
        ui_in  = d;
        uio_in = {r1[30], pk_left > 0, tk[0], ca[1:0], we[0], rdy[0], ev[0]};
        step(1);
        if (cmp) begin
          if (uo_out !== trace[base+c]) begin
            trace_bad = trace_bad + 1;
            if (trace_bad <= 10)
              $display("      clock %0d: GATE_EN=0 gives %b, GATE_EN=1 gave %b", base + c, uo_out,
                       trace[base+c]);
          end
        end else begin
          trace[base+c] = uo_out;
        end
      end
`ifndef GL_TEST
      count_en = 1'b0;
      if (gate) begin
        for (c = 0; c < 16; c = c + 1) gated_clocks = gated_clocks + gclk_edges[c];
      end
`endif
      tot_events = tot_events + model.n_events;
      tot_drops  = tot_drops + model.n_drops;
      tot_spikes = tot_spikes + model.n_spikes;
      tot_xfers  = tot_xfers + model.n_xfers;
      tot_merged = tot_merged + model.n_merged;
      tot_ticks  = tot_ticks + model.n_ticks;
      uio_in = 8'h00;
      step(20);
    end
  endtask

  task test_random;
    begin
      begin_test(14, "random");
      tot_events   = 0;
      tot_drops    = 0;
      tot_spikes   = 0;
      tot_xfers    = 0;
      tot_merged   = 0;
      tot_ticks    = 0;
      gated_clocks = 0;
      random_run(1'b1, SEED_A, 0, 0);
      random_run(1'b1, SEED_B, NRAND, 0);
      $display("    %0d clocks: %0d events (%0d dropped), %0d ticks, %0d spikes, %0d sent, %0d merged",
               2 * NRAND, tot_events, tot_drops, tot_ticks, tot_spikes, tot_xfers, tot_merged);
`ifndef GL_TEST
      $display("    neuron clocks with gating on: %0.1f%% of main-clock edges",
               100.0 * gated_clocks / (16.0 * 2 * NRAND));
`endif
      check(tot_spikes > 1000 && tot_drops > 100 && tot_merged > 0 && tot_xfers > 1000,
            "the random run reaches spikes, drops, overflow and backpressure");
      end_test;
    end
  endtask

  task test_gating_equivalence;
    begin
      begin_test(15, "gating_equivalence");
      trace_bad = 0;
      random_run(1'b0, SEED_A, 0, 1);
      random_run(1'b0, SEED_B, NRAND, 1);
      check(trace_bad == 0, "GATE_EN = 0 and GATE_EN = 1 give identical outputs, clock for clock");
      if (trace_bad == 0) $display("    identical on all %0d clocks", 2 * NRAND);
      end_test;
    end
  endtask

  // ===========================================================================
  // results.xml (JUnit) and the summary
  // ===========================================================================
  task write_results;
    integer fd, n, nfail;
    begin
      nfail = 0;
      fd = $fopen("results.xml", "w");
      $fdisplay(fd, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>");
      $fdisplay(fd, "<testsuites name=\"results\">");
`ifdef GL_TEST
      $fdisplay(fd, "  <testsuite name=\"lif16_gate_level\" package=\"lif16\">");
`else
      $fdisplay(fd, "  <testsuite name=\"lif16_rtl\" package=\"lif16\">");
`endif
      for (n = 1; n <= NTESTS; n = n + 1) begin
        $fdisplay(fd, "    <testcase name=\"%0s\" classname=\"tb\" time=\"%0.6f\">", tname[n],
                  tns[n] * 1.0e-9);
        if (tfail[n]) begin
          $fdisplay(fd, "      <failure message=\"%0s\"/>", tmsg[n]);
          nfail = nfail + 1;
        end
        $fdisplay(fd, "    </testcase>");
      end
      $fdisplay(fd, "  </testsuite>");
      $fdisplay(fd, "</testsuites>");
      $fclose(fd);
      $display("");
      $display("==============================================================");
`ifdef GL_TEST
      $display(" LIF-16 gate-level: %0d of %0d tests passed", NTESTS - nfail, NTESTS);
`else
      $display(" LIF-16 RTL: %0d of %0d tests passed", NTESTS - nfail, NTESTS);
`endif
      $display(" latency event -> OUT_VALID: fast mode %0d clocks, slow mode %0d clocks",
               fast_latency, slow_latency);
      $display(" chip/model mismatches: %0d", mismatches);
      $display("==============================================================");
    end
  endtask

  // ===========================================================================
  // Measurement workloads (WORKLOAD): +activity=5|25|100 +gate=0|1
  // 100,000 clocks, input events on the given share of clocks (random neuron,
  // weight +1..+7), a tick every 100 clocks, theta = 64, L = 1, R = 1, fast
  // mode, host always ready. Dump a VCD for power analysis with +vcd.
  // ===========================================================================
`ifdef WORKLOAD
  task run_workload;
    integer act, gate, seed, c, r1, k, fd, ntrace;
    reg [8*40-1:0] vcd_name;
    begin
      if (!$value$plusargs("activity=%d", act)) act = 25;
      if (!$value$plusargs("gate=%d", gate)) gate = 1;
      // +trace writes the first `ntrace` clocks to trace.csv: the input event,
      // the tick, which neurons fired, and V of all sixteen neurons
      if (!$value$plusargs("trace_clocks=%d", ntrace)) ntrace = 4000;
      fd = 0;
      if ($test$plusargs("trace")) fd = $fopen("trace.csv", "w");
      seed = 32'h0000_1F16 + act;
      do_reset;
      cfg_write(CTRL, {6'b0, 1'b1, gate[0]});
      cfg_write(THRESH, 8'd64);
      cfg_write(LEAK_REFR, 8'h11);
      uio_in[OUT_READY] = 1'b1;
      step(4);
      if ($test$plusargs("vcd")) begin
        $sformat(vcd_name, "workload_%0d_gate%0d.vcd", act, gate);
        $dumpfile(vcd_name);
        $dumpvars(0, tb.user_project);
      end
`ifndef GL_TEST
      for (k = 0; k < 16; k = k + 1) gclk_edges[k] = 0;
      clk_edges = 0;
      count_en  = 1'b1;
`endif
      if (fd != 0) begin
        $fwrite(fd, "clock,event,addr,weight,tick,fired");
        for (k = 0; k < 16; k = k + 1) $fwrite(fd, ",v%0d", k);
        $fwrite(fd, "\n");
      end
      for (c = 0; c < 100000; c = c + 1) begin
        r1 = $random(seed) & 32'h7FFF_FFFF;
        ui_in = (1 + (r1 / 256) % 7) * 16 + (r1 / 4096) % 16;   // weight +1..+7, any neuron
        uio_in[IN_VALID] = (r1 % 100) < act;
        uio_in[TICK]     = (c % 100) == 99;
        step(1);
        if (fd != 0 && c < ntrace) begin
          // the model's state equals the chip's, checked every clock
          $fwrite(fd, "%0d,%0d,%0d,%0d,%0d,%0d", c, uio_in[IN_VALID], ui_in[3:0], ui_in[7:4],
                  uio_in[TICK], model.fired);
          for (k = 0; k < 16; k = k + 1) $fwrite(fd, ",%0d", model.v_flat[8*k+:8]);
          $fwrite(fd, "\n");
        end
      end
      if (fd != 0) $fclose(fd);
      uio_in[IN_VALID] = 1'b0;
      uio_in[TICK]     = 1'b0;
      if ($test$plusargs("vcd")) $dumpoff;
`ifndef GL_TEST
      count_en = 1'b0;
      k = 0;
      for (c = 0; c < 16; c = c + 1) k = k + gclk_edges[c];
`endif
      step(10);
      $display("WORKLOAD activity=%0d%% gate=%0d clocks=100000 events=%0d spikes=%0d sent=%0d merged=%0d",
               act, gate, model.n_events, model.n_spikes, model.n_xfers, model.n_merged);
`ifndef GL_TEST
      $display("WORKLOAD neuron clock activity %0.2f%% (%0d gated edges of %0d)",
               100.0 * k / (16.0 * clk_edges), k, 16 * clk_edges);
`endif
      if (mismatches != 0) $display("WORKLOAD chip/model mismatches: %0d", mismatches);
    end
  endtask
`endif

  // ===========================================================================
  // Main
  // ===========================================================================
  initial begin
    ena          = 1'b1;
    rst_n        = 1'b0;
    ui_in        = 8'h00;
    uio_in       = 8'h00;
    fast_mode    = 0;
    trace_bad    = 0;
    slow_latency = -1;
    fast_latency = -1;
`ifdef WORKLOAD
    run_workload;
`else
    test_reset;
    test_integrate_fire;
    test_saturation;
    test_leak_to_zero;
    test_refractory;
    test_same_clock;
    test_all_fire;
    test_backpressure;
    test_overflow;
    test_peek;
    test_slow_strobes;
    test_config;
    test_clear;
    $dumpoff;
    test_random;
    test_gating_equivalence;
    write_results;
`endif
    $finish;
  end

  // Watchdog
  initial begin
    #40_000_000;
    $display("TIMEOUT");
    $finish;
  end

endmodule
