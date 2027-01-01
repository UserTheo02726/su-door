#requires -Version 5.1
<#
.SYNOPSIS
  将 su-door 插件源码打包为可安装的 .rbz（ZIP）。

.DESCRIPTION
  从 su_door/version.rb 读取版本号，把根目录 su_door.rb 与 su_door/ 下的全部文件
  以相对路径（正斜杠）写入 dist/su-door-<version>.rbz，并在打包后回读校验条目。
  仅写入工作区内，不修改 SketchUp 安装目录或用户 Plugins 目录。

.PARAMETER OutputDirectory
  可选，rbz 输出目录，默认 <仓库>/dist。必须位于工作区内。
#>
param(
  [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$versionPath = Join-Path $root 'su_door\version.rb'
$entryPath = Join-Path $root 'su_door.rb'
$sourceDir = Join-Path $root 'su_door'

if (-not (Test-Path -LiteralPath $versionPath)) { throw "找不到版本文件：$versionPath" }
if (-not (Test-Path -LiteralPath $entryPath)) { throw "找不到插件入口：$entryPath" }
if (-not (Test-Path -LiteralPath $sourceDir)) { throw "找不到插件目录：$sourceDir" }

$versionText = Get-Content -LiteralPath $versionPath -Raw -Encoding UTF8
if ($versionText -notmatch "VERSION\s*=\s*'([0-9A-Za-z.\-]+)'") {
  throw '无法从 su_door/version.rb 解析 VERSION。'
}
$version = $Matches[1]

if (-not $OutputDirectory) { $OutputDirectory = Join-Path $root 'dist' }
$outFull = [System.IO.Path]::GetFullPath($OutputDirectory)
$rootPrefix = $root.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
if (-not $outFull.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
  throw "输出目录必须位于工作区内：$outFull"
}
if (-not (Test-Path -LiteralPath $outFull)) {
  New-Item -ItemType Directory -Path $outFull | Out-Null
}

$target = Join-Path $outFull "su-door-$version.rbz"
$files = New-Object System.Collections.Generic.List[object]
$files.Add([pscustomobject]@{ Source = $entryPath; Entry = 'su_door.rb' })
$excludedRuntimeFiles = @(
  (Join-Path $sourceDir 'configs.json'),
  (Join-Path $sourceDir 'configs.json.tmp')
)
Get-ChildItem -LiteralPath $sourceDir -Recurse -File |
  Where-Object { $excludedRuntimeFiles -notcontains $_.FullName } |
  Sort-Object FullName | ForEach-Object {
    $relative = $_.FullName.Substring($root.Length + 1).Replace('\', '/')
    $files.Add([pscustomobject]@{ Source = $_.FullName; Entry = $relative })
  }
if ($files.Count -lt 2) { throw '没有找到可打包的插件源码。' }

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Force }
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$zip = [System.IO.Compression.ZipFile]::Open($target, [System.IO.Compression.ZipArchiveMode]::Create, $utf8NoBom)
try {
  foreach ($file in $files) {
    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
      $zip, $file.Source, $file.Entry, [System.IO.Compression.CompressionLevel]::Optimal
    ) | Out-Null
  }
} finally {
  $zip.Dispose()
}

# 回读校验：条目齐全、入口存在、无临时文件或构建产物混入。
$verify = [System.IO.Compression.ZipFile]::OpenRead($target)
try {
  $entries = @($verify.Entries | ForEach-Object { $_.FullName })
} finally {
  $verify.Dispose()
}
$expected = @($files | ForEach-Object { $_.Entry })
if ($entries.Count -ne $expected.Count) {
  throw "RBZ 条目数量不一致：期望 $($expected.Count)，实际 $($entries.Count)"
}
foreach ($name in @(
  'su_door.rb',
  'su_door/main.rb',
  'su_door/version.rb',
  'su_door/core/params.rb',
  'su_door/core/opening.rb',
  'su_door/core/layout.rb',
  'su_door/core/session.rb',
  'su_door/host/builder.rb',
  'su_door/host/config_store.rb',
  'su_door/host/dialog.rb',
  'su_door/host/pick_geometry.rb',
  'su_door/host/pick_tool.rb',
  'su_door/host/reference.rb',
  'su_door/ui/dialog.html',
  'su_door/ui/dialog.css',
  'su_door/ui/bridge.js',
  'su_door/ui/canvas.js',
  'su_door/ui/dialog.js'
)) {
  if ($entries -notcontains $name) { throw "RBZ 缺少必要文件：$name" }
}
foreach ($name in $entries) {
  if ($name -eq 'su_door/configs.json' -or $name -eq 'su_door/configs.json.tmp') {
    throw "RBZ 中包含不应发布的本地配置：$name"
  }
  if ($name -match '(^|/)(tmp|dist|test)(/|$)' -or $name -match '\.(rbz|log|tmp)$') {
    throw "RBZ 中包含不应发布的文件：$name"
  }
  Write-Host "  $name"
}
$size = (Get-Item -LiteralPath $target).Length
Write-Host "已生成：$target ($size 字节)"
