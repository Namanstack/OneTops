// Formal properties P1-P11 from PMU_SPEC.md section 9. Included by pmu.sv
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
// Make the environment constraint combinational using sampled previous values.
// This also constrains the final state in bounded SAT runs.
logic [7:0] f_prev_state;
logic [5*TW+FW+2:0] f_prev_cfg;
wire [5*TW+FW+2:0] f_current_cfg = {cfg_auto_idle_en, cfg_idle_limit,
    cfg_t_enter, cfg_t_wake, cfg_t_wake_max, cfg_t_gap, cfg_attempts, cfg_fail_limit};
always @(posedge clk_aon) begin
    f_prev_state <= state;
    f_prev_cfg <= f_current_cfg;
end
always @(*) if (f_past && state != S_ACTIVE && f_prev_state != S_ACTIVE)
    assume (f_current_cfg == f_prev_cfg);

// Cycles since entering WAKE or ENTERING, counted independently of the RTL.
localparam integer FCW = TW + 5;
logic [FCW-1:0] f_wake, f_ent;
wire f_in_wake = (state == S_WAKE) || (state == S_GAP);
always @(posedge clk_aon or negedge rst_aon_n)
    if (!rst_aon_n) begin
        f_wake <= '0;
        f_ent  <= '0;
    end else begin
        f_wake <= (f_in_wake && !wake_entry) ? f_wake + 1'b1 : '0;
        f_ent  <= (state == S_ENTERING)      ? f_ent + 1'b1  : '0;
    end

