################################################################################
# BenchBase 测试脚本 - 一键运行完整测试流程
# 功能: 自动执行从环境初始化到结果分析的完整测试流程
# 用法: .\benchBase.ps1 [-BenchmarkType benchmark_type]
################################################################################

param(
    [string]$BenchmarkType = "tpcc",
    [switch]$Help
)

# 遇到错误立即退出
$ErrorActionPreference = "Stop"

# 帮助信息
if ($Help) {
    Write-Host "用法: .\benchBase.ps1 [-BenchmarkType benchmark_type]"
    Write-Host "选项:"
    Write-Host "  -BenchmarkType    指定基准测试类型 (默认: tpcc)"
    Write-Host "                    可选: tpcc, smallbank, ycsb, tatp, tpch, wikipedia, chbenchmark 等"
    Write-Host "  -Help             显示此帮助信息"
    Write-Host ""
    Write-Host "示例:"
    Write-Host "  .\benchBase.ps1                        # 运行 TPC-C 测试"
    Write-Host "  .\benchBase.ps1 -BenchmarkType smallbank # 运行 SmallBank 测试"
    Write-Host "  .\benchBase.ps1 -BenchmarkType ycsb      # 运行 YCSB 测试"
    Write-Host "  .\benchBase.ps1 -BenchmarkType chbenchmark # 运行 CHBenchmark 混合测试"
    exit 0
}

# 获取脚本所在目录
$ScriptDir = Join-Path (Split-Path -Parent $PSScriptRoot) "tools\benchbase"

Write-Host "╔════════════════════════════════════════════════════════════╗" -ForegroundColor Magenta
Write-Host "" -ForegroundColor Magenta
Write-Host "        BenchBase 自动化测试流程 - $($BenchmarkType.ToUpper())" -ForegroundColor Magenta
Write-Host "        针对 openGauss 流复制集群" -ForegroundColor Magenta
Write-Host "" -ForegroundColor Magenta
Write-Host "╚════════════════════════════════════════════════════════════╝" -ForegroundColor Magenta

# 显示测试流程
Write-Host "`n测试流程概览:" -ForegroundColor Cyan
Write-Host "  1. 启动 BenchBase 容器环境" -ForegroundColor Green
Write-Host "  2. 创建 $($BenchmarkType.ToUpper()) 数据库 Schema" -ForegroundColor Green
Write-Host "  3. 加载测试数据" -ForegroundColor Green
Write-Host "  4. 执行基准测试" -ForegroundColor Green
Write-Host "  5. 分析测试结果" -ForegroundColor Green
Write-Host ""

# 读取配置参数
$ConfigFile = Join-Path $ScriptDir "config\${BenchmarkType}_config.xml"
if (Test-Path $ConfigFile) {
    try {
        [xml]$config = Get-Content $ConfigFile
        $ScaleFactor = $config.SelectSingleNode("//scalefactor").'#text'
        $Terminals = $config.SelectSingleNode("//terminals").'#text'
        $Duration = $config.SelectSingleNode("//time").'#text'

        if ([string]::IsNullOrEmpty($ScaleFactor)) { $ScaleFactor = "10" }
        if ([string]::IsNullOrEmpty($Terminals)) { $Terminals = "16" }
        if ([string]::IsNullOrEmpty($Duration)) { $Duration = "60" }

        Write-Host "测试配置:" -ForegroundColor Cyan
        Write-Host "  基准测试: $($BenchmarkType.ToUpper())"
        Write-Host "  规模因子: $ScaleFactor"
        Write-Host "  并发终端: $Terminals"
        Write-Host "  测试时长: $Duration 秒"
    }
    catch {
        Write-Host "⚠ 配置文件解析失败: $ConfigFile" -ForegroundColor Yellow
        Write-Host "提示: 请先从 config/postgres/sample_${BenchmarkType}_config.xml 复制并修改" -ForegroundColor Yellow
        exit 1
    }
}
else {
    Write-Host "⚠ 配置文件不存在: $ConfigFile" -ForegroundColor Yellow
    Write-Host "提示: 请先从 config/postgres/sample_${BenchmarkType}_config.xml 复制并修改" -ForegroundColor Yellow
    exit 1
}

# 记录总开始时间
$TotalStart = Get-Date

Write-Host "`n═══════════════════════════════════════════════════════════" -ForegroundColor Blue
Write-Host "开始执行自动化测试流程 ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))" -ForegroundColor Green
Write-Host "═══════════════════════════════════════════════════════════`n" -ForegroundColor Blue

