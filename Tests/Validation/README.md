# ARC 0.9 实拍评测

2026-12-14 · macOS · AVFoundation、Vision、Core ML · 30 fps

**旧组的两次侧面漏检得到修复。新组只检出 1/5 个有标注的出手，和 0.8 相同。** 单人上篮、多人遮挡和多球场景仍需逐帧复核。两组样本用途和构成都不同，不能合并计算用户准确率。

## 新组首次测试

6 个源文件、9 个不重叠片段、523 帧。抽取这批视频时先目测动作，排除动作定义不同的补篮和扣篮。首次推理前固定[取样范围和标签](manifest.json)，并记录算法文件的 SHA-256。测试后未按新组结果修改检测器。随后用同一台 Mac 上的 0.8 可执行程序测试同样的片段。新旧版本的每个计分项结果一致。

| 事件 | 0.8 检出 | 0.9 检出 | 0.9 在 ±2 帧内 | 0.9 漏检 |
| --- | ---: | ---: | ---: | ---: |
| 举球 | 3/5 | 3/5 | 0/5 | 2 |
| 出手 | 1/5 | 1/5 | 1/5 | 4 |
| 起跳 | 0/2 | 0/2 | 0/2 | 2 |
| 落地 | 0/1 | 0/1 | 0/1 | 1 |

两段单人上篮的举球分别晚 6、7 帧，均未检出出手。接球投篮的举球早 8 帧，出手晚 1 帧。多人遮挡和多球罚球都漏了出手。运球、带球推进和传球三段均未误报举球或出手。但其中一段带球推进全程没有选中可用姿态，不能把没有输出等同于识别对了动作。

按片段分别查看[事件误差与跟踪覆盖](Results.md)、[0.8 对照输出](previous.json)和[0.9 首次输出](initial.json)。两段上篮分别有 50/66、58/60 帧能读到投篮手腕，但球轨迹分别只有 7、13 帧。下一轮应标注球心、球是否可见、持球者身份及球出画的时间，分开检查丢球、跟错人和事件判断错误。现有计数无法确认任一帧的目标身份或球心精度。

### 计分和局限

- 以转码后片段第一帧为 0。举球取投篮前球开始持续上升的帧，出手取首次看见球和手指分离的帧。起跳和落地按可见脚与地面的接触判断。每个事件单独评分，±2 帧约为 67 ms。漏检留在分母里。误差仅对已检出事件计算。
- 图像由单次目测标注，存在主观误差。取景、拍摄侧和手别由测试输入提供。出手超出画面的 truncated 只评举球，遮挡导致举球看不清的 screened 只评出手。两类事件分母相同，但包含的投篮不同。
- 新源文件与 0.6 至 0.8 的视频通过文件摘要去重。两段单人示范与旧样本来自同一研究，热身与旧样本来自同一赛事。不能保证球员和球馆完全独立。新增录像没有覆盖足够的普通用户手机三分录像。今后这组只用于回归。
- 0.9 沿用既有模型。侧面补充判断在新组中没有触发。旧组的改善尚未得到新组支持。

## 旧组回归

[旧组标注](../Holdout/manifest.json) · [0.8](../Training/regression.json) · [0.9](regression.json)

| 指标 | 0.8 在 ±2 帧内 | 0.9 在 ±2 帧内 |
| --- | ---: | ---: |
| 三分出手 | 3/3 | 3/3 |
| 罚球出手 | 1/2 | 2/2 |
| 中投出手 | 0/1 | 1/1 |
| 所有举球 | 2/5 | 4/5 |
| 起跳 | 0/3 | 2/3 |
| 落地 | 0/3 | 1/3 |

旧组全部 6 次出手都在 1 帧内。5 次有举球标注的投篮全部检出，three-c 晚 3 帧。两段负例均未误报。free-a 和 mid-a 的出手均比目测早 1 帧，均为辅助估计。这些录像参与过算法调整。另测 [0.8 单人组](../Training/README.md) 和 [0.6 开发样本](../FieldReport.md)，含重复取景。本轮共 28 个文件、1,823 帧，不能视为 28 次不同投篮。

## 改动与复现

侧面短时丢失手腕时，使用最近 200 ms 内的肩膀位置限定搜索区域，只追踪当前图像中实际检测到的球。辅助判断同时要求持球、持续上升、相邻帧同一只高位手腕与球拉开距离，以及下一帧继续向上飞行。辅助手可以提供持球证据，投篮手的角度依然只取指定一侧。起跳确认允许中间缺一帧脚踝，但不补造坐标。

缺失出手或辅助标记未经复核时，自动测量仅供查看，暂停发力顺序分析和节奏换算。时间线上的 Mark here 可以确认或更正事件。验证使用 Mac 原生推理，未使用模拟器关节点回放。真机表现待测。

在 macOS 上准备 Swift、Python 3.9+、FFmpeg（含 libx264），在项目根目录执行以下命令。已有原始缓存时，视频评测的 Python 命令可以加 --offline。

```sh
./scripts/model.sh
./scripts/mac.sh test
python3 -B -m unittest discover -s Tests/Holdout -v
python3 scripts/holdout.py --dataset 0.9 --check
python3 scripts/holdout.py --check
python3 scripts/solo-test.py --check
./scripts/field-test.sh
```

检查按片段和事件比较，已命中变超差或漏检、已检出变漏检、负例新出现误报时失败。通过检查只说明没有这些退步。首次结果不会被重新运行覆盖。

## 新组来源

使用 Commons 公开源文件，本地截取、裁切、转码、去音轨。原始视频、关节缓存和模型文件不随代码发布。

- side-finish、running-finish 来自 Erčulj 和 Štrumbelj（2015）的 [PLOS ONE 补充视频 S6 和 S8](https://journals.plos.org/plosone/article?id=10.1371/journal.pone.0128885)，[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。
- two-balls 来自 randychiu 的 [Kobe Bryant](https://commons.wikimedia.org/wiki/File:Kobe_Bryant.ogv)，[CC BY 2.0](https://creativecommons.org/licenses/by/2.0/)。
- truncated、drive-only 来自 Tim Shelby 的 [2012 Team USA basketball practice](https://commons.wikimedia.org/wiki/File:2012_Team_USA_basketball_practice.ogv)，[CC BY 2.0](https://creativecommons.org/licenses/by/2.0/)。
- bring-up、overhead-pass 来自 Benoît Prieur 的 [Basketpass](https://commons.wikimedia.org/wiki/File:Basketpass.webm)，[CC0](https://creativecommons.org/publicdomain/zero/1.0/)。
- catch、screened 来自 [Ain Star Game 2019 第 5 段](https://commons.wikimedia.org/wiki/File:Ain_Star_Game_2019_-_ASVEL_-_%C3%89lan_sportif_chalonnais_-_5.webm)。
