# 容器启动初始化脚本

Write-Host ">>> 开始初始化容器..."

# 切换到 /home 目录
Set-Location /home

# 检查是否已经初始化过 Git 仓库
if (!(Test-Path ".git")) {
    Write-Host ">>> 初始化 Git 仓库..."
    git init

    # 首先尝试从 GitHub 拉取
    Write-Host ">>> 尝试从 GitHub 拉取代码..."
    git remote add origin https://github.com/XCG0/HIT-HATM.git

    $githubPullSuccess = $false
    try {
        git pull origin main 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host ">>> ✓ 成功从 GitHub 拉取代码"
            git checkout -f main
            $githubPullSuccess = $true
        }
    }
    catch {
        $githubPullSuccess = $false
    }

    if (!$githubPullSuccess) {
        Write-Host ">>> ✗ GitHub 拉取失败，尝试使用 Gitee 镜像仓库..."

        # 移除失败的 GitHub remote
        git remote remove origin

        # 添加 Gitee 作为 origin
        git remote add origin https://gitee.com/XuChGu/HIT-HATM.git

        # 使用 --allow-unrelated-histories 和强制覆盖本地文件
        $gitPullOutput = git pull origin main --allow-unrelated-histories 2>&1
        $gitPullOutput | Tee-Object -FilePath "$env:TEMP\git_pull.log"

        if ($LASTEXITCODE -eq 0) {
            Write-Host ">>> ✓ 成功从 Gitee 拉取代码"
            git reset --hard origin/main  # 强制重置到远程分支状态
            git checkout -f main
        }
        else {
            # 检查是否是文件冲突问题
            $logContent = Get-Content "$env:TEMP\git_pull.log" -Raw
            if ($logContent -match "untracked working tree files") {
                Write-Host ">>> 检测到文件冲突，执行强制拉取..."
                git fetch origin main
                git reset --hard origin/main
                git checkout -f main
                Write-Host ">>> ✓ 强制拉取成功"
            }
            else {
                Write-Host ">>> ✗ Gitee 拉取也失败，请检查网络连接"
                Write-Host ">>> 可以手动执行以下命令重试:"
                Write-Host "    cd /home"
                Write-Host "    git fetch origin main"
                Write-Host "    git reset --hard origin/main"
                exit 1
            }
        }
    }

    code /home  # 启动 VS Code 编辑器，打开 /home 目录
}
else {
    Write-Host ">>> Git 仓库已存在，跳过初始化"
}

# 保持容器运行
# PowerShell 中通过保持会话运行来保持容器活动
# 如果在 Docker 容器中，可以使用 Start-Sleep -Seconds ([int]::MaxValue)
# 或者启动交互式 PowerShell 会话
