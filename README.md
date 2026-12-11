# Sudoku_Final487
Repo for Group 26 Final Project: Sudoku on a NEXYS A7 100T FPGA

# Introduction
<img width="1280" height="1280" alt="Sudoku_Puzzle_by_L2G-20050714_standardized_layout svg" src="https://github.com/user-attachments/assets/c934e0c3-a2b5-4456-b3d1-bd026c681242" />
  &emsp; The modern-day Sudoku originated in 1979 where it was published by Dell magazines as “Number Place”. Following more classic versions like the French “Magic Squares" and Japanese “Sūji wa dokushin ni kagiru”, the Sudoku we know and love 
  today is a combinatorial, logic based number placement puzzle. To solve a 9x9 puzzle, your objective is to fill each column, row, and 3x3 subgrid with all of the digits from 1-9. No single digit can repeat on the same column, row, and 3x3 subgrid.
  
 &emsp; Our FPGA implemented Sudoku puzzle follows the same rules as the modern puzzles and was made by applying the techniques and ideas learned through hands-on experience during Digital System Design laboratory activities.

## Overview
<img width="1440" height="1920" alt="e6e86c21-1e08-44b1-86b7-dcfe9003a95f" src="https://github.com/user-attachments/assets/89091c81-258a-458d-b925-8c008fb11bac" />

A playable 9×9 Sudoku written in SystemVerilog for the Digilent Nexys A7-100T FPGA board. The game draws on a VGA monitor, takes input from a Pmod KYPD hex keypad and the board's push-buttons, generates random puzzles, and includes a hardware backtracking solver.

## Features

- 640×480 @ 60 Hz VGA output with a 450×450 grid
- Digit entry from a 16-key hex keypad
- Real-time rule checking: clashing digits turn red
- Random, always-solvable puzzle generator (keypad **B**)
- Hardware backtracking solver (keypad **A**) that keeps your correct entries and recovers from wrong ones
- Slow mode on SW0 to watch the solver place digits and backtrack
- Solver status shown on the LEDs

## Hardware

| Part | Notes |
|---|---|
| Digilent Nexys A7-100T | FPGA part `xc7a100tcsg324-1` |
| Digilent Pmod KYPD | Plugged into the **top row** of Pmod port **JA** |
| VGA monitor and cable | VGA input required (HDMI needs an active VGA-to-HDMI converter) |
| Micro-USB cable | Power and programming |
<img width="359" height="254" alt="Digilent_Nexys_A7-100T" src="https://github.com/user-attachments/assets/2754ed8a-8eb7-4f21-8ef4-b3f95b6e4ca8" />

<a href="https://www.tequipment.net/Digilent/Nexys-A7-100T/FPGA/?Source=googleshopping&gad_source=1&gad_campaignid=23544119683&gbraid=0AAAAA9blpJWpxIb3RIls65rp3tNWsbwYo&gclid=CjwKCAiA8t7YBhB2EiwAzCSaBMgyVH3syqrxsoTLs6WseTuY1kpns3QXhab5u3kcu4FRYLzggX90dxoCYTEQAvD_BwE">Digilent Nexys A7-100T</a>

<img width="400" height="400" alt="410-195_sml(200x200)" src="https://github.com/user-attachments/assets/ef161b06-65ff-4e42-9ce0-43bc711347b5" />

<a href="https://www.digikey.com/en/products/detail/digilent-inc/410-195/3902802?gclsrc=aw.ds&gad_source=1&gad_campaignid=20243136172&gbraid=0AAAAADrbLlgp6JQiE6BkBUx2bNePE6wyu&gclid=CjwKCAiA8t7YBhB2EiwAzCSaBD7ULuYFgHsP9PlIzcTPLPH5rzCiqh_X8uVToBkycM8UuHK1UPDDBhoCTWoQAvD_BwE">Digilent Pmod KYPD</a>

<img width="400" height="400" alt="images" src="https://github.com/user-attachments/assets/c03dd2c4-82e3-42e5-b51e-1722c1985f15" />

<a href="https://www.walmart.com/ip/VGA-Cable-Rankie-VGA-to-VGA-Monitor-Cable-6-Feet-Black-R1340/923483181">VGA Cable</a>

<img width="400" height="400" alt="large_39ca6837-9aab-40dd-9499-eb6e9a8cec77" src="https://github.com/user-attachments/assets/66268855-92df-4ef0-b19d-e80ed35d02b0" />

