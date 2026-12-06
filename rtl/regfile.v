// ---------------------------------------------------------------------------
// regfile.v : 32 x 32-bit register file
//   * two asynchronous read ports, one synchronous write port
//   * x0 is hard-wired to zero (reads 0, writes ignored)
// ---------------------------------------------------------------------------
module regfile (
    input  wire        clk,
    input  wire        rst,
    input  wire        we,
    input  wire [4:0]  rs1,
    input  wire [4:0]  rs2,
    input  wire [4:0]  rd,
    input  wire [31:0] wd,
    output wire [31:0] rd1,
    output wire [31:0] rd2
);
    reg [31:0] regs [0:31];
    integer k;
    integer j;

    initial begin
        for (k = 0; k < 32; k = k + 1) regs[k] = 32'd0;
    end

    assign rd1 = (rs1 == 5'd0) ? 32'd0 : regs[rs1];
    assign rd2 = (rs2 == 5'd0) ? 32'd0 : regs[rs2];

    always @(posedge clk) begin
        if (rst) begin
            for (j = 0; j < 32; j = j + 1) regs[j] <= 32'd0;
        end else if (we && (rd != 5'd0)) begin
            regs[rd] <= wd;
        end
    end
endmodule
