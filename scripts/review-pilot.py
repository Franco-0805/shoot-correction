"""Make an offline review page from the verified pilot and local clips."""
import argparse
import base64
from html import escape
import os
import subprocess

from association import records
from occlusion import challenge, comparison, FRESH
from independent import CACHE
from quality import audit

parser = argparse.ArgumentParser(description=__doc__)
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--compare", action="store_true", help="Overlay the 0.9.4 replay on the frozen first pass")
mode.add_argument("--occlusion", action="store_true", help="Compare 0.9.4 to 0.9.5 and show the separate challenge")
args = parser.parse_args()
compare = args.compare or args.occlusion
spec, first, saved = comparison() if args.occlusion else records()
predictions = saved if compare else first
old = {p["file"]: p for p in first}
before = audit(spec, spec["points"], first)
result = audit(spec, spec["points"], predictions)
locations = result["locations"]
metrics = result["metrics"]
by_file = {p["file"]: p for p in predictions}
names = ["户外接球跳投", "热身 01", "热身 02", "热身 03", "热身 04", "热身 05",
         "热身 06", "热身 07", "胸前传球", "变向运球 A", "变向运球 B", "变向运球 C",
         "训练正面", "训练侧面", "重遮挡 A", "重遮挡 B", "原地运球"]
events = {"Ball lift": "举球", "Takeoff": "起跳", "Release": "出手"}
if compare:
    title = "投篮追踪对比"
    version = "0.9.4 → 0.9.5" if args.occlusion else "0.9.3 → 0.9.4"
    headline = "同一段投篮，ARC 跟对球了吗？"
    marker = '旧版球心，<b style="color:#007384">蓝色圆点</b>为新版球心'
else:
    title = "首次外部测试"
    version = "0.9.3"
    headline = "第一次遇到这些投篮，ARC 看到了什么？"
    marker = "首次推理球心"
page = ['''<!doctype html><html lang="zh"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>ARC · ''' + title + '''</title>
<style>
body{background:#faf7ed;color:#211f19;font:16px/1.65 system-ui;max-width:1060px;margin:32px auto;padding:0 18px}
h1{font-size:clamp(24px,5vw,40px);margin:8px 0}b,a{color:#a5370c}
nav{display:flex;flex-wrap:wrap;gap:6px}nav a{padding:3px 10px;border:1px solid #d9d5c8;border-radius:16px;text-decoration:none}
section{border-top:1px solid #cecabc;margin:28px 0;padding-top:6px}h2{margin:6px 0;font-size:22px}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(124px,1fr));gap:8px}
figure{margin:0;max-width:180px;font-size:13px}svg{display:block;width:100%;background:#222;border-radius:6px}
figcaption{padding:4px 0}summary{cursor:pointer;color:#904020}video{max-height:60vh;max-width:100%}
small{color:#67645c}p{margin:8px 0 16px}footer{padding:20px 0;border-top:1px solid #cecabc}
</style>''', f'''<body id="top"><b>ARC　/　{version}　＋　2026.12.14</b>
<h1>{headline}</h1>
<p>12 次投篮，5 段对照。7 次投篮来自同一场热身。仅供诊断，未计入独立验收。</p>
<p><b>绿圈</b>为目测球心及容差，<b>橙色十字</b>为{marker}。帧号从 0 开始，每秒 30 帧。未标注的事件不评分。</p><nav>''']
assert len(names) == len(spec["cases"])
sections = list(zip(spec["cases"], names))
if compare:
    featured = {"gym-side": 0, "warm-5": 1, "gym-front": 2}
    if args.occlusion:
        featured = {"warm-2": 0, "warm-3": 1, "warm-6": 2}
        page.append('<a href="#challenge">查看新增对抗录像</a>')
    sections.sort(key=lambda pair: featured.get(pair[0]["id"], 3))
for c, name in sections:
    page.append(f'<a href="#{c["id"]}">{name}</a>')
page.append('</nav><p>' + '　·　'.join(
    label + (f" {before['metrics'][key][0]}/{before['metrics'][key][1]} →" if compare else "") +
    f" {metrics[key][0]}/{metrics[key][1]}" for key, label in
    [('Release','出手'), ('Ball lift','举球'), ('Ball','球心'), ('False alarms','误报')]) + '</p>')
