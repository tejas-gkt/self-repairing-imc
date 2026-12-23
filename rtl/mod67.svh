// x mod 67 without a divider: 64 = -3, 64^2 = 9 and 64^3 = -27 (mod 67).
function automatic [6:0] mod67(input [19:0] x);
    logic [10:0] a;                       // in 0 .. 1023
    logic signed [7:0] b;
    a = 11'd335 + 11'(x[5:0]) + 11'(x[17:12]) * 11'd9 - 11'(x[11:6]) * 11'd3 - 11'(x[19:18]) * 11'd27;
    b = $signed({2'b0, a[5:0]}) - 8'sd3 * $signed({3'b0, a[10:6]});
    mod67 = b < 0 ? 7'(b + 8'sd67) : 7'(b);
endfunction
