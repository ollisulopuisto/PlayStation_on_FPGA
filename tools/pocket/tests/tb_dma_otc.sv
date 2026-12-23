`timescale 1ns/1ps
// DMA_OTC (ordering-table clear) against a word memory: every length from 1 to
// 40 must leave the same linked list, whatever burst size the source selects.
module tb_dma_otc;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg [31:0] madr = 0, bcr = 0;
    reg execute = 0, ack = 1;
    wire [20:0] a;
    wire [127:0] dout;
    wire [4:0] word;
    wire wr, running;
    DMA_OTC dut(.p_reset(rst), .m_clock(clk), .DmaMADR_6(madr), .DmaBCR_6(bcr), .A(a), .Dout(dout), .Word(word),
                .wram_write(wr), .Execute(execute), .wram_ack(ack), .running(running), .run33(1'b1),
                .interrupt_out(), .int_waiting(), .halt_code(), .dbg());

    reg [31:0] mem [0:255];
    integer writes = 0, busy = 0;
    // A write is taken at once; ack then stays low for a few clocks.
    always @(posedge clk) begin
        if (wr) begin : take
            integer k;
            if (!ack) $fatal(1, "write strobe while busy");
            for (k = 0; k < word / 4; k = k + 1) mem[(a >> 2) + k] <= dout[32 * k +: 32];
            writes = writes + 1;
            ack <= 0;
            busy <= 3;
        end else if (busy > 0) begin
            busy <= busy - 1;
            if (busy == 1) ack <= 1;
        end
    end

    integer n, i, top, guard, total;
    initial begin
        repeat (4) @(posedge clk);
        rst <= 0;
        total = 0;
        for (n = 1; n <= 40; n = n + 1) begin
            for (i = 0; i < 256; i = i + 1) mem[i] = 32'hDEADBEEF;
            top = 200;
            writes = 0;
            @(posedge clk);
            madr <= top * 4; bcr <= n; execute <= 1;
            @(posedge clk);
            execute <= 0;
            guard = 0;
            @(posedge clk);
            while ((running || !ack) && guard < 5000) begin @(posedge clk); guard = guard + 1; end
            if (guard >= 5000) $fatal(1, "length %0d never finished", n);
            repeat (4) @(posedge clk);
            for (i = 0; i < 256; i = i + 1) begin
                if (i > top || i <= top - n) begin
                    if (mem[i] !== 32'hDEADBEEF) $fatal(1, "length %0d wrote outside at %0d: %h", n, i, mem[i]);
                end else if (i == top - n + 1) begin
                    if (mem[i] !== 32'h00FFFFFF) $fatal(1, "length %0d terminator: %h", n, mem[i]);
                end else if (mem[i] !== (i - 1) * 4) $fatal(1, "length %0d entry %0d: %h", n, i, mem[i]);
            end
            total = total + writes;
        end
        $display("PASS tb_dma_otc: lengths 1-40, %0d memory commands", total);
        $finish;
    end
endmodule
