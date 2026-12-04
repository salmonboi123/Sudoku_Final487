// ============================================================================
// Virtual Nexys A7-100T for sudoku_top.sv
//   Verilator runs the RTL cycle by cycle; this wrapper acts as the VGA
//   monitor (SDL window), the 5 push buttons, CPU_RESETN, and the Pmod KYPD.
//
// Laptop controls
//   Arrow keys      -> BTNU / BTND / BTNL / BTNR   (move cursor)
//   0-9 (or numpad) -> Pmod KYPD keys 0-9         (write / clear a cell)
//   Space           -> BTNC                       (clear your entries)
//   R               -> CPU_RESETN                 (reset the board)
//   Esc / close     -> quit
// ============================================================================
#include <SDL2/SDL.h>
#include <verilated.h>
#include "Vsudoku_top.h"

#include <cstdint>
#include <cstdio>
#include <memory>
#include <vector>

static const int W = 640, H = 480;

// The RTL debouncer needs 2^20 (~1.05M) stable cycles, and the keypad scanner
// needs ~3 full scans (~1.6M cycles), so each key press is held for a fixed
// number of simulated cycles instead of for however long your finger is down.
static const uint64_t BTN_HOLD = 1500000;
static const uint64_t KEY_HOLD = 2500000;

// Pmod KYPD position (col*4 + row, COL1/ROW1 = 0) for keys 0-9.
// Matches KEYMAP in kypd_scan:  1 2 3 A / 4 5 6 B / 7 8 9 C / 0 F E D
static const int DIGIT_TO_IDX[10] = {
    0 * 4 + 3,  // 0 -> COL1 ROW4
    0 * 4 + 0,  // 1 -> COL1 ROW1
    1 * 4 + 0,  // 2 -> COL2 ROW1
    2 * 4 + 0,  // 3 -> COL3 ROW1
    0 * 4 + 1,  // 4 -> COL1 ROW2
    1 * 4 + 1,  // 5 -> COL2 ROW2
    2 * 4 + 1,  // 6 -> COL3 ROW2
    0 * 4 + 2,  // 7 -> COL1 ROW3
    1 * 4 + 2,  // 8 -> COL2 ROW3
    2 * 4 + 2,  // 9 -> COL3 ROW3
};

enum { B_C, B_U, B_D, B_L, B_R, B_RST, NBTN };

