<div align="center">

  <img src="docs/assets/icons/logo_128.png" alt="su-door" width="88" />

  <h1>su-door</h1>

  <p>面向 Windows 版 SketchUp 2024–2026 的规则网格平板门排布插件</p>

  <p>
    <img
      src="https://img.shields.io/badge/version-0.1.0-ad5d29?style=flat-square"
      alt="Version 0.1.0"
    />
    <img
      src="https://img.shields.io/badge/SketchUp-2024%E2%80%932026-1f7f7a?style=flat-square"
      alt="SketchUp 2024–2026"
    />
    <img
      src="https://img.shields.io/badge/language-Ruby%20%2F%20JS-cc342d?style=flat-square"
      alt="Ruby / JS"
    />
    <img
      src="https://img.shields.io/badge/OS-Windows-0078D4?style=flat-square"
      alt="Windows"
    />
    <a href="LICENSE">
      <img
        src="https://img.shields.io/badge/license-MIT-2ea44f?style=flat-square"
        alt="MIT License"
      />
    </a>
  </p>

[核心特点](#-核心特点) · [快速开始](#-快速开始) · [开发与打包](#️-开发与打包)

</div>

## ✨ 核心特点

- **纯 `M × N` 规则网格**　每格一扇门，行高和列宽支持边缘锚定尺寸锁。
- **正交参数**　独立设置盖板延伸、预留间隙、门板厚度和进退量（`+外 −内`），所有数字框支持四则算式。
- **连续生成**　可选面、取对角点或用三点定矩形，生成后沿用当前参数继续排门。
- **实时 3D 预览**　在视口核对排布，生成后由 `Sketchup::Overlay` 绘制开向虚线，不增加模型几何。
- **纯净实体**　每扇门都是使用默认材质的单层 Solid 实体组，自定义配置独立保存于 `su_door/configs.json`。

## 🚀 快速开始

1. **安装扩展**

   在 SketchUp 中打开「窗口 → 扩展程序管理器」，点击「安装扩展程序」，选择 `.rbz` 文件。
   从源码安装时，先按下方命令打包。

2. **打开面板**

   点击 su-door 工具栏图标。若已预选有效矩形面，面板会直接载入该区域。

3. **拾取、排布并生成**

   拾取矩形，设置行列、尺寸和开向。核对视口预览后，点击「生成 N 扇」。
   面板会保持打开，直接拾取下一个矩形即可继续生成。

4. **取消或关闭**

   点击「取消」只清除本轮草稿，参数保留，面板仍然打开。点击右上角 `×` 关闭面板。

> [!TIP]
> 开向虚线由原生叠加层（Overlays）渲染，可在 SketchUp 右侧叠加层面板随时一键开关。

## 🛠️ 开发与打包

离线测试需要 Ruby 和 Node.js。在仓库根目录打开 PowerShell，运行以下命令。

```powershell
# 离线测试
ruby test/run_core.rb
ruby test/run_host.rb
node --test test/bridge.test.js

# 打包 RBZ 到 dist/
.\tools\package.ps1
```

工程约定见 [AGENTS.md](./AGENTS.md)。
