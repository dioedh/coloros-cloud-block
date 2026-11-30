#!/system/bin/sh
# v1.2.12：xtables 锁被别的模块（如 AGH）占住时，单次 -w 5 等不到就重试一次
ipw() { c=$1; shift; "$c" -w 5 "$@" 2>/dev/null; rc=$?; if [ "$rc" = 4 ]; then sleep 1; "$c" -w 5 "$@" 2>/dev/null; rc=$?; fi; return $rc; }

# Magisk 安装阶段
v=$(grep -E "^version=" "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2)
ui_print "- 模块：ColorOS 远程风控机制研究 ${v:-unknown}"
set_perm_recursive $MODPATH 0 0 0755 0644
for f in service.sh uninstall.sh action.sh customize.sh detect.sh ccb-promote.sh ccb-guard.sh ccb-volkey.sh; do
  [ -f "$MODPATH/$f" ] && set_perm "$MODPATH/$f" 0 0 0755
done
ui_print "- 安装完成，重启生效；配置在 $MODPATH/config.conf"
ui_print "- 已合并上报阻断：uid 10102 整包断网 + 上报网关 IP"
ui_print "- 在 Windows 编辑 config 存成 CRLF 也能正常读取"
