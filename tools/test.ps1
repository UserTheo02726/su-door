#requires -Version 5.1
<#
.SYNOPSIS
  在工作区中运行 su-door 自动化测试（通过 SketchUp 内置 Ruby 执行）。

.DESCRIPTION
  以 -RubyStartup 方式启动 SketchUp 并加载 test/run_tests.rb，等待测试结果写入
  tmp/test_result.txt 后退出。不向 SketchUp 安装目录或用户 Plugins 目录写入任何文件。

.PARAMETER SketchUpExe
  可选，显式指定 SketchUp.exe 路径。默认依次使用环境变量 SKETCHUP_EXE、
  注册表 HKLM\SOFTWARE\SketchUp\SketchUp 20* 中版本号最高的安装位置。

.PARAMETER Template
  可选，启动用空白模板。默认使用安装目录下的 Temp07a - Woodworking.skp。

.PARAMETER TimeoutSeconds
  等待 SketchUp 退出的超时秒数，默认 180。
#>
param(
  [string]$SketchUpExe,
  [string]$Template,
  [int]$TimeoutSeconds = 180
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot

function Resolve-SketchUpExe {
  param([string]$Explicit)
  if ($Explicit) {
    if (Test-Path -LiteralPath $Explicit) { return (Resolve-Path -LiteralPath $Explicit).Path }
    throw "找不到指定的 SketchUp：$Explicit"
  }
  if ($env:SKETCHUP_EXE -and (Test-Path -LiteralPath $env:SKETCHUP_EXE)) {
    return (Resolve-Path -LiteralPath $env:SKETCHUP_EXE).Path
  }

  $keys = Get-ChildItem 'HKLM:\SOFTWARE\SketchUp' -ErrorAction SilentlyContinue |
    Where-Object { $_.PSChildName -match '^SketchUp\s+(\d{4})$' } |
    Sort-Object { [int]($_.PSChildName -replace '^SketchUp\s+', '') } -Descending
  foreach ($key in $keys) {
    $locKey = Join-Path $key.PSPath 'InstallLocation'
    if (-not (Test-Path $locKey)) { continue }
    $dir = (Get-Item $locKey).GetValue('')
    if (-not $dir) { continue }
    $exe = Join-Path $dir 'SketchUp\SketchUp.exe'
    if (Test-Path -LiteralPath $exe) { return $exe }
  }

  $fallback = Get-ChildItem 'C:\Program Files\SketchUp' -Directory -ErrorAction SilentlyContinue |
    Sort-Object Name -Descending
  foreach ($dir in $fallback) {
    $exe = Join-Path $dir.FullName 'SketchUp\SketchUp.exe'
    if (Test-Path -LiteralPath $exe) { return $exe }
  }

  throw '未找到 SketchUp 安装，请通过 -SketchUpExe 或环境变量 SKETCHUP_EXE 指定 SketchUp.exe 路径。'
}

function Resolve-Template {
  param([string]$Explicit, [string]$ExePath)
  if ($Explicit) {
    if (Test-Path -LiteralPath $Explicit) { return (Resolve-Path -LiteralPath $Explicit).Path }
    throw "找不到模板文件：$Explicit"
  }
  $appDir = Split-Path -Parent $ExePath
  $preferred = Join-Path $appDir 'resources\en-US\Templates\Temp07a - Woodworking.skp'
  if (-not (Test-Path -LiteralPath $preferred)) {
    $preferred = Join-Path $appDir 'resources\zh-CN\Templates\Temp07a - Woodworking.skp'
  }
  if (Test-Path -LiteralPath $preferred) { return $preferred }

  $any = Get-ChildItem (Join-Path $appDir 'resources') -Recurse -Filter '*.skp' -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if ($any) { return $any.FullName }
  throw '未找到可用于测试启动的 SketchUp 模板，请通过 -Template 指定 .skp 文件。'
}

$exe = Resolve-SketchUpExe -Explicit $SketchUpExe
$tpl = Resolve-Template -Explicit $Template -ExePath $exe

$tmpDir = Join-Path $root 'tmp'
if (-not (Test-Path -LiteralPath $tmpDir)) { New-Item -ItemType Directory -Path $tmpDir | Out-Null }
$resultFile = Join-Path $tmpDir 'test_result.txt'
if (Test-Path -LiteralPath $resultFile) { Remove-Item -LiteralPath $resultFile -Force }

$runner = Join-Path $root 'test\run_tests.rb'
$env:SU_DOOR_TEST_OUT = $resultFile

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $exe
$psi.Arguments = "-RubyStartup `"$runner`" `"$tpl`""
$psi.WorkingDirectory = $root
$psi.UseShellExecute = $false
# SketchUp 加载的本机其他插件会向标准输出打印大量日志，这里重定向并丢弃，只保留测试结果。
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$proc = [System.Diagnostics.Process]::Start($psi)
$null = $proc.BeginOutputReadLine()
$null = $proc.BeginErrorReadLine()

$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
while (-not (Test-Path -LiteralPath $resultFile) -and (Get-Date) -lt $deadline) {
  Start-Sleep -Milliseconds 300
  if ($proc.HasExited -and -not (Test-Path -LiteralPath $resultFile)) {
    Start-Sleep -Milliseconds 500
  }
}

$text = $null
if (Test-Path -LiteralPath $resultFile) {
  $text = Get-Content -LiteralPath $resultFile -Raw -Encoding UTF8
}

if (-not $proc.HasExited) {
  if ($proc.WaitForExit(15000)) { } else { try { $proc.Kill() } catch { } }
}

if ($null -eq $text) {
  Write-Host '测试未产生结果文件（SketchUp 可能未执行启动脚本或超时）。'
  exit 2
}

Write-Host $text
if ($text -match 'RESULT: PASS') { exit 0 }
exit 1
