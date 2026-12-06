# trap_misaligned.s : misaligned LW traps and must not write the register file
    li    x1, 0x101
    li    x2, 7
    sw    x2, 0(x0)          # fine
    lw    x3, 0(x1)          # address 0x101 -> misaligned word load -> trap
    li    x4, 99             # must never execute
    ecall
