#!/system/bin/sh
# 卸载：摘链、删链、停刷新、清残留
LOG=/data/adb/ccb.log
PIDF=/data/local/tmp/ccb-refresh.pid

# 先停刷新循环，连它的 sleep 子进程一起收掉
if [ -f "$PIDF" ]; then
  p=$(cat "$PIDF" 2>/dev/null)
  if [ -n "$p" ]; then
    kill -STOP "$p" 2>/dev/null
    ps -A -o PID,PPID 2>/dev/null | awk -v p="$p" '$2 == p {print $1}' | while read -r c; do
      [ -n "$c" ] && kill -9 "$c" 2>/dev/null
    done
    kill -9 "$p" 2>/dev/null
    sleep 1
  fi
fi

# 停侦察进程
DPID=/data/local/tmp/ccb-detect.pid
if [ -f "$DPID" ]; then
  p=$(cat "$DPID" 2>/dev/null)
  [ -n "$p" ] && kill -9 "$p" 2>/dev/null
fi

# 停守护进程（v1.2.1）
GPID=/data/local/tmp/ccb-sentinel.pid
if [ -f "$GPID" ]; then
  p=$(cat "$GPID" 2>/dev/null)
  [ -n "$p" ] && kill -9 "$p" 2>/dev/null
fi

# 兜底：pid 文件可能被系统清理或删掉，按 cmdline 把本模块残留进程扫干净
# （它自己 $$ 要排除，否则会把自己的卸载流程杀掉）
for d in /proc/[0-9]*; do
  p=${d#/proc/}
  [ "$p" = "$$" ] && continue
  tr '\0' ' ' < "$d/cmdline" 2>/dev/null | grep -q 'coloros-cloud-block' || continue
  kill -9 "$p" 2>/dev/null
done

for c in ccb_out ccb_in; do
  iptables -D OUTPUT -j "$c" 2>/dev/null
  iptables -D INPUT  -j "$c" 2>/dev/null
done
iptables -D ccb_out -j ccb_uid 2>/dev/null
iptables -D ccb_out -j ccb_detect 2>/dev/null
iptables -F ccb_out 2>/dev/null; iptables -X ccb_out 2>/dev/null
iptables -F ccb_in  2>/dev/null; iptables -X ccb_in  2>/dev/null
iptables -F ccb_uid 2>/dev/null; iptables -X ccb_uid 2>/dev/null
iptables -F ccb_detect 2>/dev/null; iptables -X ccb_detect 2>/dev/null

if command -v ip6tables >/dev/null 2>&1; then
  for c in ccb6_out ccb6_in; do
    ip6tables -D OUTPUT -j "$c" 2>/dev/null
    ip6tables -D INPUT  -j "$c" 2>/dev/null
  done
  ip6tables -F ccb6_out 2>/dev/null; ip6tables -X ccb6_out 2>/dev/null
  ip6tables -F ccb6_in  2>/dev/null; ip6tables -X ccb6_in  2>/dev/null
  ip6tables -F ccb_uid 2>/dev/null; ip6tables -X ccb_uid 2>/dev/null
fi

rm -f /data/adb/ccb-ips /data/adb/ccb-status /data/adb/ccb.conf.lf /data/adb/ccb-dyn /data/adb/ccb-dyn.new /data/adb/ccb-dyn.cur /data/adb/ccb-extra /data/adb/ccb-candidates.tsv /data/adb/ccb-detect.pid /data/adb/ccb-detect-uids /data/adb/ccb-watch.tmp /data/adb/ccb-detect.obs /data/adb/ccb-detect.raw /data/adb/ccb-detect.ctr /data/adb/ccb-detect.counters /data/adb/ccb-pkgmap /data/adb/ccb-newpkgs.tsv /data/adb/ccb-pkgmap.prev /data/adb/ccb-newpkg.k /data/adb/ccb-pkgmap.k /data/adb/ccb-pkgmap.prev.k /data/adb/ccb-promote.tmp /data/adb/ccb-extra.ts /data/adb/ccb-extra.ts.n /data/adb/ccb-extra.k /data/adb/ccb-extra.ts.k /data/adb/ccb.guard.cfg "$PIDF" "/data/local/tmp/ccb-detect.pid" "$GPID"
echo "coloros-cloud-block 已卸载，规则已清理" >> "$LOG"
