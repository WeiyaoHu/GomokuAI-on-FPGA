"""
eval_int8_loss.py — measure the REAL top-1 accuracy loss from INT8 quantization.

Compares, on the SAME validation split used during training (seed 42):
  - FP32 model         (weights/gomoku_cnn_fp32.pt, run in torch)
  - deployed INT8 model(weights/*.mem + gen_golden's fixed-point requant,
                        i.e. bit-exact to what the FPGA actually runs)

Outputs FP32 top-1, INT8 top-1, the gap, and FP32<->INT8 agreement.
"""
import os, glob, zipfile, tempfile
import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

BOARD = 15
HERE = os.path.dirname(os.path.abspath(__file__))
WEIGHTS = os.path.join(HERE, "..", "weights")

# Layer table identical to gen_golden.py (deployed fixed-point multipliers).
LAYERS = [
    ("conv1",  3, 16, 3, 1,  75906, True),
    ("conv2", 16, 16, 3, 1,  44381, True),
    ("conv3", 16, 16, 3, 1,  28522, True),
    ("policy",16,  1, 1, 0, 659760, False),
]
SHIFT = 24

# ---------------------------------------------------------------- FP32 model
class SmallCNN(nn.Module):
    def __init__(self, ch=16):
        super().__init__()
        self.conv1  = nn.Conv2d(3,  ch, 3, padding=1)
        self.conv2  = nn.Conv2d(ch, ch, 3, padding=1)
        self.conv3  = nn.Conv2d(ch, ch, 3, padding=1)
        self.policy = nn.Conv2d(ch, 1, 1)
    def forward(self, x):
        x = F.relu(self.conv1(x)); x = F.relu(self.conv2(x)); x = F.relu(self.conv3(x))
        return self.policy(x).squeeze(1).view(x.size(0), -1)

# ---------------------------------------------------------------- INT8 weights
def load_mem(path, nbits):
    out = []
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line: continue
            v = int(line, 16); half = 1 << (nbits-1)
            if v >= half: v -= 1 << nbits
            out.append(v)
    return np.array(out, dtype=np.int64)

def load_int8():
    w = {}
    for name, ic, oc, K, *_ in LAYERS:
        w[name+"_w"] = load_mem(os.path.join(WEIGHTS, f"gomoku_cnn_{name}_w.mem"), 8).reshape(oc, ic, K, K)
        w[name+"_b"] = load_mem(os.path.join(WEIGHTS, f"gomoku_cnn_{name}_b.mem"), 32)
    return w

# Vectorized, bit-exact INT8 conv (mirrors gen_golden.conv_layer over a batch).
def int8_conv(fmap, weight, bias, m_int, relu, K, PAD):
    B, IN, H, W = fmap.shape
    OUT = weight.shape[0]
    pad = np.zeros((B, IN, H+2*PAD, W+2*PAD), dtype=np.int64)
    pad[:, :, PAD:PAD+H, PAD:PAD+W] = fmap
    acc = np.broadcast_to(bias[None, :, None, None], (B, OUT, H, W)).astype(np.int64).copy()
    for ky in range(K):
        for kx in range(K):
            region = pad[:, :, ky:ky+H, kx:kx+W]            # (B,IN,H,W)
            wslc = weight[:, :, ky, kx].astype(np.int64)    # (OUT,IN)
            acc += np.einsum('bihw,oi->bohw', region, wslc)
    shifted = (acc * m_int) >> SHIFT                        # arithmetic shift
    if relu:
        out = np.clip(np.maximum(shifted, 0), -128, 127)
    else:
        out = np.clip(shifted, -128, 127)
    return out

def int8_forward(boards, players, w):
    """boards:(B,15,15) {0,1,2}, players:(B,) {1,2} -> logits-ish int8 (B,225)."""
    B = boards.shape[0]
    own = players[:, None, None]
    fmap = np.zeros((B, 3, BOARD, BOARD), dtype=np.int64)
    fmap[:, 0] = np.where(boards == own,       127, 0)
    fmap[:, 1] = np.where(boards == (3-own),   127, 0)
    fmap[:, 2] = np.where(boards == 0,         127, 0)
    for name, ic, oc, K, PAD, m, relu in LAYERS:
        fmap = int8_conv(fmap, w[name+"_w"], w[name+"_b"], m, relu, K, PAD)
    return fmap[:, 0].reshape(B, -1)

