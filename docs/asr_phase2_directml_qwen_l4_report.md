# ASR 阶段二验收报告：DirectML 根因、Qwen 时间戳契约、L4 真实链

日期：2026-12-09 · 分支：`arena/4c33e48d-lyric-forge-ktv`（基于 main `82dc959`）
样本标识：`sample-local-01`（匿名；真实文件名/路径/艺人/歌词均不入本文档）
标注：本文含 **静态代码证据**（代码链追踪）与 **harness 交付**（待 Windows 实跑）；
GUI 真实 E2E 数值来自用户 Windows GUI 实测（下方事实基线），未标为 harness 结果。

## 1. 事实基线（用户 Windows GUI 实测，修复前 → 修复后）

| 项目 | 基线 | 修复后 |
| --- | --- | --- |
| separation | separated(bad) | failed/invalid（auditor `abnormal_gain` 拦截） |
| ASR 输入 | 损坏 vocal stem | 原始 mix fallback（`vocalCheck.skipReason=notVocalInput`） |
| clipping | 99.73% | 0% |
| 输入 RMS | 0.9998 | 0.1946 |
| 语言 | nn | en |
| 歌词行数 | 1 | 29 |
| Whisper segments | 9 | 24 |
| Whisper 字符 | 24 | 3627 |
| 重复率 | 1.0 | 0.25 |
| Qwen 字符 | 6 | 293 |
| Qwen 时间戳项 | — | 57 |
| Whisper 时间戳单调性 | 0 violations | 0 violations |
| 降级 | `qwenSecondOpinionFailed` | not degraded |
| transcriptSanity.suspect | — | false |
| 两轮分离统计 | mixRms=0.2315、vocalsRms=16201.8 | 两轮一致（同输入同模型） |

**不可动摇的结论**：坏 stem 被 auditor 拦截并回退原始 mix，识别质量因此恢复正常；
**DirectML 分离输出仍然异常，绝不能视为已修复**；CER/WER = **NOT_AVAILABLE**
（无核验参考歌词）；正式 L4 PowerShell 脚本此前尚未运行过（本轮起可运行）。
单样本结果不得包装为普遍准确率提升。

## 2. 证据矩阵（五态：PASS / FAIL / NOT_RUN / SKIPPED / NOT_AVAILABLE）

| 证据项 | 状态 | 来源模式 | 说明 |
| --- | --- | --- | --- |
| GUI E2E（真实链） | PASS | GUI 真实 E2E | 用户实测：auditor 拦截坏 stem → fallback → 29 行（修复后） |
| Stem audit（JSON+退出码） | PASS | GUI + harness | GUI 实测拦截生效；#550 已修 check-stems 退出码契约并有回归测试 |
| Fallback（触发原因+输入来源） | PASS | GUI 真实 E2E | `abnormal_gain` 触发；ASR 输入=原始 mix（`notVocalInput`） |
| Whisper | PASS | GUI 真实 E2E | 24 segments / 3627 字符 / 单调 0 违规；harness 行为待 Windows 实跑 |
| Qwen（推理+schema） | PASS | GUI 真实 E2E + 静态 | 57 时间戳项、293 字符；schema 契约已由下游兼容性测试钉死（§4） |
| Language detection | PASS | GUI 真实 E2E | nn→en |
| Forced English | NOT_RUN | — | 本轮未跑强制英语模式；L4 `-ForcedLanguage` 已可跑 |
| DirectML（运行状态+数值诊断） | FAIL | GUI 真实 E2E + 静态 | 输出仍异常（vocalsRms=16201.8 pre-clamp）；根因未定位（§3） |
| CPU comparison（串行对照） | NOT_RUN | harness 已交付 | `scripts/compare_separator_providers.ps1` 待 Windows 实跑 |
| CER/WER | NOT_AVAILABLE | — | 无核验参考歌词；工具 `asr_audio_probe.py cer` 已就绪 |
| 样本身份（221.496s vs 244.9s） | NOT_RUN | 工具已交付 | **样本身份未确认**（§5）；`asr_sample_timeline.py timeline --compare` 可定案 |

