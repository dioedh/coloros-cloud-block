#!/system/bin/sh
# 云控模块热加载：把暂存目录的文件替换进模块目录并立刻重建规则（不重启）
# 用法：sh hotload.sh /data/local/tmp/ccb-src   |   sh hotload.sh rollback
SRC=${1:-/data/local/tmp/ccb-src}
M=/data/adb/modules/coloros-cloud-block
CCBD=/data/adb/coloros-cloud-block
LOG=$CCBD/log
mkdir -p "$CCBD" 2>/dev/null
BIN="module.prop config.conf service.sh detect.sh ccb-guard.sh ccb-promote.sh uninstall.sh action.sh customize.sh README.md CHANGELOG.md DISCLAIMER.md skip_mount"
SHF="service.sh detect.sh ccb-guard.sh ccb-promote.sh uninstall.sh action.sh customize.sh"
log() { echo "$(date '+%F %T') [hotload] $*" >> "$LOG"; }

# 从带 WebUI 的版本升级上来时，模块目录里会留下 webroot/ 和一条 root 快照循环。
# 新版没有任何消费者，必须清掉：旧循环会继续每 5 秒写文件，页面文件也永远占着位置。
purge_webui() {
  if [ -d "$M/webroot" ]; then
    rm -rf "$M/webroot"
    echo "已删除旧 webroot 目录"
  fi
  for p in $(ps -A -o PID,ARGS 2>/dev/null | awk '/ccb-snap-loop/ && $2 != "awk" {print $1}'); do
    kill -9 "$p" 2>/dev/null
  done
  rm -f /data/local/tmp/ccb-snap.pid
}

if [ "$SRC" = rollback ]; then
  last=$(ls -d /data/local/tmp/ccb-backup-* 2>/dev/null | tail -n 1)
  [ -z "$last" ] && { echo "没有备份可回滚"; exit 1; }
  echo "回滚源：$last"
  for f in $BIN; do
    [ -f "$last/$f" ] && cp "$last/$f" "$M/$f"
  done
  for f in $SHF; do chmod 755 "$M/$f" 2>/dev/null; done
  chmod 644 "$M/module.prop" "$M/config.conf" "$M/README.md" "$M/CHANGELOG.md" "$M/DISCLAIMER.md" "$M/skip_mount" 2>/dev/null
  # 备份里带 webroot 说明备份自旧版，回滚要把它一起还原，否则旧 service.sh 起不了快照循环
  if [ -d "$last/webroot" ]; then
    mkdir -p "$M/webroot"
    cp -r "$last/webroot/." "$M/webroot/" 2>/dev/null
  fi
  CCB_NO_LOOP=1 sh "$M/service.sh" >/dev/null 2>&1
  log "已回滚到 $last"
  echo "回滚完成"
  exit 0
fi

[ -d "$SRC" ] || { echo "源目录不存在：$SRC"; exit 1; }
[ -d "$M" ] || { echo "模块目录不存在：$M"; exit 1; }

# 1) 语法检查：任何一个不过就不动线上文件
for f in $SHF; do
  [ -f "$SRC/$f" ] || { echo "源里缺文件：$f"; exit 1; }
  sh -n "$SRC/$f" || { echo "语法检查失败：$f"; exit 1; }
done
echo "语法检查通过（7 个脚本）"

# 2) 备份当前模块
BK=/data/local/tmp/ccb-backup-$(date +%Y%m%d-%H%M%S)
mkdir -p "$BK"
for f in $BIN; do
  [ -f "$M/$f" ] && cp "$M/$f" "$BK/$f" 2>/dev/null
done
[ -d "$M/webroot" ] && cp -r "$M/webroot" "$BK/webroot" 2>/dev/null
echo "已备份当前模块 → $BK"

# 3) 替换文件
n=0
for f in $BIN; do
  [ -f "$SRC/$f" ] || continue
  cp "$SRC/$f" "$M/$f" || { echo "替换失败：$f"; exit 1; }
  n=$((n + 1))
done
for f in $SHF; do chmod 755 "$M/$f" 2>/dev/null; done
chmod 644 "$M/module.prop" "$M/config.conf" "$M/README.md" "$M/CHANGELOG.md" "$M/DISCLAIMER.md" "$M/skip_mount" 2>/dev/null
echo "已替换 $n 个文件"

