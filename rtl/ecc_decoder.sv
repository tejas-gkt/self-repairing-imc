// Checks and corrects the 85 column counts of one evaluation. Two register
// stages: syndromes, then location and correction.
//
// A single wrong symbol is corrected whatever the size of the error. Two wrong
// symbols are reported as a failure. With en = 0 counts pass through unchecked.
`default_nettype none
module ecc_decoder (
    input  wire               clk, rst_n, en,
    input  wire               in_v,
    input  wire  [85*5-1:0]   cnt,
    input  wire  [4:0]        active,         // rows switched on
    output logic              out_v,
    output logic [64*5-1:0]   data,           // corrected
    output logic [85*5-1:0]   raw,            // as received
    output logic              fixed, fail,
    output logic [6:0]        pos             // symbol that was corrected, 0..66
);
    `include "ecc_tables.svh"
    `include "mod67.svh"
    wire unused = &{1'b0, SOLVE, LOG[6:0]};

    // stage 1: syndromes
    logic [19:0] t0, t1, t2;
    logic [6:0]  s0, s1, s2;
    logic        v1;
    logic [85*5-1:0] cnt1;
    logic [4:0]  act1;
    always_comb begin
        {t0, t1, t2} = '0;
        for (int i = 0; i < 64; i++) begin
            t0 = t0 + 20'(cnt[5*i +: 5]);
            t1 = t1 + 20'(cnt[5*i +: 5]) * 20'(G1[7*i +: 7]);
            t2 = t2 + 20'(cnt[5*i +: 5]) * 20'(G2[7*i +: 7]);
        end
        for (int k = 0; k < 3; k++)
            for (int b = 0; b < 7; b++) begin
                t0 = t0 + (20'(cnt[5*(64+7*k+b) +: 5]) << b);
                t1 = t1 + (20'(cnt[5*(64+7*k+b) +: 5]) << b) * 20'(G1[7*(64+k) +: 7]);
                t2 = t2 + (20'(cnt[5*(64+7*k+b) +: 5]) << b) * 20'(G2[7*(64+k) +: 7]);
            end
    end
    always_ff @(posedge clk) begin
        v1 <= rst_n && in_v;
        if (in_v) begin
            s0 <= mod67(t0); s1 <= mod67(t1); s2 <= mod67(t2); cnt1 <= cnt; act1 <= active;
        end
    end

    // stage 2: position = log(s1/s0), confirmed by log(s2/s1); size = s0
    function automatic [6:0] sub66(input [6:0] a, input [6:0] b);
        sub66 = a >= b ? a - b : a + 7'd66 - b;
    endfunction
    wire [6:0] l0 = LOG[7*s0 +: 7], l1 = LOG[7*s1 +: 7], l2 = LOG[7*s2 +: 7];
    wire [6:0] at = sub66(l1, l0);
    wire clean = s0 == 0 && s1 == 0 && s2 == 0;
    wire last  = s0 != 0 && s1 == 0 && s2 == 0;            // symbol 66
    wire hit   = s0 != 0 && s1 != 0 && s2 != 0 && sub66(l2, l1) == at;
    wire signed [7:0] e = s0 > 7'd33 ? $signed({1'b0, s0}) - 8'sd67 : $signed({1'b0, s0});
    wire [4:0] old = cnt1[5*at[5:0] +: 5];
    wire signed [7:0] v = $signed({3'b0, old}) - e;
    wire plausible = v >= 0 && v <= $signed({3'b0, act1});
    wire in_data = hit && !at[6];
    wire fix = last || (hit && at[6]) || (in_data && plausible);
    always_ff @(posedge clk) begin
        out_v <= rst_n && v1;
        if (v1) begin
            data <= cnt1[64*5-1:0]; raw <= cnt1;
            fixed <= en && fix; fail <= en && !clean && !fix;
            pos <= last ? 7'd66 : at;
            if (en && in_data && plausible) data[5*at[5:0] +: 5] <= v[4:0];
        end
    end
endmodule
`default_nettype wire
