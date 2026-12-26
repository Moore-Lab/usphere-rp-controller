`timescale 1ns / 1ps
//
// board_a_top.v — Board A (SLAVE) structural top for the usphere feedback controller.
//
// Board A = the two centre-of-mass (CoM) axes x and y (~100 Hz, lock-in demod ->
// piezo tip-tilt). It is the SLAVE board: its gate window is aligned to Board B's
// master gate over the DAISY/SATA (S1/S2) sync line via sync_io in slave mode.
//
// This is a purely STRUCTURAL top: it wires the GENERATED AXI register bank
// (board_a_regs.v, ports <reg>_o to PL / <reg>_i from PL) to two reused
// framework control lanes and the shared infrastructure blocks. No new datapath
// logic is invented here — every arithmetic block is an instance of the frozen
// reusable RTL in red-pitiya-feedback-controller/rtl (read INTERFACES.md and the
// framework lane testbenches tb_lane_datapath.v / tb_lane_closed_loop.v for the
// canonical composition).
//
// Per-CoM-axis lane composition (INTERFACES §1/§2, ARCHITECTURE §1):
//
//     adc_frontend_ll -> lock_in -> pid_controller
//                                               |            |
//                                               v            v
//                                          (I/Q/mag)     nco_summer -> dac_sine -> dac_interface_ll
//
//   * lock_in demodulates the ADC against its reference NCO (lockin_ref_tw_*),
//     gate-accumulates I/Q, and emits a magnitude error (error_count) + amplitude.
//   * pid_controller drives that magnitude to pid_setpoint_* at the gate rate.
//   * nco_summer sums the PID correction onto the base drive tuning word
//     (= lockin_ref_tw_*, the same reference/dither tone per INTERFACES §2) and
//     dac_sine synthesises the drive at drive_amplitude_*.
//
// Shared infra:
//   * streaming_buffer  WORDS_PER_RECORD=7  (Board A record, INTERFACES §3).
//   * sync_io           SLAVE mode (sync_control.slave_en); recovers Board B's
//                       gate boundary from the DAISY-IN pair and drives the
//                       lock-in gate + record sync flag.
//   * decouple          N=4, BYPASS (decouple_bypass resets to 1) — the reserved,
//                       inert MIMO cross-talk-cancellation stub. Not in any live
//                       path in v1. The inter-board data lane is reserved/inert.
//
// WP-ADCFS (INTERFACES §8): lock_in is instantiated with STROBE_DIV=2 and derives
// its own ADC-sample strobe internally (it has no strobe input). The front-end's
// adc_valid is exposed but not consumed.
//
// THE SAMPLE RATE IS NOT IN DOUBT. Fs was MEASURED on the board (192.168.8.137):
// a 100 kHz tone captured at decimation 1 under RedPitaya's own bitstream gives
// 625.000 samples/period => Fs = 62.5000 MS/s EXACTLY, as INTERFACES §8 and the
// host's tw_for_hz already assume. The fabric therefore runs at 125 MHz with
// STROBE_DIV = 125e6/62.5e6 = 2, which is CORRECT and self-consistent. Do not
// "reconcile" STROBE_DIV — there is nothing to reconcile.
//
// 65-16 TI I/O front-end (WP-ADC-FE): the ADC receive path is RedPitaya's PROVEN
// Z20_ll chain — fpga/board_a/adc_frontend_ll.v wrapping the vendored
// fpga/board_a/rp_adc/{adc366x_top.sv, red_pitaya_pll_ll.sv, sync.v}. It contains
// its own PLL, IO buffers, IDELAYCTRL and ISERDES bank, so the block design passes
// the RAW differential pins straight through (no BD IBUFDS/xlconcat/MMCM). The
// crucial 65-16 fact: the AD366x does NOT free-run — the FPGA generates a 500 MHz
// LVDS clock from the U18 board oscillator and drives it INTO the ADC (ADDCLKIN);
// only then does the ADC return DCO/frame/data. The DAC side is unchanged
// (io/dac_interface_ll, dual 14-bit parallel + DDR write strobes). The ADC is
// native 16-bit signed, so there is NO sign_extend_14to16.
//
// The full Vivado bitstream (create_project.tcl -> build.tcl, WNS>=0) is a GATE:
// prepared here as Tcl, run on the device machine. iverilog smoke-elaboration
// (elaborate.sh) is the runnable acceptance for this package.

module board_a_top #(
    parameter integer AXI_ADDR_WIDTH = 8,
    parameter integer AXI_DATA_WIDTH = 32,
    // WP-ADCFS: fabric-cycles per ADC sample = FABRIC_CLK/ADC_FS = 125e6/62.5e6.
    parameter integer STROBE_DIV      = 2,
    // Streaming buffer geometry (INTERFACES §3). DEPTH_LOG2=10 -> 1024 records
    // (matches board_a buffer_depth const 0x400); 7 words per Board A record.
    parameter integer BUF_DEPTH_LOG2  = 10,
    parameter integer WORDS_PER_RECORD = 7
)(
    // --- fabric clock + reset (ADC-derived 125 MHz + proc_sys_reset, from the BD) ---
    input  wire                          clk,
    input  wire                          rst_n,

    // --- ADC serial-LVDS front-end (adc_frontend_ll; 65-16 TI / Z20_ll) ---------
    //   The RAW differential pins come straight in — every IBUFDS/OBUFDS/IBUFGDS,
    //   the PLL and the ISERDES bank now live inside adc_frontend_ll (RTL), not in
    //   the block design. dac_clk_i (U18) is the board oscillator: it is the ONLY
    //   clock present before the ADC is running, and it is what the PLL uses to
    //   GENERATE the 500 MHz ADDCLKIN that makes the ADC serialize at all.
    //   idelay_refclk is the 200 MHz IDELAYCTRL reference (PS FCLK_CLK1).
    input  wire                          dac_clk_i,      // U18 board oscillator, 125 MHz
    input  wire                          idelay_refclk,  // 200 MHz IDELAYCTRL reference

    output wire                          adc_dclk_o_p,   // ADDCLKIN out to the ADC (500 MHz)
    output wire                          adc_dclk_o_n,
    input  wire                          adc_dclk_i_p,   // ADC DCO returned = ISERDES bit clock
    input  wire                          adc_dclk_i_n,
    input  wire                          adc_fclk_i_p,   // ADC frame clock (serial lane 0)
    input  wire                          adc_fclk_i_n,
    input  wire                          adc_data_i_0_p, // ch A (x) lane 0
    input  wire                          adc_data_i_0_n,
    input  wire                          adc_data_i_1_p, // ch A (x) lane 1
    input  wire                          adc_data_i_1_n,
    input  wire                          adc_datb_i_0_p, // ch B (y) lane 0
    input  wire                          adc_datb_i_0_n,
    input  wire                          adc_datb_i_1_p, // ch B (y) lane 1
    input  wire                          adc_datb_i_1_n,

    // --- ADC SPI / control ------------------------------------------------------
    //   This bitstream contains NO SPI master, DELIBERATELY. The AD3663's
    //   2-wire/16-bit mode (reg 0x07 = 0x4B) is written during the v0.94-overlay
    //   handoff (scripts/adc_reconfig.sh) and survives into our bitstream — see the
    //   adc_frontend_ll.v header and the tie-offs below.
    output wire                          adc_sen_o,   // SPI chip-select (active-low; held inactive)
    output wire                          adc_sclk_o,  // SPI clock (idle)
    inout  wire                          adc_sdio_io, // SPI bidirectional data (left alone)
    // ADC_RESET (pin T17) is ACTIVE HIGH — MEASURED on the board, and RedPitaya's
    // working red_pitaya_top_ll.sv:349 drives `assign adc_rst_o = 1'b0;` on silicon
    // that demonstrably captures data. Held DEASSERTED (0) here. The earlier
    // "active-low" annotation was an unverified guess; driving 1 holds the AD3663
    // in permanent reset and is the single fatal bug it caused.
    output wire                          adc_rst_o,   // ADC reset (ACTIVE HIGH; held deasserted)
    output wire                          adc_pdn_o,   // ADC power-down (active-high)

    // --- BOARD CLOCK-GENERATOR CONTROL (V17 / U17 / V15) ----------------------
    // These configure the on-board clock generator that produces the 125 MHz on
    // U18 (dac_clk_i) — the reference for the ENTIRE ADC front-end PLL.
    //
    // Omitting them is not benign. With pll_hi_o / pll_lo_o undriven the generator
    // is not configured, U18 carries nothing, the front-end PLL never locks, adc_en
    // (gated on lock) never asserts, and the deserializer is held disabled — so
    // every ADC sample reads exactly 0. That was observed directly on hardware:
    // adc_debug_status = 0x02, i.e. idelay_ready = 1 but pll_locked = 0.
    // Values are the reference's (red_pitaya_top_ll.sv:352-354).
    output wire                          clk_sel_o,   // 1=internal 0=external; Hi-Z (set from Expansion IO)
    output wire                          pll_hi_o,
    output wire                          pll_lo_o,

    // --- DAC dual parallel bus (dac_interface_ll; 65-16 TI) --------------------
    output wire [13:0]                   dac_data_o,  // ch A (x drive)
    output wire [13:0]                   dac_datb_o,  // ch B (y drive)
    output wire                          dac_wrta_o,  // ch A write strobe (DDR)
    output wire                          dac_wrtb_o,  // ch B write strobe (DDR)
    // NOTE: there is no dac_clk_o. On the 65-16, U18 (FPGA-DAC_CLK) is an INPUT
    // from the board oscillator (see dac_clk_i above) — the previous revision
    // drove it as an output, contending with the oscillator. The DAC is clocked
    // from the fabric internally; nothing is forwarded on that pin.

    // --- DAISY / S1-S2 sync pair (sync_io; SLAVE receives Board B's gate boundary) ---
    // Two-pair buses per the Z20_ll convention (constraints/red_pitaya.xdc): the
    // 65-16 TI Daisy_IO exposes TWO TX pairs + TWO RX pairs, so sync_io presents
    // [1:0] ports and the top must too. Pair index [0] is the active trigger pair
    // (DAISY_IO0 out / DAISY_IO2 in); pair [1] is the reserved daisy-clock pair
    // (TX idled by sync_io, RX unused). SLAVE recovers the gate boundary on RX[0].
    output wire [1:0]                    daisy_p_o,
    output wire [1:0]                    daisy_n_o,
    input  wire [1:0]                    daisy_p_i,
    input  wire [1:0]                    daisy_n_i,

    // --- status LEDs ---
    output wire [7:0]                    led_o,

    // --- streaming BRAM port B (to blk_mem_gen in the BD; AXI BRAM ctrl on port A) ---
    output wire [3:0]                    stream_bram_we,
    output wire [$clog2((1<<BUF_DEPTH_LOG2)*WORDS_PER_RECORD*4)-1:0] stream_bram_addr,
    output wire [31:0]                   stream_bram_data,

    // --- AXI4-Lite slave (PS M_AXI_GP0 via interconnect) ---
    input  wire                          S_AXI_ACLK,
    input  wire                          S_AXI_ARESETN,
    input  wire [AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  wire                          S_AXI_AWVALID,
    output wire                          S_AXI_AWREADY,
    input  wire [AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,
    input  wire [(AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                          S_AXI_WVALID,
    output wire                          S_AXI_WREADY,
    output wire [1:0]                    S_AXI_BRESP,
    output wire                          S_AXI_BVALID,
    input  wire                          S_AXI_BREADY,
    input  wire [AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,
    input  wire                          S_AXI_ARVALID,
    output wire                          S_AXI_ARREADY,
    output wire [AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,
    output wire [1:0]                    S_AXI_RRESP,
    output wire                          S_AXI_RVALID,
    input  wire                          S_AXI_RREADY
);

    // =====================================================================
    // Generated AXI register bank <-> PL nets
    // =====================================================================
    wire [31:0] control;
    wire [31:0] scratch;             // (SW round-trip; not consumed by the PL)
    wire [31:0] gate_cycles_com;
    wire [31:0] threshold;
    wire [31:0] sync_control;
    wire [31:0] buffer_enable;
    wire [31:0] buffer_write_ptr;
    wire [31:0] buffer_write_count;
    wire [31:0] buffer_read_count;
    wire [31:0] buffer_drop_count;
    wire [31:0] interboard_control;  // reserved; inert in v1 (inter-board lane disabled)
    wire [31:0] decouple_bypass;
    wire [31:0] decouple_coeff_0;
    wire [31:0] decouple_coeff_1;

    wire [31:0] lockin_ref_tw_x, drive_amplitude_x, pid_setpoint_x, pid_gains_x, nco_shift_x;
    wire [31:0] pid_output_x, pid_status_x, meas_i_x, meas_q_x, meas_mag_x;
    wire [31:0] lockin_ref_tw_y, drive_amplitude_y, pid_setpoint_y, pid_gains_y, nco_shift_y;
    wire [31:0] pid_output_y, pid_status_y, meas_i_y, meas_q_y, meas_mag_y;

    // WP-ADC-DEBUG: read-only ADC bring-up diagnostics (0x94..0xa0). Driven
    // straight from adc_frontend_ll's observation taps; not consumed by any
    // datapath. PENDING SIGN-OFF (INTERFACES §1).
    wire [31:0] adc_debug_status, adc_valid_count, adc_raw_sample, adc_frame_debug;

    // control field decode (board_a_registers.md: control @0x00)
    wire sys_enable   = control[0];
    wire dac_enable   = control[1];
    wire phase_reset  = control[2];
    wire pid_enable_x = control[3];
    wire pid_enable_y = control[4];

    // sync_control field decode (@0x14): [0]=master_en [1]=slave_en [2]=retransmit_en
    wire sync_master_en     = sync_control[0];
    wire sync_slave_en      = sync_control[1];  // Board A default (slave)
    wire sync_retransmit_en = sync_control[2];

    board_a_regs #(
        .ADDR_WIDTH (AXI_ADDR_WIDTH),
        .DATA_WIDTH (AXI_DATA_WIDTH)
    ) u_regs (
        .control_o              (control),
        .scratch_o              (scratch),
        .gate_cycles_com_o      (gate_cycles_com),
        .threshold_o            (threshold),
        .sync_control_o         (sync_control),
        .buffer_enable_o        (buffer_enable),
        .buffer_write_ptr_i     (buffer_write_ptr),
        .buffer_write_count_i   (buffer_write_count),
        .buffer_read_count_o    (buffer_read_count),
        .buffer_drop_count_i    (buffer_drop_count),
        .interboard_control_o   (interboard_control),
        .decouple_bypass_o      (decouple_bypass),
        .decouple_coeff_0_o     (decouple_coeff_0),
        .decouple_coeff_1_o     (decouple_coeff_1),
        .lockin_ref_tw_x_o      (lockin_ref_tw_x),
        .drive_amplitude_x_o    (drive_amplitude_x),
        .pid_setpoint_x_o       (pid_setpoint_x),
        .pid_gains_x_o          (pid_gains_x),
        .nco_shift_x_o          (nco_shift_x),
        .pid_output_x_i         (pid_output_x),
        .pid_status_x_i         (pid_status_x),
        .meas_i_x_i             (meas_i_x),
        .meas_q_x_i             (meas_q_x),
        .meas_mag_x_i           (meas_mag_x),
        .lockin_ref_tw_y_o      (lockin_ref_tw_y),
        .drive_amplitude_y_o    (drive_amplitude_y),
        .pid_setpoint_y_o       (pid_setpoint_y),
        .pid_gains_y_o          (pid_gains_y),
        .nco_shift_y_o          (nco_shift_y),
        .pid_output_y_i         (pid_output_y),
        .pid_status_y_i         (pid_status_y),
        .meas_i_y_i             (meas_i_y),
        .meas_q_y_i             (meas_q_y),
        .meas_mag_y_i           (meas_mag_y),
        .adc_debug_status_i     (adc_debug_status),
        .adc_valid_count_i      (adc_valid_count),
        .adc_raw_sample_i       (adc_raw_sample),
        .adc_frame_debug_i      (adc_frame_debug),

        .S_AXI_ACLK    (S_AXI_ACLK),
        .S_AXI_ARESETN (S_AXI_ARESETN),
        .S_AXI_AWADDR  (S_AXI_AWADDR),
        .S_AXI_AWVALID (S_AXI_AWVALID),
        .S_AXI_AWREADY (S_AXI_AWREADY),
        .S_AXI_WDATA   (S_AXI_WDATA),
        .S_AXI_WSTRB   (S_AXI_WSTRB),
        .S_AXI_WVALID  (S_AXI_WVALID),
        .S_AXI_WREADY  (S_AXI_WREADY),
        .S_AXI_BRESP   (S_AXI_BRESP),
        .S_AXI_BVALID  (S_AXI_BVALID),
        .S_AXI_BREADY  (S_AXI_BREADY),
        .S_AXI_ARADDR  (S_AXI_ARADDR),
        .S_AXI_ARVALID (S_AXI_ARVALID),
        .S_AXI_ARREADY (S_AXI_ARREADY),
        .S_AXI_RDATA   (S_AXI_RDATA),
        .S_AXI_RRESP   (S_AXI_RRESP),
        .S_AXI_RVALID  (S_AXI_RVALID),
        .S_AXI_RREADY  (S_AXI_RREADY)
    );

    // =====================================================================
    // ADC front-end — RedPitaya's PROVEN Z20_ll receive chain (adc_frontend_ll)
    //
    // Replaces the from-scratch adc_deserial_ll, which read zero on hardware: it
    // assumed the AD366x free-runs and looped the ADC's own returned DCO back out
    // as ADDCLKIN (assign adc_dclk_o = adc_dclk_i), so nothing ever clocked the
    // ADC and no lane ever carried data.
    //
    // adc_frontend_ll instead does what the vendor top does: PLL off the U18 board
    // oscillator -> 500 MHz OUT to the ADC (ADDCLKIN) -> the ADC's returned DCO is
    // the ISERDES bit clock -> 5 lanes (frame + 2x2 data) through IDELAYE2/ISERDESE2
    // -> self-aligning fabric bitslip -> two 16-bit signed samples + adc_valid.
    // ONE instance serves BOTH channels: ch A -> x lane, ch B -> y lane. Native
    // 16-bit signed, so there is no sign_extend_14to16.
    //
    // adc_a/adc_b/adc_valid are delivered in THIS 125 MHz PS fabric clock domain.
    // The deserializer itself runs on its BUFR/4 word clock (62.5 MHz, derived from
    // the ADC's returned DCO), which is ASYNCHRONOUS to the PS PLL fabric clock;
    // adc_frontend_ll performs the ping-pong + synchronised-strobe handoff between
    // them. That handoff is the design's single measurement CDC (house conventions
    // §8); board_a.xdc declares the domains asynchronous and bounds the data bus
    // with set_max_delay -datapath_only.
    // =====================================================================
    wire signed [15:0] adc_a, adc_b;   // native 16-bit signed samples (x, y)
    wire               adc_valid;      // deserialized-sample strobe
    wire               adc_pll_locked;

    adc_frontend_ll u_adc_fe (
        .clk            (clk),            // config / enable-sequencer clock
        .rst_n          (rst_n),
        .idelay_refclk  (idelay_refclk),  // 200 MHz IDELAYCTRL reference (PS FCLK1)
        .dac_clk_i      (dac_clk_i),      // U18 board oscillator -> PLL

        .adc_dclk_o_p   (adc_dclk_o_p),   // 500 MHz ADDCLKIN out to the ADC
        .adc_dclk_o_n   (adc_dclk_o_n),
        .adc_dclk_i_p   (adc_dclk_i_p),   // returned DCO = ISERDES bit clock
        .adc_dclk_i_n   (adc_dclk_i_n),
        .adc_fclk_i_p   (adc_fclk_i_p),
        .adc_fclk_i_n   (adc_fclk_i_n),
        .adc_data_i_0_p (adc_data_i_0_p),
        .adc_data_i_0_n (adc_data_i_0_n),
        .adc_data_i_1_p (adc_data_i_1_p),
        .adc_data_i_1_n (adc_data_i_1_n),
        .adc_datb_i_0_p (adc_datb_i_0_p),
        .adc_datb_i_0_n (adc_datb_i_0_n),
        .adc_datb_i_1_p (adc_datb_i_1_p),
        .adc_datb_i_1_n (adc_datb_i_1_n),

        .adc_a          (adc_a),          // -> x lane adc_sample
        .adc_b          (adc_b),          // -> y lane adc_sample
        .adc_valid      (adc_valid),      // deserialized-sample strobe
        .pll_locked     (adc_pll_locked),

        // WP-ADC-DEBUG observation taps -> read-only registers 0x94..0xa0.
        // Pure observation: adc_frontend_ll section 8 drives these from leaf
        // registers that nothing in the receive path or the datapath reads.
        .dbg_status      (adc_debug_status),
        .dbg_valid_count (adc_valid_count),
        .dbg_raw_sample  (adc_raw_sample),
        .dbg_frame       (adc_frame_debug)
    );

    // =====================================================================
    // ADC SPI / control tie-offs — THE ADC SPI HANDOFF
    //
    // Our bitstream deliberately contains NO SPI master, and that is the correct
    // design, not an omission. The AD3663's 2-wire/16-bit mode (reg 0x07 = 0x4B)
    // is NOT its power-on default; it is written by an SPI master that lives in
    // RedPitaya's *v0.94 overlay* bitstream, reached over /dev/mem at fpga_base
    // 0x40000000 + 0x50 — which is OUR register base, so `rp_power_on -C2` can
    // never be run against this bitstream. Bring-up therefore runs
    // scripts/adc_reconfig.sh in the main repo:
    //     load RedPitaya v0.94 fpga.bit.bin -> rp_power_on -C2 -> load ours.
    // The ADC RETAINS that configuration across the reconfiguration, which is
    // exactly why SEN is held deasserted and SDIO is left alone here: nothing in
    // this design may disturb the register write made during the handoff.
    //
    // *** That retention holds ONLY while adc_rst_o stays 0. *** Asserting ADC
    // reset wipes the configuration and the part stops serializing entirely.
    //
    // So: do NOT add an SPI master here. The ADC IS SPI-configured — just not by us.
    // =====================================================================
    assign adc_sen_o  = 1'b1;   // chip-select INACTIVE — SPI bus left alone so the
                                // v0.94-overlay configuration survives untouched
    assign adc_sclk_o = 1'b0;   // idle; no SPI master in this design (by design)
    // ADC_RESET is ACTIVE HIGH (measured on hardware; authority:
    // red_pitaya_top_ll.sv:349 drives 1'b0 on silicon that captures data).
    // Drive 0 = reset DEASSERTED. Driving 1 holds the AD3663 in permanent reset.
    assign adc_rst_o  = 1'b0;   // ACTIVE-HIGH reset held deasserted
    assign adc_pdn_o  = 1'b0;   // powered up (power-down deasserted)

    // Board clock-generator control. Verbatim from red_pitaya_top_ll.sv:352-354.
    // pll_hi/pll_lo configure the generator that drives U18 (dac_clk_i), which is the
    // reference for the whole ADC front-end PLL — leaving them undriven leaves U18 dead
    // and pll_locked stuck at 0, which reads out as all-zero ADC samples.
    // clk_sel is deliberately Hi-Z: the source select is asserted from the Expansion IO,
    // not by the PL, so driving it here would fight the board.
    assign clk_sel_o = 1'bz;
    assign pll_hi_o  = 1'b0;
    assign pll_lo_o  = 1'b1;

    // =====================================================================
    // Two CoM lock-in lanes (x, y)
    // =====================================================================
    wire signed [13:0] dac_out_x, dac_out_y;
    wire signed [15:0] mag16_x,  mag16_y;    // gate magnitude (uint16 x_mag/y_mag)
    wire signed [15:0] drive16_x, drive16_y; // drive command (int16 x_drive/y_drive)
    wire               gate_done_x, gate_done_y;

    // sync_reset recovered by sync_io (slave) aligns both lanes' gate boundaries.
    wire sync_reset;

    com_lane #(.STROBE_DIV(STROBE_DIV)) u_lane_x (
        .clk             (clk),
        .rst_n           (rst_n),
        .adc_sample      (adc_a),
        .gate_cycles     (gate_cycles_com),
        .threshold       (threshold[15:0]),
        .ref_tuning_word (lockin_ref_tw_x),
        .drive_amplitude (drive_amplitude_x),
        .pid_setpoint    (pid_setpoint_x),
        .pid_kp          (pid_gains_x[31:16]),
        .pid_ki          (pid_gains_x[15:0]),
        .nco_shift       (nco_shift_x[4:0]),
        .dac_enable      (dac_enable),
        .phase_reset     (phase_reset),
        .pid_enable      (pid_enable_x),
        .sync_reset      (sync_reset),
        .sync_slave_mode (sync_slave_en),
        .meas_i          (meas_i_x),
        .meas_q          (meas_q_x),
        .meas_mag        (meas_mag_x),
        .mag16           (mag16_x),
        .drive16         (drive16_x),
        .pid_output      (pid_output_x),
        .pid_status      (pid_status_x),
        .gate_done       (gate_done_x),
        .dac_out         (dac_out_x)
    );

    com_lane #(.STROBE_DIV(STROBE_DIV)) u_lane_y (
        .clk             (clk),
        .rst_n           (rst_n),
        .adc_sample      (adc_b),
        .gate_cycles     (gate_cycles_com),
        .threshold       (threshold[15:0]),
        .ref_tuning_word (lockin_ref_tw_y),
        .drive_amplitude (drive_amplitude_y),
        .pid_setpoint    (pid_setpoint_y),
        .pid_kp          (pid_gains_y[31:16]),
        .pid_ki          (pid_gains_y[15:0]),
        .nco_shift       (nco_shift_y[4:0]),
        .dac_enable      (dac_enable),
        .phase_reset     (phase_reset),
        .pid_enable      (pid_enable_y),
        .sync_reset      (sync_reset),
        .sync_slave_mode (sync_slave_en),
        .meas_i          (meas_i_y),
        .meas_q          (meas_q_y),
        .meas_mag        (meas_mag_y),
        .mag16           (mag16_y),
        .drive16         (drive16_y),
        .pid_output      (pid_output_y),
        .pid_status      (pid_status_y),
        .gate_done       (gate_done_y),
        .dac_out         (dac_out_y)
    );

    // =====================================================================
    // DAC output — 65-16 TI dual parallel DAC (dac_interface_ll)
    //
    // Two independent 14-bit parallel buses (dac_data_o / dac_datb_o), each with
    // its own DDR write strobe (dac_wrta_o / dac_wrtb_o) — no interleave-select and
    // no data reset. x -> DAC ch A, y -> DAC ch B. dac_rst is the module's internal
    // reset-tracking output (no native 65-16 pin) -> unused. Real ODDR strobe edge
    // placement / clk_wrt phase-shift is a Vivado gate.
    // =====================================================================
    wire dac_rst_int;
    dac_interface_ll u_dac_if (
        .clk        (clk),
        .clk_wrt    (clk),        // strobe clock = fabric clock (phase-shift is a gate)
        .rst_n      (rst_n),
        .dac_a_in   (dac_out_x),
        .dac_b_in   (dac_out_y),
        .dac_data_o (dac_data_o),
        .dac_datb_o (dac_datb_o),
        .dac_wrta_o (dac_wrta_o),
        .dac_wrtb_o (dac_wrtb_o),
        .dac_rst    (dac_rst_int)
    );

    // =====================================================================
    // Streaming buffer — Board A record, WORDS_PER_RECORD=7 (INTERFACES §3)
    //
    //   word0 = x_i (int32)              word3 = y_i (int32)
    //   word1 = x_q (int32)              word4 = y_q (int32)
    //   word2 = {x_drive[31:16], x_mag[15:0]}   word5 = {y_drive[31:16], y_mag[15:0]}
    //   word6 = {sync_flag, sample_count[30:0]}  (appended by streaming_buffer)
    //
    // Both lanes share gate_cycles + sync, so their gate_done pulses align; the
    // x-lane gate_done is the per-record write strobe.
    // =====================================================================
    wire [(WORDS_PER_RECORD-1)*32-1:0] record_data_in;
    assign record_data_in = {
        {drive16_y, mag16_y},   // word5  (0x14): y_mag / y_drive
        meas_q_y,               // word4  (0x10): y_q
        meas_i_y,               // word3  (0x0C): y_i
        {drive16_x, mag16_x},   // word2  (0x08): x_mag / x_drive
        meas_q_x,               // word1  (0x04): x_q
        meas_i_x                // word0  (0x00): x_i
    };

    wire [BUF_DEPTH_LOG2-1:0] sbuf_write_ptr;
    wire [31:0]               sbuf_write_count, sbuf_drop_count;

    streaming_buffer #(
        .DEPTH_LOG2       (BUF_DEPTH_LOG2),
        .WORDS_PER_RECORD (WORDS_PER_RECORD)
    ) u_sbuf (
        .clk             (clk),
        .rst_n           (rst_n),
        .enable          (buffer_enable[0]),
        .write_pulse     (gate_done_x),
        .sync_reset      (sync_reset),
        .record_data_in  (record_data_in),
        .read_count      (buffer_read_count),
        .bram_we         (stream_bram_we),
        .bram_addr       (stream_bram_addr),
        .bram_data       (stream_bram_data),
        .write_ptr       (sbuf_write_ptr),
        .write_count     (sbuf_write_count),
        .drop_count      (sbuf_drop_count)
    );

    assign buffer_write_ptr   = {{(32-BUF_DEPTH_LOG2){1'b0}}, sbuf_write_ptr};
    assign buffer_write_count = sbuf_write_count;
    assign buffer_drop_count  = sbuf_drop_count;

    // =====================================================================
    // Multi-board trigger sync — sync_io in SLAVE mode (INTERFACES §2)
    //
    // Board A is the slave: sync_slave_en recovers Board B's gate boundary from
    // the DAISY-IN pair and drives sync_reset (-> lock-in gate + record sync
    // flag). master_pulse is wired to the local gate_done but is inert on the
    // slave (sync_master_en defaults 0). With sync_control=0 the block is
    // functionally invisible.
    // =====================================================================
    sync_io u_sync (
        .clk                    (clk),
        .rst_n                  (rst_n),
        .sync_master_enable     (sync_master_en),
        .sync_slave_enable      (sync_slave_en),
        .sync_retransmit_enable (sync_retransmit_en),
        .master_pulse           (gate_done_x),
        .daisy_p_o              (daisy_p_o),
        .daisy_n_o              (daisy_n_o),
        .daisy_p_i              (daisy_p_i),
        .daisy_n_i              (daisy_n_i),
        .sync_reset             (sync_reset)
    );

    // =====================================================================
    // decouple — reserved MIMO cross-talk stub, BYPASS (decouple_bypass=1 reset)
    //
    // Instantiated but NOT in any live path (y_flat/valid_out unconnected). The
    // per-axis control words are presented in the frozen [x,y,z,spin] order (z
    // and spin are Board B's axes -> tied 0 here; the inter-board data lane is
    // reserved/inert per interboard_control). Two runtime coeff regs seed the
    // low coefficients; the rest are 0. Bypassed, so coeffs are don't-care.
    // =====================================================================
    localparam integer DEC_N       = 4;   // [x,y,z,spin]
    localparam integer DEC_DATA_W  = 32;
    localparam integer DEC_COEFF_W = 16;
    wire [DEC_N*DEC_DATA_W-1:0]      dec_x_flat =
        { 32'sd0,          // spin (Board B)
          32'sd0,          // z    (Board B)
          pid_output_y,    // y
          pid_output_x };  // x
    wire [DEC_N*DEC_N*DEC_COEFF_W-1:0] dec_coeff_flat =
        { {(DEC_N*DEC_N-2)*DEC_COEFF_W{1'b0}}, decouple_coeff_1[15:0], decouple_coeff_0[15:0] };
    wire [DEC_N*DEC_DATA_W-1:0]      dec_y_flat;   // inert
    wire                             dec_valid_out; // inert

    decouple #(
        .N       (DEC_N),
        .DATA_W  (DEC_DATA_W),
        .COEFF_W (DEC_COEFF_W)
    ) u_decouple (
        .clk        (clk),
        .rst_n      (rst_n),
        .valid_in   (gate_done_x),
        .bypass     (decouple_bypass[0]),
        .x_flat     (dec_x_flat),
        .coeff_flat (dec_coeff_flat),
        .y_flat     (dec_y_flat),
        .valid_out  (dec_valid_out)
    );

    // =====================================================================
    // Status LEDs
    // =====================================================================
    assign led_o = {3'b000, sync_slave_en, buffer_enable[0],
                    pid_enable_y, pid_enable_x, sys_enable};

    // Reserved/inert nets kept explicit so intent is unambiguous:
    //   interboard_control  — reserved (inter-board data lane disabled in v1)
    //   scratch             — SW round-trip test register (read back over AXI)
    //   adc_valid           — deserialized-sample strobe from the front-end, already
    //                         resynchronised into THIS fabric clock domain by
    //                         adc_frontend_ll. lock_in self-derives its own strobe
    //                         from STROBE_DIV (it has no strobe input), so this is
    //                         exposed, not consumed. That is consistent, not a gap:
    //                         Fs is MEASURED at 62.5000 MS/s exactly and the fabric
    //                         is 125 MHz, so STROBE_DIV=2 is the right divider.
    //   adc_pll_locked      — ADC front-end PLL lock (candidate status-register bit)
    //   dac_rst_int         — dac_interface_ll internal reset-tracking (no 65-16 pin)
    //   adc_sdio_io         — ADC SPI data. Idle BY DESIGN: the ADC is configured
    //                         during the v0.94-overlay handoff (scripts/adc_reconfig.sh)
    //                         and we must not disturb it. No SPI master belongs here.
    //   dec_y_flat/dec_valid_out — decouple outputs, unwired while bypassed
    wire _unused_ok = &{1'b0, interboard_control, scratch, adc_valid, adc_pll_locked,
                        dac_rst_int,
                        adc_sdio_io, dec_y_flat, dec_valid_out,
                        buffer_write_ptr[31:BUF_DEPTH_LOG2]};

endmodule


// =========================================================================
// com_lane — one centre-of-mass lock-in control lane (x or y).
//
// Reused-RTL composition (no new datapath logic):
//   lock_in -> pid_controller -> nco_summer -> dac_sine
//
// See board_a_top header for the signal-flow rationale and INTERFACES §1/§2.
// =========================================================================
module com_lane #(
    parameter integer STROBE_DIV = 2
)(
    input  wire                   clk,
    input  wire                   rst_n,

    input  wire signed [15:0]     adc_sample,
    input  wire        [31:0]     gate_cycles,
    input  wire        [15:0]     threshold,
    input  wire        [31:0]     ref_tuning_word,   // lockin_ref_tw_* (demod + drive base)
    input  wire        [31:0]     drive_amplitude,   // drive_amplitude_* (DAC amplitude scale)
    input  wire signed [31:0]     pid_setpoint,
    input  wire signed [15:0]     pid_kp,            // Q4.12
    input  wire signed [15:0]     pid_ki,            // Q4.12
    input  wire        [4:0]      nco_shift,
    input  wire                   dac_enable,
    input  wire                   phase_reset,
    input  wire                   pid_enable,
    input  wire                   sync_reset,
    input  wire                   sync_slave_mode,

    output wire [31:0]            meas_i,            // -> meas_i_*  (int32)
    output wire [31:0]            meas_q,            // -> meas_q_*  (int32)
    output wire [31:0]            meas_mag,          // -> meas_mag_* (uint, zero-ext)
    output wire signed [15:0]     mag16,             // record x_mag/y_mag (uint16)
    output wire signed [15:0]     drive16,           // record x_drive/y_drive (int16)
    output wire [31:0]            pid_output,        // -> pid_output_* (signed)
    output wire [31:0]            pid_status,        // -> pid_status_* ([0]sat_high [1]sat_low)
    output wire                   gate_done,
    output wire signed [13:0]     dac_out
);
    // Anti-windup / output clamp limits (reused from the framework lane TBs).
    localparam signed [31:0] LIM = 32'sd1073741823;   // ~2^30

    // --- lock_in demodulator (WP-ADCFS STROBE_DIV) ---
    wire signed [31:0] error_count;   // magnitude estimate (the error signal)
    wire        [15:0] amplitude;
    wire signed [31:0] i_out, q_out;

    lock_in #(
        .DATA_WIDTH (16),
        .STROBE_DIV (STROBE_DIV)
    ) u_lockin (
        .clk             (clk),
        .rst_n           (rst_n),
        .adc_sample      (adc_sample),
        .gate_cycles     (gate_cycles),
        .threshold       (threshold),
        .ref_tuning_word (ref_tuning_word),
        .sync_reset      (sync_reset),
        .sync_slave_mode (sync_slave_mode),
        .error_count     (error_count),
        .amplitude       (amplitude),
        .gate_done       (gate_done),
        .i_out           (i_out),
        .q_out           (q_out)
    );

    // --- PID (updates on gate_done; drives the demod magnitude to setpoint) ---
    wire signed [31:0] control;
    wire               sat_high, sat_low;

    pid_controller u_pid (
        .clk              (clk),
        .rst_n            (rst_n),
        .enable           (pid_enable),
        .update_pulse     (gate_done),
        .setpoint         (pid_setpoint),
        .measured         (error_count),
        .kp               (pid_kp),
        .ki               (pid_ki),
        .integ_max        (LIM),
        .integ_min        (-LIM),
        .out_max          (LIM),
        .out_min          (-LIM),
        .control          (control),
        .saturated_high   (sat_high),
        .saturated_low    (sat_low),
        .integrator_state ()            // diagnostics only; unused
    );

    // --- NCO summer: base drive tone (= ref NCO) + PID correction ---
    wire [31:0] actual_tw;
    nco_summer u_sum (
        .clk            (clk),
        .rst_n          (rst_n),
        .base_tw        (ref_tuning_word),
        .pid_correction (control),
        .shift_left     (nco_shift),
        .actual_tw      (actual_tw)
    );

    // --- DAC sine (the drive; amplitude from drive_amplitude_*) ---
    dac_sine #(
        .LUT_DEPTH (12),
        .DAC_WIDTH (14)
    ) u_dac (
        .clk         (clk),
        .rst_n       (rst_n),
        .enable      (dac_enable),
        .phase_reset (phase_reset),
        .tuning_word (actual_tw),
        .amplitude   (drive_amplitude[13:0]),
        .dac_out     (dac_out)
    );

    assign meas_i     = i_out;
    assign meas_q     = q_out;
    assign meas_mag   = {16'd0, amplitude};
    assign mag16      = amplitude;               // uint16 magnitude for the record
    assign drive16    = control[15:0];           // int16 drive command for the record
    assign pid_output = control;
    assign pid_status = {30'd0, sat_low, sat_high};

endmodule
