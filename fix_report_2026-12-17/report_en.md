# TT07 VGA player — diagnosis of the demo problems, fixes, and simulation report

Date: 2026-12-17
Design: `tt_um_shadow1229_vga_player` (Tiny Tapeout 07, 80×60 two-colour video with audio, 640×480@72Hz VGA)

## 1. Summary

- **The brightness problem is a Verilog bug.** During blanking the design outputs the `color_off` colour instead of black. In the demo video `color_off` was the bright colour, so blanking sat at the white level and the monitor took that level as its black reference.
- **The horizontal-bar noise is SPI flash read errors.** The most common form is a whole row shifted left by 4 blocks (one nibble), which is what happens when the flash counts one extra clock. I attribute it to the combination of a 31.5 MHz combinational SPI clock, long jumper wires, missing decoupling, and a small sampling margin.
- **The original source does not compile with current Icarus Verilog (13.0).** Some signals are used before they are declared. This was already the case before any change made here.
- **Three changes were made to the source.** Blanking forced to black, SPI clock divided to clk/2, and 12 `assign` lines moved.
- **The modified source passes a real Verilog simulation.** Over 7 refreshes, 2,150,400 active pixels and 878,080 blanking samples showed 0 errors.
- **The fabricated TT07 chip is not changed by any of this.** On the current board the problems have to be handled with input settings and wiring (section 4.1).
- Synthesis, the GDS flow, and real hardware were not checked.

## 2. What was done in this session

| Step | Request | Work done |
|---|---|---|
| 1 | What causes the noise and brightness problems, and what to fix | Analysed the source, the wiring photo (`IMG_0169.jpg`) and the demo video (`IMG_0167.mov`). Compared video frames with the flash image (`bad_apple/badapple80x60_wav.bin`) |
| 2 | Apply the Verilog fixes | Applied the blanking fix and the SPI clock divider to `src/tt_vga_player.v`. Checked the logic with a Python cycle model |
| 3 | Install a simulator and verify | Installed Icarus Verilog 13.0 in the conda environment `tt-sim`. Compared before and after with a testbench that contains a flash model |
| 4 | Apply the declaration-order clean-up | Moved 12 `assign` lines below the declarations. Re-checked compilation and simulation on the repository file itself |
| 5 | Collect the material and write the report | Built this folder, re-ran the simulations to produce logs, wrote the Korean and English reports |

Where the analysis numbers come from:

- 90 frames were taken from the video at 0.25 s intervals and the screen area was registered to the 80×60 grid. 60 of them matched the flash data with an edge correlation of 0.8 or more (maximum 0.99).
- The measured playback rate is 24.29 fps, matching the theoretical 24.27 fps for a 31.5 MHz clock. The clock itself is fine.

## 3. Problems in the previous build

"Previous build" is covered in two senses. Sections 3.1 and 3.2 are behavioural problems of the fabricated TT07 chip (the original source). Section 3.3 is the error when compiling the original source.

### 3.1 Brightness depends on the number of lit pixels

**Cause.** Line 111 of the original outputs `color_off` during blanking as well.

```verilog
assign rrggbb = activevideo_q &&  data_row[79 - x_block] ? color_on : color_off;
```

In the front porch, sync and back porch, where `activevideo_q` is 0, this expression evaluates to `color_off`. That is harmless when `color_off` is black (`ui_in[4:2]` = 000), but any other colour puts that colour's voltage on the RGB lines during blanking.

**The setting in the video.** The picture on the screen was the inverse of the flash data, so `color_off` was the bright colour and `color_on` was black. In the figure below, the left panel of each group is the observed screen and the middle panel is the flash data inverted.

![Observed screen, flash data (inverted), error positions](evidence/observed_vs_flash_errors.png)

**What happens in the monitor.** A VGA monitor uses the voltage during blanking as its black reference. With blanking at the white level, a row that is entirely white cannot be told apart from blanking and looks dark, and the more black pixels a row has, the brighter its white looks. This part is inferred from the symptoms; the inside of the monitor was not measured.

**Measurement.** The brightness of "white" in a row correlates at 0.88 with the fraction of black pixels in the preceding 8 or so block rows (about 64 scan lines).

| Fraction of black pixels in recent rows | Relative brightness of "white" (brightest row of the frame = 1) |
|---|---|
| 0–3% | 0.14 |
| 3–10% | 0.29 |
| 10–20% | 0.46 |
| 20–35% | 0.66 |
| 35–50% | 0.86 |
| 50–70% | 0.90 |
| 70% and above | 0.95 |

The almost black screen at 2.4–4 s of the video is source frames 0–35, which should be entirely white with that setting. Below is the frame at 21 s: the all-white rows at the top and bottom are dark, and only the rows that contain the black figure are bright.

