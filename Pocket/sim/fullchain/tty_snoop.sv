// +tty: prints what a program writes with the BIOS function putchar (printf of OpenBIOS uses it), and ends
// the run at a line "Done.". For the open test programs run by Pocket/sim/bench/run_exe.py.
module tty_snoop;
    bit on;
    string line = "";
    initial on = $test$plusargs("tty") != 0;
    function automatic void put(input logic [7:0] c);
        if (c == 8'h0A) begin
            $display("TTY %s", line); $fflush;
            if (line == "Done.") $finish;
            line = "";
        end
        else if (c >= 8'h20 && c < 8'h7F) line = {line, string'(c)};
    endfunction
`define CPU tb_pocket_boot.dut.CU.psx.cpu
    logic [31:0] was = 0;
    always @(posedge tb_pocket_boot.dut.CU.m_clock)
        if (on && `CPU.stage_EX) begin
            was <= `CPU.ex_pc;
            if (`CPU.ex_pc != was) case ({`CPU.ex_pc[28:0], `CPU.gpr[9][7:0]})
                {29'h0A0, 8'h3C}, {29'h0B0, 8'h3D}: put(`CPU.gpr[4][7:0]);
                default: ;
            endcase
        end
endmodule
bind tb_pocket_boot tty_snoop tty ();
