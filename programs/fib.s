# fib.s : first 16 Fibonacci numbers -> data memory words 0..15; x10 = fib(10) = 55
    li    x1, 0              # fib(n)
    li    x2, 1              # fib(n+1)
    li    x3, 0              # store pointer
    li    x4, 64             # end pointer (16 words)
loop:
    sw    x1, 0(x3)
    add   x5, x1, x2
    mv    x1, x2
    mv    x2, x5
    addi  x3, x3, 4
    blt   x3, x4, loop
    lw    x10, 40(x0)        # fib(10)
    ecall
