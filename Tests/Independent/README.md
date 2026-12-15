# ARC 0.9.3 外部录像首次测试

2026-12-14 · [测试版本 8ad2d38](https://github.com/Franco-0805/shoot-correction/commit/8ad2d38189e03aa62d65e72a088f0e53fdd8ebe5) · macOS Vision 和 Core ML

**两批共 12 次投篮、5 段对照，来自 4 份新原片。8 次能看清离手的投篮只命中 1 次。** 7 次可评分的举球命中 1 次。唯一命中的举球和出手均来自同一段户外视频，需要用户确认。球心抽样合计 10/44，肩部位置 27/44。5 段对照均无误报，其中 2 段全程没有选中姿态。两批共 1,150 帧，在 Mac 上各跑两遍，逐段输出相同。

**最明确的错误出现在第二批 gym-side。** 第 45 到 63 帧每隔 3 帧抽样一次，连续 7 个预测球心都在标注图的 x=31–32、y=114–117 附近，对应墙边静止的备用球。此时球员正把另一颗球从腰间举到头顶。可在本地对照页的「训练侧面」复核。优先验证持球关系能否排除背景球，同时保留罚球准备时手中不动的球。

两批均未验证跨组球员身份及手机机型，不计入正式手机验收。同一版本在开发集的出手为 5/5。新录像暴露了多人热身时的选人和跟球问题。两批录像的构成不同，不能从这个差异推算实际用户的准确率。

[查看 0.9.4 同批录像的回放对比](Association.md) · [查看 0.9.5 遮挡测试和新增录像](Occlusion.md)

## 第一批 · 户外与多人热身

三个新源文件，8 次投篮和 4 段对照。一次户外接球跳投，七次来自同一场多人热身。按原视频隔离，验收前未参与 ARC 调参。多次投篮可能来自同一人，缺乏跨数据集的球员编号和拍摄设备记录。**作为外部试测单列，正式手机验收仍为 0/200。** 以后复跑这些镜头不能再算首次测试。

| 指标 | 户外 | 多人热身 | 合计 |
| --- | ---: | ---: | ---: |
| 举球在 ±2 帧内 | 1/1 | 0/4 | 1/5 |
| 出手在 ±2 帧内 | 1/1 | 0/4 | 1/5 |
| 起跳在 ±2 帧内 | 0/1 | 无标注 | 0/1 |
| 球心在标注半径内 | 5/6 | 0/22 | 5/28 |
| 肩部在标注容差内 | 6/6 | 8/22 | 14/28 |

- 户外举球和出手都晚一帧，均为辅助标记，仍需用户复核。排除辅助标记则出手为 0/5。
- warm-2、warm-3 共 12 个抽样帧全无球轨迹。warm-2 有 5 帧肩部偏向右侧，另 1 帧缺失。warm-5 的 6 帧肩部均接近目标，但球心 5 帧偏离、1 帧缺失。warm-6 在 4 帧里丢球 1 帧、偏离 3 帧。仅凭偏离不能断定跟到了另一颗球。
- 胸前传球和三段变向运球合计 0/4 误报。传球全程没有选中姿态，有姿态的对照仅为同一来源的三段运球。不能推断误报率已达标。
- 起跳仅标了一次，落地未评分。缺少清晰的地面接触画面，机位上移、鞋底遮挡和地板过曝都会影响判断。没有用场上位置猜测投篮距离。

[逐段明细](Results.md) · [冻结取样和标注](pilot.json) · [首次输出](first.json)

## 第二批 · 公开训练

第一批测完后另选原片，维持同一模型、算法和计分规则，再次于推理前冻结标注。第二批 384 帧来自同一段带字幕的 25 fps 新闻录像，转换到 30 fps 会产生重复帧。切出 4 个投篮片段和 1 段运球。它们有明显的拍摄与遮挡限制。

| 片段 | 可评分事件 | 结果 | 球心 | 肩部 |
| --- | --- | --- | ---: | ---: |
| gym-front | 举球、出手 | 均漏检 | 5/8 | 8/8 |
| gym-side | 举球 | 漏检，球离手时已出画 | 0/8 | 5/8 |
| blocked-a、blocked-b | 各一次出手 | 两次均漏检 | 未标注 | 未标注 |
| bounce | 无投篮 | 没有误报，也没有选中姿态 | 未标注 | 未标注 |

两段重遮挡出手只见球和手的分离，身体被前景人员挡住，不能据此判断系统是否选对人。正面训练片段在出手标注帧没有球轨迹。字幕遮住部分下肢，未评起跳和落地。

[逐段明细](Practice.md) · [冻结清单](practice.json) · [首次输出](practice-first.json)

## 方法

先将录像转换成 30 fps，以第 0 帧为起点。人工指定固定取景、拍摄方向和手别。由助手观察抽帧图标注，未经第二位标注者复核。取投篮前球持续上升的起点、球手分离可见的首帧及双脚离地的首帧。画面模糊时仍可能有目测误差。warm-1、4、7 的离手与篮板或篮网重叠，只评举球。warm-2、3、6 的举球受遮挡，只评出手。其余两次同时评估两项。漏检留在分母内。第一批对有出手标注的片段、第二批对训练正面和侧面片段，均在投篮附近按固定间距抽样。坐标相对于标注图尺寸，左上角为原点。肩部容差为图高的 7.5%，仅用于诊断。

第一批首次推理前固定了[清单](pilot.json) 的 SHA-256、原片摘要、区间及标注。使用项目原有的评分逻辑，检测器、模型和阈值未改。首次运行因系统临时目录不可写而没有产出预测，随后在本机成功完成首次推理。第二次完整解码复测的 766 帧均运行了 Core ML，全部输出与首次相同。实机性能及原生 iPhone 识别仍未验证。

## 复核

前两条命令只需 Python。其余命令需按根目录说明准备 macOS、Swift、Core ML 模型和 FFmpeg，录像缓存位于 `.build/ind`。已有缓存时可给两条复跑命令加 `--offline`。可设置环境变量 `FFMPEG` 指向本机可执行文件。

```sh
python3 -B scripts/independent.py
python3 -B scripts/independent.py --practice
python3 -B scripts/independent.py --replay
python3 -B scripts/independent.py --practice --replay
python3 -B scripts/review-pilot.py
```

复跑输出在 `.build/ind/Replay.md` 和同目录的 `practice-Replay.md`，不改首次记录。用浏览器打开本机 `.build/ind/review.html` 对比目测球心与首次预测。录像请留在页面同目录。

## 素材

- [户外和传球](https://commons.wikimedia.org/wiki/File:Ambassador_Nicholas_Burns_plays_basketball_with_Chinese_students_in_Zhijiang_Dong_Autonomous_County.webm) 来自美国驻华大使，Commons 标为美国公有领域。
- [Escalfament VBC](https://commons.wikimedia.org/wiki/File:Escalfament_VBC.ogv) 来自 Coentor，[Cambio giro invertido con audio](https://commons.wikimedia.org/wiki/File:Cambio_giro_invertido_con_audio.ogv) 来自 Basquet-multi。两者及其本地改编片段和标记图均使用 [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/)。
- [中国男篮在京公开训练 将迎实战检验](https://commons.wikimedia.org/wiki/File:中国男篮在京公开训练_将迎实战检验.webm) 来自中国新闻社，[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。
- 视频仅在本机截取、转码、裁切、去音轨和抽帧标记。仓库不分发媒体。未使用 [CourtSense](https://huggingface.co/datasets/peter00796/CourtSense_dataset) 的录像，作者要求复用前联系授权。
