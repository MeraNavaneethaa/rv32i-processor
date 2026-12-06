# trap.s : illegal instruction -> core traps, PC stays on the faulting word
    li    x1, 1
    li    x2, 2
    add   x3, x1, x2
    .word 0x00000000         # illegal instruction (PC = 0x0C)
    li    x4, 99             # must never execute
    ecall
