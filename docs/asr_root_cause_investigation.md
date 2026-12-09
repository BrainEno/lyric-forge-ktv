# ASR 识别质量根因调查与修复（F-1 臂阵列修复 / F-2 相位下混 / F-4 异常草稿元数据）

状态：代码与自动化测试已提交；真实歌曲 Level-4 结果以 Windows 验收报告为准
（见 `scripts/windows_real_song_acceptance.ps1` 与
`.opencode/skills/windows-real-audio-asr-benchmark/`）。

## 1. 症状与影响链

以完整原曲（Level-4 验收样本 A）为输入时，历史识别出现：

1. `en` 歌曲被 whisper.cpp `-l auto` 判定为 `nn`；
2. 输出退化为 1 行字幕/版权样文本，而非歌词。

数据流追查（本仓库源码）确认的影响链：

```
完整歌曲 → [F-1 人声分离] vocals.wav（可能静音/复制/异常增益）
        → resolveProjectTranscriptionInput 优先取 audio.vocalPath
        → [F-2 下混] ffmpeg (L+R)/2（反相人声 → 全损）
        → [D-061] 语言探测取 mel 偏移 0（前 30s 常为纯音乐）
        → whisper.cpp -l auto → nn + 幻觉字幕行
        → 融合层如实合并两引擎的幻觉（设计如此）
```

坏 stem 是“毒化输入”，语言探测与幻觉是其下游症状；任一环节单修都只是表面补丁，
故按链条顺序做臂阵列修复（F-1）、输入测量下混（F-2）、语言探测取窗（既有 D-061，
本次接入测量）、融合召回（既有 D-061/F-5）、以及把异常文本显式暴露到草稿（F-4）。

## 2. 根因结论（三类分开，不许混淆）

### 2.1 已确认（代码 + 合成夹具复现）

| # | 根因 | 证据 | 修复 |
| --- | --- | --- | --- |
| F-2 | 生产 FFmpeg 参数 `(L+R)/2` 对反相人声完全相位抵消 | 本地实验：corr=−1.000 时 mono RMS 0.0000（人声全损），硬左声像保留 0.4123；探针 self-test `anti-phase` 用例 | `AsrStereoDownmixProbe` + `StereoDownmixPolicy`：corr≤−0.30 或 mid<0.50·energy 时改用单声道；`auto\|average\|left\|right` 可配置、可回退 |
| F-1 | 分离 stem 无内容审计：exit 0 + 生成 WAV 即验收；LF_STATS 覆盖缺口后静音 stem 直入 ASR | 代码审查（`_validate` 仅查输出存在/非空/声明 ratio；2027-01-07 条目记载 LF_STATS 曾被吞）；本地复现性：失败形态与“版权行输出”一致（Level-4 待闭环） | `VocalStemAuditor` 测量实现：静音/异常增益/复制混音/时长与采样率不符 → 失败并给出可读原因；输入文件删除前先测量 |
| F-2b | 语言探测 `_normalized`（-ar 16000 -ac 1）默认转 mono，同样的反相盲区 | 代码审查 + 与 F-2 同一机制 | 探针接线到 `WhisperSpokenLanguageDetector`（默认 average 保持历史行为） |
| F-4 | 异常草稿（1 行版权样文本）被当作完成结果保存，无任何信号 | 症状复核 + 代码审查（无 sanity 检查） | `TranscriptSanity`：稀疏/版权样/超短行 → `transcriptSanity` 元数据 + 保存时提示“建议核对”；不删行、不改文本 |

阈值依据（均有注释与对应测试）：

- 相位取消阈 corr≤−0.30：|corr|>0.3 已构成实质性反相能量损失（−0.3 → 理论
  mid retention ≈ √0.35 ≈ 0.59，紧贴 0.50 下限）；−0.2 以下属于测量噪声量级。
- mid retention 下限 0.50：平均下混丢一半以上波形能量即判定不可用（Haas
  加宽 20ms 实测 retention 0.951，不触发——普通立体声宽度是安全的）。
- 静音能量 1e-5：int16 量化噪声（1/32768≈3e-5）以下视为数字静音。
- 稀疏行 45s/行：正常演唱 ≥1.3 行/分钟；4 分钟歌曲 <5 行必然异常。
- 版权样判定限 ≤2 行：整首歌只有 ©/字幕组/URL 类文本即判异常，3 行以上不算。

### 2.2 疑似（机制明确，真实歌曲级证据待 Level-4 闭环）

| # | 假设 | 现状 |
| --- | --- | --- |
| G-1 | 语言探测取窗 mel 偏移 0（intro 纯音乐）导致 `nn` 误判 | D-061 人声窗探针已接线；`en`→`nn` 的真实歌曲级对比验证在 Windows 验收做（`LYRIC_FORGE_EXPECTED_LANG`） |
| G-2 | 双引擎融合对幻觉无能为力（两引擎同源幻觉会被如实合并） | 融合只对“不一致”生效；F-4 把异常暴露给人；不在融合层强删文本 |
| G-3 | DirectML 提供方输出异常（dtype/归一化）导致特定机器坏 stem | 审计器已捕获异常形态；“定位提供方”路径保留为可配置策略（默认不自动封禁） |

### 2.3 已排除（本次以实现验证）