<a href="https://www.instacart.com/products/21891607-onn-black-micro-usb-to-usb-cable-3-ft?retailer_id=1487&product_id=21891607&region_id=44268571301&utm_medium=sem_shopping&utm_source=instacart_google&utm_campaign=ad_demand_shopping_mixed_electronics_all-non-ca_evergreen&utm_content=accountid-8145171519_campaignid-16575136966_adgroupid-138118948921_device-c&utm_term=targetid-pla-2465439008386_locationid-9003488_adtype-pla_productchannel-online_merchantid-253292496_storecode-_productid-21891607&gad_source=1&gad_campaignid=16575136966&gbraid=0AAAAADO98hZ_Av5mkSGt-zjTO738bOOgO&gclid=CjwKCAiA8t7YBhB2EiwAzCSaBHZw0BGfptsIvJeRWw-SBfLee_eh57oUJeVAHY9dFKaRVOPiiluuBxoCjk0QAvD_BwE">Micro-USB cable</a>

## Controls

| Input | Action |
|---|---|
| BTNU / BTND / BTNL / BTNR | Move the cursor (wraps at the edges) |
| Keypad 1–9 | Write that digit in the cursor cell (clues are locked) |
| Keypad 0 | Clear the cursor cell |
| Keypad A | Solve the board |
| Keypad B | New random puzzle |
| BTNC | Delete the digit in the cursor cell |
| CPU RESET (red) | Clear all of your entries; also stops a running solve |
| SW0 | Solver slow mode (one step every ~10 ms) |

## Display

| Colour | Meaning |
|---|---|
| White digit | Clue (cannot be changed) |
| Cyan digit | Your entry |
| Yellow digit | Placed by the solver |
| Red digit | Clashes with its row, column or 3×3 box |
| Green border, all LEDs on | Puzzle solved |
| Red border | Solver found no answer |

| LED | Meaning |
|---|---|
| LED15 | Solver running |
| LED14 | No answer found |
| LED13 | Solver had to clear your entries |

## Requirements

### FPGA build

- A computer that can run AMD/Xilinx Vivado.
- A Nexys A7-100T board and a USB programming cable.
- A VGA display and compatible keypad connected to the board.

The repository does not specify a required Vivado version. Use a version that supports the Artix-7 FPGA on the Nexys A7-100T.

### Optional software simulation

The simulation script is intended for WSL/Linux and requires:

- Git
- Verilator
- SDL2 development files
- A C++ compiler and build tools

On Ubuntu or WSL Ubuntu, install the packages with:

```bash
sudo apt update
sudo apt install git build-essential verilator libsdl2-dev pkg-config
```

## Get the source code

The repository is private, so your GitHub account must have access to clone it.

```bash
git clone https://github.com/salmonboi123/Sudoku_Final487.git
cd Sudoku_Final487
```

## Build the FPGA bitstream with Vivado

There is no checked-in Vivado `.xpr` project or Tcl build script. Create a Vivado project and add the source files manually.

1. Open Vivado and select **Create Project**.
2. Choose a project name and location.
3. Select **RTL Project**. You can leave **Do not specify sources at this time** unchecked if you want to add the files during project creation.
4. Select the **Nexys A7-100T** board if it is available in Vivado. Otherwise, select the FPGA part used by that board: `xc7a100tcsg324-1`.
5. Add these SystemVerilog design sources:

   ```text
   final_project_sudoku.srcs/sources_1/imports/Downloads/debounce.sv
   final_project_sudoku.srcs/sources_1/imports/Downloads/puzzle_generator.sv
   final_project_sudoku.srcs/sources_1/imports/Downloads/sudoku_top.sv
   final_project_sudoku.srcs/sources_1/new/keypad.sv
   final_project_sudoku.srcs/sources_1/new/rule_check.sv
   final_project_sudoku.srcs/sources_1/new/solver.sv
   final_project_sudoku.srcs/sources_1/new/vga_draw.sv
   final_project_sudoku.srcs/sources_1/new/vga_sync.sv
   ```

6. Add this constraints file as a **Constraints** source:

   ```text
   final_project_sudoku.srcs/constrs_1/new/sudoku.xdc
   ```

   Do not add both `.xdc` files in the repository unless you have checked that their constraints do not conflict. The `new/sudoku.xdc` file is the constraints file paired with the current source layout.

