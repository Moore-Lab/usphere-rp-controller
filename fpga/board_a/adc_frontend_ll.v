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
// CLOCK DOMAIN NOTE: adc_a/adc_b/adc_valid leave in the deserializer's BUFR word
// clock domain (adc366x_top's internal par_clk_o), which is derived from the ADC's
// returned DCO — NOT from the fabric clock. The measurement->control handoff is
// therefore the design's single CDC (house conventions §8); board_a.xdc declares
// the ADC clocks asynchronous to the fabric.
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

    // --- parallel output ---
    output wire signed [15:0] adc_a,    // channel A sample (IN1)
    output wire signed [15:0] adc_b,    // channel B sample (IN2)
    output wire               adc_valid,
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

    red_pitaya_pll_ll i_pll (
        .clk        (dac_clk_in    ),
        .rstn       (rst_n         ),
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
    // =====================================================================
    wire idly_rdy;
    IDELAYCTRL i_idelayctrl (.RDY (idly_rdy), .REFCLK (idelay_refclk), .RST (!rst_n));

    // =====================================================================
    // 5. Enable sequencing: hold the deserializer disabled until the PLL has
    //    locked (3-FF synchronised into this clock domain) PLUS a 128-cycle
    //    counter, so the ADC has been receiving ADDCLKIN long enough to have
    //    a stable DCO before the bitslip search starts. Verbatim structure
    //    from the reference top (adc_en <= adc_en_cnt[7]).
    // =====================================================================
    reg       fpll_locked_r, fpll_locked_r2, fpll_locked_r3;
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
    wire [32-1:0] adc_dat_raw;
    wire          adc_dat_rdv;
    wire [ 3-1:0] adc_bitslip;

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
        .adc_dv_o    (adc_dat_rdv )
    );

    // Channel mapping follows the reference: adc_dat_o[15:0] is IN1 (channel A),
    // adc_dat_o[31:16] is IN2 (channel B). adc366x_top already compensates the
    // physical A/B swap internally (its rawa/rawb comment "channels were
    // inverted": rawa reads the datb lane pair, rawb the data lane pair), so do
    // NOT swap again here.
    assign adc_a     = adc_dat_raw[15: 0];
    assign adc_b     = adc_dat_raw[31:16];
    assign adc_valid = adc_dat_rdv;

    // Diagnostics not brought out in v1: IDELAYCTRL ready, the auto-alignment
    // bitslip count, and the spare PLL outputs. Kept explicit so the intent is
    // unambiguous (candidates for a status register at bring-up).
    wire _unused_ok = &{1'b0, idly_rdy, adc_bitslip,
                        pll_dac_clk_1x, pll_dac_clk_1p, pll_ser_clk, pll_pwm_clk};

endmodule
