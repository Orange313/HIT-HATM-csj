Param()

$ErrorActionPreference = 'Stop'

Write-Host "=== openGauss 集群自动验证 ==="
Write-Host ""

$primaryIp = '172.18.0.10'
$standbyCount = 0

$primaryRunning = & docker ps -q -f name=opengauss-primary
if (-not $primaryRunning) {
    throw "验证失败: 未找到主节点"
}

for ($i = 1; $i -le 10; $i++) {
    $running = & docker ps -q -f "name=opengauss-standby$i"
    if ($running) { $standbyCount++ }
}

$syncConfig = & docker exec opengauss-primary su - omm -c "gsql -d postgres -t -c `"SHOW synchronous_standby_names;`"" 2>$null
$syncConfig = ($syncConfig -replace "[\s']", '')

Write-Host "📊 集群配置: 1 主节点 + $standbyCount 备节点"
Write-Host ("🔧 复制模式: {0}" -f ($(if ($syncConfig) { $syncConfig } else { '异步模式' })))
Write-Host ""

$passCount = 0
$failCount = 0
$warnCount = 0

$replMode = 'ASYNC'
$expectedSyncCount = 0
if ($syncConfig) {
    if ($syncConfig -match '^ANY\s*([0-9]+)') {
        $replMode = 'ANY'
        $expectedSyncCount = [int]$Matches[1]
    } elseif ($syncConfig -match '^FIRST\s*([0-9]+)') {
        $replMode = 'FIRST'
        $expectedSyncCount = [int]$Matches[1]
    } elseif ($syncConfig -match '^\*') {
        $replMode = 'SYNC_ALL'
        $expectedSyncCount = $standbyCount
    }
}

Write-Host -NoNewline "🔍 [1/5] 检查主节点状态... "
$primaryStatus = & docker exec opengauss-primary su - omm -c "gs_ctl query -D /home/omm/data" 2>&1
if ($primaryStatus -match "local_role.*Primary" -and $primaryStatus -match "db_state.*Normal") {
    Write-Host "✅ 通过"
    $passCount++
} else {
    Write-Host "❌ 失败"
    $failCount++
}

if ($standbyCount -gt 0) {
    Write-Host -NoNewline "🔍 [2/5] 检查备节点状态... "
    $allOk = $true
    $runningCount = 0
    for ($i = 1; $i -le $standbyCount; $i++) {
        $status = & docker exec "opengauss-standby$i" su - omm -c "gs_ctl query -D /home/omm/data" 2>&1
        if ($status -match "local_role.*Standby" -and $status -match "db_state.*Normal") {
            $runningCount++
        } else {
            $allOk = $false
        }
    }
    if ($allOk) {
        Write-Host "✅ 通过 ($runningCount/$standbyCount)"
        $passCount++
    } else {
        Write-Host "❌ 失败 ($runningCount/$standbyCount)"
        $failCount++
    }
} else {
    Write-Host "🔍 [2/5] 检查备节点状态... ⊘ 跳过 (无备节点)"
}

if ($standbyCount -gt 0) {
    Write-Host -NoNewline "🔍 [3/5] 检查复制连接... "
    $replCount = & docker exec opengauss-primary su - omm -c "gsql -d postgres -t -c `"SELECT COUNT(*) FROM pg_stat_replication;`"" 2>$null
    $replCount = [int]($replCount -replace '\s', '')
    if ($replCount -eq $standbyCount) {
        Write-Host "✅ 通过 ($replCount/$standbyCount)"
        $passCount++
    } else {
        Write-Host "❌ 失败 ($replCount/$standbyCount)"
        $failCount++
    }
} else {
    Write-Host "🔍 [3/5] 检查复制连接... ⊘ 跳过 (无备节点)"
}

