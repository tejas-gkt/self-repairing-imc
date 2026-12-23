// Appends three 7-bit check symbols to 64 data bits. See docs/architecture.md.
`default_nettype none
module ecc_encoder (
    input  wire  [63:0] d,
    output wire  [84:0] cw
);
    `include "ecc_tables.svh"
    `include "mod67.svh"
    wire unused = &{1'b0, LOG, G1[468:448], G2[468:448]};
    logic [19:0] a0, a1, a2;
    logic [6:0]  r0, r1, r2, s64, s65, s66;
    always_comb begin
        {a0, a1, a2} = '0;
        for (int i = 0; i < 64; i++)
            if (d[i]) begin
                a0 = a0 + 20'd1; a1 = a1 + 20'(G1[7*i +: 7]); a2 = a2 + 20'(G2[7*i +: 7]);
            end
        r0 = mod67(a0); r1 = mod67(a1); r2 = mod67(a2);
        s64 = mod67(20'(SOLVE[6:0])   * 20'(r1) + 20'(SOLVE[13:7])  * 20'(r2));
        s65 = mod67(20'(SOLVE[20:14]) * 20'(r1) + 20'(SOLVE[27:21]) * 20'(r2));
        s66 = mod67(20'd201 - 20'(r0) - 20'(s64) - 20'(s65));
    end
    assign cw = {s66, s65, s64, d};
endmodule
`default_nettype wire