int main(int argc, char** argv) {
    const std::unique_ptr<VerilatedContext> ctx{new VerilatedContext};
    ctx->commandArgs(argc, argv);
    const std::unique_ptr<Vsudoku_top> top{new Vsudoku_top{ctx.get()}};

    if (SDL_Init(SDL_INIT_VIDEO) != 0) {
        std::fprintf(stderr, "SDL_Init failed: %s\n", SDL_GetError());
        return 1;
    }
    SDL_Window* win = SDL_CreateWindow("Nexys A7 Sudoku (Verilator)",
                                       SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
                                       W, H, SDL_WINDOW_RESIZABLE);
    SDL_Renderer* ren = SDL_CreateRenderer(win, -1, 0);
    SDL_RenderSetLogicalSize(ren, W, H);
    SDL_Texture* tex = SDL_CreateTexture(ren, SDL_PIXELFORMAT_ARGB8888,
                                         SDL_TEXTUREACCESS_STREAMING, W, H);
    std::vector<uint32_t> fb(W * H, 0xFF000000u);

    uint64_t hold[NBTN] = {0};
    uint64_t key_hold = 0;
    int key_idx = 0;

    // idle inputs
    top->CPU_RESETN = 1;
    top->BTNC = top->BTNU = top->BTND = top->BTNL = top->BTNR = 0;
    top->KYPD_ROW = 0xF;  // pull-ups: no key pressed
    top->CLK100MHZ = 0;
    top->eval();

    int prev_hs = 1, prev_vs = 1;
    long px_clk = 0;  // clocks since the last HSYNC rising edge
    long y = -1000;   // current visible line (negative = blanking)
    uint64_t cyc = 0, frames = 0;
    uint32_t t_last = SDL_GetTicks();
    bool running = true;

    auto poll_input = [&]() {
        SDL_Event e;
        while (SDL_PollEvent(&e)) {
            if (e.type == SDL_QUIT) running = false;
            if (e.type != SDL_KEYDOWN || e.key.repeat) continue;
            SDL_Keycode k = e.key.keysym.sym;
            switch (k) {
                case SDLK_ESCAPE: running = false; break;
                case SDLK_UP:     hold[B_U] = BTN_HOLD; break;
                case SDLK_DOWN:   hold[B_D] = BTN_HOLD; break;
                case SDLK_LEFT:   hold[B_L] = BTN_HOLD; break;
                case SDLK_RIGHT:  hold[B_R] = BTN_HOLD; break;
                case SDLK_SPACE:  hold[B_C] = BTN_HOLD; break;
                case SDLK_r:      hold[B_RST] = BTN_HOLD; break;
                default: {
                    int d = -1;
                    if (k >= SDLK_0 && k <= SDLK_9) d = k - SDLK_0;
                    else if (k >= SDLK_KP_1 && k <= SDLK_KP_9) d = k - SDLK_KP_1 + 1;
                    else if (k == SDLK_KP_0) d = 0;
                    if (d >= 0) { key_idx = DIGIT_TO_IDX[d]; key_hold = KEY_HOLD; }
                }
            }
        }
    };

    while (running && !ctx->gotFinish()) {
        // ---- drive inputs -------------------------------------------------
        top->BTNC = hold[B_C] > 0;
        top->BTNU = hold[B_U] > 0;
        top->BTND = hold[B_D] > 0;
        top->BTNL = hold[B_L] > 0;
        top->BTNR = hold[B_R] > 0;
        top->CPU_RESETN = hold[B_RST] > 0 ? 0 : 1;

        // keypad matrix: a held key pulls its ROW low only while the scanner
        // drives that key's COL low (KYPD_COL is active-low)
        uint8_t row = 0xF;
        if (key_hold > 0) {
            int c = key_idx / 4, r = key_idx % 4;
            if (!((top->KYPD_COL >> c) & 1)) row &= ~(1u << r);
        }
        top->KYPD_ROW = row;

        // ---- one 100 MHz clock cycle -------------------------------------
        top->CLK100MHZ = 1; top->eval();
        top->CLK100MHZ = 0; top->eval();
        ++cyc;
        for (auto& h : hold) if (h) --h;
        if (key_hold) --key_hold;

        // ---- VGA monitor --------------------------------------------------
        int hs = top->VGA_HS, vs = top->VGA_VS;

        if (vs && !prev_vs) {  // end of VSYNC pulse -> 33 back-porch lines
            y = -33;
            SDL_UpdateTexture(tex, nullptr, fb.data(), W * sizeof(uint32_t));
            SDL_RenderClear(ren);
            SDL_RenderCopy(ren, tex, nullptr, nullptr);
            SDL_RenderPresent(ren);
            poll_input();

            ++frames;
            uint32_t now = SDL_GetTicks();
            if (now - t_last >= 1000) {
                char title[128];
                std::snprintf(title, sizeof title,
                              "Nexys A7 Sudoku (Verilator) - %.1f fps%s",
                              frames * 1000.0 / (now - t_last),
                              top->LED ? " - SOLVED!" : "");
                SDL_SetWindowTitle(win, title);
                frames = 0;
                t_last = now;
            }
        }

        if (hs && !prev_hs) {  // end of HSYNC pulse -> 48 back-porch pixels
            ++y;
            px_clk = 0;
        } else {
            ++px_clk;
        }

        long x = px_clk / 4 - 48;  // 4 system clocks per 25 MHz pixel
        if (y >= 0 && y < H && x >= 0 && x < W) {
            uint32_t r = top->VGA_R * 17, g = top->VGA_G * 17, b = top->VGA_B * 17;
            fb[y * W + x] = 0xFF000000u | (r << 16) | (g << 8) | b;
        }
        prev_hs = hs;
        prev_vs = vs;

        // keep the window responsive even if VGA sync is broken
        if ((cyc & 0x3FFFFF) == 0) poll_input();
    }

    top->final();
    SDL_DestroyTexture(tex);
    SDL_DestroyRenderer(ren);
    SDL_DestroyWindow(win);
    SDL_Quit();
    return 0;
}
