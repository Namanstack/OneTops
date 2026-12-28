# PowerGuard-V RTL

RV32I SoC with a safety and observability fabric (PMU, windowed WDT, brown-out detector, reset controller).
Spec: **PowerGuard-V Architecture v1.2** (7 Dec 2026). RTL freeze target: **31 Dec 2026**.

## Quick start

```
cd sim
sh run_smoke.sh        # Linux / Git Bash
run_smoke.bat          # Windows cmd
gtkwave tb_top_smoke.vcd
```

Expected last line: `RESULT: PASS`. Needs Icarus Verilog 11+ and GTKWave.

## Folder layout

| Folder | Contents |
| --- | --- |
| `rtl/include/` | `pgv_defines.vh`: memory map, states, keys, widths (shared by all) |
| `rtl/lib/` | 2-FF synchronizer, clock gate |
| `rtl/clkrst/` | Clock control (3 ICGs), reset controller |
| `rtl/aon/` | PMU, WDT, wake timer, BOD, SYS registers, APB decoder |
| `rtl/core/` | RV32I 3-stage core: `pgv_core.v` (top) + `rv32i_*` submodules |
| `rtl/mem/` | Boot ROM, IMEM, DMEM models |
| `rtl/bus/` | Instruction/data bus decoder, APB bridge |
| `rtl/periph/` | UART |
| `rtl/pgv_top.v` | Chip top: every block wired |
| `tb/` | Testbenches: one per block + `tb_top_smoke.v` (whole chip) + `tb_template.v` |
| `sim/` | `files.f` file list + run scripts |
| `sw/boot/` | Boot ROM program and `boot.hex` |
| `formal/` | SymbiYosys `.sby` files |

## Block status

✅ done and tested · 🟡 works, needs finishing · ❌ stub (empty, to write)

| Block | File | Status | Test |
| --- | --- | --- | --- |
| RISC-V core | `core/pgv_core.v` + `core/rv32i_*` | ✅ COMPLETE v1 | `run_core` (31/31) |
| Brown-out detector | `aon/bod_digital.v` | ✅ COMPLETE v1 | `run_bod` (22/22) |
| BOD registers | `aon/pgv_bod_apb.v` | ✅ COMPLETE v1 (confirm offsets vs sheet) | `run_bod_apb` (21/21) |
| Bus + memories | `bus/pgv_bus.v`, `mem/pgv_mems.v` | ✅ COMPLETE v1 (sim models) | `run_smoke` |
| APB decoder | `aon/pgv_apb_decode.v` | ✅ COMPLETE | `run_smoke` |
| Reset controller | `clkrst/pgv_reset_ctrl.v` | ✅ COMPLETE v1 | `run_reset_ctrl` (22/22) |
| SYS registers | `aon/pgv_sys.v` | ✅ COMPLETE v1 (confirm offsets vs sheet) | `run_sys` (34/34) |
| Watchdog | `aon/pgv_wdt.v` | ❌ STUB (tested version ready, upload pending) | — |
| PMU | `aon/pgv_pmu.v` + `aon/pmu/*.sv` | 🟡 v0.3 works, learned wake timeout included. **New register offsets** (`docs/pmu_register_map.md`), needs team review | `run_pmu` (74/74), `run_top_sleep` (36/36), `formal/pmu*.sby` |
| Wake timer | `aon/pgv_wake_timer.v` | ✅ COMPLETE v1 | `run_wake_timer` (18/18) |
| APB bridge | `bus/pgv_apb_bridge.v` | ✅ COMPLETE v1 | `run_apb_bridge` (4 clock ratios × 17) |
| UART | `periph/pgv_uart.v` | ✅ COMPLETE v1 | `run_uart` (23/23) |
| Boot program | `sw/boot/boot.S` → `boot.hex` | ✅ COMPLETE v1: UART loader | `run_top_boot` (14/14) |

Each stub's header has the TODO checklist taken from v1.2.

## How to run the tests

From the `sim/` folder (Windows: `run_xxx.bat`, Linux/Git Bash: `sh run_xxx.sh`):

| Script | Tests | Last line must be |
| --- | --- | --- |
| `run_smoke` | Whole chip starts up, resets work | `RESULT: PASS` |
| `run_top_boot` | **Whole chip boots**: boot ROM loads a program over UART, it runs | `RESULT: PASS` |
| `run_top_sleep` | **Whole chip sleeps and wakes** under firmware: resets, low voltage, lockout | `RESULT: PASS` |
| `run_pmu` | PMU states, registers, failures | `RESULT: PASS` |
| `run_core` | RISC-V core with real bus + memories | `RESULT: PASS` |
| `run_bod` | Brown-out detector | `RESULT: PASS` |
| `run_bod_apb` | BOD registers | `RESULT: PASS` |
| `run_wake_timer` | Wake timer + prescaler | `RESULT: PASS` |
| `run_uart` | UART TX / RX / errors / loopback | `RESULT: PASS` |
| `run_apb_bridge` | Core ↔ AON bridge at 4 clock ratios | `RESULT: PASS` (4 times) |
| `run_reset_ctrl` | Reset controller: every source | `RESULT: PASS` |
| `run_sys` | SYS registers, POR-only flops, lockout | `RESULT: PASS` |

Extra (needs Python 3): `tb/core_random/run_random.sh 50` runs 50 random programs on the core.

## Boot program (`sw/boot/`)

`boot.S` is a UART program loader. Build: `python3 rvasm.py boot.S boot.hex --words 128` (no RISC-V toolchain needed; `rvasm.py` is a tiny RV32I assembler).

- `SYS_BOOT.VALID = 1` (IMEM already loaded, e.g. after a WDT / software reset) → jump to IMEM `0x0001_0000`.
- Otherwise: chip sends `P` → host sends N (4 bytes LE), N words, checksum (sum of words) → chip answers `K` and runs the program, or `E` and asks again.
- `sw/app/hello.S` is the test program used by `run_top_boot`.

## Bus protocol (core team: confirm)

- **IBUS:** address in cycle N, data (`ibus_rvalid`) in cycle N+1. It never stalls.
- **DBUS:** the core holds `req/we/be/addr/wdata` until `ready=1`. `rdata`/`err` are valid in that same cycle. Memories take 1 cycle; the APB bridge and UART take longer.
- `err=1` means a bus error, so the core goes to FAULT_HALT with cause `100`.

## Team rules

1. **Ports are frozen.** Change a port only after a team review, and update `pgv_top.v` in the same commit.
2. **One branch per block** (`pmu`, `wdt`, `core` …). Never edit someone else's file. **Delete the branch after it is merged.**
3. **Merge to `main` only when:**
    - your block testbench prints `RESULT: PASS`;
    - `sim/run_smoke.sh` still prints `RESULT: PASS`;
    - Icarus with `-Wall` gives no new warnings.
4. Constants live only in `pgv_defines.vh`. No magic numbers.
5. Every flop has an explicit async reset. Pick the right one: `rst_por_n`, `rst_aon_n` or `rst_sys_n`.
6. Any signal crossing `clk_aon` ↔ `clk_main` goes through `pgv_sync2` (1 bit) or the bridge (buses).
7. Use small timer widths for formal and fast sims: `+define+PGV_SMALL_TIMERS`.
