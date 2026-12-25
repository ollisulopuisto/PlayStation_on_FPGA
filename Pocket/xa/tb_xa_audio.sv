// SPDX-License-Identifier: MIT
// xa_audio against the frames of xa_ref.py, plus full/flush/pace. See run_xa_tests.sh.
`timescale 1ns/1ps
module tb_xa_audio;
    parameter SECTORS = 2, FRAMES = 1, CONTROL = 0, PCM = 0;
    localparam LINES = PCM != 0 ? 2353 : 2305;   // coding byte and the sector
    parameter [31:0] ATT = 32'h80000080, VOL = 32'h7fff7fff;
    reg clk = 0; always #12.5 clk = ~clk;
    reg rst = 1, start = 0, wr = 0, flush = 0, sec = 0, muted = 0;
    reg [7:0] coding = 0, d = 0;
    wire signed [15:0] l, r; wire tick, full, due;
    reg run33 = 0; reg [15:0] acc33 = 0;
    always @(posedge clk) {run33, acc33} <= {1'b0, acc33} + 17'd55491;   // 33.8688 / 40
    xa_audio dut (.p_reset(rst), .m_clock(clk), .run33(run33), .start(start), .pcm(PCM != 0), .coding(coding), .wr(wr), .wdata(d),
        .flush(flush), .full(full), .sec_start(sec), .sec_double(1'b1), .sec_due(due), .muted(muted), .cd_on(1'b1),
        .att_ll(ATT[31:24]), .att_lr(ATT[23:16]), .att_rl(ATT[15:8]), .att_rr(ATT[7:0]),
        .vol_l(VOL[31:16]), .vol_r(VOL[15:0]), .out_l(l), .out_r(r), .tick44(tick),
        .cap_req(creq), .cap_ch(cch), .cap_data(), .cap_ack(creq && &wcnt));
    wire creq, cch; reg [4:0] wcnt = 0;          // the sound RAM is busy for up to 31 clocks
    always @(posedge clk) wcnt <= wcnt + 5'd1;
    reg [7:0] sdat [0:LINES*SECTORS-1]; reg [31:0] want [0:FRAMES-1];
    reg [1023:0] fs, fw;
    integer i, n = 0, bad = 0, t0 = 0, ticks = 0, secs = 0;
    reg check = 0;
    task put(input integer s); begin
        @(posedge clk) begin coding <= sdat[LINES*s]; start <= PCM == 0; end
        @(posedge clk) start <= 0;
        for (i = 1; i < LINES; i = i + 1) begin
            @(posedge clk) begin d <= sdat[LINES*s + i]; wr <= 1; end
            @(posedge clk) wr <= 0;
        end
    end endtask
    // the output of a tick is complete well before the next one
    always @(posedge clk) if (tick) begin
        ticks <= ticks + 1;
        if (check && dut.playing && (n > 0 || dut.played)) begin
            if (n < FRAMES && {l, r} !== want[n]) begin
                if (bad < 5) $display("frame %0d: got %h%h want %h", n, l, r, want[n]);
                bad = bad + 1;
            end
            n = n + 1;
        end
    end
    integer s;
    task control; begin
        put(0); put(0); if (full) begin $display("full too early"); bad = bad + 1; end
        put(0); repeat (4) @(posedge clk); if (!full) begin $display("not full"); bad = bad + 1; end
        repeat (600000) @(posedge clk); if (!dut.playing) begin $display("does not play"); bad = bad + 1; end
        flush <= 1; @(posedge clk) flush <= 0; repeat (3) @(posedge clk);
        if (full || dut.playing) begin $display("flush"); bad = bad + 1; end
        repeat (600000) @(posedge clk); if (dut.playing) begin $display("plays after flush"); bad = bad + 1; end
        // pace: 150 sectors a second, whatever the delay of the reader
        repeat (6) begin
            if (due) sec <= 1;
            @(posedge clk) sec <= 0; repeat (2) @(posedge clk);
        end
        while (!due) @(posedge clk);
        t0 = $time / 1000;
        for (s = 0; s < 4; s = s + 1) begin
            repeat (20000 * s) @(posedge clk);
            sec <= 1; @(posedge clk) sec <= 0; repeat (2) @(posedge clk);
            while (!due) @(posedge clk);
        end
        t0 = $time / 1000 - t0;                      // four periods of 6,667 us
        if (t0 < 26660 || t0 > 26674) begin $display("pace: %0d us", t0); bad = bad + 1; end
    end endtask
    initial begin
        if (!$value$plusargs("s=%s", fs) || !$value$plusargs("w=%s", fw)) $display("FAIL: +s and +w are needed");
        $readmemh(fs, sdat); $readmemh(fw, want);
        repeat (4) @(posedge clk); rst <= 0; check <= 1;
        for (s = 0; s < SECTORS; s = s + 1) put(s);
        wait (n > 100); wait (!dut.playing); repeat (2000) @(posedge clk);
        if (n < FRAMES || n > FRAMES + 1) begin $display("frames %0d, want %0d", n, FRAMES); bad = bad + 1; end
        if (l !== 0 || r !== 0) begin $display("not silent at the end"); bad = bad + 1; end
        check <= 0;
        if (CONTROL != 0) control;
        if (bad == 0) $display("PASS xa_audio %0d frames", n); else $display("FAIL xa_audio %0d", bad);
        $finish(0);
    end
    initial begin #600_000_000; $display("FAIL xa_audio: timeout"); $finish; end
endmodule
