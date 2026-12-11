# 功能清单

这个模块对外提供哪些功能，一行一个。第二列只认三种值：

- `verify` —— 由根目录 `verify.sh` 的同名检查项保证
- `lifecycle` —— 由生命周期脚本打点保证，不要求出现在 `verify.sh`
- `manual` —— 只能人工确认，机器不管

| 功能 | 由谁保证 | 说明 |
|---|---|---|
| 模块文件 | verify | 8 个核心文件齐备 |
| 出站链 | verify | ccb_out 已建立 |
| 入站链 | verify | ccb_in 已建立 |
| 出站跳转 | verify | OUTPUT 到 ccb_out 唯一 1 条 |
| 入站跳转 | verify | INPUT 到 ccb_in 唯一 1 条 |
| 静态拦截 | verify | 静态地址表抽样（普通 IP 3 条 + 网段 1 条）全部进链 |
| 按uid拦截 | verify | BLOCK_UIDS 抽样 2 个 uid 全部进 ccb_uid |
| uid安全 | verify | ccb_uid 里不出现 uid 0，root 与内核不被断网 |
| 白名单位次 | verify | ALLOW_UIDS 的 RETURN 排在首条 REJECT 之前 |
| 侦察链 | verify | ccb_detect 唯一挂在 ccb_out 上 |
| 刷新循环 | verify | service.sh 刷新循环存活 |
| 侦察进程 | verify | detect.sh 存活 |
| 守护进程 | verify | ccb-guard.sh 存活 |
| 状态文件 | verify | status 的 updated 在一个刷新周期加 15 分钟内 |
| 数据目录 | verify | 数据目录可写 |
| 配置语法 | verify | config.conf 能过 sh -n |
| 开机自动启动 | lifecycle | service.sh 写 run/svc.start 与 svc.end，含退出码 |
| 动态域名拦截 | manual | 按周期解析域名，只保留仍有效的边缘地址重灌 |
| 按包名断网 | manual | BLOCK_PKGS 解析成 uid 后并入拦截名单 |
| IPv6 拦截 | manual | v6 出站与 uid 双链，可整段关闭 |
| 上传目标侦察 | manual | 采样 socket 表，新目标进候选表并用只计数链量字节 |
| 候选晋升 | manual | ccb-promote.sh 把确认过的 IP 写进追加名单并立即生效 |
| 过期自清 | manual | 追加名单按保鲜期自动移出，不对无效地址持续拦截 |
| 新包首次联网 | manual | 包表逐轮比对，新包在观察期内记首次联网目标 |
| 守护自动重建 | manual | 链或进程异常连续两次后自动重建规则，不重启手机 |
| 操作按钮页面 | manual | 点「操作」生成本地状态页并用浏览器打开，页面含链路、规则数、命中、候选、进程、日志 |
| 卸载清理 | manual | uninstall.sh 摘跳转、删链、停循环、清残留 |
