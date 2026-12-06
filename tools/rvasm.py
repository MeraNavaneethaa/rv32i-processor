#!/usr/bin/env python3
"""
rvasm.py - tiny RV32I assembler + reference instruction-set simulator (ISS)

    python3 tools/rvasm.py programs/foo.s -o build/foo.hex --exp build/foo.exp

* Assembles the full RV32I base ISA (+ common pseudo-instructions) into a
  hex image (one 32-bit word per line) that the Verilog testbench loads.
* Runs an independent Python model of RV32I on the image and writes the
  golden results (.exp) that the testbench compares the RTL against:
      32 registers | DCHK data-memory words | instr count | trap flag | final PC

The ISS mirrors the RTL's platform choices:
  - Harvard memories, 1024 words each, addresses wrap at 4 KiB
  - ECALL / EBREAK halt the machine
  - illegal instruction, misaligned load/store, misaligned jump target -> trap
  - unprogrammed instruction memory reads as 0x00000000 (illegal)
"""
import argparse
import re
import sys

MASK = 0xFFFFFFFF
MEM_WORDS = 1024
DCHK = 128

ABI = ("zero ra sp gp tp t0 t1 t2 s0 s1 a0 a1 a2 a3 a4 a5 a6 a7 "
       "s2 s3 s4 s5 s6 s7 s8 s9 s10 s11 t3 t4 t5 t6").split()
REG = {f"x{i}": i for i in range(32)}
REG.update({n: i for i, n in enumerate(ABI)})
REG["fp"] = 8

R_TYPE = {"add": (0, 0x00), "sub": (0, 0x20), "sll": (1, 0x00), "slt": (2, 0x00),
          "sltu": (3, 0x00), "xor": (4, 0x00), "srl": (5, 0x00), "sra": (5, 0x20),
          "or": (6, 0x00), "and": (7, 0x00)}
I_ALU = {"addi": 0, "slti": 2, "sltiu": 3, "xori": 4, "ori": 6, "andi": 7}
SHIFT_I = {"slli": (1, 0x00), "srli": (5, 0x00), "srai": (5, 0x20)}
LOADS = {"lb": 0, "lh": 1, "lw": 2, "lbu": 4, "lhu": 5}
STORES = {"sb": 0, "sh": 1, "sw": 2}
BRANCHES = {"beq": 0, "bne": 1, "blt": 4, "bge": 5, "bltu": 6, "bgeu": 7}


class AsmError(Exception):
    pass


# ----------------------------------------------------------------------------
# encoders
# ----------------------------------------------------------------------------
def enc_r(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_i(imm, rs1, f3, rd, op):
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_s(imm, rs2, rs1, f3, op):
    return (((imm >> 5) & 0x7F) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1F) << 7) | op


def enc_b(imm, rs2, rs1, f3, op):
    return ((((imm >> 12) & 1) << 31) | (((imm >> 5) & 0x3F) << 25) | (rs2 << 20) | (rs1 << 15)
            | (f3 << 12) | (((imm >> 1) & 0xF) << 8) | (((imm >> 11) & 1) << 7) | op)


def enc_u(imm, rd, op):
    return ((imm & 0xFFFFF) << 12) | (rd << 7) | op


def enc_j(imm, rd, op):
    return ((((imm >> 20) & 1) << 31) | (((imm >> 1) & 0x3FF) << 21) | (((imm >> 11) & 1) << 20)
            | (((imm >> 12) & 0xFF) << 12) | (rd << 7) | op)


# ----------------------------------------------------------------------------
# parsing helpers
# ----------------------------------------------------------------------------
def parse_reg(tok, ln):
    t = tok.strip().lower()
    if t not in REG:
        raise AsmError(f"line {ln}: bad register '{tok}'")
    return REG[t]


def is_number(t):
    return re.fullmatch(r"[-+]?(0[xX][0-9a-fA-F]+|0[bB][01]+|\d+)", t.strip()) is not None


