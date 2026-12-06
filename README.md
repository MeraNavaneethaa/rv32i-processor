# RV32I Processor / Simulator (Verilog HDL)

A synthesizable-style RISC-V **RV32I** core written in Verilog-2001. Every instruction runs through
three FSM-controlled stages — **fetch, decode, execute** — with the datapath and control logic built
from combinational blocks. A self-checking testbench compares the RTL against an independent
Python reference model and dumps a VCD waveform for debugging.

## Quick start

```bash
# needs: iverilog (Icarus Verilog), python3, optional gtkwave
make test                      # runs all programs -> PASS / FAIL
make run PROG=sort ARGS=+TRACE # one program with a per-instruction trace
make wave PROG=test_all        # open build/test_all.vcd in GTKWave
```

Without `make`:

```bash
python3 tools/rvasm.py programs/fib.s -o build/fib.hex --exp build/fib.exp
iverilog -g2005 -Irtl -o build/sim rtl/*.v tb/tb_rv32i.v
vvp build/sim +HEX=build/fib.hex +EXP=build/fib.exp +VCD=build/fib.vcd +TRACE
gtkwave build/fib.vcd
```

## Architecture

```
            +---------------------- rv32i_core ----------------------------------+
            |                                                                    |
  imem  <---| PC --------------------------------------+                         |
  (async)   |  ^                                       |                         |
  rdata --->| IR  <-- FETCH                            |                         |
            |  |                                       |                         |
            |  +--> control (opcode/f3/f7) --> ctrl signals                      |
            |  +--> imm_gen ------------------> imm                              |
            |  +--> regfile (rs1,rs2) ----DECODE----> A , B                      |
            |                                                                    |
            |   A / PC --mux--> ALU <--mux-- B / imm ---> alu_y                  |
            |   A,B --> branch_unit --> taken                                    |
            |   next_pc = JALR ? alu_y&~1 : (JAL|taken) ? PC+imm : PC+4          |
  dmem  <-->| alu_y = address, B = store data (byte lanes + byte enables),       |
            | load data aligned / sign-extended, write-back mux (ALU|MEM|PC+4)   |
            |                         EXECUTE                                    |
            +--------------------------------------------------------------------+
```

<img width="1890" height="1115" alt="datapath" src="https://github.com/user-attachments/assets/56ac6cd1-4118-43e8-8cf1-1463b3968531" />



### Control FSM

```
         +-------+      +--------+      +---------+   normal   +-------+
 reset-->| FETCH |----->| DECODE |----->| EXECUTE |----------->| FETCH |
         +-------+      +--------+      +----+----+            +-------+
                                             | ECALL / EBREAK / trap
                                             v
                                         +-------+
                                         | HALT  |  (sticky; `trap` flag says why)
                                         +-------+
```

| State     | What happens                                                                    |
|-----------|---------------------------------------------------------------------------------|
| `FETCH`   | `IR <= imem[PC]`                                                                |
| `DECODE`  | `A <= x[rs1]`, `B <= x[rs2]`; control signals and immediate settle from `IR`    |
| `EXECUTE` | ALU / branch compare, data-memory access, register write-back, PC update        |
| `HALT`    | entered on `ECALL`/`EBREAK` (clean stop) or on a trap (`trap = 1`)              |

CPI is exactly 3 for every instruction; the testbench checks `cycles == 3 x instructions`.

## Files

| Path                   | Purpose                                                           |
|------------------------|-------------------------------------------------------------------|
| `rtl/rv32i_defs.vh`    | opcodes, ALU ops, FSM state encodings                             |
| `rtl/control.v`        | combinational main decoder (also flags illegal instructions)      |
| `rtl/imm_gen.v`        | I / S / B / U / J immediate generator                             |
| `rtl/alu.v`            | ADD SUB SLL SLT SLTU XOR SRL SRA OR AND + pass-B (for LUI)        |
| `rtl/branch_unit.v`    | BEQ BNE BLT BGE BLTU BGEU comparator                              |
| `rtl/regfile.v`        | 32 x 32 registers, 2 async read ports, x0 hard-wired to 0         |
| `rtl/memories.v`       | `imem` (4 KiB) and byte-writable `dmem` (4 KiB)                   |
| `rtl/rv32i_core.v`     | FSM + datapath                                                    |
| `rtl/rv32i_top.v`      | core + memories                                                   |
| `tb/tb_rv32i.v`        | self-checking testbench, VCD dump, optional instruction trace     |
| `tools/rvasm.py`       | RV32I assembler **and** reference instruction-set simulator       |
| `programs/*.s`         | test programs (see below)                                         |

