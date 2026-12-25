`timescale 1ns/1ps
// CDROM_controller as the Pocket build has it (T32, T33): track list, positions, Play, and reading while the
// CPU runs. The disc is a formula: byte n of sector s is s + n (mod 256), with a track list in sector 0:
// track 1 data 00:02:00-00:02:20, tracks 2 and 3 audio 00:02:20-00:02:35-00:02:50. LIST=0: no list.
module tb_cdrom_tracks;
    parameter LIST = 1, LATENCY = 3;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg [1:0] adrs = 0;
    reg [7:0] din = 0;
    reg rd = 0, wr = 0;
    wire [7:0] dout, halt_code, xa_data;
    wire running, file_read_req, xa_wr, xa_flush, xa_sec, xa_start, cdda;
    wire [31:0] file_adrs;
    reg file_ack = 0;
    reg [7:0] file_data = 0;
    integer drain = 0, due = 0, sector_time = 30000;
    CDROM_controller dut(.p_reset(rst), .m_clock(clk), .io_adrs(adrs), .Read(rd), .io_dout(dout), .io_din(din),
        .Write(wr), .running(running), .run33(1'b1), .interrupt_out(), .file_adrs(file_adrs),
        .file_read_req(file_read_req), .file_preload(), .file_ack(file_ack), .file_data(file_data), .file_error(1'b0),
        .dma_read_req(1'b0), .dma_read_Dout(), .sw_cdrom_ctrl(2'b00), .halt_code(halt_code), .dbg(), .dbg_in(16'd0),
        .dbg_irq(), .dbg32(), .xa_full(1'b0), .xa_empty(drain == 0), .xa_due(due == 0), .xa_wr(xa_wr), .xa_data(xa_data), .xa_sec(xa_sec),
        .xa_flush(xa_flush), .xa_start(xa_start), .cdda(cdda), .xa_coding(), .xa_double(), .xa_muted(),
        .xa_ll(), .xa_lr(), .xa_rl(), .xa_rr());

    // the disc
    reg [63:0] entry [0:3];
    initial begin
        entry[0] = 64'hA5_00_02_32_03_00_02_32;
        entry[1] = 64'hA5_00_02_00_00_00_02_14;
        entry[2] = 64'hA5_00_02_14_01_00_02_23;
        entry[3] = 64'hA5_00_02_23_01_00_02_32;
    end
    function [7:0] disc(input [31:0] a);
        reg [31:0] s, n;
        begin
            s = a / 2352; n = a % 2352;
            if (s == 0) begin
                disc = 0;
                if (LIST != 0 && n >= 'h400 && n < 'h420) disc = entry[(n - 'h400) / 8] >> (56 - 8 * (n % 8));
            end else disc = s + n;
        end
    endfunction
    integer lat = 0, freeze = 0, sectors = 0, pcm_bytes = 0;
    reg [31:0] pcm_next = 0;
    always @(posedge clk) begin
        file_ack <= 0;
        if (file_read_req && !file_ack) begin
            if (lat == LATENCY) begin file_ack <= 1; file_data <= disc(file_adrs); lat <= 0; end
            else lat <= lat + 1;
        end
        if (xa_sec) begin due <= sector_time; sectors <= sectors + 1; end
        else if (due != 0) due <= due - 1;
        freeze <= running ? freeze + 1 : 0;
        if (freeze > 40000) $fatal(1, "the CPU is held for ever");
        drain <= xa_flush ? 0 : xa_wr && cdda ? 9000 : drain != 0 ? drain - 1 : 0; // the sound that is still to be played
        if (xa_flush) begin pcm_bytes <= 0; end
        else if (xa_wr && cdda) begin
            if (xa_data !== disc(pcm_next)) $fatal(1, "audio byte %0d is %h, not %h", pcm_next, xa_data, disc(pcm_next));
            pcm_next <= pcm_next + 1; pcm_bytes <= pcm_bytes + 1;
        end
    end

    task write(input [1:0] a, input [7:0] d);
        begin
            @(negedge clk); while (running) @(negedge clk);
            adrs = a; din = d; wr = 1; @(negedge clk); wr = 0;
        end
    endtask
    reg [7:0] value;
    task read(input [1:0] a);
        begin
            @(negedge clk); while (running) @(negedge clk);
            adrs = a; rd = 1; #4 value = dout; @(negedge clk); rd = 0;
            if (a == 2) begin @(negedge clk); value = dout; end // the buffer answers a clock later
        end
    endtask
    task expect_irq(input [2:0] kind, input integer line);
        integer guard;
        begin
            write(0, 1); value = 0; guard = 0;
            while (value[2:0] == 0) begin
                read(3); repeat (20) @(negedge clk);
                guard = guard + 1;
                if (guard > 40000) $fatal(1, "step %0d: no INT%0d", line, kind);
            end
            if (value[2:0] != kind) $fatal(1, "step %0d: INT%0d instead of INT%0d", line, value[2:0], kind);
        end
    endtask
    task answer(input [63:0] want, input integer count, input integer line);
        integer i;
        begin
            for (i = 0; i < count; i = i + 1) begin
                read(1);
                if (value !== want[8 * (count - 1 - i) +: 8])
                    $fatal(1, "step %0d: byte %0d of the answer is %h, not %h", line, i, value, want[8 * (count - 1 - i) +: 8]);
            end
        end
    endtask
    task ack; begin write(0, 1); write(3, 8'h1F); end endtask
    task command(input [7:0] c, input integer params, input [23:0] p);
        integer i;
        begin
            write(0, 0);
            for (i = params - 1; i >= 0; i = i - 1) write(2, p[8 * i +: 8]);
            write(1, c);
        end
    endtask
    // takes the sector that INT1 announced, in the 2048-byte format; a whole one overlaps the loading of the next
    task sector_is(input [31:0] s, input integer count, input integer line);
        integer i;
        begin
            write(0, 0); write(3, 0); write(3, 8'h80);
            for (i = 0; i < count; i = i + 1) begin
                read(2); if (count > 4) repeat (8) @(negedge clk);
                if (value !== disc(s * 2352 + 24 + i))
                    $fatal(1, "step %0d: byte %0d of sector %0d is %h, not %h", line, i, s, value, disc(s * 2352 + 24 + i));
            end
        end
    endtask

    integer i;
    reg [63:0] none = 0;
    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        repeat (4000) @(negedge clk);
        command(17, 0, 0); expect_irq(3, 1); answer(none, 8, 1); ack;                 // nothing read yet
        command(19, 0, 0); expect_irq(3, 2); answer(LIST != 0 ? 24'h020103 : 24'h020101, 3, 2); ack;
        command(20, 1, 8'h01); expect_irq(3, 3); answer(24'h020002, 3, 3); ack;
        // data sectors at double speed; the program reads each after its interrupt
        command(14, 1, 8'h80); expect_irq(3, 4); ack;
        command(2, 3, 24'h000205); expect_irq(3, 5); ack;
        command(6, 0, 0); expect_irq(3, 6); ack;
        for (i = 0; i < 4; i = i + 1) begin expect_irq(1, 10 + i); ack; sector_is(5 + i, 2048, 10 + i); end
        // one command after the other while sectors are being loaded
        for (i = 0; i < 24; i = i + 1) begin
            repeat ((i * 1997) % 7000) @(negedge clk);
            read(3);
            if (value[2:0] == 1) ack;
            command(1, 0, 0);
            write(0, 1); value = 0;
            while (value[2:0] != 3) begin read(3); if (value[2:0] == 1) ack; repeat (10) @(negedge clk); end
            ack;
        end
        command(9, 0, 0);
        write(0, 1); value = 0;
        while (value[2:0] != 3) begin read(3); if (value[2:0] == 1) ack; repeat (10) @(negedge clk); end
        ack; expect_irq(2, 7); ack;
        command(2, 3, 24'h000212); expect_irq(3, 20); ack;
        command(6, 0, 0); expect_irq(3, 21); ack;
        expect_irq(1, 22); ack; sector_is(12, 4, 22);
        command(9, 0, 0); expect_irq(3, 23); ack; expect_irq(2, 24); ack;
        command(17, 0, 0); expect_irq(3, 25);
        read(1); if (value !== 1) $fatal(1, "GetlocP: track %h", value);
        read(1); if (value !== 1) $fatal(1, "GetlocP: index %h", value);
        read(1); read(1); if (value !== 0) $fatal(1, "GetlocP: second %h in the track", value);
        read(1); if (value !== 8'h12 && value !== 8'h13) $fatal(1, "GetlocP: frame %h", value);
        read(1); read(1); if (value !== 2) $fatal(1, "GetlocP: second %h", value);
        ack;
        if (LIST != 0) begin
            command(20, 1, 8'h00); expect_irq(3, 30); answer(24'h020002, 3, 30); ack;
            command(20, 1, 8'h04); expect_irq(5, 31); answer(16'h0310, 2, 31); ack;
            // track 2 with reports and autopause
            sector_time = 6000;
            command(14, 1, 8'h06); expect_irq(3, 32); ack;
            pcm_next = 20 * 2352;
            command(3, 1, 8'h02); expect_irq(3, 33); ack;
            expect_irq(1, 34); answer(64'h82_02_01_00_02_20_00_00, 8, 34); ack;
            expect_irq(1, 35); answer(64'h82_02_01_00_80_10_00_00, 8, 35); ack;
            expect_irq(4, 36); if (drain != 0) $fatal(1, "the end of the track came before the end of its sound"); answer(8'h02, 1, 36); ack;
            if (pcm_next != 35 * 2352) $fatal(1, "track 2 ended at byte %0d", pcm_next);
            // from track 2 through track 3 to the end of the disc
            command(14, 1, 8'h00); expect_irq(3, 40); ack;
            command(2, 3, 24'h000233); expect_irq(3, 41); ack;
            pcm_next = 33 * 2352;
            command(3, 0, 0); expect_irq(3, 42); ack;
            expect_irq(4, 43); ack;
            if (pcm_next != 50 * 2352) $fatal(1, "the disc ended at byte %0d", pcm_next);
            command(17, 0, 0); expect_irq(3, 44); answer(64'h03_01_00_00_14_00_02_49, 8, 44); ack;
            // stopped halfway, then data again
            command(2, 3, 24'h000222); expect_irq(3, 50); ack;
            pcm_next = 22 * 2352;
            command(3, 0, 0); expect_irq(3, 51); ack;
            while (pcm_bytes < 3000) @(negedge clk);
            command(9, 0, 0); expect_irq(3, 52); ack; expect_irq(2, 53); ack;
            command(2, 3, 24'h000207); expect_irq(3, 54); ack;
            command(6, 0, 0); expect_irq(3, 55); ack;
            for (i = 0; i < 3; i = i + 1) begin expect_irq(1, 56 + i); ack; sector_is(7 + i, 4, 56 + i); end
        end else begin
            // an image without a list: Play answers and stays silent
            sector_time = 6000;
            command(3, 1, 8'h02); expect_irq(3, 60); ack;
            repeat (30000) @(negedge clk);
            if (pcm_bytes != 0 || cdda) $fatal(1, "sound from a data track");
            command(9, 0, 0); expect_irq(3, 61); ack; expect_irq(2, 62); ack;
        end
        $display("PASS tb_cdrom_tracks LIST=%0d", LIST);
        $finish;
    end
endmodule
