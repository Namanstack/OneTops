# PowerGuard-V PMU register map — v0.3 (proposed)
28 December 2026. **New PMU-local map** based on the supplied review and the original RTL/specification. The original chip register-map sheet is not in the archive or the available project documents. Architecture Definition v0.1, section H (p. 15), explicitly leaves addresses and fields TBD; section D (p. 11) leaves timeout defaults TBD. Confirm these choices with the chip/firmware team before integration. All numeric addresses here are offsets from the PMU APB base (base address not supplied).

## Address map (32-bit words)

| Offset | Name | Implemented fields | Access | Reset/default |
|---|---|---|---|---|
| 0x00 | PMU_CTRL | [0] AUTO_IDLE_EN | RW, locked | 0 |
| 0x04 | PMU_SLEEP_REQ | [0] REQ, [2:1] CLASS (01 IDLE, 10 SLEEP, 11 DEEP) | WO pulse | reads 0 |
| 0x08 | PMU_STATUS | see status table | RO + W1C | live state WAKE; sticky bits 0 |
| 0x0C | PMU_IDLE_LIMIT | [23:0] consecutive idle AON cycles | RW, locked | 256 |
| 0x10 | PMU_WAKE_MIN | [23:0] minimum wake-attempt cycles | RW, locked | 150 |
| 0x14 | PMU_WAKE_MAX | [23:0] maximum wake-attempt cycles | RW, locked | 600 |
| 0x18 | PMU_WAKE_LAT | [23:0] maximum successful attempt latency observed | RO | 0 |
| 0x1C | PMU_RETRY | [1:0] total attempts, [11:8] failed-wake limit | RW, locked | 0x00000303 |
| 0x20 | PMU_ENTER_TMO | [23:0] entry timeout cycles | RW, locked | 64 |
| 0x24 | PMU_MODE | [1:0] current class, [2] HOLD, [3] sleep_req, [4] halt_req, [5] cpu_en, [6] mem_en, [7] per_en | RO | live (mem/per enabled, halt asserted) |
| 0x28 | PMU_WAKE_CAUSE | [2:0] last completed wake cause: timer, ext, WDT | RO | 0 |
| 0x2C | PMU_RETRY_GAP | [23:0] cycles between wake attempts | RW, locked | 4 |
| 0x30 | PMU_WAKE_PEND | [2:0] pending events: timer, ext, WDT | W1C | 0 |

Offsets 0x00–0x18 follow the review's described address slots. The precise allocation from 0x1C onward, bit positions, and reset defaults are new design choices, not recovered values from the missing sheet. The original defaults of 64/150/4 cycles, 3 attempts and failure limit 3 are retained where applicable. The default widths TW=24 and FW=4 define the map above. Parameterized variants support 2 <= TW <= 24 and 2 <= FW <= 16; field widths follow parameters. AON cycle duration is set by the chip clock.

## PMU_STATUS (0x08)

| Bits | Field | Access | Definition |
|---|---|---|---|
| 2:0 | STATE | RO | 0 ACTIVE, 1 IDLE, 2 SLEEP/DEEP, 3 WAKE, 4 ENTERING, 5 RETRY_GAP, 6 RESET_REQ, 7 LOCKED |
| 3 | LOWV | RO | low-voltage sleep condition |
| 4 | LOCKED | RO | permanent lockout until AON reset |
| 5 | CPU_QUIESCED | RO | qualified core drain acknowledgement |
| 6 | UART_IDLE | RO | synchronized UART idle |
| 7 | SLEEP_ACK | RO | watchdog sleep acknowledgement |
| 8 | ENTRY_ABORT | W1C | sleep-entry timeout (normal cancellation or low-voltage reset escalation) |
| 9 | WAKE_FAIL | W1C | entire wake sequence failed |
| 10 | FORCED_STOP | W1C | low-voltage reset escalation stopped clocks only after reset acknowledgement |
| 11 | WOKE | W1C | returned to ACTIVE (including boot or entry cancellation) |
| 12 | RES_READY | RO | reset/clock controller reports ready |
| 13 | SYS_RST_ACTIVE | RO | system reset in progress |
| 14 | WARN | RO | qualified low-voltage warning (warn_sync & bod_ready) |
| 15 | CPU_IDLE | RO | synchronized independent idle indication |
| 19:16 | FAIL_CNT | RO | POR-domain failed-wake count |
| 31:20 | reserved | RO | zero |

