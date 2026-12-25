// SPDX-License-Identifier: MIT
// Readback copy of the I/O registers 0x1F801000-0x1F8010FF that only the CPU writes (the DMA
// channels' address, block and control registers, the interrupt mask and so on), in one block RAM
// instead of a 32-bit register each and a wide read multiplexer. Read on the falling edge: A comes
// straight from the CPU's address register, so the data is there before the next rising edge, as
// with an asynchronous read. All words are cleared after a reset (64 clocks; the CPU starts much
// later), with the zeros that the CPU's data register holds then.
`default_nettype none
module io_shadow (
    input  wire         p_reset, m_clock,
    input  wire  [5:0]  A,
    input  wire  [31:0] Din,
    input  wire         wr,
    output logic [31:0] Dout
);
    logic [6:0] init;                   // bit 6: cleared
    (* ramstyle = "M10K, no_rw_check" *) logic [31:0] mem [0:63];
    always @(posedge m_clock or posedge p_reset)
        if (p_reset) init <= '0;
        else if (!init[6]) init <= init + 7'd1;
    always @(posedge m_clock) if (wr || !init[6]) mem[init[6] ? A : init[5:0]] <= Din;
    always @(negedge m_clock) Dout <= mem[A];
`ifndef SYNTHESIS
    always @(posedge m_clock) if (!p_reset && !init[6] && (wr || Din != 0)) $fatal(1, "io_shadow: write during the clear");
`endif
endmodule
`default_nettype wire
