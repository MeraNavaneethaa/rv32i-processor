// ---------------------------------------------------------------------------
// tb_rv32i.v : self-checking testbench
//
//   +HEX=<file>    program image (one 32-bit hex word per line)
//   +EXP=<file>    golden results from tools/rvasm.py (reference ISS):
//                    [0..31]            expected x0..x31
//                    [32..32+DCHK-1]    expected data-memory words
//                    [32+DCHK]          expected instruction count (3 cycles each)
//                    [33+DCHK]          expected trap flag
//                    [34+DCHK]          expected final PC
//   +VCD=<file>    waveform output (default rv32i.vcd)
//   +TRACE         print one line per executed instruction
// ---------------------------------------------------------------------------
`timescale 1ns/1ps

module tb_rv32i;

    localparam DCHK   = 128;           // data-memory words compared
    localparam MAXCYC = 2000000;

    reg clk = 1'b0;
    reg rst = 1'b1;

    wire        halted, trap;
    wire [31:0] pc;
    wire [1:0]  state;

    rv32i_top dut (
        .clk(clk), .rst(rst),
        .halted(halted), .trap(trap),
        .pc_out(pc), .state_out(state)
    );

    always #5 clk = ~clk;               // 100 MHz

    // ---------------------------------------------------------------
    // File names / golden data
    // ---------------------------------------------------------------
    reg [8*256-1:0] hexfile;
    reg [8*256-1:0] expfile;
    reg [8*256-1:0] vcdfile;
    reg [31:0]      golden [0:34+DCHK];
    reg             trace;

    integer cycles = 0;
    integer errors = 0;
    integer i;

    // ---------------------------------------------------------------
    // Waveform helpers: human-readable state name and mnemonic
    // ---------------------------------------------------------------
    reg [8*7-1:0] state_name;
    always @(state) begin
        case (state)
            2'd0:    state_name = "FETCH";
            2'd1:    state_name = "DECODE";
            2'd2:    state_name = "EXECUTE";
            default: state_name = "HALT";
        endcase
    end

    wire [31:0] ir_w = dut.u_core.ir;
    reg  [8*8-1:0] mnem;

    function [8*8-1:0] iname;
        input [31:0] ir;
        reg [2:0] f3;
        begin
            f3 = ir[14:12];
            case (ir[6:0])
                7'b0110111: iname = "LUI";
                7'b0010111: iname = "AUIPC";
                7'b1101111: iname = "JAL";
                7'b1100111: iname = "JALR";
                7'b1100011: begin
                    case (f3)
                        3'b000: iname = "BEQ";
                        3'b001: iname = "BNE";
                        3'b100: iname = "BLT";
                        3'b101: iname = "BGE";
                        3'b110: iname = "BLTU";
                        3'b111: iname = "BGEU";
                        default: iname = "ILLEGAL";
                    endcase
                end
                7'b0000011: begin
                    case (f3)
                        3'b000: iname = "LB";
                        3'b001: iname = "LH";
                        3'b010: iname = "LW";
                        3'b100: iname = "LBU";
                        3'b101: iname = "LHU";
                        default: iname = "ILLEGAL";
                    endcase
                end
                7'b0100011: begin
                    case (f3)
                        3'b000: iname = "SB";
                        3'b001: iname = "SH";
                        3'b010: iname = "SW";
                        default: iname = "ILLEGAL";
                    endcase
                end
                7'b0010011: begin
                    case (f3)
                        3'b000: iname = "ADDI";
                        3'b010: iname = "SLTI";
                        3'b011: iname = "SLTIU";
                        3'b100: iname = "XORI";
                        3'b110: iname = "ORI";
                        3'b111: iname = "ANDI";
                        3'b001: iname = "SLLI";
                        3'b101: iname = ir[30] ? "SRAI" : "SRLI";
                    endcase
                end
                7'b0110011: begin
                    case (f3)
                        3'b000: iname = ir[30] ? "SUB" : "ADD";
                        3'b001: iname = "SLL";
                        3'b010: iname = "SLT";
                        3'b011: iname = "SLTU";
                        3'b100: iname = "XOR";
                        3'b101: iname = ir[30] ? "SRA" : "SRL";
                        3'b110: iname = "OR";
                        3'b111: iname = "AND";
                    endcase
                end
                7'b0001111: iname = "FENCE";
                7'b1110011: iname = ir[20] ? "EBREAK" : "ECALL";
                default:    iname = "ILLEGAL";
            endcase
        end
    endfunction

    always @(ir_w) mnem = iname(ir_w);

    // ---------------------------------------------------------------
    // Cycle counter: counts every clock edge until the core halts
    // ---------------------------------------------------------------
    always @(posedge clk) begin
        if (!rst && !halted) cycles = cycles + 1;
    end

    // ---------------------------------------------------------------
    // Optional per-instruction trace (printed in the EXECUTE state)
    // ---------------------------------------------------------------
    always @(posedge clk) begin
        if (trace && !rst && state == 2'd2) begin
            $display("cyc %6d | PC=%08h IR=%08h %0s | rd=x%0d wb=%08h we=%b",
                     cycles, pc, ir_w, iname(ir_w),
                     dut.u_core.rd, dut.u_core.wb_data, dut.u_core.rf_we);
        end
    end

    // ---------------------------------------------------------------
    // Main sequence
    // ---------------------------------------------------------------
    initial begin
        if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "build/test_all.hex";
        if (!$value$plusargs("EXP=%s", expfile)) expfile = "build/test_all.exp";
        if (!$value$plusargs("VCD=%s", vcdfile)) vcdfile = "rv32i.vcd";
        trace = $test$plusargs("TRACE");

        $dumpfile(vcdfile);
        $dumpvars(0, tb_rv32i);

        // load after time 0 so the memories' own zero-init has finished
        #1;
        $readmemh(hexfile, dut.u_imem.mem);
        $readmemh(expfile, golden);

        // hold reset for 4 cycles, release on a falling edge
        repeat (4) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        while (!halted && cycles < MAXCYC) @(posedge clk);
        repeat (2) @(posedge clk);
        #1;

        if (!halted) begin
            $display("ERROR: timeout, core never halted (PC=%08h)", pc);
            errors = errors + 1;
        end

        // ---- compare architectural state with the reference model ----
        for (i = 0; i < 32; i = i + 1) begin
            if (dut.u_core.u_rf.regs[i] !== golden[i]) begin
                $display("MISMATCH x%0d : got %08h expected %08h",
                         i, dut.u_core.u_rf.regs[i], golden[i]);
                errors = errors + 1;
            end
        end
        for (i = 0; i < DCHK; i = i + 1) begin
            if (dut.u_dmem.mem[i] !== golden[32+i]) begin
                $display("MISMATCH dmem[0x%03h] : got %08h expected %08h",
                         i*4, dut.u_dmem.mem[i], golden[32+i]);
                errors = errors + 1;
            end
        end
        if (cycles != 3 * golden[32+DCHK]) begin
            $display("MISMATCH cycles : got %0d expected %0d (3 x %0d instrs)",
                     cycles, 3 * golden[32+DCHK], golden[32+DCHK]);
            errors = errors + 1;
        end
        if ({31'd0, trap} !== golden[33+DCHK]) begin
            $display("MISMATCH trap : got %b expected %0d", trap, golden[33+DCHK]);
            errors = errors + 1;
        end
        if (pc !== golden[34+DCHK]) begin
            $display("MISMATCH final PC : got %08h expected %08h", pc, golden[34+DCHK]);
            errors = errors + 1;
        end

        $display("----------------------------------------------------------");
        $display("program : %0s", hexfile);
        $display("cycles  : %0d  (%0d instructions, CPI = 3)", cycles, golden[32+DCHK]);
        $display("halt PC : %08h   trap=%b", pc, trap);
        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL (%0d mismatches)", errors);
        $display("----------------------------------------------------------");
        $finish;
    end

endmodule
