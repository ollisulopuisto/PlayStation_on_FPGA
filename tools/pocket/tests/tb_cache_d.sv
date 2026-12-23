`timescale 1ns/1ps
// Cache_D (option dcache): fills, store updates and invalidation. A DMA burst
// of 1 to 4 words from any word address must drop exactly the words it wrote,
// also when it runs over the end of a cache line.
module tb_cache_d;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;
    reg [20:0] adrs = 0;
    reg [127:0] din = 0;
    reg [31:0] wdata = 0;
    reg [4:0] wword = 0;
    reg read = 0, line = 0, clear = 0, burst = 0, wr = 0, all = 0;
    wire hit, doing;
    wire [31:0] dout;
    Cache_D dut(.p_reset(rst), .m_clock(clk), .adrs(adrs), .din(din), .wdata(wdata), .wword(wword), .read(read),
        .write_line(line), .clear(clear), .clear_burst(burst), .wr(wr), .hit(hit), .dout(dout), .clear_all(all), .doing(doing));

    function [31:0] value(input [20:0] a); value = {11'h2A5, a}; endfunction
    task fill(input [20:0] a);
        begin
            @(negedge clk); adrs = a; line = 1;
            din = {value(a + 12), value(a + 8), value(a + 4), value(a)};
            @(negedge clk); line = 0;
        end
    endtask
    task lookup(input [20:0] a);
        begin @(negedge clk); adrs = a; read = 1; @(negedge clk); read = 0; end
    endtask

    integer start, n, i;
    localparam [20:0] BASE = 21'h12340;
    initial begin
        repeat (3) @(negedge clk);
        rst = 0; all = 1; @(negedge clk); all = 0;
        @(negedge clk); while (doing) @(negedge clk);
        for (start = 0; start < 8; start = start + 1) for (n = 1; n <= 4; n = n + 1) begin
            for (i = 0; i < 4; i = i + 1) fill(BASE + 16 * i);
            @(negedge clk); adrs = BASE + 16 + 4 * start; wword = 4 * n; burst = 1;
            @(negedge clk); burst = 0;
            for (i = 0; i < 16; i = i + 1) begin
                lookup(BASE + 4 * i);
                if (hit !== !(i >= 4 + start && i < 4 + start + n))
                    $fatal(1, "burst of %0d from word %0d: word %0d hit=%b", n, 4 + start, i, hit);
                if (hit && dout !== value(BASE + 4 * i)) $fatal(1, "word %0d reads %h", i, dout);
            end
        end
        // a byte store merges into the cached word; the plain clear drops one word
        fill(BASE);
        @(negedge clk); adrs = BASE + 5; wdata = 32'h5A; wword = 1; wr = 1;
        @(negedge clk); wr = 0;
        repeat (2) @(negedge clk);
        lookup(BASE + 4);
        i = value(BASE + 4);
        if (!hit || dout !== {i[31:16], 8'h5A, i[7:0]}) $fatal(1, "byte store: %b %h", hit, dout);
        @(negedge clk); adrs = BASE + 8; clear = 1; @(negedge clk); clear = 0;
        lookup(BASE + 8); if (hit) $fatal(1, "clear left the word");
        lookup(BASE + 12); if (!hit) $fatal(1, "clear dropped a neighbour");
        $display("PASS tb_cache_d: 32 burst shapes, store merge, clear");
        $finish;
    end
endmodule