# 3.1) 清掉旧 WebUI 与它那条快照循环
purge_webui

# 4) 立刻重建规则（单次模式，不重启刷新循环）
# 4.0) 代码已换，侦察进程必须整体重启。旧写法只杀「多余的」、保留 pid 文件里那个，
# 但它跑的是替换前的脚本，v1.6.4 起还会继续往旧路径写状态文件，把根目录重新写脏。
dp=$(cat /data/local/tmp/ccb-detect.pid 2>/dev/null)
[ -n "$dp" ] && kill -9 "$dp" 2>/dev/null
for p in $(ps -A -o PID,ARGS 2>/dev/null | awk '/detect[.]sh/ && $2 != "awk" {print $1}'); do
  kill -9 "$p" 2>/dev/null
done
rm -f /data/local/tmp/ccb-detect.pid
# 4.0b) 极老版本（≤v1.4.2）留过常驻音量监听，顺手收掉
for p in $(ps -A -o PID,ARGS 2>/dev/null | awk '/ccb-volkey[.]sh/ && $2 != "awk" {print $1}'); do
  kill -9 "$p" 2>/dev/null
done
rm -f /data/local/tmp/ccb-volkey.pid /data/local/tmp/ccb-volkey.fifo
CCB_NO_LOOP=1 sh "$M/service.sh" >/dev/null 2>&1
rc=$?

# 4.0c) 迁移已完成（新目录里有 status 才算成功），此时常驻进程都是新代码、只写新目录，
# 把旧路径的残留清干净，根目录不留 ccb-* 文件。迁移失败时不清，避免丢数据。
if [ -s /data/adb/coloros-cloud-block/status ]; then
  rm -f /data/adb/ccb-* /data/adb/ccb.conf.lf /data/adb/ccb.guard.cfg /data/adb/ccb.log /data/adb/ccb.log.1
  rm -rf /data/adb/ccb-detect.lock
fi

# 4.1) 守护进程跑的是启动时那份脚本，替换后要重启一次才用上新逻辑
GPID_F=/data/local/tmp/ccb-sentinel.pid
for p in $(ps -A -o PID,ARGS 2>/dev/null | awk '/ccb-guard[.]sh/ && $2 != "awk" {print $1}'); do
  kill -9 "$p" 2>/dev/null
done
rm -f "$GPID_F"
if [ -f "$M/ccb-guard.sh" ] && [ "$(grep -E '^GUARD_ENABLE=' "$M/config.conf" 2>/dev/null | cut -d= -f2)" = "1" ]; then
  setsid sh "$M/ccb-guard.sh" >/dev/null 2>&1 &
  sleep 1
fi

# 4.2) 刷新循环本脚本故意不动（只换文件、靠老循环继续跑），但它可能已被系统回收。
# 兜底：DYNAMIC_ENABLE 开着却找不到循环，就补起一个，否则只能等守护补位。
if [ "$(grep -E '^DYNAMIC_ENABLE=' "$M/config.conf" 2>/dev/null | cut -d= -f2)" != "0" ]; then
  if ps -A -o ARGS 2>/dev/null | grep -q 'while :; do slee[p]'; then
    log "刷新循环在跑，保持不动"
  else
    log "刷新循环不在，补起一个"
    rm -f /data/local/tmp/ccb-refresh.pid
    sh "$M/service.sh" >/dev/null 2>&1
    sleep 1
  fi
fi

log "热加载完成：替换 $n 个文件，service.sh 退出码 $rc"

echo "版本：$(grep '^version=' "$M/module.prop" 2>/dev/null)"
echo "状态：$(tr '\n' ' ' < /data/adb/coloros-cloud-block/status 2>/dev/null)"
echo "出站规则：$(iptables -S ccb_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)') 条 / 侦察链跳转：$(iptables -S ccb_out 2>/dev/null | grep -c -- '-j ccb_detect')"
echo "侦察进程：$(ps -A -o ARGS 2>/dev/null | grep -c 'detect[.]sh')"
gpid=$(cat /data/local/tmp/ccb-sentinel.pid 2>/dev/null)
[ -n "$gpid" ] && kill -0 "$gpid" 2>/dev/null && echo "守护进程：运行中 pid=$gpid" || echo "守护进程：未运行"
[ "$rc" = 0 ] && echo "热加载成功" || echo "service.sh 退出码 $rc，看 $LOG"
exit $rc
