#!/system/bin/sh
# v1.2.12：xtables 锁被别的模块（如 AGH）占住时，单次 -w 5 等不到就重试一次
ipw() { c=$1; shift; "$c" -w 5 "$@" 2>/dev/null; rc=$?; if [ "$rc" = 4 ]; then sleep 1; "$c" -w 5 "$@" 2>/dev/null; rc=$?; fi; return $rc; }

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
  cat "$d/cmdline" 2>/dev/null | tr '\0' ' ' | grep -q 'coloros-cloud-block' || continue
  kill -9 "$p" 2>/dev/null
done

for c in ccb_out ccb_in; do
  while ipw iptables -C OUTPUT -j "$c" 2>/dev/null; do ipw iptables -D OUTPUT -j "$c" 2>/dev/null || break; done
  while ipw iptables -C INPUT -j "$c" 2>/dev/null; do ipw iptables -D INPUT -j "$c" 2>/dev/null || break; done
done
ipw iptables -D ccb_out -j ccb_uid 2>/dev/null
ipw iptables -D ccb_out -j ccb_detect 2>/dev/null
ipw iptables -F ccb_out 2>/dev/null; ipw iptables -X ccb_out 2>/dev/null
ipw iptables -F ccb_in  2>/dev/null; ipw iptables -X ccb_in  2>/dev/null
ipw iptables -F ccb_uid 2>/dev/null; ipw iptables -X ccb_uid 2>/dev/null
ipw iptables -F ccb_detect 2>/dev/null; ipw iptables -X ccb_detect 2>/dev/null

if command -v ip6tables >/dev/null 2>&1; then
  for c in ccb6_out ccb6_in; do
    while ipw ip6tables -C OUTPUT -j "$c" 2>/dev/null; do ipw ip6tables -D OUTPUT -j "$c" 2>/dev/null || break; done
    while ipw ip6tables -C INPUT -j "$c" 2>/dev/null; do ipw ip6tables -D INPUT -j "$c" 2>/dev/null || break; done
  done
  ipw ip6tables -F ccb6_out 2>/dev/null; ipw ip6tables -X ccb6_out 2>/dev/null
  ipw ip6tables -F ccb6_in  2>/dev/null; ipw ip6tables -X ccb6_in  2>/dev/null
  ipw ip6tables -F ccb6_detect 2>/dev/null; ipw ip6tables -X ccb6_detect 2>/dev/null
  ipw ip6tables -F ccb6_uid 2>/dev/null; ipw ip6tables -X ccb6_uid 2>/dev/null
  ipw ip6tables -F ccb_uid 2>/dev/null; ipw ip6tables -X ccb_uid 2>/dev/null
fi

rm -rf /data/adb/ccb-detect.lock
rm -f /data/adb/ccb-ips /data/adb/ccb-status /data/adb/ccb.conf.lf /data/adb/ccb-dyn /data/adb/ccb-dyn.new /data/adb/ccb-dyn.cur /data/adb/ccb-extra /data/adb/ccb-candidates.tsv /data/adb/ccb-detect.pid /data/adb/ccb-detect-uids /data/adb/ccb-watch.tmp /data/adb/ccb-detect.obs /data/adb/ccb-detect.raw /data/adb/ccb-detect.ctr /data/adb/ccb-detect.counters /data/adb/ccb-pkgmap /data/adb/ccb-newpkgs.tsv /data/adb/ccb-pkgmap.prev /data/adb/ccb-newpkg.k /data/adb/ccb-pkgmap.k /data/adb/ccb-pkgmap.prev.k /data/adb/ccb-promote.tmp /data/adb/ccb-doh.tmp /data/adb/ccb-detect.ctr6 /data/adb/ccb-detect.counters6 /data/adb/ccb-detect.keys /data/adb/ccb-extra.ts /data/adb/ccb-extra.ts.n /data/adb/ccb-extra.k /data/adb/ccb-extra.ts.k /data/adb/ccb.guard.cfg "$PIDF" "/data/local/tmp/ccb-detect.pid" "$GPID" /data/local/tmp/ccb-snap.pid /data/local/tmp/ccb-volkey.pid /data/local/tmp/ccb-volkey.fifo /data/adb/ccb-v6-fails /data/adb/ccb-v6-fails.tmp /data/adb/ccb-v6-round /data/adb/ccb-v6-alarm /data/adb/ccb-v6-stop /data/adb/ccb-v6-failn /data/adb/ccb-pkg-res /data/adb/ccb-pkg-miss /data/adb/ccb-uid-miss
echo "coloros-cloud-block 已卸载，规则已清理" >> "$LOG"
