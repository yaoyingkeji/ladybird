# Ladybird（yaoyingkeji 中文 fork）

> 本仓库是 [LadybirdBrowser/ladybird](https://github.com/LadybirdBrowser/ladybird) 的社区 fork。
> 这里发布的二进制包**不是 Ladybird 官方发布**，未做代码签名，也未接入官方更新检查。
>
> 上游 README 保持原样；本文只说明本 fork 特有的分支、构建、发布与本地化约定。
> 本地化日常维护见 [Documentation/ForkLocalization.zh-CN.md](Documentation/ForkLocalization.zh-CN.md)。

## 安装

运行环境要求：**glibc ≥ 2.35**（Ubuntu 22.04+、Debian 12+、Deepin 25+，x86_64）。
构建环境为 Ubuntu 22.04，`Distribution` preset（LTO，Qt 由 vcpkg 构建，Clang 22 / GCC 14）。

### Debian 包

从 [最新构建 auto-latest](https://github.com/yaoyingkeji/ladybird/releases/tag/auto-latest)
下载 `ladybird_<版本>-1_amd64.deb` 与 `ladybird-dbgsym_<版本>-1_amd64.deb`（调试符号可选），然后：

```bash
sha256sum -c SHA256SUMS.txt
sudo apt install ./ladybird_*.deb
```

包名固定为 `ladybird_<版本>-1_amd64.deb`，不带 `ubuntu` 等发行版后缀；deb 依赖 `libc6`，不会要求 glibc 2.39。

### AppImage

```bash
sha256sum -c SHA256SUMS.txt
chmod +x ladybird-<版本>-Linux-x86_64.AppImage
./ladybird-<版本>-Linux-x86_64.AppImage
# 没有 FUSE 时：
./ladybird-<版本>-Linux-x86_64.AppImage --appimage-extract-and-run
```

`auto-latest` 发布固定包含 5 个资产：AppImage、主 `.deb`、`ladybird-dbgsym*.deb`、
`SHA256SUMS.txt`（始终指向本次构建）和 `SHA256SUMS-<版本>.txt`（版本化快照）。
每次成功构建覆盖，失败时保留上一次成功结果，不发布半成品。

## 界面语言与切换

简体中文是完整语言包，覆盖原生菜单/对话框与内置页面；未收录的文本自动回退英文。

- 打开 **设置 → 外观 → 界面语言**，可选 **跟随系统 / Follow system**、**English**、**简体中文**。
  切换后内置页面立即刷新，原生菜单与对话框同步更新。
- 单次运行可用环境变量覆盖：`LADYBIRD_LANGUAGE=zh-CN ladybird`
- 内置页面也可用 `?lang=zh-CN` 强制中文（优先级高于设置项）。

译文的唯一来源是 `UI/Qt/translations/*.ts`；WebUI 使用的 JS 词典由
`scripts/gen_webui_i18n.py` 从 `.ts` 的 `WebUI` context 生成，不能在 HTML/JS 里硬编码中文词条。
维护方法见 [本地化维护手册](Documentation/ForkLocalization.zh-CN.md)。

## 分支与标签策略

| 引用 | 说明 |
| --- | --- |
| [`main`](https://github.com/yaoyingkeji/ladybird/tree/main)（默认分支） | 上游 `master` + 本 fork 的本地化、打包、测试与自动化配置；所有自动构建从这里取代码 |
| [`master`](https://github.com/yaoyingkeji/ladybird/tree/master) | 上游 `master` 的严格镜像，不保留 fork 改动 |
| `release/*` | 上游同名分支的镜像 |
| 上游版本标签 | 直接使用上游标签对象，镜像发布设置 `make_latest: false` |
| [`auto-latest`](https://github.com/yaoyingkeji/ladybird/releases/tag/auto-latest) | 本 fork 的滚动标签与发布，始终指向最近一次**成功**构建；成功覆盖，失败保留旧结果 |

版本号格式：`<上游标签>.auto.<YYYYMMDD>`，例如 `2026.47.8.auto.20261130`；
Debian 包版本为 `<版本号>-1`。上游标签可用 `git ls-remote` 自动获取，也可在手动触发时显式覆盖。

上游发布在说明顶部会标注上游作者与发布时间（GitHub API 不允许直接设置这两项），
但不会抢占仓库的“最新发布”。不要使用 GitHub 的 “Sync fork” 按钮，它会把 `main` 移动到上游 `master` 并删掉 fork 工作流。

## 工作流说明

| 工作流 | 触发方式 | 作用 |
| --- | --- | --- |
| [`.github/workflows/fork-build.yml`](.github/workflows/fork-build.yml) | `main` push（忽略纯 Markdown）/ `workflow_dispatch`（可指定 `version`、`ref`） | 构建 AppImage、主 deb、dbgsym deb 与校验和，经门禁后覆盖 `auto-latest` |
| [`.github/workflows/fork-verify.yml`](.github/workflows/fork-verify.yml) | 被 `fork-build.yml` 复用 | 发布门禁：包元数据/大小/glibc/i18n 资源、`.ts` 与 WebUI 生成结果、工作流命名 |
| [`.github/workflows/fork-sync.yml`](.github/workflows/fork-sync.yml) | 每日 01:30 UTC + `workflow_dispatch` | 有变化才严格镜像 `master`、同步标签/发布，并合并上游 `master` 到 `main`；镜像发布不抢占“最新发布” |
| `.github/workflows/ladybird-sync.yml` | 仅 `workflow_dispatch` | 历史镜像工作流，保留用于手动 dry-run；已取消 schedule，避免与 fork-sync 双份同步 |

- `fork-build` 与上游同步互不触发：上游同步只在自身 schedule/手动运行时执行；`main` 收到合并提交后才触发构建。
- `verify` 失败时 `release` 不会运行，旧发布资产保持不变。
- 如果同步需要推送 `.github/workflows/` 下的改动，请配置仓库 secret `SYNC_TOKEN`（具备 `workflows: write` 的 PAT）；
  否则使用 `GITHUB_TOKEN`，遇到工作流文件改动时推送可能被 GitHub 拒绝。
- 所有本 fork 自建的工作流文件名都以 `fork-` 开头；`ladybird-sync.yml` 是明确豁免的历史文件。

构建日志：[Actions → fork-build](https://github.com/yaoyingkeji/ladybird/actions/workflows/fork-build.yml)。

## 与上游的关系

- 本 fork 跟随上游 `LadybirdBrowser/ladybird` 的 `master`，定期合并；fork 自己的提交不会被变基或重写。
- `master` 与上游严格一致，`main` 承载 fork 改动，二者分工明确。
- 打包脚本、翻译与门禁一旦与上游同名文件冲突，同步流程会保留 fork 自有版本；
  上游其它文件（包括上游工作流文件）不做手工改写，只随合并自然更新。
- 上游标签/发布会被镜像，但不会把镜像发布标成“最新”；仓库的“最新发布”始终是 `auto-latest`。
- 上游项目文档与许可证见 [Documentation/](Documentation/) 与 [LICENSE](LICENSE)。
