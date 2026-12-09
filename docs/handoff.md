# Handoff

## 目标

在当前活动分支 `arena/8f6ac4a2-lyric-forge-ktv` 对 ASR 真实歌曲问题进行源码调查，并添加 Windows 本地完整音频验收入口。当前只完成调查/benchmark harness 子任务；Roadhouse Blues 的识别错误根因没有真实样本证据，不得声称已修复。

## Git 现场

- 当前分支：`arena/8f6ac4a2-lyric-forge-ktv`（active）。
- 基线：`b5d4f89 Center queue row controls and show completed queue state (#545)`。
- 提交：`e7cf520 Add Windows real-audio ASR benchmark harness`。
- PR：[#546](https://github.com/BrainEno/lyric-forge-ktv/pull/546)，OPEN；当前 `gh pr checks 546` 报告 no checks。
- 已推送当前分支；截至最后检查，工作区干净。

## 已改文件

- `.opencode/skills/windows-real-audio-asr-benchmark/SKILL.md`
- `.opencode/skills/windows-real-audio-asr-benchmark/scripts/Invoke-WindowsAsrBenchmark.ps1`
- `.opencode/skills/windows-real-audio-asr-benchmark/references/pipeline-audit.md`
- `docs/log/entries/2026-12-09-1448-windows-asr-benchmark.md`
- `docs/handoff.md`

## 检查结果

- 环境：Linux x86_64；git、Python 3、Node 可用；Flutter、Dart、FFmpeg/ffprobe、PowerShell、CMake 缺失；g++ 可用。未发现真实歌曲音频素材。没有 GPU/Windows/本地模型可供访问。
- `git diff --check` 与未跟踪文件空白/NUL 检查：PASS。
- ASR 固定 fixture JSON 解析、Harness 静态契约和目标 Flutter 测试文件路径检查：PASS（静态检查，不是运行 Dart/Flutter 测试）。
- 直接 g++ 构建并运行 native separator 合成 WAV/protocol 测试：PASS，154 checks，0 failures；没有执行 ONNX 或 provider 推理。
- dart format、flutter analyze、Flutter 测试、PowerShell 执行、模型集成、完整 Roadhouse Blues、Windows UI、真实分离与 DirectML/CPU 对照：NOT RUN。
- `dart tool/work_log.dart write/check`：NOT RUN（无 Dart SDK）；active work-log summary/index 未自动生成更新。
- PR checks：尚无报告。

## 下一步

在 Windows/PowerShell 本机验证 harness；为 Roadhouse Blues 指定本地完整原始音频和其真实完整版本时长；记录分离、声道/mono 信号、Whisper/Qwen 分开识别以及完整结果/UI证据后，再针对证实根因改生产代码并增加对应回归测试。不要上传原始音频、文件路径或完整歌词。

## 已知风险

Harness 当前未在 Windows PowerShell 运行验证，模型缓存识别采用本地文件名启发式；`-LaunchApp` 只启动桌面应用，识别与 UI 操作仍为人工，脚本不采集文本。完整歌曲时长匹配由用户提供且确认，不能证明素材身份或未剪辑。源代码审查显示已有双引擎融合/语言策略覆盖测试，但云端缺少 Flutter/Dart，不能将其报告为本次运行通过。无可靠 reference，CER/WER 不能计算。当前没有生产 ASR 修复。

最后更新：2026-12-09 14:50（UTC）
