# =============================================================================
# boot.S -- PowerGuard-V Boot ROM: UART program loader (runs at 0x0000_0000)
#
# Build:  python3 rvasm.py boot.S boot.hex --words 128
#    (or: riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -nostdlib boot.S ...)
#
# What it does:
#   1. SYS_BOOT.VALID = 1 (IMEM already holds a program, e.g. after a WDT or
#      software reset)  ->  jump straight to IMEM 0x0001_0000.
#   2. Otherwise load a program over the UART (8N1, reset baud rate):
#        chip -> host : 'P'                      ready for a program
#        host -> chip : N        (4 bytes, LE)   number of 32-bit words, 1..2048
#        host -> chip : N words  (4 bytes each, LE)
#        host -> chip : checksum (4 bytes, LE)   32-bit sum of all words
#        chip -> host : 'K' = OK, then runs it   |  'E' = bad N / checksum, back to 'P'
#   3. On 'K': SYS_BOOT.VALID = 1, kick the watchdog, jump to 0x0001_0000.
#
# The watchdog is kicked once after N arrives, so a full 8 KB load must take
# less than one WDT period (about 1 s at 32 kHz with reset settings).
# =============================================================================
#   s0 = UART base 0x4000_1000      s1 = APB base 0x4000_0000
#   a0 = IMEM base 0x0001_0000      a1 = N   a2 = checksum   a3 = word   a4 = byte
#   a5 = count   a6 = pointer       t0..t2 = temps   ra = putc/getc link   gp = get32 link

start:
    lui   s0, 0x40001               # UART
    lui   s1, 0x40000               # APB (AON registers)
    lui   a0, 0x10                  # IMEM 0x0001_0000
    lw    t0, 0x408(s1)             # SYS_BOOT
    andi  t0, t0, 1
    bne   t0, zero, run             # program already in IMEM

prompt:
    li    a4, 'P'
    jal   ra, putc
    jal   gp, get32                 # N
    mv    a1, a3
    beq   a1, zero, bad
    li    t1, 2049
    bgeu  a1, t1, bad               # more than 8 KB
    li    t0, 0xA5A55A5A            # WDT kick key
    sw    t0, 0x100(s1)
    li    a2, 0                     # checksum
    mv    a6, a0                    # write pointer
    li    a5, 0                     # words received
words:
    bge   a5, a1, words_done
    jal   gp, get32
    sw    a3, 0(a6)
    add   a2, a2, a3
    addi  a6, a6, 4
    addi  a5, a5, 1
    j     words
words_done:
    jal   gp, get32                 # checksum from host
    bne   a3, a2, bad
    li    a4, 'K'
    jal   ra, putc
    li    t0, 1
    sw    t0, 0x408(s1)             # SYS_BOOT.VALID = 1
    li    t0, 0xA5A55A5A
    sw    t0, 0x100(s1)             # kick WDT once more
run:
    jalr  zero, 0(a0)               # go to IMEM

bad:
    li    a4, 'E'
    jal   ra, putc
    j     prompt

# ---- putc: send a4 (waits while TX_BUSY) ----
putc:
    lw    t0, 4(s0)                 # UART_STATUS
    andi  t0, t0, 1                 # TX_BUSY
    bne   t0, zero, putc
    sw    a4, 0(s0)                 # UART_DATA
    ret

# ---- getc: a4 = next received byte (waits for RX_VALID) ----
getc:
    lw    t0, 4(s0)
    andi  t0, t0, 2                 # RX_VALID
    beq   t0, zero, getc
    lw    a4, 0(s0)                 # UART_DATA (read clears RX_VALID)
    andi  a4, a4, 0xFF
    ret

# ---- get32: a3 = 4 bytes, little endian (link in gp) ----
get32:
    li    a3, 0
    li    t2, 0                     # shift 0, 8, 16, 24
g32_loop:
    jal   ra, getc
    sll   a4, a4, t2
    or    a3, a3, a4
    addi  t2, t2, 8
    li    t1, 32
    blt   t2, t1, g32_loop
    jalr  zero, 0(gp)