def to_int(t):
    t = t.strip()
    if re.fullmatch(r"[-+]?\d+", t):
        return int(t, 10)
    return int(t, 0)


def parse_imm(tok, labels, ln, pc=None, rel=False):
    t = tok.strip()
    if is_number(t):
        return to_int(t)
    if t in labels:
        return labels[t] - pc if rel else labels[t]
    raise AsmError(f"line {ln}: bad immediate or unknown label '{tok}'")


def check_range(v, lo, hi, what, ln):
    if not (lo <= v <= hi):
        raise AsmError(f"line {ln}: {what} {v} out of range [{lo}, {hi}]")


def parse_mem(tok, labels, ln):
    m = re.fullmatch(r"\s*(.*?)\s*\(\s*(\w+)\s*\)\s*", tok)
    if not m:
        raise AsmError(f"line {ln}: expected offset(reg), got '{tok}'")
    off = parse_imm(m.group(1), labels, ln) if m.group(1) else 0
    return off, parse_reg(m.group(2), ln)


# ----------------------------------------------------------------------------
# pseudo-instruction expansion (sizes must be known in pass 1)
# ----------------------------------------------------------------------------
def expand(mn, ops, ln):
    n = len(ops)

    def need(k):
        if n != k:
            raise AsmError(f"line {ln}: '{mn}' expects {k} operands, got {n}")

    if mn == "nop":
        need(0); return [("addi", ["x0", "x0", "0"])]
    if mn == "li":
        need(2)
        if not is_number(ops[1]):
            raise AsmError(f"line {ln}: li needs a numeric immediate")
        v = to_int(ops[1]) & MASK
        sv = v - (1 << 32) if v >= (1 << 31) else v
        if -2048 <= sv < 2048:
            return [("addi", [ops[0], "x0", str(sv)])]
        lo = sv & 0xFFF
        if lo >= 0x800:
            lo -= 0x1000
        hi = ((sv - lo) >> 12) & 0xFFFFF
        return [("lui", [ops[0], str(hi)]), ("addi", [ops[0], ops[0], str(lo)])]
    if mn == "mv":
        need(2); return [("addi", [ops[0], ops[1], "0"])]
    if mn == "not":
        need(2); return [("xori", [ops[0], ops[1], "-1"])]
    if mn == "neg":
        need(2); return [("sub", [ops[0], "x0", ops[1]])]
    if mn == "seqz":
        need(2); return [("sltiu", [ops[0], ops[1], "1"])]
    if mn == "snez":
        need(2); return [("sltu", [ops[0], "x0", ops[1]])]
    if mn == "j":
        need(1); return [("jal", ["x0", ops[0]])]
    if mn == "jal" and n == 1:
        return [("jal", ["ra", ops[0]])]
    if mn == "jr":
        need(1); return [("jalr", ["x0", "0(" + ops[0] + ")"])]
    if mn == "ret":
        need(0); return [("jalr", ["x0", "0(ra)"])]
    if mn == "jalr" and n == 1:
        return [("jalr", ["ra", "0(" + ops[0] + ")"])]
    if mn == "beqz":
        need(2); return [("beq", [ops[0], "x0", ops[1]])]
    if mn == "bnez":
        need(2); return [("bne", [ops[0], "x0", ops[1]])]
    if mn == "bltz":
        need(2); return [("blt", [ops[0], "x0", ops[1]])]
    if mn == "bgez":
        need(2); return [("bge", [ops[0], "x0", ops[1]])]
    if mn == "blez":
        need(2); return [("bge", ["x0", ops[0], ops[1]])]
    if mn == "bgtz":
        need(2); return [("blt", ["x0", ops[0], ops[1]])]
    if mn == "bgt":
        need(3); return [("blt", [ops[1], ops[0], ops[2]])]
    if mn == "ble":
        need(3); return [("bge", [ops[1], ops[0], ops[2]])]
    if mn == "bgtu":
        need(3); return [("bltu", [ops[1], ops[0], ops[2]])]
    if mn == "bleu":
        need(3); return [("bgeu", [ops[1], ops[0], ops[2]])]
    return [(mn, ops)]


