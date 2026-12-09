# 真实歌曲 ASR 识别错误调查报告（Environment B）

- 分支：`arena/d96c0efc-lyric-forge-ktv`（基线 `b5d4f89`）
- 核心样本：SAMPLE-A（完整版原始录音，仅在用户本机可用，本仓库不包含任何音频、歌词或原始识别输出）
- 测试环境：云端沙箱，Linux x86_64，2 CPU，3.8 GiB RAM，Python 3.11，Node 22。**无 Flutter/Dart SDK、无 CMake、无 FFmpeg、无 Windows、无 GPU、无本地模型、无 SAMPLE-A 音频。**

> 本报告的结论分为三类：**已证实**（有代码位置或可复现的单元测试支撑）、**高度怀疑但未证实**、**已排除**。凡是需要真实音频或真实模型才能判定的内容，一律标注为 NOT RUN，不作为通过依据。

---

## 1. 根因结论

| 问题 | 结论 | 证据 | 是否已修复 |
|---|---|---|---|
| 语言误判为挪威语（nn） | **已证实的代码路径缺口**：关闭人声分离时，语言探测器不会被注入，Whisper 直接对整首混音的前 30 秒做 `-l auto`。**是否就是 SAMPLE-A 的误判原因：未证实。** | `lib/app/app_services.dart:499` 仅在 `separateVocals` 为真时注入 `WhisperSpokenLanguageDetector`；`local_project_transcription_workflow.dart:674-676` 在探测器为空时直接返回 `null`。`spoken_language.dart` 注释明确说明 Whisper 只看前 30 秒。 | 未修复。已有的 `hallucinationProne`（含 `nn`，需 p≥0.9）缓解措施在探测器路径内生效，但无探测器时无效。 |
| 识别结果只有一行（字幕署名/版权） | **未证实**。代码中存在多个可以解释此现象的机制（见第 3 节），但需要真实运行日志确认是哪一个。 | 无 SAMPLE-A 原始 JSON 可用。 | 未修复。 |
| 歌词遗漏 | **高度怀疑**：Qwen 在 `word_list is empty` 时会整体回退到 180 s 分块（`qwen3_asr_native_transcription_service.dart` 的 `isUnalignableChunkFailure` 分支），注释本身承认长分块会“跳过和概括”歌词。 | 代码注释与分支逻辑；未在真实音频上计数。 | 未修复。 |
| 双模型融合丢失某一方独有歌词 | **已排除（在当前代码路径内）**。两个方向（Whisper 主 / Qwen 主）的未配对行都会经 `_mergeUnmatchedSecondaryLines` 进入时间线，并标记为 secondary-only 建议，置信度封顶 60。只有“被主行完全覆盖的分段重复”会进入 `segmentationOnlySecondary` 元数据而不插入正文，这一点仍需复核（见第 3 节）。 | `high_quality_transcription_service.dart` `_mergeUnmatchedSecondaryLines`、`_segmentationCoverage`。 | 不需要修改逻辑；未以测试证明，需补回归测试。 |
| 相似度阈值阻塞复核 | **已排除（对 secondary-only 行）**。未配对行不依赖相似度阈值，直接进入建议。0.80 阈值只决定“是否列入差异复核”，且高置信一致行本来就不需要复核。 | 同上。 | 不需要修改。 |
| 歌词文本被强制对齐改写 | **已排除**。`AsrFirstPipeline.build` 保留原始 `LyricLine`；对齐仅生成 `TimedLyricToken`，不写回文本。 | `asr_first_pipeline.dart` `outputLines.add(line)`。 | 不需要修改。 |
| 立体声 → 单声道相位抵消 | **机制已证实，对 SAMPLE-A 的影响未证实**。FFmpeg `-ac 1` 默认等权平均，若左右声道反相，平均结果会抵消。仓库中没有任何立体声对照测试。 | `asr_audio_normalization.dart` 仅使用 `-ac 1`；`tool/asr_audio_qc` 的测试证明 L=−R 时平均下混为零。 | 未修改生产代码（见第 2 节说明）。需 Windows 上对 SAMPLE-A 运行 `Invoke-RealSongAudioQc.ps1` 才能判定。 |
| 人声分离输出无内容校验 | **已证实的校验缺口**。`LocalProjectVocalSeparator._validate` 仅检查退出码、`report.done`、`vocals.wav` 大于 44 字节，以及报告中的 `vocalsToMixRatio >= 0.03`。不检查 WAV 头、时长/采样率与输入是否一致、削波、NaN/Inf、伴奏内容。 | `local_project_vocal_separator.dart` `_validate`。 | 未修复（Dart 无法在本沙箱编译，见第 2 节）。`tool/asr_audio_qc.check_stem_pair` 提供了契约检查的参考实现。 |
| DirectML 输出异常 | **未证实，证据缺口**。`attempts_for(auto)` 在加载/推理异常时回退到 CPU，但**不会**在成功但输出错误时回退，也没有 CPU 与 DirectML 的输出对照。 | `native/vocal_separator/src/engine_demucs_onnx.cpp`。 | 未修复，需 Windows 上 CPU/DML 对照。 |
| 时间轴异常 | **已部分证实的设计风险**：Qwen 的时间戳来自 ForcedAligner，`confidence` 为 null；融合阶段对 secondary-only 行的时长没有上限校验。 | `_matchAlignmentSpans` 中 `confidence: null`。 | 未修复，需真实样本计数。 |