# ---------------------------------------------------------------- data
def parse_psq(fn):
    moves = []
    with open(fn, 'r', encoding='utf-8', errors='ignore') as f:
        for line in f:
            p = line.strip().split(',')
            if len(p) < 2: continue
            try: c, r = int(p[0]), int(p[1])
            except ValueError: continue
            if 1 <= c <= BOARD and 1 <= r <= BOARD:
                moves.append((c-1, r-1))
    return moves

def build_samples(psq_dir):
    files = sorted(glob.glob(os.path.join(psq_dir, '**', '*.psq'), recursive=True))
    boards, players, targets = [], [], []
    games = 0
    for fp in files:
        moves = parse_psq(fp)
        if len(moves) < 5: continue
        games += 1
        b = np.zeros((BOARD, BOARD), dtype=np.int8)
        for i, (c, r) in enumerate(moves):
            player = 1 if i % 2 == 0 else 2
            boards.append(b.copy()); players.append(player); targets.append(r*BOARD + c)
            b[r, c] = player
    print(f"Loaded {len(targets)} positions from {games} games ({len(files)} files)")
    return (np.array(boards, dtype=np.int8),
            np.array(players, dtype=np.int8),
            np.array(targets, dtype=np.int64))

def main():
    # 1) extract freestyle15_2024.zip
    tmp = tempfile.mkdtemp(prefix="psq_")
    with zipfile.ZipFile(os.path.join(HERE, "freestyle15_2024.zip")) as z:
        z.extractall(tmp)
    boards, players, targets = build_samples(tmp)
    N = len(targets)

    # 2) reproduce the seed-42 val split (matches notebook random_split)
    n_val = max(1, N // 20)
    n_train = N - n_val
    g = torch.Generator().manual_seed(42)
    perm = torch.randperm(N, generator=g).numpy()
    val_idx = perm[n_train:]
    print(f"Val set: {len(val_idx)} positions (5% holdout)\n")

    vb, vp, vt = boards[val_idx], players[val_idx], targets[val_idx]

    # 3) sanity: does quantizing the .pt reproduce the deployed .mem weights?
    model = SmallCNN(); model.load_state_dict(torch.load(os.path.join(WEIGHTS, "gomoku_cnn_fp32.pt"), map_location='cpu')); model.eval()
    intw = load_int8()
    mism = 0
    for name in ["conv1", "conv2", "conv3", "policy"]:
        w = getattr(model, name).weight.data
        scale = w.abs().max().item() / 127
        q = torch.round(w / scale).clamp(-128, 127).to(torch.int64).numpy()
        mism += int((q != intw[name+"_w"]).sum())
    print(f"Sanity: quantize(.pt) vs .mem weight mismatches = {mism} "
          f"({'OK, same model' if mism == 0 else 'WARNING: differ'})\n")

    # 4) FP32 top-1 on val
    feats = np.zeros((len(val_idx), 3, BOARD, BOARD), dtype=np.float32)
    own = vp[:, None, None]
    feats[:, 0] = (vb == own); feats[:, 1] = (vb == (3-own)); feats[:, 2] = (vb == 0)
    with torch.no_grad():
        fp_pred = model(torch.from_numpy(feats)).argmax(1).numpy()
    fp_top1 = (fp_pred == vt).mean()

    # 5) INT8 top-1 on val (mini-batched)
    int_pred = np.empty(len(val_idx), dtype=np.int64)
    BS = 2000
    for s in range(0, len(val_idx), BS):
        e = min(s+BS, len(val_idx))
        int_pred[s:e] = int8_forward(vb[s:e].astype(np.int64), vp[s:e].astype(np.int64), intw).argmax(1)
    int_top1 = (int_pred == vt).mean()

    agree = (int_pred == fp_pred).mean()

    print("================ RESULT (validation set) ================")
    print(f"  FP32  top-1 : {fp_top1*100:.2f}%")
    print(f"  INT8  top-1 : {int_top1*100:.2f}%")
    print(f"  accuracy loss (FP32 - INT8): {(fp_top1-int_top1)*100:+.2f} pp")
    print(f"  FP32<->INT8 prediction agreement: {agree*100:.2f}%")
    print("=========================================================")

if __name__ == "__main__":
    main()
