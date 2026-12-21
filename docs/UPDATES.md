# Mac 软件更新与发布

## 安装与更新

TokenScope 用户先退出旧版，再手动安装一次 Neko。将 `Neko.app` 放在固定、当前用户可写的位置。[迁移和回退](ARCHITECTURE.md#身份存储与回退)保留原有数据。两款应用的标识不同，旧版清单不能用于 Neko。

- 打包版可在应用菜单或「设置 → 软件更新」检查更新。默认自动检查，自动下载安装默认关闭。普通新版在工具栏和菜单栏弹层提醒，手动检查和关键更新使用 Sparkle 窗口。
- 开启自动下载安装后，框架可在后台下载、验证，并在退出进程时安装。关闭主窗口仍会驻留菜单栏，要从「…」退出应用。关闭自动检查后仍可手动检查。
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

1. 在 [Base.xcconfig](../Config/Base.xcconfig) 确认版本号，严格递增构建号。在 [CHANGELOG.md](../CHANGELOG.md) 顶部写同名的 `## X.Y.Z` 章节。先提交变更再从干净检出打包。以下命令以 0.3.1 为例，使用新的输出目录。
2. 运行完整检查。源码来自干净 Git 检出且不存在 `Config/Local.xcconfig` 时，打包器会在签名前写入 `NekoSourceRevision`。未提交的工作区或没有 Git 历史的源码仍可本地构建，但不具备正式发布所需的提交标识。

   ```sh
   make check DIST=dist/Neko-0.3.1
   (
     cd dist/Neko-0.3.1
     shasum -a 256 -c SHA256SUMS
     codesign --verify --all-architectures --deep --strict --verbose=2 "Neko.app"
     plutil -extract NekoSourceRevision raw "Neko.app/Contents/Info.plist"
   )
   git rev-parse HEAD
   ```

3. 对照最后两行的提交号，记录本次验收 ZIP 的 SHA-256，用该包完成下方演练。普通检查不需要正式密钥。不要覆盖在用应用或已有 `appcast.xml` 的目录。

Release 构建在签名前移除调试符号，打包时还会检查主程序和助手中的本机构建路径。需要定位崩溃时在本机保留同一构建的 `Neko.app.dSYM`，不要随 ZIP 分发。

## 本机更新演练

在有桌面的 Mac 上分别运行两个命令。一次完成后再开始下一次。

```sh
python3 -B scripts/test_updates.py dist/Neko-0.3.1/Neko-macOS.zip --try-update
python3 -B scripts/test_updates.py dist/Neko-0.3.1/Neko-macOS.zip --try-automatic
```

每次生成唯一测试标识、临时密钥、合成主目录和仅监听 `127.0.0.1` 的更新源。两份副本共用该次测试身份，均不迁移正式数据。不要公开分发测试副本。

默认从同一候选派生两份副本，把已安装副本标为 0.0.1（构建 1）。手边有上一版原包时，在任一命令末尾加 `--from-archive dist/Neko-0.3.0/Neko-macOS.zip`。仅旧包允许使用 `Neko Monitor.app`。从 0.3.0 在应用内升级时，Sparkle 会保留原安装路径，按旧文件名重开并核对版本号。新包必须只包含 `Neko.app`。脚本会检查两份包的校验和、签名、应用标识、Sparkle 版本和构建顺序，保留各自的主程序与更新助手，仅在临时副本中调整配置并重新签名。起始包必须是使用当前固定版 Sparkle 的 Neko，不能传入 TokenScope。

- **手动更新**。打开终端打印的测试应用，确认总览读到 301,000 Token。使用「检查更新」打开 Sparkle 窗口，下载并重启，核对设置中的版本和合成用量。
- **自动安装**。测试副本已开启自动下载。等待回环服务器收到 ZIP 请求并下载完成，正常退出测试应用。待更新完成后重新打开同一路径，核对版本和用量。

如需复核 Rosetta，重新开始自动安装演练。将打印的测试应用绝对路径设为 `TEST_APP`，用下方命令指定隔离主目录。确认主进程为转译的 x86_64，助手为原生 arm64，重复下载与重开检查。

```sh
sample_home="$(dirname "$(dirname "$TEST_APP")")/SampleHome"
test -f "$sample_home/.codex/sessions/fixture.jsonl" && \
  HOME="$sample_home" CFFIXED_USER_HOME="$sample_home" arch -x86_64 "$TEST_APP/Contents/MacOS/Neko"
```

退出测试应用后在终端按回车。脚本检查两次下载、应用身份、版本、构建号、代码签名、可执行文件及合成索引，然后清理临时包和测试偏好。取消、未安装成功或读到其他数据均不能通过。

## 签署原包

仅在维护者确认正式发布和密钥使用后执行。Sparkle 签名身份沿用钥匙串的 `tokenscope` 账户。私钥只保存在钥匙串与受控离线备份中，不能出现在仓库、命令参数、日志或聊天中。不要使用其他项目的密钥。丢失签名身份需要规划手动迁移。

在已验收的检出中为**原 ZIP** 生成清单。提供上一版原始签名文件，不要手动编辑。首次发布尚无清单时才使用 `make feed DIST=对应目录`。

```sh
python3 -B scripts/updates.py feed dist/Neko-0.3.1/Neko-macOS.zip --previous dist/Neko-0.3.0/appcast.xml
```

签名工具先核对源码、校验和、更新设置及上一版签名，拒绝降级或改写同一构建。已存在的目标清单只接受逐字节一致的结果。下列复核命令不使用私钥。将 `ACCEPTED_SHA256` 设为验收记录中的摘要，后续版本同样传入 `--previous`。公开发布要求构建号严格递增。

```sh
python3 -B scripts/updates.py verify-release dist/Neko-0.3.1/Neko-macOS.zip \
  --tag v0.3.1 --sha256 "$ACCEPTED_SHA256" --previous dist/Neko-0.3.0/appcast.xml
```

## 经授权后发布

[常规 CI](../.github/workflows/macOS.yml) 每次推送和 PR 都会检查提交历史；涉及源码、配置、脚本或更新记录的变更，以及版本标签和手动运行会执行 `make check`。推送版本标签或手动运行时保留检查产物，手动运行还可选择核对公开价目表。正式发布始终复用已验收和签名的原文件，常规 CI 产物不能直接替换它们。

[发布流程](../.github/workflows/release.yml)只接受 `JS-banana/Neko` 仓库主分支的手动触发，默认不发布。建仓、推送标签、创建草稿、发布及变更清单均须事先获得授权。

1. 核对目标仓库及公开范围，配置 GitHub 的 `release` 环境、审批和分支权限。确认 `main`、现有 `vX.Y.Z` 标签和验收包指向同一提交。确认常规 CI 通过。
2. 准备非预发布的 Release 草稿。正文逐字使用更新记录首节正文，附件仅包含原 `Neko-macOS.zip` 与 `SHA256SUMS`。
3. 手动工作流接收标签、验收时保存的 SHA-256 和签名清单的单行 Base64。可用 `base64 < dist/Neko-0.3.1/appcast.xml | tr -d '\n'` 生成最后一项。清单是公开数据，工作流不接触正式密钥。明确选择 `publish` 才会执行。
4. 工作流重新检查源码、格式、测试、清单和包签名、说明与构建顺序。转正后从公开地址下载两个附件，逐字节比较并再次校验摘要，成功后才向 `mac-updates` 分支提交原始清单，不强推。首次发布才允许没有旧版清单。
5. 公共下载核验失败时，先核对已发布文件和前一份签名清单。若原文件一致且仅缺清单，可用相同输入重试。已发布包需变更时使用新版本号与更高构建号。发布后仍须用上一版实测线上检查、下载、安装、重启、数据保留和权限。
