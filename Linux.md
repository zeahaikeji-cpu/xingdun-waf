# 星盾 WAF 0.5.1 · Linux 服务器部署手册

独立网关 ｜ Ubuntu、Debian x86_64 ｜ 宝塔 Nginx 公网 HTTPS 回源 ｜ systemd

## 01　选对机器和版本

| 使用场景 | 操作 |
| --- | --- |
| 新的独立 Linux 服务器 | 按第 02 至 04 节安装与登录，再从第 05 节接入一个测试站。 |
| 已经部署 0.5.0 试机版的服务器 | 跳过安装，先看第 04 节和第 10 节。旧机不支持新命令 `xingdun cert` 和 `xingdun status`。 |
| 宝塔源站已有 Nginx 使用 80 和 443 | 保留源站。选择另一台空闲网关，只在原站按第 08 节调整回源信任。 |
| 只想先看控制台 | 使用第 03 节的 `--admin-only` 模式，暂不启动网站监听。 |

**网络路径**　访客 → WAF 公网 80 / 443 → 加密回源 → 宝塔 Nginx 443 → 网站。管理链路为电脑 127.0.0.1:19280 → SSH → 服务器 127.0.0.1:9280。无需内网或 CDN。下文域名与保留 IP 均为示例。

> 已出现陌生管理员、改密或博彩跳转时，保留日志和快照，隔离可疑站点，检查数据库、计划任务、插件、主题、上传目录与同机站点。修复后从干净设备轮换宝塔、SSH、数据库及 WordPress 凭据和会话密钥。详见 [WordPress 官方入侵处置指南](https://wordpress.org/documentation/article/faq-my-site-was-hacked/)。先用隔离且可信的测试站验证。

## 02　准备独立服务器

建议选有固定 IPv4 的 Ubuntu 24.04 x86_64 干净主机。本安装器支持 Ubuntu 22.04、24.04、26.04 和 Debian 12、13，需 systemd 和 Bash。建议首装至少 2 核、4 GiB 内存和 5 GiB 可用磁盘。编译期间会使用 /var/tmp，至少留 3 GiB，需支持执行临时编译工具。真实容量需按流量、并发和带宽实测。此版本单机运行，无法抵挡超过接入带宽的流量。

1. 在云管理控制台创建快照，记录 WAF 入口、实际回源出口、宝塔源站 IP 和管理端口。入口与出口可能不同。准备救援控制台。
2. 限制 SSH 仅可信管理地址可访问。预上线时 TCP 80 和 443 仅允许测试来源，通过验收后再按业务开放。公网无需开放 9280、8080、8443、19280。
3. 在堡塔多机管理的终端里选中 **WAF 服务器**，确认主机名。以 root 运行命令，普通管理员先执行 `sudo -i`。每次只执行一个代码块，遇到错误先停下。

```bash
hostname
uname -m
cat /etc/os-release
ps -p 1 -o comm=
free -h
df -h / /var/tmp
ss -lntp | grep -E ':(80|443|9280)[[:space:]]' || true
command -v curl || command -v wget
```

应看到 x86_64、systemd。若没有 curl 和 wget，先通过系统软件源安装下载工具。

```bash
apt-get update && apt-get install ca-certificates curl
```

## 03　一行安装

以下整行只在新的独立网关执行。下载安装脚本并检查固定 SHA256 后运行。脚本通过 apt 补齐缺失的基础工具，下载本版本源码和 [Go 官方工具链](https://go.dev/dl/)，分别校验，再由 systemd 临时低权限用户运行 [go mod verify](https://go.dev/ref/mod#go-mod-verify)、Go 测试、静态检查和编译。下载或校验失败时不要跳过校验。

```bash
(set -e; f=$(mktemp); trap 'rm -f "$f"' EXIT; u=https://raw.githubusercontent.com/zeahaikeji-cpu/xingdun-waf/main/install.sh; if command -v curl >/dev/null; then curl -fsSL --retry 3 -o "$f" "$u"; else wget -O "$f" "$u"; fi; echo "397841503d81c5961279531753baba04618d9fd0407747edbd2dd9604dd866cf  $f" | sha256sum -c -; bash "$f")
```

成功时终端显示“管理 API 鉴权 OK”、版本、站点数及入口端口。系统自动生成独立管理令牌，启用开机启动。首次站点数应为 0，AI 默认为关闭。以下为复查命令。

```bash
xingdun status
systemctl is-active xingdun-waf
systemctl is-enabled xingdun-waf
curl -sS -o /dev/null -w 'home HTTP %{http_code}\n' http://127.0.0.1:9280/
curl -sS -o /dev/null -w 'api HTTP %{http_code}\n' http://127.0.0.1:9280/api/advanced
```

期望依次看到服务正常、active、enabled、首页 200 和未携带令牌的 API 401。管理服务可用与真实业务防护分开验收。

**可选模式**　如果尚未安装，只做环境预检时将安装命令末尾 `bash "$f")` 改成 `bash "$f" --check)`。只启用管理控制台时改为 `bash "$f" --admin-only)`。预检不安装缺失依赖。仅后台模式随后要开网站入口时，先确认 80 和 443 空闲，在服务配置中改为 `SHIELD_TLS=1`，保留 `SHIELD_PUBLIC_PORTS=1` 和 `SHIELD_CONTAINER=0`，然后重启。

## 04　登录管理后台

在已确认身份的远程服务器终端运行下方命令查看 SSH 主机公钥指纹。连接时逐字核对相同算法的 SHA256，若不一致不要继续。

```bash
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

在 **自己的电脑** 上打开 PowerShell 或终端，把端口、账号和 WAF 公网 IP 改成真实信息。SSH 密码输入时通常不显示字符。连接成功后窗口会保持等待，勿关闭。参考 [OpenSSH 端口转发](https://man.openbsd.org/ssh.1)。

```text
ssh -N -T -o ExitOnForwardFailure=yes -o ServerAliveInterval=25 -o HostKeyAlgorithms=ssh-ed25519 -L 127.0.0.1:19280:127.0.0.1:9280 -p 22 admin@203.0.113.10
```

浏览器打开 [本机管理入口](http://127.0.0.1:19280/)。在私密环境用堡塔文件管理器查看 WAF 服务器的 `/etc/xingdun-waf/service.env`，只复制 `SHIELD_TOKEN=` 后面的值到星盾登录框。不要把文件、令牌或截图发到仓库和聊天。若本机端口占用，将左边的 19280 和浏览器地址同时改成 19281，远端 9280 保持不变。

| 路径 | 用途 |
| --- | --- |
| `/opt/xingdun-waf/xingdun` | 主程序 |
| `/etc/systemd/system/xingdun-waf.service` | 开机启动与进程权限 |
| `/etc/xingdun-waf/service.env` | 私有配置，root 可读 |
| `/var/lib/xingdun-waf/data/` | 站点、规则、历史和升级记录 |
| `/var/lib/xingdun-waf/certs/` | 网关入口证书 |
| `/usr/local/sbin/xingdun` | 0.5.1 原生安装的状态与证书工具 |
## 05　检查宝塔源站

每个域名单独接入。先选择一个已经清理、可以回退的低风险测试站，再分批迁移其他域名。以下用 `shop.example.com` 演示，WAF 入口为 `203.0.113.10`，源站为 `198.51.100.20`，WAF 实际回源出口为 `203.0.113.11`。请替换全部示例。

1. 宝塔源站 → 网站 → 对应站点 → SSL，确认 443 上已有可信证书、完整证书链和匹配的域名。检查站点绑定了正确的域名。不要把 WAF 公网地址填成回源地址。
2. 在 WAF 服务器上执行以下命令，直接向源站发起 HTTPS 请求。`--resolve` 不修改公共 DNS，保留正确的 Host 和 TLS 服务器名称。不要用跳过证书验证的选项。
3. 预期得到业务正常状态码，如 200 或预期的 301 / 302。核实跳转目标、证书及源站访问日志。若超时、证书不匹配或跳转至无关站点，先修复源站再继续。

```bash
curl -sS --max-time 15 --resolve shop.example.com:443:198.51.100.20 -D - -o /dev/null https://shop.example.com/
```

## 06　添加站点与入口证书

1. 星盾 → 接入站点 → 添加站点。域名填 `shop.example.com`，不加协议或路径。回源填 `198.51.100.20:443`。选择“观察”，保存。主域与 www 分开添加。可选填最多 8 个公网 IPv4 回源地址，用逗号分隔。未实现会话共享的业务先使用一个源站。
2. 准备该域名的网关证书链 `fullchain.pem` 和无口令私钥 `privkey.pem`。推荐单独签发网关证书，用 DNS 验证续期。保留源站 HTTPS 证书。通过受信任文件通道上传到 WAF 上 root 独占的暂存目录，不放网站目录和 GitHub。先创建目录，再上传。

```bash
install -d -m 0700 /root/xd-tls/shop.example.com
```

3. 上传完毕后，0.5.1 原生安装执行下方代码。工具检查证书与密钥是否配对、域名和到期时间，写入服务使用的证书目录。到“证书管理”刷新，并用下一节命令验证公网信任链。续期后重复导入，完成新的 HTTPS 握手检查。证书未自动续签。

```bash
cd /root/xd-tls/shop.example.com
chmod 600 privkey.pem
xingdun cert shop.example.com fullchain.pem privkey.pem
xingdun status
```

4. 默认只开启通用规则。确认业务后再按站点开启 WordPress、API、自适应 CC、Bot 或信誉策略。8 MiB 请求体上限、24 个业务并发槽位、协议限制在观察模式仍然有效。先验证媒体上传、编辑保存、登录和第三方回调。WebSocket 和压缩请求体等不兼容场景要先评估。

## 07　不改 DNS 先验收

以下在允许访问 WAF 的 **外部测试电脑** 运行。Windows PowerShell 可用 `curl.exe` 代替 `curl`。先看正常响应，再发本产品内置的自检标记。只对自己管理的测试域名执行。

```bash
curl --resolve shop.example.com:443:203.0.113.10 -sS -D - -o /dev/null https://shop.example.com/
curl --resolve shop.example.com:443:203.0.113.10 -sS -D - -o /dev/null -H 'X-Shield-Check: diagnostic' https://shop.example.com/
```

Windows 上将 `-o /dev/null` 换成 `-o NUL`。观察模式应正常回源，事件中出现“引擎自检”。仅把这个测试站切至“防护”，重复第二条应得到 403，事件的请求编号应和拒绝响应一致，正常访问仍然通过。随后回到观察模式继续业务测试。

用本机 hosts 临时将单个测试域名指向 WAF，核实首页、登录退出、发布、REST、上传、下单和支付回调。确认星盾显示真实客户端 IP，源站日志显示预期的网关出口。完成后恢复本机 hosts 记录。若所有访客都显示同一 IP，先解决上游代理问题，暂停基于 IP 的限流。

## 08　切换 DNS 和限制绕过

- 保存原 A、AAAA、别名及 TTL。提前降低 TTL 并等待原 TTL 过去。将一个站点的 A 记录指向 WAF 公网入口。检查 www、旧别名、备用端口和 AAAA。未配置 IPv6 入口时，不要留下直达源站的 AAAA。不要改邮件、管理或不相关的记录。
- 逐步向真实访客开放 WAF 的 80、443。通过不同网络检查解析、证书、可用性、错误率和延迟。DNS 缓存过渡期保留旧线路，确认新访问都经过星盾再收紧源站。
- 在源站外层防火墙按 **实际观察到的 WAF 出口** 限制网站端口，保留独立的 SSH、宝塔、证书续期及必要业务通道。共享同一源站 IP 和端口的其他网站未全部迁移时，不能对整机直接实施仅允许 WAF 访问的限制。保留控制台救援路径，先验证允许规则再收紧其他访问。
- 宝塔源站如需真实访客 IP，先确认 Nginx 启用了 [realip 模块](https://nginx.org/en/docs/http/ngx_http_realip_module.html)。备份站点配置，仅在对应 server 块内信任固定 WAF 出口。以下是 Nginx 配置，勿在终端直接执行。检查是否已有冲突的 real_ip_header。

```nginx
set_real_ip_from 203.0.113.11;
real_ip_header X-Real-IP;
```

在宝塔用配置检查功能，或在源站确认路径后执行以下命令。检查通过才重载。不要信任任意公网地址传来的真实 IP 头。逐站复查日志和管理登录，确认无影响后再处理下一批。

```bash
/www/server/nginx/sbin/nginx -t && /www/server/nginx/sbin/nginx -s reload
```

## 09　AI、情报和 WordPress 探针

**云端 AI** 只通过 HTTPS 调用，无需本地模型。用服务器上的私密编辑器修改 `/etc/xingdun-waf/service.env` 已有三项，保留管理令牌和其他配置。请按服务商文档核对兼容性。以下为 [DeepSeek 示例](https://api-docs.deepseek.com/)，第三行需换成自己的限额密钥。不要把密钥放到安装命令、GitHub 或截图里。

```text
SHIELD_AI_URL=https://api.deepseek.com/chat/completions
SHIELD_AI_MODEL=deepseek-flash
SHIELD_AI_KEY=替换为专用密钥
```

```bash
chmod 600 /etc/xingdun-waf/service.env
systemctl restart xingdun-waf
sleep 3
xingdun status
```

控制台 → AI 安全分析 → 接口设置 → 测试 API 连接。显示已配置只代表参数完整，测试成功后才表示可用。每次调用可能计费，仅发送统计汇总和固定分类，不自动改策略。

**威胁情报** 可在“威胁情报”点击更新。按需将 `SHIELD_FEEDS` 改为 1，重启后定期同步。先核对 [Spamhaus 使用条款](https://www.spamhaus.org/drop/terms/)。地区和 ASN 需另行配置有权使用的兼容数据库。未配置时不依赖相关策略。

**WordPress 选配** 从源码包提取 `xingdun/mu-plugins/shield.php`。在星盾扩展模块启用站点的 WordPress 选项，按“配对”说明把两个配置项写在源站 wp-config.php 加载 wp-settings.php 之前，将探针放到 `wp-content/mu-plugins/shield.php`。逐站单独配对，先备份。确认站点可以经 HTTPS 访问自己的 WAF 域名，检查心跳、管理员变更和告警。探针可能被已入侵的源站篡改。

## 10　旧机、备份和回退

0.5.0 原生试机安装包有主机名限制，不能直接用于新机器。已安装的主机先执行下方只读检查。旧机设 `SHIELD_TLS=1` 只会启用 8080 和 8443，单独改这个变量无法让 80 和 443 生效。旧机也没有新命令行工具。不要直接在现有目录覆盖程序。

```bash
python3 /root/xingdun.pyz --status
systemctl status xingdun-waf --no-pager
```

推荐先在空闲独立网关新装 0.5.1，按上述步骤对一个站点验证后逐批切换，保留旧机用于回退。新装会生成独立令牌，若更换令牌则 WordPress 需要重新配对。自动升级中心需要独立的签名发布源，本次一键安装不会设置该源。

**维护前备份** 先做云快照。下方命令会短暂停服，只在有维护窗口时执行。备份包含私钥和令牌，保存在 root 私有目录，完成后加密转存并演练恢复。systemd DynamicUser 数据路径可能是符号链接，因此从实际工作目录内打包。

```bash
(
set -e
umask 077
dest=$(mktemp -d /root/xingdun-backup.XXXXXXXX)
systemctl stop xingdun-waf
trap 'systemctl start xingdun-waf' EXIT
tar -C /var/lib/xingdun-waf -czf "$dest/state.tgz" .
tar -C / -czf "$dest/service.tgz" etc/xingdun-waf etc/systemd/system/xingdun-waf.service opt/xingdun-waf
if test -f /usr/local/sbin/xingdun; then cp -p /usr/local/sbin/xingdun "$dest/"; fi
echo "$dest"
)
```

**误拦** 先将受影响站点调回观察，按请求编号复核规则。**网关故障** 先确保旧源站干净、原证书有效并恢复必要的访问权限，再恢复原 DNS。若源站尚未清理，使用独立维护页。**停用服务** 仅在业务已迁走后运行 `systemctl disable --now xingdun-waf`，保留文件。恢复用 `systemctl enable --now xingdun-waf`。

## 11　常见故障速查

| 现象 | 下一步 |
| --- | --- |
| 下载 404、脚本摘要不符 | 停止执行，检查仓库版本、代理、网络和下载内容，使用与当前脚本匹配的官方命令。 |
| Go 下载或测试失败 | 查看工具链下载、proxy.golang.org、sum.golang.org 和依赖日志。检查 /var/tmp 空间、执行权限和内存，不要绕过校验。 |
| 检测到已有安装 | 先查服务日志、备份和版本，避免重复覆盖目录。 |
| 端口占用 | 用 ss 确认服务归属。已有 Nginx 时选另一台网关或仅安装后台。 |
| 本机 19280 无法访问 | 检查 SSH 转发窗口是否存活、服务器 9280 是否仅监听本机、SSH 是否允许转发。不要直接放开公网 9280。 |
| 网站握手失败或 421 | 核对站点完整域名、SNI、证书目录、权限、证书链和 DNS，不能只访问 IP。 |
| 502 或重复跳转 | 从 WAF 机器核对源站 IP、443、证书、站点地址和出口白名单，避免回源指回网关。 |
| 413、429 或 503 | 核对 8 MiB 正文上限、共享 IP 限流和 24 个业务并发槽位，先从单站观察排查。 |
| AI 连接测试失败 | 核对 HTTPS 完整路径、模型名、余额、API 密钥和出网，不影响常规网关检测。 |

```bash
systemctl status xingdun-waf --no-pager
journalctl -u xingdun-waf -n 60 --no-pager
ss -lntp | grep -E ':(80|443|8080|8443|9280)[[:space:]]'
```

运行日志可能含敏感信息。提交问题前先遮盖域名、IP、令牌和私有路径。
