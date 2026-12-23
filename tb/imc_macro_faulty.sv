// Behavioural model of the analog macro: 132 rows x 89 columns with a 5-bit ADC
// per column, plus everything that can be wrong with it. Simulation only.
`default_nettype none
module imc_macro_faulty (
    input  wire              clk,
    input  wire              eval,
    input  wire  [131:0]     rwl, wwl,
    input  wire  [88:0]      wdata,
    output logic [89*5-1:0]  cnt
);
    logic [88:0]  mem [0:131];
    logic [88:0]  sa0 [0:131], sa1 [0:131];     // cells stuck at 0 or 1
    logic [131:0] dead_row = '0;                // broken read wordline
    int           offset [0:88];                // ADC offset in counts
    int           gain_x16 [0:88];              // ADC gain, 16 = exact
    int           noise_ppm = 0;                // chance of a +-1 error per conversion
    int           pair_ppm = 0;                 // chance of an error in two neighbouring columns
    initial begin
        for (int r = 0; r < 132; r++) begin mem[r] = '0; sa0[r] = '0; sa1[r] = '0; end
        for (int c = 0; c < 89; c++) begin offset[c] = 0; gain_x16[c] = 16; end
    end
    // Blocking on purpose: the controller never writes and evaluates in one cycle.
    always @(posedge clk)
        for (int r = 0; r < 132; r++) if (wwl[r]) mem[r] = wdata;

    int n, q;
    logic [88:0] v;
    logic [88:0] hit;
    int s [0:88];
    always_ff @(posedge clk) if (eval) begin
        for (int c = 0; c < 89; c++) s[c] = 0;
        for (int r = 0; r < 132; r++) if (rwl[r] && !dead_row[r]) begin
            v = (mem[r] & ~sa0[r]) | sa1[r];
            for (int c = 0; c < 89; c++) s[c] = s[c] + 32'(v[c]);
        end
        hit = '0;
        if (noise_ppm != 0) for (int c = 0; c < 89; c++) hit[c] = $urandom_range(999999) < noise_ppm;
        if (pair_ppm != 0 && $urandom_range(999999) < pair_ppm) begin
            q = $urandom_range(87); hit[q] = 1'b1; hit[q+1] = 1'b1;
        end
        for (int c = 0; c < 89; c++) begin
            n = (s[c] * gain_x16[c] + 8) / 16 + offset[c];
            if (hit[c]) n = $urandom_range(1) == 1 ? n + 1 : n - 1;
            cnt[5*c +: 5] <= n < 0 ? 5'd0 : n > 31 ? 5'd31 : 5'(n);
        end
    end
endmodule
`default_nettype wire
