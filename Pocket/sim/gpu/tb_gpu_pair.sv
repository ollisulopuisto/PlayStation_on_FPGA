`timescale 1ns/1ps
// Two GraphicProcessingUnits, the reference (ref_) and the changed one (new_), draw the same random
// command list; each has its own driver and video memory with the same pseudo-random delays.
// LOCK=1: all outputs must match at every clock. LOCK=0: only the order and contents of what they draw,
// write and return must match (for changes that move work in time).
// KIND picks the commands: 0 all, 1 no rectangles, 2 no polygons.
// TALL=1: also polygons more than 1023 lines high (after the coordinates wrap), which the console does not draw.
module gpu_side #(parameter bit NEW = 0, parameter int OPS = 1024) (
  input clk, input reset, input [35:0] ops [OPS], input int n_ops,
  output [9:0] ctl, output [7:0] halt_code, output busy,
  output view_on, output [9:0] view_x, output [8:0] view_y, output [23:0] view_c,
  output wreq, output [18:0] adrs, output [15:0] wdata, output rreq, output [2:0] burst, output freq,
  output read_ack, output [31:0] dout, output logic st_read, output logic st_mid,
  output logic ev_w, output logic done);

  logic [15:0] vram [524288];
  initial for (int i = 0; i < 524288; i++) vram[i] = (i * 40503) >> 7 ^ (i % 11 == 0 ? 16'h0 : 16'h1);

  int pc = 0, gap = 0, reads = 0; logic waiting = 0;
  logic [35:0] op; assign op = ops[pc < n_ops ? pc : 0];
  logic half = 0, exe = 0, outv = 0;
  logic [31:0] lfsr = 32'h13579bdf;   // delays: advances once per use, so equal histories get equal delays
  wire idle = !reset && gap == 0 && pc < n_ops && !waiting && !done;
  wire gp0 = idle && op[34:32] == 0 && !busy;
  wire gp1 = idle && op[34:32] == 1 && !busy;
  assign st_read = idle && op[34:32] == 2; assign st_mid = op[0];
  wire rd = idle && op[34:32] == 3 && !busy;
  wire sw = idle && op[34:32] == 4 && !busy;
  logic wack = 0, rack = 0; logic [63:0] rdata;
  logic view_on_w; wire [7:0] R, G, B; wire fill_on, dispW, dispH, flip, side, drawing, vbusy;
  assign view_c = {B, G, R};
  assign ctl = {fill_on, dispW, dispH, flip, side, drawing, vbusy, gp0, gp1, rd};
`define PORTS .p_reset(reset), .m_clock(clk), .din(op[31:0]), .dout(dout), .read_ack(read_ack), .read_status(st_read), \
    .write_status(gp1), .WriteData(gp0), .ReadData(rd), .vblank_begin(1'b0), .vblank_end(1'b0), .hsync(1'b0), \
    .busy_recieve_dmablock(1'b0), .busy(busy), .drawing(drawing), .vram_busy(vbusy), .sw_texcache_off(1'b0), \
    .sw_outview_on(outv), .sw_view_half(half), .sw_texture_off(1'b0), .sw_kernel_run(!exe), .view_on(view_on), \
    .view_x(view_x), .view_y(view_y), .view_R(R), .view_G(G), .view_B(B), .fill_view_on(fill_on), .dispW(dispW), \
    .dispH(dispH), .vram_adrs(adrs), .vram_write_data(wdata), .vram_burst(burst), .vram_write_req(wreq), \
    .vram_read_req(rreq), .vram_write_ack(wack), .vram_read_ack(rack), .vram_read_data(rdata), .vram_flush_req(freq), \
    .texture_full(1'b1), .display_flip(flip), .draw_notdisp_side(side), .halt_code(halt_code), .dbg_in(16'h0), \
    .dbg(), .dbg_gpu()
  generate if (NEW) begin : g new_GraphicProcessingUnit u (`PORTS); end
  else begin : g ref_GraphicProcessingUnit u (`PORTS); end endgenerate

  int wcnt = 0, rcnt = 0; logic [18:0] ra;
  assign ev_w = wreq && !wack && wcnt == 0;
  always @(posedge clk) begin
    wack <= 0; rack <= 0;
    if (reset) begin pc <= 0; gap <= 0; done <= 0; waiting <= 0; end
    else begin
      if (gap != 0) gap <= gap - 1;
      if (gp0 || gp1 || st_read || sw || rd) begin
        lfsr <= {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
        gap <= op[35] ? 0 : lfsr[5:0] < 40 ? 0 : 32'(lfsr[2:0]);
      end
      if (gp0 || gp1 || st_read || sw) pc <= pc + 1;
      if (sw) {outv, exe, half} <= op[2:0];
      if (rd) waiting <= 1;
      if (waiting && read_ack) begin
        waiting <= 0;
        if (reads + 1 >= op[31:0]) begin reads <= 0; pc <= pc + 1; end else reads <= reads + 1;
      end
      if (pc == n_ops && !busy && !rreq && !wreq && !freq) done <= 1;
      if (halt_code != 0) done <= 1;
      // memory: a request stays up until its ack
      if (wcnt == 0) begin
        if ((wreq || freq) && !wack) begin
          if (wreq) vram[adrs] <= wdata;
          wcnt <= 1 + 32'(lfsr[8:7]);
        end
      end else begin wcnt <= wcnt - 1; if (wcnt == 1) wack <= 1; end
      if (rcnt == 0) begin if (rreq && !rack) begin ra <= adrs; rcnt <= 2 + 32'(lfsr[11:9]); end end
      else begin
        rcnt <= rcnt - 1;
        if (rcnt == 1) begin rack <= 1; rdata <= {vram[ra+3], vram[ra+2], vram[ra+1], vram[ra]}; end
      end
    end
  end
endmodule

module tb_gpu_pair;
  parameter int SEED = 1, CMDS = 300, KIND = 0, LOCK = 1, RUNS = 20, TALL = 0;
  localparam int OPS = 65536;
  logic clk = 0, reset = 1; always #5 clk = !clk;
  logic [35:0] ops [OPS]; int n = 0;
  wire [9:0] ctl [2]; wire [7:0] halt [2]; wire busy [2], von [2]; wire [9:0] vx [2]; wire [8:0] vy [2];
  wire [23:0] vc [2]; wire wreq [2]; wire [18:0] adrs [2]; wire [15:0] wdata [2]; wire rreq [2];
  wire [2:0] burst [2]; wire freq [2], rdack [2]; wire [31:0] dout [2]; wire st [2], mid [2], evw [2], dn [2];
  for (genvar k = 0; k < 2; k++) begin : s
    gpu_side #(.NEW(k), .OPS(OPS)) i (.clk, .reset, .ops, .n_ops(n), .ctl(ctl[k]), .halt_code(halt[k]), .busy(busy[k]),
      .view_on(von[k]), .view_x(vx[k]), .view_y(vy[k]), .view_c(vc[k]), .wreq(wreq[k]), .adrs(adrs[k]), .wdata(wdata[k]),
      .rreq(rreq[k]), .burst(burst[k]), .freq(freq[k]), .read_ack(rdack[k]), .dout(dout[k]), .st_read(st[k]),
      .st_mid(mid[k]), .ev_w(evw[k]), .done(dn[k]));
  end

  int unsigned rs; function automatic int unsigned rnd(int unsigned m);
    rs = rs ^ (rs << 13); rs = rs ^ (rs >> 17); rs = rs ^ (rs << 5); return m == 0 ? rs : rs % m;
  endfunction
  function automatic void put(int t, logic [31:0] d, logic fast = 0); ops[n] = {fast, 3'(t), d}; n++; endfunction
  int cx, cy, ext;
  int depth = 0, seen [4][5];    // rectangles by size (free, 1, 8, 16) and texture (none, 4, 8, 15, 15 bit)
  function automatic logic [31:0] xy();   // a vertex near (cx, cy); the 11-bit value may carry junk above it
    int x = cx + int'(rnd(ext)) - ext / 2, y = cy + int'(rnd(ext)) - ext / 2;
    if (rnd(12) == 0) y = cy;
    return {rnd(4) == 0 ? 5'(rnd(32)) : {5{y[10]}}, 11'(y), rnd(4) == 0 ? 5'(rnd(32)) : {5{x[10]}}, 11'(x)};
  endfunction
  function automatic void maybe_status(logic m); if (rnd(20) == 0) put(2, 32'(m)); endfunction
  function automatic void command();
    logic [7:0] op; logic fast = rnd(2) == 1; int k = rnd(100), w, h; logic [31:0] w1;
    ext = rnd(10) == 0 ? 900 : rnd(3) == 0 ? 120 : 20;
    cx = int'(rnd(rnd(4) == 0 ? 1100 : 340)) - 40; cy = int'(rnd(rnd(4) == 0 && (ext < 900 || TALL != 0) ? 560 : 260)) - 20;
    if (k < 45 && KIND != 2) begin       // polygons
      op = 8'h20 | 8'(rnd(32)); put(0, {op, 24'(rnd(0))}, fast);
      for (int v = 0; v < (op[3] ? 4 : 3); v++) begin
        if (op[4] && v != 0) put(0, rnd(0), fast);
        maybe_status(1);
        put(0, xy(), fast);
        if (op[2]) begin
          w1 = rnd(0); if (v == 1) begin w1[25] = 0; depth = 32'(w1[24:23]); end   // no dither bit: see T52
          put(0, w1, fast);
        end
      end
    end else if (k < 70 && KIND != 1) begin   // rectangles
      op = 8'h60 | 8'(rnd(32)); seen[op[4:3]][op[2] ? depth + 1 : 0]++; put(0, {op, 24'(rnd(0))}, fast); put(0, xy(), fast);
      if (op[2]) put(0, rnd(0), fast);
      if (op[4:3] == 0) put(0, {6'(rnd(64)), 10'(rnd(rnd(9) == 0 ? 600 : 40)), 6'(rnd(64)), 10'(rnd(rnd(9) == 0 ? 1024 : 60))}, fast);
    end else if (k < 74) begin
      put(0, {8'h02, 24'(rnd(0))}, fast); put(0, xy(), fast); put(0, {16'(rnd(50)), 16'(rnd(90))}, fast);
    end else if (k < 80) begin                // to video memory, and back
      w = 1 + rnd(12); h = 1 + rnd(6); w1 = {16'(rnd(512)), 16'(rnd(1024))};
      put(0, {3'b101, 29'(rnd(0))}); put(0, w1); put(0, {16'(h), 16'(w)});
      for (int i = 0; i < (w * h + 1) / 2; i++) put(0, rnd(0), fast);
      if (rnd(2) == 0) begin
        put(0, {3'b110, 29'(rnd(0))}); put(0, w1); put(0, {16'(h), 16'(w)}); put(3, (w * h + 1) / 2);
      end
    end else if (k < 82) begin put(0, 32'h80000000 | rnd(24'hffffff)); for (int i = 0; i < 3; i++) put(0, rnd(0)); end
    else if (k < 84) begin put(0, {8'h40 | 8'(rnd(4)), 24'(rnd(0))}); put(0, xy()); put(0, xy()); end
    else if (k < 85) begin put(0, 32'h58000000); for (int i = 0; i < 5; i++) put(0, rnd(0) & 32'h0fffffff); put(0, 32'h55555555); end
    else if (k < 87) begin                    // a command cut short
      op = 8'h20 | 8'(rnd(32)); if (KIND == 2) op = 8'h64;
      put(0, {op, 24'(rnd(0))}); for (int i = 0; i < 2; i++) put(0, xy()); put(1, 32'h01000000);
    end
    else if (k < 89) put(0, {8'(rnd(2)), 24'(rnd(0))});
    else if (k < 91) begin w1 = {8'hE1, 24'(rnd(0))}; depth = 32'(w1[8:7]); put(0, w1); end
    else if (k < 93) begin put(0, {8'hE3, 4'h0, rnd(2) ? 10'd0 : 10'(rnd(100)), rnd(2) ? 10'd0 : 10'(rnd(700))});
                           put(0, {8'hE4, 4'h0, 10'(100 + rnd(400)), 10'(200 + rnd(824))}); end
    else if (k < 95) put(0, {8'hE5, 2'h0, 11'(int'(rnd(300)) - 30), 11'(int'(rnd(400)) - 30)});
    else if (k < 96) put(0, {8'hE2 + 8'(4 * rnd(2)), 24'(rnd(0))});
    else if (k < 97) put(1, {8'h05, 24'(rnd(3) * 320 | (rnd(2) * 240) << 10)});
    else if (k < 98) put(1, {8'h08, 24'(rnd(256))});
    else if (k < 99) begin put(1, {8'h10, 24'(rnd(9))}); put(1, {8'h04, 24'(rnd(4))}); put(3, 1); end
    else put(4, rnd(8));
    maybe_status(0);
  endfunction

  // What each side did, in order. The texture page bits of the status are compared between commands only:
  // a polygon sets them, and nothing reads them while its words arrive.
  localparam int EV = 1 << 22;
  logic [47:0] q [2][EV]; int nq [2]; int errors = 0, views = 0, writes = 0, clocks = 0, limit;
  function automatic void ev(int k, logic [47:0] v); q[k][nq[k] % EV] = v; nq[k]++; endfunction
  logic [255:0] a [2];
  always_comb for (int k = 0; k < 2; k++)
    a[k] = 256'({halt[k], ctl[k], busy[k], von[k], von[k] ? {vx[k], vy[k], vc[k]} : 43'd0, wreq[k], wreq[k] ? {adrs[k], wdata[k]} : 35'd0,
             rreq[k], rreq[k] ? {adrs[k], burst[k]} : 22'd0, freq[k], rdack[k], st[k],
             rdack[k] ? dout[k] : st[k] ? dout[k] & (mid[k] || busy[k] ? 32'hffff7800 : 32'hffffffff) : 32'd0});
  always @(negedge clk) if (!reset) begin
    clocks++;
    for (int k = 0; k < 2; k++) if (!dn[k]) begin
      if (von[k]) ev(k, {5'd1, vx[k], vy[k], vc[k]});
      if (evw[k]) ev(k, {5'd2, 8'd0, adrs[k], wdata[k]});
      if (rdack[k]) ev(k, {16'd3, dout[k]});
      if (halt[k] != 0) ev(k, {40'd4, halt[k]});
    end
    if (LOCK != 0 && a[0] !== a[1]) begin
      if (errors < 5) $display("clock %0d: outputs differ op %0d/%0d (%h)\n ref %h\n new %h", clocks, s[0].i.pc, n, ops[s[0].i.pc], a[0], a[1]);
      errors++;
    end
  end

  initial begin
    for (int run = 0; run < RUNS && errors == 0; run++) begin
      rs = 32'h9e3779b9 * (SEED * 1000 + run + 1); depth = 0;
      n = 0; nq[0] = 0; nq[1] = 0; reset = 1; repeat (5) @(posedge clk);
      put(1, 0); put(0, 32'hE3000000); put(0, 32'hE4000000 | 479 << 10 | 1023); put(1, 32'h08000001 + rnd(4)); put(4, rnd(3) == 0 ? rnd(8) : 0);
      for (int i = 0; i < CMDS; i++) command();
      #1 reset = 0;
      limit = clocks + 20000 * CMDS;
      while (!(dn[0] && dn[1]) && clocks < limit) @(posedge clk);
      if (!(dn[0] && dn[1])) begin   // the reference hangs too, e.g. on a line to x 1023 drawn in steps of two
        $display("run %0d stuck at op %0d and %0d: %h %h %h %h", run, s[0].i.pc, s[1].i.pc, ops[s[0].i.pc-3], ops[s[0].i.pc-2], ops[s[0].i.pc-1], ops[s[0].i.pc]);
        if (s[0].i.pc != s[1].i.pc) errors++;
      end
      if (halt[0] != 0) $display("run %0d halted: %h at op %0d", run, halt[0], s[0].i.pc);
      for (int i = 0; i < 524288; i++) if (s[0].i.vram[i] !== s[1].i.vram[i]) begin errors++; if (errors < 5) $display("video memory %h differs", i); end
      if (nq[0] != nq[1]) begin errors++; $display("run %0d: %0d events, %0d expected", run, nq[1], nq[0]); end
      if (nq[0] > EV) $fatal(1, "event list too short");
      for (int i = 0; i < nq[0]; i++) begin
        if (q[0][i] !== q[1][i]) begin errors++; if (errors < 5) $display("run %0d event %0d: %h, expected %h", run, i, q[1][i], q[0][i]); end
        if (q[0][i][47:43] == 1) views++; if (q[0][i][47:43] == 2) writes++;
      end
    end
    $display("%0d runs, %0d clocks, %0d pixels, %0d memory writes, %0d errors", RUNS, clocks, views, writes, errors);
    $display("rectangles by size (free, 1, 8, 16) x texture (none, 4, 8, 15, 15 bit): %p", seen);
    if (errors == 0) $display("PASS gpu_pair lock=%0d kind=%0d", LOCK, KIND); else $fatal(1, "FAIL");
    $finish;
  end
endmodule
