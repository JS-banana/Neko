# Mac 软件更新与发布

## 维护者发布

1. 有效变更进入 `main` 后，在 [Actions](https://github.com/JS-banana/Neko/actions/workflows/macOS.yml) 核对 `verify` 和 `draft` 任务。维护者从 [Releases](https://github.com/JS-banana/Neko/releases) 打开草稿。仅文档改动不会刷新草稿，草稿所指提交可能早于当前 `main`。
2. 核对版本、构建、说明和四份附件。下载 DMG 试装，确认应用能启动。用下方的隔离演练核对旧版 ZIP 升级至新文件名的路径。草稿保留期间不会通知用户。编辑正文时保留末尾的 `<!-- neko-ci:… -->`，它关联已验收的原包。后续代码合入会更新同一版本的自动草稿及其说明。
3. 准备就绪后，在 GitHub 点击 **Publish release**，保持正式版并设为 Latest。GitHub 在发布时创建版本标签。发布动作不由 CI 代办。确认[更新清单工作流](../.github/workflows/release.yml)完成，再用上一版核对线上检查、下载、安装、重启、权限和数据保留。

## 安装与更新

从 0.4.0 起，安装包按实际打包版本命名。以 0.4.0 为例，`Neko-0.4.0-macOS-universal.dmg` 和 `Neko-0.4.0-macOS-universal.zip` 包含同一份 `Neko.app`。主程序和更新助手均有 arm64、x86_64 两种架构。打开只读 DMG，把应用拖到「应用程序」后推出镜像。Sparkle 清单指向同版本的 ZIP，旧版已发布文件和签名清单保持原样。

`release-manifest.json` 记录版本、构建、源码提交、最低系统版本、架构、签名与公证状态，以及两个安装包的文件名、字节数和 SHA-256。下载四份附件后，在同一目录执行 `shasum -a 256 -c SHA256SUMS` 校验两个安装包和 JSON。GitHub 在正式发布后另行提供源码下载。

TokenScope 用户先退出旧版，再手动安装一次 Neko。将 `Neko.app` 放在固定、当前用户可写的位置。[迁移和回退](ARCHITECTURE.md#身份存储与回退)保留原有数据。两款应用的标识不同，旧版清单不能用于 Neko。

- 打包版可在应用菜单或「设置 → 软件更新」检查更新。默认自动检查，自动下载安装默认关闭。普通新版在工具栏和菜单栏弹层提醒，手动检查和关键更新使用 Sparkle 窗口。
- 开启自动下载安装后，框架可在后台下载、验证，并在退出进程时安装。关闭主窗口仍会驻留菜单栏，要点弹层右上角的电源按钮退出应用。关闭自动检查后仍可手动检查。
- 上次检查时间只在成功读取签名清单后更新。下载或安装失败会单独提示，保留上次成功检查时间。检查更新不上传用量。
- 当前分发包使用 ad hoc 签名，未经 Developer ID 签名或公证。ad hoc 签名不提供开发者身份证明。下载后先核对来源与校验和，再按 [Apple 安装说明](https://support.apple.com/102445)操作。更换构建后，系统可能重新询问权限。
- [签名更新清单](https://raw.githubusercontent.com/JS-banana/Neko/mac-updates/appcast.xml)随正式版本更新，应用从 [GitHub Releases](https://github.com/JS-banana/Neko/releases) 下载对应安装包。

### 旧版源码追溯

统一提交信息后，以下两个标签的源码树与发布时相同，已签名的 ZIP 保留原 `NekoSourceRevision`。在新标签上复核旧包时，提交号检查会失败。后续发布仍须严格匹配提交号，不要重签旧包。

| 版本 | ZIP 内的原提交号 | 当前标签指向 |
| --- | --- | --- |
| v0.3.0 | `89ade76e4a7d1c153d786532504db87944c4eb4b` | `6fe022526b0970778a4c904e162aa400e70a35b8` |
| v0.3.1 | `7864b1182538ad1dd67323b2d25759abd748b970` | `0aac776c55a0fc813b2b51fed8817b2d58e7c447` |

## 信任边界

[打包器](../scripts/updates.py)核对 [Sparkle 2.11.0](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0) 官方发行包的 SHA-256 和框架代码签名，保留嵌套签名。宿主和助手均启用 Hardened Runtime。主应用不链接 Sparkle，保持库验证。仅助手带有库验证例外，并用[库加载约束](https://developer.apple.com/videos/play/wwdc2023/10266/)限定该框架两种架构的 CDHash。

[宿主](../Core/MacUpdates.swift)与[更新助手](../MacUpdater/main.m)通过私有管道交换单字节命令。助手从自身路径定位宿主并验证标识，管道关闭时退出。开发版、未打包的 Release 和状态栏回调不启动助手。在 Apple Silicon 上强制使用 [Rosetta](https://developer.apple.com/documentation/apple-silicon/about-the-rosetta-translation-environment) 打开 Neko 时，主程序使用系统 `arch` 启动同一已签助手的 arm64 版本，保留原有库加载约束。实现参考 Let’s Do，许可见[第三方声明](../App/Resources/ThirdPartyNotices.txt)。

[更新配置](../Config/Updates.plist)固定 HTTPS 清单地址及 Ed25519 公钥。要求清单签名与宿主标识匹配，在解压前验证 ZIP。禁用安装器包更新、签名失败超时回退、解压前换钥和系统画像。维护前核对 [Sparkle 文档](https://sparkle-project.org/documentation/)和[配置项](https://sparkle-project.org/documentation/customization/)。

## 准备本地候选

1. 在 [Base.xcconfig](../Config/Base.xcconfig) 确认版本号，严格递增构建号。[CHANGELOG.md](../CHANGELOG.md) 全文用英文维护，新版本写在顶部，标题为 `## X.Y.Z`。先提交变更再从干净检出打包。以下命令以 0.4.0 为例，使用新的输出目录。
2. 运行完整检查。源码来自干净 Git 检出且不存在 `Config/Local.xcconfig` 时，打包器会在签名前写入 `NekoSourceRevision`。未提交的工作区或没有 Git 历史的源码仍可本地构建，但不具备正式发布所需的提交标识。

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

3. 对照最后两行的提交号，记录本次验收 ZIP 的 SHA-256，用该包完成下方演练。普通检查不需要正式密钥。不要覆盖在用应用或已有 `appcast.xml` 的目录。

复核 GitHub 原件时，以草稿的目标提交、`release-manifest.json` 的 `sourceCommit` 和 ZIP 中的 `NekoSourceRevision` 为准，核对三者一致。用该提交的干净检出做复验，保留日常工作树中的未提交文件。需要验证清单签名时遵循[本地签名复核](#本地签名复核)的授权要求。

Release 构建在签名前移除调试符号，打包时还会检查主程序和助手中的本机构建路径。需要定位崩溃时在本机保留同一构建的 `Neko.app.dSYM`，不要随 ZIP 分发。

## 本机更新演练

在有桌面的 Mac 上分别运行两个命令。一次完成后再开始下一次。

```sh
python3 -B scripts/test_updates.py dist/Neko-0.4.0/Neko-0.4.0-macOS-universal.zip --try-update
python3 -B scripts/test_updates.py dist/Neko-0.4.0/Neko-0.4.0-macOS-universal.zip --try-automatic
```

每次生成唯一测试标识、临时密钥、合成主目录和仅监听 `127.0.0.1` 的更新源。两份副本共用该次测试身份，均不迁移正式数据。不要公开分发测试副本。

默认从同一候选派生两份副本，把已安装副本标为 0.0.1（构建 1）。手边有上一版原包时，在任一命令末尾加 `--from-archive dist/Neko-0.3.1/Neko-macOS.zip`。仅旧包允许使用 `Neko Monitor.app`。从 0.3.0 在应用内升级时，Sparkle 会保留原安装路径，按旧文件名重开并核对版本号。新包必须只包含 `Neko.app`。脚本会检查两份包的校验和、签名、应用标识、Sparkle 版本和构建顺序，保留各自的主程序与更新助手，仅在临时副本中调整配置并重新签名。起始包必须是使用当前固定版 Sparkle 的 Neko，不能传入 TokenScope。

- **手动更新**。打开终端打印的测试应用，确认总览读到 301,000 Token。使用「检查更新」打开 Sparkle 窗口，下载并重启，核对设置中的版本和合成用量。
- **自动安装**。测试副本已开启自动下载。等待回环服务器收到 ZIP 请求并下载完成，正常退出测试应用。待更新完成后重新打开同一路径，核对版本和用量。

如需复核 Rosetta，重新开始自动安装演练。将打印的测试应用绝对路径设为 `TEST_APP`，用下方命令指定隔离主目录。确认主进程为转译的 x86_64，助手为原生 arm64，重复下载与重开检查。

```sh
sample_home="$(dirname "$(dirname "$TEST_APP")")/SampleHome"
test -f "$sample_home/.codex/sessions/fixture.jsonl" && \
  HOME="$sample_home" CFFIXED_USER_HOME="$sample_home" arch -x86_64 "$TEST_APP/Contents/MacOS/Neko"
```

退出测试应用后在终端按回车。脚本检查两次下载、应用身份、版本、构建号、代码签名、可执行文件及合成索引，然后清理临时包和测试偏好。取消、未安装成功或读到其他数据均不能通过。

## 自动草稿和版本号

[macOS 工作流](../.github/workflows/macOS.yml)与[发布脚本](../scripts/release.py)共同决定是否生成草稿。

| 事件 | 结果 |
| --- | --- |
| PR 或主分支推送只涉及 `docs/**`、Markdown、MDX、RST、根目录 `LICENSE` 或 Issue 模板 | 跳过该工作流，保留现有草稿和附件 |
| 其他 PR | 检查提交历史并运行 `make check`，不生成草稿 |
| 上游 `main` 的有效推送 | 选版、构建、校验并保存产物，通过后为当前提交创建或刷新自动草稿 |
| 版本标签或手动运行 macOS 工作流 | 校验并保存产物，不生成草稿。手动运行可额外核对公开费率 |

自动选版时先读取上一版正式 ZIP 的版本和构建号。若源码版本更高则采用源码版本，否则补丁号加一。构建号取配置值和上次构建号加一的较大值。自动补丁版使用上一标签以来的主线提交标题，明确指定的新版本使用 `CHANGELOG.md` 对应首节。版本覆盖只用于候选打包，不回写分支。

`make check` 生成通用 DMG、ZIP、`release-manifest.json` 和 `SHA256SUMS`。校验器只读挂载 DMG，比较 ZIP 解包后的应用文件、可执行位、符号链接，并检查主程序、更新助手、Sparkle 与签名。通过后上传本次构建产物，独立的草稿任务按产物 ID 下载并复核。该任务不能读取正式密钥，拒绝已发布版本、已有标签、手工草稿和陌生附件。同版本的自动草稿可刷新。已公开的附件保持原样。

## 公开后的签名与恢复

GitHub 仅将已公开正式版的 ID 转发给默认分支的 `repository_dispatch`。签名任务限定为本仓库的 `main`，使用只允许该分支的 `release` 环境。只有 Latest 正式版能推进更新清单。主分支检查版本标签、源码提交、原始 CI 运行与尝试编号、四份公开附件、上一份已签名清单和严格递增的构建号。公开下载必须与主分支 CI 留存的原文件完全一致，发布后不重建 ZIP。

本机 Sparkle 签名沿用钥匙串账户 `tokenscope`。同一身份的加密副本存入 GitHub `release` 环境 Secret `SPARKLE_PRIVATE_ED_KEY`，仅签名步骤通过标准输入交给固定版本的 Sparkle 工具。禁止写入仓库、日志、命令行参数、构建产物或聊天记录。保留受控离线备份。丢失身份需要规划手动迁移。

工作流验证原 ZIP 与清单的 Ed25519 签名后向 `mac-updates` 提交原始 `appcast.xml`，不会强推。已同步的同一构建可安全重试。若公开下载或签名校验失败，GitHub Release 仍公开，应用继续使用上一份有效清单。修复后可在 GitHub Actions 对 `main` 手动运行更新清单工作流重试。CI 产物请求保留 90 天，过期时拒绝签名。过期草稿需在发布前通过新的主分支构建刷新。已发布附件需要更换时发布更高版本。

## 本地签名复核

日常发布无需本机签名。获得单独授权后，可在与原 ZIP 对应的干净检出中运行以下命令。将 `ACCEPTED_SHA256` 设为验收记录中的 ZIP 摘要。自动补丁版还需设置对应的 `NEKO_RELEASE_VERSION` 和 `NEKO_RELEASE_BUILD`。只使用上一版已验证的原始签名清单，不要编辑或覆盖任何已签文件。

```sh
python3 -B scripts/updates.py feed dist/Neko-0.4.0/Neko-0.4.0-macOS-universal.zip --previous dist/Neko-0.3.1/appcast.xml
python3 -B scripts/updates.py verify-release dist/Neko-0.4.0/Neko-0.4.0-macOS-universal.zip \
  --tag v0.4.0 --sha256 "$ACCEPTED_SHA256" --previous dist/Neko-0.3.1/appcast.xml
```
