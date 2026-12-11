#!/system/bin/sh
# 操作入口：点面具「操作」→ 生成本地状态页 → busybox httpd 绑 127.0.0.1 → 浏览器打开。
# 只在点击时拉起 httpd，端口仅本机可达；不等待按键、不依赖终端、不常驻监听 /dev/input。
# 页面是点击瞬间的快照，重新点「操作」即刷新。

# 别的模块（如 AGH）占住 xtables 锁时，单次 -w 5 等不到就重试一次
ipw() { c=$1; shift; "$c" -w 5 "$@" 2>/dev/null; rc=$?; if [ "$rc" = 4 ]; then sleep 1; "$c" -w 5 "$@" 2>/dev/null; rc=$?; fi; return $rc; }

MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block

DATA=/data/adb/coloros-cloud-block
UI=$DATA/ui
mkdir -p "$UI" 2>/dev/null

# 读配置：与 service/detect/guard 同口径，先剥 CRLF 再 source
if [ -f "$MODDIR/config.conf" ]; then
  tr -d '\r' < "$MODDIR/config.conf" > "$DATA/action.cfg" 2>/dev/null
  if [ -s "$DATA/action.cfg" ]; then . "$DATA/action.cfg"; else . "$MODDIR/config.conf"; fi
fi
UI_PORT=${UI_PORT:-8765}
REPO_URL=${REPO_URL:-https://github.com/dioedh/coloros-cloud-block}

BB=/data/adb/magisk/busybox
[ -x "$BB" ] || BB=$(command -v busybox 2>/dev/null)

# CLI：直接打开仓库
case "$1" in
  repo|github|home)
    am start -a android.intent.action.VIEW -d "$REPO_URL" >/dev/null 2>&1 || echo "打开失败：$REPO_URL"
    exit 0 ;;
esac

if [ -z "$BB" ]; then
  echo "缺少 busybox，无法启动本地页面"
  exit 1
fi

esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

