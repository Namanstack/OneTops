// =============================================================================
// pgv_defines.vh  --  PowerGuard-V shared constants (Architecture v1.2)
// Owner: register-map owner. Change ONLY after a team review.
// Every block includes this file:  `include "pgv_defines.vh"
// =============================================================================
`ifndef PGV_DEFINES_VH
`define PGV_DEFINES_VH

// ---------------- Memory map (v1.2 section 4) ----------------
`define PGV_RESET_VECTOR   32'h0000_0000
`define PGV_ROM_BASE       32'h0000_0000
`define PGV_IMEM_BASE      32'h0001_0000
`define PGV_DMEM_BASE      32'h2000_0000
`define PGV_APB_BASE       32'h4000_0000   // AON registers via APB bridge
`define PGV_UART_BASE      32'h4000_1000

// Sizes in BYTES (PLACEHOLDER until the SCL/VSI macro list arrives)
`define PGV_ROM_BYTES      512
`define PGV_IMEM_BYTES     8192
`define PGV_DMEM_BYTES     4096

// AON APB slave offsets (PADDR[11:8])
`define PGV_APB_PMU        4'h0
`define PGV_APB_WDT        4'h1
`define PGV_APB_BOD        4'h2
`define PGV_APB_WT         4'h3
`define PGV_APB_SYS        4'h4

// ---------------- PMU state encoding ----------------
`define PMU_ACTIVE         3'b000
`define PMU_IDLE           3'b001
`define PMU_ENTERING       3'b010
`define PMU_SLEEP          3'b011
`define PMU_WAKE           3'b100
`define PMU_WAKE_FAIL      3'b101

// sleep_class encoding
`define SLP_IDLE           2'b00
`define SLP_SLEEP          2'b01
`define SLP_DEEP           2'b10

// ---------------- Keys ----------------
`define PGV_WDT_KICK_KEY   32'hA5A5_5A5A
`define PGV_AON_LOCK_KEY   32'h4C4F_434B   // "LOCK"
`define PGV_SWRST_KEY      32'h5253_5421   // "RST!"  (PLACEHOLDER, confirm)

// ---------------- Core fault causes ----------------
`define FAULT_NONE         3'b000
`define FAULT_ILLEGAL      3'b001
`define FAULT_MIS_FETCH    3'b010
`define FAULT_MIS_LDST     3'b011
`define FAULT_BUS_ERR      3'b100

// ---------------- RST_CAUSE bits ----------------
`define RC_POR             0
`define RC_CRIT            1
`define RC_WDT             2
`define RC_PMU             3
`define RC_SW              4

// ---------------- Timer widths ----------------
// 24 bits for silicon. Override with +define+PGV_SMALL_TIMERS for formal/fast sim.
`ifdef PGV_SMALL_TIMERS
  `define PGV_TMR_W        6
`else
  `define PGV_TMR_W        24
`endif

`endif
