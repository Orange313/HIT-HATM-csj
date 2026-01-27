Param()

$ErrorActionPreference = 'Stop'

Write-Host "[1/4] 发现集群节点"
$containers = @()
$nodeIps = @()
$nodeNames = @()

$primaryRunning = & docker ps -q -f name=opengauss-primary
if (-not $primaryRunning) {
    throw "未找到主节点"
}
$containers += 'opengauss-primary'
$nodeIps += '172.18.0.10'
$nodeNames += 'primary'

$standbyCount = 0
for ($i = 1; $i -le 10; $i++) {
    $running = & docker ps -q -f "name=opengauss-standby$i"
    if ($running) {
        $containers += "opengauss-standby$i"
        $nodeIps += "172.18.0.$(10 + $i)"
        $nodeNames += "standby$i"
        $standbyCount++
    }
}

Write-Host "  发现: 1主+$standbyCount 备"

Write-Host "[2/4] 配置 SSH 服务"
for ($i = 0; $i -lt $containers.Count; $i++) {
    $container = $containers[$i]
    $nodeName = $nodeNames[$i]
    Write-Host ("  [{0}/{1}] {2} ... " -f ($i + 1), $containers.Count, $nodeName) -NoNewline

    & docker exec $container bash -c '
        command -v sshd &> /dev/null || yum install -y openssh-server openssh-clients > /dev/null 2>&1
        [ -f /etc/ssh/ssh_host_rsa_key ] || ssh-keygen -A > /dev/null 2>&1
        /usr/sbin/sshd 2>/dev/null || true
        mkdir -p ~/.ssh
        [ -f ~/.ssh/id_rsa ] || ssh-keygen -t rsa -b 2048 -N "" -f ~/.ssh/id_rsa > /dev/null 2>&1
        cat > ~/.ssh/config << "EOF"
Host *
    StrictHostKeyChecking no
    UserKnownHostsFile=/dev/null
    LogLevel ERROR
EOF
        chmod 600 ~/.ssh/config
    ' > $null 2>&1

    Write-Host "✓"
}

Write-Host "[3/4] 配置 root 互信"
$rootPubKeys = @()
for ($i = 0; $i -lt $containers.Count; $i++) {
    $rootPubKeys += (& docker exec $containers[$i] cat /root/.ssh/id_rsa.pub 2>$null)
}

for ($i = 0; $i -lt $containers.Count; $i++) {
    $container = $containers[$i]
    $nodeName = $nodeNames[$i]
    Write-Host ("  [{0}/{1}] {2} ... " -f ($i + 1), $containers.Count, $nodeName) -NoNewline

    & docker exec $container bash -c 'mkdir -p ~/.ssh && > ~/.ssh/authorized_keys' > $null 2>&1
    foreach ($pubkey in $rootPubKeys) {
        & docker exec $container bash -c "echo '$pubkey' >> ~/.ssh/authorized_keys" > $null 2>&1
    }
    & docker exec $container bash -c 'chmod 600 ~/.ssh/authorized_keys' > $null 2>&1
    Write-Host "✓"
}

Write-Host "[4/4] 配置 omm 互信"
for ($i = 0; $i -lt $containers.Count; $i++) {
    & docker exec $containers[$i] bash -c 'su - omm -c "
        mkdir -p ~/.ssh
        [ -f ~/.ssh/id_rsa ] || ssh-keygen -t rsa -b 2048 -N \"\" -f ~/.ssh/id_rsa > /dev/null 2>&1
        cat > ~/.ssh/config << \"EOF\"
Host *
    StrictHostKeyChecking no
    UserKnownHostsFile=/dev/null
    LogLevel ERROR
EOF
        chmod 600 ~/.ssh/config
    "' > $null 2>&1
}

$ommPubKeys = @()
for ($i = 0; $i -lt $containers.Count; $i++) {
    $ommPubKeys += (& docker exec $containers[$i] su - omm -c "cat ~/.ssh/id_rsa.pub" 2>$null)
}

for ($i = 0; $i -lt $containers.Count; $i++) {
    $container = $containers[$i]
    $nodeName = $nodeNames[$i]
    Write-Host ("  [{0}/{1}] {2} ... " -f ($i + 1), $containers.Count, $nodeName) -NoNewline

    & docker exec $container su - omm -c 'mkdir -p ~/.ssh && > ~/.ssh/authorized_keys' > $null 2>&1
    foreach ($pubkey in $ommPubKeys) {
        & docker exec $container su - omm -c "echo '$pubkey' >> ~/.ssh/authorized_keys" > $null 2>&1
    }
    & docker exec $container su - omm -c 'chmod 600 ~/.ssh/authorized_keys' > $null 2>&1
    Write-Host "✓"
}

Write-Host "✓ SSH 互信配置完成"