ver=$(grep -E '^version=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2)
[ -n "$ver" ] || ver=?

ipw iptables -n -L ccb_out >/dev/null 2>&1 && c_out=正常 || c_out=缺失
ipw iptables -S OUTPUT 2>/dev/null | grep -q -- '-j ccb_out' && j_out=在 || j_out=缺失
ipw iptables -S INPUT 2>/dev/null | grep -q -- '-j ccb_in' && j_in=在 || j_in=缺失

n_out=$(ipw iptables -S ccb_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')
n_in=$(ipw iptables -S ccb_in 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')
n_uid=$(ipw iptables -S ccb_out 2>/dev/null | grep -c 'uid-owner')
if command -v ip6tables >/dev/null 2>&1; then
  n_v6=$(ipw ip6tables -S ccb6_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')
  n_v6uid=$(ipw ip6tables -S ccb6_uid 2>/dev/null | grep -c 'uid-owner')
else
  n_v6=-; n_v6uid=-
fi

# 命中 Top5：pkts|bytes|target|dest（-nvL 的第 9 列是 destination）
hits=$(ipw iptables -nvL ccb_out 2>/dev/null \
  | awk '$1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && ($1 + $2) > 0 { print $1"|"$2"|"$3"|"$9 }' \
  | head -5)

CAND=$DATA/candidates.tsv
if [ -f "$CAND" ]; then
  cand_n=$(wc -l < "$CAND" 2>/dev/null)
  cand_rows=$(awk -F'|' '{ printf "<tr><td>%s</td><td>%s</td><td>%s:%s</td><td>%s</td><td>%s</td></tr>\n", $2, $3, $4, $5, $7, $8 }' "$CAND" | tail -n 10)
else
  cand_n=0
  cand_rows=''
fi

alive() { p=$(cat "$1" 2>/dev/null); [ -n "$p" ] && kill -0 "$p" 2>/dev/null && printf '运行中 %s' "$p" || printf '未运行'; }
st_detect=$(alive /data/local/tmp/ccb-detect.pid)
st_refresh=$(alive /data/local/tmp/ccb-refresh.pid)
st_guard=$(alive /data/local/tmp/ccb-sentinel.pid)

now=$(date '+%Y-%m-%d %H:%M:%S')

hits_rows=$(printf '%s\n' "$hits" | while IFS='|' read -r p b t d; do
  [ -n "$p" ] || continue
  printf '<tr><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>\n' "$p" "$b" "$t" "$d"
done)
[ -n "$hits_rows" ] || hits_rows='<tr><td colspan="4" class="empty">暂无命中</td></tr>'
[ -n "$cand_rows" ] || cand_rows='<tr><td colspan="5" class="empty">无候选（尚未采样或被排除）</td></tr>'
log_html=$(tail -n 8 "$DATA/log" 2>/dev/null | esc)

cat > "$UI/index.html" <<HTML
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>ColorOS 云控拦截</title>
<style>
:root{color-scheme:dark}
*{box-sizing:border-box}
body{margin:0;padding:18px 14px 28px;background:#0f1115;color:#e6e8ee;
  font:15px/1.55 -apple-system,"HarmonyOS Sans","Noto Sans SC",sans-serif}
h1{margin:0 0 4px;font-size:19px;font-weight:600;letter-spacing:.3px}
h2{margin:22px 0 8px;font-size:14px;font-weight:600;color:#9aa4b8;letter-spacing:.5px}
.meta{color:#7c8699;font-size:12px}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(96px,1fr));gap:8px;margin-top:16px}
.card{background:#171a21;border:1px solid #232833;border-radius:10px;padding:10px 11px}
.card .k{color:#7c8699;font-size:11px;letter-spacing:.4px}
.card .v{margin-top:3px;font-size:17px;font-weight:600;font-variant-numeric:tabular-nums}
.card .v.ok{color:#55d08a}.card .v.bad{color:#f0736f}
table{width:100%;border-collapse:collapse;font-size:12.5px;
  font-variant-numeric:tabular-nums;background:#171a21;border-radius:10px;overflow:hidden}
th,td{padding:7px 9px;text-align:left;border-bottom:1px solid #232833;white-space:nowrap}
th{color:#7c8699;font-weight:500;font-size:11px}
tr:last-child td{border-bottom:0}
td{color:#cfd5e3}
.empty{color:#5d667a;text-align:center;padding:14px}
pre{margin:0;padding:11px;background:#171a21;border:1px solid #232833;border-radius:10px;
  font-size:11.5px;line-height:1.5;color:#9aa4b8;overflow-x:auto;white-space:pre-wrap;word-break:break-all}
.pill{display:inline-block;padding:2px 8px;border-radius:999px;font-size:11px;
  background:#1d2330;color:#8c96aa;border:1px solid #2a3140}
footer{margin-top:24px;padding-top:14px;border-top:1px solid #232833;
  color:#6b7488;font-size:12px;display:flex;justify-content:space-between;gap:10px;flex-wrap:wrap}
a{color:#6ea8fe;text-decoration:none}
</style>
</head>
<body>
<h1>ColorOS 远程风控拦截</h1>
<div class="meta">v$ver · 快照 $now · 重新点「操作」刷新</div>

<div class="grid">
  <div class="card"><div class="k">出站链</div><div class="v $( [ "$c_out" = 正常 ] && echo ok || echo bad )">$c_out</div></div>
  <div class="card"><div class="k">出站跳转</div><div class="v $( [ "$j_out" = 在 ] && echo ok || echo bad )">$j_out</div></div>
  <div class="card"><div class="k">入站跳转</div><div class="v $( [ "$j_in" = 在 ] && echo ok || echo bad )">$j_in</div></div>
  <div class="card"><div class="k">出站拦截</div><div class="v">$n_out</div></div>
  <div class="card"><div class="k">入站拦截</div><div class="v">$n_in</div></div>
  <div class="card"><div class="k">按 uid 拦截</div><div class="v">$n_uid</div></div>
  <div class="card"><div class="k">v6 出站</div><div class="v">$n_v6</div></div>
  <div class="card"><div class="k">v6 uid</div><div class="v">$n_v6uid</div></div>
</div>

<h2>进程</h2>
<table>
<tr><th>侦察</th><th>刷新</th><th>守护</th></tr>
<tr><td>$st_detect</td><td>$st_refresh</td><td>$st_guard</td></tr>
</table>

<h2>命中 Top 5</h2>
<table>
<tr><th>包数</th><th>字节</th><th>动作</th><th>目标</th></tr>
$hits_rows
</table>

<h2>上传候选（最近 10 / 共 $cand_n）</h2>
<table>
<tr><th>uid</th><th>包名</th><th>目标</th><th>上传</th><th>命中</th></tr>
$cand_rows
</table>

<h2>日志尾部</h2>
<pre>$log_html</pre>

<footer>
  <span><span class="pill">仅本机 127.0.0.1:$UI_PORT</span></span>
  <span><a href="$REPO_URL">项目主页</a></span>
</footer>
</body>
</html>
HTML

# httpd 单实例：已有监听就复用，没有才拉起
"$BB" netstat -ltn 2>/dev/null | grep -q ":$UI_PORT" || {
  "$BB" httpd -p "127.0.0.1:$UI_PORT" -h "$UI" >/dev/null 2>&1 &
  sleep 0.3
}

if am start -a android.intent.action.VIEW -d "http://127.0.0.1:$UI_PORT/" >/dev/null 2>&1; then
  echo "已打开本地状态页：http://127.0.0.1:$UI_PORT/"
else
  echo "唤起浏览器失败，请手动访问：http://127.0.0.1:$UI_PORT/"
fi
