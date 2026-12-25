# =============================================================================
# hello.S -- test program loaded into IMEM (0x0001_0000) by the boot ROM.
# Used by tb/tb_top_boot.v. Build: python3 ../boot/rvasm.py hello.S hello.hex --base 0x10000
#
# Prints:  'H' 'I'  RST_CAUSE+'0'  BOD_STATUS[2:0]+'0'  '!'   (or 'F' if DMEM fails)
# Then, the first time only (no SW bit in RST_CAUSE), it does a software reset.
# The boot ROM then sees SYS_BOOT.VALID = 1 and jumps straight back here.
# =============================================================================
    lui   s0, 0x40001               # UART
    lui   s1, 0x40000               # APB
    li    a4, 'H'
    jal   ra, putc
    li    a4, 'I'
    jal   ra, putc
    lw    s2, 0x400(s1)             # SYS RST_CAUSE
    andi  s2, s2, 0x1F
    addi  a4, s2, '0'
    jal   ra, putc
    lw    t0, 0x208(s1)             # BOD_STATUS
    andi  t0, t0, 7
    addi  a4, t0, '0'
    jal   ra, putc
    lui   t1, 0x20000               # DMEM test
    li    t0, 0x1234
    sw    t0, 0(t1)
    lw    t2, 0(t1)
    bne   t2, t0, fail
    li    a4, '!'
    jal   ra, putc
    andi  t0, s2, 0x10              # RST_CAUSE.SW already set?
    bne   t0, zero, done
wait_tx:
    lw    t0, 4(s0)                 # let '!' finish before the reset
    andi  t0, t0, 1
    bne   t0, zero, wait_tx
    li    t0, 0x52535421            # SYS_SWRST key
    sw    t0, 0x40C(s1)
done:
    j     done
fail:
    li    a4, 'F'
    jal   ra, putc
    j     done
putc:
    lw    t0, 4(s0)
    andi  t0, t0, 1
    bne   t0, zero, putc
    sw    a4, 0(s0)
    ret
