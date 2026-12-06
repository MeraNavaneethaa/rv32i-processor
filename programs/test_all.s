# ===========================================================================
# test_all.s : exercises every RV32I instruction once (ALU, shifts, LUI/AUIPC,
#              loads/stores of every width, all 6 branches, JAL/JALR, loop).
# Results are stored in data memory so the testbench can compare them.
# Ends with ECALL (halt).  x30 = 0x600D on success, 0xBAD if a branch misfired.
# ===========================================================================

    # ---------------- register-register ALU ----------------
    li    x1, 10
    li    x2, -3
    add   x3,  x1, x2          # 7
    sub   x4,  x1, x2          # 13
    and   x5,  x1, x2          # 8
    or    x6,  x1, x2          # 0xFFFFFFFF
    xor   x7,  x1, x2          # 0xFFFFFFF7
    slt   x8,  x2, x1          # 1   (signed:   -3 < 10)
    sltu  x9,  x2, x1          # 0   (unsigned: 0xFFFFFFFD > 10)
    sll   x10, x1, x3          # 10 << 7  = 1280
    srl   x11, x2, x3          # 0x01FFFFFF
    sra   x12, x2, x3          # 0xFFFFFFFF

    # ---------------- immediate ALU ----------------
    addi  x13, x1, -20         # -10
    slti  x14, x2, -2          # 1
    sltiu x15, x2, -2          # 1
    xori  x16, x1, 0x55        # 0x5F
    ori   x17, x1, 0x70        # 0x7A
    andi  x18, x1, 6           # 2
    slli  x19, x1, 4           # 160
    srli  x20, x2, 28          # 0xF
    srai  x21, x2, 28          # 0xFFFFFFFF

    # ---------------- upper immediates ----------------
    lui   x22, 0x12345         # 0x12345000
    auipc x23, 1               # PC + 0x1000
    li    x24, 0xDEADBEEF      # lui + addi

    # ---------------- loads / stores ----------------
    li    x25, 0x100
    sw    x24, 0(x25)          # [0x100] = 0xDEADBEEF
    lw    x26, 0(x25)          # 0xDEADBEEF
    lb    x27, 0(x25)          # 0xFFFFFFEF  (sign-extended)
    lbu   x28, 1(x25)          # 0x000000BE
    lh    x29, 2(x25)          # 0xFFFFDEAD  (sign-extended)
    lhu   x30, 2(x25)          # 0x0000DEAD
    sb    x1,  4(x25)          # byte 0x0A at 0x104
    sh    x2,  6(x25)          # half 0xFFFD at 0x106
    lw    x31, 4(x25)          # 0xFFFD000A

    # ---------------- save x1..x31 as a signature at 0x004.. ----------------
    sw x1,   4(x0)
    sw x2,   8(x0)
    sw x3,  12(x0)
    sw x4,  16(x0)
    sw x5,  20(x0)
    sw x6,  24(x0)
    sw x7,  28(x0)
    sw x8,  32(x0)
    sw x9,  36(x0)
    sw x10, 40(x0)
    sw x11, 44(x0)
    sw x12, 48(x0)
    sw x13, 52(x0)
    sw x14, 56(x0)
    sw x15, 60(x0)
    sw x16, 64(x0)
    sw x17, 68(x0)
    sw x18, 72(x0)
    sw x19, 76(x0)
    sw x20, 80(x0)
    sw x21, 84(x0)
    sw x22, 88(x0)
    sw x23, 92(x0)
    sw x24, 96(x0)
    sw x25, 100(x0)
    sw x26, 104(x0)
    sw x27, 108(x0)
    sw x28, 112(x0)
    sw x29, 116(x0)
    sw x30, 120(x0)
    sw x31, 124(x0)

    # ---------------- branches (every flavour, taken and not taken) ----------
    li    x1, 5
    li    x2, 5
    li    x3, -1
    li    x4, 0
    beq   x1, x2, t1           # taken
    j     fail
t1: addi  x4, x4, 1
    bne   x1, x2, fail         # not taken
    addi  x4, x4, 2
    blt   x3, x1, t2           # taken   (signed -1 < 5)
    j     fail
t2: bge   x1, x3, t3           # taken   (signed 5 >= -1)
    j     fail
t3: bltu  x1, x3, t4           # taken   (unsigned 5 < 0xFFFFFFFF)
    j     fail
t4: bgeu  x3, x1, t5           # taken
    j     fail
t5: bltu  x3, x1, fail         # not taken
    bge   x3, x1, fail         # not taken
    addi  x4, x4, 4            # x4 = 7
    beq   x1, x3, fail         # not taken
    blt   x1, x1, fail         # not taken (equal)
    bge   x1, x1, t6           # taken     (equal)
    j     fail
t6: bgeu  x1, x1, t7           # taken     (equal)
    j     fail
t7:

    # ---------------- JAL / JALR ----------------
    jal   x5, sub1             # x5 = address of the addi below
    addi  x6, x6, 1            # runs after return: x6 = 42
    j     jdone
sub1:
    li    x6, 41
    jalr  x0, 0(x5)            # return
jdone:
    auipc x8, 0                # x8 = A
    addi  x8, x8, 13           # A + 13  (bit 0 set on purpose)
    jalr  x9, 0(x8)            # target = (A+13) & ~1 = A+12 ; x9 = A+12
    nop                        # <- A+12

    # ---------------- loop: sum 1..10 ----------------
    li    x10, 0
    li    x11, 1
    li    x12, 11
loop:
    add   x10, x10, x11
    addi  x11, x11, 1
    bne   x11, x12, loop       # backward branch, x10 = 55

    # ---------------- x0 must stay zero ----------------
    addi  x13, x0, 99
    addi  x0, x0, 5            # write to x0 is ignored
    lui   x0, 0x1
    add   x13, x0, x0          # x13 = 0

    # ---------------- save results at 0xA0.. ----------------
    sw    x4,  160(x0)         # 7
    sw    x6,  164(x0)         # 42
    sw    x5,  168(x0)         # JAL link
    sw    x9,  172(x0)         # JALR link
    sw    x10, 176(x0)         # 55
    sw    x13, 180(x0)         # 0
    fence
    j     pass

fail:
    li    x30, 0xBAD
    ecall
pass:
    li    x30, 0x600D
    ecall
