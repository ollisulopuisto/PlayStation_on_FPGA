// GTE (coprocessor 2) on one shared datapath, bit-exact against results recorded on a console
// (Pocket/gte/run_gte_tests.sh). Replaces GeometryTransformationEngine.sflp with --option gte-shared:
// upstream has a copy of the arithmetic for every command (5,100 ALMs, 47 DSP blocks) and leaves out
// the 44-bit overflow, sf=0, lm and far-colour cases.
//
// Written from the public psx-spx description (Martin Korth). One step per clock:
//   issue    operands from LUT RAM or registers into the multiplier inputs
//   stage 1  three 18x19 products; the addend is read
//   stage 2  44-bit sum with an overflow check after every addition, shift, limit, write, flags
// so a result can be used three clocks after its issue. At 40 MHz each command is faster than on the
// console or less than one clock slower (OP, DPCT, AVSZ3, GPF, GPL).
//
// CPU side: MFC2/CFC2/MTC2/CTC2/CMD are one-clock strobes given while running=0; op holds the command
// word from the next clock on while running=1; dout is valid when running falls.
`default_nettype none
module gte_shared (
    input  wire        p_reset, m_clock,
    input  wire [31:0] rt_data,
    input  wire [4:0]  rd,
    input  wire [31:0] op,
    input  wire        MFC2, CFC2, MTC2, CTC2, CMD,
    output reg  [31:0] dout,
    output wire        running
);
    // ---- command decode -------------------------------------------------------------------------
    wire [5:0] fn = op[5:0];
    wire sf = op[19], lm = op[10];
    wire is_rtpt = fn == 6'h30;
    wire is_nct  = fn == 6'h20, is_ncs = fn == 6'h1E;
    wire is_ncd  = fn == 6'h13 || fn == 6'h16;             // NCDS, NCDT
    wire is_ncc  = fn == 6'h1B || fn == 6'h3F;             // NCCS, NCCT
    wire is_cdp  = fn == 6'h14, is_cc = fn == 6'h1C;
    wire is_dpct = fn == 6'h2A, is_dpc = fn == 6'h10 || is_dpct, is_intpl = fn == 6'h11;
    wire is_op   = fn == 6'h0C, is_sqr = fn == 6'h28, is_gpl = fn == 6'h3E;
    wire is_av4  = fn == 6'h2E, is_av = is_av4 || fn == 6'h2D;
    wire triple  = is_rtpt || is_nct || fn == 6'h16 || fn == 6'h3F || is_dpct;

    localparam [3:0] IDLE = 0, FIRST = 1, RD = 2, WR = 3, RTP = 4, L = 5, LW = 6, C = 7, K = 8, X = 9, Y = 10,
                     MV = 11, OPR = 12, SG = 13, NCL = 14, FIN = 15;
    reg [3:0] st;
    reg [2:0] n;        // step inside a phase (row 0-2, or RTP slot 0-4)
    reg [1:0] i;        // vertex or colour
    reg       pass;     // second product of OP, second pass of MVMVA with the far colour
    reg       av;       // NCL phase used for AVSZ
    reg [3:0] ph;       // the phase of this clock
    always @* begin
        ph = st;
        if (st == FIRST)
            case (fn)
                6'h01, 6'h30:                      ph = RTP;
                6'h13, 6'h16, 6'h1B, 6'h3F, 6'h1E, 6'h20: ph = L;
                6'h14, 6'h1C:                      ph = C;
                6'h29, 6'h10, 6'h2A, 6'h11:        ph = X;
                6'h12:                             ph = MV;
                6'h0C:                             ph = OPR;
                6'h28, 6'h3D, 6'h3E:               ph = SG;
                6'h06, 6'h2D, 6'h2E:               ph = NCL;
                default:                           ph = FIN;    // no operation
            endcase
    end
    assign running = st != IDLE;

    reg        ctl;                  // RD, WR: a control register
    reg [4:0]  r;
    reg [31:0] v;

    // ---- registers -------------------------------------------------------------------------------
    reg signed [15:0] ir0, ir1, ir2, ir3;
    reg signed [15:0] d1, d2, d3;    // copy of the last vector result: intermediate of the far colour, x/y of RTP
    reg [15:0] h, sz;
    reg [7:0]  code;
    reg [30:12] flag;
    reg [1:0]  psxy, psz, prgb, prgb0; // the FIFOs are rings of four words

    // data registers as the CPU reads them; IR0-3 are flip-flops, 23 lives at 28, 15/28/29/31 are derived
    (* ramstyle = "MLAB, no_rw_check" *) reg [31:0] dm [0:31];
    (* ramstyle = "MLAB, no_rw_check" *) reg [31:0] cm [0:31];
    // matrix columns {matrix, row}; row 3 of column 1 holds ZSF3 (01) and ZSF4 (10)
    (* ramstyle = "MLAB, no_rw_check" *) reg [15:0] m1 [0:15];
    (* ramstyle = "MLAB, no_rw_check" *) reg [15:0] m2 [0:15];
    (* ramstyle = "MLAB, no_rw_check" *) reg [15:0] m3 [0:15];
    // vectors; entry 3 of the first holds DQA
    (* ramstyle = "MLAB, no_rw_check" *) reg [15:0] vx [0:3];
    (* ramstyle = "MLAB, no_rw_check" *) reg [15:0] vy [0:3];
    (* ramstyle = "MLAB, no_rw_check" *) reg [15:0] vz [0:3];

    function [4:0] phys(input [4:0] a, input [1:0] xy, z, rgb);
        if (a == 15)               phys = {3'b011, xy + 2'd2};
        else if (a[4:2] == 3'b011) phys = {3'b011, xy + a[1:0]};
        else if (a[4:2] == 3'b100) phys = {3'b100, z + a[1:0]};
        else if (a == 23)          phys = 5'd28;
        else if (a[4:2] == 3'b101) phys = {3'b101, rgb + a[1:0]};
        else if (a == 31)          phys = 5'd30;
        else                       phys = a;
    endfunction

    // ---- issue -----------------------------------------------------------------------------------
    localparam [2:0] A_M1 = 0, A_M2 = 1, A_M3 = 2, A_COL = 3, A_ONE = 4, A_IR = 5, A_Q = 6, A_YC = 7;
    localparam [2:0] B_V = 0, B_IR = 1, B_ONE = 2, B_D1 = 3, B_D2 = 4, B_SZ = 5, B_0 = 7;
    localparam [2:0] T_0 = 0, T_C12 = 1, T_C = 2, T_MAC = 3, T_ACC = 4;
    reg        go;                   // a step is issued
    reg [2:0]  a1s, b1s, ts;
    reg [2:0]  a2s;                  // 0 m2, 1 m3, 2 IR0, 3 x of the current point, 4 colour
    reg [1:0]  a3s;                  // 0 m3, 1 m2, 2 IR0
    reg [2:0]  b2s;                  // 0 vector, 1 IR2, 2 d[row], 3 IR[row], 4 d2, 7 zero
    reg [1:0]  b3s;                  // 0 vector, 1 IR3, 3 zero
    reg        neg1, neg2;
    reg [3:0]  ma;                   // matrix, row
    reg [1:0]  va, k, row;           // vector, IR read into the first product, result row
    reg [4:0]  da, ta;               // data register read at issue, addend read one clock later
    reg        w_mac, w_ir, w_d, lim0, w_z, w_m0, w_sx, w_sy, w_dep, w_col, w_otz;
    wire [1:0] n1 = n[1:0];
    wire [1:0] np1 = n1 == 2 ? 2'd0 : n1 + 2'd1, np2 = n1 == 0 ? 2'd2 : n1 - 2'd1; // next, previous row
    wire [1:0] mx = op[18:17], tx = op[14:13], vs = op[16:15];
    wire       far = tx == 2'd2;                          // the console's far-colour fault: the first column is lost
    wire [1:0] iprev = i - 2'd1;
    wire [1:0] last = triple ? 2'd2 : 2'd0;
    wire [4:0] rgba = is_dpct ? {3'b101, prgb0 + i} : 5'd6;

    always @* begin
        go = 0; a1s = A_M1; b1s = B_0; ts = T_0; a2s = 0; a3s = 0; b2s = 7; b3s = 3; neg1 = 0; neg2 = 0;
        ma = {2'd0, n1}; va = i; k = 0; row = n1; da = rgba; ta = 5'd5 + {3'd0, n1};
        w_mac = 0; w_ir = 0; w_d = 0; lim0 = 0; w_z = 0; w_m0 = 0; w_sx = 0; w_sy = 0; w_dep = 0; w_col = 0; w_otz = 0;
        case (ph)
            RTP: begin
                // slots of 5 clocks: row 3, row 1, X of the vertex before, row 2, its Y. The quotient takes
                // four clocks after row 3; the depth cue of the last vertex uses the free row 2 slot.
                a1s = A_Q;
                case (n)
                    0, 1, 3: if (i <= last) begin
                        go = 1; row = n == 0 ? 2'd2 : n == 1 ? 2'd0 : 2'd1; ma = {2'd0, row};
                        a1s = A_M1; b1s = B_V; b2s = 0; b3s = 0; ts = T_C12; ta = 5'd5 + {3'd0, row};
                        w_mac = 1; w_ir = 1; w_d = 1; w_z = n == 0;
                    end else if (n == 3) begin
                        go = 1; va = 3; b1s = B_V; ts = T_C; ta = 5'd28; w_m0 = 1; w_dep = 1;
                    end
                    2: if (i != 0) begin go = 1; b1s = B_D1; ts = T_C; ta = 5'd24; w_sx = 1; end
                    default: if (i != 0) begin go = 1; b1s = B_D2; ts = T_C; ta = 5'd25; w_sy = 1; end
                endcase
            end
            L: begin                 // light matrix * normal
                go = 1; ma = {2'd1, n1}; b1s = B_V; b2s = 0; b3s = 0; w_ir = 1; w_d = 1;
            end
            C: begin                 // background + colour matrix * IR
                go = 1; ma = {2'd2, n1}; b1s = B_IR; b2s = 1; b3s = 1; ts = T_C12; ta = 5'd13 + {3'd0, n1};
                w_mac = 1; w_ir = 1; w_d = 1; w_col = is_ncs || is_nct;
            end
            K: begin                 // colour * IR
                go = 1; a1s = A_COL; b1s = B_IR; k = n1; w_mac = 1; w_ir = 1; w_d = 1; w_col = 1;
            end
            X, Y: begin              // in + (far - in) * IR0, in = colour * IR, colour or IR
                go = 1; a1s = is_intpl ? A_ONE : A_COL; b1s = is_dpc ? B_ONE : B_IR; k = n1; w_d = 1;
                if (ph == X) begin neg1 = 1; ts = T_C12; ta = 5'd21 + {3'd0, n1}; lim0 = 1; end
                else begin a2s = 2; b2s = 2; w_mac = 1; w_ir = 1; w_col = 1; end
            end
            MV: begin
                go = 1; ma = {mx, n1}; va = vs;
                b1s = vs == 3 ? B_IR : B_V; b2s = {2'd0, vs == 3}; b3s = {1'b0, vs == 3};
                if (mx == 3)         // no matrix: what the console's selectors give
                    case (n1)
                        0: begin a1s = A_COL; neg1 = 1; a2s = 4; a3s = 2; end
                        1: begin a1s = A_M3; a2s = 1; ma = 4'd0; end
                        default: begin a1s = A_M2; a3s = 1; ma = 4'd1; end
                    endcase
                ta = {tx, 3'd5} + {3'd0, n1};
                if (tx != 3) ts = T_C12;
                w_mac = 1; w_ir = 1; w_d = 1;
                if (far && !pass) begin b2s = 7; b3s = 3; w_mac = 0; w_ir = 0; w_d = 0; lim0 = 1; end
                if (far && pass) begin b1s = B_0; ts = T_0; end
            end
            OPR: begin               // IR x diagonal of the rotation matrix, two steps a row
                go = 1; b1s = B_IR;
                ma = {2'd0, pass ? np2 : np1}; a1s = {1'b0, pass ? np2 : np1}; k = pass ? np1 : np2;
                if (pass) begin neg1 = 1; ts = T_ACC; w_mac = 1; w_ir = n1 != 0; w_d = 1; end // IR1 is still needed
            end
            SG: begin                // SQR, GPF, GPL
                go = 1; k = n1; w_mac = 1; w_ir = 1; w_d = 1; w_col = !is_sqr;
                if (is_sqr) begin a1s = A_IR; b1s = B_IR; end
                else begin a2s = 2; b2s = 3; end
                if (is_gpl) begin ts = T_MAC; ta = 5'd25 + {3'd0, n1}; end
            end
            NCL: if (is_av) begin    // ZSF * SZ, one a clock
                da = {3'b100, psz + (is_av4 ? n1 : n1 + 2'd1)}; go = 1;
                a1s = A_M1; ma = {is_av4 ? 2'd2 : 2'd1, 2'd3}; b1s = B_SZ; ts = n == 0 ? T_0 : T_ACC;
                w_m0 = n == (is_av4 ? 3'd3 : 3'd2); w_otz = w_m0;
            end else begin           // cross products of neighbouring points
                da = {3'b011, psxy + (n == 3 ? 2'd0 : n1)}; go = n != 0;
                a1s = A_YC; b1s = B_D1; a2s = 3; b2s = 4; neg2 = 1; ts = n == 1 ? T_0 : T_ACC;
                w_m0 = n == 3;
            end
            default: ;
        endcase
    end

    // ---- memories: one write and one read port each ---------------------------------------------
    reg        s1_go;
    reg [4:0]  s1_ta;
    reg [2:0]  s1_ts;
    wire [31:0] dq = dm[st == RD ? phys(r, psxy, psz, prgb) : s1_go && s1_ts == T_MAC ? s1_ta : da];
    wire [31:0] cq = cm[st == RD ? r : s1_ta];
    wire signed [15:0] q1 = m1[ma], q2 = m2[ma], q3 = m3[ma];
    wire signed [15:0] ux = vx[va], uy = vy[va], uz = vz[va];

    wire signed [15:0] irk = k == 0 ? ir1 : k == 1 ? ir2 : ir3;
    wire signed [15:0] dk  = n1 == 0 ? d1 : n1 == 1 ? d2 : d3;
    wire [7:0] ck = n1 == 0 ? dq[7:0] : n1 == 1 ? dq[15:8] : dq[23:16];
    wire signed [17:0] col = {6'd0, ck, 4'd0};
    reg [17:0] quot;

    reg signed [17:0] a1, a2, a3;
    reg signed [18:0] b1, b2, b3;
    always @(posedge m_clock) begin
        case (a1s)
            A_M1: a1 <= q1;      A_M2: a1 <= q2;  A_M3: a1 <= q3;  A_COL: a1 <= col;
            A_ONE: a1 <= 18'sd4096; A_IR: a1 <= irk; A_Q: a1 <= quot; default: a1 <= $signed(dq[31:16]);
        endcase
        case (a2s) 0: a2 <= q2; 1: a2 <= q3; 2: a2 <= ir0; 3: a2 <= $signed(dq[15:0]); default: a2 <= col; endcase
        case (a3s) 0: a3 <= q3; 1: a3 <= q2; default: a3 <= ir0; endcase
        case (b1s)
            B_V: b1 <= ux;  B_IR: b1 <= irk;  B_ONE: b1 <= 19'sd4096;  B_D1: b1 <= d1;  B_D2: b1 <= d2;
            B_SZ: b1 <= {3'd0, dq[15:0]};  default: b1 <= 0;
        endcase
        case (b2s) 0: b2 <= uy; 1: b2 <= ir2; 2: b2 <= dk; 3: b2 <= irk; 4: b2 <= d2; default: b2 <= 0; endcase
        case (b3s) 0: b3 <= uz; 1: b3 <= ir3; default: b3 <= 0; endcase
    end

    // ---- stage 1 ----------------------------------------------------------------------------------
    reg signed [36:0] p1, p2, p3;
    reg signed [43:0] t;
    wire signed [43:0] sum;
    // control that travels with the step
    localparam CW = 19;
    wire [CW-1:0] ctl0 = {go, row, neg1, neg2, sf, lm && !lim0, w_d || lim0, w_mac, w_ir, w_d, w_z, w_m0, w_sx, w_sy, w_dep, w_col, w_otz,
                          w_col && row == 2};
    reg  [CW-1:0] ctl1, ctl2;
    wire       r_go, r_n1, r_n2, r_sf, r_lm, r_vec, r_mac, r_ir, r_d, r_z, r_m0, r_sx, r_sy, r_dep, r_col, r_otz, r_push;
    wire [1:0] r_row;
    assign {r_go, r_row, r_n1, r_n2, r_sf, r_lm, r_vec, r_mac, r_ir, r_d, r_z, r_m0, r_sx, r_sy, r_dep, r_col, r_otz, r_push} = ctl2;
    always @(posedge m_clock) begin
        p1 <= a1 * b1; p2 <= a2 * b2; p3 <= a3 * b3;
        case (s1_ts)
            T_C12:   t <= {cq, 12'd0};
            T_C:     t <= $signed(cq);
            T_MAC:   t <= ctl1[CW-6] ? {dq, 12'd0} : 44'($signed(dq));
            T_ACC:   t <= sum;
            default: t <= 0;
        endcase
        s1_ts <= ts; s1_ta <= ta;
        ctl1 <= ctl0; ctl2 <= ctl1;
    end
    always @(posedge m_clock or posedge p_reset) if (p_reset) s1_go <= 0; else s1_go <= go;

    // ---- stage 2 ----------------------------------------------------------------------------------
    wire signed [44:0] s1 = 45'(t) + (r_n1 ? -(45'(p1)) : 45'(p1));
    wire signed [44:0] s2 = 45'($signed(s1[43:0])) + (r_n2 ? -(45'(p2)) : 45'(p2));
    wire signed [44:0] s3 = 45'($signed(s2[43:0])) + 45'(p3);
    assign sum = s3[43:0];
    wire over  = (!s1[44] && s1[43]) || (!s2[44] && s2[43]) || (!s3[44] && s3[43]);
    wire under = (s1[44] && !s1[43]) || (s2[44] && !s2[43]) || (s3[44] && !s3[43]);
    wire plain = r_m0 || r_sx || r_sy;                    // MAC0 and its users: no shift, 32-bit check
    wire vec   = r_go && r_vec;                          // MAC1-3, not the running sum of NCLIP, AVSZ, OP
    wire [31:0] mac = r_sf && !plain ? sum[43:12] : sum[31:0];
    wire [31:0] z = sum[43:12];
    // IR1-3
    wire big  = !mac[31] && |mac[30:15], low = mac[31] && !(&mac[30:15]);
    wire [15:0] irv = mac[31] ? (r_lm ? 16'h0000 : low ? 16'h8000 : mac[15:0]) : big ? 16'h7FFF : mac[15:0];
    wire irf = r_z ? !(&z[31:15] || ~|z[31:15]) : big || (mac[31] && (r_lm || low)); // RTP tests IR3 before the shift
    // SZ3, OTZ; IR0; SX, SY; colour
    wire zf = z[31] || |z[30:16];
    wire [15:0] zv = z[31] ? 16'h0000 : zf ? 16'hFFFF : z[15:0];
    wire depf = z[31] || (|z[30:12] && z[30:0] != 31'h1000);
    wire [15:0] depv = z[31] ? 16'h0000 : depf ? 16'h1000 : z[15:0];
    wire xyf = !(&sum[43:26] || ~|sum[43:26]);
    wire [15:0] xyv = xyf ? (sum[43] ? 16'hFC00 : 16'h03FF) : sum[31:16];
    wire cf = mac[31] || |mac[30:12];
    wire [7:0] cv = mac[31] ? 8'h00 : cf ? 8'hFF : mac[11:4];
    wire m0f = plain && !(&sum[43:31] || ~|sum[43:31]);

    reg [15:0] sx;
    reg [23:0] rgb;
    reg        push;                                      // the colour goes into the FIFO
    reg [3:0]  dv;                                        // clocks after a new SZ3 or OTZ
    reg        q_over;

    // ---- division (Newton-Raphson, as on the console) ---------------------------------------------
    (* ramstyle = "M10K" *) reg [7:0] unr [0:511];
    integer j;
    initial for (j = 0; j < 512; j = j + 1)
        unr[j] = j >= 256 ? 8'd0 : ((32'h40000 / (j + 256) + 1) / 2 - 257);
    reg [3:0]  lz;
    always @* begin
        lz = 15;
        for (int e = 0; e < 16; e++) if (sz[e]) lz = 4'(15 - e);
    end
    wire [15:0] dn = sz << lz;
    wire [15:0] ua = dn - 16'h7FC0;
    reg [7:0]  uq;
    reg [16:0] nn;
    reg [17:0] dd;
    wire [17:0] mx_ = dv[3] ? {1'b0, nn} : dd;
    wire [17:0] my_ = dv[3] ? dd : {9'd0, 9'd257 + {1'b0, uq}};
    wire [35:0] mp = mx_ * my_;
    wire [35:0] mq = mp + 36'h8000;
    always @(posedge m_clock) begin
        uq <= unr[ua[15:7]];
        if (dv[0]) begin nn <= {1'b0, h} << lz; dd <= {2'b00, dn}; q_over <= {1'b0, h} >= {sz, 1'b0}; end
        if (dv[1]) dd <= 18'((26'h2000080 - mp[25:0]) >> 8);
        if (dv[2]) dd <= 18'((27'h80 + mp[26:0]) >> 8);
        if (dv[3]) quot <= q_over || |mq[35:33] ? 18'h1FFFF : {1'b0, mq[32:16]};
    end

    // ---- writes -------------------------------------------------------------------------------------
    wire cpu_d = st == WR && !ctl, cpu_c = st == WR && ctl;
    wire w_szp = dv[1], w_ot = dv[0] && av;
    reg         dwe;
    reg  [4:0]  dwa;
    reg  [31:0] dwd;
    always @* begin
        dwe = 1; dwa = {3'b110, r_row + 2'd1}; dwd = mac;  // MAC1-3
        if (cpu_d) begin
            dwa = phys(r, psxy + {1'b0, r == 15}, psz, prgb);
            dwd = r == 1 || r == 3 || r == 5 ? {{16{v[15]}}, v[15:0]} : r == 7 || r[4:2] == 3'b100 ? {16'd0, v[15:0]} : v;
            dwe = !(r[4:2] == 3'b010 || r == 28 || r == 29 || r == 31);
        end
        else if (w_szp)  begin dwa = {3'b100, psz}; dwd = {16'd0, sz}; end // the oldest place becomes SZ3
        else if (w_ot)   begin dwa = 5'd7; dwd = {16'd0, sz}; end
        else if (push)   begin dwa = {3'b101, prgb + 2'd3}; dwd = {code, rgb}; end
        else if (r_go && r_sy) begin dwa = {3'b011, psxy + 2'd3}; dwd = {xyv, sx}; end
        else if (r_go && r_m0) dwa = 5'd24;
        else dwe = r_go && r_mac;
    end
    always @(posedge m_clock) if (dwe) dm[dwa] <= dwd;

    wire [1:0] cg = r[4:3];
    wire [2:0] ck3 = r[2:0];
    wire sx16 = (ck3 == 4 && cg != 3) || r == 26 || r == 27 || r == 29 || r == 30;
    wire zsf = r == 29 || r == 30;
    always @(posedge m_clock) begin
        if (cpu_c) begin
            cm[r] <= sx16 ? {{16{v[15]}}, v[15:0]} : v;
            if (ck3 == 0 || ck3 == 1 || ck3 == 3 || zsf)
                m1[zsf ? {ck3[1:0], 2'd3} : {cg, ck3 == 0 ? 2'd0 : ck3 == 1 ? 2'd1 : 2'd2}] <= ck3 == 1 ? v[31:16] : v[15:0];
            if (ck3 == 0 || ck3 == 2 || ck3 == 3)
                m2[{cg, ck3 == 0 ? 2'd0 : ck3 == 2 ? 2'd1 : 2'd2}] <= ck3 == 2 ? v[15:0] : v[31:16];
            if (ck3 == 1 || ck3 == 2 || ck3 == 4)
                m3[{cg, ck3 == 1 ? 2'd0 : ck3 == 2 ? 2'd1 : 2'd2}] <= ck3 == 2 ? v[31:16] : v[15:0];
            if (r == 26) h <= v[15:0];
        end
        if ((cpu_d && r < 6 && !r[0]) || (cpu_c && r == 27)) vx[cpu_c ? 2'd3 : r[2:1]] <= v[15:0];
        if (cpu_d && r < 6 && !r[0]) vy[r[2:1]] <= v[31:16];
        if (cpu_d && r < 6 && r[0])  vz[r[2:1]] <= v[15:0];
        if (cpu_d && r == 6) code <= v[31:24];
    end

    always @(posedge m_clock) begin
        // IR0-3
        if (cpu_d && r == 8)              ir0 <= v[15:0];
        else if (r_go && r_dep)           ir0 <= depv;
        if (cpu_d && r == 9)              ir1 <= v[15:0];
        else if (cpu_d && r == 28)        ir1 <= {4'd0, v[4:0], 7'd0};
        else if (st == FIN && is_op)      ir1 <= d1;
        else if (r_go && r_ir && r_row == 0) ir1 <= irv;
        if (cpu_d && r == 10)             ir2 <= v[15:0];
        else if (cpu_d && r == 28)        ir2 <= {4'd0, v[9:5], 7'd0};
        else if (r_go && r_ir && r_row == 1) ir2 <= irv;
        if (cpu_d && r == 11)             ir3 <= v[15:0];
        else if (cpu_d && r == 28)        ir3 <= {4'd0, v[14:10], 7'd0};
        else if (r_go && r_ir && r_row == 2) ir3 <= irv;
        // d
        if (ph == NCL) begin d1 <= dq[15:0]; d2 <= dq[31:16]; end
        else if (r_go && r_d) begin
            if (r_row == 0) d1 <= irv;
            if (r_row == 1) d2 <= irv;
            if (r_row == 2) d3 <= irv;
        end
        if (r_go && (r_z || r_otz)) sz <= zv;
        if (r_go && r_sx) sx <= xyv;
        if (r_go && r_col) case (r_row) 0: rgb[7:0] <= cv; 1: rgb[15:8] <= cv; default: rgb[23:16] <= cv; endcase
    end

    // ---- flags --------------------------------------------------------------------------------------
    reg [30:12] fs;
    always @* begin
        fs = 0;
        if (vec) begin
            case (r_row)
                0: begin fs[30] = over; fs[27] = under; fs[24] = irf; fs[21] = r_col && cf; end
                1: begin fs[29] = over; fs[26] = under; fs[23] = irf; fs[20] = r_col && cf; end
                default: begin fs[28] = over; fs[25] = under; fs[22] = irf; fs[19] = r_col && cf; end
            endcase
            fs[18] = r_z && zf;
        end
        if (r_go && plain) begin
            fs[16] = m0f && !sum[43]; fs[15] = m0f && sum[43];
            fs[18] = r_otz && zf; fs[14] = r_sx && xyf; fs[13] = r_sy && xyf; fs[12] = r_dep && depf;
        end
        fs[17] = dv[3] && q_over;
    end

    // ---- sequence -------------------------------------------------------------------------------------
    wire row_end = n == 2;
    wire more = i != last;
    always @(posedge m_clock or posedge p_reset)
        if (p_reset) begin
            st <= IDLE; n <= 0; i <= 0; pass <= 0; av <= 0; flag <= 0; psxy <= 0; psz <= 0; prgb <= 0; prgb0 <= 0;
            push <= 0; dv <= 0; ctl <= 0; r <= 0; v <= 0; dout <= 0;
        end else begin
            push <= r_go && r_push;
            dv <= {dv[2:1], dv[0] && !av, r_go && (r_z || r_otz)}; // OTZ needs no division
            if (w_szp) psz <= psz + 2'd1;
            if (push) prgb <= prgb + 2'd1;
            if (r_go && r_sy) psxy <= psxy + 2'd1;
            flag <= (st == FIRST ? 19'd0 : flag) | fs;
            if (st == FIRST) av <= is_av;
            case (ph)
                IDLE: begin
                    n <= 0; i <= 0; pass <= 0; prgb0 <= prgb + {1'b0, push};
                    if (MFC2 || CFC2) begin st <= RD; r <= rd; ctl <= CFC2; end
                    if (MTC2 || CTC2) begin st <= WR; r <= rd; ctl <= CTC2; v <= rt_data; end
                    if (CMD) st <= FIRST;
                end
                RD: begin
                    st <= IDLE;
                    if (ctl) dout <= r == 31 ? {|flag[30:23] || |flag[18:13], flag, 12'd0} : cq;
                    else case (r)
                        8:       dout <= 32'(ir0);
                        9:       dout <= 32'(ir1);
                        10:      dout <= 32'(ir2);
                        11:      dout <= 32'(ir3);
                        28, 29:  dout <= {17'd0, five(ir3), five(ir2), five(ir1)};
                        31:      dout <= {26'd0, zeros(dq)};
                        default: dout <= dq;
                    endcase
                end
                WR: begin
                    st <= IDLE;
                    if (cpu_d && r == 15) psxy <= psxy + 2'd1;
                    if (cpu_c && r == 31) flag <= v[30:12];
                end
                RTP: begin
                    st <= RTP; n <= n == 4 ? 3'd0 : n + 3'd1;
                    if (n == 4) begin
                        i <= i + 2'd1;
                        if (i > last) st <= FIN;
                    end
                end
                L, C, K, X, Y: begin
                    st <= ph; n <= row_end ? 3'd0 : n + 3'd1;
                    if (row_end) begin
                        if (ph == L) st <= LW;
                        else if (ph == C && (is_ncd || is_cdp)) st <= X;
                        else if (ph == C && (is_ncc || is_cc)) st <= K;
                        else if (ph == X) st <= Y;
                        else begin
                            i <= i + 2'd1;
                            st <= !more ? FIN : is_dpct ? X : L;
                        end
                    end
                end
                LW: begin            // IR3 is ready two clocks later
                    n <= n[0] ? 3'd0 : 3'd1;
                    if (n[0]) st <= C;
                end
                MV: begin
                    st <= MV; n <= row_end ? 3'd0 : n + 3'd1;
                    if (row_end) begin pass <= 1; if (!far || pass) st <= FIN; end
                end
                OPR: begin
                    st <= OPR; pass <= !pass;
                    if (pass) begin n <= n + 3'd1; if (row_end) st <= FIN; end
                end
                SG: begin st <= row_end ? FIN : SG; n <= n + 3'd1; end
                NCL: begin
                    st <= NCL; n <= n + 3'd1;
                    if (n == (is_av && !is_av4 ? 3'd2 : 3'd3)) st <= FIN;
                end
                default:             // FIN: everything but the write of the next clock must be done
                    if (!(ctl1[CW-1] && (ctl1[1] || ctl1[0]))) st <= IDLE;
            endcase
        end

    function [4:0] five(input [15:0] x);
        five = x[15] ? 5'd0 : |x[14:12] ? 5'd31 : x[11:7];
    endfunction
    function [5:0] zeros(input [31:0] x);                 // LZCR: leading bits equal to the sign
        zeros = 6'd32;
        for (int e = 0; e < 32; e++) if (x[e] != x[31]) zeros = 6'(31 - e);
    endfunction
endmodule
`default_nettype wire