## 3. DirectML 根因分析（静态证据链完整；根因未定位，假设分级）

### 3.1 已证实的事实链（代码追踪 + 用户实测交叉验证）

1. **写盘不可能产生异常值**：`native/vocal_separator/src/wav_io.cpp`
   `encode_wav_pcm16` 在 ×32767 前将样本钳位到 ±1 并清除非有限值——写出的
   WAV 不可能超过满刻度。
2. **LF_STATS 是钳位前的模型输出**：`app.cpp` 159–163 行的
   `stats.vocals_rms` 在 `write_wav_pcm16` 之前从 `result.vocals_left/right`
   （float 向量）计算。GUI 实测 `vocalsRms=16201.8` ≈ mix 的 70,000 倍，
   即 **异常放大发生在 ONNX Run 的输出张量里**，不在后处理、不在写盘。
   钳位后的"方波"（clipping 99.73%、RMS≈0.9998）与之自洽。
3. **前后处理与 provider 无关且确定性**：`third_party/demucs_onnx` 的
   normalize（`(audio-ref_mean)/ref_std`）→ 7.8s 分段 overlap-add → denorm
   为纯 CPU 代码；两次分离统计逐位一致（vocalsRms 同为 16201.8），
   排除未初始化显存/随机噪声。
4. **模型字节跨包同源**：`build-vocal-separator.yml` 的 `export-model` 作业
   产出唯一 `htdemucs_ft_vocals.onnx` 供所有平台打包；导出脚本
   `export_htdemucs_vocals_onnx.py` 在 CPU 上与 PyTorch 对照校验过图
   （输出名 `["spec_out","mix_out"]`，与 C++ `LoadModel` 的 0/1 顺序假设一致）。
   **"DML 包模型被换成 fp16/另一模型"假设排除。**
5. **ORT 钉定 1.22.0**（NuGet `Microsoft.ML.OnnxRuntime`）；DML 会话用
   `ORT_SEQUENTIAL` + `DisableMemPattern()`，输出缓冲为预分配 CPU float32
   `Ort::Value`。

### 3.2 未验证假设（按可能性排序；**不得当作根因**）

- **H1** DirectML EP 内部数值分歧（如 fp16 中间值；RTX 5080/Blackwell）。
  旁证：fp16 位模式被按 float32 读取的量级算术与实测 ~70,000× 同数量级
  （fp16 词的指数段对应 STFT 量级数据时落在 10⁴ 区间）——**量级吻合但未证实**。
- **H2** ORT-DML 对预分配 CPU 输出缓冲 + `DisableMemPattern()` 的处理缺陷。
- **H3** DML 图分割下双输出（spec/time 分支）绑定或布局变换错位。

### 3.3 定位实验（已交付 harness，待 Windows 实跑）

`scripts/compare_separator_providers.ps1`：同一转换输入、同模型、同参数，
**串行** 先 `--provider cpu` 后 `--provider dml`（进程完全退出才启动下一个，
绝不并发加载模型），逐一比对 LF_STATS 匿名数值（含 `vocalsRms>1` 非物理标记）
与 check-stems JSON+退出码。无音频/歌词/PII 入报告；独立临时目录自建自清；
RAM<4GB 拒绝推理。拿到 CPU↔DML 数值差即为根因定位的直接证据；未定位则保留
上列假设清单，不编造根因。

## 4. Qwen 时间戳 schema 对接结果

**结论：契约已显式化并通过下游兼容性测试（fixture 矩阵 9 类全覆盖）。**

- 新增 `lib/features/transcription/data/services/qwen_timestamp_parser.dart`
  （对齐 `whisper_json_transcript_parser` 仓库范式）：秒单位契约、别名表
  （`text|word`、`start|start_time|begin`、`end|end_time|finish`、
  `confidence|score|probability|p`）、优先级（segment 源 / word 源）、
  **显式诊断计数**（缺字段/错类型/负时间/空段/倒置/越界/单位错），
  诊断计数随识别元数据 `qwenTimestampSchema` 发布，绝不静默丢弃或默认值。