wire [FCW-1:0] f_t = FCW'(t_wake);
wire [FCW-1:0] f_cap = FCW'(t_max);
wire [FCW-1:0] f_t1 = ADAPTIVE_WAKE && (f_t << 1) > f_cap ? f_cap : (f_t << 1);
wire [FCW-1:0] f_t2 = ADAPTIVE_WAKE && (f_t << 2) > f_cap ? f_cap : (f_t << 2);
wire [FCW-1:0] f_g = FCW'(t_gap);
wire [FCW-1:0] f_wmax = (n_last == 2'd0) ? f_t
                      : (n_last == 2'd1) ? f_t + f_t1 + f_g
                      : f_t + f_t1 + f_t2 + (f_g << 1);
wire [FCW-1:0] f_before =
    (state == S_WAKE) ? ((attempt == 2'd0) ? '0
                       : (attempt == 2'd1) ? f_t + f_g
                       : f_t + f_t1 + (f_g << 1))
                      : ((attempt == 2'd0) ? f_t
                       : f_t + f_t1 + f_g);

always @(*) if (rst_aon_n && f_past) begin
    // The state is always one of the eight legal codes.
    legal: assert (state == S_ACTIVE || state == S_ENTERING || state == S_IDLE || state == S_SLEEP ||
                   state == S_WAKE || state == S_GAP || state == S_RST_REQ || state == S_LOCKED);
    // P3: failed low-voltage entry is confined to reset hold.
    p3_dirty: assert (!dirty || state == S_RST_REQ);
    // P4: all clocks on in ACTIVE.
    p4_clocks: assert (state != S_ACTIVE || (clk_cpu_en && clk_mem_en && clk_per_en));
    // P7: lockout only after the reset attempt has also failed.
    p7_locked: assert (state != S_LOCKED || f_fail > limit);
    // P8: bounded wake.   P9: bounded entry.
    p8_wake: assert (!f_in_wake || f_wake < f_wmax);
    p9_entering: assert (state != S_ENTERING || f_ent < FCW'(t_enter));
    // Supporting facts that make the proofs inductive.
    h1: assert (!f_in_wake || (attempt <= n_last && f_wake == f_before + FCW'(timer)));
    h2: assert (state != S_WAKE || timer < attempt_timeout);
    h3: assert (state != S_GAP || (timer < t_gap && attempt < n_last));
    h4: assert (state != S_ENTERING || f_ent == FCW'(timer));
    h5: assert (state == S_LOCKED || f_fail <= limit);
    h14: assert (state != S_ACTIVE || f_fail == '0);
    // halt_req is a separate flop: it must always agree with the state.
    p13_halt: assert (halt_req == (state != S_ACTIVE));
    h6: assert (f_in_wake || attempt == 2'd0);
    h7: assert (cls != CLS_NONE);
    h8: assert ((state != S_SLEEP && state != S_GAP && (state != S_RST_REQ || dirty) && state != S_LOCKED)
                || (!clk_cpu_en && !clk_mem_en && !clk_per_en));
    h9: assert (state != S_IDLE || (!clk_cpu_en && clk_mem_en && clk_per_en));
    h10: assert (!f_in_wake || !lowv);
    h11: assert ((state != S_ENTERING && state != S_WAKE) || (clk_mem_en && clk_per_en));
end

always @(posedge clk_aon) if (f_past && rst_aon_n && $past(rst_aon_n)) begin
    // P1: sleep entry gates only after the fresh full handshake; a reset
    // hold may gate only after the system reset controller has acknowledged.
    if ($past(clk_cpu_en) && !clk_cpu_en) begin
        p1_from: assert ($past(state) == S_ENTERING || $past(state) == S_WAKE ||
                         $past(state == S_RST_REQ && dirty && sys_rst_active));
        if ($past(state) == S_ENTERING)
            p1_safe: assert ($past(safe));
    end
    // P2: the peripheral clock stops during entry only when safe and UART idle.
    if ($past(clk_per_en) && !clk_per_en && $past(state) == S_ENTERING)
        p2_uart: assert ($past(safe && uart_ok));
    // Check all three clock enables during the critical request-to-ack interval.
    if ($past(state == S_RST_REQ && dirty && !sys_rst_active))
        p_reset_wait: assert ({clk_cpu_en,clk_mem_en,clk_per_en} ==
                             $past({clk_cpu_en,clk_mem_en,clk_per_en}));
    if ($past(state == S_RST_REQ && dirty) &&
        (($past(clk_cpu_en) && !clk_cpu_en) || ($past(clk_mem_en) && !clk_mem_en) ||
         ($past(clk_per_en) && !clk_per_en)))
        p_reset_gate: assert ($past(sys_rst_active));
    // P3: clearing dirty needs a system reset.
    if ($past(dirty) && !dirty) p3_reset: assert ($past(sys_rst_active));
    // P11: no sleep starts on an old "drained" answer; no request is lost.
    if ($past(state) == S_ACTIVE && state == S_ENTERING) p11_fresh: assert ($past(settled) && ($past(warn) || !$past(quiet)));
    if ($past(state) == S_ACTIVE && $past(sw_ok) && state == S_ACTIVE) p11_held: assert (sw_hold != CLS_NONE);
    if ($past(state) == S_ENTERING && !$past(entry_armed) && !dirty)
        p_fresh_gate: assert (state != S_IDLE && state != S_SLEEP);
    // Learned latency is a maximum and is updated only after success.
    p_lat_monotonic: assert (learned_wake_lat >= $past(learned_wake_lat));
    if (!$past(fail_clr)) p_lat_update: assert ($stable(learned_wake_lat));
    // P5: low voltage beats a wake or ready in the same cycle.
    if ($past(warn) && $past(state) != S_ACTIVE) p5_ready: assert (state != S_ACTIVE);
    if ($past(warn) && !$past(sys_rst) && ($past(state) == S_SLEEP || $past(state) == S_IDLE ||
        $past(state) == S_GAP || $past(state) == S_ENTERING))
        p5_warn: assert (state == S_SLEEP || state == S_ENTERING || (state == S_RST_REQ && dirty));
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
                 !sw_sleep_req && wake_evt && (sys_rst_active == f_req_q) && f_past;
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
    c_retry:  cover (state == S_ACTIVE && $past(attempt) == 2'd2);
end
