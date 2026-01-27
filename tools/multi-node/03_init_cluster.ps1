Param(
    [Alias('m')]
    [string]$ReplicationMode = 'ANY1',
    [Alias('h')]
    [switch]$Help
)

$ErrorActionPreference = 'Stop'

if ($Help) {
    Write-Host "用法: .\03_init_cluster.ps1 -m [ANY1|ANY2|FIRST1|FIRST2|SYNC|ASYNC]"
    exit 0
}

$ReplicationMode = $ReplicationMode.ToUpperInvariant()
if ($ReplicationMode -notmatch '^(ANY[0-9]+|FIRST[0-9]+|SYNC|ASYNC)$') {
    throw "不支持的复制模式 '$ReplicationMode'"
}

Write-Host "[1/6] 发现集群节点 (模式: $ReplicationMode)"

$primaryIp = '172.18.0.10'
$primaryRunning = & docker ps -q -f name=opengauss-primary
if (-not $primaryRunning) {
    throw "未找到主节点"
}

$standbyContainers = @()
$standbyIps = @()
$standbyNames = @()
for ($i = 1; $i -le 10; $i++) {
    $running = & docker ps -q -f "name=opengauss-standby$i"
    if ($running) {
        $standbyContainers += "opengauss-standby$i"
        $standbyIps += "172.18.0.$(10 + $i)"
        $standbyNames += "standby$i"
    }
}

$standbyCount = $standbyContainers.Count
Write-Host "  发现: 1主+$standbyCount 备"

Write-Host "[2/6] 准备主节点"
& docker exec opengauss-primary su - omm -c 'mkdir -p /home/omm/{data,log,archivelog} && chmod 700 /home/omm/data' > $null 2>&1
& docker exec opengauss-primary bash -c 'pkill -9 gaussdb 2>/dev/null || true' > $null 2>&1
Start-Sleep -Seconds 1
& docker exec opengauss-primary su - omm -c 'rm -rf /home/omm/data/*' > $null 2>&1
& docker exec opengauss-primary su - omm -c 'gs_initdb -D /home/omm/data --nodename=primary -w omm_1234' > $null 2>&1
if ($LASTEXITCODE -ne 0) { throw "主节点初始化失败" }
Write-Host "  ✓ 主节点初始化完成"

Write-Host "[3/6] 配置主节点"
$syncStandbyConfig = ''
if ($standbyCount -gt 0) {
    $standbyList = ($standbyNames -join ',')
    switch -Regex ($ReplicationMode) {
        '^ANY' {
            $syncNum = [int]($ReplicationMode -replace '^ANY', '')
            if ($syncNum -gt $standbyCount) { $syncNum = $standbyCount }
            $syncStandbyConfig = "synchronous_standby_names = 'ANY $syncNum($standbyList)'"
        }
        '^FIRST' {
            $syncNum = [int]($ReplicationMode -replace '^FIRST', '')
            if ($syncNum -gt $standbyCount) { $syncNum = $standbyCount }
            $syncStandbyConfig = "synchronous_standby_names = 'FIRST $syncNum($standbyList)'"
        }
        '^SYNC$' {
            $syncStandbyConfig = "synchronous_standby_names = 'ANY $standbyCount($standbyList)'"
        }
        '^ASYNC$' {
            $syncStandbyConfig = "synchronous_standby_names = ''"
        }
    }
} else {
    $syncStandbyConfig = "# synchronous_standby_names = '' # 无备节点"
}

& docker exec opengauss-primary su - omm -c "
    sed -i \"s/^synchronous_standby_names = '\*'/#synchronous_standby_names = '*'/\" /home/omm/data/postgresql.conf
    cat >> /home/omm/data/postgresql.conf << 'EOF'
listen_addresses = '*'
port = 5432
max_connections = 200
password_encryption_type = 1
wal_level = hot_standby
max_wal_senders = 10
wal_keep_segments = 256
hot_standby = on
archive_mode = on
archive_command = 'test ! -f /home/omm/archivelog/%f && cp %p /home/omm/archivelog/%f'
logging_collector = on
log_directory = '/home/omm/log'
EOF
" > $null 2>&1

