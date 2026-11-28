# 云控端点清单（2026-11-28 实测）

本清单是模块静态 IP 表与域名表的来源，设备为一加 PKR110（ColorOS V15.0.2 / Android 15）。

## 怎么找出来的

1. 采样被断网应用的 socket 表（40 秒一轮），只有 `com.coloros.phonemanager` 在持续重连，对端是 `111.206.29.131/134/166` 的 443，状态全为 SYN_SENT。
2. 拉下手机管家 APK，从 dex 中提取硬编码域名，再在设备上逐个解析。
3. 用本地 DNS 查询日志做 IP→域名反查，确认解析关系与查询频次。

## 端点

| 域名 | 实测解析 IP | 用途判断 |
|---|---|---|
| obus-cn.dc.heytapmobi.com | 111.206.29.131/134/164/165/166，另一组池 106.38.225.131/134/164/165/166 | 云控主通道 |
| obus-conf-cn.heytapmobi.com | 111.206.29.137 | 云控配置下发 |
| obus-dc20123-cn.heytapmobi.com | 111.206.29.160 | 云控备用通道 |
| dc-dragate-cn.heytapmobi.com | 111.206.29.151/152/153/167 | 数据上报网关 |
| cloudconf-app-cn.heytapmobi.com | 111.206.30.25 | 云端配置下发 |
| apisnd.heytapmobi.com | 111.206.30.130 | SDK 事件上报 |
| mdp-appconf-cn.heytapdownload.com | 61.241.178.66 | 埋点配置 |
| mdp-usertrace-cn.heytapdownload.com | 58.243.179.47/46/48 | 用户轨迹埋点 |
| httpdns-push-cn.heytapmobi.com | 111.206.137.255 | 推送 + 自家 HTTPDNS |
| push-ads-cn.heytapmobi.com | 127.0.0.1（已被本地 DNS 拦截） | 广告推送 |

`obus` 会在 `111.206.29.x` 与 `106.38.225.x` 两组 CDN 池之间轮换，所以静态表两组都写；只靠动态解析会漏掉当时没解析到的那一组。不要图省事写 `/24`，同段可能还有别的业务租户。

## 全量 AAAA 排查

对所有域名做 IPv6 解析，均无 AAAA 记录，因此模块的 v6 链实际为空转。`IPV6_ENABLE=1` 只是预留，等对方上了 v6 再起作用。

## 必须注意的一条

`216.239.35.0/24` 反查结果不是云控，而是系统时间同步服务（NTP）的地址。误封会造成时钟漂移，进而出现 HTTPS 证书校验失败、部分应用登录失败，不要加进任何黑名单。

## 落地方式

- IP 层：静态表直接 DROP，对自家 HTTPDNS 直连也有效，缺点是地址会漂移。
- 域名层：定时解析并把结果灌进链，地址变了也跟得住，缺点是 HTTPDNS 直连绕得过系统 DNS。

两者叠加覆盖最全：域名层跟漂移，IP 层兜直连。
