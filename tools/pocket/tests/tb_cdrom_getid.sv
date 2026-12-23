`timescale 1ns/1ps
// CDROM_controller command 0x1A (GetID) as the BIOS uses it: a first response
// (INT3, status) and, after it is acknowledged, a second one (INT2) with the
// drive status and the region string. Without the second one no disc boots.
module tb_cdrom_getid;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg [1:0] adrs = 0;
    reg [7:0] din = 0;
    reg rd = 0, wr = 0;
    wire [7:0] dout, halt_code;
    wire running; // the CPU is held while the controller works
    CDROM_controller dut(.p_reset(rst), .m_clock(clk), .io_adrs(adrs), .Read(rd), .io_dout(dout), .io_din(din),
        .Write(wr), .running(running), .run33(1'b1), .interrupt_out(), .interrupt_out_stopcdda(), .file_adrs(),
        .file_read_req(), .file_preload(), .file_ack(1'b0), .file_data(8'd0), .file_error(1'b0),
        .dma_read_req(1'b0), .dma_read_Dout(), .sw_cdrom_ctrl(2'b00), .halt_code(halt_code), .dbg(), .dbg_in(16'd0),
        .dbg_irq(), .dbg32());

    task write(input [1:0] a, input [7:0] d);
        begin
            @(negedge clk);
            while (running) @(negedge clk);
            adrs = a; din = d; wr = 1;
            @(negedge clk); wr = 0;
        end
    endtask
    reg [7:0] value;
    task read(input [1:0] a);
        begin
            @(negedge clk);
            while (running) @(negedge clk);
            adrs = a; rd = 1;
            #4 value = dout;
            @(negedge clk); rd = 0;
        end
    endtask
    // Waits for an interrupt and checks its type.
    task expect_irq(input [2:0] kind);
        integer guard;
        begin
            write(0, 1);
            value = 0; guard = 0;
            while (value[2:0] == 0) begin
                read(3);
                repeat (20) @(negedge clk);
                guard = guard + 1;
                if (halt_code != 0) $fatal(1, "controller halted, code %h", halt_code);
                if (guard > 4000) $fatal(1, "no INT%0d", kind);
            end
            if (value[2:0] != kind) $fatal(1, "INT%0d instead of INT%0d", value[2:0], kind);
        end
    endtask

    reg [63:0] id;
    integer i;
    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        repeat (4000) @(negedge clk); // the reset clears the transfer buffer
        write(0, 0);
        write(1, 8'h1A);
        expect_irq(3);
        read(1);
        write(3, 8'h1F);
        expect_irq(2);
        for (i = 0; i < 8; i = i + 1) begin read(1); id = {id[55:0], value}; end
        if (id[63:56] & 8'h08) $fatal(1, "ID error flag set: %h", id);
        if (id[55:32] != 24'h0) $fatal(1, "licensed disc expected: %h", id);
        if (id[31:0] != "SCEI") $fatal(1, "region string: %h", id);
        $display("PASS tb_cdrom_getid: %h", id);
        $finish;
    end
endmodule