# ----------------------------------------------------------------------------
# assembler
# ----------------------------------------------------------------------------
def assemble(text):
    labels = {}
    items = []          # (addr, mnemonic, operands, lineno)
    addr = 0
    for ln, raw in enumerate(text.splitlines(), 1):
        line = re.split(r"#|//", raw, maxsplit=1)[0].strip()
        while True:
            m = re.match(r"^([A-Za-z_]\w*)\s*:\s*(.*)$", line)
            if not m:
                break
            if m.group(1) in labels:
                raise AsmError(f"line {ln}: duplicate label '{m.group(1)}'")
            labels[m.group(1)] = addr
            line = m.group(2).strip()
        if not line:
            continue
        parts = line.split(None, 1)
        mn = parts[0].lower()
        ops = [o.strip() for o in parts[1].split(",")] if len(parts) > 1 else []
        if mn == ".word":
            if len(ops) != 1:
                raise AsmError(f"line {ln}: .word takes one value")
            items.append((addr, ".word", ops, ln)); addr += 4
            continue
        for emn, eops in expand(mn, ops, ln):
            items.append((addr, emn, eops, ln)); addr += 4

    words = []
    for addr, mn, ops, ln in items:
        words.append(encode(addr, mn, ops, labels, ln) & MASK)
    return words, labels


def encode(pc, mn, ops, labels, ln):
    def reg(i):
        return parse_reg(ops[i], ln)

    def need(k):
        if len(ops) != k:
            raise AsmError(f"line {ln}: '{mn}' expects {k} operands, got {len(ops)}")

    if mn == ".word":
        return to_int(ops[0]) & MASK
    if mn in R_TYPE:
        need(3); f3, f7 = R_TYPE[mn]
        return enc_r(f7, reg(2), reg(1), f3, reg(0), 0b0110011)
    if mn in I_ALU:
        need(3); v = parse_imm(ops[2], labels, ln)
        check_range(v, -2048, 2047, "immediate", ln)
        return enc_i(v, reg(1), I_ALU[mn], reg(0), 0b0010011)
    if mn in SHIFT_I:
        need(3); v = parse_imm(ops[2], labels, ln)
        check_range(v, 0, 31, "shift amount", ln)
        f3, f7 = SHIFT_I[mn]
        return enc_r(f7, v, reg(1), f3, reg(0), 0b0010011)
    if mn in LOADS:
        need(2); off, base = parse_mem(ops[1], labels, ln)
        check_range(off, -2048, 2047, "offset", ln)
        return enc_i(off, base, LOADS[mn], reg(0), 0b0000011)
    if mn in STORES:
        need(2); off, base = parse_mem(ops[1], labels, ln)
        check_range(off, -2048, 2047, "offset", ln)
        return enc_s(off, reg(0), base, STORES[mn], 0b0100011)
    if mn in BRANCHES:
        need(3); off = parse_imm(ops[2], labels, ln, pc, rel=True)
        check_range(off, -4096, 4094, "branch offset", ln)
        if off & 1:
            raise AsmError(f"line {ln}: odd branch offset")
        return enc_b(off, reg(1), reg(0), BRANCHES[mn], 0b1100011)
    if mn == "jal":
        need(2); off = parse_imm(ops[1], labels, ln, pc, rel=True)
        check_range(off, -(1 << 20), (1 << 20) - 2, "jump offset", ln)
        return enc_j(off, reg(0), 0b1101111)
    if mn == "jalr":
        if len(ops) == 2:
            off, base = parse_mem(ops[1], labels, ln)
        elif len(ops) == 3:
            base, off = reg(1), parse_imm(ops[2], labels, ln)
        else:
            raise AsmError(f"line {ln}: bad jalr operands")
        check_range(off, -2048, 2047, "offset", ln)
        return enc_i(off, base, 0, reg(0), 0b1100111)
    if mn in ("lui", "auipc"):
        need(2); v = parse_imm(ops[1], labels, ln)
        check_range(v, -(1 << 19), (1 << 20) - 1, "20-bit immediate", ln)
        return enc_u(v, reg(0), 0b0110111 if mn == "lui" else 0b0010111)
    if mn == "fence":
        return 0x0FF0000F
    if mn == "ecall":
        return 0x00000073
    if mn == "ebreak":
        return 0x00100073
    raise AsmError(f"line {ln}: unknown instruction '{mn}'")


