`timescale 1ns / 1ps
//
// board_b_top.v — Board B (MASTER: z CoM + spin) structural top.
// ============================================================================
// usphere-feedback-controller / WP-BD-B + WP-BD-B-IO. Wires the generated AXI
// register bank (board_b_regs.v) to two control lanes plus the shared
// streaming/sync/decouple infra, all reusing the red-pitiya-feedback-controller
// RTL library unchanged:
//
//   z  CoM lane  : adc_deserial_ll -> lock_in -> pid -> nco_summer -> dac_sine  (-> AOM/piezo, ch A)
//   spin    lane : adc_deserial_ll -> freq_counter -> lock_acquisition
//                                -> pid -> nco_summer -> dac_sine              (-> EOM,        ch B)
//   infra        : streaming_buffer (WORDS_PER_RECORD = 6, INTERFACES §3),
//                  sync_io (Board B = MASTER), decouple (BYPASS stub).
//
// 65-16 TI (Z20_ll) I/O (WP-BD-B-IO). The framework's 125-14 parallel-CMOS ADC
// (adc_interface + sign_extend_14to16) and offset-binary DAC assign are REPLACED
// by the merged 65-16 serial-LVDS io:
//   * ONE adc_deserial_ll de-serialises BOTH channels: ch A serial lanes
//     (adc_data_i) -> adc_a -> z lock-in lane; ch B (adc_datb_i) -> adc_b ->
//     spin freq-counter lane. The 65-16 ADC is native 16-bit signed, so there is
//     NO sign_extend_14to16 — adc_a/adc_b feed the 16-bit lanes directly.
//   * dac_interface_ll drives the two independent 14-bit parallel DAC buses
//     (dac_data_o / dac_datb_o) with their own DDR write strobes (dac_wrta_o /
//     dac_wrtb_o); it does the signed -> offset-binary conversion internally, so
//     the top hands it the raw signed dac_sine outputs.
//
// This module is the PL "core"; the block design provides the PS7, the AXI
// interconnect, the ADC encode/reference clocking (the 200 MHz IDELAYCTRL refclk
// and the ADC-encode clock come from a BD clocking-wizard/MMCM — a Vivado GATE),
// and the two AXI-BRAM controllers whose BRAMs the register bank and the
// streaming buffer read/write. The board_b.xdc constrains the wrapper's device
// pins (Z20_ll). The differential ADC data/clock device pins are buffered
// (IBUFDS) and the ADC-encode clock forwarded (OBUFDS) inside this top; the SERDES
// regional clocking (BUFIO/BUFR/MMCM phasing) and IDELAY tap calibration are a
// Vivado-synthesis + on-hardware bring-up GATE (see adc_deserial_ll.v).
//
// TWO CLOCK DOMAINS (INTERFACES §8) — realised as ONE physical 125 MHz fabric
// clock with a 62.5 MS/s ADC valid-strobe (WP-ADCFS). Build with:
//     -DADC_FS=62500000 -DFABRIC_CLK=125000000
// so adc_interface / lock_in / freq_counter derive STROBE_DIV = 2: the ADC
// front-end captures a fresh word every OTHER fabric cycle (adc_valid) and the
// measurement blocks integrate on the identical strobe. The DAC-side NCOs
// (nco_summer, dac_sine) intentionally stay in the full 125 MHz DAC domain.
//
// SPIN GATE (Plan note). At 10s-of-kHz rotation a 100 us CoM gate captures only
// a handful of zero-crossings. gate_cycles_spin therefore defaults to 0xf424 =
// 62500 ADC samples = 1.0 ms (10x the CoM gate), giving tens-to-hundreds of
// cycles per gate for usable resolution while the CoM record rate stays 10 kSa/s.
// A digital PLL / fractional cycle-count is left as an OPTIONAL future refinement;
// the spin lock is entirely in the PL (freq_counter + lock_acquisition + PID) and
// is NEVER placed in a host loop.
//
// The spin lock lives in the PL only (INTERFACES §4 / MIMO note): the host MIMO
// loop must not write pid_setpoint_spin.
// ============================================================================

module board_b_top (
    // --- fabric/DAC clock + reset (single 125 MHz net; AXI shares it) ---
    input  wire         clk,           // 125 MHz fabric/DAC clock (BD: ADC-derived BUFG)
    input  wire         rst_n,         // active-low sync reset (BD proc_sys_reset)

    // --- 65-16 TI serial-LVDS ADC device pins (Z20_ll; board_b.xdc) ---------
    // Two LVDS data lanes per channel + the ADC's DDR data clock (DCO) and frame
    // clock (FR). Each port is a differential pair {[*][0]=n, [*][1]=p}, matching
    // the board pinout. adc_dclk_o (ADDCLKIN) is the encode clock the FPGA
    // forwards to the ADC. z = ch A (adc_data_i), spin = ch B (adc_datb_i).
    input  wire [1:0]   adc_data_i [0:1],   // ch A (z-PD) : [lane]{n,p}
    input  wire [1:0]   adc_datb_i [0:1],   // ch B (spin) : [lane]{n,p}
    input  wire [1:0]   adc_dclk_i,         // ADC DDR bit clock (DCO) {n,p}
    input  wire [1:0]   adc_fclk_i,         // ADC frame/word clock (FR) {n,p}
    output wire [1:0]   adc_dclk_o,         // ADC encode clock (ADDCLKIN) {n,p}

    // 200 MHz IDELAYCTRL reference (BD clocking-wizard/MMCM output; Vivado GATE).
    input  wire         refclk,

    // --- 65-16 TI ADC control + SPI config (LTC2185-style; bring-up GATE) ----
    output wire         adc_rst_o,     // ADC_RESET (active-high)
    output wire         adc_pdn_o,     // ADC_PDN   (power-down)
    output wire         adc_sen_o,     // ADC_SEN   (SPI select, active-low)
    output wire         adc_sclk_o,    // ADC_SCLK
    inout  wire         adc_sdio_io,   // ADC_SDIO

    // --- 65-16 TI dual 14-bit parallel DAC device pins (Z20_ll; board_b.xdc) -
    output wire [13:0]  dac_data_o,    // ch A : z    -> AOM / piezo drive
    output wire [13:0]  dac_datb_o,    // ch B : spin -> EOM drive
    output wire         dac_wrta_o,    // ch A DDR write strobe
    output wire         dac_wrtb_o,    // ch B DDR write strobe
    input  wire         dac_clk_i,     // FPGA-DAC clock pin (strobe phasing: GATE)

    // --- DAISY / SATA multi-board sync (Board B = MASTER out) ---
    // Two-pair [1:0] buses per the Z20_ll convention (constraints/red_pitaya.xdc)
    // and board_b.xdc, which pins both pairs. sync_io presents [1:0] ports, so the
    // top must too. Pair [0] is the active trigger pair (MASTER drives TX[0]); pair
    // [1] is the reserved daisy-clock pair (TX idled by sync_io, RX unused).
    output wire [1:0]   daisy_p_o,
    output wire [1:0]   daisy_n_o,
    input  wire [1:0]   daisy_p_i,
    input  wire [1:0]   daisy_n_i,

    output wire         out_sync_o,    // master gate strobe (scope sync, Y16)
    output wire         adc_valid_o,   // 62.5 MS/s ADC valid strobe (debug probe)

    // --- Streaming-buffer BRAM port B (to AXI BRAM controller in BD) ---
    output wire [3:0]   sbuf_bram_we,
    output wire [14:0]  sbuf_bram_addr,   // byte addr: clog2(1024*6*4)=15 bits
    output wire [31:0]  sbuf_bram_data,

    // --- AXI4-Lite slave (PS M_AXI_GP0 -> register bank) ---
    input  wire [7:0]   s_axi_awaddr,
    input  wire         s_axi_awvalid,
    output wire         s_axi_awready,
    input  wire [31:0]  s_axi_wdata,
    input  wire [3:0]   s_axi_wstrb,
    input  wire         s_axi_wvalid,
    output wire         s_axi_wready,
    output wire [1:0]   s_axi_bresp,
    output wire         s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire [7:0]   s_axi_araddr,
    input  wire         s_axi_arvalid,
    output wire         s_axi_arready,
    output wire [31:0]  s_axi_rdata,
    output wire [1:0]   s_axi_rresp,
    output wire         s_axi_rvalid,
    input  wire         s_axi_rready
);

    // ------------------------------------------------------------------------
    // Streaming-buffer geometry (INTERFACES §3; matches the generated consts
    // buffer_depth = 0x400, buffer_words_per_record = 6).
    // ------------------------------------------------------------------------
    localparam integer DEPTH_LOG2       = 10;   // 1024 records
    localparam integer WORDS_PER_RECORD = 6;    // Board B: 5 payload + 1 sample_count

    // ------------------------------------------------------------------------
    // PID anti-windup / output clamps (shared constants; the register contract
    // does not expose per-axis limits). Generous ±2^30 range; the per-lane
    // nco_shift then scales the correction into tuning-word units.
    // ------------------------------------------------------------------------
    localparam signed [31:0] PID_INTEG_MAX = 32'sd1073741823;   //  2^30 - 1
    localparam signed [31:0] PID_INTEG_MIN = -32'sd1073741824;  // -2^30
    localparam signed [31:0] PID_OUT_MAX   = 32'sd1073741823;
    localparam signed [31:0] PID_OUT_MIN   = -32'sd1073741824;

    // ========================================================================
    // Register bank (generated — DO NOT edit board_b_regs.v by hand).
    // ========================================================================
    wire [31:0] control_w;
    wire [31:0] gate_cycles_com_w, gate_cycles_spin_w, threshold_w;
    wire [31:0] sync_control_w;
    wire [31:0] buffer_enable_w, buffer_read_count_w;
    wire [31:0] interboard_control_w;             // reserved lane (inert v1)
    wire [31:0] decouple_bypass_w, decouple_coeff_0_w, decouple_coeff_1_w;

    // z lock_in lane registers
    wire [31:0] lockin_ref_tw_z_w, drive_amplitude_z_w, pid_setpoint_z_w;
    wire [31:0] pid_gains_z_w, nco_shift_z_w;

    // spin freq_counter lane registers
    wire [31:0] nco_tuning_word_spin_w, nco_amplitude_spin_w, pid_setpoint_spin_w;
    wire [31:0] pid_gains_spin_w, nco_shift_spin_w;
    wire [31:0] lock_target_tw_spin_w, lock_ramp_rate_spin_w, lock_capture_win_spin_w;

    // status back into the bank
    wire [31:0] buffer_write_ptr_w, buffer_write_count_w, buffer_drop_count_w;
    wire [31:0] pid_output_z_w, pid_status_z_w, meas_i_z_w, meas_q_z_w, meas_mag_z_w;
    wire [31:0] freq_count_dec_spin_w, amp_dec_spin_w;
    wire [31:0] pid_output_spin_w, pid_status_spin_w, lock_status_spin_w;

    // control-register field decode (board_b_registers.md)
    wire        sys_enable      = control_w[0];
    wire        dac_enable      = control_w[1];
    wire        phase_reset     = control_w[2];
    wire        pid_enable_z    = control_w[3];
    wire        pid_enable_spin = control_w[4];
    wire        lock_enable_spin= control_w[5];

    board_b_regs #(
        .ADDR_WIDTH (8),
        .DATA_WIDTH (32)
    ) u_regs (
        .control_o                (control_w),
        .scratch_o                (/* unused */),
        .gate_cycles_com_o        (gate_cycles_com_w),
        .gate_cycles_spin_o       (gate_cycles_spin_w),
        .threshold_o              (threshold_w),
        .sync_control_o           (sync_control_w),
        .buffer_enable_o          (buffer_enable_w),
        .buffer_write_ptr_i       (buffer_write_ptr_w),
        .buffer_write_count_i     (buffer_write_count_w),
        .buffer_read_count_o      (buffer_read_count_w),
        .buffer_drop_count_i      (buffer_drop_count_w),
        .interboard_control_o     (interboard_control_w),
        .decouple_bypass_o        (decouple_bypass_w),
        .decouple_coeff_0_o       (decouple_coeff_0_w),
        .decouple_coeff_1_o       (decouple_coeff_1_w),
        .lockin_ref_tw_z_o        (lockin_ref_tw_z_w),
        .drive_amplitude_z_o      (drive_amplitude_z_w),
        .pid_setpoint_z_o         (pid_setpoint_z_w),
        .pid_gains_z_o            (pid_gains_z_w),
        .nco_shift_z_o            (nco_shift_z_w),
        .pid_output_z_i           (pid_output_z_w),
        .pid_status_z_i           (pid_status_z_w),
        .meas_i_z_i               (meas_i_z_w),
        .meas_q_z_i               (meas_q_z_w),
        .meas_mag_z_i             (meas_mag_z_w),
        .nco_tuning_word_spin_o   (nco_tuning_word_spin_w),
        .nco_amplitude_spin_o     (nco_amplitude_spin_w),
        .freq_count_dec_spin_i    (freq_count_dec_spin_w),
        .amp_dec_spin_i           (amp_dec_spin_w),
        .pid_setpoint_spin_o      (pid_setpoint_spin_w),
        .pid_gains_spin_o         (pid_gains_spin_w),
        .nco_shift_spin_o         (nco_shift_spin_w),
        .pid_output_spin_i        (pid_output_spin_w),
        .pid_status_spin_i        (pid_status_spin_w),
        .lock_status_spin_i       (lock_status_spin_w),
        .lock_target_tw_spin_o    (lock_target_tw_spin_w),
        .lock_ramp_rate_spin_o    (lock_ramp_rate_spin_w),
        .lock_capture_win_spin_o  (lock_capture_win_spin_w),

        .S_AXI_ACLK    (clk),
        .S_AXI_ARESETN (rst_n),
        .S_AXI_AWADDR  (s_axi_awaddr),
        .S_AXI_AWVALID (s_axi_awvalid),
        .S_AXI_AWREADY (s_axi_awready),
        .S_AXI_WDATA   (s_axi_wdata),
        .S_AXI_WSTRB   (s_axi_wstrb),
        .S_AXI_WVALID  (s_axi_wvalid),
        .S_AXI_WREADY  (s_axi_wready),
        .S_AXI_BRESP   (s_axi_bresp),
        .S_AXI_BVALID  (s_axi_bvalid),
        .S_AXI_BREADY  (s_axi_bready),
        .S_AXI_ARADDR  (s_axi_araddr),
        .S_AXI_ARVALID (s_axi_arvalid),
        .S_AXI_ARREADY (s_axi_arready),
        .S_AXI_RDATA   (s_axi_rdata),
        .S_AXI_RRESP   (s_axi_rresp),
        .S_AXI_RVALID  (s_axi_rvalid),
        .S_AXI_RREADY  (s_axi_rready)
    );

    // ========================================================================
    // ADC front-end (WP-BD-B-IO / WP-ADCFS): 65-16 TI serial-LVDS deserializer.
    // ONE adc_deserial_ll de-serialises BOTH channels at 62.5 MS/s and emits
    // native 16-bit SIGNED samples + adc_valid. ch A = z CoM photodiode, ch B =
    // spin photodiode. No sign_extend — the 65-16 ADC delivers 16 bits.
    // ========================================================================
    wire adc_rst = ~rst_n;   // adc_deserial_ll RST is active-high async

    // Differential ADC data/clock pins -> single-ended nets the deserializer
    // consumes. In sim (-DSIM) take the p-side directly (same pattern sync_io.v
    // uses for its daisy IBUFDS); in synthesis instantiate the real IBUFDS.
    // GATE: on hardware the bit/frame clocks route through BUFIO/BUFR and the
    // IDELAY taps are calibrated at bring-up (see adc_deserial_ll.v).
    wire [1:0] adc_a_lanes;   // ch A: {lane1, lane0} single-ended
    wire [1:0] adc_b_lanes;   // ch B: {lane1, lane0} single-ended
    wire       adc_dclk;      // ADC DDR bit clock  (single-ended)
    wire       adc_fclk;      // ADC frame/word clk (single-ended)
`ifdef SIM
    assign adc_a_lanes = {adc_data_i[1][1], adc_data_i[0][1]};
    assign adc_b_lanes = {adc_datb_i[1][1], adc_datb_i[0][1]};
    assign adc_dclk    = adc_dclk_i[1];
    assign adc_fclk    = adc_fclk_i[1];
    // Forward the fabric clock as the encode-clock placeholder (real ADC-encode
    // clock comes from the BD MMCM — Vivado GATE).
    assign adc_dclk_o  = {~clk, clk};   // {n, p}
