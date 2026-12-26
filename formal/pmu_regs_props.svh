// Formal properties for the register block. Included only under FORMAL.
logic f_past = 1'b0;
always @(posedge clk_aon) f_past <= 1'b1;
always @(*) if (!f_past) assume (!rst_aon_n);

wire [2*TW+TW+FW+4:0] f_cfg = {cfg_t_enter, cfg_t_wake, cfg_t_gap, cfg_attempts, cfg_fail_limit, cfg_wake_en, cfg_bod_sleep};
wire [2*TW+TW+FW+4:0] f_reg = {r_enter, r_wake, r_gap, r_attempts, r_limit, r_wake_en, r_bod_sleep};

always @(posedge clk_aon) if (f_past && rst_aon_n && $past(rst_aon_n)) begin
    // G1: exactly what the PMU proof assumes about its settings.
    if (pmu_state != 2'b00 && $past(pmu_state) != 2'b00) g1_stable: assert ($stable(f_cfg));
    // G2: settings change only by a good write to a setting, never when locked.
    if ($past(cfg_lock) || $past(!wr) || $past(!is_cfg)) g2_lock: assert ($stable(f_reg));
    // G3: in ACTIVE the PMU sees what firmware wrote.
    if ($past(pmu_state) == 2'b00) g3_apply: assert (f_cfg == $past(f_reg));
    // G4: an event is always recorded, even during a clear.
    g4_event: assert ((sticky & $past(sticky_set)) == $past(sticky_set));
    // G5: a flag is cleared only by writing 1 to that flag.
    g5_clear: assert (($past(sticky) & ~sticky & ~$past(pwdata[12:8])) == '0);
    if ($past(sticky) & ~sticky) g5_addr: assert ($past(psel && penable && pwrite && paddr == 8'h04));
end

always @(*) if (rst_aon_n) begin
    // G6: a refused access has no effect; every access completes.
    if (pslverr) g6_err: assert (!wr && !sw_sleep_req && wake_pend_clr == '0 && (pwrite || prdata == '0));
    g6_ready: assert (pready);
    // G7: only a legal class can reach the PMU.
    if (sw_sleep_req) g7_class: assert (sw_sleep_class == 2'b01 || sw_sleep_class == 2'b10);
    // G8: nothing happens outside an access.
    if (!(psel && penable)) g8_quiet: assert (!wr && !pslverr && !sw_sleep_req);
end
