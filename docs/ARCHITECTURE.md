# 架构与开发文档

本文面向维护者，记录 MTUN-XD 的内部结构、路由与构建发布机制。
普通用户只需要看 [README](../README.md)。

---

## 产品架构

### 整体工作流程

```text
MTUN-XD · 墨枢云境
├── 控制面板
├── 配置工具
│   ├── 配置生成 → mihomo-apply → 配置校验 → 写盘 / 热载
│   └── 订阅拉取 → mihomo-sub → DoH 逐跳校验 → WAN 直连 → 导入节点
└── 维护中心
                │
          Mihomo Core
                │
     OpenWrt / iStoreOS
```

### 访问与数据流

```text
安装：
install.sh
    └── GitHub Release
          ├── Mihomo Core
          └── MetaCubeXD
                └── /etc/mihomo/

访问：
浏览器
    └── uhttpd :80
          ├── /luci/       → LuCI 页面
          └── /ui          → Mihomo Web 面板
              /version     → Mihomo API
                            └── 127.0.0.1:9090
                                （expose 同源反向代理）

配置：
配置工具
    └── /cgi-bin/mihomo-apply
          ├── 写入临时配置
          ├── mihomo -t 校验
          ├── 原子替换 config.yaml
          └── 热载入 / 重启

机场订阅（一次性）：
配置工具
    └── /cgi-bin/mihomo-sub（默认直连；可显式经现有 TUN 分流，无自动降级）
          ├── 可信 DoH 逐跳校验，结果集全过 ip_bad
          ├── curl --resolve 固定真实 IP --interface <WAN>
          ├── 解析不可信即终止（fail-closed）
          ├── 原文交给现有解析器
          └── 只导入节点；不保存链接，不自动更新
```

配置工具入口：

```text
LuCI「配置工具」页 → iframe（noframe=1 + #tool=，Referer /cgi-bin/luci/）→ 可信入口
LuCI 页面探活      → fetch(base + '?noframe=1')（同源 /cgi-bin/luci/ Referer）→ 放行
面板左下角绿点      → Referer /ui/ + panel_entry=1 + 入口 cookie + 面板密码 → 可信入口
其他任何 /ui/config* → HAProxy 返回 HTTP 403（直开、#tool、直取资源、路径/编码变体；页面门禁兜底）
```

入口判定用 Referer 的 `scheme://host` 与请求 `Host` 做严格同源比较（大小写不敏感；Host 带端口时按带端口比较），不使用子串匹配。LuCI 的 iframe 与探活请求都带 `noframe=1`。页面探路失败或非 mihomo 的 HTTP 页面保持关闭（fail-closed），仅 `file://` 本地预览放行。

### 机场订阅一次性拉取

「机场订阅」是配置工具里的手动入口，不托管订阅、不写订阅地址，也不做定时更新。拉取到的原文直接交给现有解析器（Clash / Meta、SIP008、sing-box、JSON 链接数组、Outline 等），只把节点并入当前配置。

默认走直连通道：前端固定发 `route=direct`，失败即终止、不改道；用户勾选「经 TUN 拉取」时才改发 `route=proxy`，交由现有 TUN / 分流接管。两条通道共用同一套解析与地址校验：

```text
direct（默认通道）
        可信 DoH 逐跳解析：追到最终 A/AAAA（优先 A，A 无记录时回退 AAAA）
        每跳独立校验，最多 8 跳，带循环检测
        结果集全部通过 ip_bad；任一条内网地址即整次拒绝
        curl --resolve <host>:<port>:<真实 IP> --interface <WAN>
        ｜
        └─ 2xx 且正文非空：交给解析器导入

失败（解析不可信 / 非 2xx / 超时 / 空正文 / 返回网页）
        ｜
        └─ 直接报错，不尝试本机 mihomo，也不改走 TUN

proxy（用户显式勾选「经 TUN 拉取」）
        同一套 DoH 解析与 ip_bad / ssrf 校验
        连接交给现有 TUN / 分流，不下发 --interface、也不下发 --resolve
        无 TUN 网卡：409 proxy-unavailable，不回退直连
```

约束：