## Instruction support

All 37 RV32I base instructions: `LUI AUIPC JAL JALR`, `BEQ BNE BLT BGE BLTU BGEU`,
`LB LH LW LBU LHU`, `SB SH SW`, `ADDI SLTI SLTIU XORI ORI ANDI SLLI SRLI SRAI`,
`ADD SUB SLL SLT SLTU XOR SRL SRA OR AND`, `FENCE` (no-op), `ECALL`, `EBREAK`.

Platform choices: Harvard memories (separate instruction and data RAM, both start at address 0,
4 KiB, addresses wrap); `ECALL`/`EBREAK` halt the machine instead of trapping to a handler; no
CSRs, interrupts, or compressed instructions.

**Traps** (core goes to `HALT`, `trap = 1`, PC stays on the faulting instruction, no register or
memory side effects): illegal / unsupported instruction (including all-zero words and CSR ops),
misaligned `LH/LW/SH/SW`, misaligned jump or taken-branch target.

## Tests

| Program              | What it checks                                                                          |
|----------------------|-----------------------------------------------------------------------------------------|
| `test_all.s`         | every instruction; signed vs unsigned compares; all branch types taken/not taken; JAL/JALR incl. JALR bit-0 clearing; sub-word loads/stores with sign extension; `x0` stays 0; loop |
| `fib.s`              | loop + store: first 16 Fibonacci numbers in data memory                                  |
| `sort.s`             | bubble sort of 8 signed numbers (nested loops, loads/stores, signed branch)              |
| `trap.s`             | illegal instruction -> trap, PC and flag correct                                         |
| `trap_misaligned.s`  | misaligned `LW` -> trap, destination register untouched                                  |

For each program the assembler also runs the Python reference model and writes golden results
(`.exp`). The testbench then compares **all 32 registers, 128 words of data memory, final PC, trap
flag and cycle count**, and prints `RESULT: PASS` or `RESULT: FAIL` with every mismatch listed.

## Debugging with waveforms

`make wave PROG=test_all`, then add these signals from `tb_rv32i`:

| Signal                         | Why                                                         |
|--------------------------------|-------------------------------------------------------------|
| `clk`, `state_name`            | text view of the FSM (`FETCH` / `DECODE` / `EXECUTE` / `HALT`) |
| `mnem`                         | disassembled mnemonic of the instruction in IR              |
| `dut.u_core.pc`, `ir`          | where we are, what we are running                           |
| `dut.u_core.rs1_val / rs2_val` | operands latched in DECODE                                  |
| `dut.u_core.alu_y`             | ALU result / memory address / JALR target                   |
| `dut.u_core.br_taken`, `next_pc` | branch decisions and the PC that will be loaded           |
| `dut.u_core.rf_we`, `wb_data`  | register write strobe and value (only high in EXECUTE)     |
| `dut.u_core.dmem_we`, `dmem_wdata` | store byte-enables and shifted write data                |
| `trap`, `halted`               | fault indication                                            |

Typical workflow when a test fails: read the first `MISMATCH` line, run with `+TRACE` to find the
first instruction whose write-back differs from expectation, then open the VCD at that PC and
follow `ir -> control signals -> alu_y -> wb_data`.

## Writing your own program

Plain RISC-V assembly with labels, `#` comments and the usual pseudo-instructions
(`li mv nop not neg seqz snez j jr ret beqz bnez bltz bgez blez bgtz bgt ble bgtu bleu`, `.word`).
Drop `programs/myprog.s` in place and run `make run PROG=myprog`. Make it end with `ecall`.

## Ideas for extending it

* 5-stage pipeline with forwarding and hazard detection (the control block and ALU are reusable as is)
* CSRs + machine-mode trap handler instead of halting
* M extension (multiplier/divider FSM)
* Synthesize for an FPGA and use the testbench program as a boot ROM