# ----------------------------------------------------------------------------
# reference ISS  (decodes the machine words itself, independent of the assembler)
# ----------------------------------------------------------------------------
def sext(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v & (1 << (bits - 1)) else v


def run_iss(words, max_steps=2_000_000):
    regs = [0] * 32
    mem = bytearray(MEM_WORDS * 4)
    pc = 0
    count = 0
    trap = False
    amask = MEM_WORDS * 4 - 1

    def rd_mem(addr, n):
        a = addr & amask
        return int.from_bytes(mem[a:a + n], "little")

    def wr_mem(addr, n, v):
        a = addr & amask
        mem[a:a + n] = (v & ((1 << (8 * n)) - 1)).to_bytes(n, "little")

    while True:
        if count >= max_steps:
            raise RuntimeError("ISS: step limit reached (infinite loop?)")
        idx = (pc >> 2) & (MEM_WORDS - 1)
        ir = words[idx] if idx < len(words) else 0
        count += 1
        op = ir & 0x7F
        rd = (ir >> 7) & 31
        f3 = (ir >> 12) & 7
        rs1 = (ir >> 15) & 31
        rs2 = (ir >> 20) & 31
        f7 = (ir >> 25) & 0x7F
        a, b = regs[rs1], regs[rs2]
        sa, sb = sext(a, 32), sext(b, 32)
        imm_i = sext(ir >> 20, 12)
        imm_s = sext(((ir >> 25) << 5) | ((ir >> 7) & 31), 12)
        imm_b = sext((((ir >> 31) & 1) << 12) | (((ir >> 7) & 1) << 11)
                     | (((ir >> 25) & 0x3F) << 5) | (((ir >> 8) & 0xF) << 1), 13)
        imm_u = ir & 0xFFFFF000
        imm_j = sext((((ir >> 31) & 1) << 20) | (((ir >> 12) & 0xFF) << 12)
                     | (((ir >> 20) & 1) << 11) | (((ir >> 21) & 0x3FF) << 1), 21)

        wb = None
        npc = (pc + 4) & MASK
        illegal = False

        if op == 0b0110111:                     # LUI
            wb = imm_u
        elif op == 0b0010111:                   # AUIPC
            wb = (pc + imm_u) & MASK
        elif op == 0b1101111:                   # JAL
            wb = (pc + 4) & MASK
            npc = (pc + imm_j) & MASK
        elif op == 0b1100111:                   # JALR
            if f3 != 0:
                illegal = True
            else:
                wb = (pc + 4) & MASK
                npc = ((a + imm_i) & MASK) & ~1
        elif op == 0b1100011:                   # BRANCH
            cond = {0: a == b, 1: a != b, 4: sa < sb, 5: sa >= sb, 6: a < b, 7: a >= b}.get(f3)
            if cond is None:
                illegal = True
            elif cond:
                npc = (pc + imm_b) & MASK
        elif op == 0b0000011:                   # LOAD
            addr = (a + imm_i) & MASK
            size = {0: 1, 1: 2, 2: 4, 4: 1, 5: 2}.get(f3)
            if size is None:
                illegal = True
            elif addr % size:
                illegal = True                  # misaligned -> trap
            else:
                v = rd_mem(addr, size)
                if f3 in (0, 1):
                    v = sext(v, 8 * size) & MASK
                wb = v
        elif op == 0b0100011:                   # STORE
            addr = (a + imm_s) & MASK
            size = {0: 1, 1: 2, 2: 4}.get(f3)
            if size is None or addr % size:
                illegal = True
            else:
                store = (addr, size, b)
        elif op == 0b0010011:                   # OP-IMM
            sh = (ir >> 20) & 31
            if f3 == 0:   wb = (a + imm_i) & MASK
            elif f3 == 2: wb = int(sa < imm_i)
            elif f3 == 3: wb = int(a < (imm_i & MASK))
            elif f3 == 4: wb = (a ^ imm_i) & MASK
            elif f3 == 6: wb = (a | imm_i) & MASK
            elif f3 == 7: wb = (a & imm_i) & MASK
            elif f3 == 1:
                if f7 != 0: illegal = True
                else: wb = (a << sh) & MASK
            elif f3 == 5:
                if f7 == 0:      wb = a >> sh
                elif f7 == 0x20: wb = (sa >> sh) & MASK
                else:            illegal = True
        elif op == 0b0110011:                   # OP
            sh = b & 31
            if f3 == 0:
                if f7 == 0:      wb = (a + b) & MASK
                elif f7 == 0x20: wb = (a - b) & MASK
                else:            illegal = True
            elif f3 == 5:
                if f7 == 0:      wb = a >> sh
                elif f7 == 0x20: wb = (sa >> sh) & MASK
                else:            illegal = True
            elif f7 != 0:
                illegal = True
            elif f3 == 1: wb = (a << sh) & MASK
            elif f3 == 2: wb = int(sa < sb)
            elif f3 == 3: wb = int(a < b)
            elif f3 == 4: wb = a ^ b
            elif f3 == 6: wb = a | b
            elif f3 == 7: wb = a & b
        elif op == 0b0001111:                   # FENCE
            pass
        elif op == 0b1110011:                   # SYSTEM
            if f3 == 0:
                break                           # ECALL / EBREAK: halt, PC stays
            illegal = True
        else:
            illegal = True

        # misaligned jump / taken-branch target
        # (npc is pc+4, always aligned, for every non-jumping instruction)
        if not illegal and (npc & 2):
            illegal = True
        if illegal:
            trap = True
            break

        if op == 0b0100011:
            wr_mem(*store[:2], store[2])
        if wb is not None and rd != 0:
            regs[rd] = wb & MASK
        pc = npc

    return regs, mem, count, trap, pc


def write_outputs(words, hexpath, exppath):
    with open(hexpath, "w") as f:
        for w in words:
            f.write(f"{w:08x}\n")
    if exppath:
        regs, mem, count, trap, pc = run_iss(words)
        with open(exppath, "w") as f:
            for r in regs:
                f.write(f"{r:08x}\n")
            for i in range(DCHK):
                f.write(f"{int.from_bytes(mem[4*i:4*i+4], 'little'):08x}\n")
            f.write(f"{count:08x}\n{int(trap):08x}\n{pc:08x}\n")
        return regs, mem, count, trap, pc
    return None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("source")
    ap.add_argument("-o", "--out", required=True, help="output .hex file")
    ap.add_argument("--exp", help="output golden .exp file (runs the reference ISS)")
    ap.add_argument("-v", "--verbose", action="store_true", help="print final register state")
    args = ap.parse_args()

    try:
        with open(args.source) as f:
            words, labels = assemble(f.read())
        res = write_outputs(words, args.out, args.exp)
    except AsmError as e:
        sys.exit(f"assembler error: {e}")

    print(f"{args.source}: {len(words)} words -> {args.out}")
    if res:
        regs, mem, count, trap, pc = res
        print(f"  ISS: {count} instructions, {'TRAP' if trap else 'halt'} at pc=0x{pc:08x}")
        if args.verbose:
            for i in range(0, 32, 4):
                print("  " + "  ".join(f"x{j:<2}={regs[j]:08x}" for j in range(i, i + 4)))


if __name__ == "__main__":
    main()
