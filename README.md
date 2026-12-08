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
| `rtl/core/` | RV32I core wrapper |
| `rtl/mem/` | Boot ROM, IMEM, DMEM models |
| `rtl/bus/` | Instruction/data bus decoder, APB bridge |
| `rtl/periph/` | UART |
| `rtl/pgv_top.v` | Chip top: every block wired |
| `tb/` | Testbenches (`tb_top_smoke.v`, `tb_template.v`) |
| `sim/` | `files.f` file list + run scripts |
| `sw/boot/` | Boot ROM program and `boot.hex` |
| `formal/` | SymbiYosys `.sby` files |

## Block status and owners

| File | Owner | Status |
| --- | --- | --- |
| `aon/pgv_pmu.v` | Siddhi | STUB: write the body |
| `aon/pgv_wdt.v` | Kartik | STUB |
| `aon/pgv_wake_timer.v` | Kartik / Bharat | STUB |
| `clkrst/pgv_reset_ctrl.v` | Kartik | STARTER: works, finish TODOs + testbench |
| `aon/bod_digital.v` | Bharat | PLACEHOLDER: replace with the tested file |
| `aon/pgv_bod_apb.v` | Bharat | STARTER: check offsets, add testbench |
| `aon/pgv_sys.v` | Vijaykumar | STARTER: confirm offsets, add APB_STATUS |
| `bus/pgv_bus.v`, `mem/pgv_mems.v` | Vijaykumar | COMPLETE v1 / sim models |
| `bus/pgv_apb_bridge.v` | Sanskriti | STUB |
| `periph/pgv_uart.v` | Sanskriti | STUB |
| `aon/pgv_apb_decode.v` | Sanskriti | COMPLETE |
| `core/pgv_core.v` | Naman, Krish | STUB: plug in the existing pipeline |
| `sw/boot/boot.hex` | Sysha | PLACEHOLDER |

Each stub's header has the TODO checklist taken from v1.2.

## Bus protocol (core team: confirm)

- **IBUS:** address in cycle N, data (`ibus_rvalid`) in cycle N+1. It never stalls.
- **DBUS:** the core holds `req/we/be/addr/wdata` until `ready=1`. `rdata`/`err` are valid in that same cycle. Memories take 1 cycle; the APB bridge and UART take longer.
- `err=1` means a bus error, so the core goes to FAULT_HALT with cause `100`.

## Team rules

1. **Ports are frozen.** Change a port only after a team review, and update `pgv_top.v` in the same commit.
2. **One branch per block** (`pmu`, `wdt`, `core` …). Never edit someone else's file.
3. **Merge to `main` only when:**
    - your block testbench prints `RESULT: PASS`;
    - `sim/run_smoke.sh` still prints `RESULT: PASS`;
    - Icarus with `-Wall` gives no new warnings.
4. Constants live only in `pgv_defines.vh`. No magic numbers.
5. Every flop has an explicit async reset. Pick the right one: `rst_por_n`, `rst_aon_n` or `rst_sys_n`.
6. Any signal crossing `clk_aon` ↔ `clk_main` goes through `pgv_sync2` (1 bit) or the bridge (buses).
7. Use small timer widths for formal and fast sims: `+define+PGV_SMALL_TIMERS`.