# ============================================================================
# 步骤 1: 检查并启动容器
# ============================================================================
Write-Host "[阶段 1/5] 检查 BenchBase 容器状态" -ForegroundColor Magenta
Write-Host "────────────────────────────────────────────────────────────" -ForegroundColor Blue

$ContainerName = "benchbase-client"
$StepStart = Get-Date

# 检查容器是否存在
$containerExists = docker ps -a --format '{{.Names}}' | Where-Object { $_ -eq $ContainerName }
if ($containerExists) {
    # 容器存在，检查是否运行
    $containerRunning = docker ps --format '{{.Names}}' | Where-Object { $_ -eq $ContainerName }
    if ($containerRunning) {
        Write-Host "✓ 容器正在运行" -ForegroundColor Green
    }
    else {
        # 容器已停止，启动它
        Write-Host "→ 容器已停止，正在启动..." -ForegroundColor Yellow
        docker start $ContainerName
        if ($LASTEXITCODE -eq 0) {
            Write-Host "✓ 容器已启动" -ForegroundColor Green
        }
        else {
            Write-Host "✗ 容器启动失败" -ForegroundColor Red
            exit 1
        }
    }
}
else {
    # 容器不存在，创建新容器
    Write-Host "→ 容器不存在，正在创建..." -ForegroundColor Yellow
    $startScript = Join-Path $ScriptDir "01_start_benchbase.sh"
    if (Test-Path $startScript) {
        & bash $startScript
    }
    else {
        Write-Host "错误: 脚本不存在: 01_start_benchbase.sh" -ForegroundColor Red
        exit 1
    }
}

$StepEnd = Get-Date
$StepDuration = ($StepEnd - $StepStart).TotalSeconds
Write-Host "✓ 阶段 1 完成 (耗时: $([math]::Round($StepDuration)) 秒)`n" -ForegroundColor Green
Start-Sleep -Seconds 2

# ============================================================================
# 步骤 2: 创建 Schema
# ============================================================================
Write-Host "[阶段 2/5] 创建数据库 Schema" -ForegroundColor Magenta
Write-Host "────────────────────────────────────────────────────────────" -ForegroundColor Blue
$StepStart = Get-Date

# CHBenchmark 需要特殊的两阶段初始化（TPC-C + TPC-H）
if ($BenchmarkType -eq "chbenchmark") {
    $schemaScript = Join-Path $ScriptDir "02_create_schema_chbenchmark.sh"
    if (Test-Path $schemaScript) {
        & bash $schemaScript
    }
    else {
        Write-Host "⚠ CHBenchmark 专用脚本不存在，使用标准流程" -ForegroundColor Yellow
        $schemaScript = Join-Path $ScriptDir "02_create_schema.sh"
        & bash $schemaScript -t $BenchmarkType
    }
}
else {
    $schemaScript = Join-Path $ScriptDir "02_create_schema.sh"
    if (Test-Path $schemaScript) {
        & bash $schemaScript -t $BenchmarkType
    }
    else {
        Write-Host "错误: 脚本不存在: 02_create_schema.sh" -ForegroundColor Red
        exit 1
    }
}

$StepEnd = Get-Date
$StepDuration = ($StepEnd - $StepStart).TotalSeconds
Write-Host "✓ 阶段 2 完成 (耗时: $([math]::Round($StepDuration)) 秒)`n" -ForegroundColor Green
Start-Sleep -Seconds 2

# ============================================================================
# 步骤 3: 加载数据
# ============================================================================
Write-Host "[阶段 3/5] 加载测试数据" -ForegroundColor Magenta
Write-Host "────────────────────────────────────────────────────────────" -ForegroundColor Blue
$StepStart = Get-Date

# CHBenchmark 需要先加载 TPC-C 数据，再加载 TPC-H 数据
if ($BenchmarkType -eq "chbenchmark") {
    Write-Host "→ CHBenchmark 需要分两步加载数据..." -ForegroundColor Cyan
    Write-Host "`n[3.1] 加载 TPC-C 数据..." -ForegroundColor Blue
    $loadScript = Join-Path $ScriptDir "03_load_data.sh"
    if (Test-Path $loadScript) {
        & bash $loadScript -t "tpcc"
    }
    else {
        Write-Host "错误: 脚本不存在: 03_load_data.sh" -ForegroundColor Red
        exit 1
    }

    Write-Host "`n[3.2] 加载 TPC-H 数据..." -ForegroundColor Blue
    if (Test-Path $loadScript) {
        & bash $loadScript -t "chbenchmark"
    }
    else {
        Write-Host "错误: 脚本不存在: 03_load_data.sh" -ForegroundColor Red
        exit 1
    }
}
else {
    $loadScript = Join-Path $ScriptDir "03_load_data.sh"
    if (Test-Path $loadScript) {
        & bash $loadScript -t $BenchmarkType
    }
    else {
        Write-Host "错误: 脚本不存在: 03_load_data.sh" -ForegroundColor Red
        exit 1
    }
}

