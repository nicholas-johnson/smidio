// x0 = destination, x1 = colour ramp, w2 = seven vertical bits
.globl _column
.p2align 2
_column:
    mov w3, #7
1:  mov w4, #4
2:  ldr w5, [x1], #4
    tbz w2, #0, 3f
    str w5, [x0]
3:  add x0, x0, #1920
    subs w4, w4, #1
    b.ne 2b
    lsr w2, w2, #1
    subs w3, w3, #1
    b.ne 1b
    ret
