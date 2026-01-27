Param(
    [Alias('n')]
    [int]$StandbyCount = 2,
    [Alias('m')]
    [string]$ReplicationMode = 'ANY1',
    [Alias('s')]
    [string]$OnlyStep = '',
    [Alias('y')]
    [switch]$AutoConfirm,
    [Alias('h')]
    [switch]$Help
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ToolsDir = Resolve-Path (Join-Path $ScriptDir '..\tools')

function Show-Help {
    Write-Host @"
openGauss 多节点集群一键部署脚本 (PowerShell)

用法: .\multi-node.ps1 [选项]

选项:
    -n NUMBER   备节点数量 (1-10)，默认: 2
    -m MODE     复制模式，默认: ANY1
    -s STEP     仅执行指定步骤 (1-5 或 start/stop/restart)，默认执行全部步骤
    -y          所有步骤自动确认，不提示
    -h          显示帮助

可执行的步骤:
    1 或 create    - 创建 Docker 容器和网络
    2 或 ssh       - 配置 SSH 免密登录
    3 或 init      - 初始化集群
    4 或 start     - 启动集群
    5 或 verify    - 验证集群
    stop           - 停止集群
    restart        - 重启集群
"@
}

function Confirm-Step {
    Param(
        [int]$StepNum,
        [string]$StepName,
        [string]$StepDesc
    )
    if ($AutoConfirm) { return $true }

    Write-Host "请选择操作:"
    Write-Host "  [C] 继续执行 (默认)"
    Write-Host "  [S] 跳过此步骤"
    Write-Host "  [Q] 退出部署"

    while ($true) {
        $choice = Read-Host "请输入选择 [C/s/q]"
        switch ($choice.ToLowerInvariant()) {
            '' { return $true }
            'c' { return $true }
            's' { return $false }
            'q' { Write-Host "✗ 用户取消部署"; exit 0 }
            default { Write-Host "无效选择，请输入 C、S 或 Q" }
        }
    }
}

function Execute-Script {
    Param(
        [int]$StepNum,
        [string]$ScriptName,
        [string]$StepDesc,
        [hashtable]$ArgsMap = @{}
    )
    $scriptPath = Join-Path $ToolsDir ("multi-node\" + $ScriptName)
    Write-Host ""
    Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    Write-Host "步骤 ${StepNum}: $ScriptName"
    Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    Write-Host "  描述: $StepDesc"

    if (-not (Confirm-Step -StepNum $StepNum -StepName $ScriptName -StepDesc $StepDesc)) {
        Write-Host "⊘ 跳过步骤 ${StepNum}: $ScriptName"
        return
    }

    if (-not (Test-Path $scriptPath)) {
        throw "脚本不存在: $scriptPath"
    }

    Write-Host "正在执行..."
    & $scriptPath @ArgsMap
    if ($LASTEXITCODE -ne 0) {
        throw "步骤 $StepNum 失败"
    }
    Write-Host "✓ 步骤 $StepNum 完成"
}

function Execute-SingleStep {
    Param(
        [string]$Step
    )
    switch ($Step.ToLowerInvariant()) {
        '1' { $script = '01_create_containers.ps1'; $desc = '创建 Docker 容器和网络配置'; $args = @{ StandbyCount = $StandbyCount } }
        'create' { $script = '01_create_containers.ps1'; $desc = '创建 Docker 容器和网络配置'; $args = @{ StandbyCount = $StandbyCount } }
        '2' { $script = '02_setup_ssh.ps1'; $desc = '配置节点间 SSH 免密登录'; $args = @{} }
        'ssh' { $script = '02_setup_ssh.ps1'; $desc = '配置节点间 SSH 免密登录'; $args = @{} }
        '3' { $script = '03_init_cluster.ps1'; $desc = '初始化数据库集群和主备复制'; $args = @{ ReplicationMode = $ReplicationMode } }
        'init' { $script = '03_init_cluster.ps1'; $desc = '初始化数据库集群和主备复制'; $args = @{ ReplicationMode = $ReplicationMode } }
        '4' { $script = '04_start_cluster.ps1'; $desc = '启动所有数据库节点'; $args = @{} }
        'start' { $script = '04_start_cluster.ps1'; $desc = '启动所有数据库节点'; $args = @{} }
        '5' { $script = '05_verify_cluster.ps1'; $desc = '验证集群状态和复制功能'; $args = @{} }
        'verify' { $script = '05_verify_cluster.ps1'; $desc = '验证集群状态和复制功能'; $args = @{} }
        'stop' { $script = '06_stop_cluster.ps1'; $desc = '停止所有数据库节点'; $args = @{} }
        'restart' {
            Write-Host "执行集群重启 (停止 -> 启动)"
            Execute-SingleStep -Step 'stop'
            Start-Sleep -Seconds 2
            Execute-SingleStep -Step 'start'
            return
        }
        default { throw "无效步骤: $Step" }
    }

    $AutoConfirm = $true
    Execute-Script -StepNum 1 -ScriptName $script -StepDesc $desc -ArgsMap $args
}

if ($Help) {
    Show-Help
    exit 0
}

$ReplicationMode = $ReplicationMode.ToUpperInvariant()

if ($OnlyStep) {
    Execute-SingleStep -Step $OnlyStep
    exit 0
}

Clear-Host
Write-Host ""
Write-Host "╔════════════════════════════════════════════════╗"
Write-Host "      openGauss 多节点集群自动部署工具"
Write-Host "╚════════════════════════════════════════════════╝"
Write-Host ""
Write-Host "  📦 集群规模: 1主 + $StandbyCount 备"
Write-Host "  🔄 复制模式: $ReplicationMode"
Write-Host "  ⚡ 确认模式: " -NoNewline
if ($AutoConfirm) { Write-Host "自动确认" } else { Write-Host "手动确认" }
Write-Host ""

if (-not $AutoConfirm) {
    Read-Host "按 Enter 开始部署，Ctrl+C 取消"
} else {
    Write-Host "[自动模式] 开始部署..."
}

$startTime = Get-Date

try {
    Execute-Script -StepNum 1 -ScriptName '01_create_containers.ps1' -StepDesc '创建 Docker 容器和网络配置' -ArgsMap @{ StandbyCount = $StandbyCount }
    Execute-Script -StepNum 2 -ScriptName '02_setup_ssh.ps1' -StepDesc '配置节点间 SSH 免密登录'
    Execute-Script -StepNum 3 -ScriptName '03_init_cluster.ps1' -StepDesc '初始化数据库集群和主备复制' -ArgsMap @{ ReplicationMode = $ReplicationMode }
    Execute-Script -StepNum 4 -ScriptName '04_start_cluster.ps1' -StepDesc '启动所有数据库节点'
    Execute-Script -StepNum 5 -ScriptName '05_verify_cluster.ps1' -StepDesc '验证集群状态和复制功能'
}
catch {
    Write-Host "✗ 部署失败: $($_.Exception.Message)"
    exit 1
}

$duration = [int]((Get-Date) - $startTime).TotalSeconds
Write-Host ""
Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
Write-Host "🎉 集群部署成功！"
Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
Write-Host ""
Write-Host "  ⏱️  部署耗时: $duration 秒"
Write-Host "  🏗️  集群规模: 1 主节点 + $StandbyCount 备节点"
Write-Host "  🔄 复制模式: $ReplicationMode"
Write-Host ""
