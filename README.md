# GomokuAI-on-FPGA

[中文](README_CN.md)

A human-vs-AI Gomoku game on a Nexys A7-100T FPGA. The AI is a 4-layer INT8 convolutional neural network. The board is shown over VGA and played with the on-board buttons or a PS/2 keyboard.

Final project for the Digital System Design course at SUSTech. I cleaned up and organized the code and uploaded it to GitHub in November 2026.

I made the conceptual diagrams in this README to explain how the design works, and I have already checked their technical details against the code. If you spot any mistakes, please let me know by opening an issue.

<p align="center">
  <img src="docs/images/onboard_start_screen.png" width="48%">
  <img src="docs/images/onboard_aiwin_screen.png" width="48%">
</p>

## Modules and Contributions

Team project with 4 members. As team leader, I ([Weiyao Hu](https://github.com/WeiyaoHu)) was mainly responsible for the CNN inference engine, system integration and timing closure.

| Module | Role | Source |
|---|---|---|
| `GomokuTop` | Top level: clock divide-by-2 + BUFG, input routing, LEDs, wiring | Written by me |
| `NnTop` and sub-modules (`BoardEncoder`, `ConvLayer`, `MacUnit`, `Requant`, `WeightsRom`, `ArgMax225`) | CNN inference engine | Written by me |
| `Gomoku.xdc` | Pin constraints | Written by me |
| `GameFsm` | Game FSM; added the AI handshake (START → WAIT → VALIDATE → SCAN) and the illegal-move fallback | Modified from a teammate's version |
| `WinChecker` | Five-in-a-row check; rewritten for timing closure | Modified from a teammate's version |
| `BoardState` | 15×15 board state | Teammate |
| `Debouncer` ×5, `Ps2Keyboard`, `VgaController`, `BoardRenderer` | Button debounce, PS/2 keyboard, VGA 640×480 display | Peripheral modules |

I also did the model training, INT8 quantization, golden model and bit-exact verification.

## Key Results

| Item | Result |
|---|---|
| Model | 4-layer fully convolutional network (3→16→16→16→1), ~5.1k parameters |
| Training data | Gomocup 2024 games, ~261k samples |
| Top-1 accuracy | FP32 33.3% → INT8 30.15% (random guess: 0.44%) |
| Single inference | ~1.24M clock cycles, ~24.8 ms at 50 MHz |
| Correctness | Bit-exact against a Python golden model on 3/3 test cases |
| NN accelerator resources | 1,998 LUT (3.2%) · 7 BRAM (5.2%) · 6 DSP (2.5%) |
| Full system resources | 9,554 LUT (15.1%) · 1,454 FF (1.15%) · 7 BRAM (5.2%) · 6 DSP (2.5%) |
| Timing | Single 50 MHz clock domain, timing met (WNS +0.026 ns) |
| Power | 0.153 W on-chip (Vivado estimate, 0.055 W dynamic) |

### Vivado Reports (post-implementation)

![Utilization by hierarchy](docs/images/hw_util_hierarchy.png)

![Timing summary](docs/images/hw_timing_summary.png)

<p align="center">
  <img src="docs/images/hw_power_summary.png" width="58%">
  <img src="docs/images/hw_device_floorplan.png" width="38%">
</p>

### Simulation Waveforms (tb_NnTop)

Simulation of the NN engine before integration, at 100 MHz.

![1 test case](docs/images/sim_case1_wave.png)

![3 test cases](docs/images/sim_cases3_wave.png)

## Project Flow

![Project flow](docs/images/project_flow.png)

**Software (Python / PyTorch)**
1. **Dataset**: Gomocup 2024 games (`.psq`); each position is encoded as a 3-channel input (own / opponent / empty), ~261k samples in total.
2. **Training**: a 4-layer fully convolutional network for 225-way next-move prediction.
3. **INT8 post-training quantization (PTQ)**: INT8 weights and INT32 biases, with a fixed-point multiplier `M_INT` to requantize between layers; the model is ~4× smaller.
4. **Golden model**: inference in Python using exactly the same integer arithmetic as the hardware, producing test vectors and expected outputs.

**Hardware (VHDL / Vivado)**

5. **RTL design**: 7 VHDL modules, ping-pong BRAM buffers, INT8 MAC.
6. **Simulation**: bit-exact comparison against the golden model; 2 bugs found and fixed along the way.
7. **Integration**: NnTop connected to the two-player game logic, with an AI handshake and an illegal-move fallback, plus the VGA, button and PS/2 peripherals.
8. **Timing closure**: WinChecker rewritten first, then the clock lowered to 50 MHz.
9. **On-board test**: human vs. human and human vs. AI both work.

**One move at runtime**: the player places a stone with a button or the PS/2 keyboard → debounce → GameFsm writes the empty cell → WinChecker checks for five in a row → in AI mode, GameFsm pulses `ai_start` and NnTop returns `best_idx` after ~25 ms → legality check (scan fallback if illegal) → AI move → live VGA display. Arrow keys only move the cursor; only a successful placement triggers the win check.

## CNN and INT8 Quantization

![INT8 quantization](docs/images/int8_quantization.png)

**PTQ**
- Weights: symmetric, per-tensor, `s_w = max|W| / 127`, `W_q = round(W / s_w)`, range −127…127.
- Activations: the 0/1 input is mapped to 0/127; each layer's max absolute value is measured over 20 batches, `s_out = max|a| / 127`.
- Fold the scales: bias `b_q = round(b / (s_in · s_w))`, stored as INT32 on the same scale as the accumulator; `M = s_in · s_w / s_out`, `M_INT = round(M · 2^24)`.
- Export: `.mem` files (INT8 weights, INT32 biases), with `M_INT` passed as a VHDL generic.

| Layer | conv1 | conv2 | conv3 | policy |
|---|---:|---:|---:|---:|
| `M_INT` | 75,906 | 44,381 | 28,522 | 659,760 |

**On the FPGA**: INT32 accumulation `acc = b_q + Σ x_q · w_q` → multiply by `M_INT` → arithmetic shift right by 24 → saturate to −128…127 → ReLU (none in the policy layer) → INT8 output to the next layer.

## NN Inference Engine (NnTop)

![NnTop architecture](docs/images/nntop_architecture.png)

| Stage | Module | Description | Approx. cycles |
|---|---|---|---:|
| Encode | `BoardEncoder` | 450-bit board → 3-channel one-hot (NnTop first swaps colors to the current player's perspective) | 680 |
| conv1 | `ConvLayer` | 3→16, 3×3 | 119K |
| conv2 | `ConvLayer` | 16→16, 3×3 | 540K |
| conv3 | `ConvLayer` | 16→16, 3×3 | 540K |
| policy | `ConvLayer` | 16→1, 1×1 | 5K |
| ArgMax | `ArgMax225` | highest of 225 scores → `best_idx` | 230 |

- **Top FSM**: `S_IDLE → S_ENCODE → S_CONV1 → S_CONV2 → S_CONV3 → S_POLICY → S_ARGMAX → S_DONE`. Each state starts one sub-module through a start/done handshake and switches the BRAM port muxes.
- **Ping-pong buffers**: two physical buffers, BRAM_A and BRAM_B, alternate between read and write from layer to layer; the policy output goes to a separate BRAM_O (225 × INT8). Only one sub-module runs at a time.
- **ConvLayer**: one parameterized design instantiated 4 times, each instance with its own weight ROM, bias ROM, `MacUnit` and `Requant`. The loop computes all 16 kernels at one position first (they read the same inputs) before moving to the next position, with one MAC per cycle in the inner loop. BRAM and ROM reads take 1 cycle, so the padding and MAC-enable signals are delayed by 1 cycle to stay aligned.

![Conv1 and Conv2 dataflow](docs/images/conv_layer_dataflow.png)

- **Shared inputs and parallelism**: at each position, all 16 kernels read the same input window, so the inputs only need to be fetched once. The current design computes the 16 kernels one after another on a single `MacUnit`. A planned optimization is to instantiate 16 `MacUnit` entities and broadcast the inputs to them, so all 16 output channels are computed in parallel. The 16 accumulator results are latched into 16 registers and fed into a single `Requant` one per cycle, then written back to BRAM in order. `Requant` is a two-stage pipeline that accepts a new value every cycle, so all 16 results are written back in about 18 cycles (16 values plus 2 cycles of pipeline latency). This works because each position takes at least 27 cycles to compute (conv1) and 144 cycles in conv2 and conv3, all longer than the ~18 cycles of write-back, so the write-back overlaps with the next position and does not slow things down; the BRAM layout and the number of `Requant` units stay the same.

## Timing Closure

![Timing closure](docs/images/timing_closure.png)

1. **First implementation at 100 MHz**: WNS = −12.6 ns, worst path in WinChecker.
2. **WinChecker rewritten**: only the newly placed stone is checked, with each direction cut from 14 steps to 4; the four directions changed from a serial if-chain to parallel checks combined by an OR; and the output registered, splitting the long path into two cycles. WNS improved to −4.9 ns, and the worst path moved to the NN address calculation.
3. **System clock lowered to 50 MHz**: 100 MHz divided by 2 through a BUFG gives a single clock domain, and timing is met. This avoids touching the CNN datapath that had already been verified bit-exact; inference goes from ~12 ms to ~25 ms, which is not noticeable during play.

## Repository Layout

```text
rtl/            VHDL sources
  GomokuTop.vhd   top level
  Ps2Keyboard.vhd PS/2 keyboard decoder
  game/           BoardState, GameFsm, WinChecker, Debouncer
  nn/             CNN inference engine (7 modules)
  vga/            VgaController, BoardRenderer
sim/            testbenches and test data
  tb_NnTop.vhd          bit-exact test
  tb_NnTop_latency.vhd  single-inference latency test
constraints/    Nexys A7 pin constraints
weights/        INT8 weights (.mem), FP32 model (.pt), quantization parameters
python/         training, quantization evaluation, golden model
docs/images/    board photos, diagrams, simulation waveforms, Vivado report screenshots
```

## Controls

| Input | Function |
|---|---|
| SW15 | 1 = human vs. AI, 0 = human vs. human |
| SW1 | AI color in human-vs-AI mode: 0 = AI plays black and moves first, 1 = AI plays white |
| SW0 / CPU_RESET | Reset |
| BTNU/D/L/R, or keyboard WASD / arrow keys | Move the cursor (in human-vs-human mode, black uses WASD and white uses the arrow keys) |
| BTNC, or Space | Place a stone; after a game ends, press again to start a new game |
| Enter | End the current game and return to the start screen |

LEDs: 2 game over · 3 black wins · 4 white wins · 5 draw · 6 AI thinking · 7 invalid move · 15 AI mode

## References

1. Gomocup, <https://gomocup.org/>.
2. B. Jacob et al., "Quantization and Training of Neural Networks for Efficient Integer-Arithmetic-Only Inference," *CVPR*, 2018.
3. D. Silver et al., "Mastering the game of Go with deep neural networks and tree search," *Nature*, 529, 484–489, 2016.
