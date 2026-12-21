# Contributing to Neko

Neko is a native macOS menu bar app. It reads local usage records, checks quotas with permission, and samples system activity. These paths run independently. Start with the one that owns the behavior you want to change.

## Find the right code

| If you are changing | Read first |
| --- | --- |
| The dashboard, menu bar, refresh behavior, data migration, or test setup | [Architecture, source files, and tests](docs/ARCHITECTURE.md) |
| A supported client, token counting, pricing, or a quota provider | [Usage, pricing, and quota sources](docs/SOURCES.md) |
| Packaging, GitHub drafts, signing, or updates | [Distribution and updates](docs/UPDATES.md) |

The engineering guides are in Chinese. If you use a coding agent, start it in the repository root and point it to [AGENTS.md](AGENTS.md). Keep the rules there. `CLAUDE.md` imports that file and `GEMINI.md` links to it.

## Local setup

Use macOS 15 or later, the full Xcode app, and Python 3.9 or later.

```bash
git clone https://github.com/JS-banana/Neko.git
cd Neko
git config --local core.hooksPath .githooks
make debug
```

- `make debug` builds the app. `make run` also launches it. The development app uses a separate bundle ID and index and skips software update checks. It can still read local client logs. Use `make previews` for screenshots with synthetic data.
- Put personal build overrides in the ignored `Config/Local.xcconfig`. Add Swift files to the Xcode-synchronized `App/`, `Core/`, or `Tests/` directories. Both the app and the hostless test target compile `Core/`.

## Privacy and test data

Use synthetic logs, offline quota snapshots, and temporary Keychain items. Keep real session content, personal usage exports, credentials, local paths, and real account screenshots out of commits, issues, and PRs. Do not integrate Claude OAuth or read another client's credential store. Report security issues through [private vulnerability reporting](SECURITY.md#reporting-a-vulnerability).

## Verification

- For code changes, run `make lint` and `make test` while iterating, then `make check` before opening a PR. Choose a fresh output directory with `make check DIST=dist/candidate` to preserve a previous build. The full check includes a universal build, DMG and ZIP comparison, manifest verification, and update tests. It does not publish.
- For UI changes, run `make previews` and `make motion`. Review light and dark appearances, narrow windows, intermediate frames, and Reduce Motion. Verify the affected interactions in an isolated development build.
- For sampling changes, run `make measure`. For rate changes, cover historical repricing and run `make prices` against the public OpenAI and Anthropic tables.
- For documentation-only changes, check relative links, anchors, commands, and bilingual consistency locally. [Path filters](.github/workflows/macOS.yml) skip the macOS workflow when all changes are documentation. Explain the checks you ran in the PR.

## Commits and documentation

Use English [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) for commit messages, PR titles, and merge titles. Start the subject with a verb. For example, `fix(menu): refresh the weekly quota`. Separate the subject and body with a blank line. The [local hook](.githooks/commit-msg) checks the subject format. Run `.githooks/commit-msg --history HEAD` to check the full history the same way CI does.

Update [README.md](README.md) and [README.zh.md](README.zh.md) together when user-facing behavior changes. Keep the relevant engineering guide and agent routing in sync with changes to modules, commands, or storage.

Write [CHANGELOG.md](CHANGELOG.md) in English, newest version first. Use a heading such as `## 0.4.0` with no prefix or date. For the configured version, the release workflow reads the first section. Include upgrade steps when needed. Eligible changes merged into `main` prepare a draft. Maintainers decide when to publish.
