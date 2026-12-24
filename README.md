# 星盾 WAF · 0.5.1

中文管理后台、HTTPS 反向代理、Coraza 和 OWASP CRS。支持多站点观察与拦截、自适应限流、Bot 检查、来源情报及可选的 WordPress 探针。AI 分析通过外部 API 按需调用。

## Linux 一键安装

在一台 **独立、空闲的 Linux x86_64 服务器** 上以 root 身份复制下方整行。适用于使用 systemd 的 Ubuntu 22.04 / 24.04 / 26.04 和 Debian 12 / 13。建议至少 2 核、4 GiB 内存，/var/tmp 所在分区至少 3 GiB 可用。首次本机编译需要访问 GitHub Raw、Go 下载站、模块代理及系统软件源。无需 Docker，无需本地大模型。

```bash
(set -e; f=$(mktemp); trap 'rm -f "$f"' EXIT; u=https://raw.githubusercontent.com/zeahaikeji-cpu/xingdun-waf/main/install.sh; if command -v curl >/dev/null; then curl -fsSL --retry 3 -o "$f" "$u"; else wget -O "$f" "$u"; fi; echo "ee3e609009d70a5a062b04f4489a859b805463836d33fb8be429b574657bc1db  $f" | sha256sum -c -; bash "$f")
```

命令固定本次脚本摘要。脚本检查环境，按需通过 apt 安装依赖，在临时低权限环境校验工具链和源码，运行 Go 测试、编译、配置 systemd 自启并检查服务。已安装或端口冲突时停止。脚本在新机上启用 TCP 80 和 443，管理 API 只监听 127.0.0.1:9280。不会自动修改 DNS、安全组、源站或覆盖已有安装。

**安装完成后** 在服务器运行 `xingdun status`。在自己电脑执行下方 SSH 命令，把账号、IP 和端口替换为实际值。保持窗口开启，浏览器访问 `http://127.0.0.1:19280/`。在私密环境查看服务器 `/etc/xingdun-waf/service.env` 中的 SHIELD_TOKEN，复制等号右侧的值登录。不要把令牌发到 GitHub。

```text
ssh -N -o ExitOnForwardFailure=yes -L 127.0.0.1:19280:127.0.0.1:9280 -p 22 admin@203.0.113.10
```

- [Linux 详细部署、证书、宝塔回源和故障排查](Linux.md)
- [完整源码包](xingdun-0.5.1-source.tar.gz) · [安装脚本](install.sh) · [校验值](SHA256SUMS)
- 下载上面三个文件到同一目录，运行 `sha256sum -c SHA256SUMS` 和 `tar -xzf xingdun-0.5.1-source.tar.gz`，源码位于 `xingdun/`。包含 Go、前端、探针、测试和第三方声明。包内的 REFERENCE.md 和 TESTS-0.5.0.md 是 0.5.0 参考资料。原生安装按此仓库根目录的 Linux.md 执行。

本版用于单机试运行。请先用自有测试域名验证。启动服务不会自动接管任何网站，也不会清理已经存在的后门。未进行第三方安全审计或商业产品对测。
