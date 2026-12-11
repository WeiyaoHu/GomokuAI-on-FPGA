# GomokuAI-on-FPGA

[English](README.md)

在 Nexys A7-100T FPGA 上实现的人机对战五子棋。AI 是一个 4 层 INT8 卷积神经网络。棋盘通过 VGA 显示，用板载按键或 PS/2 键盘操作。

这是南方科技大学《数字系统设计》课程的期末项目。代码于 2026 年 11 月整理后上传到 GitHub。

本文档中的概念图是我为说明设计思路而画的，技术细节均已对照代码核对。如有疏漏，欢迎通过 issue 指出。

<p align="center">
  <img src="docs/images/onboard_start_screen.png" width="48%">
  <img src="docs/images/onboard_aiwin_screen.png" width="48%">
</p>

## 模块与分工

4 人小组项目，我（[胡炜尧](https://github.com/WeiyaoHu)）担任组长，主要负责 CNN 推理引擎、系统集成和时序收敛。

| 模块 | 作用 | 来源 |
|---|---|---|
| `GomokuTop` | 顶层：时钟二分频 + BUFG、输入路由、LED、模块连线 | 我编写 |
| `NnTop` 及子模块（`BoardEncoder`、`ConvLayer`、`MacUnit`、`Requant`、`WeightsRom`、`ArgMax225`） | CNN 推理引擎 | 我编写 |
| `Gomoku.xdc` | 引脚约束 | 我编写 |
| `GameFsm` | 游戏状态机；加入 AI 握手（START → WAIT → VALIDATE → SCAN）和非法落子兜底 | 在队友版本上修改 |
| `WinChecker` | 五连判断；为时序收敛改写 | 在队友版本上修改 |
| `BoardState` | 15×15 棋盘状态 | 队友 |
| `Debouncer` ×5、`Ps2Keyboard`、`VgaController`、`BoardRenderer` | 按键消抖、PS/2 键盘、VGA 640×480 显示 | 外设模块 |

模型训练、INT8 量化、golden model 和 bit-exact 验证也由我完成。

## 主要结果

| 项目 | 结果 |
|---|---|
| 模型 | 4 层全卷积网络（3→16→16→16→1），约 5.1k 参数 |
| 训练数据 | Gomocup 2024 棋谱，约 261k 个样本 |
| Top-1 准确率 | FP32 33.3% → INT8 30.15%（随机猜测为 0.44%） |
| 单次推理 | 约 1.24M 个时钟周期，50 MHz 下约 24.8 ms |
| 正确性 | 3 组测试用例与 Python golden model 逐位一致（bit-exact） |
| NN 加速器资源 | 1,998 LUT（3.2%）· 7 BRAM（5.2%）· 6 DSP（2.5%） |
| 整个系统资源 | 9,554 LUT（15.1%）· 1,454 FF(1.15%) · 7 BRAM(5.2%) · 6 DSP(2.5%) |
| 时序 | 单一 50 MHz 时钟域，时序收敛（WNS +0.026 ns） |
| 功耗 | 片上 0.153 W（Vivado 估计，其中动态 0.055 W） |

### Vivado 报告（实现后）

![按层次的资源占用](docs/images/hw_util_hierarchy.png)

![时序总结](docs/images/hw_timing_summary.png)

<p align="center">
  <img src="docs/images/hw_power_summary.png" width="58%">
  <img src="docs/images/hw_device_floorplan.png" width="38%">
</p>

### 仿真波形（tb_NnTop）

在集成之前对 NN 引擎做的仿真，时钟为 100 MHz。

![1 组测试用例](docs/images/sim_case1_wave.png)

![3 组测试用例](docs/images/sim_cases3_wave.png)

## 项目流程

![项目流程](docs/images/project_flow.png)

**软件侧（Python / PyTorch）**
1. **数据集**：Gomocup 2024 棋谱（`.psq`），每个局面编码成 3 通道输入（己方 / 对方 / 空位），共约 261k 个样本。
2. **训练**：4 层全卷积网络，做 225 类的下一手预测。
3. **INT8 训练后量化（PTQ）**：权重 INT8、偏置 INT32，层间用定点乘数 `M_INT` 重量化，模型约缩小 4 倍。
4. **Golden model**：用 Python 按和硬件完全相同的整数运算实现推理，生成测试向量和期望输出。

**硬件侧（VHDL / Vivado）**

5. **RTL 设计**：7 个 VHDL 模块，BRAM 乒乓缓存，INT8 MAC。
6. **仿真**：与 golden model 逐位比对，过程中修复了 2 个 bug。
7. **集成**：把 NnTop 接入双人对战逻辑，加上 AI 握手和非法落子兜底，接入 VGA、按键、PS/2 外设。
8. **时序收敛**：先改 WinChecker，再把时钟降到 50 MHz。
9. **上板测试**：人人对战、人机对战均正常运行。

**一步棋的运行过程**：玩家用按键或 PS/2 键盘落子 → 消抖 → GameFsm 写入空位 → WinChecker 判断五连 → 人机模式下 GameFsm 发出 `ai_start`，NnTop 推理约 25 ms 后返回 `best_idx` → 合法性检查（不合法则扫描兜底）→ AI 落子 → VGA 实时显示。方向键只移动光标，只有成功落子才会触发胜负判断。

## CNN 与 INT8 量化

![INT8 量化](docs/images/int8_quantization.png)

**PTQ**
- 权重：对称、per-tensor，`s_w = max|W| / 127`，`W_q = round(W / s_w)`，范围 −127…127。
- 激活：输入 0/1 映射为 0/127；用 20 个 batch 统计每层最大绝对值，`s_out = max|a| / 127`。
- 缩放折叠：偏置 `b_q = round(b / (s_in · s_w))`，存为 INT32，和累加器同一尺度；`M = s_in · s_w / s_out`，`M_INT = round(M · 2^24)`。
- 导出：`.mem` 文件（INT8 权重、INT32 偏置），`M_INT` 作为 VHDL generic。

| 层 | conv1 | conv2 | conv3 | policy |
|---|---:|---:|---:|---:|
| `M_INT` | 75,906 | 44,381 | 28,522 | 659,760 |

**FPGA 上**：INT32 累加 `acc = b_q + Σ x_q · w_q` → 乘 `M_INT` → 算术右移 24 位 → 饱和到 −128…127 → ReLU（policy 层不做 ReLU）→ INT8 输出给下一层。

## NN 推理引擎（NnTop）

![NnTop 架构](docs/images/nntop_architecture.png)

| 阶段 | 模块 | 说明 | 约需周期 |
|---|---|---|---:|
| 编码 | `BoardEncoder` | 450 bit 棋盘 → 3 通道 one-hot（NnTop 先按当前玩家翻转视角） | 680 |
| conv1 | `ConvLayer` | 3→16，3×3 | 119K |
| conv2 | `ConvLayer` | 16→16，3×3 | 540K |
| conv3 | `ConvLayer` | 16→16，3×3 | 540K |
| policy | `ConvLayer` | 16→1，1×1 | 5K |
| 取最大 | `ArgMax225` | 225 个分数取最大 → `best_idx` | 230 |

- **顶层状态机**：`S_IDLE → S_ENCODE → S_CONV1 → S_CONV2 → S_CONV3 → S_POLICY → S_ARGMAX → S_DONE`，每个状态通过 start/done 握手启动一个子模块，同时切换 BRAM 端口的选择器。
- **乒乓缓存**：BRAM_A 和 BRAM_B 两块物理缓存逐层交替读写，policy 输出单独存在 BRAM_O（225 × INT8）。同一时刻只有一个子模块在运行。
- **ConvLayer**：同一份参数化设计实例化 4 次，每个实例带自己的权重 ROM、偏置 ROM、`MacUnit` 和 `Requant`。循环顺序是先在一个位置算完全部 16 个卷积核（它们读同样的输入），再移到下一个位置；内层每周期做一次 MAC。BRAM 和 ROM 读取有 1 拍延迟，padding 和 MAC 使能信号相应延迟 1 拍对齐。

![Conv1 与 Conv2 数据流](docs/images/conv_layer_dataflow.png)

- **共享输入与并行化**：同一位置上的 16 个卷积核读的是同一块输入窗口，输入只需取一次。目前用一个 `MacUnit` 依次计算这 16 个核。后续计划例化 16 个 `MacUnit` 实体，把输入广播给它们，同时算出 16 个输出通道。16 个累加结果先存进 16 个寄存器，再每个周期送一个进 `Requant`，依次写回 BRAM。`Requant` 是两级流水线，每个周期都能接收一个新数，所以 16 个结果约 18 个周期就能全部写完（16 个数据加上 2 拍流水延迟）。这样做是可行的，因为每个位置的计算至少需要 27 个周期（conv1），conv2、conv3 更是需要 144 个，都多于写回需要的约 18 个周期，所以写回可以和下一个位置的计算重叠进行，不会拖慢整体，BRAM 结构和 `Requant` 数量也都不用改。

## 时序收敛

![时序收敛](docs/images/timing_closure.png)

1. **100 MHz 首次实现**：WNS = −12.6 ns，最差路径在 WinChecker。
2. **改写 WinChecker**：只检查刚落下的子，每个方向从 14 步缩到 4 步；四个方向由串行 if 链改成并行计算再 OR；输出加寄存器，把长路径拆成两拍。WNS 提升到 −4.9 ns，最差路径转移到 NN 的地址计算。
3. **系统时钟降到 50 MHz**：100 MHz 二分频后经 BUFG 得到单一时钟域，时序收敛。这样不用改已经 bit-exact 验证过的 CNN 数据通路，推理时间从约 12 ms 变成约 25 ms，下棋时感觉不到。

## 目录结构

```text
rtl/            VHDL 源码
  GomokuTop.vhd   顶层
  Ps2Keyboard.vhd PS/2 键盘解码
  game/           BoardState, GameFsm, WinChecker, Debouncer
  nn/             CNN 推理引擎（7 个模块）
  vga/            VgaController, BoardRenderer
sim/            testbench 和测试数据
  tb_NnTop.vhd          bit-exact 测试
  tb_NnTop_latency.vhd  单次推理延迟测试
constraints/    Nexys A7 引脚约束
weights/        INT8 权重（.mem）、FP32 模型（.pt）、量化参数
python/         训练、量化评估、golden model
docs/images/    上板照片、示意图、仿真波形、Vivado 报告截图
```


## 操作说明

| 输入 | 功能 |
|---|---|
| SW15 | 1 = 人机对战，0 = 人人对战 |
| SW1 | 人机对战时 AI 执子颜色：0 = AI 执黑先手，1 = AI 执白 |
| SW0 / CPU_RESET | 复位 |
| BTNU/D/L/R，或键盘 WASD / 方向键 | 移动光标（人人对战时黑方用 WASD，白方用方向键） |
| BTNC，或空格 | 落子；对局结束后再按一次开始新局 |
| 回车 | 中途结束对局，回到开始界面 |

LED：2 对局结束 · 3 黑胜 · 4 白胜 · 5 平局 · 6 AI 思考中 · 7 非法落子 · 15 人机模式

## 参考

1. Gomocup, <https://gomocup.org/>.
2. B. Jacob et al., "Quantization and Training of Neural Networks for Efficient Integer-Arithmetic-Only Inference," *CVPR*, 2018.
3. D. Silver et al., "Mastering the game of Go with deep neural networks and tree search," *Nature*, 529, 484–489, 2016.