for c, name in sections:
    key = c["id"]
    movie = key + ".mp4"
    p = by_file[movie]
    lines = []
    for event in list(c["frames"]) + c["absent"]:
        ms = p["timesMS"].get(event)
        expected = c["frames"].get(event, "无")
        actual = str(round(ms * .03)) if ms is not None else '无'
        if event in p["assisted"]:
            actual += '（辅助）'
        if compare:
            earlier = old[movie]["timesMS"].get(event)
            previous = str(round(earlier * .03)) if earlier is not None else "无"
            if event in old[movie]["assisted"]:
                previous += "（辅助）"
            actual = previous + " → " + actual
        lines.append(f'{events[event]}　{expected} → {actual}')
    legend = "目测 → " + version if compare else "目测 → ARC"
    page.append(f'<section id="{key}"><h2>{name}</h2><small>{legend}　｜　姿态覆盖 {p["poseFrames"]}/{p["frames"]} 帧</small>')
    if args.occlusion and key == "warm-3":
        lines.append("肩部退步，第 31、33 帧从命中变为缺失")
    page.append('<p>' + '　·　'.join(lines) + '</p><div class="cards">')
    if key in spec["points"]:
        grid = spec["points"][key]
        w, h = grid["size"]
        for i, (x, y, radius) in enumerate(grid["ball"]):
            frame = grid["first"] + i * grid["step"]
            jpg = subprocess.check_output([os.environ.get("FFMPEG","ffmpeg"), "-v","error",
                    "-i", CACHE / movie, "-vf", f"select=eq(n\\,{frame})",
                    "-frames:v","1","-q:v","2","-f","mjpeg","-"])
            if not jpg:
                raise ValueError(f"Missing frame {key} {frame}")
            image = base64.b64encode(jpg).decode("ascii")
            state = {"+":"命中","x":"偏离","-":"无轨迹"}[locations[key]["ball"][i]]
            page.append(f'<figure><svg viewBox="0 0 {w} {h}"><image width="{w}" height="{h}" href="data:image/jpeg;base64,{image}"/>')
            page.append(f'<circle cx="{x}" cy="{y}" r="{radius}" fill="none" stroke="#20ff9b" stroke-width="1.8"/>')
            point = old[movie]["locations"][frame].get("ball")
            if point:
                a,b = point
                page.append(f'<path d="M-5 0H5 M0 -5V5" transform="translate({a*w} {b*h})" stroke="#ff6000" stroke-width="2.5"/>')
            if compare:
                prior = {"+":"命中","x":"偏离","-":"无轨迹"}[before["locations"][key]["ball"][i]]
                state = prior + " → " + state
                current = p["locations"][frame].get("ball")
                if current:
                    a, b = current
                    page.append(f'<circle cx="{a*w}" cy="{b*h}" r="2.75" fill="#00edff" stroke="#102745" stroke-width="1"/>')
            page.append(f'</svg><figcaption>第 {frame} 帧 · {state}</figcaption></figure>')
    page.append(f'</div><details><summary>播放片段</summary><video controls playsinline preload="none" src="{escape(movie)}"></video></details></section>')
if args.occlusion:
    test, _, review = challenge()
    cues = {p["file"]:p.get("flightReviewFrame") for p in review}
    page.append('''<section id="challenge"><h2>新增录像 · 强对抗与无球动作</h2>
<p>全景复核确认 A 是传球，B 是上篮。两段均已从常规投篮计时中移除。</p>
<p>下方按钮可在原片段中对比目测与导航位置。帧号从 0 开始。</p>''')
    labels = ["A · 跳起传球", "B · 对抗上篮", "防守移动", "空手起跳 A", "空手起跳 B"]
    for c, name in zip(test["cases"],labels):
        movie = c["id"] + ".mp4"
        src = os.path.relpath(FRESH / movie,CACHE)
        if not (FRESH / movie).is_file():
            raise FileNotFoundError(src)
        page.append(f'<h3>{name}</h3><div><video controls playsinline preload="metadata" src="{escape(src)}"></video><p>')
        for label, frame in [("目测",c["frames"].get("Release")),("导航",cues[movie])]:
            if frame is not None:
                page.append(f'<button data-frame="{frame}">{label} · 第 {frame} 帧</button> ')
        page.append('</p></div>')
    page.append('''</section><script>
document.querySelectorAll('button[data-frame]').forEach(button => {
    button.onclick = () => {
        const video = button.closest('div').querySelector('video');
        video.pause();
        video.currentTime = (Number(button.dataset.frame)+0.5)/30;
    };
});
</script><style>button{padding:8px 14px;color:#933706;background:white;border:1px solid #c6bdae;
border-radius:8px;font:inherit;cursor:pointer}button:focus{background:#ffddc4}</style>
<p><a href="https://commons.wikimedia.org/wiki/File:Mad_Ants_VS_Drive.webm">比赛</a> · Tamara Chaos-Events，
<a href="https://creativecommons.org/licenses/by/3.0/">CC BY 3.0</a>。
<a href="https://commons.wikimedia.org/wiki/File:EVD-baloncesto-003.ogv">无球练习</a> · Evdcoldeportes，
<a href="https://creativecommons.org/licenses/by-sa/2.5/co/">CC BY-SA 2.5 CO</a>，截取版本沿用该许可。</p>''')
page.append('''<footer>仅本机复核。录像已截取、裁切、转码和静音，抽帧叠加了测试标记。
<a href="https://commons.wikimedia.org/wiki/File:Ambassador_Nicholas_Burns_plays_basketball_with_Chinese_students_in_Zhijiang_Dong_Autonomous_County.webm">户外及传球</a> · 美国驻华大使，Commons 标为美国公有领域。
<a href="https://commons.wikimedia.org/wiki/File:Escalfament_VBC.ogv">热身</a> · Coentor。
<a href="https://commons.wikimedia.org/wiki/File:Cambio_giro_invertido_con_audio.ogv">运球</a> · Basquet-multi。
后两者及其改编片段和标记图使用 <a href="https://creativecommons.org/licenses/by-sa/3.0/">CC BY-SA 3.0</a>。
<a href="https://commons.wikimedia.org/wiki/File:中国男篮在京公开训练_将迎实战检验.webm">训练、重遮挡和原地运球</a> · 中国新闻社，<a href="https://creativecommons.org/licenses/by/4.0/">CC BY 4.0</a>。
<a href="#top">回到顶部</a></footer></body></html>''')
(CACHE / ("occlusion.html" if args.occlusion else "compare.html" if compare else "review.html")).write_text("\n".join(page))
