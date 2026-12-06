// ---------------------------------------------------------------------------
// branch_unit.v : branch condition comparator (combinational)
// ---------------------------------------------------------------------------
module branch_unit (
    input  wire [2:0]  funct3,
    input  wire [31:0] a,
    input  wire [31:0] b,
    output reg         taken
);
    wire signed [31:0] sa = a;
    wire signed [31:0] sb = b;

    always @* begin
        case (funct3)
            3'b000:  taken = (a == b);      // BEQ
            3'b001:  taken = (a != b);      // BNE
            3'b100:  taken = (sa <  sb);    // BLT
            3'b101:  taken = (sa >= sb);    // BGE
            3'b110:  taken = (a <  b);      // BLTU
            3'b111:  taken = (a >= b);      // BGEU
            default: taken = 1'b0;
        endcase
    end
endmodule