- 解析失败一律 fail-closed：解析不到最终地址或结果不可信返回 `502 dns-fail`；结果集含内网地址返回 `400 ssrf`。不降级到系统解析，也不用单条记录凑数。
- 订阅目标按 `A → AAAA` 顺序解析：优先 IPv4；A 返回合法 NODATA 时回退 AAAA，兼容 IPv6 单栈订阅源；两族都没有可用记录才返回 `502 dns-fail`。直连仍用 `--resolve` 钉住所选地址（IPv6 以 `[地址]` 形式下发）；经 TUN 通道仍按既有边界不锁定最终连接目标。地址安全拒绝（4）在任一族出现即立即终止，不查询另一族、不降级到系统解析。
- 地址检查以 `ip_bad` 为准（回环、内网、链路本地、保留段）；测试夹具用 `MIHOMO_SUB_ALLOW_LOOPBACK=1` 单独放行 `127.0.0.1` / `::1`，不受 `ip_bad` 影响。
- DoH 端点由 `MIHOMO_SUB_DOH` 配置，逗号分隔按序尝试，默认先 `https://223.5.5.5/resolve`（AliDNS）后 `https://120.53.53.53/dns-query`（DNSPod）（均为字面 IP：TUN / fake-ip 环境会把端点域名一并劫持成假地址，字面 IP 不经过系统解析）。整条 CNAME 链在同一端点内完成，换端点只重跑整链、不跨端点拼接记录；地址安全拒绝与合法 NODATA 立即终止，只有传输或解析失败才换下一个端点。端点必须是公网 HTTPS DoH JSON 接口：回环与内网端点被 `doh_ep_pin` 拒绝，TLS 信任只来自系统 CA（不传 `-k` / `--cacert`，清空 `CURL_CA_BUNDLE`）；端点连接目标同样由 `--resolve` 固定（域名端点先解析一次取 IPv4，字面 IP 端点直接固定该 IP），订阅域名始终不进系统解析器。两个默认端点分属 AliDNS 与 DNSPod，是跨厂商兜底；DNSPod 的 IP 版 DoH 官方自 2024-09-29 起不再公开提供（无 SLA、随时可能下线，公告同时写明「暂时不会下线」），实测仍正常响应，因此只放在备用位、订阅域名仅在首选端点失败时才向它披露。要换厂商、收成单端点或改用官方承诺的 `https://doh.pub/dns-query`，改 `MIHOMO_SUB_DOH` 即可。
- 直连通道（默认）：`?route=direct`，或查询串缺省 / 取值非法；连接从 WAN 出去并绑定该接口。WAN 接口缺失或绑定失败返回 `409 direct-unavailable`，回环目标不受此限。
- 代理通道（显式开启）：`?route=proxy`，对应前端「经 TUN 拉取」。仅在检测到 tun / utun / Meta / mihomo 网卡时可用，否则在 URL 解析前返回 `409 proxy-unavailable`；检测到后交由现有 TUN / 分流接管，不下发 `--interface`、也不下发 `--resolve`。该通道下 DoH 结果只用于 `ip_bad` / `ssrf` 预检，**不锁定最终连接目标**（TUN 侧按域名自行解析）；这是复用本机现有分流的既定设计边界，**不是缺陷**。需要最终连接 IP 严格等于 DoH 校验结果时，使用直连通道。`?route=tun` 作为旧参数保留停用语义：鉴权后、URL 解析前返回 `409 proxy-disabled`。
- uhttpd 不把自定义 `X-Sub-Route` 请求头传进 CGI，路由经查询串传递，缺省或非法取值一律按 `direct` 处理。响应头 `X-Sub-Route` 回显实际通道（`direct` / `proxy`）。
- 前端只发一次请求，单次超时 75 秒；CGI 连接超时 6 秒、总超时 25 秒，正文上限 4 MiB。
- CGI 必须对 uhttpd 运行用户可执行，权限固定为 `755`；`644` / `744` 会让探测拿到 403，表现为「无法访问订阅拉取接口」。
- 上游 403、返回 HTML 页面、超时、空正文、超过 4 MiB 等分别映射为明确错误；不会把网页当订阅导入。
- 临时文件只清理超过 5 分钟的旧文件，避免误删并发请求；正常结束由 trap 清理。
- 订阅接口鉴权使用 `config.yaml` 的 `secret`（面板密码）；写盘 / 导出 / revision 同样只接受面板密码。

## 文件布局

路由器端采用模块化目录结构：