### 1.1 已证实的根因清单

1. **语言探测只在人声分离开启时运行**（`app_services.dart:499`）。关闭分离时，`-l auto` 的 Whisper 语言识别只看混音开头的 30 秒，而歌曲常以器乐开头。这是一条可以在代码层面复现的路径，但它与 SAMPLE-A 的因果关系仍需 Windows 日志确认。
2. **分离输出缺少内容级校验**（`_validate` 的覆盖范围不足）。退出码与文件存在不能证明 vocals 含有人声。
3. **立体声下混的抵消机制存在**（数学上成立，并有测试证明），但是否影响 SAMPLE-A 未知。

### 1.2 高度怀疑但未证实

- Qwen 回退到 180 s 分块后遗漏歌词（`isUnalignableChunkFailure` 分支）。
- Whisper 的 `--max-context 0` 与 `--suppress-nst` 已在默认的 `lyrics` 配置中启用（`transcription_models.dart:138`），因此“循环重复”机制应已缓解，但未在 SAMPLE-A 上验证。
- 融合中 `segmentationOnlySecondary` 行只进入元数据，不进入正文或建议列表。如果 UI 不展示该元数据，这些行对用户不可见。需要检查 UI 是否读取该字段。

### 1.3 已排除

- Whisper-only 或 Qwen-only 路径丢弃对方独有行（见上表）。
- 分块服务切分 245 s 歌曲：`ResumableChunkedTranscriptionService` 只在超过 20 分钟时分块（`defaultChunkDuration`），245 s 不会被分块。
- 强制对齐修改识别文本：已排除（见上表）。

---

## 2. 代码修复

**本轮没有修改任何 Dart 或 C++ 生产代码。** 原因：沙箱没有 Flutter/Dart SDK，无法执行 `dart format`、`flutter analyze` 或 `flutter test`。在未编译、未测试的情况下修改生产代码，会引入与报告“不做虚假成功”原则相违背的风险。下列修复已经给出位置和方案，需在 Windows 或 SDK 环境中实施并回归测试：

| 候选修复 | 位置 | 对应根因 | 需要的回归测试 | 兼容性风险 |
|---|---|---|---|---|
| 分离关闭时也运行语言探测（或在探测不可用时对 `-l auto` 的结果增加保守判定） | `app_services.dart:499`，`local_project_transcription_workflow.dart:674` | 语言误判 | Dart 单元测试：无探测器时的语言来源标记；Windows 上 SAMPLE-A 的语言对照 | 增加一次 Whisper 调用的耗时 |
| 扩展 `_validate`：检查 WAV 头、采样率、声道、时长（与输入差 ≤10 ms）、NaN/Inf、削波比例、伴奏非静音 | `local_project_vocal_separator.dart` | 分离异常 | Dart 单元测试与 `tool/asr_audio_qc` 的契约用例一一对应 | 可能使部分原本“成功”的分离被拒绝，需要回退策略 |
| 对 SAMPLE-A 运行 `Invoke-RealSongAudioQc.ps1`，依据 `cancellationRatio` 决定是否改为 L/R/平均的策略选择 | `asr_audio_normalization.dart` | 相位抵消 | 先测量，再决定；不得仅凭数学推断修改 | 改变所有歌曲的 ASR 输入，需要配置开关和回滚 |
| 将 Qwen 长分块回退设为可配置并记录在元数据中 | `qwen3_asr_native_transcription_service.dart` | 歌词遗漏 | 与 SAMPLE-A 的行数对照 | 可能增加超时风险 |