- 修复两个确认缺陷：① 负 start/end（end>start 时）原样泄漏为行；
  ② 非单调词序会生成 `end<start` 的行。负时间被拒绝并计数，倒置被
  归一化并计数，行跨度恒有效。超音频时长的项**保留不改、仅计数**（D-083
  只标记原则），供下游展示，不做静默丢弃或钳位。
- 单位防护：已知音频时长时，批次出现 ms-当-s 特征（任一 end > 10×时长）
  → 整批拒绝并计 `unitMismatch`，**不静默换算**（防"宽松 dynamic 掩盖错误"）。
- **与 ForcedAligner schema 不混用**：`/v1/align` 由
  `ForcedAlignmentHttpClient` 消费（微秒精度、负区间/乱序/超时长一律抛异常）
  与识别侧（毫秒、计数拒绝）策略不同、类不同、端点不同，契约测试钉住边界。
- 测试：`test/features/transcription/qwen_timestamp_parser_test.dart`
  （正常/空/缺字段/错类型/负时间/超时长/倒置/重复非单调/不同时间单位 +
  下游分组、置信度来源、嵌套词、诊断输出）。旧解析逻辑自 service 委托至
  parser，行为保持（别名、优先级、分组阈值 650ms/7s/54 字/句末不变）。

## 5. 样本身份与时长（221.496s vs 244.9s）

**结论：样本身份未确认。** 两个数字来自不同测量口径，不同口径不可直接对照：

| 数字 | 来源口径 | 代码位置 |
| --- | --- | --- |
| 221.496s | 预检 `asr_audio_probe.py analyze` 的**解码后 WAV 帧数/采样率** | `tools/asr_audio_probe.py` `durationSeconds` |
| 244.9s | GUI 报告 `audioEndMs` = **最后一行歌词 endTime**（文本覆盖，非音频时长） | `real_song_acceptance_test.dart` / GUI 报告 |
| （另两口径） | 容器元数据时长 / 归一化 WAV **字节长度推导**（16k mono s16） | `qwen_decode_budget.dart` `normalizedPcmWavDuration(wavBytes)` |

两轮若同文件，解码口径与歌词覆盖口径本就允许差出静音/伴奏尾；
但 23.4s 的差距也不能单靠编解码 padding 解释，故不排除两轮文件不同。
定案工具已交付：`python3 tools/asr_sample_timeline.py timeline --compare A B`
——四口径时长 + `sameBytes`/`sameDecodedPrefix`/`identity` 布尔判定，
文件指纹只在内存比较、**绝不输出**（隐私：不可逆指纹不入任何报告）。
在该工具对两轮文件给出 `identity: confirmed` 之前，一切"同一样本对照"
表述均不得使用。

## 6. L4 执行路径说明（12 条纪律落点）

| # | 要求 | 落点 |
| --- | --- | --- |
| 1 | 覆盖真实链（分离/auditor/fallback 不绕过） | `real_song_acceptance_test.dart` full-chain 模式：生产 `LocalProjectVocalSeparator` + `VocalStemAuditor` + fallback 分支（`notVocalInput`），报告逐段判决 |
| 2 | GUI E2E 与独立模型诊断分列 | `-Mode gui-e2e/diagnostics/both`；报告行 `gui-e2e` vs `cpu-comparison`/`directml` 分开 |
| 3 | 所有子进程检查退出码 | PS 驱动逐个 `$LASTEXITCODE` 判定 |
| 4 | check-stems 双查 JSON ok+退出码 | `compare_separator_providers.ps1` 与 L4 双查；契约回归 `test_check_stems_cli_exit_code_tracks_contract` + 新增错误路径用例 |
| 5 | 每次独立唯一临时目录 | GUID 目录（`lyric_forge_acceptance_<guid>` / `lyric_forge_provider_compare_<guid>`） |
| 6 | 只清理自建目录 | `finally` 只删本 run 创建目录 |
| 7 | 禁清共享 `%TEMP%\lyric_forge_acceptance` | 共享名不再被使用/删除（旧脚本违规已修） |
| 8 | 异常退出安全清理 | `try/finally` 包裹全流程 |
| 9 | RAM<4GB 禁推理 | `memory-guard` 行：不足即全部 NOT_RUN、退出码 2 |
| 10 | Whisper/Qwen 串行 | 单线程编排；qwen→whisper 为 fallback 串行链 |
| 11 | FAIL/SKIPPED/NOT_RUN 分列 | 五态行逐行打印+入 JSON |
| 12 | help/模型存在/启动/exit 0 ≠ 通过 | `preconditions` 块单列；`exit 0 without LF_STATS` 判 FAIL |