| # | 假设 | 验证 |
| --- | --- | --- |
| X-1 | 融合丢弃单引擎独有行（历史 `_mergeUnmatchedSecondaryLines` bug） | 代码级验证：conf≤60 插入建议区 +“补入 N 行”消息；不再覆盖循环体 |
| X-2 | 强制对齐改写识别文本 | 证据先行实现：行内 `spokenText` 与识别行只读分离 |
| X-3 | 幻觉过滤器静默删低置信行 | 仅出现在校对区（`asr_first_pipeline`），不触碰发布草稿 |
| X-4 | 分块接缝拼接重叠/重复 | 20min 块 + 8s 缝去重一对一，无发现 |
| X-5 | 纯立体声宽度（Haas 0.858）触发误判 | 实验 + 探针 self-test 证明不触发 |

## 3. 修复清单（可回退、不删功能）

| 组件 | 文件 | 说明 |
| --- | --- | --- |
| 下混策略 | `lib/features/transcription/domain/models/stereo_downmix.dart` | `StereoDownmixPolicy`（含阈值注释）+ `StereoDownmixDecision.toJson()` |
| 频道测量 | `lib/features/transcription/data/services/pcm_wav_channel_stats.dart` | 峰值/相关/RMS，NaN·Inf 处理，格式校验 |
| 探针 | `lib/features/transcription/data/services/asr_stereo_downmix_probe.dart` | 8s 立体声探针 → 一次决策全链复用；失败回 `average/probe_failed` |
| 归一化参数 | `asr_audio_normalization.dart` | `ffmpegArguments/chunkArguments(downmix:)`，average 路径逐字节保持历史参数 |
| 接线 | HQ 融合 / whisper.cpp / Qwen / 分块服务 / 语言探测 | 元数据 `audioDownmix`；断点指纹仅在 downmix≠average 时追加 `downmix=<name>`，旧断点继续可用 |
| Stem 审计 | `lib/features/transcription/domain/services/vocal_stem_auditor.dart` + `local_project_vocal_separator.dart` | 测量式验收：`format_mismatch/duration_mismatch/silent_stem/abnormal_gain/copy_of_mix`；输入删除前测量 |
| 草稿 sanity | `lib/features/transcription/domain/models/transcript_sanity.dart` + workflow | `transcriptSanity` 元数据 + 保存提示；只标记不删改 |
| 共享装配 | `lib/app/app_services.dart` | 单一探针/审计器实例注入所有服务 |

DI 原则：`AsrStereoDownmixProbe?`/`VocalStemAuditor?` 可空注入，null = 严格历史行为
（保住既有测试），应用装配层注入真实现。

## 4. 回归测试体系（四级）

| 级别 | 内容 | 位置 | 状态 |
| --- | --- | --- | --- |
| L1 纯单测 | 下混策略边界（−0.30/0.50/静音/NaN）、TranscriptSanity 判定、审计器全部失败码 | `test/features/transcription/stereo_downmix/`、`transcript_sanity_test.dart`、`vocal_separation/vocal_stem_auditor_test.dart` | 已写，CI 执行 |
| L2 音频集成 | 真 WAV 夹具：反相/静音/单声道/畸形头；探针决策；审计器接线（含 LF_STATS 缺失的静音 stem 捕获）；Python 等价探针 12 用例（含真实 FFmpeg 生产参数解码） | `test/.../pcm_wav_channel_stats_reader_test.dart`、`asr_stereo_downmix_probe_test.dart`、`stem_audit_wiring_test.dart`、`tools/tests/test_asr_audio_probe.py` | 已执行（Python 12/12 OK）；Dart 由 CI 执行 |
| L3 ASR 模型 | 模型不可用时显式 `SKIPPED: model unavailable` | `test/windows_acceptance/real_song_acceptance_test.dart`（env 门控） | 本环境无模型 → SKIPPED |
| L4 真实歌曲 | Windows 全曲验收：识别走生产栈，报告 JSON（匿名） | `scripts/windows_real_song_acceptance.ps1` + skill | 待 Windows 执行 |

夹具纪律：硬样本全保留（反相/静音/复制/截断 stem、畸形 WAV、版权样文本）；
断言不做宽松化。

## 5. Windows 全曲验收入口

```powershell
powershell -ExecutionPolicy Bypass -File `
  scripts\windows_real_song_acceptance.ps1 -Song "D:\music\完整原曲.mp3" `
  -ExpectedLanguage en
```

前置检查、隐私红线、报告格式见
`.opencode/skills/windows-real-audio-asr-benchmark/`（SKILL.md + references/）。

- 级别：L4（必要时附 L2 `tools/asr_audio_probe.py check-stems`）
- 证据源：`artifacts/windows-acceptance/acceptance_report.json`（匿名采样 id、
  识别语言、行数、RTF、单调性计数、置信度分布——不含曲目路径/文件名/歌词）
- 失败模式显式：`SKIPPED: model unavailable` / `SKIPPED: real song unavailable`
- CER/WER：只有人工核对过的参考歌词才计算（`tool/asr_transcript_eval.dart`）；
  否则在报告结论中明确写“无法计算”。

## 6. 隐私

代码、测试、报告、PR 描述一律匿名采样 id（如 `sample-a7f3…`）；不提交任何真实
音频、歌词全文、原始 ASR 输出、模型文件、凭证或含隐私的日志。