$StepEnd = Get-Date
$StepDuration = ($StepEnd - $StepStart).TotalSeconds
Write-Host "✓ 阶段 3 完成 (耗时: $([math]::Round($StepDuration)) 秒)`n" -ForegroundColor Green
Start-Sleep -Seconds 2

# ============================================================================
# 步骤 4: 执行测试
# ============================================================================
Write-Host "[阶段 4/5] 执行基准测试" -ForegroundColor Magenta
Write-Host "────────────────────────────────────────────────────────────" -ForegroundColor Blue
$StepStart = Get-Date

$runScript = Join-Path $ScriptDir "04_run_benchmark.sh"
if (Test-Path $runScript) {
    & bash $runScript -t $BenchmarkType
}
else {
    Write-Host "错误: 脚本不存在: 04_run_benchmark.sh" -ForegroundColor Red
    exit 1
}

$StepEnd = Get-Date
$StepDuration = ($StepEnd - $StepStart).TotalSeconds
Write-Host "✓ 阶段 4 完成 (耗时: $([math]::Round($StepDuration)) 秒)`n" -ForegroundColor Green
Start-Sleep -Seconds 2

# ============================================================================
# 步骤 5: 分析结果
# ============================================================================
Write-Host "[阶段 5/5] 分析测试结果" -ForegroundColor Magenta
Write-Host "────────────────────────────────────────────────────────────" -ForegroundColor Blue
$StepStart = Get-Date

$analyzeScript = Join-Path $ScriptDir "05_analyze_results.sh"
if (Test-Path $analyzeScript) {
    & bash $analyzeScript -t $BenchmarkType
}
else {
    Write-Host "错误: 脚本不存在: 05_analyze_results.sh" -ForegroundColor Red
    exit 1
}

$StepEnd = Get-Date
$StepDuration = ($StepEnd - $StepStart).TotalSeconds
Write-Host "✓ 阶段 5 完成 (耗时: $([math]::Round($StepDuration)) 秒)`n" -ForegroundColor Green

# ============================================================================
# 显示最终摘要
# ============================================================================
$TotalEnd = Get-Date
$TotalDuration = ($TotalEnd - $TotalStart)
$TotalMinutes = [math]::Floor($TotalDuration.TotalMinutes)
$TotalSeconds = $TotalDuration.Seconds

Write-Host "═══════════════════════════════════════════════════════════" -ForegroundColor Blue
Write-Host "╔════════════════════════════════════════════════════════════╗" -ForegroundColor Magenta
Write-Host "║                                                            ║" -ForegroundColor Magenta
Write-Host "║              🎉 完整测试流程执行完成! 🎉                  ║" -ForegroundColor Magenta
Write-Host "║                                                            ║" -ForegroundColor Magenta
Write-Host "╚════════════════════════════════════════════════════════════╝" -ForegroundColor Magenta
Write-Host "═══════════════════════════════════════════════════════════" -ForegroundColor Blue
Write-Host ""
Write-Host "执行摘要:" -ForegroundColor Cyan
Write-Host "  开始时间戳: $($TotalStart.ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Host "  结束时间戳: $($TotalEnd.ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Host "  总耗时: $TotalMinutes 分 $TotalSeconds 秒" -ForegroundColor Green
Write-Host ""
Write-Host "下一步操作:" -ForegroundColor Cyan
Write-Host "  1. 查看详细报告: cat $ScriptDir\results\latest_report.txt" -ForegroundColor Green
Write-Host "  2. 清理测试环境: .\cleanup.ps1" -ForegroundColor Green
Write-Host "  3. 调整配置重测: notepad config\tpcc_config.xml; .\benchBase.ps1" -ForegroundColor Green
Write-Host ""
Write-Host "提示: 测试结果已保存在 $ScriptDir\results\ 目录" -ForegroundColor Yellow
Write-Host ""
