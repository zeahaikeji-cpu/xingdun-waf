#!/usr/bin/env bash
# Xingdun WAF. Source installation; no prebuilt executable and no credentials in this file.
set -Eeuo pipefail
umask 077
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
version=0.5.1
repo='zeahaikeji-cpu/xingdun-waf'
digest='4fc947eddfbd898cceb7c1d44599a1148b7187d81aabceb8cce4f2d47d387925'
die() { printf '停止安装：%s\n' "$*" >&2; exit 1; }
case "${1:-}" in
  -h|--help) echo 'sudo bash install.sh [--admin-only | --check]'; exit 0 ;;
  --admin-only) tls=0 ;;
  --check|'') tls=1 ;;
  *) die "未知参数，支持 --admin-only 或 --check" ;;
esac
[[ $# -le 1 ]] || die "参数过多"
[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] || die "仅支持 Linux x86_64"
[[ $EUID == 0 ]] || die "请使用 sudo bash install.sh"
[[ -d /run/systemd/system && -r /etc/os-release ]] || die "需要 systemd"
. /etc/os-release
case "$ID:$VERSION_ID" in
  ubuntu:22.04|ubuntu:24.04|ubuntu:26.04|debian:12|debian:13) ;;
  *) die "适用于 Ubuntu 22.04/24.04/26.04 或 Debian 12/13，均需 systemd" ;;
esac
app=/opt/xingdun-waf
conf=/etc/xingdun-waf
state=/var/lib/xingdun-waf
unit=/etc/systemd/system/xingdun-waf.service
cli=/usr/local/sbin/xingdun
for p in "$app" "$conf" "$state" /var/lib/private/xingdun-waf "$unit" "$cli"; do
  [[ ! -e "$p" && ! -L "$p" ]] || die "检测到 $p ，不会覆盖。已有服务请执行 systemctl status xingdun-waf"
