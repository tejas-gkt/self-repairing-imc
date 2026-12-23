// Self-repairing in-memory-computing array: 128 rows x 16 signed 4-bit weights,
// protected by a code that survives column addition, with 4 spare columns and
// 4 spare rows.
//
//   MVM    y = W^T x with 8-bit two's-complement inputs. Every evaluation is
//          checked; a failed one is repeated, up to 3 times.
//   BIST   destructive test, repair, retest until clean or out of spares.
//   SCRUB  read, correct and write back every row. A cell that stays wrong is a
//          hard fault: its column is rebuilt in a spare from corrected data.
//   The controller starts a scrub on its own when one column keeps failing.
//
// The analog macro is outside, on the m_* ports.
`default_nettype none
module sr_imc_top (
    input  wire          clk, rst_n,
    input  wire          cfg_ecc, cfg_auto,
    input  wire  [2:0]   cfg_keep,              // spare columns that BIST must leave free
    input  wire  [7:0]   cfg_limit,             // corrections in one column before a scrub starts
    input  wire          w_we,
    input  wire  [6:0]   w_row,
    input  wire  [63:0]  w_data,
    input  wire          x_we,
    input  wire  [3:0]   x_addr,
    input  wire  [63:0]  x_data,
    input  wire          mvm, bist, scrub,      // start pulses, taken when busy = 0
    output wire          busy,
    output logic         done,                  // MVM result valid
    output logic [16*24-1:0] y,
    output logic         y_bad,                 // an evaluation could not be corrected
    // statistics since reset
    output logic [23:0]  n_fixed, n_retry, n_soft, n_scrubs,
    output logic [7:0]   n_hard, n_lost,        // remapped after a scrub; rows that could not be recovered
    output logic [6:0]   bist_left,             // faulty columns BIST could not replace
    output wire  [2:0]   col_used, row_used,
    // analog macro: 132 x 89 cells
    output logic         m_eval,
    output wire  [131:0] m_rwl, m_wwl,
    output wire  [88:0]  m_wdata,
    input  wire  [89*5-1:0] m_cnt               // one cycle after m_eval
);
    // ------------------------------------------------------------ evaluation path
    logic         iss_v;
    logic [127:0] iss_rwl, wwl;
    logic [84:0]  wdata;
    wire  [85*5-1:0] l_cnt;
    logic         col_alloc, col_now, col_go, row_alloc;
    logic [6:0]   col_idx, row_idx;
    repair_map u_map (.clk, .rst_n, .col_alloc, .col_live_now(col_now), .col_idx, .col_go_live(col_go),
                      .row_alloc, .row_idx, .col_used, .row_used, .l_rwl(iss_rwl), .l_wwl(wwl), .l_wdata(wdata),
                      .l_cnt, .p_rwl(m_rwl), .p_wwl(m_wwl), .p_wdata(m_wdata), .p_cnt(m_cnt));
    assign m_eval = iss_v;

    logic       c_v;
    logic [4:0] c_act;
    always_ff @(posedge clk) begin c_v <= rst_n && iss_v; c_act <= 5'($countones(iss_rwl)); end
    wire             d_v, d_fixed, d_fail;
    wire  [64*5-1:0] d_data;
    wire  [85*5-1:0] d_raw;
    wire  [6:0]      d_pos;
    ecc_decoder u_dec (.clk, .rst_n, .en(cfg_ecc), .in_v(c_v), .cnt(l_cnt), .active(c_act), .out_v(d_v),
                       .data(d_data), .raw(d_raw), .fixed(d_fixed), .fail(d_fail), .pos(d_pos));

    logic [63:0] enc_in, d_bits;
    wire  [84:0] enc_out;
    ecc_encoder u_enc (.d(enc_in), .cw(enc_out));
    always_comb for (int i = 0; i < 64; i++) d_bits[i] = d_data[5*i];

    // ------------------------------------------------------------ control
    typedef enum logic [4:0] {
        IDLE, RUN,
        B_START, B_ROW, B_WAIT, B_NEXT, B_MAX, B_PICK,
        S_ROW, S_WAIT, S_BACK, S_AGAIN, S_WAIT2, S_NEXT,
        R_ROW, R_WAIT, R_NEXT, S_END
    } state_t;
    state_t st;
    assign busy = st != IDLE;

    logic [63:0]  xbuf [0:15];
    logic [85*8-1:0] err;                       // per column (BIST) or per symbol (online)
    logic [3:0]   age;
    logic         suspect;
    wire  [7:0]   e_pos = err[8*d_pos +: 8], e_col = err[8*col +: 8];

    // MVM: {bit, group}, retries jump the queue
    logic [6:0]   sent, kept;
    logic [1:0]   retry_n, try1, try2, try3;
    logic [5:0]   step1, step2, step3, retry_s;
    logic         retry_v;
    logic         mvm_v;
    logic [5:0]   mvm_s;
    logic [1:0]   mvm_try;
    assign mvm_v   = st == RUN && (retry_v || !sent[6]);
    assign mvm_s   = retry_v ? retry_s : sent[5:0];
    assign mvm_try = retry_v ? retry_n : 2'd0;
    wire run_d     = st == RUN && d_v;
    wire again     = run_d && d_fail && try3 != 2'd3;
    wire accept    = run_d && !again;

    // maintenance
    logic [6:0]   row, col, best_c;
    logic [7:0]   best;
    logic [2:0]   el;
    logic [1:0]   tries, seen;
    logic [84:0]  good, stuck, diff;
    logic [6:0]   left, r_row;
    wire  [127:0] one_row = 128'd1 << row;
    // March C-: up w0, up r0 w1, up r1 w0, down r0 w1, down r1 w0, up r0; then two
    // compute-in-memory steps: up w1 (16 rows), and sums of 0 to 16 ones.
    wire          el_rd  = el != 3'd0 && el != 3'd6;
    wire          el_wr  = el != 3'd5 && el != 3'd7;
    wire          el_wv  = el == 3'd1 || el == 3'd3 || el == 3'd6;
    wire          el_rv  = el == 3'd2 || el == 3'd4;
    wire          el_dn  = el == 3'd3 || el == 3'd4;
    wire  [6:0]   el_end = el == 3'd6 ? 7'd15 : el == 3'd7 ? 7'd16 : el_dn ? 7'd0 : 7'd127;
    wire  [4:0]   expect_n = el == 3'd7 ? row[4:0] : {4'd0, el_rv};
    logic [84:0]  miss;
    always_comb for (int c = 0; c < 85; c++) miss[c] = d_raw[5*c +: 5] != expect_n;
    // A dead wordline fails in many columns at once. Once the spare columns are
    // gone, spare rows also take over rows with only a few bad cells.
    wire          row_dead = el != 3'd7 && $countones(miss) >= 8;
    wire          no_cols  = {1'b0, col_used} + {1'b0, cfg_keep} >= 4'd4;
    wire          row_swap = row_dead || (el != 3'd7 && no_cols && |miss);
    always_comb for (int c = 0; c < 85; c++) diff[c] = d_raw[5*c +: 5] != {4'd0, enc_out[c]};
    logic [84:0]  differs;                      // against the stored corrected row
    always_comb for (int c = 0; c < 85; c++) differs[c] = d_raw[5*c +: 5] != {4'd0, good[c]};

    logic [6:0] first;
    always_comb begin
        first = '0;
        for (int c = 84; c >= 0; c--) if (stuck[c]) first = 7'(c);
    end

    // issue and write multiplexers
    always_comb begin
        iss_v = 1'b0; iss_rwl = '0; wwl = '0; wdata = enc_out;
        enc_in = st == IDLE ? w_data : d_bits;
        case (st)
            IDLE: if (w_we) wwl = 128'd1 << w_row;
            RUN: begin
                iss_v = mvm_v;
                for (int r = 0; r < 16; r++)
                    iss_rwl[{mvm_s[2:0], 4'(r)}] = xbuf[{mvm_s[2:0], r >= 8}][8*(r % 8) + 32'(mvm_s[5:3])];
            end
            B_ROW: if (el_rd) begin
                iss_v = 1'b1;
                iss_rwl = el == 3'd7 ? (128'd1 << row) - 128'd1 : one_row;
            end
            B_NEXT: if (el_wr) begin wwl = one_row; wdata = {85{el_wv}}; end
            S_ROW, S_AGAIN, R_ROW: begin iss_v = 1'b1; iss_rwl = one_row; end
            S_BACK: begin wwl = one_row; wdata = good; end
            R_NEXT: if (!d_fail) begin wwl = one_row; wdata = good; end
            default: ;
        endcase
    end

    // shift and add
    logic signed [23:0] acc [0:15], term [0:15];
    logic signed [8:0]  ls [0:15];
    always_comb
        for (int l = 0; l < 16; l++) begin
            ls[l] = $signed({4'b0, d_data[20*l +: 5]}) + $signed({3'b0, d_data[20*l+5 +: 5], 1'b0})
                  + $signed({2'b0, d_data[20*l+10 +: 5], 2'b0}) - $signed({1'b0, d_data[20*l+15 +: 5], 3'b0});
            term[l] = 24'(ls[l]) <<< step3[5:3];
            if (step3[5:3] == 3'd7) term[l] = -term[l];
            y[24*l +: 24] = acc[l];
        end
    always_ff @(posedge clk) begin
        if (st == IDLE && mvm) for (int l = 0; l < 16; l++) acc[l] <= '0;
        else if (accept)       for (int l = 0; l < 16; l++) acc[l] <= acc[l] + term[l];
        {step1, try1} <= {mvm_s, mvm_try};
        {step2, try2} <= {step1, try1};
        {step3, try3} <= {step2, try2};
        if (x_we && !busy) xbuf[x_addr] <= x_data;
    end

    always_ff @(posedge clk) begin
        done <= 1'b0; {col_alloc, col_now, col_go, row_alloc} <= '0;
        if (!rst_n) begin
            st <= IDLE; {n_fixed, n_retry, n_soft, n_scrubs, n_hard, n_lost, bist_left} <= '0;
            {retry_v, suspect, age, y_bad} <= '0;
            err <= '0;
        end else case (st)
            IDLE: begin
                if (mvm) begin
                    st <= RUN; sent <= '0; kept <= '0; retry_v <= 1'b0; y_bad <= 1'b0;
                    age <= age + 4'd1;
                    if (age == 4'd15) for (int c = 0; c < 85; c++) err[8*c +: 8] <= err[8*c +: 8] >> 1;
                end else if (bist) st <= B_START;
                else if (scrub || (suspect && cfg_auto && col_used != 3'd4)) begin
                    st <= S_ROW; row <= '0; tries <= '0; n_scrubs <= n_scrubs + 24'd1;
                end
            end
            // -------------------------------------------------------- MVM
            RUN: begin
                if (mvm_v && !retry_v) sent <= sent + 7'd1;
                retry_v <= again;
                if (again) begin retry_s <= step3; retry_n <= try3 + 2'd1; n_retry <= n_retry + 24'd1; end
                if (accept) begin
                    kept <= kept + 7'd1;
                    if (d_fail) y_bad <= 1'b1;
                    if (kept == 7'd63) begin st <= IDLE; done <= 1'b1; end
                end
                if (run_d && d_fixed) begin
                    n_fixed <= n_fixed + 24'd1;
                    if (e_pos != 8'hff) err[8*d_pos +: 8] <= e_pos + 8'd1;
                    if (e_pos >= cfg_limit) suspect <= 1'b1;
                end
            end
            // -------------------------------------------------------- BIST
            B_START: begin
                err <= '0;
                el <= '0; row <= '0; st <= B_ROW;
            end
            B_ROW:  st <= el_rd ? B_WAIT : B_NEXT;
            B_WAIT: if (d_v) begin
                st <= B_NEXT;
                if (row_swap && row_used != 3'd4) begin
                    row_alloc <= 1'b1; row_idx <= row; st <= B_START;
                end else if (!row_dead)
                    for (int c = 0; c < 85; c++) if (miss[c] && err[8*c +: 8] != 8'hff) err[8*c +: 8] <= err[8*c +: 8] + 8'd1;
            end
            B_NEXT: begin
                st <= B_ROW;
                row <= el_dn ? row - 7'd1 : row + 7'd1;
                if (row == el_end) begin
                    el <= el + 3'd1;
                    row <= (el == 3'd2 || el == 3'd3) ? 7'd127 : 7'd0;
                    if (el == 3'd7) begin st <= B_MAX; col <= '0; best <= '0; best_c <= '0; left <= '0; end
                end
            end
            B_MAX: begin
                col <= col + 7'd1;
                if (e_col > best) begin best <= e_col; best_c <= col; end
                if (e_col != 0) left <= left + 7'd1;
                if (col == 7'd84) st <= B_PICK;
            end
            B_PICK:
                if (best != 0 && !no_cols) begin
                    col_alloc <= 1'b1; col_now <= 1'b1; col_idx <= best_c; st <= B_START;
                end else begin
                    bist_left <= left; st <= IDLE; suspect <= 1'b0;
                    err <= '0;
                end
            // -------------------------------------------------------- scrub
            S_ROW:  st <= S_WAIT;
            S_WAIT: if (d_v) begin
                good <= enc_out;
                if (d_fail) begin
                    tries <= tries + 2'd1;
                    st <= tries == 2'd3 ? S_NEXT : S_ROW;
                    if (tries == 2'd3) n_lost <= n_lost + 8'd1;
                end else st <= |diff ? S_BACK : S_NEXT;
            end
            S_BACK:  begin st <= S_AGAIN; stuck <= '1; seen <= '0; end
            S_AGAIN: st <= S_WAIT2;
            S_WAIT2: if (d_v) begin                 // three reads, so that noise is not taken for a fault
                stuck <= stuck & differs; seen <= seen + 2'd1;
                if ((stuck & differs) == '0) begin n_soft <= n_soft + 24'd1; st <= S_NEXT; end
                else if (seen != 2'd2) st <= S_AGAIN;
                else st <= S_END;
            end
            S_END:                                  // hard fault in column `first`
                if (col_used != 3'd4) begin
                    col_alloc <= 1'b1; col_idx <= first; n_hard <= n_hard + 8'd1;
                    r_row <= row; row <= '0; tries <= '0; st <= R_ROW;
                end else st <= S_NEXT;
            S_NEXT: begin
                tries <= '0; row <= row + 7'd1; st <= S_ROW;
                if (row == 7'd127) begin
                    st <= IDLE; suspect <= 1'b0;
                    err <= '0;
                end
            end
            // -------------------------------------------------------- rebuild into the spare
            R_ROW:  st <= R_WAIT;
            R_WAIT: if (d_v) begin
                good <= enc_out; st <= R_NEXT;
                if (d_fail && tries != 2'd3) begin tries <= tries + 2'd1; st <= R_ROW; end
                else if (d_fail) n_lost <= n_lost + 8'd1;
            end
            R_NEXT: begin
                tries <= '0; row <= row + 7'd1; st <= R_ROW;
                if (row == 7'd127) begin col_go <= 1'b1; row <= r_row; st <= S_ROW; end
            end
            default: st <= IDLE;
        endcase
    end
endmodule
`default_nettype wire