![Video at 21 s](evidence/video_t21s.jpg)

### 3.2 Horizontal-bar noise

**Nature.** The bars are one block row (8 pixels) high and appear for only one or two refreshes. The display logic is not at fault; the SPI read that is repeated on every refresh returns wrong data. Of 3,600 observed rows (60 frames × 60 rows), at most about 10% showed an error. That figure is an upper bound that includes false detections from reflections on the screen.

![Video at 1 s](evidence/video_t01s.jpg)

**Error forms.** About 120 error rows could be classified by pattern.

| Form | Rows | Interpretation |
|---|---|---|
| Shifted left by 4 blocks (including rows where only the right edge shows the next row's audio bits) | 80 | The flash counted 1 extra clock |
| Shifted left by 8, 12 or 16 blocks | 14 | The flash counted 2–4 extra clocks |
| Shifted right by 4, 12 or 16 blocks | 10 | The flash counted fewer clocks |
| Isolated nibble-aligned bar, or only the left edge wrong | 16 | Individual nibble misread |

Left shifts are about 78% (4-block shifts about 67%). A left shift means the data came out one nibble early, so it is not the kind of error a late sampling point produces. It corresponds to an extra edge on the clock input of the flash (double clocking).

**Fixed-position errors.** Bars where the value is inverted recur across many frames at blocks x = 12–19 and 44–51 (around the 8th and 12th byte boundaries of a row). That makes them systematic errors, not random noise, but the exact mechanism was not identified.

**Likely causes.**

- The SPI clock is close to the output limit. `spi_clk = ~clk && spi_clk_on` on line 82 of the original sends the 31.5 MHz clock straight out through combinational logic, and the Tiny Tapeout documentation gives 33 MHz as the limit for output pins.
- The wiring is long. In the photo the flash is reached through jumper wires of 20 cm or more and a breadboard, and no decoupling capacitor is visible next to the flash.
- The sampling margin is small. The original samples 1 clock (31.7 ns) after the flash launches the data. Adding the round-trip latency measured in the TT documentation (up to about 20 ns), the flash output delay (about 6 ns, a datasheet value quoted from memory that should be checked) and the wire delay leaves only a few ns.
- The piezo is connected directly to output pins, and the audio output toggles just before each SPI read. Only a weak correlation with errors was seen (13.7% of rows with a toggle, 9.7% without).

### 3.3 Compile error (use before declaration)

Icarus Verilog 13.0 treats a net or reg that is used before its declaration as an error and has no option to relax that. The original source uses the following signals before declaring them.

`hsync_q`, `vsync_q`, `spi_sel`, `spi_clk`, `spi_sel_on`, `spi_clk_on`, `spi_oe`, `sound_p_pcm`, `sound_n_pcm`, `sound_p_pwm`, `sound_n_pwm`

This produces 15 "Unable to bind" errors and the compilation fails. The full error messages are in [simulation/compile_original_icarus13.log](simulation/compile_original_icarus13.log). The GitHub `test` workflow may fail with the same error depending on the Icarus version installed on the runner (this was not checked directly).

### 3.4 Other observations (not changed)

- At about 2.3 s in the video, playback jumps from source frame 2576 back to frame 0. Unless the reset button was pressed on purpose, this is a separate issue to look into.
- The reset block (now line 126) is an `if … end` that is not followed by `else`, so the assignments after it override the reset values even while reset is held. It is not the cause of the symptoms here and was left alone.

## 4. Fixes

### 4.1 On the existing TT07 chip and board

The inside of the chip cannot be changed, so the remedy is input settings and wiring. The hardware measures below are recommendations and were not tried on the board.

| Problem | Measure |
|---|---|
| Brightness | Set `ui_in[4:2]` (color_off) to 000. Set `ui_in[7:5]` (color_on) to the colour you want. Black and white then match the source. |
| Brightness (if the inverted picture is wanted) | Invert the `> 100` condition in `bit_dump_8060_wav.py`, regenerate the bin and reprogram the flash. Keep `color_off` at 000. |
| Noise | Add 100 nF (plus 1–10 µF if possible) right at the VCC and GND pins of the flash. |
| Noise | Shorten the wires to 5 cm or less and put a 33–47 Ω series resistor in the CLK line at the chip end. |
| Noise | Put a series resistor of about 1 kΩ in line with the piezo. |
| Noise (diagnostic) | Try lowering the clock to about 25 MHz. If the noise disappears, a timing or signal-quality problem is confirmed. Whether the monitor accepts that timing was not checked. |

### 4.2 Verilog changes (applied)

The complete difference is in [changes/tt_vga_player.diff](changes/tt_vga_player.diff) (37 lines added, 16 removed). Line numbers refer to `src/tt_vga_player.v` after the changes.

**(1) Blanking forced to black — line 121**

```verilog
assign rrggbb = !activevideo_q ? 6'b000000 :
                data_row[79 - x_block] ? color_on : color_off;
```

Blanking is black whatever colour `color_off` is set to.

**(2) SPI clock divided to clk/2 — lines 74–75, 172–182, 270**

```verilog
reg spi_clk_q;
reg spi_phase;
assign spi_clk = spi_clk_q;

// inside the always block
if (cache_done == 0) begin
    spi_phase <= ~spi_phase;
    spi_clk_q <= (spi_phase == 1'b0) ? spi_clk_on : 1'b0;
end else begin
    spi_phase <= 1'b0;
    spi_clk_q <= 1'b0;
end

if (cache_done == 0 && spi_phase == 1'b1) begin
    // existing SPI state machine (body unchanged)
end else if (cache_done == 1) begin
    // existing end-of-transfer handling
end
```

- `spi_clk` becomes a register output at 15.75 MHz with a 50% duty cycle.
- The state machine advances one bit only on the edge where `spi_clk` falls. The body of the state machine and the address calculation are unchanged.
- Read data is sampled 2 clocks after the flash launches it, so the allowed round-trip delay grows from about 31.7 ns to about 63.5 ns.
- One read finishes at hc = 152, inside horizontal blanking (hc < 192).
- The number of clocks per transaction goes from 73 to 72 (the extra trailing clock is gone).

**(3) 12 `assign` lines moved — lines 103–116**

The `assign` statements for `uo_out[0..7]`, `uio_out`, `uio_oe`, `spi_clk` and `spi_sel` were moved below the declarations (just above the `VgaSyncGen` instance). The lines themselves are unchanged; only their position differs. This removes the compile error of section 3.3.

### 4.3 What the changes fix and what they do not

- The blanking change removes the cause of 3.1 directly.
- The SPI divider improves the timing margin and the clock waveform. Double clocking is also related to edge ringing on long wires, so the wiring measures of 4.1 are still needed.
- The cause of the fixed-position errors (3.2) was not identified, so it cannot be claimed that this change removes them.

## 5. Simulation

### 5.1 Environment and method

- Simulator: Icarus Verilog 13.0, installed in the conda environment `tt-sim` (3.8 MB download, 22 MB installed). conda-forge has no Apple Silicon package, so the Intel build runs under Rosetta.
- Testbench: [simulation/tb_flash.v](simulation/tb_flash.v)
  - Flash behavioural model: `6Bh` command, 24 address bits, 8 dummy clocks, then one nibble on every falling edge of `spi_clk`. The data is the first 8 frames of the real flash image ([simulation/mem.hex](simulation/mem.hex)).
  - Delay model: separate delays for chip to flash, flash output (6 ns), and flash to chip. While the data is changing the model drives X, so sampling at the wrong moment shows up.
  - Screen check: position is counted from HSYNC/VSYNC on the `uo_out` pins, and every pixel of the active area is compared with the value computed from the flash data. In blanking the RGB value is checked to be 000000.
  - SPI check: command value, clocks per transaction, high and low width of the clock, and whether the clock is low when CS changes.
- "Before" design: the original does not compile with Icarus 13, so [simulation/tt_vga_player_original_reordered.v](simulation/tt_vga_player_original_reordered.v) was used, which is the original with only the 12 `assign` lines moved.
- "After" design: [changes/tt_vga_player_modified.v](changes/tt_vga_player_modified.v), the same file as `src/tt_vga_player.v`.

### 5.2 Results

The full log is in [simulation/results.log](simulation/results.log). The round-trip delay is the sum of chip to flash, the 6 ns flash output delay, and flash to chip. Each run covers 7 refreshes (frames 0 and 1 three times each and frame 2 once), except H which covers 1.

| Run | Design | Colour setting | Round-trip delay | Wrong active pixels / checked | Non-black blanking samples / total | Clocks per transaction | Minimum clock high/low width |
|---|---|---|---|---|---|---|---|
| A | before | on = white, off = black | 26 ns | 0 / 2,150,400 | 0 / 878,080 | 73 | 15.9 ns |
| B | before | on = black, off = white | 26 ns | 0 / 2,150,400 | 878,080 / 878,080 | 73 | 15.9 ns |
| C | before | on = white, off = black | 34 ns | 2,150,400 / 2,150,400 | 0 / 878,080 | 73 | 15.9 ns |
| D | after | on = white, off = black | 26 ns | 0 / 2,150,400 | 0 / 878,080 | 72 | 31.7 ns |
| E | after | on = black, off = white | 26 ns | 0 / 2,150,400 | 0 / 878,080 | 72 | 31.7 ns |
| F | after | on = white, off = black | 34 ns | 0 / 2,150,400 | 0 / 878,080 | 72 | 31.7 ns |
| G | after | on = white, off = black | 56 ns | 0 / 2,150,400 | 0 / 878,080 | 72 | 31.7 ns |
| H | after | on = white, off = black | 66 ns | 307,200 / 307,200 | 0 / 125,440 | 72 | 31.7 ns |

- A checks the testbench itself: the "before" design matches on every pixel under normal conditions.
- B reproduces the bug of 3.1: with the setting seen in the video, every blanking sample is non-black. In E, after the change, all of them are black.
- C shows the timing limit of the "before" design: the read breaks once the round-trip delay exceeds 1 clock (31.7 ns). In F and G the "after" design is correct up to 56 ns.
- H confirms the limit of the "after" design: it breaks beyond 2 clocks (63.5 ns), as intended by the design.
- "All pixels wrong" in C and H is counted that way because the flash model drives X during the invalid window. On a real chip this would appear as shifted or corrupted rows.
- In every run the command was `0x6B` and the clock was always low when CS changed. There were 458 transactions per run (68 in H).

### 5.3 Python cycle model (secondary check)

This is the logic transcribed into Python, used before the simulator was installed. It is not a Verilog simulation; section 5.2 is the main evidence. The script is [simulation/spi_cycle_model.py](simulation/spi_cycle_model.py) and its output is [simulation/spi_cycle_model.log](simulation/spi_cycle_model.log).

- Modified logic: 0 wrong rows for round-trip delays of 0.1–1.9 clocks (3–60 ns), broken at 2.1 clocks (67 ns).
- Original logic: correct up to 0.9 clocks (29 ns), broken at 1.1 clocks (35 ns).
- Over 4 refreshes (frame 0 three times, frame 1 once) all 260 row transfers were correct, and the address sequence at the frame change was the same as before.

### 5.4 How to re-run

Run the commands below from this folder. The first takes about 4 minutes and rewrites `simulation/results.log`.

```bash
./simulation/run_sim.sh
```

```bash
python3 simulation/spi_cycle_model.py
```

If `iverilog` is somewhere else, point the `IVBIN` environment variable at its folder. To remove the conda environment that was installed, use the command below.

```bash
conda env remove -n tt-sim
```

## 6. Not verified

- Synthesis and the GDS flow (OpenLane) were not run. Area and timing reports were not checked.
- The effect on real hardware can only be confirmed by a new fabrication or on an FPGA. The simulation verifies the logic and the timing margin; it does not model ringing on the wires or supply noise.
- The audio outputs (PCM/PWM) were not part of the simulation checks. That logic was not changed.
- `ui_in[1]` = 1 (the VGA clock PMOD pinout) was not checked. The checker only looks at the Tiny VGA pinout.
- `cocotb` was not installed, so the Makefile test in the repository's `test/` folder was not run. Only compilation together with `test/tb.v` was checked (0 errors with both `-g2005` and `-g2012`).
- `docs/info.md` describes the fabricated chip and was not modified. Note that the source now differs from the silicon.

## 7. Contents of this folder

| Path | Contents |
|---|---|
| `report_ko.md`, `report_en.md` | This report (Korean, English) |
| `changes/tt_vga_player_original.v` | Source before the changes. Identical to the file on GitHub `main` |
| `changes/tt_vga_player_modified.v` | Source after the changes. Identical to `src/tt_vga_player.v` |
| `changes/tt_vga_player.diff` | Difference between the two (unified diff) |
| `simulation/tb_flash.v` | Testbench with the flash model and the screen checker |
| `simulation/mem.hex` | First 8 frames of the flash image |
| `simulation/VgaSyncGen.v` | Copy of `src/VgaSyncGen.v` (unchanged) |
| `simulation/tt_vga_player_original_reordered.v` | The original with only the 12 `assign` lines moved (for simulating the "before" design) |
| `simulation/run_sim.sh` | Script that re-runs every run of section 5.2 |
| `simulation/results.log` | Log of the runs of section 5.2 |
| `simulation/compile_original_icarus13.log` | Error messages from compiling the original with Icarus 13 |
| `simulation/spi_cycle_model.py`, `.log` | Python cycle model and its output |
| `evidence/observed_vs_flash_errors.png` | Observed screen, flash data (inverted), and error positions |
| `evidence/video_t01s.jpg`, `video_t21s.jpg` | Frames of the demo video at 1 s and 21 s |

## 8. References

- [Tiny Tapeout GPIO specifications](https://tinytapeout.com/specs/gpio) — 33 MHz output limit, measured round-trip latency
- [Tiny Tapeout clock specifications](https://tinytapeout.com/specs/clock/)
- [mole99/tiny-vga](https://github.com/mole99/tiny-vga) — Tiny VGA Pmod circuit