```text
/
├── usr/
│   ├── sbin/
│   │   └── mtun-xd
│   │
│   ├── share/
│   │   └── mtun-xd/
│   │       ├── mihomo-kwrt-nginx.sh
│   │       └── mihomo-haproxy.sh
│   │
│   └── lib/lua/luci/i18n/
│       ├── luci-app-mtun-xd.zh-cn.lmo
│       └── luci-app-mtun-xd.zh-tw.lmo
│
├── etc/
│   ├── init.d/
│   │   ├── mihomo
│   │   └── mtun-xd-selfcheck
│   │
│   ├── mihomo/
│   │   ├── config.yaml
│   │   ├── mihomo
│   │   ├── ui/
│   │   └── rules/
│   │
│   └── mihomo-toolpass
│
└── www/
    ├── cgi-bin/
    │   ├── mihomo-apply
    │   └── mihomo-sub
    │
    └── luci-static/
        └── resources/
            ├── mtun-xd/
            │   └── common.js
            │
            └── view/
                └── mtun-xd/
                    ├── panel.js
                    ├── generator.js
                    └── upgrade.js
```

### 目录职责

| 路径 / 文件 | 用途 |
| --- | --- |
| `/usr/sbin/mtun-xd` | 主控制脚本 |
| `/usr/share/mtun-xd/` | 80 端口适配脚本 |
| `/etc/init.d/mihomo` | procd 核心服务 |
| `/etc/init.d/mtun-xd-selfcheck` | 开机自检 |
| `/etc/mihomo/config.yaml` | Mihomo 运行配置 |
| `/etc/mihomo/mihomo` | 核心二进制 |
| `/etc/mihomo/ui/` | Web 面板及配置工具 |
| `/etc/mihomo/rules/` | 规则集存储 |
| `/etc/mihomo-toolpass` | 配置工具访问密码 |
| `/www/cgi-bin/mihomo-apply` | 配置载入与写盘入口 |
| `/www/cgi-bin/mihomo-sub` | 机场订阅一次性拉取入口（软链到 `/etc/mihomo/ui/config/mihomo-sub`） |
| `/etc/mihomo/ui/config/subscription.js` | 订阅默认直连、可显式经 TUN 拉取、错误提示与导入 |
| `common.js` | 三个 LuCI 页面的共用组件 |

## 80 端口与同源访问

为了简化面板和配置工具的访问，MTUN-XD 通过同源反向代理，将 Mihomo Web 面板及 API 统一挂载到 80 端口。

适配方式**按实际能力检测决定，不看固件版本号**（版本只作兼容性参考）：

| 环境情况 | 适配方式 |
| --- | --- |
| uhttpd 支持原始流代理（`Proxy raw stream`） | 直接用 uhttpd 的 `proxy_prefix` |
| 80 被 nginx 占用 | `mihomo-kwrt-nginx.sh` 生成 locations |
| uhttpd 不支持且 80 空闲/外部 HAProxy 在其他端口 | `mihomo-haproxy.sh` 启动独立 HAProxy 实例（自有 cfg / PID / init）接管 80；已有外部 HAProxy 时共存，不覆盖其配置 |
| 以上都不可用 | 明确提示直连 `:9090`，不会误报「已挂载」 |

已知固件差异：

| 固件 | 实际情况 |
| --- | --- |
| iStoreOS 24.10.7 | uhttpd 没有原始流代理，需要 HAProxy 回退 |
| iStoreOS 24.10.8 | 恢复原生 `Proxy raw stream`，会自动从 HAProxy 迁回 |
| iStoreOS 25.12 | 原生能力可用 |

开机 0–40 秒 `/ui` 可能返回 503：`mihomo` 开机 5 分钟内先等 40 秒才启动内核，这段时间 HAProxy 已在 80 上监听但后端未应答，属设计使然，内核起来后自动恢复。`setup` 挂载 80 前会先等内核 API 真应答（开机窗口内最多 100 秒），避免 HAProxy 健康检查拿到 503 后误回滚。

HAProxy 健康检查同时探测 `/`、`/ui/`、`/version`：`/ui/` 必须返回 2xx，`/version` 必须返回 200 或 401；`/` 接受 2xx/3xx，也接受 401/403（uhttpd/LuCI 已应答但根路径要求认证或禁止直开目录），不因此回滚已生效的面板分流。`/` 返回 404/5xx 或无响应、`/ui/` 非 2xx、`/version` 非 200/401 时仍判定失败并回滚。

