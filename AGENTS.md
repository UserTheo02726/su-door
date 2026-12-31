# AGENTS.md

本文件定义本仓库的项目约定，供人类协作者与 AI 代理共同遵守。

## 1. 项目概述与技术栈

- **项目名称**：su-door（所有对外名称统一为小写连字符 `su-door`；`SuDoor` 仅为代码命名空间，详见第 3 节）
- **项目定位**：SketchUp 柜子门板生成插件
- **当前状态**：第一版核心生成器已实现（`v0.1.0`），已在 SketchUp 2026 实测；SketchUp 2024 / 2025 尚未实机验证。当前范围不含拉手 / 铰链模型、模板库、参数化联动与二次编辑。

| 项目 | 选型 | 状态 |
| --- | --- | --- |
| 目标平台 | SketchUp 2024 及以上（本机实测版本 SketchUp 2026） | 已确认 |
| 插件语言 | Ruby（SketchUp Ruby API） | 已实现 |
| 界面形式 | 扩展菜单 / 工具栏 + `UI::HtmlDialog`（本地 HTML/CSS/JS） | 已实现 |
| 配置存储 | `Sketchup.write_default` / `Sketchup.read_default` | 已实现 |
| 打包产物 | `.rbz` 插件包 | 已实现（`tools/package.ps1`） |

## 2. 目录结构规范

当前仓库结构（新增顶层目录或调整结构时须同步更新本节与 `README.md`）：

```text
su-door/
├─ su_door.rb                 # 插件入口：注册 SketchUp 扩展
├─ su_door/                   # 插件主体代码
│  ├─ main.rb                 # 菜单、工具栏与命令装配
│  ├─ ui/                     # HtmlDialog 前端资源（纯本地，无 CDN）
│  ├─ icons/                  # 本地 24px / 32px 工具栏图标
│  └─ ...                     # 参数、拾取、布局、深度探测、生成、配置、面板等模块
├─ test/                      # 自动化测试（run_tests.rb 汇总运行 *_test.rb）
├─ tools/                     # 开发加载、测试、打包脚本
├─ docs/assets/               # README 使用的本地 Logo 图片
├─ AGENTS.md
├─ README.md
├─ .gitattributes
└─ .gitignore
```

- 插件入口固定为根目录的 `su_door.rb`，主体代码放在 `su_door/` 目录，两者一起打包（`tools/package.ps1`）。
- 纯计算逻辑与 SketchUp API 调用应分模块存放，保证计算层可独立测试。
- `su_door/ui/` 下的前端资源必须全部本地化，禁止引用外部 CDN 或远程脚本。
- 临时文件、构建产物（如 `build/`、`dist/`、`*.rbz`）不得提交到仓库。
- 新增顶层目录或调整结构时，须同步更新本节与 `README.md`。

## 3. 编码与命名规范

### 项目命名约定

- **对外名称统一为 `su-door`**（小写连字符）：包括项目与文档名称、扩展显示名（`su-door 柜门生成`）、对话框标题、状态栏与错误提示、材质前缀（`su-door 门板` / `su-door 板件`）、配置 section、模型属性字典、RBZ 包名（`dist/su-door-<version>.rbz`）以及日志前缀 `[su-door]`。
- **`SuDoor` 仅作为代码标识符**：用于 Ruby 模块命名空间（`SuDoor::...`、`SuDoorTest`、`SuDoorMemoryStore`）以及与之对应的前端桥接对象（`window.SuDoor`），不得用作项目名、界面文案或持久化标识。
- **源码文件名与目录使用 `su_door`**（Ruby 文件命名）：如 `su_door.rb`、`su_door/` 以及 RBZ 包内路径。
- 新增文案、配置键、属性字典或脚本输出时须遵守以上约定；`test/dialog_test.rb` 中的「命名约定」用例校验核心对外标识。

### 通用

- 遵循 KISS、DRY、YAGNI 原则，避免过度设计。
- 文件统一使用 UTF-8（无 BOM）编码，换行符使用 LF。
- 不引入未经验证的第三方依赖；确需引入时优先使用项目级依赖并说明理由。
- 禁止硬编码配置和静默异常处理。

### Ruby / SketchUp

- 文件开头添加 `# frozen_string_literal: true`；缩进使用 2 个空格。
- 所有插件代码放在 `SuDoor` 模块命名空间内，禁止污染全局命名空间或猴子补丁核心类。
- 命名：文件与目录 `snake_case`；模块与类 `CamelCase`；方法与变量 `snake_case`；常量 `UPPER_SNAKE_CASE`。
- 只使用 SketchUp 2024 已存在的 API；使用较新 API 前须核实其引入版本。
- 界面与参数层统一使用毫米，进入几何构建边界时再换算为 SketchUp 内部单位（英寸），避免单位混用。
- 所有对模型的修改必须包在 `start_operation` / `commit_operation` 中，支持单步撤销；失败时调用 `abort_operation`。
- 拾取矩形、尺寸计算等纯几何逻辑须与 `Sketchup::Tools` 交互状态机分离，便于单元测试。
- 注释重点解释设计原因与技术权衡，不复述代码字面含义。

### 前端（HtmlDialog）

