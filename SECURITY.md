# 安全策略

MTUN-XD（墨枢云境）会接触路由器上的代理配置、面板凭据和工具密码，安全问题按「优先私下处理」对待。

---

## 支持的版本

只维护**最新发布版**。发现漏洞时请先确认：

```sh
mtun-xd version
```

老版本的历史漏洞不单独发补丁，修复会进入下一个发布版。

---

## 如何报告

**不要开公开 Issue、不要发到群里。**

请通过 GitHub 的私密渠道提交：

> 仓库页 → **Security** → **Report a vulnerability**
> （即 GitHub Security Advisories：`https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/security/advisories/new`）

报告里请包含：

| 内容 | 说明 |
| --- | --- |
| 影响版本 | `mtun-xd version` 的输出 |
| 复现步骤 | 越具体越好，能稳定复现 |
| 影响范围 | 能读到什么、能改什么、需要什么权限 |
| 建议修复 | 有想法就写，没有也没关系 |

**不要**在报告里附带真实节点、真实密码或个人网络信息，用占位符代替。

---

## 处理流程

1. 确认收到后先复现，判断影响等级；
2. 修复 + 补回归测试，进入下一个发布版；
3. 修复发布后才公开细节（如有必要）。

---

## 不在范围内

以下属于「使用环境」而非本项目漏洞：

- 用户自己在公网暴露了 9090 / 面板端口且未设密码；
- 用户把 `config.yaml`、`mihomo-toolpass` 分享给他人；
- 第三方 Fork、非官方渠道分发的改版包（见 `TRADEMARK.md`）；
- 上游 Mihomo / MetaCubeXD 自身的问题（请报给对应项目）。

---

## 已知的安全设计

了解这些有助于判断「是不是真漏洞」：

- **安装包完整性**：安装脚本校验套件包 SHA-256（官方摘要取自 CF / GitHub `SHA256SUMS` 或 GitHub Release 资产 digest）：拿到摘要但哈希不匹配、或系统没有校验工具（`sha256sum` / `openssl`）时一律**拒绝安装且不可跳过**；仅在**无法获取官方摘要**时默认拒绝，显式设置 `MIHOMO_ALLOW_UNVERIFIED=1`（或兼容变量 `MTUN_XD_ALLOW_UNVERIFIED=1`）可跳过这一项缺失检查继续安装；
- **配置工具包**：下载后比对 genkit Release 的官方 digest 与 `SHA256SUMS`（不符时先按已知摘要从 Release 链路重取一次）：默认校验失败或无法获取摘要即中止；**但与套件安装包不同**，若设置了 `MIHOMO_ALLOW_UNVERIFIED=1` 或 `MTUN_XD_ALLOW_UNVERIFIED=1`，即使**哈希不匹配**或摘要未取到，也会打印警告后继续执行安装器——该开关对配置工具包可以跳过哈希不匹配；
- **凭据脱敏与工具密码读取边界**：后台任务（`ui/core/tool/console --bg`）的标准输出与错误统一经 `scrub_stream` 把当前 `secret`（解析单行 YAML 标量，支持明文及单/双引号、标准转义（含 Unicode 与控制转义）；含换行的 secret 也走流式脱敏；不解析跨行 YAML 标量、块标量 `|` / `>` 与 NUL，按不支持配置处理）与工具密码实时替换为 `***` 后写入 `/tmp/mtun-xd.log`（子步骤直写 `/tmp/mtun-xd.setup.log` 的分支不经此脱敏管道）；安装摘要不输出工具密码（`show_summary` 为空实现），但持有 ACL 的授权账号执行 `mtun-xd toolpass` 会返回明文密码——LuCI 配置工具页在跨源入口下正是通过 `toolpass` 读取明文并经 iframe `#tool=` 传给配置工具完成登录（读取后前端会用 `history.replaceState` 抹掉地址栏 hash；同源 `panel_entry=1` 入口不读取工具密码）；
- **LuCI ACL 授权范围（非只读）**：`luci-app-mtun-xd` 只授予 rpcd 执行 `/usr/sbin/mtun-xd`（`file` `exec`）与读取 `/tmp/mtun-xd.log`、`/tmp/mtun-xd.done` 升级日志，不直接开放 `config.yaml` 与 `/etc/mihomo-toolpass` 文件的 `read` 权限。但 rpcd 的 `exec` 按脚本路径授权、**不支持按子命令参数做白名单**，因此拥有该 ACL 的 LuCI 账号可调用脚本全部分支，包括升级、配置安装/写盘、端口映射开关、`uninstall --purge`（卸载并清除配置/密码/GEO 数据）以及 `toolpass`（直接输出 `/etc/mihomo-toolpass` 明文工具密码）。**它不是只读 ACL，只应分配给受信任的 LuCI 管理员**，不得分配给权限受限的用户；对本身已拥有完整 LuCI root 权限的管理员不构成额外提权；
- **写盘保护（含超时容错）**：`载入配置文件`（`mihomo-apply`）在写盘前执行 `mihomo -t` 校验：找不到 mihomo 可执行文件（501）或校验明确失败（非零退出且非超时，400）一律拒绝替换。仅当校验**超时（退出码 124 / 143，用于容忍远端 rule-provider 拉取缓慢，不误判为语法错误）**时按容错策略继续写入，并在成功响应中附带 `config test timed out` 标记；写盘前还核对 revision 乐观锁（配置已被改动返回 409），替换采用同目录临时文件原子覆盖与同目录备份，热载/重启失败自动回滚并保留备份。
