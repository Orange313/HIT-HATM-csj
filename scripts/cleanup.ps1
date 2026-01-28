# 容器清理脚本 - 在打包镜像前执行
# 用途：保留 openGauss 运行和 GDB 调试功能，删除不必要的文件

Write-Host "========== 开始清理容器 =========="

# 1. 清理编译产物和源代码（保留已安装的二进制文件）
Write-Host "清理编译源码和临时文件..."
if (Test-Path "/home/openGauss/openGauss-server") {
    # 保留安装目录，删除源码和编译中间文件
    Set-Location /home/openGauss/openGauss-server

    # 删除指定目录
    $dirsToRemove = @(".git", "binarylibs", "build", "simpleInstall",
                      "openGauss-third_party", "openGauss-third_party_binarylibs")
    foreach ($dir in $dirsToRemove) {
        if (Test-Path $dir) {
            Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # 删除特定扩展名的文件
    Get-ChildItem -Recurse -File | Where-Object {
        $_.Extension -in @('.o', '.a', '.la', '.pyc')
    } | Remove-Item -Force -ErrorAction SilentlyContinue

    # 删除 __pycache__ 目录
    Get-ChildItem -Recurse -Directory -Filter "__pycache__" |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}

# 2. 清理 yum/dnf 缓存
Write-Host "清理包管理器缓存..."
try {
    & yum clean all 2>$null
} catch {
    try {
        & dnf clean all 2>$null
    } catch {
        Write-Host "无法清理包管理器缓存（yum/dnf 不可用）" -ForegroundColor Yellow
    }
}

if (Test-Path "/var/cache/yum") {
    Remove-Item -Path "/var/cache/yum/*" -Recurse -Force -ErrorAction SilentlyContinue
}
if (Test-Path "/var/cache/dnf") {
    Remove-Item -Path "/var/cache/dnf/*" -Recurse -Force -ErrorAction SilentlyContinue
}

# 3. 清理日志文件（保留日志目录结构）
Write-Host "清理日志文件..."
if (Test-Path "/var/log") {
    Get-ChildItem -Path "/var/log" -Recurse -File | Where-Object {
        $_.Extension -in @('.log', '.old', '.gz')
    } | Remove-Item -Force -ErrorAction SilentlyContinue

    # 清空特定日志文件
    $logFiles = @("/var/log/messages", "/var/log/secure")
    foreach ($logFile in $logFiles) {
        if (Test-Path $logFile) {
            Clear-Content -Path $logFile -ErrorAction SilentlyContinue
        }
    }
}

# 4. 清理临时文件
Write-Host "清理临时文件..."
$tempDirs = @("/tmp/*", "/var/tmp/*", "/root/.cache/*", "/Demo/build/*")
foreach ($tempDir in $tempDirs) {
    if (Test-Path (Split-Path $tempDir -Parent)) {
        Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 重新创建 Demo/build 目录
if (!(Test-Path "/Demo/build")) {
    New-Item -Path "/Demo/build" -ItemType Directory -Force | Out-Null
}

# 5. 清理不必要的文档和手册
Write-Host "清理文档和手册..."
$docDirs = @("/usr/share/doc/*", "/usr/share/man/*", "/usr/share/info/*", "/usr/share/locale/*")
foreach ($docDir in $docDirs) {
    if (Test-Path (Split-Path $docDir -Parent)) {
        Remove-Item -Path $docDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 6. 清理不必要的开发工具（保留 GDB 和必要工具）
Write-Host "保留 GDB，清理其他不必要的开发工具..."
# 列出要保留的包
$KeepPackages = "gdb gcc g++ make cmake git"
Write-Host "保留的工具: $KeepPackages"

# 列出可以删除的开发工具（根据实际情况调整）
# 注意：不要删除 openGauss 运行依赖的库
# yum remove -y autoconf automake libtool  # 如果确定不需要可以删除

# 7. 清理 pip 缓存
Write-Host "清理 Python pip 缓存..."
if (Test-Path "/root/.cache/pip") {
    Remove-Item -Path "/root/.cache/pip/*" -Recurse -Force -ErrorAction SilentlyContinue
}

# 8. 清理 bash 历史
Write-Host "清理命令历史..."
$historyFiles = @("/root/.bash_history", "/home/omm/.bash_history")
foreach ($historyFile in $historyFiles) {
    if (Test-Path $historyFile) {
        Clear-Content -Path $historyFile -ErrorAction SilentlyContinue
    }
}

# PowerShell 历史清理
if (Test-Path (Get-PSReadlineOption).HistorySavePath) {
    Clear-Content -Path (Get-PSReadlineOption).HistorySavePath -ErrorAction SilentlyContinue
}

# 9. 清理 openGauss 相关（保留运行必需）
Write-Host "清理 openGauss 非必要文件..."
# 清理 openGauss 日志（如果不需要历史日志）
if (Test-Path "/home/omm/data/pg_log") {
    # 只保留最近7天日志
    $sevenDaysAgo = (Get-Date).AddDays(-7)
    Get-ChildItem -Path "/home/omm/data/pg_log" -File |
        Where-Object { $_.LastWriteTime -lt $sevenDaysAgo } |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

# 清理数据库临时文件
if (Test-Path "/home/omm/data/base/pgsql_tmp") {
    Remove-Item -Path "/home/omm/data/base/pgsql_tmp/*" -Recurse -Force -ErrorAction SilentlyContinue
}

# 10. 清理下载的安装包
Write-Host "清理下载的安装包..."
$packageExtensions = @('*.tar.gz', '*.zip', '*.rpm')
foreach ($ext in $packageExtensions) {
    Get-ChildItem -Path "/root" -Filter $ext |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

# 11. 清理 git 配置和缓存
Write-Host "清理 git 配置和缓存..."
try {
    & git config --global --unset credential.helper 2>$null
    & git config --global --unset user.name 2>$null
    & git config --global --unset user.email 2>$null
} catch {
    # 忽略错误
}

$gitConfigFiles = @("/root/.gitconfig", "/root/.git-credential-cache")
foreach ($gitFile in $gitConfigFiles) {
    if (Test-Path $gitFile) {
        Remove-Item -Path $gitFile -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 12. 统计清理效果
Write-Host ""
Write-Host "========== 清理完成 =========="
Write-Host "当前磁盘使用情况："

# 在 Linux 上显示磁盘使用情况
if ($IsLinux -or $IsMacOS) {
    & df -h /
    Write-Host ""
    Write-Host "各目录大小："
    & du -sh /home/* 2>$null
    & du -sh /var/log 2>$null
    & du -sh /usr/share 2>$null
}
else {
    # Windows 环境
    Get-PSDrive -PSProvider FileSystem |
        Where-Object { $_.Root -eq "C:\" } |
        Select-Object Name, @{Name="Used(GB)";Expression={[math]::Round($_.Used/1GB,2)}},
                      @{Name="Free(GB)";Expression={[math]::Round($_.Free/1GB,2)}} |
        Format-Table -AutoSize
}

Write-Host ""
Write-Host "========== 重要提示 =========="
Write-Host "1. 请验证 openGauss 数据库是否正常运行"
Write-Host "2. 请验证 GDB 是否可用: gdb --version"
Write-Host "3. 确认无误后再执行 docker commit"
