# 本地化维护手册（本 fork）

## 原则

1. **`UI/Qt/translations/*.ts` 是译文的唯一来源。**
   原生 Qt 界面与内置 WebUI 页面共用同一份译文文件：
   - `Ladybird` context：菜单、对话框、系统提示等原生界面文本；
   - `WebUI` context：内置页面（设置、书签、历史、下载等）的文本。
2. WebUI 运行时使用的 JS 词典是**生成物**，不要手工编辑。它由 `WebUI` context 生成，
   生成结果提交到仓库后由 CI 的 `--check` 保证与 `.ts` 一致。
3. HTML/JS 中不允许出现硬编码中文词条（已生成的 `i18n.js` 除外）。新增文案必须写进 `.ts` 的 `WebUI` context，
   页面代码用 `ladybirdT('原文')` 取词。未翻译的文本自动回退英文。

简体中文文件：`UI/Qt/translations/ladybird_zh_CN.ts`（`language="zh_CN"`）。

## `scripts/gen_webui_i18n.py` 用法

在仓库根目录执行：

```bash
# 从 .ts 的 WebUI context 重新生成 WebUI JS 词典
python3 scripts/gen_webui_i18n.py

# 只校验生成结果与已提交文件是否一致（CI 门禁使用）
python3 scripts/gen_webui_i18n.py --check
```

`--check` 返回 0 表示没有 diff；返回非 0 说明 `.ts` 改了但生成物没更新，
需要重新运行生成命令并把生成物一起提交。脚本应以 Python 3 直接运行，无需额外安装依赖。

## `lupdate` / `lrelease`

```bash
# 编译 .ts -> .qm（发布前必做，CI 也使用 lrelease 验证）
lrelease-qt6 UI/Qt/translations/ladybird_zh_CN.ts -qm /tmp/ladybird_zh_CN.qm
# 某些系统上的命令名是 lrelease / lrelease-qt5，按实际可用的替换即可
command -v lrelease || command -v lrelease-qt6 || command -v lrelease-qt5

# 从 C++/Qt 源码抽取新的原文条目（谨慎使用，见下）
lupdate-qt6 UI/Qt -ts UI/Qt/translations/ladybird_zh_CN.ts
```

- `lrelease` 用于验证 `.ts` 语法与译文完整性；CI 要求 `.qm` 文件非空，且日志里没有 unfinished / empty 警告。
- `lupdate` 只扫描 C++/Qt 源码，**不会**抽取 HTML/JS 里的 WebUI 文案，也可能把暂时不用的词条标成 obsolete。
  不要直接覆盖 `WebUI` context；新增 WebUI 文案请在 `WebUI` context 手工加入 `<message>`，再运行生成器。
- `.qm` 必须由构建安装进 AppImage（文件名带 `zh_CN` / `zh-CN`），CI 会检查它是否存在。

`.ts` 条目结构示例：

```xml
<message>
    <source>Settings</source>
    <translation>设置</translation>
</message>
```

## 新增一种语言

1. 复制 `UI/Qt/translations/ladybird_zh_CN.ts` 为 `ladybird_<locale>.ts`，把根元素的
   `language` 属性改成对应 locale（例如 `fr_FR`），并逐条翻译 `<translation>`。
2. 在 `UI/Qt/CMakeLists.txt` 的 Qt translations 目标中注册新 `.ts`，保证 `lrelease` 产出 `.qm`
   并被安装/打包；不要直接用 `lupdate` 覆盖已有 context。
3. 如果新语言需要 WebUI 词典，运行 `python3 scripts/gen_webui_i18n.py`（或让脚本支持多 locale），
   把生成的 JS 词典一起提交。
4. 在设置页的语言选项中加入该语言（外观设置的下拉项与 `Appearance.uiLanguage` 写回逻辑），
   并在语言切换链路里接上原生界面与 WebContent 两侧。
5. 更新 `.github/workflows/fork-verify.yml` 的静态检查：把新 `.ts` 纳入 `lrelease` 与占位符检查，
   在 AppImage 门禁里检查新 `.qm`；更新本手册与 `Fork-README.zh-CN.md`。
6. 手工验证：切换语言后检查菜单、设置页、书签/历史/下载页、权限提示、证书警告与崩溃报告。

## 占位符与加速器规则

- Qt 格式字符串用 `%1`、`%2` 等位置占位符：译文中必须保留相同编号，数量不能增减；
  改变语序时保持编号与参数的对应关系，不要把 `%1` 翻译成中文数字或删除。
- WebUI 词条使用 `{xxx}` 命名占位符（例如 `{count}`、`{site}`）：
  source 与 translation 中的占位符**集合与出现次数必须完全一致**，名称不得翻译或改写。
  CI 会逐条比对，不一致即失败。
- 加速器（快捷键助记符）用 `&` 标记，例如 `&Close Tab` → `关闭标签页(&C)`。
  译文中应保留一个 `&` 加速标记；字面量 `&` 写成 `&&`。不要丢掉加速器，也不要让同一窗口内出现重复字母。
- HTML 标签、实体、`…`、`…` 等符号尽量原样保留；不要改变词条里的换行含义。
- 术语保持统一：标签页、书签、设置、外观、隐私、站点等沿用现有 `zh_CN` 译法。

## CI 门禁项（`fork-verify.yml`）

发布到 `auto-latest` 之前必须通过：

1. fork 自建工作流、脚本与中文文档齐备；带 `fork-owned: true` 标记的工作流文件名均以 `fork-` 开头
   （`ladybird-sync.yml` 是历史文件，保留原名）；旧工作流文件名不得回归。
2. Debian 包名不含发行版标识（`ladybird_<版本>-1_amd64.deb`）。
3. `lrelease` 能编译 `UI/Qt/translations/ladybird_zh_CN.ts`，且无 unfinished / empty 警告。
4. `.ts` 的 `WebUI` context 无 `unfinished`、无空译文；所有 context 的 `{xxx}` 占位符在 source/translation 中一致。
5. `python3 scripts/gen_webui_i18n.py --check` 无 diff。
6. HTML/JS 无硬编码中文词条（排除 `i18n.js`）。
7. 产物检查：AppImage + 主 deb + dbgsym deb + 两份校验和，文件名、大小、`dpkg-deb` 元数据、
   glibc ≤ 2.35、调试符号包依赖，以及 AppImage 内的中文 i18n 与 `.qm` 资源。
8. 文档链接检查：`Fork-README.zh-CN.md` 与本地化手册中的关键链接/命令存在。

门禁失败时 `fork-build.yml` 的 `release` job 不会运行，`auto-latest` 保留上一次成功构建。
