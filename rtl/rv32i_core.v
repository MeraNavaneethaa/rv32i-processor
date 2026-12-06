// ---------------------------------------------------------------------------
// rv32i_core.v : RV32I processor core, 3-stage multi-cycle (FSM controlled)
//
//   S_FETCH   : IR  <= imem[PC]
//   S_DECODE  : A   <= regfile[rs1],  B <= regfile[rs2]   (control + imm are
//               decoded combinationally from IR)
//   S_EXECUTE : ALU / branch compare / data-memory access / register
//               write-back / PC update, all in this one state
//   S_HALT    : entered on ECALL/EBREAK or on a trap (illegal instruction,
//               misaligned load/store, misaligned jump/branch target)
//
// One instruction therefore takes exactly 3 clock cycles.
// ---------------------------------------------------------------------------
`include "rv32i_defs.vh"

module rv32i_core #(
    parameter RESET_PC = 32'h0000_0000
)(
    input  wire        clk,
    input  wire        rst,            // synchronous, active high

    // instruction memory (asynchronous read)
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,

    // data memory (asynchronous read, synchronous byte-enable write)
    output wire [31:0] dmem_addr,
    output wire [31:0] dmem_wdata,
    output wire [3:0]  dmem_we,
    input  wire [31:0] dmem_rdata,

    // status / debug
    output wire        halted,
    output wire        trap,
    output wire [31:0] pc_out,
    output wire [1:0]  state_out
);

    // ------------------------------------------------------------------
    // Architectural / pipeline registers
    // ------------------------------------------------------------------
    reg [1:0]  state, next_state;
    reg [31:0] pc;
    reg [31:0] ir;
    reg [31:0] rs1_val;      // "A" register, loaded in DECODE
    reg [31:0] rs2_val;      // "B" register, loaded in DECODE
    reg        trap_r;

    // ------------------------------------------------------------------
    // Instruction fields
    // ------------------------------------------------------------------
    wire [6:0] opcode = ir[6:0];
    wire [4:0] rd     = ir[11:7];
    wire [2:0] funct3 = ir[14:12];
    wire [4:0] rs1    = ir[19:15];
    wire [4:0] rs2    = ir[24:20];
    wire [6:0] funct7 = ir[31:25];

    // ------------------------------------------------------------------
    // Control decode (combinational)
    // ------------------------------------------------------------------
    wire       reg_write, mem_read, mem_write;
    wire       is_branch, is_jal, is_jalr;
    wire       a_pc, b_imm, is_system, illegal;
    wire [1:0] wb_sel;
    wire [3:0] alu_op;

    control u_ctrl (
        .opcode   (opcode),
        .funct3   (funct3),
        .funct7   (funct7),
        .reg_write(reg_write),
        .mem_read (mem_read),
        .mem_write(mem_write),
        .is_branch(is_branch),
        .is_jal   (is_jal),
        .is_jalr  (is_jalr),
        .a_pc     (a_pc),
        .b_imm    (b_imm),
        .is_system(is_system),
        .illegal  (illegal),
        .wb_sel   (wb_sel),
        .alu_op   (alu_op)
    );

    wire [31:0] imm;
    imm_gen u_imm (.ir(ir), .imm(imm));

    // ------------------------------------------------------------------
    // Register file
    // ------------------------------------------------------------------
    wire [31:0] rf_rd1, rf_rd2;
    wire        rf_we;
    wire [31:0] rf_wd;

    regfile u_rf (
        .clk(clk), .rst(rst),
        .we (rf_we),
        .rs1(rs1), .rs2(rs2), .rd(rd),
        .wd (rf_wd),
        .rd1(rf_rd1), .rd2(rf_rd2)
    );

    // ------------------------------------------------------------------
    // ALU and branch comparator
    // ------------------------------------------------------------------
    wire [31:0] alu_a = a_pc  ? pc  : rs1_val;
    wire [31:0] alu_b = b_imm ? imm : rs2_val;
    wire [31:0] alu_y;

    alu u_alu (.a(alu_a), .b(alu_b), .op(alu_op), .y(alu_y));

    wire br_taken;
    branch_unit u_br (.funct3(funct3), .a(rs1_val), .b(rs2_val), .taken(br_taken));

    // ------------------------------------------------------------------
    // Next-PC logic
    // ------------------------------------------------------------------
    wire [31:0] pc_plus4    = pc + 32'd4;
    wire [31:0] pc_target   = pc + imm;                    // JAL / branch
    wire [31:0] jalr_target = {alu_y[31:1], 1'b0};         // (rs1+imm) & ~1
    wire        take        = is_jal | (is_branch & br_taken);
    wire [31:0] next_pc     = is_jalr ? jalr_target :
                              take    ? pc_target   : pc_plus4;

    // ------------------------------------------------------------------
    // Data-memory interface (address = alu_y = rs1 + imm)
    // ------------------------------------------------------------------
    wire [1:0] byte_off = alu_y[1:0];

    // size = funct3[1:0] : 00 byte, 01 half, 10 word
    wire mem_misaligned =
        (mem_read | mem_write) &
        ( ((funct3[1:0] == 2'b01) &  alu_y[0]) |
          ((funct3[1:0] == 2'b10) & (|alu_y[1:0])) );

    wire [31:0] st_data = rs2_val << {byte_off, 3'b000};

    reg [3:0] st_mask;
    always @* begin
        case (funct3[1:0])
            2'b00:   st_mask = 4'b0001 << byte_off;   // SB
            2'b01:   st_mask = 4'b0011 << byte_off;   // SH
            default: st_mask = 4'b1111;               // SW
        endcase
    end

    wire [31:0] ld_shift = dmem_rdata >> {byte_off, 3'b000};
    reg  [31:0] ld_data;
    always @* begin
        case (funct3)
            3'b000:  ld_data = {{24{ld_shift[7]}},  ld_shift[7:0]};    // LB
            3'b001:  ld_data = {{16{ld_shift[15]}}, ld_shift[15:0]};   // LH
            3'b010:  ld_data = ld_shift;                               // LW
            3'b100:  ld_data = {24'd0, ld_shift[7:0]};                 // LBU
            3'b101:  ld_data = {16'd0, ld_shift[15:0]};                // LHU
            default: ld_data = 32'd0;
        endcase
    end

    // ------------------------------------------------------------------
    // Fault detection and execute-stage strobes
    // ------------------------------------------------------------------
    wire tgt_misaligned = (is_jalr | take) & next_pc[1];
    wire fault          = illegal | mem_misaligned | tgt_misaligned;

    wire exec      = (state == `S_EXECUTE);
    wire trap_now  = exec & fault;
    wire halt_now  = exec & is_system & ~fault;

    assign dmem_addr  = alu_y;
    assign dmem_wdata = st_data;
    assign dmem_we    = (exec & mem_write & ~fault) ? st_mask : 4'b0000;

    // write-back
    reg [31:0] wb_data;
    always @* begin
        case (wb_sel)
            `WB_MEM: wb_data = ld_data;
            `WB_PC4: wb_data = pc_plus4;
            default: wb_data = alu_y;
        endcase
    end

    assign rf_we = exec & reg_write & ~fault;
    assign rf_wd = wb_data;

    // ------------------------------------------------------------------
    // Control FSM : next-state logic (combinational)
    // ------------------------------------------------------------------
    always @* begin
        case (state)
            `S_FETCH:   next_state = `S_DECODE;
            `S_DECODE:  next_state = `S_EXECUTE;
            `S_EXECUTE: next_state = (fault | is_system) ? `S_HALT : `S_FETCH;
            default:    next_state = `S_HALT;
        endcase
    end

    // ------------------------------------------------------------------
    // Control FSM : state register + datapath registers (sequential)
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            state   <= `S_FETCH;
            pc      <= RESET_PC;
            ir      <= 32'h0000_0013;   // NOP (addi x0,x0,0)
            rs1_val <= 32'd0;
            rs2_val <= 32'd0;
            trap_r  <= 1'b0;
        end else begin
            state <= next_state;
            case (state)
                `S_FETCH: begin
                    ir <= imem_rdata;
                end
                `S_DECODE: begin
                    rs1_val <= rf_rd1;
                    rs2_val <= rf_rd2;
                end
                `S_EXECUTE: begin
                    if (fault)          trap_r <= 1'b1;     // PC stays on faulting instr
                    else if (!is_system) pc    <= next_pc;  // ECALL/EBREAK: PC stays too
                end
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Outputs
    // ------------------------------------------------------------------
    assign imem_addr = pc;
    assign pc_out    = pc;
    assign halted    = (state == `S_HALT);
    assign trap      = trap_r;
    assign state_out = state;

endmodule
