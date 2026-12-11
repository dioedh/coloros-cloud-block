# ColorOS 远程风控机制研究

> **免责声明 & 研究说明**：本项目仅用于技术学习、安全研究与技术原理验证，仅供学术交流参考。全部代码与文档不构成任何使用许可，不鼓励、不支持任何未经设备权利人授权的操作。完整条款见 [DISCLAIMER.md](DISCLAIMER.md)。

ColorOS / OPPO 的远程管控下发与统计回传，靠一组固定的云端地址和 DCS 采集进程完成。本模块用自建的 iptables 链把这些链路的可达性收窄到可观察、可回退的程度：静态地址表负责已知端点，动态域名表按周期重新解析、只保留仍有效的边缘地址，按 uid 断网则从进程侧切断整包出站流量。云控下发与统计回传由同一份模块覆盖，不需要另装上报模块。全程不改任何系统文件。安装包见 [Releases](https://github.com/dioedh/coloros-cloud-block/releases)。

## 工作原理

- 自建 iptables 链 `ccb_out` / `ccb_in`，在 filter 表的 OUTPUT/INPUT 各挂一个跳转，规则只写在自己的链里，不动别人的规则。
- 三层拦截：
  1. 静态 IP 表（config 里 75 条，含两组轮换池 111.206.29.x / 106.38.225.x、healthservice 三网上报段 106.3.20.0/24 与 111.206.139.0/24 与 117.133.187-188.0/24，另加上报网关 61.241.148.1、111.206.136.5）；
  2. 动态域名表（config 里 66 个域名，每 3600 秒重新解析，解析到的地址自动进链）。
     解析用 Magisk busybox 的 `nslookup` 取回该域名的**全部** A 记录；只取一条会漏掉同一域名的其他 IP。取不到时退回 `ping`。AAAA 记录 busybox 查不了，单独走 DoH（见下条）。
     DNS 答案常在回源地址与地区边缘节点之间切换，上一轮解析到的地址默认保留 24 小时（`DYNAMIC_STICKY_HOURS`，0=不保留），避免换一批答案就把旧的边缘 IP 全清掉；超过时长的缓存条目自动淘汰。
     动态表另有条数上限 `DYNAMIC_MAX`（默认 240）：本轮解析到的地址优先保留，其余按时间新→旧补，超出上限丢掉最旧的。上限只为防止规则数无界增长，66 个域名的解析结果通常撑不满。
  3. 按 uid 断网（`BLOCK_UIDS`，默认 19 个 uid，含 10102 DCS 统计采集）：整包丢出站流量，IP 换段也逃不掉。把 `BLOCK_UIDS` 清空（只留空行也算清空）后，跳转与 `ccb_uid` 链会一并摘除，不留空链。
- 可选 IPv6：`IPV6_ENABLE=1` 时 `ip6tables` 同步一套 `ccb6_out` / `ccb6_in`，另有 `ccb6_uid` 与 v4 的按 uid 断网同源——同一个进程换 v6 连接也照样断。AAAA 记录走 DoH 的 JSON 接口取（`IPV6_DOH=1`，默认阿里，失败退 DNSPod）：busybox 的 `nslookup` 只回 A，本机 `ping6` 又解析不了域名，所以这条路是唯一能拿到 AAAA 的。改回 `IPV6_ENABLE=0` 会摘掉跳转并删除 v6 三条链。
- 说明：配置里的域名多数还没有 AAAA 记录，所以 v6 出站规则数通常很小；这套 v6 逻辑是「对方上 v6 当天就能拦住」的预留，不是当前生效的拦截面。真正当下有效的是 `ccb6_uid`：它按 uid 断，不依赖 DNS。
- 按包名断网（`BLOCK_PKGS`）：填包名即整包丢出站流量。每次刷新都从 `/data/system/packages.list` 重新解析当前 uid，应用重装、清数据导致 uid 变化时自动跟上——只写死 uid 的名单正是在这里静默失效的。
- 终止动作：默认用 `REJECT --reject-with icmp-port-unreachable` 而不是 `DROP`，连接立刻失败，应用不会拖着反复重连；想回到静默黑洞把 `REJECT_ENABLE=0` 即可。实测同一目标 `DROP` 要等 3.0 秒超时，`REJECT` 约 1 毫秒失败。
- 上传目标侦察（默认只观察）：`detect.sh` 按间隔采样 socket 表，把监视 uid 连到的新目标记进候选表，并用只计数不丢包的 `ccb_detect` / `ccb6_detect` 链量上传字节（v4/v6 各一条，规则按 `uid + 目的 IP` 记，端口不拆）；自动晋升默认关（`DETECT_AUTOPROMOTE=0`），需要时手动跑 `ccb-promote.sh`。

不写 hosts、不挂载 system 分区。

## 目录

```
module.prop      模块信息
config.conf      配置（10 节：静态 IP 表、动态域名、按 uid 断网、整包断网、IPv6、细节、上传侦察、守护、新包观察、操作入口）
service.sh       启动：建链、灌规则、起自动刷新
detect.sh        侦察：采样连接表，记录新上传目标（达标自动晋升）
ccb-guard.sh     守护：进程/链异常时自动重建
ccb-promote.sh   把确认过的候选 IP 写入追加名单并立即生效
uninstall.sh     卸载：摘链、删链、停刷新、清残留
action.sh        操作按钮：生成本地状态页并用浏览器打开
customize.sh     安装时设置权限
README.md        使用说明（目录、原理、配置、发版流程）
CHANGELOG.md     更新记录（按版本倒序）
DISCLAIMER.md    免责声明与研究说明
docs/ENDPOINTS.md  端点清单与静态表来源说明（只文档，不参与运行）
META-INF/…       安装入口
```

四份文档直接维护在仓库根目录；`build.ps1` 先跑模块基线的静态检查、再调 `build.py` 打包，不改文档正文。

## 生效与回退

- 开机自动启动：Magisk 在 late_start service 阶段执行本模块的 `service.sh`，建链、灌规则、拉起刷新与守护循环；改了 `config.conf` 想立即生效，可以以 root 跑一次模块目录里的 `service.sh`。
- 配置用 Windows 记事本存成 CRLF 也能用：读取时会先转成 LF 再解析。
- 想临时全部放行：把 `STATIC_IPS` / `DYNAMIC_ENABLE` 调整后重跑 `service.sh`，或直接重启（规则只在内存里，重启即清空）。
- 彻底恢复：在 Magisk 里卸载模块，`uninstall.sh` 会摘掉跳转并删除自建链，无需重启即可放行。

## 刷新与日志

- 只有一个刷新循环在跑：启动时会校验 pid 文件里的进程身份，并清掉多余的旧循环。
- 循环用 `setsid` 分离，脱离安装时的会话也能继续跑。
- 每次刷新前会把上一轮的命中计数写进日志（`上轮命中:` 开头），再清零重装，因此日志里仍能看出哪些地址真的在被访问。
- 日志超过 `LOG_MAX` 时先压到最近 300 行，仍超再压到 50 行，最后按字节截断。
- 数值配置都有兜底：`REFRESH_INTERVAL` / `DETECT_INTERVAL` / `DETECT_MAX` / `LOG_MAX` 填了非数字按默认值，低于下限按下限（间隔最小 30 秒、`LOG_MAX` 最小 4 KB、`DETECT_MAX` 最小 1），所以填 0 不会把循环变成忙循环；`DETECT_PROMOTE_HITS` / `DETECT_PROMOTE_BYTES` / `DETECT_PROMOTE_MAX` 同样兜底。

## 入口

面具的「操作」按钮就是唯一入口：点一下生成一份本地状态页，并用浏览器打开。

- 页面地址 `http://127.0.0.1:<UI_PORT>/`（默认 8765），由 Magisk 自带的 busybox httpd 提供，只绑回环地址，局域网访问不到；不点按钮时不起服务、不占端口。
- 页面内容：出站链与出入站跳转状态、出站/入站/v6 规则数、按 uid 拦截数、侦察/刷新/守护三进程、命中前 5 条（包数/字节/动作/目标）、上传候选最近 10 条、日志尾部 8 行。
- 页面是点击瞬间的快照，重新点「操作」即刷新；不等待按键、不依赖终端，Magisk 里点开直接进浏览器，避免落到「用哪个应用打开」的选择框。
- 端口被占时改 `config.conf` 的 `UI_PORT`，重新点「操作」生效。
- 命令行：`sh action.sh repo` 直接打开项目主页。

## 上传目标侦察

目的是找出「还有哪些地址在被上传」，并把够格的自动封掉。观察与晋升两段是分开的：

- 每 `DETECT_INTERVAL`（默认 60）秒采样一次 `ss -tnp` 和 `ss -unap`，按 pid 归到 uid，只看 `DETECT_UIDS` 与 `DETECT_PKGS` 里的应用
- 目标不在静态表、动态表、追加名单里，且不是私有地址、不是 DNS（53 端口），才记成候选
- 候选写到 `/data/adb/coloros-cloud-block/candidates.tsv`，字段：首次见到时间、uid、包名、IP、端口、协议、累计上传字节、命中次数；端口/协议列固定写 `*`，key 只有 `uid + IP`
- 每个候选在 `ccb_detect`（v4）/ `ccb6_detect`（v6）里挂一条 `-j RETURN` 计数规则，字节数从规则计数器读，规则挂在链尾，只计数不影响放行；按 `uid + 目的 IP` 匹配，同一个 IP 换多少端口都累计在一行，不会把字节摊薄
- 候选上限 `DETECT_MAX`（默认 50）条计数规则，超过上限只登记不计数；`DETECT_TTL_DAYS`（默认 30）天没再出现就清掉，对应的计数规则同轮摘除
- **自动晋升**：候选命中次数 ≥ `DETECT_PROMOTE_HITS`（默认 3）且累计上传 ≥ `DETECT_PROMOTE_BYTES`（默认 65536）时写进追加名单并重建规则，日志打 `[auto] 自动晋升 <IP>`。**默认关**（`DETECT_AUTOPROMOTE=0`）：晋升是整机按 IP 封，若该地址同时是别的应用共用的 CDN 节点会连带误伤；要开就写 1
- **过期自清**：晋升过的 IP 有保鲜期，`DETECT_PROMOTE_TTL_DAYS`（默认 30，写 0 = 永不过期）天内没再往外连，下一次刷新时自动移出名单并删掉规则，日志记 `[extra] 过期移除 <IP>`；时间戳存在 `/data/adb/coloros-cloud-block/extra.ts`，由侦察每轮把仍在连的地址推到现在
- 手动拦某个候选：`su -c 'sh /data/adb/modules/coloros-cloud-block/ccb-promote.sh 1.2.3.4'`，IP 写入 `/data/adb/coloros-cloud-block/extra`，立即重建规则；状态页里能看到候选列表

**侦察的边界**：只能拿到 IP、端口、uid 和上传字节，拿不到域名，也判断不了这个 IP 是不是共享 CDN。所以自动晋升的阈值（次数+字节）就是它的保险丝：偶发一次连接不会封，只有持续、且量够大的目标才会进名单。真封错了想立即撤销：把 IP 从 `/data/adb/coloros-cloud-block/extra` 删掉、再把它在 `/data/adb/coloros-cloud-block/candidates.tsv` 里的候选行一并删掉（否则下一轮侦察会因为候选还在、命中数够而把它重新升回来），然后跑一次 `service.sh`。嫌麻烦就直接让保鲜期处理——`DETECT_PROMOTE_TTL_DAYS` 天不活动自动出名单；临时完全不想被封，把 `DETECT_AUTOPROMOTE` 写 0。

## 守护

此前的短板是：刷新循环或侦察进程被系统杀掉后，只能等下次开机或手动跑脚本才恢复。独立的小循环 `ccb-guard.sh` 兜底：

- 每 `GUARD_INTERVAL`（默认 60）秒检查三项：`ccb_out`/`ccb_in` 链与 OUTPUT/INPUT 跳转是否还在、刷新循环是否活着、侦察进程是否活着
- 判定进程存活时不只看 pid，还会读 `/proc/<pid>/cmdline` 比对 `service.sh` / `detect.sh`，避免 pid 复用误判
- 连续 `GUARD_FAILS`（默认 2）次异常才动手，防止一过性抖动导致反复重灌规则；恢复后计数自动清零
- 重建方式就是跑一次本模块的 `service.sh`：不重启手机、不动别人的规则、不额外占用网络
- 守护自己也是一个普通 shell 循环，用 setsid 分离；模块目录消失时自行退出，卸载时 `uninstall.sh` 会一并收掉
- 日志里以 `[guard]` 开头，状态页里能看到守护进程状态
- 开关都在 config 第 8 节：`GUARD_ENABLE`（默认 1，改 0 后守护自行退出，重跑 `service.sh` 生效）、`GUARD_INTERVAL`（默认 60 秒）、`GUARD_FAILS`（默认 2 次）
- 侦察/守护都是单实例：启动前按 `/proc/<pid>/cmdline` 扫一遍本模块脚本，pid 文件被系统清掉也能把孤儿收掉，不会出现双份采样

## 新包首次联网

原来的侦察只看 `DETECT_UIDS`／`DETECT_PKGS` 里的应用，新装的应用自己往外传，落在名单外就看不见。这一节补上这块：

- 每轮采样读 `/data/system/packages.list` 重建包表，并把上一轮的包表留成 `.prev`；两轮比对里「上一轮没有」的包就算新出现
- 新包写进 `/data/adb/coloros-cloud-block/newpkgs.tsv`，字段：uid、包名、发现时间、首次联网时间、首个目标 IP:端口/协议
- 同时把这个 uid 临时并进监视名单，观察 `NEWPKG_DAYS`（默认 7）天；期间它的第一个对外连接会记一条 `[newpkg] 首次联网` 日志，目标地址也进候选表
- 超过观察窗口仍未联网的条目自动清掉，名单不会无限增长；明细在 `/data/adb/coloros-cloud-block/newpkgs.tsv`
- 第一次运行没有上一轮包表，整机包都会像「新包」，所以基线建立那一轮不标记，从第二轮开始比对
- 开关都在 config 第 9 节：`NEWPKG_ENABLE`（默认 1，改 0 后不再比对包表也不再并名单）、`NEWPKG_DAYS`（默认 7 天观察窗口）

它回答的是「有没有名单外的应用在往外传」，仍然答不了「传的是哪个域名」。

## 功能验收

模块根的 `verify.sh` 在设备上跑一遍就能回答「功能到底可用不可用」，16 项逐条断言，任一失败退出码非 0。检查名与 `features.md` 里标 `verify` 的项一字不差，静态检查器据此核对功能有没有对应验收：

- **模块文件** — 8 个核心文件齐备
- **出站链** / **入站链** — `ccb_out`、`ccb_in` 已建立
- **出站跳转** / **入站跳转** — `OUTPUT`、`INPUT` 上各只有 1 条跳转，重复跳转会拦两次、计数翻倍
- **静态拦截** — 静态地址表抽 3 条普通 IP 加 1 条网段，全部真的进了 `ccb_out`（落在刷新窗口期会重试 3 次）
- **按uid拦截** — `BLOCK_UIDS` 抽 2 个 uid，全部进 `ccb_uid`
- **uid安全** — `ccb_uid` 里不出现 uid 0，root 与内核不会被自己断网
- **白名单位次** — `ALLOW_UIDS` 的整包放行 `RETURN` 排在首条 `REJECT` 之前，否则放行失效
- **侦察链** — 开启时 `ccb_detect` 唯一挂在 `ccb_out`，挂到链尾会被 `REJECT` 挡住、采样全漏
- **刷新循环** / **侦察进程** / **守护进程** — 三个常驻进程的 pid 活着且 `cmdline` 对得上
- **状态文件** — `status` 的 `updated` 在一个刷新周期加 15 分钟内
- **数据目录** — 数据目录可写（规则重建、候选表、日志都落在这里）
- **配置语法** — `config.conf` 能过 `sh -n`，避免服务读到半截配置

只读判断，不改规则、不重启任何东西。

## 发版流程（维护者）

改完代码不要直接推仓库，按这条链路走：

1. 静态检查：`.\build.ps1`（内部调骨架 `check.ps1`，再用 `build.py` 出包到 `dist\` 并附 `.sha256`）。
2. 装机后动态验收：跑骨架 `tools\verify.ps1`，六段分别是安装、启用、执行打点、进程、功能、日志；功能项由模块根的 `verify.sh` 提供，16 项全部 OK 且退出码 0 才算过。
3. 发布前跑 `release-check.ps1`：包内只有本体、`build-info.txt` 与 `module.prop` 一致、`.sha256` 与包匹配。
4. 把 zip 与 `.sha256` 交给使用者确认，确认后再推仓库，CI 按 `module.prop` 的 version 发 Release。

检测口径：静态只看本地文件、动态只看设备状态，两者互不替代。运行态证据来自生命周期打点 `run/svc.start` 与 `run/svc.end`（含退出码），进程存活与功能项各自独立断言，不靠单一信号下结论。

## 已知局限

- 对方若用自家 HTTPDNS 直连 IP，域名解析那层会漏，只能靠静态 IP 表补。
- 静态 IP 会随时间漂移，看日志里的 `上轮命中` 判断规则是否还有用（长期没命中说明该地址已废弃）。
- 关闭 `DYNAMIC_ENABLE` 后不再定时重建规则，命中计数会一直累积，不会每小时归零。
