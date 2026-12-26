// Formal properties P1-P11 from PMU_SPEC.md section 10. Included by pmu.sv
// only when FORMAL is defined. Checked for ALL settings, not just examples.

logic f_past = 1'b0;
always @(posedge clk_aon) f_past <= 1'b1;
always @(*) if (!f_past) assume (!rst_aon_n);

// The POR-only failure counter, as section 8 requires it to behave.
logic [FW-1:0] f_fail;
always @(posedge clk_aon or negedge rst_aon_n)
    if (!rst_aon_n)                      f_fail <= '0;
    else if (fail_clr)                   f_fail <= '0;
    else if (fail_inc && !(&f_fail))     f_fail <= f_fail + 1'b1;
always @(*) assume (fail_cnt == f_fail);

// Settings change only on a clock edge that starts in ACTIVE. pmu_regs
// guarantees this (property G1).
always @(posedge clk_aon) if (f_past && state != S_ACTIVE && $past(state) != S_ACTIVE) begin
    assume ($stable(cfg_t_enter));
    assume ($stable(cfg_t_wake));
    assume ($stable(cfg_t_gap));
    assume ($stable(cfg_attempts));
    assume ($stable(cfg_fail_limit));
    assume ($stable(cfg_wake_en));
    assume ($stable(cfg_bod_sleep));
end

// Cycles since entering WAKE or ENTERING, counted independently of the RTL.
localparam int unsigned FCW = TW + 5;
logic [FCW-1:0] f_wake, f_ent, f_lv;
wire f_in_wake = (state == S_WAKE) || (state == S_GAP);
always @(posedge clk_aon or negedge rst_aon_n)
    if (!rst_aon_n) begin
        f_wake <= '0;
        f_ent  <= '0;
        f_lv   <= '0;
    end else begin
        f_wake <= (f_in_wake && !wake_entry) ? f_wake + 1'b1 : '0;
        f_ent  <= (state == S_ENTERING)      ? f_ent + 1'b1  : '0;
        f_lv   <= (state == S_ACTIVE && settled && quiet && warn && cfg_bod_sleep) ? f_lv + 1'b1 : '0;
    end

