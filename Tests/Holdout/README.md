# ARC 0.7 实拍评测

**三分仍需手动复核。** 8 个片段共 494 帧，模型均正常运行。6 次真实出手中仅识别到 1 次罚球。三分 0/3，罚球 1/2，中投 0/1。5 个可标注的举球均漏检。模型运行帧数只反映执行情况。

## 首次测试与修复后复测

首次测试使用此前没有用于 ARC 调参的 6 个源文件。先检查宽画幅中的脚和场地线，再对裁剪片逐帧目测。首次推理前固定了 [取样区间、机位、手别、标注和容差](manifest.json)。没有由第二位标注者复核。三次三分来自同一场热身，球员可能重复。片段经过人工取景，样本量也很小，不适合估算普通用户的准确率。

| 指标 | [首次](initial.json) | [复测](replay.json) |
| --- | ---: | ---: |
| 三分举球及出手均在 ±2 帧内 | 0/3 | 0/3 |
| 全部投篮出手在 ±2 帧内 | 1/6 | 1/6 |
| 全部已标注举球在 ±2 帧内 | 0/5 | 0/5 |
| 起跳命中 / 落地命中 | 0/3、0/3 | 0/3、0/3 |
| 运球或传球误报举球 | 1/2 | 0/2 |
| 运球或传球误报出手 | 0/2 | 0/2 |

查看首次结果后，增加了低位运球过滤和手腕复核入口。复测属于回归测试。下一轮独立评测需另选球员和录像，保留本组用于跟踪问题。[逐项复测结果](Results.md) 含漏检和已知负例。原有 [0.6 开发样本](../FieldReport.md) 单独运行。

## 三分逐帧复核

| 片段 | 目测举球 | 手腕上抬提示 | 目测出手 | 手腕高点提示 |
| --- | ---: | ---: | ---: | ---: |
| three-a | 22 | 21 | 39 | 46 |
| three-b | 24 | 24 | 35 | 36 |
| three-c | 26 | 28 | 44 | 43 |

前两段缺少足够连续的球与手腕接近证据，常规选人未锁定投手。第三段还存在背景球干扰。手腕按钮仅用于跳帧，不能代替球离手的证据。第一段高点提示偏晚 7 帧。中投防守者或假动作可能干扰定位，传球也触发了手腕提示。请检查球员、逐帧调整后手动标记。界面手动选择投篮类型，不会判断三分线或是否命中。

## 标注与复现

- 源视频先统一到 30 fps，取左闭右开帧区间，再按宽、高、横纵偏移裁剪，静音并重新编码。时间从片段第 0 帧起算，±2 帧约 67 ms。目测标注受运动模糊、遮挡和重复帧影响。
- 举球取最后一段持续上移的开始。free-a 从胸前停顿后的再次上举计，free-b 开头已在举球，省略该标签。mid-a 排除前面的假动作。出手取目测球与手指分离的第一帧。起跳取双脚明显离地，落地取首次触地。three-b 脚尖接触不清，飞行阶段不计分。
- 只对确定不存在的事件计误报。未知事件不进分母。误差为检测时间减目测时间，仅对有检测的样本计算。漏检仍计入容差内命中率的分母。任何片段漏解码、缺模型帧或重复均会使流程失败。
- 在项目根目录执行下列命令。需 Python 3.9+、Swift 和带 libx264 的 FFmpeg，可用环境变量 FFMPEG 指定路径。下载只发生在本机，缓存放在 .build/v07。已缓存可加 --offline。--prepare-only 只准备素材。--check 按片段和事件检查复测基线，新增漏检、原本达标的时间超差或新增误报都会导致失败。通过回归检查不代表识别达到商用要求。

~~~sh
./scripts/model.sh
python3 -B -m unittest discover -s Tests/Holdout
python3 scripts/holdout.py --check
~~~

## 素材来源

测试录像和裁剪片不提交到 Git，不随 iOS App 发布。以下均来自 Wikimedia Commons。

| 用途 | 作者和原片 | 许可 |
| --- | --- | --- |
| 三次三分 | Benoît Prieur · [ASVEL 热身](https://commons.wikimedia.org/wiki/File:%C3%89chauffement_ASVEL_-_2018-04-28.webm) | [CC0](https://creativecommons.org/publicdomain/zero/1.0/) |
| 罚球 A | Chris93 · [Marianna Tolo](https://commons.wikimedia.org/wiki/File:Marianna_Tolo-lancer_franc-Open_LFB_2014.ogv) | [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| 罚球 B | Benoît Prieur · [Ain Star Game 2019](https://commons.wikimedia.org/wiki/File:Ain_Star_Game_2019_-_ASVEL_-_%C3%89lan_sportif_chalonnais_-_4.webm) | [CC0](https://creativecommons.org/publicdomain/zero/1.0/) |
| 中投 | Koavf · [Indiana Legends vs Indiana Lyons](https://commons.wikimedia.org/wiki/File:Indiana_Legends_Versus_Indiana_Lyons,_20240224_183141_%28165%29_%28165%29.webm) | [CC0](https://creativecommons.org/publicdomain/zero/1.0/) |
| 运球 | Mart570 · [Basic Types of Dribbling](https://commons.wikimedia.org/wiki/File:Basketball-Basic_Types_of_Dribbling.webm) | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| 传球 | Benoît Prieur · [ASVEL vs Gravelines](https://commons.wikimedia.org/wiki/File:ASVEL-Gravelines_-_2018-04-28_-_2.webm) | [CC0](https://creativecommons.org/publicdomain/zero/1.0/) |

## 模拟器复测三分

安装本项目的 Debug 版本，在模拟器中准备好一次空白会话，退出 ARC。随后可从项目根目录直接测试导入和分析。这个启动参数仅适用于 Debug 模拟器，真机和发布版本不会自动读取示例。

~~~sh
appdata="$(xcrun simctl get_app_container booted local.arc.shotstudio data)" &&
cp .build/v07/three-a.mp4 "$appdata/Library/Caches/ARC-three-a.mp4" &&
xcrun simctl launch booted local.arc.shotstudio -ARCThreePointExample
~~~

iPhone 16 模拟器（iOS 18.4）已通过上述调试入口加载 three-a，界面显示 Core ML + Motion，自动标记为 0。该次模拟器没有显示 Mac 评测中出现的手腕定位按钮。逐帧手动标记第 22 和 39 帧后，三分正面右手报告正确显示 567 ms 和 Manual markers。这个测试不覆盖相册选择回调，也不代表真机表现。
