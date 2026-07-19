`timescale 1ns / 1ps
//
// adc_frontend_ll.v — STEMlab 65-16 TI (Z20_ll) ADC front-end.
//
// This is a THIN WRAPPER around RedPitaya's proven ADC receive chain, vendored
// verbatim under fpga/board_a/rp_adc/ (adc366x_top.sv, red_pitaya_pll_ll.sv,
// sync.v — (c) Red Pitaya, RedPitaya-FPGA Release-2025.2). The instantiation
// order, constants and connectivity below mirror red_pitaya_top_ll.sv lines
// ~218-345 one-for-one. Deviating from it is what broke the previous
// from-scratch deserializer; do not "improve" it without hardware evidence.
//
// WHY THE OLD FRONT-END READ ZERO
// -------------------------------
// The AD366x on the 65-16 does NOT free-run: it has no clock of its own. The
// FPGA must GENERATE a 500 MHz LVDS clock and drive it INTO the ADC (ADDCLKIN);
// only then does the ADC serialize and return its own DCO + frame + data lanes.
// The previous adc_deserial_ll instead looped the ADC's returned DCO straight
// back out (assign adc_dclk_o = adc_dclk_i) — with nothing driving ADDCLKIN the
// ADC never serialized, every lane sat idle, and the lock-in integrated zeros.
//
// THE CHAIN (source-synchronous, exactly as in the reference top)
// ---------------------------------------------------------------
//   dac_clk_i (U18 board oscillator, 125 MHz single-ended)
//        -> IBUF -> red_pitaya_pll_ll (PLLE2_ADV, VCO 1000 MHz)
//             CLKOUT0 /2 = 500 MHz  clk_dclk  -> OBUFDS -> adc_dclk_o (ADDCLKIN)
//             CLKOUT1 /8 = 125 MHz  clk_adc   (-45 deg; system/parallel)
//             CLKOUT4 /4 = 250 MHz  clk_ser
//   ADC returns DCO -> IBUFGDS -> adc_dclk_in  == the ISERDES BIT CLOCK.
//        ** The bit clock is the ADC's RETURNED DCO, never a PLL output. **
//   5 serial lanes -> IBUFDS[4:0] -> adc366x_top:
//        lane0 = frame (adc_fclk), lanes 1-2 = channel A, lanes 3-4 = channel B.
//   IDELAYCTRL is referenced off a 200 MHz clock (idelay_refclk, from PS FCLK1).
//
// adc366x_top does BUFIO (bit clock) + BUFR/4 (word clock), per-lane
// IDELAYE2(VAR_LOAD) + ISERDESE2(DDR/8/NETWORKING/IOBDELAY="IFD"), then a FABRIC
// barrel-shift bitslip that AUTO-ALIGNS until the frame lane reads 8'hFF or
// 8'h00 (the ISERDES BITSLIP pin is tied 0). It is SELF-ALIGNING: no manual tap
// hunting is needed to get first light.
//
// THE ADC's SPI CONFIGURATION IS NOT DONE HERE, AND THAT IS DELIBERATE
// --------------------------------------------------------------------
// This design contains NO SPI master. The AD3663's 2-wire/16-bit mode
// (reg 0x07 = 0x4B) is NOT the power-on default, but it is written OUTSIDE our
// bitstream by an SPI master that lives in RedPitaya's *v0.94 overlay* bitstream,
// accessed over /dev/mem at fpga_base 0x40000000 + 0x50 — which is our own
// register base, so `rp_power_on -C2` can never be run against this bitstream.
// Bring-up therefore runs scripts/adc_reconfig.sh in the main repo:
//     load RedPitaya v0.94 fpga.bit.bin -> rp_power_on -C2 -> load ours.
// The ADC retains that configuration across the reconfiguration. board_a_top
// holds ADC_SEN deasserted and leaves SDIO alone precisely so nothing here can
// disturb it. This is a SOLVED, COMMITTED procedure — not an open risk, and not
// an invitation to add an SPI master.
//
// *** The retention is conditional on adc_rst_o staying 0. *** ADC_RESET (T17) is
// ACTIVE HIGH (measured on hardware; red_pitaya_top_ll.sv:349 drives 1'b0 on
// silicon that captures data). Asserting it wipes the configuration written during
// the handoff and the part stops serializing.
//
// SAMPLE RATE: Fs = 62.5000 MS/s EXACTLY, measured on the board (a 100 kHz tone at
// decimation 1 under RedPitaya's bitstream = 625.000 samples/period). The returned
// DCO is therefore 250 MHz, and the BUFR /4 word clock is 62.5 MHz = exactly one
// sample per word-clock cycle. See board_a.xdc for the constraint reasoning.
//
// CLOCK DOMAIN CROSSING: adc366x_top drives adc_dat_o/adc_dv_o in its internal BUFR
// word-clock domain (par_clk_o, 62.5 MHz, derived from the ADC's returned DCO).
// Board A's fabric runs on PS FCLK_CLK0 (125 MHz, PS PLL). These are ASYNCHRONOUS —
// different sources — so section 7 below performs an explicit ping-pong + toggle
// handoff and adc_a/adc_b/adc_valid leave this module in the FABRIC domain. This is
// the design's single measurement->control CDC (house conventions §8).
//
// LANE INVERSION / DELAY constants are taken from the reference top verbatim:
//   ADC_IDLY = 5'h2 on all five lanes; SER_INV = 5'h8 -> LANE 3 IS PHYSICALLY
//   INVERTED on the board. Both are exposed as parameters but the defaults are
//   the hardware truth — change them only with a scope on the board.

module adc_frontend_ll #(
    // IDELAY tap loaded on all 5 lanes (reference: localparam ADC_IDLY = 5'h2).
    // cfg_dly_i[25] is the load strobe; it stays 0 so the taps load once at enable.
    parameter [25:0] SER_DDLY = {1'b0, {5{5'h2}}},
    // Per-lane serial inversion. 5'h8 = lane 3 inverted (hardware routing).
    parameter [4:0]  SER_INV  = 5'h8
)(
    // --- fabric-side control (125 MHz PS FCLK0 domain) ---
    input  wire        clk,             // configuration / enable-sequencer clock
    input  wire        rst_n,           // active-low reset
    input  wire        idelay_refclk,   // 200 MHz IDELAYCTRL reference (PS FCLK1)

    // --- board oscillator: the ONLY clock that exists before the ADC runs ---
    input  wire        dac_clk_i,       // U18, 125 MHz LVCMOS33 (FPGA-DAC_CLK)

    // --- ADC clock OUT to the ADC (ADDCLKIN, 500 MHz LVDS) ---
    output wire        adc_dclk_o_p,
    output wire        adc_dclk_o_n,

    // --- ADC clock/frame/data IN (differential, DIFF_SSTL18_I) ---
    input  wire        adc_dclk_i_p,    // ADC DCO returned  == ISERDES bit clock
    input  wire        adc_dclk_i_n,
    input  wire        adc_fclk_i_p,    // frame clock (serial lane 0)
    input  wire        adc_fclk_i_n,
    input  wire        adc_data_i_0_p,  // channel A lane 0 (serial lane 1)
    input  wire        adc_data_i_0_n,
    input  wire        adc_data_i_1_p,  // channel A lane 1 (serial lane 2)
    input  wire        adc_data_i_1_n,
    input  wire        adc_datb_i_0_p,  // channel B lane 0 (serial lane 3) - INVERTED
    input  wire        adc_datb_i_0_n,
    input  wire        adc_datb_i_1_p,  // channel B lane 1 (serial lane 4)
    input  wire        adc_datb_i_1_n,

    // --- parallel output, in the FABRIC (clk) domain — see section 7 ---
    output reg  signed [15:0] adc_a,    // channel A sample (IN1)
    output reg  signed [15:0] adc_b,    // channel B sample (IN2)
    output reg                adc_valid,
    output wire               pll_locked
);

    // =====================================================================
    // 1. Board oscillator -> IBUF -> PLL
    //    (reference: IBUF i_clk (.I(dac_clk_i), .O(dac_clk_in)); )
    // =====================================================================
    wire dac_clk_in;
    IBUF i_clk (.I(dac_clk_i), .O(dac_clk_in));

    wire pll_adc_dclk;    // 500 MHz -> ADDCLKIN (unbuffered, straight to OBUFDS)
    wire pll_adc_clk;     // 125 MHz -45 deg  (system/parallel)
    wire pll_ser_clk;     // 250 MHz
    wire pll_dac_clk_1x, pll_dac_clk_1p, pll_pwm_clk;   // unused on Board A

    // PLL lock-loss recovery (reference: red_pitaya_top_ll.sv:223
    //   assign rstn_pll = frstn[0] & ~(!fpll_locked_r2 && fpll_locked_r3); )
    // The extra term self-pulses the PLL reset on the FALLING edge of pll_locked
    // (r3 high, r2 already low), forcing a clean relock instead of leaving the
    // PLLE2 wedged if lock is ever lost. Wiring .rstn(rst_n) directly — as the
    // previous revision did — drops that recovery on the floor.
    reg  fpll_locked_r, fpll_locked_r2, fpll_locked_r3;
    wire rstn_pll = rst_n & ~(!fpll_locked_r2 && fpll_locked_r3);

    red_pitaya_pll_ll i_pll (
        .clk        (dac_clk_in    ),
        .rstn       (rstn_pll      ),
        .clk_dclk   (pll_adc_dclk  ),  // CLKOUT0 /2 -> 500 MHz, out to the ADC
        .clk_adc    (pll_adc_clk   ),  // CLKOUT1 /8 -> 125 MHz -45 deg
        .clk_dac_1x (pll_dac_clk_1x),  // unused here (DAC runs off the fabric clock)
        .clk_dac_1p (pll_dac_clk_1p),  // unused here
        .clk_ser    (pll_ser_clk   ),  // CLKOUT4 /4 -> 250 MHz
        .clk_pdm    (pll_pwm_clk   ),  // unused here
        .pll_locked (pll_locked    )
    );

    // The PLL's 125 MHz is buffered so it is a legal clock net even though Board A
    // keeps its fabric/AXI on PS FCLK0. adc366x_top's adc_clk_i port is a spare
    // (its real output register runs on the BUFR word clock), so feed it this.
    wire adc_clk;
    BUFG i_bufg_adc_clk (.O(adc_clk), .I(pll_adc_clk));

    // =====================================================================
    // 2. ADC clock out (ADDCLKIN) and the returned DCO back in
    // =====================================================================
    wire adc_dclk_in;   // <- ISERDES bit clock

    OBUFDS  i_OBUFDS_adc_dco  (.I (pll_adc_dclk), .O (adc_dclk_o_p), .OB (adc_dclk_o_n));
    IBUFGDS i_IBUFGDS_adc_dco (.I (adc_dclk_i_p), .IB (adc_dclk_i_n), .O (adc_dclk_in));

    // =====================================================================
    // 3. Five serial lanes. The p/n concatenation order is LOAD-BEARING —
    //    it fixes which lane the deserializer treats as frame vs data, and it
    //    is what SER_INV = 5'h8 (lane 3) is indexed against. Verbatim from the
    //    reference top:
    //      {datb[1], datb[0], data[1], data[0], fclk}
    // =====================================================================
    wire [5-1:0] adc_dat_p_in;
    wire [5-1:0] adc_dat_n_in;
    wire [5-1:0] adc_ser;

    assign adc_dat_p_in = {adc_datb_i_1_p, adc_datb_i_0_p,
                           adc_data_i_1_p, adc_data_i_0_p, adc_fclk_i_p};
    assign adc_dat_n_in = {adc_datb_i_1_n, adc_datb_i_0_n,
                           adc_data_i_1_n, adc_data_i_0_n, adc_fclk_i_n};

    IBUFDS i_IBUFDS_adc_dat [4:0] (.I (adc_dat_p_in), .IB (adc_dat_n_in), .O (adc_ser));

    // =====================================================================
    // 4. IDELAYCTRL — calibrates every IDELAYE2 in the bank off a 200 MHz ref.
    //    Without a running REFCLK the IDELAYs never become ready and the lanes
    //    never capture.
    //
    //    RESET HYGIENE (UG471): IDELAYCTRL.RST must be held asserted for at least
    //    60 ns AND released SYNCHRONOUSLY to REFCLK. Driving it from the raw
    //    fabric-domain !rst_n (as the previous revision did) satisfies neither:
    //    the release edge is asynchronous to the 200 MHz REFCLK, so the reference
    //    tap calibration can come up wrong and every lane's IDELAYE2 is then
    //    mis-tapped. Build a proper REFCLK-domain reset instead: 2-FF synchronise
    //    rst_n into idelay_refclk, then hold RST for 16 REFCLK cycles
    //    (16 x 5 ns = 80 ns >= 60 ns) before releasing it on a REFCLK edge.
    // =====================================================================
    wire idly_rdy;

    (* ASYNC_REG = "TRUE" *) reg rstn_ref_s1 = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg rstn_ref_s2 = 1'b0;
    reg [4:0] idly_rst_cnt = 5'h0;
    reg       idly_rst     = 1'b1;   // asserted out of configuration

    always @(posedge idelay_refclk) begin
        rstn_ref_s1 <= rst_n;
        rstn_ref_s2 <= rstn_ref_s1;

        if (!rstn_ref_s2) begin
            idly_rst_cnt <= 5'h0;
            idly_rst     <= 1'b1;
        end else if (!idly_rst_cnt[4]) begin
            idly_rst_cnt <= idly_rst_cnt + 5'h1;   // counts 0..15 => 80 ns of RST
        end else begin
            idly_rst     <= 1'b0;                  // synchronous release on REFCLK
        end
    end

    IDELAYCTRL i_idelayctrl (.RDY (idly_rdy), .REFCLK (idelay_refclk), .RST (idly_rst));

    // =====================================================================
    // 5. Enable sequencing: hold the deserializer disabled until the PLL has
    //    locked (3-FF synchronised into this clock domain) PLUS a 128-cycle
    //    counter, so the ADC has been receiving ADDCLKIN long enough to have
    //    a stable DCO before the bitslip search starts. Verbatim structure
    //    from the reference top (adc_en <= adc_en_cnt[7]).
    // =====================================================================
    // (fpll_locked_r/r2/r3 are declared next to the PLL above — they also feed the
    //  rstn_pll lock-loss recovery term.)
    reg       adc_en;
    reg [7:0] adc_en_cnt;

    always @(posedge clk) begin
        fpll_locked_r  <= pll_locked;
        fpll_locked_r2 <= fpll_locked_r;
        fpll_locked_r3 <= fpll_locked_r2;
    end

    always @(posedge clk) begin
        if (!rst_n || !fpll_locked_r3)
            adc_en_cnt <= 8'h0;
        else if (!adc_en_cnt[7])
            adc_en_cnt <= adc_en_cnt + 8'h1;

        adc_en <= adc_en_cnt[7];
    end

    // =====================================================================
    // 6. The proven deserializer. LW=2 (2 lanes/channel) -> SW = 2*2+1 = 5.
    // =====================================================================
    //    par_clk_o (the BUFG'd BUFR/4 word clock, 62.5 MHz) is exposed by the
    //    vendored adc366x_top only under `Z20_LL — which is exactly our board.
    //    The define is set by the build (elaborate.sh -DZ20_LL, create_project.tcl
    //    verilog_define); the vendored source is untouched. We need that clock as
    //    the SOURCE domain of the CDC in section 7.
    wire [32-1:0] adc_dat_raw;
    wire          adc_dat_rdv;
    wire [ 3-1:0] adc_bitslip;
    wire          adc_word_clk;   // BUFR/4 word clock = 62.5 MHz = one edge per sample

    adc366x_top #(.LW (2)) i_adc366x (
        // serial ports
        .ser_clk_i   (adc_dclk_in ),   // ADC's RETURNED DCO — the bit clock
        .ser_dat_i   (adc_ser     ),
        .ser_inv_i   (SER_INV     ),
        // configuration
        .cfg_clk_i   (clk         ),
        .cfg_en_i    (adc_en      ),
        .cfg_dly_i   (SER_DDLY    ),
        .cfg_bslip_o (adc_bitslip ),
        // parallel ports
        .adc_clk_i   (adc_clk     ),
        .adc_dat_o   (adc_dat_raw ),
        .adc_dv_o    (adc_dat_rdv ),
        .par_clk_o   (adc_word_clk)    // BUFR/4 word clock (requires `Z20_LL)
    );

    // =====================================================================
    // 7. THE CDC: word clock (62.5 MHz, ADC DCO / 4) -> fabric (125 MHz, PS PLL)
    //
    // These two clocks have DIFFERENT SOURCES and are asynchronous. Handing the
    // raw 32-bit bus straight into fabric-domain logic (as the previous revision
    // did) lets a sample word TEAR — different bits captured from different
    // samples — and lets the strobe be sampled metastable. Both are silent
    // corruption: the lock-in integrates the garbage without complaining.
    //
    // Note adc_dv_o is a LEVEL, not a per-sample pulse: adc366x_top drives it from
    // bitslip_val, which sits HIGH for as long as the frame lane stays aligned.
    // Edge-detecting adc_dv_o directly would therefore yield exactly one pulse per
    // alignment event, not one per sample. The per-sample event we must carry
    // across is "a new word clocked out", so we generate our own TOGGLE.
    //
    // Design (ping-pong buffer + toggle handshake):
    //   word domain : alternate the captured word between two registers and flip a
    //                 select/toggle bit on every valid word. Each buffer is then
    //                 stable for TWO word periods = 32 ns, not one.
    //   fabric      : 2-FF ASYNC_REG synchroniser on the toggle (+ a third register
    //                 to edge-detect it), then capture the buffer the toggle says
    //                 is the settled one.
    //
    // Why the ping-pong is REQUIRED and a single holding register is not enough:
    // the synchroniser costs up to 3 fabric edges, so the capture happens up to
    // ~24 ns after the launching word edge. A single register is rewritten at
    // 16 ns — the capture would land on top of the next write. With ping-pong the
    // buffer being read is not rewritten until 32 ns, leaving >= 8 ns of margin.
    // That 8 ns is exactly the budget the set_max_delay in board_a.xdc enforces.
    //
    // Rate: the toggle changes every 16 ns = 2 fabric cycles, so successive edges
    // are always resolvable and every sample produces exactly one adc_valid pulse.
    // =====================================================================

    // --- source: word-clock domain ---------------------------------------
    reg [31:0] wc_buf0 = 32'h0;
    reg [31:0] wc_buf1 = 32'h0;
    reg        wc_tog  = 1'b0;   // also selects which buffer is written NEXT

    always @(posedge adc_word_clk) begin
        if (adc_dat_rdv) begin
            if (wc_tog) wc_buf1 <= adc_dat_raw;
            else        wc_buf0 <= adc_dat_raw;
            wc_tog <= ~wc_tog;
        end
    end

    // --- destination: fabric domain --------------------------------------
    // tog_s1/tog_s2 are the 2-FF synchroniser (ASYNC_REG keeps them in one slice);
    // tog_s3 is the edge-detect delay. When the edge fires, tog_s3 still holds the
    // PREVIOUS select value, which indexes the buffer that was just completed.
    (* ASYNC_REG = "TRUE" *) reg tog_s1 = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg tog_s2 = 1'b0;
    reg                          tog_s3 = 1'b0;

    wire tog_edge = tog_s2 ^ tog_s3;

    always @(posedge clk) begin
        if (!rst_n) begin
            tog_s1    <= 1'b0;
            tog_s2    <= 1'b0;
            tog_s3    <= 1'b0;
            adc_a     <= 16'sh0;
            adc_b     <= 16'sh0;
            adc_valid <= 1'b0;
        end else begin
            tog_s1 <= wc_tog;
            tog_s2 <= tog_s1;
            tog_s3 <= tog_s2;

            adc_valid <= tog_edge;
            if (tog_edge) begin
                // Channel mapping follows the reference: [15:0] is IN1 (channel A),
                // [31:16] is IN2 (channel B). adc366x_top already compensates the
                // physical A/B swap internally (its rawa/rawb comment "channels were
                // inverted": rawa reads the datb lane pair, rawb the data lane pair),
                // so do NOT swap again here.
                adc_a <= tog_s3 ? wc_buf1[15: 0] : wc_buf0[15: 0];
                adc_b <= tog_s3 ? wc_buf1[31:16] : wc_buf0[31:16];
            end
        end
    end

    // Diagnostics not brought out in v1: IDELAYCTRL ready, the auto-alignment
    // bitslip count, and the spare PLL outputs. Kept explicit so the intent is
    // unambiguous (candidates for a status register at bring-up).
    wire _unused_ok = &{1'b0, idly_rdy, adc_bitslip,
                        pll_dac_clk_1x, pll_dac_clk_1p, pll_ser_clk, pll_pwm_clk};

endmodule