## 7. Windows 真实运行结果

见 §1 事实基线（GUI 真实 E2E）。**本轮新增脚本（L4 驱动、provider 对照、
timeline 工具）尚未在 Windows 实跑**——结果行已按五态如实置 NOT_RUN；
本机（无 Windows/GPU）仅 Python 合成 fixture 自动化测试通过（§8）。

## 8. 自动化测试结果

- Python（本地真实执行）：`tools/tests/` 全部 **24 通过**（2 项 FFmpeg 条件跳过）：
  音频探针 12 + check-stems 契约（含错误路径）+ CER 4 项 + timeline 5 项。
- Dart（CI 全绿，分支头 `2d377a1`）：`qwen_timestamp_parser_test.dart` 九类
  矩阵 + 既有全量套件。Flutter Quality Gate run 48503303995（5m58s）；ASR
  audio regression validation run 48503304030（dart-asr-regression 2m15s、
  python-audio-probe 47s）。
- 未运行的测试绝不写 PASS：Windows L4/DirectML 数值诊断如实为 NOT_RUN。

## 9. 修改文件清单与理由

| 文件 | 理由 |
| --- | --- |
| `lib/.../qwen_timestamp_parser.dart`（新） | 显式 schema adapter：契约、诊断计数、单位防护、越界标记（保留不改） |
| `lib/.../qwen3_asr_native_transcription_service.dart` | 解析逻辑委托 parser；发布 `qwenTimestampSchema` 诊断元数据 |
| `test/features/transcription/qwen_timestamp_parser_test.dart`（新） | fixture 矩阵 9 类 + 下游业务验证 |
| `test/windows_acceptance/real_song_acceptance_test.dart` | 真实链模式；唯一临时目录；五态证据行；CER NOT_AVAILABLE 契约 |
| `scripts/windows_real_song_acceptance.ps1` | 12 条纪律重写（§6） |
| `scripts/real_song_acceptance.ps1`（新） | skill/任务书点名的入口，薄封装 |
| `scripts/compare_separator_providers.ps1`（新） | 任务 B 串行 CPU↔DML 对照 harness |
| `tools/asr_sample_timeline.py`（新） | 任务 A 样本身份/四口径时长（指纹不输出） |
| `tools/asr_audio_probe.py` | 新增 `cer` 子命令（仅出数字） |
| `tools/tests/test_asr_sample_timeline.py`（新） | timeline/identity 回归 |
| `tools/tests/test_asr_audio_probe.py` | CER 4 例 + check-stems 错误路径退出码契约 |
| `.opencode/skills/windows-real-audio-asr-benchmark/SKILL.md` | 双模式、五态、12 条纪律、工具入口 |
| `docs/asr_phase2_directml_qwen_l4_report.md`（本文件） | 匿名验收报告 |
| `docs/INDEX.md` | 文档索引契约 |

## 10. 未完成项与阻塞原因

| 项 | 状态 | 阻塞原因 |
| --- | --- | --- |
| DirectML 根因定位 | 未完成 | 需 Windows 实跑串行 CPU↔DML 对照（harness 就绪） |
| CPU comparison / L4 正式运行 | NOT_RUN | 本沙箱无 Windows/GPU/真实歌曲（隐私与环境限制） |
| 样本身份确认 | 未完成 | 需用户对两轮文件跑 `timeline --compare` |
| Forced English 行 | NOT_RUN | L4 `-ForcedLanguage` 就绪，待实跑 |
| CER/WER | NOT_AVAILABLE | 缺人工核验参考歌词 |