- 仅使用原生 HTML/CSS/JS 或已明确引入的项目级构建方案，不依赖网络资源。
- Ruby 与 JS 之间通过 JSON 字符串传递数据；回调名使用 `snake_case`，与 Ruby 侧保持一致。
- 界面文案统一使用简体中文。

## 4. 文档维护规范

- **创建或更新 `README.md` 时，必须先调用并遵循已有的 `create-readme` 技能。**
- 每次新增功能、修改命令或调整配置后，须在同一变更中同步更新 `README.md`，确保文档与实现一致。
- 尚未确定或尚未实现的内容保留明确占位（如“待补充”或 HTML 注释 `<!-- TODO: ... -->`），不得把规划中的功能写成已可用，不得编造未实现的命令、参数或版本信息。
- 项目约定发生变化时，须同步更新本文件。
- 文档默认使用简体中文；Markdown 代码块必须显式标注语言类型。

## 5. 开发、构建与测试验证流程

当前可用命令（PowerShell）：

- 自动化测试：`pwsh -NoProfile -ExecutionPolicy Bypass -File tools/test.ps1`（通过 `-RubyStartup` 启动本机 SketchUp 运行 `test/run_tests.rb`，结果写入 `tmp/test_result.txt`）。
- 打包 RBZ：`pwsh -NoProfile -ExecutionPolicy Bypass -File tools/package.ps1`（输出 `dist/su-door-<version>.rbz` 并回读校验条目，仅允许写入工作区内）。
- 开发加载：在 SketchUp Ruby 控制台执行 `load '<工作区>/tools/dev_load.rb'`，然后从菜单 **扩展 → su-door 柜门生成** 使用。
- 前端语法检查：`node --check su_door/ui/dialog.js`。

约定的开发流程：

1. 动手前先阅读相关源码、测试与文档，确认现有约定和未提交改动。
2. 纯计算逻辑（拾取几何、尺寸布局等）通过自动化测试验证，覆盖正常路径与拒绝/边界情况。
3. 涉及 SketchUp API 的改动，通过工作区内的开发加载脚本在 SketchUp 中实测，不直接向 SketchUp `Plugins` 目录写入文件。
4. 每次改动后至少运行相关自动化测试；涉及界面的改动需按验收清单手动验证。
5. 清理自身产生的临时文件，如实汇报验证结果与未覆盖的遗留问题。

约束：

- 禁止全局安装工具链或修改全局环境变量；构建与测试不得污染本机环境。
- 运行期插件配置通过 `Sketchup.write_default` 写入插件专属 section，不向插件安装目录写运行期文件。
- 目标兼容 SketchUp 2024+，本机以 SketchUp 2026 为实测环境；若某项改动无法在目标版本验证，须在提交说明或汇报中注明。
- 本机第三方插件会覆盖部分核心方法（例如使 `Array#sum` 在空数组或带块调用时返回 `nil`），插件代码与测试应使用 `SuDoor.total` 等自有辅助方法，不依赖被覆盖的行为；测试配置存储时使用内存替身，不读写用户真实首选项。

## 6. Git 提交规范与分支约定

### 提交规范

遵循 [Conventional Commits](https://www.conventionalcommits.org/zh-hans/v1.0.0/)：

```text
<type>(<scope>): <subject>
```

- 常用 `type`：`feat`、`fix`、`docs`、`refactor`、`test`、`chore`、`build`、`ci`、`perf`、`style`、`revert`。
- `scope` 可选，用于标明影响范围（如 `picker`、`layout`、`dialog`、`ui`）。
- `subject` 简洁明确，使用祈使语气，不加句号；中英文均可，但同一提交内保持一致。
- 破坏性变更在 `type` 后加 `!`，并在 footer 中以 `BREAKING CHANGE:` 说明。
- 每个提交只做一件事；正文说明“为什么”而非“做了什么”。
- 禁止提交密钥、令牌、本地敏感配置、构建产物与临时文件。

### 分支约定

- `main` 为主分支，始终保持可运行、可验证状态。
- 功能与修复使用短生命周期分支，命名格式：`feat/<name>`、`fix/<name>`、`docs/<name>`、`refactor/<name>`、`chore/<name>`。
- 分支合并回 `main` 前须完成相应验证。
- 不重写已共享分支的提交历史；未经用户授权不得修改全局 Git 配置或推送远端。

## 7. AI 协作边界

- 修改前先读取相关文件与文档，理解现状后再动手；保持改动最小化并符合现有风格。
- 禁止随意删除、覆盖或回滚未确认的文件和用户已有改动；确需删除时先说明并获得授权。
- 不擅自进行需求范围外的重构或格式化。
- 不编造 API、命令、测试结果或已完成的功能；不确定的信息先查官方文档核实，无法核实的明确说明。
- 改动后必须运行相应检查或测试，并如实反馈结果与遗留问题。
- 未经明确授权，不得修改工作区之外的文件、全局环境或全局 Git 配置，不得向 SketchUp `Plugins` 目录安装或写入文件。
- 不泄露密钥、令牌及其他敏感信息；不将其写入代码、文档或提交记录。
- 默认使用简体中文沟通，回答简洁、准确、结构清晰。
