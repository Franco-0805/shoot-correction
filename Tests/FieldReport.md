# ARC 0.6 投篮实拍回归报告

2026-12-14 · macOS · AVFoundation、Vision、Core ML · 正面、右手 · 每秒 30 帧

两次投篮都检出了举球和出手。跳投起跳比目测早了 3 帧。两段素材都参与过算法调整，本次结果只能用来发现后续版本的退步，不能估算新用户的识别准确率。

## 逐帧核对

以转换后的视频第一帧为第 0 帧。举球取投篮前篮球持续上移的开始，出手取画面中球与指尖首次明显分开的帧。起跳取双脚明显离地的第一帧，落地取首次可见触地。目测标注约有一帧的不确定性。误差为 ARC 时间减去目测时间，负数表示提前。

| 素材 | 事件 | 目测帧 | ARC 帧 | 误差 |
| --- | --- | ---: | ---: | ---: |
| 罚球 | 举球 | 33 | 33 | 0 ms |
| 罚球 | 出手 | 51 | 50 | −33 ms |
| 跳投 | 举球 | 52 | 52 | 0 ms |
| 跳投 | 出手 | 65 | 65 | 0 ms |
| 跳投 | 起跳 | 64 | 61 | −100 ms |
| 跳投 | 落地 | 76 | 76 | 0 ms |

- 罚球原画面共 69 帧。投篮前有运球，未误报起跳、腾空最高点或落地。报告生成 7 项读数，只分辨出手腕相对肩部的上升速度峰值。
- 跳投共 116 帧。算法给出 12 个阶段标记和 8 项读数。只核对了表中 4 个事件。手腕相对肩部和髋部的上升速度峰值分别在第 58 和 64 帧，相差 200 ms。该顺序尚无独立标注。脚踝可能先于脚尖离地而上移，起跳时间应逐帧复核。
- 同一罚球另做窄幅裁剪。举球和出手帧不变，未误报腾空事件，但低点缺失，无法给出动作顺序。此项用于检验构图变化，不计为第三次独立投篮。

## 如何复测

在项目根目录运行以下命令。需要 macOS 视频服务、Swift 和支持 libx264 的 FFmpeg。可通过环境变量 `FFMPEG` 指定可执行文件。

```sh
./scripts/model.sh
./scripts/mac.sh test
./scripts/field-test.sh
ARC_TEST_CLIPS=1 ./scripts/mac.sh
```

实拍脚本会校验原片哈希，在 `.build/validation/` 生成视频、标注和 `results-*.log`。任何已标注事件漏检、已标为不存在的事件误报、模型没有覆盖全部采样帧，或时间误差超过回归阈值，都会返回非零退出码。举球、出手和落地上限为 1 帧，起跳暂为 3 帧。阈值记录本版表现，起跳仍需改进。可设置 `ARC_TRACE=1` 查看各阶段与动作峰值。

本次合成测试通过，覆盖左右手、12 个阶段、多人干扰、遮挡、时间戳抖动、缺失关节、动作峰值、报告和本地档案。灰度篮球测试连续 9 帧跟踪成功。侧面关节动作顺序只测过合成数据。实拍测试调用应用的分析代码，Mac 预览已构建并核对样片。窗口自动化超时，尚未验证按钮到报告的完整交互，也未在 iPhone 真机测试。

## 素材与处理

- TonyTheTiger， [Jackson McAndrew free throw video 01](https://commons.wikimedia.org/wiki/File:20240301_Jackson_McAndrew_free_throw_video_01.webm)，缩放至 720 × 960，另裁剪一版至 320 × 976。
- Frane Erčulj、Erik Štrumbelj，PLOS ONE 2015，[Basketball Shot Types and Shot Success，S1](https://doi.org/10.1371/journal.pone.0128885.s001)，[视频来源](https://commons.wikimedia.org/wiki/File:Basketball-Shot-Types-and-Shot-Success-in-Different-Levels-of-Competitive-Basketball-pone.0128885.s001.ogv)，裁剪至 540 × 840。

两段素材均采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)，本地测试副本移除音频和源元数据并转换为 30 fps H.264。Git 仓库保留脚本与标注，视频只在本地生成。