done
[[ $(systemctl show -p LoadState --value xingdun-waf.service 2>/dev/null) == not-found ]] || die "已有服务或 systemd 不可用"
if getent passwd xingdun-waf >/dev/null || getent group xingdun-waf >/dev/null; then die '存在同名用户或组'; fi
[[ "$digest" =~ ^[0-9a-f]{64}$ && "$repo" =~ ^[A-Za-z0-9_.-]+/xingdun-waf$ ]] || die '安装包摘要设置错误'
[[ $(df -Pk /var/tmp | awk 'END {print $4}') -ge 3145728 ]] || die "/var/tmp 所在分区请留出至少 3 GiB"
command -v systemd-run >/dev/null || die '缺少 systemd-run'
missing=()
command -v tar >/dev/null || missing+=(tar)
command -v gzip >/dev/null || missing+=(gzip)
command -v python3 >/dev/null || missing+=(python3)
command -v ss >/dev/null || missing+=(iproute2)
command -v openssl >/dev/null || missing+=(openssl)
[[ -r /etc/ssl/certs/ca-certificates.crt ]] || missing+=(ca-certificates)
if ! command -v curl >/dev/null && ! command -v wget >/dev/null; then missing+=(curl); fi
if (( ${#missing[@]} )); then
  echo "缺少依赖：${missing[*]}"
  [[ "${1:-}" != --check ]] || die '预检不安装软件'
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends --no-remove "${missing[@]}"
fi
ports=(9280)
if (( tls )); then ports+=(80 443); fi
for port in "${ports[@]}"; do
  used=$(ss -H -lnt "sport = :$port")
  [[ -z "$used" ]] || die "TCP $port 已占用，未停止任何服务。可在独立机安装，或选择 --admin-only"
done
echo "星盾 WAF $version | $PRETTY_NAME | 主机 $(hostname) | 端口 ${ports[*]}"
if [[ "${1:-}" == --check ]]; then echo '环境预检通过，未写入配置'; exit 0; fi
tmp=$(mktemp -d /tmp/xingdun.XXXXXXXX)
started=0
cleanup() {
  rc=$?
  if [[ "$rc" != 0 && "$started" == 1 ]]; then
    systemctl disable --now xingdun-waf.service >/dev/null 2>&1 || true
    echo '启动未通过，已尝试停止本次新服务。请检查 journalctl -u xingdun-waf -n 60 --no-pager' >&2
  fi
  rm -f -- "$tmp/waf"
  rmdir -- "$tmp" 2>/dev/null || true
}
trap cleanup EXIT
echo '在临时非特权环境中校验源码和 Go 编译器，首次构建可能需要数分钟…'
systemd-run --quiet --pipe --wait --collect -p DynamicUser=yes -p PrivateTmp=yes -p ProtectHome=yes -p NoNewPrivileges=yes /bin/bash -s -- "$repo" "$version" "$digest" >"$tmp/waf" <<'BUILD'
set -euo pipefail
exec 3>&1
exec 1>&2
umask 077
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/var/tmp/xd-build
mkdir -m 700 "$HOME"
cd "$HOME"
fetch() {
  if command -v curl >/dev/null; then
    curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 20 --max-time 900 --retry 3 -o "$2" "$1"
  else
    wget --https-only --timeout=60 --tries=3 -O "$2" "$1"
  fi
}
fetch "https://raw.githubusercontent.com/$1/main/xingdun-$2-source.tar.gz" source.tgz
printf '%s  source.tgz\n' "$3" | sha256sum -c -
tar -xzf source.tgz
fetch https://go.dev/dl/go1.27.5.linux-amd64.tar.gz go.tgz
echo '174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91  go.tgz' | sha256sum -c -
tar -xzf go.tgz
export PATH="$HOME/go/bin:$PATH" GOTOOLCHAIN=local CGO_ENABLED=0
export GOPATH="$HOME/gopath" GOCACHE="$HOME/cache" GOTELEMETRY=off
export GOMAXPROCS=2 TMPDIR="$HOME"
cd xingdun
go version
go mod download
go mod verify
go test -count=1 ./...
go vet ./...
go build -trimpath -o "$HOME/waf" .
go mod verify
cat "$HOME/waf" >&3
BUILD
python3 - "$tmp/waf" <<'ELF'
import sys
with open(sys.argv[1],'rb') as f: header=f.read(20)
if header[:6]!=b'\x7fELF\x02\x01' or header[18:20]!=b'\x3e\x00':
    sys.exit("未生成有效的 Linux x86_64 程序，安装中止")
ELF
sha256sum "$tmp/waf"
# Never replace existing configurations, units or data.
mkdir -m 0755 "$app"
mkdir -m 0700 "$conf"
install -m 0755 "$tmp/waf" "$app/xingdun"
python3 - "$tls" <<'PY'
import sys,secrets,os
with open('/etc/xingdun-waf/service.env','x') as f:
    os.fchmod(f.fileno(),0o600)
    f.write('SHIELD_TOKEN='+secrets.token_hex(32)+'\n')
    f.write('SHIELD_TLS='+sys.argv[1]+'\nSHIELD_PUBLIC_PORTS=1\nSHIELD_CONTAINER=0\n')
    f.write('SHIELD_AI_URL=\nSHIELD_AI_MODEL=\nSHIELD_AI_KEY=\nSHIELD_FEEDS=0\nSHIELD_AUTO_RULES=0\n')
PY
set -C
cat > "$unit" <<'UNIT'
[Unit]
Description=Xingdun WAF gateway
After=network.target
StartLimitIntervalSec=120
StartLimitBurst=3

[Service]
Type=simple
User=xingdun-waf
DynamicUser=yes
StateDirectory=xingdun-waf
StateDirectoryMode=0700
WorkingDirectory=/var/lib/xingdun-waf
EnvironmentFile=/etc/xingdun-waf/service.env
ExecStart=/opt/xingdun-waf/xingdun supervise
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
UMask=0077
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectControlGroups=yes
ProtectKernelModules=yes
RestrictSUIDSGID=yes
RestrictRealtime=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
LimitNOFILE=16384
TasksMax=256
Restart=on-failure
RestartSec=5s
TimeoutStopSec=15s

[Install]
WantedBy=multi-user.target
UNIT
chmod 0644 "$unit"
[[ -d /usr/local/sbin ]] || install -d -m 0755 /usr/local/sbin
cat > "$cli" <<'MANAGER'
#!/usr/bin/python3 -I
"""Root-only operator console. Never output a token."""
import os, sys, http.client, json, socket, re, ssl, stat, secrets, subprocess, contextlib
from pathlib import Path
ROOT=Path('/var/lib/xingdun-waf')
ENV=Path('/etc/xingdun-waf/service.env')
def need(condition,msg):
    if not condition:
        raise RuntimeError(msg)
def request(path, token=None):
    with contextlib.closing(http.client.HTTPConnection("127.0.0.1",9280,timeout=4)) as conn:
        conn.request("GET",path,headers={'Authorization':'Bearer '+token} if token else {})
        response=conn.getresponse()
        return response.status,response.read(16<<20)
def status():
    subprocess.run(["systemctl","is-active","--quiet","xingdun-waf.service"],check=True)
    cfg=dict(line.strip().split('=',1) for line in ENV.read_text().splitlines() if '=' in line and not line.startswith('#'))
    need(request('/api/advanced')[0]==401,'管理鉴权异常')
    code,body=request('/api/advanced',cfg['SHIELD_TOKEN'])
    need(code==200,'管理 API 未就绪或令牌不匹配')
    info=json.loads(body)
    code,body=request('/api/state',cfg['SHIELD_TOKEN'])
    need(code==200,'读取状态失败')
    state=json.loads(body)
    tls=cfg.get('SHIELD_TLS')=='1'
    need(state["TLS"]==tls and info['Release']['Supervised'],'配置和运行状态不符')
    ports=[80,443] if cfg.get('SHIELD_PUBLIC_PORTS')=='1' else [8080,8443]
    if tls:
        for port in ports:
            with socket.create_connection(('127.0.0.1',port),timeout=3):
                pass
    print('星盾 WAF',info['Release']['Version'],'| 管理 API 鉴权 OK | 127.0.0.1:9280')
    print('站点数',len(state['Config']['Sites']),'| 入口',ports if tls else '未开启','| AI 配置',info['AI']['Ready'])
def cert(host,chain,key):
    need(len(host)<=253 and re.fullmatch(r'(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}',host),'请填写完整的小写域名')
    for p in (chain,key):
        need(Path(p).is_file() and Path(p).stat().st_size < 1048576,'文件不存在或过大')
    keymode=Path(key).stat().st_mode
    need(not keymode & 0o077,'请先将源私钥文件权限改为 600')
    ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(chain,key,password=b'')
    # Some OpenSSL versions exit after -checkend without running -checkhost.
    dates=subprocess.run(['openssl','x509','-in',chain,'-noout','-dates'],capture_output=True,text=True,check=True)
    validity=dict(line.split('=',1) for line in dates.stdout.splitlines())
    import time
    need(ssl.cert_time_to_seconds(validity['notBefore'])<=time.time()<=ssl.cert_time_to_seconds(validity['notAfter']),'叶证书尚未生效或已过期')
    checked=subprocess.run(['openssl','x509','-in',chain,'-noout','-checkhost',host],capture_output=True,text=True)
    need(checked.returncode==0 and 'does match certificate' in checked.stdout,'证书域名不匹配或格式错误')
    contents=[Path(p).read_bytes() for p in (chain,key)]
    os.chdir(ROOT)
    owner=os.stat('.')
    need(owner.st_uid!=0,'请先启动受管服务并检查状态目录权限')
    os.setgroups([])
    os.setgid(owner.st_gid)
    os.setuid(owner.st_uid)
    os.umask(0o077)
    for name in ('certs',host):
        Path(name).mkdir(mode=0o700,exist_ok=True)
        d=os.open(name,os.O_DIRECTORY|os.O_NOFOLLOW)
        os.fchdir(d)
        os.close(d)
        need(os.stat('.').st_uid==os.getuid() and not stat.S_IMODE(os.stat('.').st_mode)&0o077,'请检查证书目录归属和权限')
    for name,buf in zip(('fullchain.pem','privkey.pem'),contents):
        # Stay relative to the already opened directory under /var/lib/private.
        tmp='.new-'+secrets.token_hex(16)
        with open(tmp,'xb') as f:
            f.write(buf)
        os.replace(tmp,name)
    print('证书已写入',host,'，请从外网验证完整证书链。')
if __name__=='__main__':
    try:
        need(os.geteuid()==0,'请用 sudo xingdun 或 root 运行')
        if sys.argv[1:]==['status']:
            status()
        elif sys.argv[1:2]==['cert'] and len(sys.argv)==5:
            cert(*sys.argv[2:])
        else:
            sys.exit('用法：xingdun status | xingdun cert 域名 证书链文件 私钥文件')
    except Exception as e:
        sys.exit('检查失败：'+str(e))
MANAGER
chmod 0755 "$cli"
set +C
systemctl daemon-reload
started=1
systemctl start xingdun-waf.service
ok=0
for i in {1..45}; do
  if "$cli" status >/dev/null 2>&1; then ok=1; break; fi
  sleep 1
done
(( ok )) || die "管理 API 或网站端口未就绪"
systemctl enable xingdun-waf.service
"$cli" status
echo '安装成功。管理令牌仅保存在 /etc/xingdun-waf/service.env，请勿分享。'
echo '请在自己电脑运行（替换账号、端口和公网地址）：'
echo 'ssh -N -o ExitOnForwardFailure=yes -L 127.0.0.1:19280:127.0.0.1:9280 -p 22 admin@WAF公网地址'
echo '浏览器打开 http://127.0.0.1:19280/ 。请先添加站点、部署证书并测试，再切换 DNS。'
