Param()

$ErrorActionPreference = 'Stop'

Write-Host "[1/3] 发现集群节点"
$standbyContainers = @()
$standbyNames = @()

$primaryExists = $false
$primaryRunning = & docker ps -q -f name=opengauss-primary
if ($primaryRunning) {
    $primaryExists = $true
    Write-Host "  ✓ 主节点: opengauss-primary"
}

for ($i = 1; $i -le 10; $i++) {
    $containerName = "opengauss-standby$i"
    $running = & docker ps -q -f "name=$containerName"
    if ($running) {
        $standbyContainers += $containerName
        $standbyNames += "standby$i"
        Write-Host "  ✓ 备节点$i: $containerName"
    }
}

$standbyCount = $standbyContainers.Count
if (-not $primaryExists -and $standbyCount -eq 0) {
    Write-Host "  没有发现任何运行中的集群节点"
    Write-Host ""
    Write-Host "✓ 集群已停止"
    exit 0
}

Write-Host "  发现: 1主+$standbyCount 备"

if ($standbyCount -gt 0) {
    Write-Host "[2/3] 停止备节点数据库 ($standbyCount 个)"
    for ($i = $standbyContainers.Count - 1; $i -ge 0; $i--) {
        $container = $standbyContainers[$i]
        $standbyName = $standbyNames[$i]
        Write-Host ("  [{0}/{1}] {2} ... " -f ($standbyCount - $i), $standbyCount, $standbyName) -NoNewline
        & docker exec $container su - omm -c "gs_ctl stop -D /home/omm/data -m fast" > $null 2>&1
        Write-Host "✓"
    }
} else {
    Write-Host "[2/3] 跳过备节点停止 (无备节点)"
}

if ($primaryExists) {
    Write-Host "[3/3] 停止主节点数据库"
    & docker exec opengauss-primary su - omm -c "gs_ctl stop -D /home/omm/data -m fast" > $null 2>&1
    Write-Host "  ✓ 主节点停止完成"
}

Write-Host "✓ 集群停止完成"