7. Set the design's top module to `sudoku`. Although the top-level source file is named `sudoku_top.sv`, its module declaration is `module sudoku`.
8. In Vivado, run **Run Synthesis**, then **Run Implementation**.
9. After implementation completes, select **Generate Bitstream**.
10. Connect the Nexys A7-100T, open **Hardware Manager**, connect to the target, and select **Program Device**. Choose the generated `.bit` file.

## Run the software simulation (optional)

The repository includes a Verilator build script at `sim/build.sh`. From WSL/Linux, the intended command is:

```bash
cd Sudoku_Final487
bash sim/build.sh
```

The script compiles the design and launches an SDL window. The simulation wrapper describes keyboard controls: arrow keys move the cursor, number keys enter digits, **Space** clears player entries, and **R** resets the board.

### Simulation build caveat

The current simulation files appear to disagree about the top module and its port names:

- `sudoku_top.sv` declares `module sudoku` and uses ports such as `clk_100MHz` and `KB_row`.
- `sim/build.sh` asks Verilator to use `--top-module sudoku_top`.
- `sim/sim_main.cpp` expects a generated `Vsudoku_top` model with ports such as `CLK100MHZ` and `KYPD_ROW`.

As a result, the simulation may not compile as checked in. Reconcile the RTL module/port names with the Verilator command and simulation wrapper before relying on this flow. This caveat does not change the Vivado hardware steps above, which use `sudoku` as the top module.

## How it works

| Module | File | Role |
|---|---|---|
| `sudoku` | `sudoku_top.sv` | Top level: timing, board registers, player input, connects everything |
| `keypad` | `keypad.sv` | Scans the Pmod KYPD columns and rows |
| `debounce` | `debounce.sv` | Cleans up push-button presses (~10 ms) |
| `puzzle_generator` | `puzzle_generator.sv` | Shuffles a solved grid with legal swaps, then hides 30 cells |
| `rule_check` | `rule_check.sv` | Finds row, column and box clashes; detects a solved board |
| `solver` | `solver.sv` | Two-pass backtracking state machine (see below) |
| `vga_sync` | `vga_sync.sv` | 640×480 @ 60 Hz sync timing |
| `vga_draw` | `vga_draw.sv` | Draws the grid, digits, cursor and colours |

### Solver
<p align="center">
<img width="250" height="333" alt="bb25ce6e-6e57-48a4-b56b-faed19cf6adb" src="https://github.com/user-attachments/assets/8a1faf3b-77f0-4bcf-a0ba-68cb88c914fc" />
<p align="center">
<img width="1700" height="2200" alt="solver_fsm" src="https://github.com/user-attachments/assets/54ec121e-f2a2-4214-b101-7b19cb0a7b83" />
</p>

- **Pass 1** locks the clues and your entries, and fills only the empty cells. If your digits are correct, they are kept.
- **Pass 2** runs only if pass 1 fails. It clears your entries and solves from the clues alone.
- Legal digits come from 9-bit "used" masks for each row, column and box, so each check is a few logic gates instead of 20 comparisons.
- It takes one step per clock (around 30 µs per solve) or one step every ~10 ms in slow mode.

### Puzzle generator

<!-- TODO: note on randomness (LFSR) and that some puzzles have more than one answer -->

## Repository layout

```text
final_project_sudoku.srcs/
  constrs_1/new/sudoku.xdc       # Nexys A7 pin constraints
  sources_1/
    imports/Downloads/           # Top-level RTL and supporting modules
    new/                         # Keypad, solver, VGA, and rule-check modules
sim/
  build.sh                       # Verilator build/run script
  sim_main.cpp                   # SDL simulation wrapper
```

## Known issues

- The simulation files do not yet match the current top module (see the simulation caveat above).
- The first puzzle after programming the board is always the same; later puzzles from keypad B are random.
- About 1 in 8 generated puzzles has more than one valid answer. The game accepts any valid completion.

## Future work

- Highlight every cell with the same digit as the cursor
- Hint key: fill only the cursor cell from the solver's answer
- Elapsed-time display on the 7-segment digits
- Difficulty selection (number of hidden cells)

## Authors

- Riley Parker
- Val Cooper
- Azhar Pathan
- Claude (Used for Section Headers and Rewording of Select Areas in ReadMe)
