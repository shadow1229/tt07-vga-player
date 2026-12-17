`default_nettype none
`timescale 1ns / 1ps
// Self-checking testbench: behavioural W25Q "6Bh" flash + black-box check of the VGA pins.
`ifndef D_OUT
 `define D_OUT 10.0   // chip -> flash pin delay, ns
`endif
`ifndef D_IN
 `define D_IN 10.0    // flash pin -> chip delay, ns
`endif
`ifndef TCLQV
 `define TCLQV 6.0
`endif
`ifndef UI
 `define UI 8'b111_000_0_0   // color_on = white, color_off = black, Tiny VGA, PCM
`endif
`ifndef NREFRESH
 `define NREFRESH 7
`endif
module tb_flash;
  reg clk = 0, rst_n = 0;
  always #15.873 clk = ~clk;                 // 31.5 MHz
  wire [7:0] uo_out, uio_out, uio_oe;
  wire [7:0] ui_in = `UI;
  reg  [3:0] din = 4'bxxxx;
  wire [7:0] uio_in = {2'b00, din, 2'b00};
  tt_um_shadow1229_vga_player dut (.ui_in(ui_in), .uo_out(uo_out), .uio_in(uio_in), .uio_out(uio_out),
                                   .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));
  initial begin repeat (10) @(negedge clk); rst_n = 1; end

  // ------------------------------------------------------------------ flash model
  reg [7:0] mem [0:8*1040+63];
  initial $readmemh("mem.hex", mem);
  reg cs_f = 1, sck_f = 0, io0_f = 0, oe0_f = 0;
  always @(uio_out[7]) cs_f  <= #(`D_OUT) uio_out[7];
  always @(uio_out[6]) sck_f <= #(`D_OUT) uio_out[6];
  always @(uio_out[2] or uio_oe[2]) begin io0_f <= #(`D_OUT) uio_out[2]; oe0_f <= #(`D_OUT) uio_oe[2]; end

  integer nclk = 0, n_trans = 0, n_cmd_err = 0, n_cs_err = 0, min_clk = 9999, max_clk = 0, k;
  reg [7:0] cmd = 0, fbyte; reg [23:0] faddr = 0;
  reg [3:0] fout = 4'bxxxx; reg fdrive = 0;
  realtime t_rise = 0, t_fall = 0, min_hi = 1e9, min_lo = 1e9;
  always @(negedge cs_f) if (rst_n) begin
    nclk = 0; cmd = 0; faddr = 0;
    if (sck_f !== 1'b0) n_cs_err = n_cs_err + 1;
  end
  always @(posedge cs_f) if (rst_n) begin
    fdrive <= #(`TCLQV) 1'b0;
    if (sck_f !== 1'b0) n_cs_err = n_cs_err + 1;
    if (nclk > 0) begin
      n_trans = n_trans + 1;
      if (cmd !== 8'h6B) n_cmd_err = n_cmd_err + 1;
      if (nclk < min_clk) min_clk = nclk;
      if (nclk > max_clk) max_clk = nclk;
    end
  end
  always @(posedge sck_f) if (rst_n && cs_f === 1'b0) begin
    t_rise = $realtime;
    if (nclk > 0 && t_rise - t_fall < min_lo) min_lo = t_rise - t_fall;
    if (nclk < 8)       cmd   = {cmd[6:0],   oe0_f ? io0_f : 1'bx};
    else if (nclk < 32) faddr = {faddr[22:0], oe0_f ? io0_f : 1'bx};
    nclk = nclk + 1;
  end
  always @(negedge sck_f) if (rst_n && cs_f === 1'b0) begin
    t_fall = $realtime;
    if (t_fall - t_rise < min_hi) min_hi = t_fall - t_rise;
    if (nclk >= 40 && cmd === 8'h6B) begin
      k = nclk - 40; fbyte = mem[faddr + k/2];
      fout   <= #1.5 4'bxxxx;                                   // old data only held for tCLQX
      fout   <= #(`TCLQV) ((k % 2) == 0 ? fbyte[7:4] : fbyte[3:0]);
      fdrive <= #(`TCLQV) 1'b1;
    end
  end
  always @(fout or fdrive) din <= #(`D_IN) (fdrive ? fout : 4'bxxxx);

  // ------------------------------------------------------------------ VGA pin checker (Tiny VGA pinout)
  wire hs = uo_out[7], vs = uo_out[3];
  wire [5:0] rgb = {uo_out[0], uo_out[4], uo_out[1], uo_out[5], uo_out[2], uo_out[6]};   // rrggbb
  wire [5:0] c_on  = {ui_in[5], ui_in[5], ui_in[6], ui_in[6], ui_in[7], ui_in[7]};
  wire [5:0] c_off = {ui_in[2], ui_in[2], ui_in[3], ui_in[3], ui_in[4], ui_in[4]};
  reg hs_p = 1, vs_p = 1, vs_fell = 0;
  integer hcnt = -1, line = -1, refresh = -1, x, y, f, col, n_act = 0, n_act_err = 0, n_blank = 0, n_blank_err = 0, shown = 0;
  reg [7:0] vb; reg ebit; reg [5:0] exp;
  always @(negedge clk) if (rst_n) begin
    if (vs_p === 1'b1 && vs === 1'b0) vs_fell = 1;
    if (hs_p === 1'b1 && hs === 1'b0) begin
      hcnt = 0;
      if (vs_fell) begin line = 0; refresh = refresh + 1; vs_fell = 0; end
      else if (line >= 0) line = line + 1;
    end else if (hcnt >= 0) hcnt = hcnt + 1;
    hs_p = hs; vs_p = vs;
    if (refresh >= `NREFRESH) begin
      $display("RESULT refreshes=%0d | SPI: transactions=%0d cmd_errors=%0d clocks/transaction=%0d..%0d min SCK high=%.1fns low=%.1fns CS-edge-with-SCK-high=%0d | active px checked=%0d wrong=%0d | blanking samples=%0d non-black=%0d",
               refresh, n_trans, n_cmd_err, min_clk, max_clk, min_hi, min_lo, n_cs_err, n_act, n_act_err, n_blank, n_blank_err);
      $finish;
    end
    if (refresh >= 0 && line >= 0) begin
      x = hcnt - 168; y = line - 31;
      if (x >= 0 && x < 640 && y >= 0 && y < 480) begin
        f = refresh / 3; col = x / 8;
        vb = mem[f*1040 + (5 + y/8)*16 + 6 + col/8]; ebit = vb[7 - (col % 8)];
        exp = ebit ? c_on : c_off;
        n_act = n_act + 1;
        if (rgb !== exp) begin
          n_act_err = n_act_err + 1;
          if (shown < 3) begin shown = shown + 1; $display("  pixel mismatch refresh=%0d x=%0d y=%0d got=%b exp=%b", refresh, x, y, rgb, exp); end
        end
      end else begin
        n_blank = n_blank + 1;
        if (rgb !== 6'b000000) n_blank_err = n_blank_err + 1;
      end
    end
  end
endmodule
