# sort.s : bubble sort of 8 signed words at 0x40 (ascending)
    li    x1, 0x40           # array base
    li    x2, 34
    sw    x2, 0(x1)
    li    x2, -5
    sw    x2, 4(x1)
    li    x2, 12
    sw    x2, 8(x1)
    li    x2, 0
    sw    x2, 12(x1)
    li    x2, 99
    sw    x2, 16(x1)
    li    x2, -77
    sw    x2, 20(x1)
    li    x2, 8
    sw    x2, 24(x1)
    li    x2, 12
    sw    x2, 28(x1)

    li    x3, 8              # n
outer:
    li    x4, 0              # swapped = 0
    li    x5, 0              # i = 0
    addi  x6, x3, -1         # n-1
inner:
    slli  x7, x5, 2
    add   x7, x7, x1         # &a[i]
    lw    x8, 0(x7)
    lw    x9, 4(x7)
    ble   x8, x9, noswap     # signed compare
    sw    x9, 0(x7)
    sw    x8, 4(x7)
    li    x4, 1
noswap:
    addi  x5, x5, 1
    blt   x5, x6, inner
    bnez  x4, outer
    ecall
