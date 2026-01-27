Param(
    [Alias('n')]
    [int]$StandbyCount = 2,
    [Alias('h')]
    [switch]$Help
)

$ErrorActionPreference = 'Stop'

if ($Help) {
    Write-Host "用法: .\01_create_containers.ps1 -n [备节点数量]"
    Write-Host "示例: .\01_create_containers.ps1 -n 2  # 创建1主2备"
    exit 0
}

if ($StandbyCount -lt 1 -or $StandbyCount -gt 10) {
    throw "备节点数量必须是 1-10 之间的整数"
}

Write-Host "[1/5] 准备环境 (1主+$StandbyCount 备)"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectRoot = Resolve-Path (Join-Path $ScriptDir '..\..')
$InitScript = Resolve-Path (Join-Path $ProjectRoot 'scripts\init-container.sh')

if (-not (Test-Path $InitScript)) {
    throw "找不到 init-container.sh"
}

$ImageName = 'xcg0/opengauss-openeuler_22.03:xlog_tools'
$imageId = & docker images -q $ImageName
if ($LASTEXITCODE -ne 0 -or -not $imageId) {
    throw "镜像不存在，请运行: docker pull $ImageName"
}

Write-Host "[2/5] 清理旧容器"
& docker stop opengauss-primary *> $null 2>&1
& docker rm opengauss-primary *> $null 2>&1
for ($i = 1; $i -le 10; $i++) {
    & docker stop "opengauss-standby$i" *> $null 2>&1
    & docker rm "opengauss-standby$i" *> $null 2>&1
}
Write-Host "  ✓ 清理完成"

Write-Host "[3/5] 创建网络"
$networkExists = & docker network inspect opengauss-network *> $null 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Host "  - 删除已存在的网络..."
    & docker network rm opengauss-network *> $null 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host "  ⚠ 网络删除失败,可能有容器仍在使用"
        Write-Host "  - 检查并清理相关容器..."
        $containers = & docker ps -a --filter network=opengauss-network --format "{{.Names}}"
        foreach ($container in $containers) {
            Write-Host "    停止容器: $container"
            & docker stop $container *> $null 2>&1
            & docker rm $container *> $null 2>&1
        }
        Write-Host "  - 重新尝试删除网络..."
        & docker network rm opengauss-network *> $null 2>&1
    }
}

$networkExists = & docker network inspect opengauss-network *> $null 2>&1
if ($LASTEXITCODE -ne 0) {
    & docker network create --driver bridge --subnet=172.18.0.0/16 --gateway=172.18.0.1 opengauss-network *> $null
}
Write-Host "  ✓ 网络创建完成"

$totalNodes = 1 + $StandbyCount
$currentNode = 0

Write-Host "[4/5] 创建容器 ($totalNodes 个)"

$currentNode++
Write-Host "  [$currentNode/$totalNodes] primary ... " -NoNewline
& docker run -itd `
    --name opengauss-primary `
    --hostname primary `
    --network opengauss-network `
    --ip 172.18.0.10 `
    --privileged=true `
    -p 127.0.0.1:15432:5432 `
    -v "${InitScript}:/home/init-container.sh:ro" `
    $ImageName `
    bash /home/init-container.sh *> $null
if ($LASTEXITCODE -ne 0) { throw "创建主节点容器失败" }
Write-Host "✓"

for ($i = 1; $i -le $StandbyCount; $i++) {
    $currentNode++
    $standbyIp = "172.18.0.$(10 + $i)"
    $standbyPort = 15432 + $i
    $standbyName = "opengauss-standby$i"

    Write-Host "  [$currentNode/$totalNodes] standby$i ... " -NoNewline
    & docker run -itd `
        --name $standbyName `
        --hostname "standby$i" `
        --network opengauss-network `
        --ip $standbyIp `
        --privileged=true `
        -p "127.0.0.1:${standbyPort}:5432" `
        -v "${InitScript}:/home/init-container.sh:ro" `
        $ImageName `
        bash /home/init-container.sh *> $null
    if ($LASTEXITCODE -ne 0) { throw "创建备节点容器失败: $standbyName" }
    Write-Host "✓"
}

Write-Host "[5/5] 完成"
Write-Host "  ✓ 容器创建完成"