For MODE, DEEP and HOLD share the 2-bit class code 11 to preserve the original physical class width; HOLD is separately indicated by bit 2 and the new sleep_hold port (only asserted for supply hold or LOCKED).

## Bus and lock rules

- APB3, 32-bit aligned accesses, AON domain, zero wait states. A bridge must reject partial accesses; no PSTRB exists here.
- Every unmapped/misaligned access, write to a fully RO register, request with REQ=1 and CLASS=00, or locked configuration write asserts PSLVERR and has no write side effect. Reserved write bits and writes to RO status bits are ignored.
- aon_lock at pmu_top/power_top is the AON_WR_LOCK signal supplied by the chip (mapped internally to pmu_regs.cfg_lock). It protects CTRL and all timing/retry configuration, including AUTO_IDLE_EN. SLEEP_REQ and W1C flags remain available while locked. Requests outside ACTIVE are ignored; a request in ACTIVE can wait for stale quiesced to clear.
- Configuration is stored immediately on a valid write, then copied to active configuration on an ACTIVE edge. In-flight sleeps/wakes use their original settings. Software should configure before requesting sleep, not during an entry in progress.
- W1C: only a written 1 clears the indicated sticky flag or pending event. Same-cycle new events win.
- Learned latency and configuration survive system-only reset; AON reset clears them. FAIL_CNT is externally owned.
- Timers clamp zero to at least one cycle; wake min also respects the integration floor (2 cycles bare PMU; SYS_STRETCH+8 in power_top). Effective max >= effective min even for invalid programmed values. Readback returns programmed values, not clamped ones. Attempts 0 -> 1; failure limit clamps to 1..2^FW-2.
- Initial wake timeout = clamp(ceil(3 * WAKE_LAT / 2), effective min, effective max). If no learned sample exists, use effective min. Retry n uses min(effective max, initial_timeout * 2^n). Ready wins on the final allowed cycle. Learning takes the maximum successful individual attempt elapsed time (including boot); failed attempts do not change the learned maximum.

## Firmware sequence

Disable auto-idle, disarm/service old wake sources, then clear old WOKE (0x08 bit 11) and stale pending events (0x30) **before arming a new wake source**. Arm the wake source, then write (CLASS << 1) | 1 to 0x04 without clearing any wake or status bits. Use MMIO ordering fences as appropriate. The reference assembly separates pgv_pmu_prepare_sleep from pgv_pmu_sleep so the caller arms the actual timer/source between them. After the CPU resumes, check status and wake cause. An event arriving after the clear is retained, and can cancel the request. Status WOKE means return to ACTIVE, not proof a low-power state was reached; inspect ENTRY_ABORT/WAKE_FAIL and cause. Software must coordinate with system reset and timeout policies.

The legacy register ABI is deliberately incompatible: old 0x00 request becomes 0x04, old 0x04 status becomes 0x08, old 0x08 pending becomes 0x30, old entry 0x0C becomes 0x20, old combined wake/gap 0x10 splits into 0x10 and 0x2C, old retry 0x14 becomes 0x1C.

## Differences inside this chip (`rtl/aon/pgv_pmu.v`)

- APB base is `0x4000_0000`.
- SYS owns the lockout. The state machine never enters LOCKED (state 7) by itself; STATUS[4] also shows the SYS lockout.
- `cpu_idle` is tied to 0 because the core has no such output. Keep `AUTO_IDLE_EN` = 0.
- Effective minimum wake timeout is `RST_STRETCH + 8` clk_aon cycles.
- After each return to ACTIVE the PMU waits 12 clk_aon cycles (`T_SETTLE`) before a new sleep entry.
- Not available: wake-source enables and `BOD_SLEEP_EN` (both were in the previous PMU at 0x18).
