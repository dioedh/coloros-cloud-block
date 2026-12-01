#!/system/bin/sh
# v1.2.12：xtables 锁被别的模块（如 AGH）占住时，单次 -w 5 等不到就重试一次
ipw() { c=$1; shift; "$c" -w 5 "$@" 2>/dev/null; rc=$?; if [ "$rc" = 4 ]; then sleep 1; "$c" -w 5 "$@" 2>/dev/null; rc=$?; fi; return $rc; }

# Magisk 安装阶段
v=$(grep -E "^version=" "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2)
ui_print "- 模块：ColorOS 远程风控机制研究 ${v:-unknown}"
set_perm_recursive $MODPATH 0 0 0755 0644
for f in service.sh uninstall.sh action.sh customize.sh detect.sh ccb-promote.sh ccb-guard.sh webroot/state.sh webroot/act.sh; do
  [ -f "$MODPATH/$f" ] && set_perm "$MODPATH/$f" 0 0 0755
done
# 重装时保留旧 config.conf，并把包内新增的配置项补进去（不覆盖用户已经改过的值）
CFG_OLD=/data/adb/modules/coloros-cloud-block/config.conf
CFG_NEW=$MODPATH/config.conf
cfg_kept=0
if [ -f "$CFG_OLD" ] && [ -s "$CFG_OLD" ] && [ -f "$CFG_NEW" ]; then
  cp -f "$CFG_OLD" "$CFG_NEW.tmp"
  grep -E '^[A-Za-z_][A-Za-z0-9_]*=' "$CFG_NEW" | while IFS= read -r line; do
    k=${line%%=*}
    grep -qE "^[[:space:]]*$k=" "$CFG_NEW.tmp" || printf '%s
' "$line" >> "$CFG_NEW.tmp"
  done
  mv -f "$CFG_NEW.tmp" "$CFG_NEW"
  chmod 0644 "$CFG_NEW"
  cfg_kept=1
fi
if [ "$cfg_kept" = 1 ]; then
  ui_print "- 已保留原有 config.conf，并补入本版新增配置项"
else
  ui_print "- 未发现旧配置，使用包内默认 config.conf"
fi
ui_print "- 安装完成，重启生效；配置在 $MODPATH/config.conf"
ui_print "- 已合并上报阻断：uid 10102 整包断网 + 上报网关 IP"
ui_print "- 在 Windows 编辑 config 存成 CRLF 也能正常读取"
