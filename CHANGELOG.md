# 更新记录

## v1.7.0（2026-12-11）

修打包器把版本控制元文件打进包的问题，模块行为不变。

- 起因：推源码后仓库 CI 自动出包，直连下载核对发现 CI 包比本地包多两条——仓库根的 `.gitattributes`（8 B）与 `.gitignore`（51 B）。`build.py` 原来只按目录名、文件名、扩展名排除，点开头的元文件全部放行；CI 在仓库根打包，本地在构建目录打包，两边看到的文件集因此不同，发出去的包与本地验过的包不是同一个东西。
- 改为在遍历时跳过所有点开头的文件与目录。模块本体没有隐藏文件，这条规则对两类构建环境都成立，不靠逐个文件名打补丁。
- 顺带说明：`build-info.txt` 里带构建时间与机器名，同一版本两次构建的 `sha256` 天然不同，回读校验按包内条目与各条目哈希比对，不拿整包 `sha256` 硬碰。

## v1.6.9（2026-12-11）

按骨架 `dioedh/root-module-baseline` 更新后的规范（`ecce257`）补齐两处硬门槛。

- `module.prop` 的 `description` 从 142 字符压到 114 字符。新版 `check.ps1` 硬限 120，超了判失败、包打不出来——模块管理器卡片宽度固定，超出部分直接被截断。新文案把核心手段与入口都留在前段。
- 新增 `features.md` 功能清单，三列表（功能／由谁保证／说明），第二列只认 `verify`／`lifecycle`／`manual`。16 项标 `verify` 的与 `verify.sh` 检查名逐字一致，其余按实际标 `lifecycle`（开机自动启动）或 `manual`（动态域名、按包名断网、IPv6、侦察与晋升、过期自清、新包首次联网、守护重建、操作页、卸载清理）。
- `verify.sh` 输出层重构：结果行改为字面「名称|OK|」「名称|FAIL|」。旧写法把检查名当函数参数传入，运行时输出正确，但新版 `check.ps1` 是静态扫源码核对功能清单，扫不到字面名就判「功能没有对应检查项」。判定逻辑、抽样与重试一行未动。
- `README.md` 新增「功能验收」一节，逐条说明 16 项各测什么；发版流程里的项数从 12 改成 16。

## v1.6.8（2026-12-11）

面具「操作」按钮改成真正打开本地页面。

- `action.sh` 重写：点「操作」生成本地状态页，由 Magisk 自带 busybox httpd 绑 `127.0.0.1:<UI_PORT>`（默认 8765）提供，再用浏览器打开。页面含链路状态、出站/入站/v6 规则数、按 uid 拦截数、三进程、命中前 5、候选最近 10、日志尾部 8 行。旧实现只把状态打到 Magisk 弹窗，且只有在终端里才走 `am start`——Magisk 执行时 stdin 不是终端，浏览器永远不会弹出来。
- 删掉音量键等键跳转整条链：`getevent` 读键、`key_wait` / `do_jump`、`promo` 开关、`CCB_NO_KEY` 分支全部移除；config 删 `REPO_OPEN`、`ST_KEYS`、`JUMP_URL`，新增 `UI_PORT`。
- `service.sh` 删掉旧版 `ccb-volkey.sh` 常驻监听的收尾清理段与对应 pid 变量，开机不再扫进程表。
- 本地文件用 `file://` 打开会落到「用哪个应用打开」的选择框，所以走回环 http；端口只绑 127.0.0.1，不暴露局域网。
## v1.6.7（2026-12-11）

对现网回传目标做差集后补拦的一版。

- 静态表新增 healthservice 三网多线上报集群 8 条：`106.3.20.0/24`（电信）、`111.206.139.0/24`（联通）、`117.133.187.0/24`、`117.133.188.0/24`（移动），另加 `111.206.137.106`、`111.206.137.195`、`111.206.30.215`、`123.58.105.198`。实测该组件按 8080 端口每几分钟向三网各打一套地址，按 /24 拦才能覆盖同段轮换。
- 新增 `DETECT_SKIP_UIDS`：采样排除名单，默认排除 10450（自建节点池工具）。它曾占候选表 64%，把真正的云控候选挤掉。
- 修 `customize.sh` 升级合并：原实现按 `^KEY=` 逐行补缺，多行引号值（`STATIC_IPS="…"`）只补到首行，值和闭合引号全丢，生成 `DETECT_SKIP_UIDS="` 这种残行，source 时整份配置解析失败。改为按 key 整块抽取追加，并用 `config.md5` 判断配置是否被改过，未改则直接换本版默认。
- `verify.sh` 静态抽样支持 `/CIDR`（原先拼 `$ip/32` 对网段永远匹配不上），并加 3 次窗口期重试——模块每轮先清链再重灌，抽样可能正好落在空窗。
## v1.6.6（2026-12-11）

按骨架 `dioedh/root-module-baseline` 做静态 + 动态全量检测后的修复版。

