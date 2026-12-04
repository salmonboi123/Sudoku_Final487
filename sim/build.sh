#!/usr/bin/env bash
# Build and run the virtual Nexys A7 for sudoku_top.sv (run from inside WSL)
set -euo pipefail
cd "$(dirname "$0")"

RTL=../final_project_sudoku.srcs/sources_1/imports/Downloads/sudoku_top.sv

verilator --cc --exe --build -j 0 \
  -O3 --x-assign fast --x-initial fast --noassert -Wno-fatal \
  --top-module sudoku_top \
  "$RTL" sim_main.cpp \
  -CFLAGS "-O3 $(sdl2-config --cflags)" \
  -LDFLAGS "$(sdl2-config --libs)"

./obj_dir/Vsudoku_top
