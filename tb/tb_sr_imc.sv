// Script-driven testbench. Reads +dir/script.txt, writes +dir/log.txt.
//   W row hex16    write weights            X addr hex16   write 8 inputs
//   M              multiply, logs y         B / S          BIST / scrub, logs status
//   C ecc auto keep limit   configure       T              log status
//   F kind a b v   fault: 0 stuck-at-0, 1 stuck-at-1 (row a, column b), 2 flip cell, 3 dead row a (v = 1),
//                  4 ADC offset v in column b, 5 ADC gain v/16, 6 noise ppm v, 7 double-error ppm v
module tb_sr_imc;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic cfg_ecc = 1, cfg_auto = 1, w_we = 0, x_we = 0, mvm = 0, bist = 0, scrub = 0;
    logic [2:0] cfg_keep = 0;
    logic [7:0] cfg_limit = 24;
    logic [6:0] w_row = 0;
    logic [63:0] w_data = 0, x_data = 0;
    logic [3:0] x_addr = 0;
    wire busy, done, y_bad, m_eval;
    wire [383:0] y;
    wire [23:0] n_fixed, n_retry, n_soft, n_scrubs;
    wire [7:0] n_hard, n_lost;
    wire [6:0] bist_left;
    wire [2:0] col_used, row_used;
    wire [131:0] m_rwl, m_wwl;
    wire [88:0] m_wdata;
    wire [444:0] m_cnt;
    sr_imc_top dut (.*);
    imc_macro_faulty mac (.clk, .eval(m_eval), .rwl(m_rwl), .wwl(m_wwl), .wdata(m_wdata), .cnt(m_cnt));

    int f, g, cyc, a, b, c, d, k, code, t0;
    logic [63:0] h;
    string dir;
    byte op;
    always @(posedge clk) cyc <= cyc + 1;
    task automatic status(string tag);
        $fdisplay(g, "%s %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d", tag, cyc - t0, n_fixed, n_retry, n_soft, n_scrubs,
                  n_hard, n_lost, bist_left, col_used, row_used);
    endtask
    task automatic wait_idle();
        int n;
        n = 0;
        @(negedge clk);
        while (busy) begin
            @(negedge clk); n = n + 1;
            if (n > 2000000) begin $display("TIMEOUT"); $fatal; end
        end
    endtask
    initial begin
        void'($value$plusargs("dir=%s", dir));
        if ($test$plusargs("vcd")) begin $dumpfile({dir, "/wave.vcd"}); $dumpvars(0, dut); end
        f = $fopen({dir, "/script.txt"}, "r"); g = $fopen({dir, "/log.txt"}, "w");
        repeat (3) @(negedge clk); rst_n = 1; @(negedge clk);
        while ($fscanf(f, " %c", op) == 1) begin
            t0 = cyc;
            case (op)
                "W": begin code = $fscanf(f, "%d %h", a, h); w_we = 1; w_row = 7'(a); w_data = h; @(negedge clk); w_we = 0; end
                "X": begin code = $fscanf(f, "%d %h", a, h); x_we = 1; x_addr = 4'(a); x_data = h; @(negedge clk); x_we = 0; end
                "C": begin code = $fscanf(f, "%d %d %d %d", a, b, c, d); cfg_ecc = a[0]; cfg_auto = b[0]; cfg_keep = 3'(c); cfg_limit = 8'(d); end
                "M": begin
                    mvm = 1; @(negedge clk); mvm = 0;
                    while (!done) @(negedge clk);
                    $fwrite(g, "M %0d %0d", cyc - t0, y_bad);
                    for (int l = 0; l < 16; l++) $fwrite(g, " %0d", $signed(y[24*l +: 24]));
                    $fwrite(g, "\n");
                    wait_idle();
                    wait_idle();                       // a scrub may start one cycle after the result
                end
                "B": begin bist = 1; @(negedge clk); bist = 0; wait_idle(); status("B"); end
                "S": begin scrub = 1; @(negedge clk); scrub = 0; wait_idle(); status("S"); end
                "T": status("T");
                "F": begin
                    code = $fscanf(f, "%d %d %d %d", k, a, b, d);
                    case (k)
                        0: mac.sa0[a][b] = 1'b1;
                        1: mac.sa1[a][b] = 1'b1;
                        2: mac.mem[a][b] = !mac.mem[a][b];
                        3: mac.dead_row[a] = d[0];
                        4: mac.offset[b] = d;
                        5: mac.gain_x16[b] = d;
                        6: mac.noise_ppm = d;
                        7: mac.pair_ppm = d;
                        default: ;
                    endcase
                end
                default: begin $display("bad command %c", op); $fatal; end
            endcase
        end
        $fclose(g);
        $finish;
    end
endmodule
