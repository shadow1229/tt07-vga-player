#!/bin/bash
# Re-runs every Verilog simulation quoted in the report and writes results.log.
# Needs Icarus Verilog (iverilog + vvp). Set IVBIN to the folder that holds them if they
# are not on PATH, e.g.  IVBIN=/opt/anaconda3/envs/tt-sim/bin ./run_sim.sh
cd "$(dirname "$0")" || exit 1
if [ -z "${IVBIN:-}" ]; then
  if [ -x /opt/anaconda3/envs/tt-sim/bin/iverilog ]; then IVBIN=/opt/anaconda3/envs/tt-sim/bin
  else IVBIN=$(dirname "$(command -v iverilog)"); fi
fi
ORIG_RAW=../changes/tt_vga_player_original.v      # exactly as on GitHub
ORIG=tt_vga_player_original_reordered.v           # same logic, compilable with Icarus 13
NEW=../changes/tt_vga_player_modified.v           # same as src/tt_vga_player.v
SYNC=VgaSyncGen.v
INV="-DUI=8'b000_111_0_0"                         # color_on = black, color_off = white (setting seen in the demo video)
run() { # label, source, extra defines...
  label=$1; src=$2; shift 2
  "$IVBIN/iverilog" -g2005 "$@" -o sim.vvp tb_flash.v "$src" $SYNC 2>&1 | head -3
  start=$(date +%s)
  out=$("$IVBIN/vvp" -n sim.vvp 2>&1 | grep -E "RESULT|mismatch|rror" | head -4)
  echo "[$label] ($(( $(date +%s) - start )) s)"
  echo "$out" | sed 's/^/    /'
}
{
  echo "# simulator: $("$IVBIN/iverilog" -V 2>&1 | head -1)"
  echo "# date: $(date '+%Y-%m-%d %H:%M')"
  echo "# delays are the total round trip: chip->flash + flash tCLQV(6 ns) + flash->chip"
  echo
  echo "## 1. Compile check (no simulation)"
  "$IVBIN/iverilog" -g2005 -o /dev/null tb_flash.v $ORIG_RAW $SYNC > compile_original_icarus13.log 2>&1
  echo "original as on GitHub : exit=$? , $(grep -c 'error: Unable to bind' compile_original_icarus13.log) use-before-declaration errors (see compile_original_icarus13.log)"
  "$IVBIN/iverilog" -g2005 -o /dev/null tb_flash.v $NEW $SYNC > compile_modified.log 2>&1
  echo "modified              : exit=$? , $(grep -c 'error' compile_modified.log) errors"
  echo
  echo "## 2. Original logic (assign lines reordered only)"
  run "A original  color_on=white color_off=black  26 ns" $ORIG
  run "B original  color_on=black color_off=white  26 ns" $ORIG "$INV"
  run "C original  color_on=white color_off=black  34 ns" $ORIG -DD_OUT=14.0 -DD_IN=14.0
  echo
  echo "## 3. Modified source"
  run "D modified  color_on=white color_off=black  26 ns" $NEW
  run "E modified  color_on=black color_off=white  26 ns" $NEW "$INV"
  run "F modified  color_on=white color_off=black  34 ns" $NEW -DD_OUT=14.0 -DD_IN=14.0
  run "G modified  color_on=white color_off=black  56 ns" $NEW -DD_OUT=25.0 -DD_IN=25.0
  run "H modified  color_on=white color_off=black  66 ns (beyond 2 clk: expected to fail, 1 refresh)" $NEW -DD_OUT=30.0 -DD_IN=30.0 -DNREFRESH=1
} > results.log 2>&1
rm -f sim.vvp compile_modified.log
cat results.log
