"""
gen_golden.py — generate "golden reference" outputs for the VHDL testbench.

Approach:
  - Load the same INT8 weights from weights/*.mem that VHDL will load.
  - Run a bit-exact Python simulation of the INT8 inference pipeline.
  - For each test board, dump:
        test_data/test_N_input.txt    (225 cells + current_player)
        test_data/test_N_expected.txt (best_idx + a few sample scores)

The VHDL testbench reads these files and asserts that NnTop's best_idx
matches the expected value.
"""

import os
import numpy as np

# ----------------------------------------------------------------------------
# Layout matching the VHDL exporter and the .mem files produced by Colab.
# ----------------------------------------------------------------------------
WEIGHTS_DIR = os.path.join(os.path.dirname(__file__), "..", "weights")
TEST_DIR    = os.path.join(os.path.dirname(__file__), "..", "sim", "test_data")

LAYERS = [
    # (name,    IN_CH, OUT_CH, K, PAD, M_INT,  USE_RELU)
    ("conv1",   3,     16,     3, 1,  75906,  True),
    ("conv2",   16,    16,     3, 1,  44381,  True),
    ("conv3",   16,    16,     3, 1,  28522,  True),
    ("policy", 16,     1,      1, 0,  659760, False),
]
SHIFT_BITS = 24
BOARD = 15


# ----------------------------------------------------------------------------
# Load .mem files (one hex token per line).
# ----------------------------------------------------------------------------
def load_int_mem(path, n_bits):
    out = []
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            v = int(line, 16)
            half = 1 << (n_bits - 1)
            if v >= half:                       # two's-complement
                v -= 1 << n_bits
            out.append(v)
    return np.array(out, dtype=np.int64)


def load_weights():
    w = {}
    for name, in_c, out_c, K, _, _, _ in LAYERS:
        w[name + "_w"] = load_int_mem(
            os.path.join(WEIGHTS_DIR, f"gomoku_cnn_{name}_w.mem"), 8
        ).reshape(out_c, in_c, K, K)
        w[name + "_b"] = load_int_mem(
            os.path.join(WEIGHTS_DIR, f"gomoku_cnn_{name}_b.mem"), 32
        )
    return w


# ----------------------------------------------------------------------------
# Bit-exact INT8 inference (mirror of what VHDL should do).
# ----------------------------------------------------------------------------
def conv_layer(in_fmap, weight, bias, m_int, use_relu, K, PAD):
    OUT_CH = weight.shape[0]
    IN_CH  = weight.shape[1]
    out = np.zeros((OUT_CH, BOARD, BOARD), dtype=np.int64)
    for oc in range(OUT_CH):
        for oy in range(BOARD):
            for ox in range(BOARD):
                acc = int(bias[oc])             # bias preloaded as INT32
                for ic in range(IN_CH):
                    for ky in range(K):
                        for kx in range(K):
                            iy = oy + ky - PAD
                            ix = ox + kx - PAD
                            if 0 <= iy < BOARD and 0 <= ix < BOARD:
                                acc += int(in_fmap[ic, iy, ix]) * int(weight[oc, ic, ky, kx])
                shifted = (acc * m_int) >> SHIFT_BITS          # Python >> is arithmetic
                if use_relu and shifted < 0:
                    out[oc, oy, ox] = 0
                else:
                    out[oc, oy, ox] = max(-128, min(127, shifted))
    return out.astype(np.int8)


def board_to_feature_map(board, current_player):
    """board: 15x15 ndarray of {0,1,2}  (absolute EMPTY/BLACK/WHITE).
       current_player: 1 or 2 (which color is to move).
       returns: int8 (3, 15, 15) feature map."""
    own = current_player                        # 1 or 2
    opp = 3 - own
    f = np.zeros((3, BOARD, BOARD), dtype=np.int8)
    f[0] = np.where(board == own, 127, 0)
    f[1] = np.where(board == opp, 127, 0)
    f[2] = np.where(board == 0,   127, 0)
    return f


