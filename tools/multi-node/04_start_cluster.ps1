Param()

$ErrorActionPreference = 'Stop'

Write-Host "[1/4] 发现并启动停止的容器"

$primaryExists = & docker ps -a -q -f name=opengauss-primary
if (-not $primaryExists) {
    throw "未找到主节点容器"
}

$primaryRunning = & docker ps -q -f name=opengauss-primary
if (-not $primaryRunning) {
    Write-Host "  主节点容器已停止，正在启动容器..."
    & docker start opengauss-primary > $null
    Start-Sleep -Seconds 3
    Write-Host "  ✓ 主节点容器已启动"
} else {
    Write-Host "  ✓ 主节点容器运行中"
}

$standbyContainers = @()
for ($i = 1; $i -le 10; $i++) {
    $exists = & docker ps -a -q -f "name=opengauss-standby$i"
    if ($exists) {
        $standbyContainers += "opengauss-standby$i"
        $running = & docker ps -q -f "name=opengauss-standby$i"
        if (-not $running) {
            Write-Host "  备节点容器 opengauss-standby$i 已停止，正在启动容器..."
            & docker start "opengauss-standby$i" > $null
            Start-Sleep -Seconds 2
            Write-Host "  ✓ opengauss-standby$i 容器已启动"
        }
    }
}

$standbyCount = $standbyContainers.Count
Write-Host "  发现: 1主+$standbyCount 备"

Write-Host "[2/4] 启动主节点数据库"
$primaryState = & docker exec opengauss-primary su - omm -c "gs_ctl query -D /home/omm/data 2>&1"
if ($primaryState -match 'db_state.*Normal') {
    Write-Host "  ✓ 主节点数据库已在运行"
} else {
    Write-Host "  主节点数据库已停止，正在启动..."
    & docker exec opengauss-primary su - omm -c "gs_ctl start -D /home/omm/data -M primary > /dev/null 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "主节点数据库启动失败" }
    Start-Sleep -Seconds 2
    Write-Host "  ✓ 主节点数据库启动完成"
}

if ($standbyCount -gt 0) {
    Write-Host "[3/4] 启动备节点数据库 ($standbyCount 个)"
    for ($i = 0; $i -lt $standbyContainers.Count; $i++) {
        $standbyName = $standbyContainers[$i]
        Write-Host ("  [{0}/{1}] {2} ... " -f ($i + 1), $standbyCount, $standbyName) -NoNewline
        $standbyState = & docker exec $standbyName su - omm -c "gs_ctl query -D /home/omm/data 2>&1"
        if ($standbyState -match 'db_state.*Normal') {
            Write-Host "已运行 ✓"
        } else {
            & docker exec $standbyName su - omm -c "gs_ctl build -D /home/omm/data -M standby > /dev/null 2>&1; gs_ctl start -D /home/omm/data -M standby > /dev/null 2>&1" > $null 2>&1
            if ($LASTEXITCODE -ne 0) { Write-Host "❌ 失败"; continue }
            Start-Sleep -Seconds 1
            Write-Host "✓"
        }
    }
} else {
    Write-Host "[3/4] 跳过备节点启动 (无备节点)"
}

Write-Host "[4/4] 验证集群状态"
Start-Sleep -Seconds 2
& docker exec opengauss-primary su - omm -c "gs_ctl query -D /home/omm/data" | Select-String -Pattern "db_state|static_connections" | ForEach-Object { $_.Line }

Write-Host "✓ 集群启动完成"
