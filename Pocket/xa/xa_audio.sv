// SPDX-License-Identifier: MIT
// XA-ADPCM and CD audio playback for the Pocket build: ring buffer, decoder, resampler, volumes.
//
// The disc controller writes the 2,304 audio bytes of a sector (18 groups of 128) as they
// arrive. Groups are kept undecoded; every 44.1 kHz tick decodes at most one frame, in the
// order it is played, so 8 KB hold 3.5 sectors. One serial multiply-accumulate unit does
// all arithmetic (no DSP block): 16 products of 18 clocks, of about 900 clocks per tick.
// Byte 0 of a group (a copy of byte 4) is replaced by the sector's coding byte.
// With pcm the ring holds plain 16-bit stereo frames, 32 to a group, and no start is needed.
// Not done: emphasis, the console's 29-tap resampling filter (linear interpolation here). Reference model: xa_ref.py.
module xa_audio (
    input  wire        p_reset, m_clock,
    input  wire        run33,                    // 33.8688 MHz enable
    input  wire        start, wr, flush,         // sector start, audio byte, drop everything
    input  wire        pcm,                      // CD audio; change it only with a flush
    input  wire [7:0]  coding, wdata,
    output wire        full,                     // no room for another sector
    output wire        empty,                    // everything has been played
    input  wire        sec_start, sec_double,    // pacing of the drive: a sector is taken; double speed
    output wire        sec_due,                  // the next one is due
    input  wire        muted, cd_on,
    input  wire [7:0]  att_ll, att_lr, att_rl, att_rr,   // CD volume matrix, 0x80 = 1
    input  wire [15:0] vol_l, vol_r,             // sound chip's CD volume, signed
    output logic signed [15:0] out_l, out_r,
    output logic       tick44,
    output wire        cap_req, cap_ch,          // both channels before vol_l/r, each tick, for the
    output wire [15:0] cap_data,                 // sound chip's capture buffers; waits for cap_ack
    input  wire        cap_ack
);
    // ---------------- ring of 64 groups ----------------
    (* ramstyle = "M10K, no_rw_check" *) logic [7:0] ring [0:8191];
    logic [5:0]  wg, rg;
    logic [6:0]  wofs, rofs;
    logic        wen;
    logic [7:0]  q;
    wire  [5:0]  used = wg - rg;
    assign full = used >= 6'd45;
    assign empty = used == 6'd0;
    always @(posedge m_clock) begin
        if (wr && (wen || pcm)) ring[{wg, wofs}] <= wofs == 7'd0 && !pcm ? coding : wdata;
        q <= ring[{rg, rofs}];
    end
    always @(posedge m_clock) begin
        if (p_reset) begin wg <= '0; wofs <= '0; wen <= 1'b0; end
        else if (flush) begin wen <= 1'b0; wofs <= '0; end
        else if (start) begin wen <= 1'b1; wofs <= '0; end
        else if (wr && (wen || pcm)) begin
            wofs <= wofs + 7'd1;
            if (&wofs) wg <= wg + 6'd1;
        end
    end

    // ---------------- 44.1 kHz tick, sector pacing ----------------
    logic [9:0]  div;
    logic [19:0] sec;                            // time since the last sector was due
    wire  [19:0] period = sec_double ? 20'd225792 : 20'd451584;
    assign sec_due = sec >= period;
    always @(posedge m_clock) begin
        tick44 <= 1'b0;
        if (p_reset) begin div <= '0; sec <= '0; end
        else begin
            if (run33) begin
                if (div == 10'd767) begin div <= '0; tick44 <= 1'b1; end
                else div <= div + 10'd1;
            end
            if (sec_start) sec <= sec_due ? sec - period : 20'd0;
            else if (run33 && sec[19:18] != 2'b11) sec <= sec + 20'd1;
        end
    end

    // ---------------- control ----------------
    typedef enum logic [2:0] {IDLE, STEP, FETCH, LOAD, MUL, COMMIT} state_t;
    state_t      st;
    logic        playing, played, stereo, half, eight, tog;
    logic [8:0]  lead;                           // ticks from the first group to the first frame
    logic [2:0]  phase, unit, f;
    logic [4:0]  smp;
    logic [7:0]  par, par_r, data;
    logic [3:0]  pc, cnt;
    wire  [3:0]  next_phase = {1'b0, phase} + (half ? 4'd3 : 4'd6);
    wire  [3:0]  wrapped    = next_phase - 4'd7;
    // 8-bit groups have 4 units of whole bytes: unit counts in steps of 2 (mono) or 4 (stereo).
    wire  [3:0]  unit_next  = {1'b0, unit} + (4'd1 << (2'(stereo) + 2'(eight)));
    always @* if (pcm) rofs = {smp, f[1:0]}; else case (f)
        3'd0:    rofs = 7'd0;
        3'd1:    rofs = {smp + 5'd4, unit[2:1]};             // before the coding byte is known
        3'd2:    rofs = 7'd4 + (eight ? {5'd0, unit[2:1]} : {4'd0, unit});
        3'd3:    rofs = 7'd4 + (eight ? {5'd0, unit[2], 1'b1} : {4'd0, unit[2:1], 1'b1});
        default: rofs = {smp + 5'd4, unit[2], eight | unit[1]};   // right channel's byte: stays in q
    endcase

    // ---------------- multiply-accumulate ----------------
    // Registers: 0/1 left, 2/3 right (old and older, swapped by tog), 4/5 interpolated, 6/7 mixed.
    (* ramstyle = "MLAB, no_rw_check" *) logic signed [15:0] rf [0:7];
    integer i;
    initial for (i = 0; i < 8; i = i + 1) rf[i] = 16'sd0;
    logic signed [32:0] acc, m;
    logic signed [15:0] k;
    logic [2:0]  ra;
    logic signed [15:0] kc;
    wire  signed [15:0] rd = rf[ra];
    wire         ch    = pc[3:0] >= 4'd3;        // decoding: right channel
    wire  [7:0]  p     = ch ? par_r : par;
    wire  [7:0]  b     = ch ? q : data;
    wire  [7:0]  top   = pcm ? q : eight ? b : {(ch || (!stereo && unit[0])) ? b[7:4] : b[3:0], 4'd0};
    wire  [3:0]  shift = p[3:0] > 4'd12 ? 4'd9 : p[3:0];
    function automatic logic signed [15:0] weight(input logic [2:0] n);
        case (n)
            3'd0: weight = 16'sd0;    3'd1: weight = 16'sd2341;  3'd2: weight = 16'sd4681;  3'd3: weight = 16'sd7022;
            3'd4: weight = 16'sd9362; 3'd5: weight = 16'sd11703; 3'd6: weight = 16'sd14043; default: weight = 16'sd16384;
        endcase
    endfunction
    wire signed [15:0] c0 = p[5:4] == 2'd1 ? 16'sd15360 : p[5:4] == 2'd2 ? 16'sd29440 : p[5:4] == 2'd3 ? 16'sd25088 : 16'sd0;
    wire signed [15:0] c1 = p[5:4] == 2'd2 ? -16'sd13312 : p[5:4] == 2'd3 ? -16'sd14080 : 16'sd0;
    wire         quiet = muted || !playing;
    assign cap_req  = st == LOAD && pc[3:1] == 3'd7;
    assign cap_ch   = pc[0];
    assign cap_data = quiet ? 16'd0 : rd;
    logic        last;                           // last product of a sum
    logic [2:0]  wa;
    always @* begin
        ra = 3'd0; kc = '0; last = 1'b1; wa = 3'd0;
        case (pc)
            4'd0, 4'd3: begin kc = 16'sd16384 >>> shift; last = 1'b0; end
            4'd1, 4'd4: begin ra = {1'b0, ch, tog}; kc = c0; last = 1'b0; end
            4'd2, 4'd5: begin ra = {1'b0, ch, ~tog}; kc = c1; wa = {1'b0, ch, ~tog}; end
            4'd6:  begin ra = {2'b00, ~tog}; kc = pcm ? 16'sd16384 : weight(3'd7 - phase); last = pcm; wa = 3'd4; end
            4'd7:  begin ra = {2'b00, tog}; kc = weight(phase); wa = 3'd4; end
            4'd8:  begin ra = {1'b0, stereo, ~tog}; kc = pcm ? 16'sd16384 : weight(3'd7 - phase); last = pcm; wa = 3'd5; end
            4'd9:  begin ra = {1'b0, stereo, tog}; kc = weight(phase); wa = 3'd5; end
            4'd10: begin ra = 3'd4; kc = {1'b0, att_ll, 7'd0}; last = 1'b0; end
            4'd11: begin ra = 3'd5; kc = {1'b0, att_rl, 7'd0}; wa = 3'd6; end
            4'd12: begin ra = 3'd4; kc = {1'b0, att_lr, 7'd0}; last = 1'b0; end
            4'd13: begin ra = 3'd5; kc = {1'b0, att_rr, 7'd0}; wa = 3'd7; end
            4'd14: begin ra = 3'd6; kc = quiet || !cd_on ? 16'sd0 : {vol_l[15], vol_l[15:1]}; end
            default: begin ra = 3'd7; kc = quiet || !cd_on ? 16'sd0 : {vol_r[15], vol_r[15:1]}; end
        endcase
    end
    wire         nibble_term = pcm ? pc == 4'd6 || pc == 4'd8 : pc == 4'd0 || pc == 4'd3;
    logic        first;                          // first product of a sum
    wire  signed [15:0] res = acc[32:29] == {4{acc[29]}} ? acc[29:14] : {acc[32], {15{~acc[32]}}};

    always @(posedge m_clock) begin
        if (st == COMMIT && last && pc < 4'd14) rf[wa] <= res;
    end

    always @(posedge m_clock) begin
        if (p_reset) begin
            st <= IDLE; playing <= 1'b0; played <= 1'b0; lead <= '0; phase <= '0; unit <= '0; smp <= '0; rg <= '0;
            stereo <= 1'b0; half <= 1'b0; eight <= 1'b0; tog <= 1'b0; f <= '0; out_l <= '0; out_r <= '0; first <= 1'b1;
        end else begin
            case (st)
            IDLE: if (tick44) begin
                played <= playing;
                f <= '0; first <= 1'b1;
                if (playing) st <= STEP;
                else begin
                    pc <= 4'd14; st <= LOAD;     // silence
                    unit <= '0; smp <= '0; phase <= '0; half <= 1'b0;
                    if (used != 6'd0) begin lead <= lead + 9'd1; if (&lead) playing <= 1'b1; end
                    else lead <= '0;
                end
            end
            STEP: if (pcm || !wrapped[3]) begin
                phase <= wrapped[2:0];
                if (used == 6'd0) begin playing <= 1'b0; pc <= 4'd14; st <= LOAD; end
                else st <= FETCH;
            end else begin phase <= next_phase[2:0]; pc <= 4'd6; st <= LOAD; end
            FETCH: begin
                if (!pcm || !f[0]) f <= f + 3'd1;
                if (pcm) begin
                    if (f[0]) begin data <= q; pc <= f[1] ? 4'd8 : 4'd6; st <= LOAD; end
                end else case (f)
                    3'd1: begin stereo <= q[0]; half <= q[2]; eight <= q[4]; end
                    3'd2: data <= q;
                    3'd3: par <= q;
                    3'd4: begin par_r <= q; pc <= 4'd0; st <= LOAD; end
                    default: ;
                endcase
            end
            LOAD: if (!cap_req || cap_ack) begin
                m <= nibble_term ? {{17{top[7]}}, top, pcm ? data : 8'd0} : {{17{rd[15]}}, rd};
                k <= kc; cnt <= 4'd0; st <= MUL;
                if (first) acc <= 33'sh2000;
            end
            MUL: begin
                if (k[0]) acc <= &cnt ? acc - m : acc + m;
                m <= m <<< 1; k <= k >>> 1; cnt <= cnt + 4'd1;
                if (&cnt) st <= COMMIT;
            end
            default: begin // COMMIT
                first <= last;
                pc <= pc + 4'd1; st <= LOAD;
                if ((pc == 4'd2 && !stereo) || pc == 4'd5) begin   // the frame is decoded: next position
                    pc <= 4'd6; tog <= ~tog;
                    if (smp == 5'd27) begin
                        smp <= '0; unit <= unit_next[2:0];
                        if (unit_next[3] && used != 6'd0) rg <= rg + 6'd1;
                    end else smp <= smp + 5'd1;
                end
                if (pcm && pc == 4'd6) begin f <= 3'd2; st <= FETCH; end
                if (pcm && pc == 4'd8) begin
                    pc <= 4'd10; smp <= smp + 5'd1;
                    if (&smp && used != 6'd0) rg <= rg + 6'd1;
                end
                if (pc == 4'd14) out_l <= res;
                if (pc == 4'd15) begin out_r <= res; st <= IDLE; end
            end
            endcase
            if (flush) begin rg <= wg; playing <= 1'b0; lead <= '0; end
        end
    end
endmodule
