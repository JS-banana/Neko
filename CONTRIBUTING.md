# Contributing to Neko

Thanks for your interest in contributing to Neko. Before making substantial changes, read the relevant design and accounting docs (in Chinese):

- [Architecture & local verification](docs/ARCHITECTURE.md)
- [Usage, pricing & quota sources](docs/SOURCES.md)
- [Software updates & signing](docs/UPDATES.md)

## Local setup

Requires macOS 15+, full Xcode, and Python 3.9 or later.

```bash
git clone https://github.com/JS-banana/Neko.git
cd Neko
git config --local core.hooksPath .githooks
make run
```

- `make run` builds and launches the isolated development app (`io.github.js-banana.neko.dev`) with its own index and update checks disabled.
- Put any local build overrides in `Config/Local.xcconfig` (ignored by Git).
- Add new Swift files inside the Xcode-synchronized `App/`, `Core/`, or `Tests/` directories (`Core/` compiles into both the app and the hostless test target).

## Commit messages & PR titles

Write commit messages and PR titles in English following [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/):

```text
fix(menu): refresh the weekly quota
docs(readme): clarify Cursor import steps
```

The local hook checks each commit message. GitHub Actions checks the commit history when CI runs.

## Changelog

Write all entries in [CHANGELOG.md](CHANGELOG.md) in English, with the newest version first. Use a heading such as `## 0.4.0` with no prefix or date. The release workflow reads the first section for the configured version. Describe changes users will notice and include any upgrade steps they need to take.

## Verification

Run the checks that match your change before opening a PR:

- **Default gate**: `make check` (Swift format lint, offline unit tests, universal Release build, packaging, and update signature checks).
- **Quick offline tests**: `make test` and `make lint` (`make format` to auto-format).
- **UI changes**: `make previews` and `make motion`, checking light/dark appearance, narrow windows (`868 × 590`), intermediate frames, and Reduce Motion, plus manual verification in the dev app.
- **Sampling changes**: `make measure` (or `NEKO_MEASURE=resident make measure` for longer resident trends).
- **Rate card changes**: `make prices` to compare against public OpenAI and Anthropic tables, and ensure index invalidation / historical recalculation is covered.
- **Documentation**: keep `README.md`, `README.zh.md`, and `docs/*.md` in sync whenever entry points, storage, or commands change.

## Privacy & test data

- Always use synthetic fixtures, offline snapshots, and temporary Keychain items in tests, screenshots, and bug reports.
- Never commit or post real session logs, personal usage exports, API keys, client credentials, personal file paths, or real account screenshots.
- Do not integrate real Claude OAuth flows or read third-party client credential files.