- 新增模块根 `verify.sh`：12 项功能验收（核心文件、出入站链、跳转唯一性、静态名单抽样、按 uid 抽样、uid 0 安全断言、白名单位次、侦察链、三进程、状态新鲜度、数据目录可写、配置语法），每行 `名称|OK|说明`，失败退出 1。缺它时骨架 `check.ps1` 判失败、包都打不出来。
- `service.sh` 补生命周期打点 `run/svc.start` 与 `run/svc.end`（内容为时间戳与退出码），动态验收可判断本次是否执行、是否中途退出。
- `V6_DOH_BREAK` 补默认值 5 并写进 config：空值在设备 `[ ]` 里等价 0，会让「连续 ≥0 次失败」恒成立，首个 DoH 失败就放弃整轮 AAAA。
- 修 `上轮命中` 日志取错列：legacy iptables 的 REJECT 行末尾是 `reject-with` 文本，`$NF` 记成 `icmp-port-unreachable:126`，命中诊断没有 IP；改取第 9 列 destination。
- `skip_ip` 排除 `198.18.0.0/15` 与 `198.19.0.0/15`：Clash/mihomo 的 fake-ip 池，实测灌进 49 条候选，晋升后等于白封。
- `action.sh` 读配置前剥离 CRLF，与 service/detect/guard 口径一致（记事本存 CRLF 时 `ST_KEYS`、`REPO_OPEN` 的比对不再落空）。
- `uninstall.sh` 的进程兜底改为只匹配模块目录内路径，并排除自身父进程，避免卸载流程被自己杀断。
- 守护单实例：`ccb-guard.sh` 启动时按 pid 大小定唯一存活者；`detect.sh` 补位前先让 2 秒复查，消除热加载时 service 与 detect 同时补位留下的双守护。
- `detect.sh` 的 `DETECT_TTL_DAYS` 走数值兜底；`status` 的 `dyn_sticky` 补空值兜底。
- 打包器重写：排除 `*.md`/`*.ps1`/`*.py` 与 `tools/`、`docs/`、`src/`，产物落 `dist\`，附 `.sha256`，包内生成 `build-info.txt`（id/版本/commit/时间/机器），`.sh` 权限 0755。

## v1.6.5（2026-12-10）

- 检测套件按骨架基线 `dioedh/magisk-module-baseline` 重做：删掉设备端 `ccb-check.sh` 与薄壳 `ccb-verify.ps1`，改为本地 `tools/detect-all.ps1`，静态结构直接调骨架 `tools/check.ps1`，运行态经 adb 直查。
- 检测覆盖面扩到十段：环境设备、静态结构、代码层死代码与编码卫生、安装一致性、本地与设备文件 MD5、进程、内核规则、状态日志、操作按钮、连通性实测。
- 热加载与发版脚本的检测调用同步切到新脚本，判定改为 `OK/WARN/FAIL/SKIP` 计数。

## v1.6.4（2026-12-08）

- 状态数据从 `/data/adb` 根目录收进模块专属目录 `/data/adb/coloros-cloud-block/`：四十多个 `ccb-*` 文件改为 `ips`、`status`、`log`、`dyn`、`pkgmap` 等名字，根目录不再堆一片文件。数据仍在模块目录之外，Magisk 升级替换模块目录时不会丢。
- 升级自动迁移：`service.sh` 启动时先把旧路径文件搬进新目录（同分区 `mv` 即 rename，逐个原子），新文件已存在且非空时以新为准、只清旧的；重复执行无副作用。首次加载即完成，不需要手动搬。
- 卸载改为整目录删除 `rm -rf /data/adb/coloros-cloud-block`，并兜底清理老版本留在根目录的散落文件。
- 检测套件新增两项断言：数据目录存在、根目录无旧状态残留。检测项 61 → 63。

## v1.6.3（2026-12-08）

- 打包接入模块基线工具链：新增 `build.ps1`，打包前先跑 `dioedh/magisk-module-baseline` 的 `tools/check.ps1` 静态检查（module.prop 字段与版本分段、安装器模式、CRLF/BOM），通过后再调 `build.py` 出包。打包器仍只有 `build.py` 一份，本地与 CI 产物保持一致。
- 安装入口保持不变：仍是自写极简 `update-binary` + `customize.sh`，未迁移到 MMT 骨架。现网已验证可装可跑，不为统一骨架去动安装路径。
- `build.py` 的排除表补 `build.ps1`，该壳文件不进 zip。
- 基线 `check.ps1` 增加「极简安装器模式」判定：自带 `update-binary` 但无 `common/functions.sh` 的模块不再被误判为缺少 functions.sh 挂载。

## v1.6.2（2026-12-08）

**移除 KSU/APatch WebUI 与配套快照循环，检测补代码层。**

- 删除 `webroot/index.html`、`webroot/state.sh`、`webroot/act.sh`。Magisk 没有 WebUI，这个页面只在 KSU/APatch 上可用，与「入口统一放在面具操作按钮」的约定重复。
- 删除只为这个页面服务的 root 快照循环：`service.sh` 里约 80 行（进程认领、内容指纹 `SNAPSIG`、`ccb-live.txt` 原子写、固定 5s 轮询）。该循环本来是为了绕开 KSU 宿主 `exec` 不回传结果，页面删掉后它没有消费者，继续跑只是每 5 秒空转写文件。
- `build.py` 去掉 `SNAPSIG` 重算逻辑（指纹只用于识别快照循环内容变化），打包改为逐字节直出。
- `customize.sh` 提权名单去掉两个 webroot 脚本；安装提示不再写死「uid 10102 整包断网」，改为按 `config.conf` 拦截。
- `uninstall.sh` 保留 `/data/local/tmp/ccb-snap.pid` 清理项，用于从旧版升级上来时清掉遗留文件。
- 检测套件重构：删掉 10 项 WebUI 数据通路断言与 4 项 webroot 文件断言；新增 G 段代码层静态检查——死函数（定义了无调用）、死变量（只赋值不读取）、关键函数齐全、无 CRLF、无 BOM、代码无 webroot 残留，并报告注释掉的代码行与跨文件重名函数。运行态与代码层一次跑全。
- `README.md` 的 WebUI 章节改写为「入口」，目录清单删掉 webroot 三项。

## v1.6.1（2026-12-06）

- 快照循环改固定 5s 轮询，删掉「亮屏 5s / 息屏 30s」的屏态分支。原来息屏时靠 sleep 30 降频，但系统会把后台进程冻结、sleep 不计时（实测 30s 能拖到 130s 以上），结果亮屏后要等半分钟页面才更新。改恒定 5s：息屏时进程被冻结，本来就不耗电；亮屏立即恢复，5s 内刷新。

## v1.6.0（2026-12-06）

**全面重构：删掉全部历史补丁，同一功能只留一套实现。**

- `jump_unique` 重写。旧版删重复只做一次循环、ADG 模式下「插入位置」和「校验位置」用的是两套坐标（插入取 -S 行号，校验取行号+1），导致规则位次每轮都被判错、删了重插，链条长期抖动。现统一按规则序号处理，插入与校验同源。
- IPv6 解析重写。旧版靠 4 个临时状态文件（`ccb-v6-stop` / `ccb-v6-failn` / `ccb-v6-fails` / `ccb-v6-round`）叠出熔断 + 静默 + 告警三套判断。现改为进程内计数，熔断只在连续失败时触发，告警状态只用一个文件 `ccb-v6-alarm`，且只在翻转时写日志。
- DoH 告警口径修正。旧版以「本轮所有域名都解析失败」判 DoH 不可用，但配置里的域名多数本来就没有 AAAA 记录，返回空结果被算成失败，于是每轮误报 down。现只在本轮触发熔断时判 down。
- 删除 `PKG_BLOCK_ENABLE` / `PKG_LIST`。这套整包断网机制与 v1.5.29 新增的 `BLOCK_PKGS` 功能重复，且靠 `pm list packages -U` 解析 uid，对共享 uid 的包查不到。整段移除，整包断网统一走 `BLOCK_PKGS`（按包表解析、App 重装自动跟上）。
- 名单为空时由 `apply_uid_rules` 自己摘跳转、清链、删链，不再依赖主流程的 else 分支，避免只清配置却留下残链继续断网。
- 四类常驻进程（刷新循环 / 侦察 / 守护 / 快照）的存活判定统一为 `daemon_alive`：pid 文件 + 进程存在 + cmdline 标记 + 脚本 mtime 不得新于进程。此前各写一套，有的校 mtime 有的不校，热加载后会出现「新脚本 + 旧进程」长期并存。
- `detect.sh` 的 `watch_uids` / `build_pkgmap` 改用 `/data/system/packages.list`，删掉对 `pm list packages -U` 的依赖（该命令不列出 platform 共享 uid 的包，那些包的流量永远采不到）。
- `ccb-guard.sh` 规则数核对改按 v4 口径严格比对，删除 20% 容差。旧版拿 v4+v6 的总行数比 v4 规则数，再用容差掩盖差口，v6 地址多时会误判规则不足并反复重建。
- `action.sh` 按键结果处理抽成 `do_jump`，两个调用点共用，避免改一处忘另一处。
- 移除全部失效的 `v1.x.y：` 补丁注释，改为说明「为什么这么做」。

## v1.5.29（2026-12-06）

- 修复输入法断网静默失效：默认输入法 app.msime.android 于 12-06 14:27 重装，uid 由 10381 变为 10388。模块仍按写死的 10381 下发 REJECT，规则拦的是一个不存在的 uid，真身 10388 无任何限制、可自由联网（其用户词库在一个月内从 266 KB 涨到 278 KB，印证在线同步在跑）。日志与自检此前只报「uid 缺失 10381」，看不出是哪个 App 漏了。
- 新增按包名断网 BLOCK_PKGS：每次刷新从 /data/system/packages.list 解析当前 uid 后再下发，与 BLOCK_UIDS 合并去重。App 重装、清数据、切换用户导致 uid 变化时自动跟上。
- 移除 BLOCK_UIDS 中已失效的 10381，改由 BLOCK_PKGS 的 app.msime.android 承担。
- 修复配套隐患：主流程判断是否保留 ccb_uid 链时只看 BLOCK_UIDS，只配包名（不配 uid）会掉进 else 分支，把刚建好的链直接删掉。条件已并入 BLOCK_PKGS。
- PKG_LIST 的 uid 解析由 pm list packages -U 改为读包表，避免共享 uid 的包解析不到。
- WebUI 新增「包名断网」项，直接显示解析结果（如 app.msime.android=10388）；自检把包名解析失败并入异常统计。
## v1.5.28（2026-12-04）

- 修复冷启动空窗：service.sh 需串行解析 66 个域名的 A 与 AAAA 记录，实测重启后要 90 秒左右才把规则灌进内核，这段时间 out=0、uid=0，所有云控完全裸奔。新增 quick_guard()，先用「静态 IP + 追加名单 + 上一轮动态缓存」在 1~2 秒内建起等效防护，随后 collect_ips 再完整解析重建，两次之间只剩毫秒级 flush 窗口。
- 抽出 apply_uid_rules()，正式流程与首屏快速防护共用同一套 uid 下发逻辑，避免两处代码漂移。
- resolve6 增加熔断：连续 5 个域名 DoH 两家都不回就判定本轮通路不可用，跳过剩余 AAAA 查询，避免断网/开机早期把解析拖到十几分钟；每轮开始时重置熔断状态。
- 修复 uid 存在性误报：原用 pm list packages -U 取包表，它对 platform 共享 uid 一类包不列出（com.coloros.regservice/10196 被隐藏），每轮都误报「uid 缺失」。改读 /data/system/packages.list 第二列。
## v1.5.27（2026-12-04）

- 修复 v1.5.26 引入的严重缺陷：BLOCK_UIDS 的说明注释被写进了引号内部，被 shell 当作值参与分词，其中「当前 0 流量」的 0 被识别成 uid 0，导致 root/内核整包 REJECT（会连带断掉 mihomo、模块自身与系统服务网络）；同时注释内的 10147/10165/10292 被重复解析，各多下发一条。
- 注释移出引号外，并加固解析逻辑：脚本层面强制跳过 uid 0、同一 uid 去重后只下发一次。
- 修复后 BLOCK_UIDS 稳定为 20 个 uid。
## v1.5.26（2026-12-04）

- 补拦三个采集型系统组件：10147 com.qualcomm.qti.devicestatisticsservice（PERSISTENT 高通设备统计服务，持 INJECT_EVENTS/MANAGE_USERS 等特权）、10165 com.oplus.beaconlink（OPPO 信标链路，被 com.heytap.usercenter 的登录 receiver 引用）、10292 com.android.adservices.api（Google 广告隐私沙盒）。
- 三者拦截时均为 0 连接、0.00 MB，属静默待采状态；断网仅阻断其联网上报，不改变进程存活与本地行为。
- 断网后 BLOCK_UIDS 共 20 个 uid，IPv4/IPv6 双栈生效。
## v1.5.25（2026-12-04）

- 新增整包断网 uid 10381（app.msime.android，当前默认输入法）。该输入法为侧载安装（installerPackageName=null），持有 INTERNET 与 RECORD_AUDIO，且数据目录内含 cloud-clipboard-keystore（云剪贴板通道）。
- 该输入法自带完整离线语音识别（sherpa-onnx + x-asr-zh-en-offline Zipformer 中英标点模型 171 MB、流式模型 165 MB、sense-voice-small 234 MB），语音输入不依赖网络；断网后本地打字与离线语音均正常，仅云剪贴板、联网词库、皮肤下载等在线功能失效。
## v1.5.24（2026-12-04）

- 修复 IPv6 拦截整体失效：have6() 只查主路由表（`ip -6 route show default`），而 Android 走策略路由，default 全在各网络表（wlan0 / rmnet_data*），主表恒为空，导致被判成「无 v6 出口」，整条 ccb6 链不建规则。实测本机有 global v6 地址且 `curl -6` 可通，华为应用市场正通过 2408:... 直连；本版改为逐表查 default 并排除 unreachable/dummy。
- IPv6 入站补 ESTABLISHED/RELATED 放行，与 IPv4 对齐。
- ALLOW_UIDS 同步下发到 ccb6_out，避免 v6 拦截生效后把天气等业务连带断掉。
## v1.5.23（2026-12-03）

- 新增整包放行 ALLOW_UIDS：指定 uid 跳过全部 IP 拦截（排在 REJECT 之前），入站统一放行 ESTABLISHED/RELATED 响应。天气图片 CDN 全国多节点轮换，固定 IP 白名单跟不上，改为按 uid 放行。
- 修复天气图片加载失败：weatherfs.oppomobile.com 与云控端点共用 CDN IP（实测曾落到 223.244.5.88/89/90，后又轮换到 120.223.x / 125.76.x），被 ccb_out 误拦；为天气 uid 10198/10320 整包放行。
- 修复放行链位置缺陷：ccb_detect 原追加在 ccb_out 链尾，已被 REJECT 命中的包进不了该链，其中的 RETURN 放行与上传计数全部失效；改为插到链首。
## v1.5.22（2026-12-03）

- 按实机取证扩充 BLOCK_UIDS 1 → 16：新增 com.coloros.regservice(10196，开机 4.5 小时上行 100.6 MB)、com.oplus.pantanal.ums(10141 画像)、com.opos.ads(10161 广告)、com.oplus.remotecontrol(10097 远程控制)、com.oplus.uxdesign(10266)、com.oppo.ctautoregist(10100)、com.coloros.bootreg(10132)、com.oplus.cosa(10164)、com.coloros.sceneservice(10137)、com.oplus.deepthinker(10218)、com.oplus.metis(10122)、com.oplus.aiunit(10158)、com.heytap.quicksearchbox(10113)、com.coloros.phonemanager(10135)、com.coloros.digitalwellbeing(10178)。
- 新增 .fxltsbl.com / xltsbl.com（备案主体：中国移动通信集团终端有限公司，regservice 唯一硬编码上报域）及其真实 IP 117.134.71.39 / 117.161.2.7。
- 保留不断网：账号、定位、天气、设备互联、云服务、闹钟日历及全部第三方 App（避免破坏功能）。

## v1.5.21（2026-12-03）

- ccb-watch.tmp 乃长期必留的监视清单，被检测项按 *.tmp 判为残留误报。改名为 /data/adb/ccb-watch，启动时清掉旧文件。

## v1.5.20（2026-12-03）

- 修复动态域名层在本地 DNS 被劫持后整体失效：dns-filter 把本机 DNS 劫持后，
slookup / ping 都拿不到 A 记录，实测 64 个域名只解析出 8 条，等同只剩静态 IP 兜底。
- esolve() 增加 DoH 兜底（https://dns.alidns.com/resolve?type=A），连续 5 个域名失败即放弃本轮，断网时不会逐域名空等。
- 新增配置 IPV4_DOH / IPV4_DOH_URL。

## v1.5.19（2026-12-03）

- 修复热加载/升级后旧代码常驻：detect_alive / guard_alive 只校验 cmdline，脚本被替换后旧进程仍被判为存活，新逻辑（如 v1.5.18 的互保）要等进程自然退出才生效。
- 现在两者都比对脚本 mtime 与进程启动时间，脚本更新即强制重启。

## v1.5.18（2026-12-03）

- 补上守护进程的反向看护：此前只有 guard 看 detect/刷新循环，guard 自身被杀后无人补位；REFRESH_INTERVAL 默认 3600s，最长空窗一小时。
- 现在 detect.sh 每轮（60s）检查 guard 存活，失活即拉起重启，形成 guard ↔ detect 互保。

## v1.5.17（2026-12-03）

- 修复热加载后守护进程不再自动补位：service.sh 在 CCB_NO_LOOP=1 时把整个守护分支跳过，热加载替换文件并收掉旧 guard 后无人重启，模块失去自愈能力。现在单次模式也会在 guard 失活时补启动，只是跳过全局 kill_strays 以免误伤。
- config.conf 换行统一为 LF（此前 PowerShell 写入带 CRLF，靠读取端兼容）。

## v1.5.16（2026-12-03）

- 纠正 v1.5.13 误把 7 个用户业务 IP 写进静态表：111.206.136.124（smartcard）、111.206.136.158（api-cn.cdo 云盘）、111.206.137.188（album-cn01a 相册）、122.13.156.141（i-cn01a.ocloud）、101.69.129.199 / 112.84.130.72 / 112.84.130.103（static-common.heytapdownload 静态资源）。
- 实测确认被封后已移除，云盘、相册、静态资源恢复可用；云控类 IP 保持不变。

## v1.5.15（2026-12-03）

- 修复 esolve() 取 
slookup 输出的最后一个字段，遇到带 PTR 的 CNAME 结果时会把 c2-*.compute.amazonaws.com 这类主机名当 IP 收进动态缓存（v1.5.14 已改取首个地址字段并加 IPv4 校验）。
- sticky 缓存载入时补一道 IPv4 格式校验，ccb-dyn 里的历史脏行在本轮重写时自动剔除，不再透传给 iptables。
- 检测口径恢复一致：出站规则数与 ccb-ips 条目数对齐。

## v1.5.14（2026-12-03）

- 修复 esolve() 会把 CNAME 链末端的 AWS 主机名当作解析结果写入 IP 表：iptables -d <主机名> 会自行发起 DNS 查询，既拖慢重建又可能写入非预期地址，同时导致 ccb-ips 行数与实际规则数不一致。
- 现在 esolve() 只输出合法 IPv4，nslookup 与 ping 两条通路都加了格式校验。
- 检测口径恢复一致：出站规则数 ≥ ccb-ips 条目数。

## v1.5.13（2026-12-03）

- 云控拦截清单全量扩充：动态域名 10 → 64，静态 IP 23 → 72。
- 新增覆盖 ColorOS 日志上报（log-eap、moa-upload-online）、行为追踪（mdp-usertrace、uc-track、report.uc、stat.browser）、云配置分发（conf-cn.dc、obus-config/dctech/jssdk）、推送通道（httpdns.push、device-ups、userprofile.push、dcintl.push）、广告数据（ads/adx/uapi/b1-data/stg-data/sms/ck/bdapi/adsfs）与安全扫描（virusinfo-cloudscan、omes-sec）。
- 新增覆盖此前完全没有规则的网段：157.148.79.x、157.255.139.x、61.149.9.x、111.206.136.x 剩余地址。
- `DYNAMIC_MAX` 24 → 240，否则新增域名解析出的地址会被上限截断。
- 相册（album）、云盘（cdo）、游戏（game）、主题（theme）、天气、应用商店等用户业务域不入表，避免误伤。

## v1.5.12（2026-12-02）

- `state.sh` 移除 WebUI 未消费的 `KEYS`、`LOG` 两个键，状态输出收敛为 14 项，与页面展示一一对应。

## v1.5.11（2026-12-02）

- DoH 状态补齐第三态「不适用」：当 v6 关闭、DoH 关闭或设备无 IPv6 默认路由时，告警状态复位为 `na`，不再沿用历史 `down`/`up` 造成误报。
- 健康摘要仅在 DoH 真正可用时才把「全部域名解析失败」判为异常；不具备条件时自动清理历史告警。
- WebUI「DoH 解析」新增「不适用（无 IPv6）」显示。
- `state.sh` 的 `DOH` 键空值归一为 `normal`。

## v1.5.10（2026-12-02）

- 修正 IPv6 判定：`have6` 现在要求设备真有 v6 出口（存在默认路由），不再只看 `ip6tables` 是否可执行。原先只要命令在就每轮向 DoH 查 AAAA，而本机只分到 global 地址、没有默认路由，导致每次查询必然双重失败，一天内误报 6 次“DoH 全失败”。无 v6 出口时直接跳过查询，也不再产生告警噪音；网络切回有 v6 后下一轮自动恢复。

## v1.5.9（2026-12-01）

- WebUI 补两项状态：`DoH 解析`（正常 / 整体失效 / 已恢复）和 `配置 uid`（与包表一致 / 缺某 uid）。这两项此前只写日志，页面看不到，DoH 整条通路挂掉或按 uid 的规则空转时页面仍显示一切正常。
- 删除 `customize.sh` 里从未被调用的 `ipw()`：安装阶段不做 iptables 操作，这个重试封装是从运行脚本复制过来的残留。

## v1.5.8（2026-12-01）

- 新增开机健康摘要：启动后在日志里输出一条自检结论，涵盖 iptables 后端类型、出站规则数、OUTPUT/INPUT 跳转唯一性、按 uid 规则、IPv6 解析状态、DoH 是否整体失效、配置的 uid 是否在本机存在。全部正常时一行带过，有问题时直接点名异常项。原先只有一句“启动完成”，规则没下来也看不出来。
- 日志轮转不再丢历史：超过上限时先把最近一份归档到 `ccb.log.1`，当前日志再收敛。总量仍受控（最多两份、合计不超过 2×上限），但上一代内容完整可查。原先超限直接截断，只剩最后几十行。
- 增加 iptables 后端探测：启动时确认 iptables 真的能读写（并记录是 nf_tables 还是 legacy）。Android 新版本可能把兼容层裁掉或后端异常，那时所有规则都会静默失败，现在会明确记一条“iptables 不可用”并计入自检异常。

## v1.5.7（2026-12-01）

- 守护间隔 300 秒改为 60 秒：链被清掉后原先最长要 10 分钟（300 秒 × 连续 2 次确认）才重建，这段时间云控是完全通的。改成 60 秒后最长 2 分钟。代价是检查频次提高 5 倍，而单次检查只是几条 `iptables -S` 加进程比对，开销可以忽略。
- 补 DoH 整体失效告警：单域名失败已经静默，但如果是 DoH 通路本身挂了，日志会一片安静、看起来像“还是没有 AAAA”。现在一轮里所有域名都解析失败时记一条，恢复时再记一条，只在状态翻转时写，不刷屏。
- 补 uid 存在性告警：`BLOCK_UIDS` 的默认 10102 是推断值，换 ColorOS 版本或机型可能对不上，对不上时按 uid 断网会静默空转。现在每轮查一次包表，配置的 uid 不在本机时记一条；规则照建不误删，避免反而放开流量。

## v1.5.6（2026-12-01）

- 修快照循环换不掉：认领旧循环只看命令行有没有 `ccb-snap-loop` 这个标记，而从 v1.5.0 起每版循环都带同一标记，于是循环体改了也永远被认作“新版在跑”，只能重启或手动 kill 才换得掉。v1.5.5 加的息屏降频就是这样没上机（实测热加载后 pid 未变、命令行仍是 `sleep 5`）。
- 改为内容指纹：构建时按 `service.sh` 全文算 sha256 取前 8 位写进脚本，循环标记变成 `ccb-snap-loop-<指纹>`；认领时比对指纹，不符就 kill 换新并记一条“内容已过期”。指纹跟正文绑定，不靠人工记版本号，以后改循环体自动生效。

## v1.5.5（2026-12-01）

- 修日志噪音：IPv6 的 AAAA 查询失败原来每轮每个域名写一条，实测 5 小时 42 分里 65 条“失败”全是这一类，而配置里 10 个域名目前一个 AAAA 都没有，等于纯噪音。128 KB 的日志容量会被它吃满、把真正的异常挤掉。改为同一域名只在首次失败时记一条，之后静默，等它能解析出 AAAA 时再记一条恢复；状态表 `/data/adb/ccb-v6-fails`，卸载时清理。
- WebUI 快照循环按屏幕状态调频：亮屏保持 5 秒一次，息屏退到 30 秒一次。判据是读 `/sys/class/backlight/panel0-backlight/brightness`，读不到就退回 5 秒（旧机型无该节点时行为不变）。

## v1.5.4（2026-12-01）

- 修位次判定：开机后系统会重排 OUTPUT 链一次，`ccb_out` 会被挤到 `ADGUARD_OUT` 之前。起初打算让守护持续把 `ccb_out` 拉回 AdGuard 之后，实测发现 AdGuard 自己会周期性把 `ADGUARD_OUT` 重新追加到链尾，任何“紧跟其后”的插入都会被下一次重排推翻，追赶只会变成每 5 分钟一次的无意义重建。改为只校验“存在且唯一”，位次不再跟随：`ccb_out` 只对特定云控 IP 做 REJECT，不做全量 ACCEPT/DROP，不会截断其他模块流量。
- 清掉 v1.5.3 改动后遗留的死函数 `readLive`（状态读取已统一走 `readAt`）。

## v1.5.3（2026-12-01）

- 修三个动作按钮「假成功」：页面 `run()` 把动作结果写进 `ccb-live.txt`，而那个文件就是状态快照本体。执行顺序变成「先 rm 掉快照 → 请求宿主执行（本机宿主不执行、不落盘）→ 读回 → 正好读到快照循环 5 秒后重建的快照」，于是点「最近日志」弹出的是 state.sh 的键值，点「重建规则」「跳转开关」也显示成功但规则根本没动。
- 根治办法是把两种用途彻底分开：新增 `ccb-act.out` 专放动作结果，`run()` 只读写它，绝不再碰 `ccb-live.txt`；同时把三处重复的 fetch 重试循环收敛成一个 `readAt()`。现在宿主不执行时读不到结果，会按 v1.4.6 的设计抛出错误，界面给出等价命令和「复制命令」按钮，不再拿快照冒充动作输出。
- 附带收益：点按钮不再删状态快照，页面不会出现 5 秒空窗。

## v1.5.2（2026-12-01）

- 修打包安装后 WebUI 不可用：`customize.sh` 里 `set_perm_recursive` 先把模块内文件统一压成 0644，之后只对 7 个顶层脚本恢复 0755，漏掉 `webroot/state.sh` 和 `webroot/act.sh`。热加载有额外 chmod 补位所以看不出来，走 Magisk 原生安装（重启生效那条路径）后这两个脚本没有执行位，页面既读不到状态也执行不了动作。现在提权名单补上这两个文件。

## v1.5.1（2026-12-01）

- 修文件权限被 umask 放大：开机服务以 umask 000 运行，重建出来的 `webroot/ccb-live.txt`、`/data/local/tmp/ccb-snap.pid`、`ccb-candidates.tsv`、`ccb-newpkgs.tsv` 都是 666（任何应用可改），快照因此可被伪造、pid 文件可被篡改。`service.sh`、`detect.sh` 顶部统一 `umask 022`，新建文件为 644。
- 修启动日志 pid 空白：`snap_new` 只在启动后 1 秒抓一次 `ps`，开机早期常抓不到，日志出现 `pid=（5s）`。改为轮询读 pid 文件最多 3 次 × 1 秒，仍失败才退回 `ps`（按 `ccb-snap-loop` 标记查）。
- 调整规则位次：`ccb_out` 不再挤在 OUTPUT 首位，改为插到 `ADGUARD_OUT` 跳转之后（无该链则追加链尾），给 AdGuard / 加速类模块让路。守护脚本的“跳转必须在首位”判据同步改为“存在且唯一”，避免改位次后被自己反复判异常重建。
- 实测 `ccb_out` 规则对 127.0.0.1 与私有网段命中为 0，只按云控 IP 做 REJECT，位次后移不影响屏蔽效果，也不会吃掉本地代理流量。

## v1.5.0（2026-12-01）

- 修 v1.4.9 的升级迁移写反了：旧格式循环（v1.4.5～v1.4.8，cmdline 里只有 `state.sh` 和 `ccb-live.tmp`）被当成「已在跑」直接认领保留，导致新代码永远不起带去重的新循环——实测热加载后跑的仍是旧循环，`cmp` 去重和 `ccb-snap-loop` 标记都没生效，快照仍每 5 秒无条件重写。
- 现在旧格式循环一律 `kill -9` 并记一条「旧格式，已换成新版」，由新代码起带 `ccb-snap-loop` 标记的循环；只有带标记的循环才参与单实例认领。
- 继承 v1.4.9 的两项：认领判据改为独有标记 `ccb-snap-loop`（不再误杀 cmdline 里提到 `ccb-live.tmp` 的无关进程）、快照内容未变不写盘。

## v1.4.9（2026-12-01）

- 修快照循环认领判据过宽：v1.4.8 用 `*ccb-live.tmp*` 匹配进程 cmdline，凡命令行里提到这个文件名的进程都会被当成快照循环 `kill -9`——实测中一条带 `grep "ccb-live.tmp"` 的普通排查命令就被自己杀掉了（SIGKILL）。现在改为匹配循环 cmdline 末尾的独有标记 `ccb-snap-loop`，误伤面几乎为零。
- 兼容旧版循环：判据同时认 `state.sh` 与 `ccb-live.tmp` 同时出现在 cmdline 的旧格式，保证从 v1.4.5～v1.4.8 升级上来时旧循环能被正常收掉，不会新旧两代并存。
- 快照内容未变不写盘：循环里先 `cmp` 比较临时文件与现有快照，内容相同就丢弃临时文件、不执行 `mv`。快照 14 个键里只有 `UPD` 会随刷新变化，其余多数时间完全一致，因此写盘量从约 2.2 MB/天降到接近 0，`mtime` 也从「5 秒前」变成「状态最后一次真正变化的时间」。
- 顺带修掉临时文件残留：内容相同丢弃时会显式 `rm -f ccb-live.tmp`，避免每次比较都留一个临时文件。

## v1.4.8（2026-12-01）

- 修快照循环起双实例：`service.sh` 原来只凭 `/data/local/tmp/ccb-snap.pid` 里的 pid 判断「是否已在跑」，pid 文件被覆盖、失效或热加载时序错开时就判成「没在跑」并新建，实测出现两条 `ccb-live.tmp` 循环并存，同时写同一个临时文件。现在改成遍历 `/proc` 按 cmdline 认领：留一条、多余的 `kill -9` 并记日志，一条都没有才新建。
- 新建后不再依赖 `$$` 回写 pid，改用 `ps` 找到真实快照循环的 pid 再写 `ccb-snap.pid`，避免 `setsid` 后 pid 与 pid 文件对不上。
- 已存在循环时只校正 pid 文件，不重启循环，避免每次 `service.sh` 都被守卫拉起时反复中断快照。

## v1.4.7（2026-12-01）

- 补卸载清理：v1.4.5 新增的 `/data/local/tmp/ccb-snap.pid` 没进 `uninstall.sh` 的删除清单，卸载后会留一个几字节的 pid 文件。现补上。
- 说明一处查证结论：快照循环进程本来就会被 `uninstall.sh` 的 cmdline 兜底扫到并杀掉（它遍历 `/proc`，命中 `coloros-cloud-block` 即 `kill -9`），所以卸载后不会残留空转进程，本次只修文件残留。
- 页面刷新失败时残留的旧标记 `ui2` 统一为 `ui4`，页面标记全站一致。

## v1.4.6（2026-12-01）

- 修 WebUI 动作按钮「点了没反应」：在这个宿主上 `ksu.exec` 的结果不回传，三个动作按钮原来失败后只打一行报错，用户看不出到底执行了没有，也无从补救。
- 现在按钮失败时直接把等价命令原样摆出来（`CCB_ACT=rebuild` / `CCB_ACT=promo CCB_ARG=on|off` / `CCB_ACT=log`），并提供「复制命令」按钮，粘贴到面具「操作」面板或 root 终端即可执行，动作不再是死路。
- 页面底部增加宿主限制说明，明确哪些情况下按钮只给命令；页面版本标记 `ui3` → `ui4`。
- 修热加载丢执行位：`adb push` 不保留文件权限，`webroot/state.sh`、`webroot/act.sh` 热加载后会退回 644；安装包内本来就是 755，只有热加载路径受影响。现已在热加载脚本里推送后自动补回 755。

## v1.4.5（2026-12-01）

- 修 WebUI 读不到数据：部分 WebUI 宿主（如 a13e300 的 KernelSU WebUI 装在 Magisk 上）能调 `exec`/`spawn`，但结果不回传、命令写文件的副作用也不落盘，页面只能读到空结果。
- 状态改为**快照文件**通路：`service.sh` 启动一条 root 常驻循环，每 5 秒执行一次 `webroot/state.sh`，结果原子写入 `webroot/ccb-live.txt`（先写 `.tmp` 再 `mv`）。页面只用 `fetch` 读这个文件，不调 `exec`、不等回调，与宿主实现无关。
- 页面首次载入即直接读快照，之后每 5 秒自动刷新；读不到快照时才退回原有的 `exec` 通路。
- 快照循环带 pid 文件与 cmdline 校验，重复启动不会起第二条；热加载（单次模式）也会把它补起来。
- 移除临时诊断代码：页面内的图钉标记与写 `/data/local/tmp/ccb-diag.txt` 的自检已删除。
- 页面版本标记更新为 `ui3`。

## v1.4.4（2026-12-01）

- 新增 KSU / APatch WebUI 入口 `webroot/index.html`：在 KernelSU、APatch 的 WebUI 里直接打开模块页面，可看实时状态并执行动作。Magisk 没有 WebUI，走原来的「操作」按钮不变。
- 页面显示：版本、出站/入站规则数、v6 出站、uid 断网规则、动态表条数、最近刷新时间，以及刷新循环 / 上传侦察 / 守护 / 音量键跳转四个开关的运行状态。
- 页面动作：刷新状态、重建规则（跑一次 `service.sh`）、切换音量键跳转开关（`promo on|off`）、查看最近 15 行日志。
- 实现方式：`webroot/state.sh`、`webroot/act.sh` 两个脚本独立放在模块目录里，页面只通过 `ksu.exec` 执行一条短命令 `sh /data/adb/modules/coloros-cloud-block/webroot/state.sh`。不用 base64、不走管道，绕开宿主对命令长度与特殊字符的限制；返回格式兼容字符串 / `{stdout}` / `{output}` / 纯回调四种宿主实现，宿主无响应时 8 秒内报错，不会一直转圈。
- 没有 `ksu.exec` 接口时（普通浏览器打开、Magisk 环境）页面给出明确提示，不会静默失败。

## v1.4.3（2026-12-01）

- 音量键跳转改为与 GitHub 加速模块一致的实现：删掉常驻的 `ccb-volkey.sh`（原来 setsid 一个 `getevent` 常驻读 `/dev/input`，还要靠双按 2 秒判手势），改成点面具「操作」按钮时用 `action.sh` 按需读一次按键——音量+ 打开作者仓库列表，音量- 只打印链接不跳转。平时音量键完全不经过模块。
- 新增 `key_wait()` 与四个返回码：0=音量+、1=音量-、2=开关关、3=自动化跳过、4=getevent 不可用/没识别。`ST_KEYS=0` 时点「操作」不等键，直接打开模块主页。
- 新增跳转总开关：`sh action.sh promo off|on`，状态存 `/data/adb/ccb-promo`；另有 `sh action.sh repo` 直接开主页、`sh action.sh rel` 单独等键。
- 自动化安全：带 `CCB_NO_KEY=1` 或 stdin 非终端（adb / 热加载 / 测试脚本）直接跳过等键，不会把自动化调用卡在 `getevent` 上。
- 按键不再按 `/dev/input/eventN` 写死节点匹配，改成按 `KEY_VOLUMEUP/DOWN` 事件名匹配（同一台机的音量键会在不同节点之间飘）。
- 升级兼容：`service.sh` 启动时按 `/proc/*/cmdline` 把旧版还活着的 `ccb-volkey.sh` 连同它的 `getevent` 收掉，并清 pid 与 FIFO，不会留僵尸进程。
- `customize.sh` 的 chmod 清单、包内文件表、README 目录与章节同步去掉 `ccb-volkey.sh`。

## v1.4.2（2026-12-01）

- 重装保留原配置：`customize.sh` 检测旧模块目录的 `/data/adb/modules/coloros-cloud-block/config.conf`，存在且非空就以它为底稿替换包内默认，并把包内新增的 `KEY=` 行补到末尾；只有全新安装或旧配置为空时才落默认值。此前每次刷入都用包内默认覆盖，自己改过的静态表、动态域名、开关全部丢失。
- 安装提示区分两条路径：保留成功打「已保留原有 config.conf，并补入本版新增配置项」，未找到旧配置打「未发现旧配置，使用包内默认 config.conf」，装完即可判断走的是哪条。

## v1.4.1（2026-12-01）

- 收口发布：把此前未单独发版的 v1.3.5、v1.3.6 两次修复合并到本版。`ccb-guard.sh` 的规则数比对留 20% 容差（原来每轮恒判规则缺失、无条件重建）；`service.sh` 的 `kill_dupes()` 加 `is_refresh_loop()` 身份闸门（pid>1、cmdline 含 `service.sh` 与 `while`），并硬性排除 `pid<=1`，杜绝把 init 名下进程当重复循环误杀。
- 真机回归：重启后 v1.3.6 装机运行，快检 49 项全 PASS，全量 98 项全 PASS / 0 FAIL / 0 WARN（另 2 项在装机态按 SKIP 处理）。

## v1.3.6（2026-12-01）

- **致命修复：`service.sh` 的 `kill_dupes()` 会杀掉 init 名下所有子进程**。原逻辑用 `ps -A -o PID,PPID,ARGS | awk '$3 == "sleep" && $4 == iv {print $2}'` 取「执行 `sleep <间隔>` 的父 pid」当候选，但刷新循环 shell 被杀后它手上的 `sleep 3600` 会变成孤儿、被 init 收养（父 pid=1），于是候选里出现 `1`；随后 `awk '$2 == pp'` 把 **init 的全部子进程**逐个 `kill -9` —— zygote64、magiskd、其它模块守护一起死，表现是全机应用崩溃 + root 断连（`Cannot connect to daemon`），且因为是 SIGKILL 没有任何 tombstone。`kill -9 1` 对 init 本身无效，所以 init 活着、zygote 被重拉，掩盖了现场。
- 现在 `kill_dupes()` 加三道闸：① 候选 pid 必须 > 1，且不等于当前脚本自身；② 新增 `is_refresh_loop()`，要求 `/proc/<pid>/cmdline` 同时命 `service.sh` 与 `while`（后者只存在于 `start_loop` 的 `-c` 命令串，一次性执行的 `service.sh` 没有）；③ 杀子进程时硬性排除 `pid <= 1`。任一闸不通过只记一条 `跳过非本模块循环 pid=<n>`，绝不下手。
- 顺带说明一个已知取舍：极端情况下若系统无 `setsid` 走 `refresh_loop` 兜底分支，其 cmdline 不含 `while`，会被第二道闸判为非循环而跳过（漏杀），结果是可能并存两条循环——这是刻意选的安全侧，误杀代价远大于漏杀。

## v1.3.5（2026-12-01）

- 修 `ccb-guard.sh` 规则数比对恒判缺失：原来拿 `ccb-ips` 行数当应达规则数，但规则装进 iptables 后会去重（同一 IP 既在静态表又在本轮解析结果里），实际条数恒少于该行数（实测 31 vs 32），于是每轮都判「出站规则不足」并无条件重建规则。默认 300 秒间隔下等于每 10 分钟白重建一次；把间隔调小就会连续重建（实测连续三波，并连带把测试进程打崩）。现在改为留 20% 容差，只有规则真掉两成以上才判缺失。
- 热加载补起刷新循环：`hotload.sh` 一直用 `CCB_NO_LOOP=1` 调 `service.sh`（只换文件、不重启循环，靠老循环继续跑），但老循环可能已被系统回收。一旦它不在，热加载后就没有任何自动刷新，只能等守护 `GUARD_FAILS × GUARD_INTERVAL`（默认最长 10 分钟）之后才补。现在热加载末尾会检测循环是否在，不在就补起一个（`DYNAMIC_ENABLE` 关闭时不补）。
- 测试脚本重写为单一「总检测」入口 `ccb-test.sh`（只在本地/设备运行，不进模块包、不上传）：默认全量 100 项，`-q` 快检 51 项，`-l` 在循环缺失时自愈。相对旧版：等待统一超时判失败、进程一律按真实 cmdline 探测不信 pid 文件、规则条数与 `ccb-ips` 实际条目比、外网判据降为提示、跑完清理全部临时产物；新增「模块目录无测试脚本」「`DYNAMIC_MAX` 与 `service.sh` 兜底一致」两条防回归。

## v1.3.4（2026-11-30）

- 动态表上限 `DYNAMIC_MAX` 默认值 40 → 24。实测 40 条会被本地运营商 CDN 顶满（`223.244`、`60.167`、`60.171`、`117.66`、`117.68`、`58.243`、`121.226`、`122.188/189`），那批节点常被其它业务共用，规则堆多了误伤面变大。24 约等于 10 个域名各 2~3 条，跟得上 IP 漂移。
- 收紧后实测：动态表 40 → 24 条、出站规则 55 → 47 条；被裁的 16 条都是上一轮解析到、本轮已不再解析的历史缓存（`111.206.29.x`、`111.206.30.x`、`122.188/189`、`58.243`、`60.171`、`61.155`），静态表 `111.206` 段仍有 13 条兜底，主通道核心地址不受影响。
- 已知副作用：上限调低后，若某一轮 10 个域名一次解析出超过 24 个地址，超出部分连本轮结果也会被裁（裁剪只保证「本轮优先于历史」，不保证「本轮全保留」），此时最多一小时的漏拦窗口，下一轮刷新会补回。需要更严的取舍可把该值调回去。
- `service.sh` 里的兜底值（配置项非法时使用）同步改为 24，README 说明与测试脚本 C6 的兜底值一并更新。

## v1.3.3（2026-11-30）

- 修 `ccb-volkey.sh` 关闭/重启后残留孤儿 `getevent`：真正的读端是 `timeout` 的子进程，原来只 `kill -9` 掉 `timeout`，子进程继续读 `/dev/input`（实测关闭监听后仍剩 1 个，要等下次按键写已关闭的管道才退出）。根因还有一层：读循环是整块阻塞的 `while read ... done < FIFO`，mksh 在 `read` 阻塞期间不执行 trap，实测 TERM 发了两次脚本还活着，`service.sh` 只能 `kill -9`，trap 等于从来不会跑。现在读循环改成每秒醒一次的 `read -t 1`，trap 能立刻生效；另加 `ccb-volkey.sh --reap` 兜底收尸（按 fd1 指向本模块 FIFO 找 getevent），`service.sh` 停止/重启前、热加载重启监听前都会调一次。
- 修 `uninstall.sh` 漏清 `/data/local/tmp/ccb-volkey.fifo`：卸载后残留一个失效 FIFO。
- `ccb-volkey.sh` 停止流程改成「先撤 pid 文件 → 监听每秒核对身份自己退 → 兜底 TERM/-9 → `--reap` 收 getevent」，`service.sh` 起新实例前也会先等旧实例退完，避免短暂出现两个监听。
- 修 `customize.sh` 遗漏 `ccb-volkey.sh` 执行位：安装后该文件是 0644，与其他脚本不一致（不影响运行，只是权限不齐）。
- 测试入口合并成单一脚本 `ccb-test.sh`（旧的 quick/check/fulltest 三份已删除）：`quick` 约 11 秒 30 项，`full` 约 4 分钟 82 项；新增入站/出站规则数一致、跳转在首位、pid 与 cmdline 一致、只统计本模块自己的 `getevent`（按 fd 指向 FIFO 判定，不被别的模块污染）、FIFO 残留、状态新鲜度、日志上限、数值兜底；`full` 带 trap，中途失败也一定复原配置。
- 测试不再留副作用：`full` 开跑前把 `ccb-dyn` / `ccb-dyn.cur` / `ccb-extra` / `ccb-candidates.tsv` / `ccb-newpkgs.tsv` / `ccb-pkgmap.prev` 备份到 `/data/local/tmp/ccb-test-bak`，每个用例结束与最终复原都原样还原。之前 C6 把 `DYNAMIC_MAX` 压到 10 裁动态表，被裁掉的粘性缓存条目不会自己回来，跑一次测试就永久少几条规则。

## v1.3.2（2026-11-30）

- 音量+入口改双击手势：面具前台 **2 秒内连按两次** 音量+ 才跳仓库页，单按只当普通调音量（修在面具里调音量就误弹浏览器的体验问题）。
- 修 `ccb-volkey.sh` 读配置截断：`VOLKEY_REPO_URL` 自带 `=`，原来用 `cut -d= -f2` 把地址截成 `https://github.com/dioedh?tab`，现在整条取回。
- 修监听空转：原来把多台输入设备一起交给 `getevent`，只要有一个打不开就立刻退出，循环变成每秒几百次的紧循环（占 CPU、还会被杂散按键事件抓乱）。改为先探测挑一个能阻塞读的设备再常驻，流断时退避 1 秒重挑。
- 补单实例兜底：启动先写 pid，再按 cmdline 清掉同路径旧实例，避免 pid 被覆盖后越起越多。
- `action.sh` 的音量+入口段增加「开关: 开/关」「地址: …」两行，关闭时给开启方法。
- 快速回归新增「单按不跳」「连按两次跳一次」「跳转 URL 未截断」断言，共 16 项。

## v1.3.1（2026-11-29）

- 新增音量+入口（宣传用）：新增 `ccb-volkey.sh`，面具 App 在前台时按一次音量+ 直接用浏览器打开 `VOLKEY_REPO_URL`（默认作者仓库列表）；不在面具里不动作，不拦截正常音量键。
- `config.conf` 新增第 11 节：`VOLKEY_REPO_ENABLE`（默认 1，写 0 关闭并退出监听）、`VOLKEY_REPO_URL`。
- `service.sh` 负责按开关启停监听（单实例、`kill_strays` 收孤儿），`action.sh` 增加该入口的运行状态，`uninstall.sh` 清 pid 文件。
- 版本号按你的要求直接用 v1.3.1（versionCode 26）。

## v1.2.17（2026-11-29）

- 修 `ccb-guard.sh` 规则数核对恒为 0：v1.2.4 起出站默认改成 `REJECT`，核对却还在 `grep -c ' -j DROP'`，于是每两次检查（约 10 分钟）就误判「出站规则不足(0/N)」并重建一次。改为统计 `DROP|REJECT`，重建日志里的同款计数同步修正。


- 面具「操作」面板标题从模块 id 改成读 `module.prop` 的 `name`，显示为「ColorOS 远程风控机制研究」；改名后标题自动跟着走，不用再单独维护。
- 无功能改动：规则、链、配置项与 v1.2.16 完全一致。

## v1.2.16（2026-11-29）

- 模块改名：`module.prop` 的 `name` 改为「ColorOS 远程风控机制研究」，`description` 同样改成研究向表述；安装提示同步。
- 无功能改动：规则、链、配置项、脚本逻辑与 v1.2.15 完全一致（纯展示文案变更）。

## v1.2.15（2026-11-29）

- 新增 `DISCLAIMER.md`（免责声明与研究说明），README 顶部加摘要与链接；标题与开头改为「远程风控机制研究」表述。
- 无功能改动：规则、链、配置项、脚本逻辑与 v1.2.14 完全一致。

## v1.2.14（2026-11-29）

- 统计口径统一成 `DROP|REJECT`：action 面板、状态文件 `v4_rules/v6_rules`、上一轮命中日志都不再把 REJECT 模式显示为 0（此前面板 `出站 DROP: 0`、状态 `v4_rules=0`，实际链里有 29 条 REJECT）。
- 修 `/proc/<pid>/cmdline` 读取卡死：被检查 pid 恰好退出后，`tr < /proc/.../cmdline` 会一直不返回（实测把 `service.sh` 和整轮自检挂住），全部改成 `cat ... | tr ...` 管道写法，进程没了立刻 EOF。
- `uninstall.sh` 补清侦察锁目录 `/data/adb/ccb-detect.lock`；`ccb-check.sh` 全部 iptables 调用补 `-w 5`，不再因抢锁误报"链缺失"。
- `ccb-fulltest.sh` 去掉调试用的 `sh -x` 与 `DBG` 输出，不再往设备写 70KB trace。

## v1.2.13（2026-11-29）

- 修 v1.2.12 引入的跳转重复缺陷：`-C` 在锁被占时返回 4（不是 1），旧写法把它当「规则不存在」又去 `-A`，`service.sh` / `detect.sh` / `guard` 每轮都加，实测堆到 `OUTPUT -j ccb_out` 31 条、`OUTPUT -j ccb6_out` 31 条、`ccb_out -j ccb_detect` 6 条。
- 新增 `jump_unique`：先把重复跳转删到 ≤1 条，再用 `-C` 判断（0 已存在 / 4 锁忙本轮不动 / 1 不存在才添加），所有跳转改走它；计数规则 `add_rule` 同样只在 rc=1 时添加。
- 启动即自愈：`ensure_chains` 每轮调用 `jump_unique`，已堆积的重复跳转会被自动收敛到一条。

## v1.2.12（2026-11-29）

- 与其它会改 iptables 的模块（实测 AdGuard Home 模块 `/data/adb/agh`）共存修补：所有 `iptables`/`ip6tables` 调用统一走 `ipw` 包装，带 `-w 5` 锁等待，遇到锁被占（退出码 4）再重试一次；对方每 5 秒做一次规则自检，抢锁很频繁，原来不带超时会无限排队。
- 守护增加「规则数量核对」：按 `/data/adb/ccb-ips` 的条数核对 `ccb_out` 里的 DROP 数量，少一条就计一次异常，连续两次直接重建，避免锁争用导致规则只灌进去一部分而无人发现。
- `customize.sh` 安装提示改成从 `module.prop` 读版本号，不再写死老版本。
- 自检脚本里的 `iptables` 调用也全部带 `-w 5`，避免被别人的锁拖死整轮自检。

## v1.2.11（2026-11-29）

- 新增宣传入口：`config.conf` 加 `REPO_OPEN` / `REPO_URL`。`REPO_OPEN=1` 时点面具里的「操作」按钮直接用浏览器打开仓库页；默认 0，按钮照常显示状态面板，仓库地址只在面板末尾显示一行。面具的 Action 输出是纯文本、链接点不动，所以只能做成「整颗按钮直接跳转」。

## v1.2.10（2026-11-29）

- 侦察计数规则改成只按 `uid + 目的 IP` 匹配（去掉 `-p` / `--dport`）。原来同一 IP 换端口会被拆成多条候选、每条各自累计字节，谁也到不了晋升阈值；现在换多少端口都累计在一行。候选表 key 同步归一成 `uid|IP`，端口/协议列写 `*`，旧表就地合并、不丢历史字节。
- 新增 `ccb6_detect`：v6 侧的候选也挂计数规则（`-d IP/128`），`scan` 接受 v6 目标；计数器同时读 v4/v6 两条链，按 `uid|IP` 汇总后再比对阈值。
- 新增规则同步：候选过期或被手动删掉后，对应计数规则同轮摘除；老的分端口规则自动换成一条 `uid+IP` 规则。此前过期候选的规则会一直留在链上占槽位。
- 自动晋升改为默认关（`DETECT_AUTOPROMOTE=0`）。原因是晋升是整机按 IP 封，误伤共用 CDN 的代价高于漏拦；实测自己 shell 下载 GitHub 的 `185.199.110.133:443` 就进了候选，若多几次命中足以被晋升。要恢复自动封把配置写 1。
- 卸载/关闭侦察时清 `ccb6_detect` 链与新增临时文件（`ccb-detect.ctr6`、`ccb-detect.counters6`、`ccb-detect.keys`）。
- 修 `ss` 解析：带方括号的 v6 目标（`[2408:...]:443`）原来会多剥一段，地址被截成 `::ffff` 这类假值，进而挂不上计数规则；改为先剥端口再剥方括号。
- 新增侦察互斥锁（`/data/adb/ccb-detect.lock`）：常驻进程与单次模式（自检/手动采样）共用采样文件，同时跑会互相清空，实测会导致候选和规则凭空消失。
- 测试：`ccb-fulltest.sh` 从 38 项扩到 43 项（断言总数 38 → 43），用假 `ss` 造观测验证「同 IP 两端口只挂一条规则」「v6 候选进 ccb6_detect」「候选删掉后两条规则都摘除」。

## v1.2.9（2026-11-29）

- 补齐 IPv6 的按 uid 断网：新增 `ccb6_uid` 链，`BLOCK_UIDS` / `PKG_BLOCK_ENABLE` 命中的 uid 在 v6 侧同样丢弃出站连接。此前 v6 只有域名/IP 层，同一个进程换成 v6 连接就绕过了 uid 断网。
- 补齐 AAAA 获取：实测 Magisk busybox 的 `nslookup` 只回 A 记录、本机 `ping6` 解析不了域名（`ping6: bad address`），改走 DoH 的 JSON 接口（`IPV6_DOH` / `IPV6_DOH_URL` / `IPV6_DOH_FALLBACK` / `IPV6_DOH_TIMEOUT`）。有 curl 用 curl，没有退 busybox wget。
- 状态与日志：`ccb-status` 新增 `uid6_rules`、`v6_dyn`；刷新日志带 `v6源=` 与 `u6=`；`action.sh` 增加 v6 uid 计数。
- 清理：卸载删 `ccb6_uid` 链与 `/data/adb/ccb-doh.tmp`；`IPV6_ENABLE` 改回 0 时连带清掉 `ccb6_uid`。
- 实测结论：当前 10 个配置域名全部没有 AAAA 记录，v6 域名单目前为空转；这次补齐的价值是「对方上 v6 当轮就生效」，以及 uid 层不再留 v6 缺口。

## v1.2.8（2026-11-29）

- 新增追加名单过期自清：`DETECT_PROMOTE_TTL_DAYS`（默认 30，写 0 = 永不过期）天内没有任何流量命中的已晋升 IP，下一次刷新时自动移出 `/data/adb/ccb-extra` 并删掉它的出站/入站规则，日志记 `[extra] 过期移除 <IP>`。这样自动晋升变成闭环：达到阈值进名单，长期不活动自动出名单，不会只增不减。
- 时间戳文件 `/data/adb/ccb-extra.ts`，由侦察每轮把「本轮仍在往外连」的地址推到当前时间；自动晋升和手动 `ccb-promote.sh` 写入时都会建/更新时间戳；没有时间戳的历史条目按「现在」起算，给一轮宽限。
- 裁剪发生在刷新重建规则之前（`collect_ips` 里先 `prune_extra`），因此到期的 IP 当轮就不会再进 `ccb_out` / `ccb_in`。
- 卸载脚本清理新增 `/data/adb/ccb-extra.ts` 及其中间文件。
- 文档：`README` 侦察章节补「过期自清」条目，撤销误封的说明改为「手动清两处，或让保鲜期自动处理」。

## v1.2.7（2026-11-29）

- 新增自动晋升（`DETECT_AUTOPROMOTE`，默认开）：候选表里命中次数 ≥ `DETECT_PROMOTE_HITS`（默认 3）且累计上传 ≥ `DETECT_PROMOTE_BYTES`（默认 65536）的地址，自动写进 `/data/adb/ccb-extra` 并重建一次规则，日志打 `[auto] 自动晋升 <IP>`，不用再手动跑 `ccb-promote.sh`。
- 限流与自保：每轮最多晋升 `DETECT_PROMOTE_MAX`（默认 5）个；追加名单封顶 200 条，到了就暂停晋升并记日志；晋升前仍过 `skip_ip`（私网/回环/链路本地一律不进）；已在本轮黑名单（`ccb-ips`）里的地址不重复加。
- 阈值与开关都写在 `config.conf` 第 7 节，三个数值项走 `cfg_num` 兜底（非数字按默认、低于下限按下限）；`DETECT_AUTOPROMOTE=0` 退回纯观察模式，行为与 v1.2.6 一致。
- 卸载脚本清理新增临时文件 `/data/adb/ccb-promote.tmp`。
- 文档：`README` 侦察章节改为「观察 + 晋升」两段，补阈值含义与撤销办法（从 `ccb-extra` 删 IP 后跑 `service.sh`）。

## v1.2.6（2026-11-29）

- 修正：侦察/守护进程的“是否已在跑”判断只看 pid 文件（`/data/local/tmp/ccb-detect.pid`、`ccb-sentinel.pid`）。pid 文件被系统清理或手动删掉后，`service.sh` 会再起一个实例，旧进程变成孤儿继续跑——实测删掉 pid 文件后出现 2 个侦察 + 2 个守护，采样和守护都变双份。
- 修法：新增 `kill_strays()`，按 `/proc/<pid>/cmdline` 匹配本模块脚本路径，只保留 pid 文件登记（或即将启动）的那个；侦察开启/关闭、守护开启/关闭四条路径都调用。
- 卸载脚本也加了同样的兜底扫描，排除自身 pid，避免模块卸载后还有进程循环重建规则。
- 修正：`build_ccb.py` 里那两处 `tr` 命令的转义被 Python 解释成了真正的 NUL 字节，产出的 `service.sh` / `uninstall.sh` 里嵌了 NUL；现在改为按字面量输出反斜杠加 0。功能上两种都能跑通，但文本里嵌 NUL 不算合法 shell 源码，GitHub 与 diff 工具都会把它当二进制看。
- 测试：`ccb-fulltest.sh` 新增第 29、30 项断言（断言总数 28 → 30）：先手动多起一个侦察进程确认出现双实例，再删掉 pid 文件，确认 `service.sh` 能收掉孤儿、只剩单实例。

## v1.2.5（2026-11-29）

- 修正：`REFRESH_INTERVAL` 没有数值校验，填 0 时刷新循环变成忙循环——实测 3 秒写出 11 行日志，等于每秒重新解析一次域名并重建一次规则。现在走 `cfg_num` 兜底：非数字按 3600、最小 30 秒。
- 修正：`DETECT_INTERVAL` 同样没有校验，填 0 时侦察进程常驻采样——实测 3 秒 CPU tick 增量 19（约 6% 单核）。现在最小 30 秒。
- 修正：`DETECT_MAX` 非数字时 `[ -lt ]` 报错走 false，候选计数规则静默失效；`LOG_MAX` 非数字时比较报错，日志被异常频繁裁剪。两者都加了兜底（最小 1 / 最小 4096）。
- 修正：`ccb-promote.sh` 末尾还在用 `grep -c DROP` 统计，REJECT 之后会打印「出站规则数: 0」；改成 `DROP|REJECT` 并把标签改为“出站拦截数”。
- 修正：`ccb-promote.sh` 多 IP 场景只用循环里最后一个 `$ip` 做「规则已生效」校验，前面的 IP 不确认；现在逐个校验，且用 `-d <ip>/32 ` 精确匹配（避免 `1.1.1.12` 被 `1.1.1.1` 误判）。
- 修正：入站链 `ccb_in` 恢复为 `DROP`。REJECT 会给对端回 ICMP port unreachable，等于暴露“设备在且端口是关的”，比静默丢弃更容易被识别；只让出站用 REJECT。
- 测试：当时 28 项断言不变，全部通过；另用一次性探针验证了间隔为 0 时的行为。

## v1.2.4（2026-11-29）

- 终止动作从 `DROP` 改为 `REJECT --reject-with icmp-port-unreachable`，新增配置项 `REJECT_ENABLE`（默认 1，改 0 回到旧行为）。
- 原因：`DROP` 在对端表现为超时，应用（手机管家、DCS 采集）会持续重连并耗电。实测 `curl` 到被拦网关要等 3.0 秒才失败。
- 实测（设备本机 OUTPUT 链临时探针，同一目标）：`DROP` 3.002 秒；`-p tcp -j REJECT --reject-with tcp-reset` 3.006 秒（没有改善，且不加 `-p tcp` 时内核直接报 `Invalid argument`）；`-j REJECT --reject-with icmp-port-unreachable` 0.001 秒。因此放弃 tcp-reset，统一用 icmp-port-unreachable，同时覆盖 UDP，不需要拆成两条规则。
- 覆盖范围：静态表、动态表、追加名单、按 uid 断网四条路径统一走这个动作；IPv6 链仍用 `DROP`（当前无 v6 记录，避免 ip6tables 拒绝类型差异）。
- 测试：`ccb-fulltest.sh` 的 `drops()` 改为统计 `DROP|REJECT`，断言数与逻辑不变（28 项）。

## v1.2.3（2026-11-29）

- 新增动态表条数上限 `DYNAMIC_MAX`（默认 40）：本轮解析到的地址优先保留，其余按时间新→旧补，超出上限丢掉最旧的，日志记 `[动态表超出上限 …]`。
- 原因：`DYNAMIC_STICKY_HOURS=24` 会把一天内解析过的所有边缘节点都留着。实测规则数从 31 涨到 56、动态表 22 → 52（其中 32 条是粘性缓存），多出来的一批是安徽本地 CDN 节点（`117.x`、`121.226.x`、`123.148.x`、`223.244.x`、`60.167.x` 等），这类节点常被其它业务共用，规则越多误伤面越大。
- 取舍：上限裁的是旧缓存，不动本轮解析结果，所以 IP 漂移仍跟得住；被裁掉的是「这一小时没再解析到」的历史边缘节点，最坏情况是某个旧节点重新启用时短暂漏拦，等下一轮解析到就会补回。
- `config.conf` 第 2 节新增 `DYNAMIC_MAX`，`README` 补对应说明。
- 测试：`ccb-fulltest.sh` 新增第 28 项断言（把上限临时压到 10，验证动态表真被裁到 1..10 条后复原），全量断言 27 → 28 项。

## v1.2.2（2026-11-29）

- 新增「新包首次联网」：`detect.sh` 每轮用 `pm list packages -U` 重建包表并保留上一轮（`/data/adb/ccb-pkgmap.prev`），两轮比对出新出现的包，写进 `/data/adb/ccb-newpkgs.tsv`（uid、包名、发现时间、首次联网时间、首个目标 IP:端口/协议）。
- 新包 uid 临时并进监视名单，观察 `NEWPKG_DAYS`（默认 7）天；首个对外连接记 `[newpkg] 首次联网`，目标同时进候选表；超过窗口自动清掉。
- `config.conf` 新增第 9 节：`NEWPKG_ENABLE` / `NEWPKG_DAYS`。
- `action.sh` 增加「新包首次联网」区块（观察条数 + 最近 5 条）。
- 修正：`detect.sh` 在单次模式（自检/手动采样）也写 pid 文件，会把常驻侦察进程的 pid 覆盖成已退出的 pid，`service.sh` 误判后又起一个，出现两个侦察进程抢同一批状态文件；现在单次模式不写 pid，热加载脚本也会先清掉多余侦察进程。
- 修正：`action.sh` 新包区块里 awk `printf` 的换行写成裸换行，手机端 awk 会报语法错误；改为 `\n` 转义。
- 测试：新增 2 项探针断言（新包写入观察表、日志有 `[newpkg]`）与 1 项侦察恢复断言，全量断言 24 → 27 项。
- 文档：`docs/ENDPOINTS.md` 纳入构建——`build_ccb.py` 的 `ENDPOINTS` 常量是唯一正文，仓库 `build.py` 文件清单同步加入该条目，包内也带一份；README 目录说明 config 已扩到 9 节，并补上 `GUARD_ENABLE`、`NEWPKG_ENABLE` 等开关的位置。端点清单补记表外两条静态 IP（`111.206.30.166/167`）的来源：来自旧（symp）清单同段，未反查到域名，非域名级证据。
- 文档：`CHANGELOG.md` 也纳入构建（`build_ccb.py` 的 `CHANGELOG` 常量），发版时与 README、端点清单一起从构建源生成。

## v1.2.1（2026-11-29）

- 新增 `ccb-guard.sh` 守护：每 `GUARD_INTERVAL`（默认 60）秒检查 `ccb_out`/`ccb_in` 链与 OUTPUT/INPUT 跳转、刷新循环、侦察进程；连续 `GUARD_FAILS`（默认 2）次异常才调用 `service.sh` 重建，不重启手机。
- 进程存活判定读 `/proc/<pid>/cmdline` 比对脚本名，避免 pid 复用误判；模块目录消失或 `GUARD_ENABLE=0` 时自行退出。
- `config.conf` 新增第 8 节：`GUARD_ENABLE` / `GUARD_INTERVAL` / `GUARD_FAILS`。
- `service.sh` 启动守护；`uninstall.sh` 停守护并清理；`action.sh` 显示守护状态。
- 测试：断言从写死条数改成「相对本次基线」（动态 DNS 粘性缓存会让条数增长，旧断言会误报），并新增 6 项守护专项，合计 24 项。

## v1.2.0（2026-11-28）

- 新增上传目标侦察（`detect.sh`）：按间隔采样 socket 表，把监视 uid 连到的新地址记进 `/data/adb/ccb-candidates.tsv`，并用只计数不丢包的 `ccb_detect` 链量上传字节；只观察，不自动封。
- 新增 `ccb-promote.sh`：把确认过的候选 IP 写进 `/data/adb/ccb-extra` 并立即重建规则，`ccb_out` 追加拦截。
- `config.conf` 新增第 7 节：`DETECT_ENABLE` / `DETECT_INTERVAL` / `DETECT_MAX` / `DETECT_TTL_DAYS` / `DETECT_UIDS` / `DETECT_PKGS`。
- `action.sh` 增加候选列表与侦察进程状态；`uninstall.sh` 增加停侦察进程、删 `ccb_detect` 链、清候选与缓存文件。
- 修正：`CCB_NO_LOOP=1` 原先在侦察段之前退出，导致热加载后 `detect=1` 但进程没起来；现在单次模式也会启停侦察。
- 修正：手机端 toybox awk 对同一行多个 `|` 拼接会报 `non-terminated string`，改为 `sep` 变量与 `OFS` 拼接，候选的字节与命中计数恢复正常更新。
- 修正：包名映射去掉 `pm list packages -U` 输出里的 `package:` 前缀。

## v1.1.0（2026-11-28）

- 合并原「ColorOS 上报阻断模块」（`coloros-report-block`）：一份模块同时管云控下发与统计上报，不再需要单独安装上报模块。
- 新增第 3 节 `BLOCK_UIDS`：按 uid 直接丢弃出站流量（含 DNS），默认 `10102`（`com.oplus.statistics.rom`，DCS 统计采集）。实现为 `ccb_uid` 链，插在 `ccb_out` 第 1 位，先断 uid 再按 IP 兜。
- 静态表 21 → 23 条，补上报网关 `61.241.148.1`（DCS 449/443 上报出口）与兜底 `111.206.136.5`。
- `uninstall.sh` 同时清理 `ccb_uid` 链与跳转，无需重启即可放行。
- 修正 `customize.sh` 刷入提示里的版本号（原写死 v1.0.2）。

## v1.0.4（2026-11-28）

- 静态表加入实测到的第二组 CDN 池 `106.38.225.131/134/164/165/166`，静态条数 16 → 21。
- 原因：`obus` 在 `111.206.29.x` 与 `106.38.225.x` 之间轮换，动态解析只能抓到当下那一组，另一组会整段漏拦。

## v1.0.3

- 域名解析改用 Magisk busybox 的 `nslookup`，一次取回一个域名的全部 A/AAAA 记录。
- 原先用 `ping` 只能拿到一条 A 记录，同域名的其余 4～5 个地址照样能连通。

## v1.0.2

- 刷新循环每次都重新读 `config.conf`，改配置后不再需要重启循环。
- 修正 CRLF 配置读取：文件转 LF 后再 source，避免整份配置带 `\r` 导致规则全丢。
- 刷新循环改为 `setsid` 分离，并加 pid 身份校验与重复循环清理。

## v1.0.1

- 静态表补上 `111.206.29.131`（初版漏了这一条，导致主通道仍可连）。

## v1.0.0

- 初版：自建 `ccb_out` / `ccb_in` 链，16 条静态 IP + 10 个动态域名，可选 v6 与整包断网。
