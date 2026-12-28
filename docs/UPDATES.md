# Mac 软件更新与发布

## 安装与更新

从 [Latest](https://github.com/JS-banana/Neko/releases/latest) 下载。0.4.0 起，DMG 和 ZIP 内是同一份通用 `Neko.app`，Sparkle 使用 ZIP。下载四份附件后在同一目录运行 `shasum -a 256 -c SHA256SUMS`，核对两个安装包和 `release-manifest.json`。当前为 ad hoc 签名，未经 Developer ID 签名或公证，不能证明开发者身份。先确认来源和校验和，再按 [Apple 安装说明](https://support.apple.com/102445)操作。

- 从 DMG 拖到「应用程序」并推出镜像，或解压 ZIP。应用应放在固定、当前用户可写的位置。TokenScope 用户先退出旧版，再手动安装一次，见[迁移与回退](ARCHITECTURE.md#身份存储与回退)。
- 在「设置 → 软件更新」检查更新。自动检查默认开，自动下载安装默认关。开启后可在退出时安装；关闭主窗口仍会驻留，需点弹层右上角电源按钮退出。上次成功检查时间只表示读到签名清单，不代表安装成功。升级后系统可能重新询问权限。

## 维护者发布

Neko 自有代码采用 AGPL-3.0-only；旧版按其原始许可继续使用。正式分发前须核对公开的精确源码提交（包括构建、安装脚本及固定依赖输入）和第三方源码/许可，确保对应源码可获取；如上游不再提供所需版本，应先保留并提供对应源码，不能只发布二进制。DMG 与 ZIP 内同一应用均包括 `Contents/Resources/LICENSE`、`SourceAndLicense.txt` 和原有第三方声明；DMG 根目录也提供许可证。源码对应关系由清单、应用信息及发布说明共同给出。未提交改动的本机构建没有精确公开源码链接，不得作为正式发行包。无需公开正式发布私钥或用户数据。

1. 在 [macOS 工作流](../.github/workflows/macOS.yml) 核对 `verify` 和 `draft`。只有上游 `main` 的有效推送会准备草稿。[路径过滤](../.github/workflows/macOS.yml)跳过纯文档变更，所以草稿可能早于当前分支。PR、标签和手动构建不生成草稿。
2. 在 [Releases](https://github.com/JS-banana/Neko/releases) 核对草稿版本、构建号、说明和四份附件。目标提交、清单的 `sourceCommit` 与 ZIP 内的 `NekoSourceRevision` 必须一致。试装 DMG，用原始 ZIP 做[隔离演练](#本机更新演练)。编辑说明保留末尾 `<!-- neko-ci:… -->`。同版自动草稿可能被后续构建刷新，刷新后重新验收。
3. 由维护者点击 **Publish release**，保持正式版并设为 Latest，由 GitHub 创建标签。确认[更新清单工作流](../.github/workflows/release.yml)成功，再用上一版实测线上检查、下载、安装、重启、权限与数据保留。

[自动选版](../scripts/release.py)以上一版正式 ZIP 为基准。源码版本更高时使用该版本和英文 [CHANGELOG](../CHANGELOG.md) 首节，否则自动递增补丁号，说明取上一标签以来的主线提交标题。构建号至少递增一，覆盖值不回写分支。不要从源码版本推断公开版本。

## 信任边界

- [打包器](../scripts/updates.py)校验固定版 Sparkle 的摘要和代码签名，保留嵌套签名。宿主和助手均开启 Hardened Runtime。主应用保持库验证且不链接 Sparkle；仅助手有例外，用[库加载约束](https://developer.apple.com/videos/play/wwdc2023/10266/)限定两种架构的框架 CDHash。
- [宿主](../Core/MacUpdates.swift)与[助手](../MacUpdater/main.m)只通过私有管道交换单字节命令，助手自行定位并核对宿主。Rosetta 下仍启动原生 arm64 助手。开发版、未打包 Release、状态栏回调不启动助手。
- [更新配置](../Config/Updates.plist)固定 HTTPS [清单](https://raw.githubusercontent.com/JS-banana/Neko/mac-updates/appcast.xml)和 Ed25519 公钥。保持清单签名、宿主标识及解压前 ZIP 验签要求。禁用安装器包、签名失败超时回退、解压前换钥和系统画像。变更前核对 [Sparkle 配置](https://sparkle-project.org/documentation/customization/)。

## 准备本地候选

核对 [版本与构建号](../Config/Base.xcconfig) 和 CHANGELOG 首节 `## X.Y.Z`。若首节是同一系列较新的自动补丁，未选版的 PR 和本机 `make check` 仅在离线测试中使用源码版本对应的原文。正式选版、草稿和发布校验仍遵循上述规则。正式包必须从无 `Config/Local.xcconfig` 的干净 Git 检出构建，未跟踪文件也会导致缺少提交标识。保留日常工作树的改动，用独立检出和新输出目录，不覆盖在用应用或已签清单。以下以 0.4.0 为例，无需正式密钥：

```sh
make check DIST=dist/Neko-0.4.0
(
  cd dist/Neko-0.4.0
  shasum -a 256 -c SHA256SUMS
  codesign --verify --all-architectures --deep --strict --verbose=2 "Neko.app"
  plutil -extract NekoSourceRevision raw "Neko.app/Contents/Info.plist"
)
git rev-parse HEAD
```

最后两行应一致。记录验收 ZIP 的 SHA-256，保留原包。同一构建的 `Neko.app.dSYM` 留在本机，不随 ZIP 分发。

## 本机更新演练

在有桌面的 Mac 上逐次执行。每次使用独立应用标识、临时密钥、合成主目录和仅监听 `127.0.0.1` 的更新源。测试副本不得分发。

```sh
python3 -B scripts/test_updates.py dist/Neko-0.4.0/Neko-0.4.0-macOS-universal.zip --try-update
python3 -B scripts/test_updates.py dist/Neko-0.4.0/Neko-0.4.0-macOS-universal.zip --try-automatic
```

默认从同一候选派生两份副本，起点模拟 0.0.1（构建 1）。验收跨版本更新时加 `--from-archive dist/Neko-0.3.1/Neko-macOS.zip`。起始包须使用同版 Sparkle，不能传入 TokenScope。仅旧包允许 `Neko Monitor.app`，从 0.3.0 更新后按旧文件名重开。

- **手动**：打开终端打印的测试应用，确认总览为 301,000 Token。检查更新、下载并重启，核对版本与合成用量。
- **自动**：等回环服务器收到 ZIP 请求并完成下载，正常退出，更新后从同一路径重开，核对版本与用量。
- **Rosetta**：重新开始自动演练，将测试应用绝对路径设为 `TEST_APP`，用下方命令启动。确认主进程为转译 x86_64、助手为原生 arm64，重复下载与重开检查。

```sh
sample_home="$(dirname "$(dirname "$TEST_APP")")/SampleHome"
test -f "$sample_home/.codex/sessions/fixture.jsonl" && \
  HOME="$sample_home" CFFIXED_USER_HOME="$sample_home" arch -x86_64 "$TEST_APP/Contents/MacOS/Neko"
```

退出测试应用后在终端回车，等待脚本核验下载、身份、版本、构建号、代码签名、可执行文件与合成索引并清理。取消或读到其他数据不算通过。

## 公开后的签名与恢复

发布事件只转发正式版 ID。签名限本仓库 `main` 和仅允许该分支的 `release` 环境。只有 Latest 能推进清单。核对标签、源码、原 CI 运行与尝试编号、四份附件、上一份已签清单和递增构建号。公开下载必须与 CI 原件逐字节一致，发布后不重建 ZIP。

本机 Sparkle 身份沿用钥匙串账户 `tokenscope`。GitHub 环境 Secret `SPARKLE_PRIVATE_ED_KEY` 只在签名步骤经标准输入交给工具，不进入仓库、日志、参数、产物或聊天。保留受控离线备份；丢失身份需规划手动迁移。

工作流验签后向 `mac-updates` 正常提交 `appcast.xml`，不强推。失败时 Release 仍公开，客户端继续用旧清单。修复后可在 Actions 对 `main` 手动重试。CI 产物请求保留 90 天，过期拒签；过期草稿发布前刷新，公开附件有误则发布更高版本。

### 旧版源码追溯

统一提交信息后，以下两个标签的源码树与发布时相同，已签名的 ZIP 保留原 `NekoSourceRevision`。在新标签上复核旧包时，提交号检查会失败。后续发布仍须严格匹配提交号，不要重签旧包。

| 版本 | ZIP 内的原提交号 | 当前标签指向 |
| --- | --- | --- |
| v0.3.0 | `89ade76e4a7d1c153d786532504db87944c4eb4b` | `6fe022526b0970778a4c904e162aa400e70a35b8` |
| v0.3.1 | `7864b1182538ad1dd67323b2d25759abd748b970` | `0aac776c55a0fc813b2b51fed8817b2d58e7c447` |

## 本地签名复核

日常发布无需本机签名。获得单独授权后，可在与原 ZIP 对应的干净检出中运行以下命令。将 `ACCEPTED_SHA256` 设为验收记录中的 ZIP 摘要。自动补丁版还需设置对应的 `NEKO_RELEASE_VERSION` 和 `NEKO_RELEASE_BUILD`。只使用上一版已验证的原始签名清单，不要编辑或覆盖任何已签文件。

```sh
python3 -B scripts/updates.py feed dist/Neko-0.4.0/Neko-0.4.0-macOS-universal.zip --previous dist/Neko-0.3.1/appcast.xml
python3 -B scripts/updates.py verify-release dist/Neko-0.4.0/Neko-0.4.0-macOS-universal.zip \
  --tag v0.4.0 --sha256 "$ACCEPTED_SHA256" --previous dist/Neko-0.3.1/appcast.xml
```
