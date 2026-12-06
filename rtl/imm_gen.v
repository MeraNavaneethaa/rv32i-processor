// ---------------------------------------------------------------------------
// imm_gen.v : immediate generator (I, S, B, U, J formats), combinational
// ---------------------------------------------------------------------------
`include "rv32i_defs.vh"

module imm_gen (
    input  wire [31:0] ir,
    output reg  [31:0] imm
);
    always @* begin
        case (ir[6:0])
            `OP_STORE:
                imm = {{20{ir[31]}}, ir[31:25], ir[11:7]};
            `OP_BRANCH:
                imm = {{19{ir[31]}}, ir[31], ir[7], ir[30:25], ir[11:8], 1'b0};
            `OP_LUI, `OP_AUIPC:
                imm = {ir[31:12], 12'd0};
            `OP_JAL:
                imm = {{11{ir[31]}}, ir[31], ir[19:12], ir[20], ir[30:21], 1'b0};
            default:   // I-type: OP_IMM, OP_LOAD, OP_JALR
                imm = {{20{ir[31]}}, ir[31:20]};
        endcase
    end
endmodule
