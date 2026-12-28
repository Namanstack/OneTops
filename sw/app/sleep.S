# =============================================================================
# sleep.S -- PMU test firmware for tb/tb_top_sleep.v (runs from IMEM).
# Build: python3 ../boot/rvasm.py sleep.S sleep.hex --base 0x10000
#
# DMEM mailbox:  0 boots   4 command (PMU_CTRL value, 0 = none)   8 heartbeat
#               12 PMU_STATUS after the last wake   16 completed sleeps
#               20 WT_CTRL value to use
# =============================================================================
    lui   s1, 0x40000               # APB
    lui   s3, 0x20000               # DMEM
    lw    t0, 0(s3)
    addi  t0, t0, 1
    sw    t0, 0(s3)
    li    t0, 40
    sw    t0, 0x308(s1)             # WT_PERIOD
loop:
    lw    t0, 8(s3)
    addi  t0, t0, 1
    sw    t0, 8(s3)
    lw    s2, 4(s3)
    beq   s2, zero, loop
    sw    zero, 4(s3)
    lw    t0, 20(s3)
    sw    t0, 0x300(s1)             # WT_CTRL
    li    t0, 7
    sw    t0, 0x030(s1)             # clear old wake events
    li    t0, 0x1F00
    sw    t0, 0x008(s1)             # clear flags, WOKE included
    sw    s2, 0x004(s1)             # sleep
wait:
    lw    t0, 0x008(s1)
    srli  t1, t0, 11
    andi  t1, t1, 1
    beq   t1, zero, wait
    lw    t0, 0x028(s1)
    slli  t0, t0, 4
    sw    t0, 12(s3)
    lw    t0, 16(s3)
    addi  t0, t0, 1
    sw    t0, 16(s3)
    j     loop