适配脚本：

```text
/usr/share/mtun-xd/
├── mihomo-kwrt-nginx.sh
└── mihomo-haproxy.sh
```

## 仓库结构

```text
MTUN-XD/
├── package/                 套件软件包
├── control/                 软件包控制文件
├── build.py                 构建脚本
├── install.sh               安装 / 修复 / 升级入口
├── generator/               配置生成器源码
├── tests/
│   ├── test_package.py      打包与安装脚本自检
│   ├── test_release_baseline.py 发布基线与历史对账离线回归
│   └── test_p1e_c4_tls.sh   证书 / 回环 / 抓包证据
├── deploy/
│   ├── mihomo-haproxy.sh    80 口 HAProxy 适配
│   ├── mihomo-kwrt-nginx.sh 80 口 nginx 适配
│   └── lib/mtun-lock.sh     共享锁唯一源码（构建期注入，不随包安装）
├── tools/
│   ├── check-test-env.sh    本机测试环境自检
│   ├── check-release-baseline.py 发布基线快照、历史对账与当前制品校验（verify-current）
│   ├── sync-lock.py         锁实现注入 / 漂移检查
│   └── uninstall-check.sh   路由器卸载回归体检
└── dist/                    CI 构建产物（勿手工修改）
```

开发/测试源文件归属：

```text
deploy/lib/mtun-lock.sh   只作为安装器 / CLI 的注入源，不安装、不写入路由器
tools/*                   本地开发与验证工具，不进入 apk/ipk
tests/*                   测试夹具，不进入 apk/ipk
```

因此 `uninstall_all` 不需要为这些文件增加清理项；`tests/test_package.py`
会断言安装包中不出现 `tools/`、`tests/`、`deploy/` 或 `mtun-lock.sh`。
运行时的配置工具样式仍在 `/etc/mihomo/ui/config/style.css`，随
`$UI` 目录由卸载流程删除；LuCI 样式类仍在随包的 `common.js` 中。

版本号唯一来源：

```text
generator/app/state.js
```

对应字段：

```js
APP_VERSION
```

`APP_VERSION` 采用 SemVer 并带 `v` 前缀（如 `v1.0.0`，预发布如 `v1.1.0-beta.1`），是 **MTUN-XD 套件与配置工具共用的唯一版本号**；配置工具不再单独设版本。`PKG_VERSION`、包版本、`dist/latest.txt` 去掉 `v` 后必须一致，GitHub tag 为 `vX.Y.Z`、Release 标题为 `MTUN-XD vX.Y.Z`。正式版本号不带日期，构建日期与提交 SHA 单独记录；当前仅保留 SemVer tag，已发布 tag 永不覆盖。

## 构建与测试

构建 APK 与 IPK：

```sh
python build.py
```

仅构建 IPK：

```sh
python build.py ipk
```

仅构建 APK：

```sh
python build.py apk
```

说明：APK 构建需要 `apk-tools-static` 环境。

执行完整构建与自检（发版门禁用 `--strict`，任何 `SKIP` 直接失败；通过以完整全部项、退出码 0 且 0 SKIP 为准）：

```sh
python tests/test_package.py --strict
```

仅检查现有软件包：

```sh
python tests/test_package.py --no-build
```

执行配置生成器单元测试：

```sh
cd generator && bun test tests/unit
```

发布基线、历史对账与 `verify-current` 的离线回归（不访问真实 GitHub）：

```sh
python tests/test_release_baseline.py
```

服务端（shell）套件及 §2 B 类 Linux / CI 必跑的运行环境要求：

| 套件 | 可跑环境 | 说明 |
| --- | --- | --- |
| `tests/test_p1_doh_validate.sh`、`tests/test_b1_fixes.sh`、`tests/test_core_rollback.sh` | Linux / Git Bash | 只依赖 POSIX sh 与核心工具 |
| `tests/test_p1e_c4_tls.sh` | Linux / OpenWrt | 证书夹具用 `openssl`，P1-6 抓包段需 root 与 `tcpdump` |
| `generator/tests/cgi/subscription.test.sh` | Linux | 起本地 HTTP 夹具，需 POSIX `python3`（不接受 Microsoft Store 占位程序） |