if ($standbyCount -gt 0) {
    Write-Host -NoNewline "🔍 [4/5] 检查同步状态... "
    $streamingCount = & docker exec opengauss-primary su - omm -c "gsql -d postgres -t -c `"SELECT COUNT(*) FROM pg_stat_replication WHERE state='Streaming';`"" 2>$null
    $streamingCount = [int]($streamingCount -replace '\s', '')
    if ($streamingCount -eq $standbyCount) {
        Write-Host "✅ 通过 ($streamingCount/$standbyCount Streaming)"
        $passCount++
    } else {
        Write-Host "❌ 失败 ($streamingCount/$standbyCount Streaming)"
        $failCount++
    }
} else {
    Write-Host "🔍 [4/5] 检查同步状态... ⊘ 跳过 (无备节点)"
}

Write-Host -NoNewline "🔍 [5/5] 检查复制模式配置... "
if ($standbyCount -eq 0) {
    Write-Host "⊘ 跳过 (无备节点)"
} elseif ($replMode -eq 'ASYNC') {
    $asyncCount = & docker exec opengauss-primary su - omm -c "gsql -d postgres -t -c `"SELECT COUNT(*) FROM pg_stat_replication WHERE sync_state='Async';`"" 2>$null
    $asyncCount = [int]($asyncCount -replace '\s', '')
    if ($asyncCount -eq $standbyCount) {
        Write-Host "✅ 通过 (异步模式, $asyncCount/$standbyCount Async)"
        $passCount++
    } else {
        Write-Host "❌ 失败 (期望 $standbyCount 个 Async, 实际 $asyncCount)"
        $failCount++
    }
} elseif ($replMode -eq 'ANY') {
    $quorumCount = & docker exec opengauss-primary su - omm -c "gsql -d postgres -t -c `"SELECT COUNT(*) FROM pg_stat_replication WHERE sync_state='Quorum';`"" 2>$null
    $quorumCount = [int]($quorumCount -replace '\s', '')
    if ($quorumCount -ge $expectedSyncCount) {
        Write-Host "✅ 通过 (ANY $expectedSyncCount 模式, $quorumCount 个 Quorum)"
        $passCount++
    } elseif ($quorumCount -gt 0) {
        Write-Host "⚠️  警告 (期望至少 $expectedSyncCount 个 Quorum, 实际 $quorumCount)"
        $warnCount++
    } else {
        Write-Host "❌ 失败 (期望至少 $expectedSyncCount 个 Quorum, 实际 $quorumCount)"
        $failCount++
    }
} elseif ($replMode -eq 'FIRST') {
    $syncCount = & docker exec opengauss-primary su - omm -c "gsql -d postgres -t -c `"SELECT COUNT(*) FROM pg_stat_replication WHERE sync_state='Sync';`"" 2>$null
    $syncCount = [int]($syncCount -replace '\s', '')
    $potentialCount = & docker exec opengauss-primary su - omm -c "gsql -d postgres -t -c `"SELECT COUNT(*) FROM pg_stat_replication WHERE sync_state='Potential';`"" 2>$null
    $potentialCount = [int]($potentialCount -replace '\s', '')
    $totalSync = $syncCount + $potentialCount
    if ($syncCount -eq $expectedSyncCount) {
        Write-Host "✅ 通过 (FIRST $expectedSyncCount 模式, $syncCount Sync + $potentialCount Potential)"
        $passCount++
    } elseif ($totalSync -ge $expectedSyncCount) {
        Write-Host "⚠️  警告 (FIRST $expectedSyncCount, 有 $syncCount Sync + $potentialCount Potential)"
        $warnCount++
    } else {
        Write-Host "❌ 失败 (期望 $expectedSyncCount 个同步备库, 实际 $totalSync)"
        $failCount++
    }
} else {
    if ($syncConfig) {
        Write-Host "✅ 通过 ($syncConfig)"
        $passCount++
    } else {
        Write-Host "⚠️  异步模式"
        $warnCount++
    }
}

Write-Host ""
Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
Write-Host "📋 复制状态详情"
Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

if ($standbyCount -gt 0) {
    & docker exec opengauss-primary su - omm -c "
        gsql -d postgres -c `
        `"SELECT 
            application_name AS 节点,
            client_addr AS IP地址,
            state AS 状态,
            sync_state AS 同步状态,
            sync_priority AS 优先级
        FROM pg_stat_replication
        ORDER BY sync_priority DESC, application_name;`"
    " 2>$null

    Write-Host ""
    Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    Write-Host "📌 同步状态说明"
    Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    switch ($replMode) {
        'ANY' {
            Write-Host "🔹 模式: ANY $expectedSyncCount"
            Write-Host "   - 至少 $expectedSyncCount 个备库确认事务即可提交"
            Write-Host "   - 期望状态: 至少 $expectedSyncCount 个 Quorum"
            Write-Host "   - 说明: openGauss 会将所有符合条件的备库标记为 Quorum"
        }
        'FIRST' {
            Write-Host "🔹 模式: FIRST $expectedSyncCount"
            Write-Host "   - 前 $expectedSyncCount 个备库确认事务才能提交"
            Write-Host "   - 期望状态: $expectedSyncCount 个 Sync (按优先级)"
        }
        'SYNC_ALL' {
            Write-Host "🔹 模式: 全同步"
            Write-Host "   - 所有备库都必须确认事务"
            Write-Host "   - 期望状态: 所有备库为 Sync"
        }
        'ASYNC' {
            Write-Host "🔹 模式: 异步复制"
            Write-Host "   - 主库不等待备库确认"
            Write-Host "   - 期望状态: 所有备库为 Async"
        }
    }
} else {
    Write-Host "（无备节点）"
}

Write-Host ""
Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
Write-Host "📊 验证结果汇总"
Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
Write-Host "✅ 通过: $passCount"
if ($warnCount -gt 0) { Write-Host "⚠️  警告: $warnCount" }
Write-Host "❌ 失败: $failCount"

if ($failCount -eq 0) {
    Write-Host ""
    if ($warnCount -eq 0) {
        Write-Host "🎉 集群验证通过！"
    } else {
        Write-Host "✓ 集群验证通过 (存在 $warnCount 个警告)"
    }
    exit 0
} else {
    Write-Host ""
    Write-Host "⚠️  集群存在问题，请检查失败项"
    exit 1
}