if ($standbyCount -gt 0) {
    for ($i = 0; $i -lt $standbyIps.Count; $i++) {
        $localPort = 5434 + ($i * 2)
        $localHbPort = 5435 + ($i * 2)
        & docker exec opengauss-primary su - omm -c "echo \"replconninfo$($i+1) = 'localhost=$primaryIp localport=$localPort localheartbeatport=$localHbPort localservice=5432 remotehost=$($standbyIps[$i]) remoteport=$localPort remoteheartbeatport=$localHbPort remoteservice=5432'\" >> /home/omm/data/postgresql.conf" > $null 2>&1
    }
}

& docker exec opengauss-primary su - omm -c "echo \"$syncStandbyConfig\" >> /home/omm/data/postgresql.conf" > $null 2>&1

& docker exec opengauss-primary su - omm -c "
    cat >> /home/omm/data/pg_hba.conf << 'EOF'
local   all             all                                     trust
host    all             all             127.0.0.1/32            trust
host    all             all             172.18.0.0/16           md5
EOF
" > $null 2>&1

foreach ($standbyIp in $standbyIps) {
    & docker exec opengauss-primary su - omm -c "echo 'host    replication     omm             $standbyIp/32          trust' >> /home/omm/data/pg_hba.conf" > $null 2>&1
}
Write-Host "  ✓ 主节点配置完成"

Write-Host "[4/6] 启动主节点"
& docker exec opengauss-primary su - omm -c 'gs_ctl stop -D /home/omm/data -m fast 2>/dev/null || true' > $null 2>&1
Start-Sleep -Seconds 1
& docker exec opengauss-primary su - omm -c 'gs_ctl start -D /home/omm/data -M primary -l /home/omm/log/opengauss.log' > $null 2>&1
if ($LASTEXITCODE -ne 0) { throw "主节点启动失败" }
Start-Sleep -Seconds 3
& docker exec opengauss-primary su - omm -c 'gs_ctl reload -D /home/omm/data' > $null 2>&1
Write-Host "  ✓ 主节点启动完成"

Write-Host "[5/6] 初始化备节点"
if ($standbyCount -eq 0) {
    Write-Host "  跳过: 无备节点"
} else {
    for ($i = 0; $i -lt $standbyContainers.Count; $i++) {
        $standbyContainer = $standbyContainers[$i]
        $standbyName = $standbyNames[$i]
        $standbyIp = $standbyIps[$i]
        Write-Host ("  [{0}/{1}] {2} ... " -f ($i + 1), $standbyCount, $standbyName) -NoNewline

        & docker exec $standbyContainer su - omm -c 'rm -rf /home/omm/data/*' > $null 2>&1

        $logPath = Join-Path $env:TEMP ("backup_${standbyName}.log")
        & docker exec $standbyContainer su - omm -c "gs_basebackup -h $primaryIp -p 5432 -U omm -D /home/omm/data -X stream" 2> $logPath
        if ($LASTEXITCODE -ne 0) {
            Write-Host "❌ 失败"
            Write-Host "错误详情:"
            if (Test-Path $logPath) { Get-Content $logPath | Write-Host }
            throw "备节点初始化失败: $standbyName"
        }

        & docker exec $standbyContainer su - omm -c "
            cat > /home/omm/data/recovery.conf << 'EOF'
standby_mode = 'on'
primary_conninfo = 'host=$primaryIp port=5432 user=omm application_name=$standbyName'
recovery_target_timeline = 'latest'
EOF
            chmod 600 /home/omm/data/recovery.conf
        " > $null 2>&1

        $localPort = 5434 + ($i * 2)
        $localHbPort = 5435 + ($i * 2)
        & docker exec $standbyContainer su - omm -c "
            sed -i '/replconninfo/d; /hot_standby[[:space:]]*=/d; /max_standby_streaming_delay/d; /wal_receiver_status_interval/d; /hot_standby_feedback/d; /application_name[[:space:]]*=/d' /home/omm/data/postgresql.conf
            cat >> /home/omm/data/postgresql.conf << 'EOF'
replconninfo1 = 'localhost=$standbyIp localport=$localPort localheartbeatport=$localHbPort localservice=5432 remotehost=$primaryIp remoteport=$localPort remoteheartbeatport=$localHbPort remoteservice=5432 application_name=$standbyName'
application_name = '$standbyName'
hot_standby = on
hot_standby_feedback = on
max_standby_streaming_delay = 30s
wal_receiver_status_interval = 10s
EOF
        " > $null 2>&1

        if (Test-Path $logPath) { Remove-Item $logPath -Force }
        Write-Host "✓"
    }
}
Write-Host "  ✓ 备节点初始化完成"
Write-Host "✓ 集群初始化完成"