上述 `subscription.test.sh`、`core_rollback`、`core_alive`、`b1_fixes`、`p1e_c4_tls` 与 `test_p1_doh_validate.sh`（以及 rootfs 两条 Docker 命令）属于手册 §2 的 **B 类 Linux / CI 必跑**：全部由 `ci.yml` / `release.yml` 的 `test` job 在 `ubuntu-latest` 强制执行，**CI 未全过一律禁止发版**。本地仅在 Linux / WSL（含真实 `python3` 与所需工具）或有 Docker 的环境执行；**原生 Windows Git Bash 不作本地必跑**——实测 `subscription.test.sh` 与 `test_p1e_c4_tls.sh` 会因 WindowsApps `python3` 占位 stub 启动失败（`core_rollback`、`core_alive`、`b1_fixes` 在 Git Bash 可 exit 0，但不改变 B 类归属）。本地未执行时记录「B 类 Linux 套件未在本地执行，以 CI test 通过为准」，不得写成已通过，也不得用手工临时 `python3` shim 拼凑结果代替正式 CI。

## 自动化发布

完整执行步骤、命令、失败处理与发布记录以 `docs/RELEASE-CHECKLIST.md` 为唯一权威手册；本节只说明架构。推送 source release commit 至 `main` 后，`.github/workflows/release.yml` 执行：

```text
push main（source release commit；本地不带 dist/）
   │
   ▼
prepare 查版本 / 防本地抢跑 / LOCKED 与 force 边界 / HEAD 与已有 tag 前置校验（含非 dist 源码树一致性；
        LOCKED 但 DIST 不一致时 force=false/true 均在 prepare 失败）
   │
   ▼
test：bun + kit 冒烟（独立临时 OUT + trap 清理）+ worker + shell/前端/core 回归 + rootfs DoH + YAML/copy/docs +
      sync-lock + test-env + compat/apply-revision/apply-net + 发布状态机/基线对账回归 +
      打包自检（--strict，0 SKIP）+ 工作区洁净
   │
   ▼
build-ipk ∥ build-apk（artifacts）
   │
   ▼
published_check（tag 存在时核对 Release 核心包；半发布仅 force=true 可补缺）
   │
   ▼
publish：
  本地生成 kit（KIT_NO_PUBLISH=1，唯一 KIT_OUT）→ build.py kit → build.py dist
    → dist 自洽硬闸门（latest / index 包链接 / SHA256SUMS / install.sh / generator.sh）
    → check-kit-dist（本地提交前闸门，此时线上零改动）
    → 采集发布前线上基线（genkit 上传前硬门禁）→ 保存发布前基线 artifact（if: always()）
    → 上传同一批 kit 字节到 genkit（KIT_PUBLISH_FROM_OUT=1，不重打包）→ check-kit-sync（dist ↔ genkit）
    → bot 提交 dist: vX.Y.Z（与 source release commit 分开的第二次提交，提交只含 dist/）
    → build.py release（先前记录运行前 tag 状态/commit；正常新发 tag 指向 bot dist commit，已有 Release 只补缺失附件）
    → 制品一致性对账（所有发布：正文 sha / 附件列表 / 核心包 digest / tag 指向，verify-current）
    → CF 线上对账（无条件）→ CF ↔ genkit --remote 终验 → Telegram
   │
   ▼
发布后：git pull --ff-only 同步 bot dist 提交 → dist/Release/CF/旧版本验收
```

发布规则：

