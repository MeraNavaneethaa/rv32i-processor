// ---------------------------------------------------------------------------
// control.v : combinational instruction decoder / control-signal generator
//
// The FSM in rv32i_core decides *when* things happen; this block decides
// *what* happens, purely from opcode / funct3 / funct7.
// ---------------------------------------------------------------------------
`include "rv32i_defs.vh"

module control (
    input  wire [6:0] opcode,
    input  wire [2:0] funct3,
    input  wire [6:0] funct7,

    output reg        reg_write,   // write rd in EXECUTE
    output reg        mem_read,    // load
    output reg        mem_write,   // store
    output reg        is_branch,
    output reg        is_jal,
    output reg        is_jalr,
    output reg        a_pc,        // ALU operand A = PC   (AUIPC)
    output reg        b_imm,       // ALU operand B = imm
    output reg        is_system,   // ECALL / EBREAK -> halt
    output reg        illegal,     // unsupported / malformed instruction
    output reg [1:0]  wb_sel,
    output reg [3:0]  alu_op
);
    always @* begin
        // safe defaults
        reg_write = 1'b0;
        mem_read  = 1'b0;
        mem_write = 1'b0;
        is_branch = 1'b0;
        is_jal    = 1'b0;
        is_jalr   = 1'b0;
        a_pc      = 1'b0;
        b_imm     = 1'b0;
        is_system = 1'b0;
        illegal   = 1'b0;
        wb_sel    = `WB_ALU;
        alu_op    = `ALU_ADD;

        case (opcode)
            `OP_LUI: begin
                reg_write = 1'b1;
                b_imm     = 1'b1;
                alu_op    = `ALU_COPYB;
            end

            `OP_AUIPC: begin
                reg_write = 1'b1;
                a_pc      = 1'b1;
                b_imm     = 1'b1;
                alu_op    = `ALU_ADD;
            end

            `OP_JAL: begin
                reg_write = 1'b1;
                is_jal    = 1'b1;
                wb_sel    = `WB_PC4;
            end

            `OP_JALR: begin
                reg_write = 1'b1;
                is_jalr   = 1'b1;
                b_imm     = 1'b1;
                alu_op    = `ALU_ADD;      // rs1 + imm = target
                wb_sel    = `WB_PC4;
                if (funct3 != 3'b000) illegal = 1'b1;
            end

            `OP_BRANCH: begin
                is_branch = 1'b1;
                if (funct3 == 3'b010 || funct3 == 3'b011) illegal = 1'b1;
            end

            `OP_LOAD: begin
                reg_write = 1'b1;
                mem_read  = 1'b1;
                b_imm     = 1'b1;
                alu_op    = `ALU_ADD;      // address = rs1 + imm
                wb_sel    = `WB_MEM;
                if (funct3 == 3'b011 || funct3 == 3'b110 || funct3 == 3'b111)
                    illegal = 1'b1;
            end

            `OP_STORE: begin
                mem_write = 1'b1;
                b_imm     = 1'b1;
                alu_op    = `ALU_ADD;
                if (funct3 > 3'b010) illegal = 1'b1;
            end

            `OP_IMM: begin
                reg_write = 1'b1;
                b_imm     = 1'b1;
                case (funct3)
                    3'b000: alu_op = `ALU_ADD;    // ADDI
                    3'b010: alu_op = `ALU_SLT;    // SLTI
                    3'b011: alu_op = `ALU_SLTU;   // SLTIU
                    3'b100: alu_op = `ALU_XOR;    // XORI
                    3'b110: alu_op = `ALU_OR;     // ORI
                    3'b111: alu_op = `ALU_AND;    // ANDI
                    3'b001: begin                 // SLLI
                        alu_op = `ALU_SLL;
                        if (funct7 != 7'b0000000) illegal = 1'b1;
                    end
                    3'b101: begin                 // SRLI / SRAI
                        if (funct7 == 7'b0000000)      alu_op = `ALU_SRL;
                        else if (funct7 == 7'b0100000) alu_op = `ALU_SRA;
                        else                           illegal = 1'b1;
                    end
                    default: illegal = 1'b1;
                endcase
            end

            `OP_REG: begin
                reg_write = 1'b1;
                case (funct3)
                    3'b000: begin                 // ADD / SUB
                        if (funct7 == 7'b0000000)      alu_op = `ALU_ADD;
                        else if (funct7 == 7'b0100000) alu_op = `ALU_SUB;
                        else                           illegal = 1'b1;
                    end
                    3'b001: begin alu_op = `ALU_SLL;  if (funct7 != 7'b0000000) illegal = 1'b1; end
                    3'b010: begin alu_op = `ALU_SLT;  if (funct7 != 7'b0000000) illegal = 1'b1; end
                    3'b011: begin alu_op = `ALU_SLTU; if (funct7 != 7'b0000000) illegal = 1'b1; end
                    3'b100: begin alu_op = `ALU_XOR;  if (funct7 != 7'b0000000) illegal = 1'b1; end
                    3'b101: begin                 // SRL / SRA
                        if (funct7 == 7'b0000000)      alu_op = `ALU_SRL;
                        else if (funct7 == 7'b0100000) alu_op = `ALU_SRA;
                        else                           illegal = 1'b1;
                    end
                    3'b110: begin alu_op = `ALU_OR;   if (funct7 != 7'b0000000) illegal = 1'b1; end
                    3'b111: begin alu_op = `ALU_AND;  if (funct7 != 7'b0000000) illegal = 1'b1; end
                    default: illegal = 1'b1;
                endcase
            end

            `OP_FENCE: begin
                // FENCE is a NOP in a single-hart, in-order core: no side effects.
            end

            `OP_SYSTEM: begin
                // ECALL / EBREAK are used as "halt" markers; CSR ops are unsupported.
                if (funct3 == 3'b000) is_system = 1'b1;
                else                  illegal   = 1'b1;
            end

            default: illegal = 1'b1;
        endcase
    end
endmodule
