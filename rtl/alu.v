// ---------------------------------------------------------------------------
// alu.v : purely combinational 32-bit ALU
// ---------------------------------------------------------------------------
`include "rv32i_defs.vh"

module alu (
    input  wire [31:0] a,
    input  wire [31:0] b,
    input  wire [3:0]  op,
    output reg  [31:0] y
);
    wire signed [31:0] sa = a;
    wire signed [31:0] sb = b;
    wire [4:0] shamt = b[4:0];

    always @* begin
        case (op)
            `ALU_ADD:   y = a + b;
            `ALU_SUB:   y = a - b;
            `ALU_SLL:   y = a << shamt;
            `ALU_SLT:   y = (sa < sb) ? 32'd1 : 32'd0;
            `ALU_SLTU:  y = (a < b)   ? 32'd1 : 32'd0;
            `ALU_XOR:   y = a ^ b;
            `ALU_SRL:   y = a >> shamt;
            `ALU_SRA:   y = sa >>> shamt;
            `ALU_OR:    y = a | b;
            `ALU_AND:   y = a & b;
            `ALU_COPYB: y = b;
            default:    y = 32'd0;
        endcase
    end
endmodule