- 版本号以 `APP_VERSION` 为唯一来源。
- 版本号遵循 SemVer；预发布按 `alpha < beta < rc < 正式版` 排序。
- 套件与配置工具共用一个版本，`mtun-xd status` 只显示 `MTUN-XD` 一行版本。
- **source release commit 与 CI bot 的 `dist: vX.Y.Z` 提交是两次提交**：本地 release commit 不带 dist；只有完整闸门通过后，release workflow 才提交 dist。
- **`dist/` 只能由 release workflow 在完整闸门通过后提交**。本地不得手改 dist，也不得只跑 `build.py kit` 留下半更新 `dist/index.html` / `SHA256SUMS`；本地 kit 构建只允许写临时 OUT 做验证。
- 发布前用 `tools/check-release-baseline.py snapshot` 把远端 tags、上一版 Release 六字段（`tag_name` / `published_at` / `draft` / `prerelease` / `body_sha256` / `assets`）与 main 的 `dist/latest.txt` / `SHA256SUMS` 写入 `/tmp` 基线 JSON（纯 Python 3 标准库 + git，不依赖 `gh`，不进仓库）；发布后用同脚本 `verify` 自动核对历史 tag 零变动、上一版 Release 六字段零变动、main `latest.txt == vX.Y.Z`、基线版本保留包仍在且哈希不变（未版本化 kit 不参与旧包保留比对，更早回滚版本允许轮换；成功打印「✔ 历史 tag、上一版 Release 与保留 dist 包对账通过」并 exit 0，失败打印 `✘` 并 exit 1）。
- 基线 JSON 绑定脚本身份 `tool_sha256`；`verify` 读取远端数据前先核对脚本身份，缺字段或不一致即拒绝（脚本在快照与对账间被改动，需用当前脚本重新 `snapshot`）。本地 `verify` 只负责历史完整性；所有发布由 CI `publish` 的 `制品一致性对账` 步骤 `verify-current`（tag 解引用与 expected SHA、Release 存在且 `tag_name` 相符、draft 为 false、prerelease 与版本后缀匹配（正式版 false，不传 `--allow-prerelease`；`-alpha.N` / `-beta.N` / `-rc.N` 预发布 true，须显式带 `--allow-prerelease`，CI 按 `VERSION` 是否含 `-` 自动传 `PRE_ARGS`）、两核心包 digest，digest 为空则下载实算）对账当前制品；完整验收须同时看到 CI 制品对账、CF 对账与 `--remote` 终验通过。
- 本地提交前闸门（dist 自洽、check-kit-dist）、CI `采集发布前线上基线` / `保存发布前基线 artifact` 及之前步骤任一失败时线上零改动（窗口 A）；进入 genkit 上传步骤后失败（含上传命令本身报错/超时导致部分变更或新旧混杂，或随后 `同源闸门（dist ↔ genkit）` 失败、dist 提交 / Release / 制品一致性对账 / CF / `--remote` 未完成）一律属窗口 B，须停止回报并按手册 §6.1 四行恢复矩阵处理：窗口 B 仅在本次 CI run 的 `pre-upload-state-<run_id>-<run_attempt>` artifact `complete=true` 且事后只读复测与 artifact 逐项一致、当前实时远端 main SHA 仍等于基线 `main_dist.commit_sha` 时才可按窗口 A 入口处理（原始失败窗口仍记 B）；本地 `pre-upload-state.json` 仅供 §8 记录。`DIST != v$VERSION` 且无 tag/Release 的纯 genkit 先行变更经用户确认走 `force=false` 正常流程（此状态 `force=true` 会被 `prepare` 判全新未发布拒绝）；未锁定半发布经用户明确同意用 `force=true` 并通过 `prepare` / `published_check` 校验；`LOCKED` 且 `DIST == v$VERSION` 仅 CF/`--remote` 未过时只读复查；`LOCKED` 但 `DIST != v$VERSION` 只能递增新 patch。严禁手工上传 genkit / 改 dist / 建 Release / 改 tag。
- 已发布的 tag、Release 永不覆盖；已发布版本发现问题只能递增 patch。
- 已完整发布（`LOCKED` = tag + Release + 两个核心包齐全）的版本禁止 `force=true`；只有未锁定的半发布状态、且用户明确同意时，才可用 `workflow_dispatch(force=true)` 只补缺、不覆盖；全新未进入发布流程也禁止 `force=true`。**`LOCKED` 但 `DIST` 不一致**（已发布制品与 main dist 指针不一致）时 `force=false` 与 `force=true` 均在 `prepare` 失败：不得同版本恢复或强推改写 dist/tag/Release，停下排查 main 历史 / 外部改动后递增新 patch（或经用户单独批准的非发布基础设施排查，但不得改写已发布制品）。所有发布路径都执行制品一致性对账与 CF 对账。
- `force=true` 的未锁定半发布在写 `release=true` 前必须通过 prepare 的 Git/tag 前置校验：`HEAD == 远端 main`；已有 tag 需解引用到 commit、commit 可读、是 HEAD 祖先、tag 处 `APP_VERSION`/`PKG_VERSION` 精确正确、`install.sh` 与 HEAD 一致，并通过严格非 dist 源码树一致性 `git diff --quiet "$TAG_SHA" HEAD -- . ':!dist'`（返回 1 或 >1 均失败）；任一失败在创建任何 Release/产物前 exit 1。不要求 tag 等于尚未生成的 bot dist commit：正常 `dist: vX.Y.Z` 只改 `dist/`，非 dist/ 源码树一致即保证 `install.sh`、openwrt 包与 generator 构建输入来自同一源码树；字节级产物以当次 CI 构建结果及其 SHA-256 为准（构建环境 zlib / SDK 等差异见手册 §7）。
- `release.yml` 的 test job 自含 `ci.yml` test job 的全部必跑项（kit 冒烟、worker、shell/core 回归、apply_net、rootfs DoH、发布状态机与基线对账回归等），并由 `tests/test_package.py` 的 CI→release 静态同步断言守住（匹配 `tests/test_*.py`，含 `tests/test_release_baseline.py`）。`python3 tests/test_package.py --strict` 下任何 `SKIP` 直接失败，`ubuntu-latest`（有 node/sh）必须 0 SKIP；本地通过不代替 CI，CI 通过不代替真机验收。
- `release.yml` 使用 `concurrency.group: release-main`、`cancel-in-progress: false`：同一 group 最多同时存在 1 个运行中任务与 1 个排队任务；新 push 可能替换尚未开始运行的排队任务（不会替换正在运行的任务）；禁止上一个正式发版未完成前推送下一个 source release commit 或连续堆积发版提交；若排队任务被替换，须核对最终实际执行的 commit SHA 并写入发布记录；自基线采集 / source release 推送起至发布完成或明确失败前，禁止推无关提交或手动运行 Firmware Release Asset（会 --clobber 写目标 Release 附件）/ 滚动 kit 等改动线上 Release、genkit 或 dist 的任务（冻结规则，CI 另以 pre-upload 门禁对账远端 main SHA == source commit）。运行中的 Release workflow 禁止手动 Cancel（GitHub 页面或 `gh run cancel`），确需中止先获用户明确同意并记录状态。
- 本地门禁分 A 类（本地跨平台必跑）与 B 类（Linux / CI 必跑，原生 Windows Git Bash 不作本地必跑），A/B 与发版提交内容核验均在独立子 shell 执行（`set -euo pipefail`），A 块末尾以 `[ -z "$(git status --porcelain)" ]` 要求干净工作区；source release commit 提交后、push 前核验 HEAD 不含 `dist/` 且 `origin/main..HEAD` 未混入 `tools/check-release-baseline.py` / `tools/capture-pre-upload-state.py` / `tests/test_release_baseline.py`（基线脚本改动先独立普通修复合入 main）。
- `tag` 固定正式版本的源码输入（非 dist 源码树）；字节级产物以当次 CI 构建结果及其 SHA-256 为准（构建环境 zlib / SDK 等差异见手册 §7）；滚动 kit 不随旧 tag 冻结，`dist/` 里的 kit 随发布更新。
- CF 对账或 `--remote` 终验失败但 Release / tag / 核心包已齐：workflow 失败、不发 Telegram；不改 Release/tag/dist/SHA，不用 `force`，也不要在 GitHub 用「Re-run failed jobs」重跑整个 publish；用只读 `check-cf-release.py` 与 `sh tools/check-kit-sync.sh --remote` 复查并排查 CF 缓存/回源，制品有错只发新 patch。
- 滚动 kit 不属于正式发版：滚动更新 genkit + dist 必须单独获得用户授权；同一受控批次（记录批次标识，主仓库可用 workflow run ID 或自定义批次号）内先后完成 genkit 与 dist 全量更新并逐项对账；跨仓库不具备技术上的绝对原子事务，任一侧失败或未完成对账均不得宣布完成，必须保留批次标识、已完成步骤与恢复记录；不得只更新一边或提交半更新 dist。滚动 kit 只遵守窗口 B 的停止、禁手工补件与批次记录原则，不套用正式发版 §6.1 `LOCKED` / `force` 恢复表；当前仓库无滚动 kit 专用自动发布/恢复入口，半完成时停止回报，禁止临时手工上传 genkit 或手改/提交 `dist/` 拼凑恢复，须走正式 CI 发版链路恢复（当前正式版已 `LOCKED` 时递增新 patch），详见手册第 7 节。