---

## 3. 测试证据

| 测试 | 结果 | 级别 | 环境 | 证据 |
|---|---|---|---|---|
| Flutter analyze | NOT RUN | — | 无 SDK | 无 |
| dart format | NOT RUN | — | 无 SDK | 无 |
| Dart 单元测试（既有 `test/`） | NOT RUN | L1 | 无 SDK | 无 |
| 音频 QC 单元测试（Python，合成信号） | **PASS**（18 个用例） | L1/L2 | 沙箱，Python 3.11 | `python3 -m unittest discover -s tool/asr_audio_qc -p 'test_*.py'`，输出 `OK` |
| 人声分离契约（原生） | NOT RUN | L2 | 无 CMake、无 ONNX | 无 |
| 音频阶段测量（SAMPLE-A 完整歌曲） | NOT RUN | L2 | 无 Windows、无 FFmpeg、无音频 | 脚本已编写，未执行 |
| Whisper 单独识别 | NOT RUN | L3 | 无模型 | 无 |
| Qwen 单独识别 | NOT RUN | L3 | 无模型 | 无 |
| 融合保留双方独有行 | NOT RUN（代码审查通过） | L1 | 无 SDK | 仅代码审查，无可执行测试 |
| 完整歌曲端到端 | NOT RUN | L4 | 无 Windows | 无 |
| Windows UI | NOT RUN | L4 | computer use 不可用 | 无 |

需要说明的是：`tool/asr_audio_qc` 是**测量工具**，不是生产音频路径的实现。它的测试证明的是测量函数本身的正确性，不证明生产代码正确。

---

## 4. 修复前后对比

**无法计算。** 没有经过人工核对、与录音版本一致的参考歌词，因此不计算 CER、WER、覆盖率或缺行率，也不声称准确率。SAMPLE-A 的识别行数、耗时与空结果率需要 Windows 运行后才能得到，目前均为 NOT RUN。

---

## 5. 尚未解决的问题与下一步

1. **证据缺口**：没有 SAMPLE-A 完整音频的任何测量结果，也没有任何 ASR 原始输出。
2. **需要 Windows 运行**：`scripts/Invoke-RealSongAudioQc.ps1`（阶段测量）；语言探测开/关对照；分离前后 stem 契约检查。
3. **需要应用级 harness**：仓库目前没有可以在命令行对单个文件运行完整 `TranscriptionService` 并输出结构化 JSON 的入口。在它存在之前，所有 L3/L4 行必须保持 NOT RUN。
4. **需要 Dart 环境**：实施第 2 节的候选修复并补充回归测试。
5. **需要人工参考**：如要计算 CER/WER，需要用户对 SAMPLE-A 的完整录音版本人工核对歌词，并只把该文本用于本地评估，不得提交到仓库。

---

## 6. 交付物

- 音频测量工具：`tool/asr_audio_qc/audio_qc.py`，测试 `tool/asr_audio_qc/test_audio_qc.py`，说明 `tool/asr_audio_qc/README.md`。
- Windows 阶段测量脚本：`.opencode/skills/windows-real-audio-asr-benchmark/scripts/Invoke-RealSongAudioQc.ps1`（**在 Windows 上 NOT RUN**）。
- Skill：`.opencode/skills/windows-real-audio-asr-benchmark/SKILL.md`，以及 `references/`（验收状态、报告模板、隐私规则）。
- CI：`.github/workflows/asr-audio-qc-validation.yml`，只运行 Python 契约测试。
- 本报告：`docs/asr_real_song_investigation.md`。

Skill 安装方式：将 `.opencode/skills/windows-real-audio-asr-benchmark/` 随仓库一起检出即可，无需额外安装。Windows 上运行阶段测量：

```powershell
.opencode\skills\windows-real-audio-asr-benchmark\scripts\Invoke-RealSongAudioQc.ps1 -AudioPath "<完整歌曲路径>" -SampleId SAMPLE-A
```

该命令需要 FFmpeg 与 Python 3 在 PATH 中。输出的 `summary.anonymized.json` 不含路径或文件名；`diagnostic.log` 位于 `%LOCALAPPDATA%` 下，不要分享。