`else
    IBUFDS #(.IOSTANDARD("DIFF_SSTL18_I")) ibuf_ada0 (.I(adc_data_i[0][1]), .IB(adc_data_i[0][0]), .O(adc_a_lanes[0]));
    IBUFDS #(.IOSTANDARD("DIFF_SSTL18_I")) ibuf_ada1 (.I(adc_data_i[1][1]), .IB(adc_data_i[1][0]), .O(adc_a_lanes[1]));
    IBUFDS #(.IOSTANDARD("DIFF_SSTL18_I")) ibuf_adb0 (.I(adc_datb_i[0][1]), .IB(adc_datb_i[0][0]), .O(adc_b_lanes[0]));
    IBUFDS #(.IOSTANDARD("DIFF_SSTL18_I")) ibuf_adb1 (.I(adc_datb_i[1][1]), .IB(adc_datb_i[1][0]), .O(adc_b_lanes[1]));
    IBUFDS #(.IOSTANDARD("DIFF_SSTL18_I")) ibuf_dclk (.I(adc_dclk_i[1]),    .IB(adc_dclk_i[0]),    .O(adc_dclk));
    IBUFDS #(.IOSTANDARD("DIFF_SSTL18_I")) ibuf_fclk (.I(adc_fclk_i[1]),    .IB(adc_fclk_i[0]),    .O(adc_fclk));
    OBUFDS #(.IOSTANDARD("DIFF_SSTL18_I")) obuf_dclk (.I(clk), .O(adc_dclk_o[1]), .OB(adc_dclk_o[0]));
`endif

    wire signed [15:0] adc_a, adc_b;
    wire               adc_valid;

    adc_deserial_ll u_adc (
        .rst        (adc_rst),
        .refclk     (refclk),
        .adc_dclk   (adc_dclk),
        .adc_fclk   (adc_fclk),
        .adc_data_i (adc_a_lanes),
        .adc_datb_i (adc_b_lanes),
        .adc_a      (adc_a),        // ch A 16-bit signed -> z lock-in lane
        .adc_b      (adc_b),        // ch B 16-bit signed -> spin freq-counter lane
        .adc_valid  (adc_valid)
    );
    // adc_valid is the 62.5 MS/s sample strobe (adc_fclk domain). lock_in /
    // freq_counter re-derive the identical strobe from the build-time ADC_FS
    // parameterization; the deserialized samples cross into the fabric clk domain
    // at the lane inputs (measurement->control handoff CDC, INTERFACES §8; the
    // synchroniser sizing is a bring-up GATE). Exposed for probing.
    assign adc_valid_o = adc_valid;

    // 65-16 ADC is native 16-bit signed: feed the samples straight to the 16-bit
    // measurement blocks (no sign_extend_14to16).
    wire signed [15:0] adc_z16    = adc_a;    // z CoM lane
    wire signed [15:0] adc_spin16 = adc_b;    // spin lane

    // ADC control + SPI held at safe static config (LTC2185 defaults). A real SPI
    // init sequence is a bring-up GATE; v1 relies on ADC power-up defaults.
    assign adc_rst_o   = 1'b0;     // out of reset
    assign adc_pdn_o   = 1'b0;     // not powered down
    assign adc_sen_o   = 1'b1;     // SPI deselected (active-low)
    assign adc_sclk_o  = 1'b0;
    assign adc_sdio_io = 1'bz;     // Hi-Z (no SPI transactions in v1)

    // ========================================================================
    // z CoM lane: lock_in -> pid -> nco_summer -> dac_sine
    // ========================================================================
    wire signed [31:0] z_error, z_i, z_q;
    wire        [15:0] z_mag;
    wire               z_gate_done;

    lock_in #(
        .DATA_WIDTH (16)
    ) u_lockin_z (
        .clk             (clk),
        .rst_n           (rst_n),
        .adc_sample      (adc_z16),
        .gate_cycles     (gate_cycles_com_w),
        .threshold       (threshold_w[15:0]),
        .ref_tuning_word (lockin_ref_tw_z_w),
        .sync_reset      (1'b0),            // MASTER: local timer governs the gate
        .sync_slave_mode (1'b0),
        .error_count     (z_error),         // alpha-max-beta-min magnitude (the error)
        .amplitude       (z_mag),
        .gate_done       (z_gate_done),     // record / master-sync / PID cadence (10 kSa/s)
        .i_out           (z_i),
        .q_out           (z_q)
    );

    assign meas_i_z_w   = z_i;
    assign meas_q_z_w   = z_q;
    assign meas_mag_z_w = {16'b0, z_mag};

    wire signed [31:0] z_pid_ctrl;
    wire               z_sat_hi, z_sat_lo;

    pid_controller u_pid_z (
        .clk              (clk),
        .rst_n            (rst_n),
        .enable           (pid_enable_z),
        .update_pulse     (z_gate_done),
        .setpoint         (pid_setpoint_z_w),
        .measured         (z_error),
        .kp               (pid_gains_z_w[31:16]),
        .ki               (pid_gains_z_w[15:0]),
        .integ_max        (PID_INTEG_MAX),
        .integ_min        (PID_INTEG_MIN),
        .out_max          (PID_OUT_MAX),
        .out_min          (PID_OUT_MIN),
        .control          (z_pid_ctrl),
        .saturated_high   (z_sat_hi),
        .saturated_low    (z_sat_lo),
        .integrator_state (/* diag unused */)
    );

    assign pid_output_z_w = z_pid_ctrl;
    assign pid_status_z_w  = {30'b0, z_sat_lo, z_sat_hi};   // [1]=sat_low, [0]=sat_high

    // The reference NCO word is also the drive tone (INTERFACES §2 "the dither
    // is this reference NCO"): base_tw = lockin_ref_tw_z, PID trims it.
    wire [31:0] z_tw;
    nco_summer u_sum_z (
        .clk            (clk),
        .rst_n          (rst_n),
        .base_tw        (lockin_ref_tw_z_w),
        .pid_correction (z_pid_ctrl),
        .shift_left     (nco_shift_z_w[4:0]),
        .actual_tw      (z_tw)
    );

    wire signed [13:0] z_dac_out;
    dac_sine u_dac_z (
        .clk         (clk),
        .rst_n       (rst_n),
        .enable      (dac_enable),
        .phase_reset (phase_reset),
        .tuning_word (z_tw),
        .amplitude   (drive_amplitude_z_w[13:0]),
        .dac_out     (z_dac_out)
    );
    // z_dac_out is the signed drive; the signed -> offset-binary conversion and
    // pin driving are done by dac_interface_ll (see the DAC back-end below).

    // ========================================================================
    // spin lane: freq_counter -> lock_acquisition -> pid -> nco_summer -> dac_sine
    // ========================================================================
    wire [31:0] spin_count;
    wire [15:0] spin_amp;
    wire        spin_gate_done;

    freq_counter u_fcnt_spin (
        .clk               (clk),
        .rst_n             (rst_n),
        .sample_in         (adc_spin16),
        .gate_cycles       (gate_cycles_spin_w),   // 0xf424 = 1.0 ms window (see header)
        .threshold         (threshold_w[15:0]),
        .sync_reset        (1'b0),                 // MASTER / PL-only
        .sync_slave_mode   (1'b0),
        .count_latched     (spin_count),           // ∝ f_rot
        .amplitude_latched (spin_amp),
        .gate_done         (spin_gate_done)
    );

    assign freq_count_dec_spin_w = spin_count;
    assign amp_dec_spin_w        = {16'b0, spin_amp};

    // Two-stage lock acquisition: ramps base_tw toward lock_target, then hands
    // fine correction to the PID. Entirely in the PL (never a host loop).
    wire [31:0] spin_base_tw;
    wire        spin_locked;
    lock_acquisition u_lock_spin (
        .clk            (clk),
        .rst_n          (rst_n),
        .lock_enable    (lock_enable_spin),
        .update_pulse   (spin_gate_done),
        .manual_tw      (nco_tuning_word_spin_w),
        .target_tw      (lock_target_tw_spin_w),
        .ramp_rate      (lock_ramp_rate_spin_w),
        .measured_count ($signed(spin_count)),
        .setpoint_count (pid_setpoint_spin_w),
        .capture_window (lock_capture_win_spin_w),
        .base_tw        (spin_base_tw),
        .locked         (spin_locked)
    );
    assign lock_status_spin_w = {31'b0, spin_locked};

    wire signed [31:0] spin_pid_ctrl;
    wire               spin_sat_hi, spin_sat_lo;
    pid_controller u_pid_spin (
        .clk              (clk),
        .rst_n            (rst_n),
        .enable           (pid_enable_spin),
        .update_pulse     (spin_gate_done),
        .setpoint         (pid_setpoint_spin_w),
        .measured         ($signed(spin_count)),
        .kp               (pid_gains_spin_w[31:16]),
        .ki               (pid_gains_spin_w[15:0]),
        .integ_max        (PID_INTEG_MAX),
        .integ_min        (PID_INTEG_MIN),
        .out_max          (PID_OUT_MAX),
        .out_min          (PID_OUT_MIN),
        .control          (spin_pid_ctrl),
        .saturated_high   (spin_sat_hi),
        .saturated_low    (spin_sat_lo),
        .integrator_state (/* diag unused */)
    );
    assign pid_output_spin_w = spin_pid_ctrl;
    assign pid_status_spin_w  = {30'b0, spin_sat_lo, spin_sat_hi};

    wire [31:0] spin_tw;
    nco_summer u_sum_spin (
        .clk            (clk),
        .rst_n          (rst_n),
        .base_tw        (spin_base_tw),
        .pid_correction (spin_pid_ctrl),
        .shift_left     (nco_shift_spin_w[4:0]),
        .actual_tw      (spin_tw)
    );

    wire signed [13:0] spin_dac_out;
    dac_sine u_dac_spin (
        .clk         (clk),
        .rst_n       (rst_n),
        .enable      (dac_enable),
        .phase_reset (phase_reset),
        .tuning_word (spin_tw),
        .amplitude   (nco_amplitude_spin_w[13:0]),
        .dac_out     (spin_dac_out)
    );

    // ========================================================================
    // DAC back-end (WP-BD-B-IO): 65-16 TI dual 14-bit parallel DAC driver.
    // dac_interface_ll takes the raw SIGNED dac_sine outputs and does the
    // signed -> offset-binary conversion + DDR write strobes internally.
    //   ch A = z    -> AOM / piezo (dac_data_o / dac_wrta_o)
    //   ch B = spin -> EOM         (dac_datb_o / dac_wrtb_o)
    // GATE: the strobe-clock phase (clk_wrt) relative to the data is set at
    // Vivado + bring-up; here it is the fabric clk.
    // ========================================================================
    dac_interface_ll u_dac (
        .clk        (clk),
        .clk_wrt    (clk),
        .rst_n      (rst_n),
        .dac_a_in   (z_dac_out),
        .dac_b_in   (spin_dac_out),
        .dac_data_o (dac_data_o),
        .dac_datb_o (dac_datb_o),
        .dac_wrta_o (dac_wrta_o),
        .dac_wrtb_o (dac_wrtb_o),
        .dac_rst    (/* internal DAC reset flag — unused */)
    );

    // ========================================================================
    // Decoupling plane — BYPASS stub (INTERFACES §1 "reserved"; decouple_bypass
    // resets to 1). Simulated but NOT wired into the live DAC path in v1.
    // Axis order [x,y,z,spin]; Board B owns only z,spin (x,y slots = 0).
    // ========================================================================
    wire [4*32-1:0]  decouple_x_flat = { spin_pid_ctrl,   // [3] spin
                                         z_pid_ctrl,       // [2] z
                                         32'sd0,           // [1] y (Board A)
                                         32'sd0 };         // [0] x (Board A)
    wire [4*4*16-1:0] decouple_coeff_flat = {256{1'b0}};   // reserved; inert
    wire [4*32-1:0]  decouple_y_flat;
    wire             decouple_valid_out;

    decouple #(
        .N          (4),
        .DATA_W     (32),
        .COEFF_W    (16),
        .COEFF_FRAC (12)
    ) u_decouple (
        .clk        (clk),
        .rst_n      (rst_n),
        .valid_in   (z_gate_done),
        .bypass     (decouple_bypass_w[0]),
        .x_flat     (decouple_x_flat),
        .coeff_flat (decouple_coeff_flat),
        .y_flat     (decouple_y_flat),        // not consumed in v1
        .valid_out  (decouple_valid_out)
    );

    // ========================================================================
    // Multi-board sync — Board B is MASTER: its CoM gate boundary (z_gate_done)
    // is transported over the DAISY link so Board A's gate aligns to it.
    // ========================================================================
    wire sync_reset_w;    // slave-side recovery; 0 while in master mode
    sync_io u_sync (
        .clk                    (clk),
        .rst_n                  (rst_n),
        .sync_master_enable     (sync_control_w[0]),
        .sync_slave_enable      (sync_control_w[1]),
        .sync_retransmit_enable (sync_control_w[2]),
        .master_pulse           (z_gate_done),
        .daisy_p_o              (daisy_p_o),
        .daisy_n_o              (daisy_n_o),
        .daisy_p_i              (daisy_p_i),
        .daisy_n_i              (daisy_n_i),
        .sync_reset             (sync_reset_w)
    );
    // Master gate strobe out to the scope-sync pin.
    assign out_sync_o = z_gate_done;

    // ========================================================================
    // Streaming buffer — one 6-word record per CoM gate (10 kSa/s). Payload
    // packs the z lock-in outputs + spin freq-counter outputs; the buffer
    // appends the trailing sample_count word (bit31 = sync_flag). INTERFACES §3:
    //   w0 z_i | w1 z_q | w2 {z_drive,z_mag} | w3 spin_freq | w4 {spin_drive,spin_amp}
    // *_drive = the signed DAC sample actually applied to the actuator.
    // ========================================================================
    wire [15:0] z_drive    = {{2{z_dac_out[13]}},    z_dac_out};
    wire [15:0] spin_drive = {{2{spin_dac_out[13]}}, spin_dac_out};

    wire [(WORDS_PER_RECORD-1)*32-1:0] record_data_in = {
        {spin_drive, spin_amp},   // w4  0x10 : spin_amp (u16) low / spin_drive (i16) high
        spin_count,               // w3  0x0C : spin_freq (u32)
        {z_drive, z_mag},         // w2  0x08 : z_mag (u16) low / z_drive (i16) high
        z_q,                      // w1  0x04 : z_q (i32)
        z_i                       // w0  0x00 : z_i (i32)
    };

    wire [DEPTH_LOG2-1:0] sbuf_write_ptr;
    streaming_buffer #(
        .DEPTH_LOG2       (DEPTH_LOG2),
        .WORDS_PER_RECORD (WORDS_PER_RECORD)
    ) u_sbuf (
        .clk            (clk),
        .rst_n          (rst_n),
        .enable         (buffer_enable_w[0]),
        .write_pulse    (z_gate_done),
        .sync_reset     (sync_reset_w),
        .record_data_in (record_data_in),
        .read_count     (buffer_read_count_w),
        .bram_we        (sbuf_bram_we),
        .bram_addr      (sbuf_bram_addr),
        .bram_data      (sbuf_bram_data),
        .write_ptr      (sbuf_write_ptr),
        .write_count    (buffer_write_count_w),
        .drop_count     (buffer_drop_count_w)
    );
    assign buffer_write_ptr_w = {{(32-DEPTH_LOG2){1'b0}}, sbuf_write_ptr};

    // interboard_control_w is the reserved inter-board data lane (§1); default 0,
    // deliberately unused in v1 — the lane is reserved, not wired.

endmodule
