#!/system/bin/sh
# Magisk 安装阶段
ui_print "- 模块：ColorOS 云控去除模块 v1.2.6"
set_perm_recursive $MODPATH 0 0 0755 0644
for f in service.sh uninstall.sh action.sh customize.sh detect.sh ccb-promote.sh ccb-guard.sh; do
  [ -f "$MODPATH/$f" ] && set_perm "$MODPATH/$f" 0 0 0755
done
ui_print "- 安装完成，重启生效；配置在 $MODPATH/config.conf"
ui_print "- 已合并上报阻断：uid 10102 整包断网 + 上报网关 IP"
ui_print "- 在 Windows 编辑 config 存成 CRLF 也能正常读取"