wire [FCW-1:0] f_t = FCW'(t_wake);
wire [FCW-1:0] f_g = FCW'(t_gap);
wire [FCW-1:0] f_wmax = (n_last == 2'd0) ? f_t
                      : (n_last == 2'd1) ? (f_t << 1) + f_t + f_g
                      :                    (f_t << 3) - f_t + (f_g << 1);
// Cycles used up before the current phase; ties f_wake to the RTL's counters.
wire [FCW-1:0] f_before =
    (state == S_WAKE) ? ((attempt == 2'd0) ? '0
                       : (attempt == 2'd1) ? f_t + f_g
                       :                     (f_t << 1) + f_t + (f_g << 1))
                      : ((attempt == 2'd0) ? f_t
                       :                     (f_t << 1) + f_t + f_g);

always @(*) if (rst_aon_n && f_past) begin
    // The state is always one of the eight legal codes.
    legal: assert (state == S_ACTIVE || state == S_ENTERING || state == S_IDLE || state == S_SLEEP ||
                   state == S_WAKE || state == S_GAP || state == S_RST_REQ || state == S_LOCKED);
    // P3: a dirty core can only be asleep or waiting for reset.
    p3_dirty: assert (!dirty || state == S_SLEEP || state == S_RST_REQ || state == S_LOCKED);
    // P4: all clocks on in ACTIVE.
    p4_clocks: assert (state != S_ACTIVE || (clk_cpu_en && clk_mem_en && clk_per_en));
    // P8: bounded wake.   P9: bounded entry.
    p8_wake: assert (!f_in_wake || f_wake < f_wmax);
    p9_entering: assert (state != S_ENTERING || f_ent < FCW'(t_enter));
    // Supporting facts that make the proofs inductive.
    h1: assert (!f_in_wake || (attempt <= n_last && f_wake == f_before + FCW'(timer)));
    h2: assert (state != S_WAKE || timer < (t_wake << attempt));
    h3: assert (state != S_GAP || (timer < t_gap && attempt < n_last));
    h4: assert (state != S_ENTERING || f_ent == FCW'(timer));
    // halt_req is a separate flop: it must always agree with the state.
    p13_halt: assert (halt_req == (state != S_ACTIVE));
    h16: assert (state != S_ACTIVE || f_lv == FCW'(timer));
    h14: assert (state != S_ACTIVE || f_fail == '0);
    h6: assert (f_in_wake || attempt == 2'd0);
    h7: assert (cls == CLS_IDLE || cls == CLS_SLEEP);
    h15: assert (sw_hold != CLS_HOLD);
    h8: assert ((state != S_SLEEP && state != S_GAP && state != S_RST_REQ && state != S_LOCKED)
                || (!clk_cpu_en && !clk_mem_en && !clk_per_en));
    h9: assert (state != S_IDLE || (!clk_cpu_en && clk_mem_en && clk_per_en));
    h10: assert (!f_in_wake || !lowv);
    h11: assert ((state != S_ENTERING && state != S_WAKE) || (clk_mem_en && clk_per_en));
end

always @(posedge clk_aon) if (f_past && rst_aon_n && $past(rst_aon_n)) begin
    // P1: a running core loses its clock only when it is safe, or when low
    // voltage forces it and the stop is marked dirty.
    if ($past(clk_cpu_en) && !clk_cpu_en) begin
        p1_from: assert ($past(state) == S_ENTERING || $past(state) == S_WAKE ||
                         ($past(state) == S_ACTIVE && $past(warn) && dirty) || $past(lockout));
        if ($past(state) == S_ENTERING)
            p1_safe: assert ($past(sleep_ack && quiet) || (lowv && dirty) || $past(lockout));
    end
    // P7: LOCKED if and only if SYS has asked for it, one cycle earlier or before.
    if (state == S_LOCKED && $past(state) != S_LOCKED) p7_from: assert ($past(lockout));
    if ($past(lockout) || $past(state) == S_LOCKED) p7_lock: assert (state == S_LOCKED);
    // P12: once settled, a low supply is ignored in ACTIVE for less than T_ENTER_MAX cycles.
    if ($past(state) == S_ACTIVE && $past(settled && warn && cfg_bod_sleep) && $past(!quiet || f_lv + 1'b1 >= FCW'(t_enter)))
        p12_lowv: assert (state != S_ACTIVE);
    // P2: the peripheral clock stops only with the UART idle, or dirty.
    if ($past(clk_per_en) && !clk_per_en && $past(state) == S_ENTERING)
        p2_uart: assert ($past(uart_ok) || dirty || $past(lockout));
    // P3: clearing dirty needs a system reset.
    if ($past(dirty) && !dirty) p3_reset: assert ($past(sys_rst_active));
    // P11: no sleep starts on an old "drained" answer; no request is lost.
    if ($past(state) == S_ACTIVE && state == S_ENTERING) p11_fresh: assert (!$past(quiet) && $past(settled));
    if ($past(state) == S_ACTIVE && $past(sw_ok) && state == S_ACTIVE) p11_held: assert (sw_hold != CLS_NONE);
    // P5: low voltage beats a wake or ready in the same cycle.
    if ($past(warn) && $past(state) != S_ACTIVE) p5_ready: assert (state != S_ACTIVE);
    if ($past(warn) && !$past(sys_rst) && !$past(lockout) && ($past(state) == S_SLEEP || $past(state) == S_IDLE ||
        $past(state) == S_GAP || $past(state) == S_ENTERING))
        p5_warn: assert (state == S_SLEEP || state == S_ENTERING);
    // P6: wake events are dropped only by firmware, success or a counted failure.
    if ($past(|(wake_pend & ~wake_pend_clr)) && wake_pend == '0)
        p6_events: assert ($past(fail_clr) || $past(fail_inc));
    // P6: an event that arrives is always recorded, even during a clear.
    p6_new: assert ((wake_pend & $past(pend_set)) == $past(pend_set));
end

// P10: with healthy surroundings the PMU reaches ACTIVE within 10 cycles,
// not counting a programmed retry gap (P8 already bounds that).
logic f_req_q;
always @(posedge clk_aon) f_req_q <= pmu_rst_req;
wire f_healthy = !warn && (sleep_ack == sleep_req) && cpu_quiesced && uart_idle && res_ready &&
                 !sw_sleep_req && wake_evt && cfg_wake_en[0] && (sys_rst_active == f_req_q) && f_past;
logic [3:0] f_ok;
always @(posedge clk_aon or negedge rst_aon_n)
    if (!rst_aon_n)                            f_ok <= '0;
    else if (!f_healthy || state == S_ACTIVE)  f_ok <= '0;
    else if (state != S_GAP && !(&f_ok))                         f_ok <= f_ok + 1'b1;
always @(posedge clk_aon) if (f_past && rst_aon_n) begin
    p10_live: assert (state == S_LOCKED || f_ok <= 4'd10);
    h12: assert (state != S_WAKE || timer == '0 || clk_cpu_en);
    h13: assert (state != S_GAP || f_ok == '0);  // a healthy wake never times out
end

// Every state can be reached, so the proofs are not empty.
always @(posedge clk_aon) if (rst_aon_n && f_past) begin
    c_active: cover (state == S_ACTIVE);
    c_idle:   cover (state == S_IDLE);
    c_sleep:  cover (state == S_SLEEP);
    c_dirty:  cover (state == S_RST_REQ && dirty);
    c_locked: cover (state == S_LOCKED);
    c_stuck:  cover (state == S_SLEEP && dirty && $past(state) == S_ACTIVE);
    c_retry:  cover (state == S_ACTIVE && $past(attempt) == 2'd2);
end
