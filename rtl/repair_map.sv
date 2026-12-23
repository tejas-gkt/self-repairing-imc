// Steers logical rows and columns to spares.
//
// A spare column has two steps: `held` (it is written along with the column it
// will replace, but not read) and `live`. That lets a column be rebuilt from
// error-corrected reads while the old one is still in use.
`default_nettype none
module repair_map (
    input  wire               clk, rst_n,
    // allocate the next spare
    input  wire               col_alloc, col_live_now,   // live_now: skip the rebuild (BIST)
    input  wire  [6:0]        col_idx,
    input  wire               col_go_live,               // rebuild has finished
    input  wire               row_alloc,
    input  wire  [6:0]        row_idx,
    output logic [2:0]        col_used, row_used,        // 0..4
    // logical side
    input  wire  [127:0]      l_rwl, l_wwl,
    input  wire  [84:0]       l_wdata,
    output logic [85*5-1:0]   l_cnt,
    // physical side: spares occupy the top rows and columns
    output logic [131:0]      p_rwl, p_wwl,
    output logic [88:0]       p_wdata,
    input  wire  [89*5-1:0]   p_cnt
);
    logic [3:0] held, live, rv;
    logic [6:0] cidx [0:3];
    logic [6:0] ridx [0:3];

    always_comb begin
        p_rwl = {4'b0, l_rwl}; p_wwl = {4'b0, l_wwl};
        for (int k = 0; k < 4; k++)
            if (rv[k]) begin
                p_rwl[128+k] = l_rwl[ridx[k]]; p_wwl[128+k] = l_wwl[ridx[k]];
                p_rwl[{1'b0, ridx[k]}] = 1'b0;
            end
        p_wdata = {4'b0, l_wdata};
        l_cnt = p_cnt[85*5-1:0];
        for (int k = 0; k < 4; k++) begin
            if (held[k]) p_wdata[85+k] = l_wdata[cidx[k]];
            if (live[k]) l_cnt[5*cidx[k] +: 5] = p_cnt[5*(85+k) +: 5];
        end
    end

    always_ff @(posedge clk)
        if (!rst_n) begin
            held <= '0; live <= '0; rv <= '0; col_used <= '0; row_used <= '0;
        end else begin
            // A second spare for the same column or row wins over the first.
            if (col_alloc && col_used != 3'd4) begin
                cidx[col_used[1:0]] <= col_idx; held[col_used[1:0]] <= 1'b1;
                live[col_used[1:0]] <= col_live_now; col_used <= col_used + 3'd1;
            end
            if (col_go_live) live <= live | held;
            if (row_alloc && row_used != 3'd4) begin
                for (int k = 0; k < 4; k++) if (rv[k] && ridx[k] == row_idx) rv[k] <= 1'b0;
                ridx[row_used[1:0]] <= row_idx; rv[row_used[1:0]] <= 1'b1; row_used <= row_used + 3'd1;
            end
        end
endmodule
`default_nettype wire