def run_int8_inference(board, current_player, weights):
    fmap = board_to_feature_map(board, current_player)
    for name, in_c, out_c, K, PAD, m_int, use_relu in LAYERS:
        fmap = conv_layer(fmap, weights[name + "_w"], weights[name + "_b"],
                          m_int, use_relu, K, PAD)
    scores = fmap[0].flatten()                   # policy head has 1 channel
    return scores, int(scores.argmax())


# ----------------------------------------------------------------------------
# Test cases.
# ----------------------------------------------------------------------------
def make_test_cases():
    cases = []

    # ---- Case 1: empty board, black to move ----
    b = np.zeros((BOARD, BOARD), dtype=np.int8)
    cases.append(("empty_black", b.copy(), 1))   # 1 = BLACK

    # ---- Case 2: a few stones near the center, white to move ----
    b = np.zeros((BOARD, BOARD), dtype=np.int8)
    b[7, 7] = 1                                  # black center
    b[7, 8] = 2                                  # white
    b[8, 7] = 1                                  # black
    cases.append(("middle_white", b.copy(), 2))  # 2 = WHITE

    # ---- Case 3: black has open four, white must block ----
    b = np.zeros((BOARD, BOARD), dtype=np.int8)
    b[7, 6] = 1
    b[7, 7] = 1
    b[7, 8] = 1
    b[7, 9] = 1
    cases.append(("block_open_four", b.copy(), 2))  # white to play, should block at (7,5) or (7,10)

    return cases


# ----------------------------------------------------------------------------
# Dump test files.
# ----------------------------------------------------------------------------
def cell_to_str(v):
    # absolute encoding: 0 -> "00", 1 -> "01", 2 -> "10"
    return {0: "00", 1: "01", 2: "10"}[int(v)]


def dump_case(name, board, current_player, best_idx, scores, idx):
    os.makedirs(TEST_DIR, exist_ok=True)
    in_path  = os.path.join(TEST_DIR, f"test_{idx}_input.txt")
    exp_path = os.path.join(TEST_DIR, f"test_{idx}_expected.txt")

    # Input: 225 lines (one cell per line, "00"/"01"/"10"), then current_player.
    with open(in_path, "w") as f:
        f.write(f"# test case {idx}: {name}\n")
        f.write(f"# board (row-major, 15x15 = 225 cells)\n")
        for r in range(BOARD):
            for c in range(BOARD):
                f.write(cell_to_str(board[r, c]) + "\n")
        # current_player: VHDL uses '0' = black to move, '1' = white to move
        # Python uses 1=black, 2=white -> map to '0' / '1'
        cp_bit = '0' if current_player == 1 else '1'
        f.write(f"# current_player\n")
        f.write(cp_bit + "\n")

    # Expected: best_idx (decimal), then optionally top-N scores.
    with open(exp_path, "w") as f:
        f.write(f"# test case {idx}: {name}\n")
        f.write(f"# expected best_idx (0..224)\n")
        f.write(f"{best_idx}\n")
        r, c = best_idx // 15, best_idx % 15
        f.write(f"# = row {r}, col {c}\n")
        f.write(f"#\n")
        f.write(f"# top-5 (idx, row, col, score):\n")
        top5 = np.argsort(-scores)[:5]
        for k in top5:
            rr, cc = k // 15, k % 15
            f.write(f"#   {int(k):3d}  ({rr:2d}, {cc:2d})  score={int(scores[k]):4d}\n")


def main():
    weights = load_weights()
    print("Loaded weights:")
    for k, v in weights.items():
        print(f"  {k}: shape={v.shape}, dtype={v.dtype}, range=[{v.min()}, {v.max()}]")
    print()

    cases = make_test_cases()
    for idx, (name, board, cp) in enumerate(cases, 1):
        scores, best_idx = run_int8_inference(board, cp, weights)
        r, c = best_idx // 15, best_idx % 15
        print(f"Case {idx} ({name}): current_player={cp} -> best_idx={best_idx}  ({r},{c})  score={int(scores[best_idx])}")
        dump_case(name, board, cp, best_idx, scores, idx)

    print(f"\nWrote {len(cases)} test cases to {TEST_DIR}/")


if __name__ == "__main__":
    main()
