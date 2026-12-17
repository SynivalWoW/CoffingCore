#requires -version 5.1
[CmdletBinding()]
param(
    [string]$Config,
    [string]$Executable,
    [int]$Wait = 120,
    [switch]$Check,
    [switch]$NoWait
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Root = Split-Path -Parent $PSCommandPath
if (-not $Config) { $Config = Join-Path $script:Root 'configs\worldserver.conf' }
if (-not $Executable) { $Executable = Join-Path $script:Root 'worldserver.exe' }

function Stop-Launch([string]$Message, [int]$Code) {
    Write-Host $Message
    exit $Code
}

function Read-WorldServerConfig([string]$Path) {
    $values = @{}
    $text = (Get-Content -LiteralPath $Path -Raw).TrimStart([char]0xFEFF)
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^\s*([A-Za-z0-9_.]+)\s*=\s*(.*?)\s*$') {
            $values[$Matches[1]] = $Matches[2].Trim().Trim('"')
        }
    }
    $values
}

function Get-PortHolders([int]$Port) {
    if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
        return @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | ForEach-Object {
            [pscustomobject]@{ Address = [string]$_.LocalAddress; Owner = [int]$_.OwningProcess }
        })
    }
    return @(netstat -ano -p tcp | ForEach-Object {
        if ($_ -match '^\s*TCP\s+(\S+):(\d+)\s+\S+\s+LISTENING\s+(\d+)\s*$' -and [int]$Matches[2] -eq $Port) {
            [pscustomobject]@{ Address = $Matches[1]; Owner = [int]$Matches[3] }
        }
    })
}

function Describe-Process([int]$Id) {
    $proc = Get-Process -Id $Id -ErrorAction SilentlyContinue
    if (-not $proc) { return ("pid {0}  <process not accessible>" -f $Id) }
    $started = 'unknown'
    try { $started = $proc.StartTime.ToString('yyyy-MM-dd HH:mm:ss') } catch { }
    return ("pid {0}  {1}  started {2}  rss {3:N0} MB" -f `
        $Id, $proc.ProcessName, $started, ($proc.WorkingSet64 / 1MB))
}

function Format-Process($Proc) { "  process  " + (Describe-Process $Proc.Id) }

function Format-Listener($Holder, [int]$Port, [string]$Label) {
    "  {0}  {1}:{2}  {3}" -f $Label, $Holder.Address, $Port, (Describe-Process $Holder.Owner)
}

function Test-BindConflict([string]$Address, [string]$Bind) {
    if ($Bind -eq '0.0.0.0' -or $Bind -eq '::' -or $Bind -eq '*') { return $true }
    if ($Address -eq '0.0.0.0' -or $Address -eq '::' -or $Address -eq '*') { return $true }
    return ($Address -eq $Bind)
}

function Show-LogTail([string]$Root) {
    $log = Join-Path $Root 'Server.log'
    if (-not (Test-Path -LiteralPath $log)) { return }
    $tail = @(Get-Content -LiteralPath $log -Tail 400 -ErrorAction SilentlyContinue)
    $failed = @($tail | Select-String -Pattern 'StartNetwork failed|Failed to initialize network' -ErrorAction SilentlyContinue)
    if ($failed.Count -gt 0) {
        Write-Host '  log says the network start failed:'
        foreach ($hit in $failed) { Write-Host ('  ' + $hit.Line) }
    }
    Write-Host '  --- Server.log (last 8 lines) ---'
    foreach ($line in @($tail | Select-Object -Last 8)) { Write-Host ('  ' + $line) }
}

if (-not (Test-Path -LiteralPath $Executable)) { Stop-Launch "missing executable: $Executable" 1 }
if (-not (Test-Path -LiteralPath $Config)) { Stop-Launch "missing config: $Config" 1 }

$conf = Read-WorldServerConfig $Config
$port = 0
if ($conf.ContainsKey('WorldServerPort')) { [void][int]::TryParse($conf['WorldServerPort'], [ref]$port) }
if ($port -lt 1 -or $port -gt 65535) { Stop-Launch "config: WorldServerPort is not a valid port ($Config)" 1 }
$bind = '0.0.0.0'
if ($conf.ContainsKey('BindIP') -and $conf['BindIP']) { $bind = $conf['BindIP'] }

$bindAddress = $bind
if ($bind -notmatch '^[0-9a-fA-F:.]+$') {
    try {
        $resolved = @([System.Net.Dns]::GetHostAddresses($bind) | Where-Object { $_.AddressFamily -eq 'InterNetwork' })
        if ($resolved.Count -gt 0) { $bindAddress = $resolved[0].IPAddressToString }
    } catch { }
}

$mutex = New-Object System.Threading.Mutex($false, 'CoffingQuest-Worldserver-Launcher')
$acquired = $false
try { $acquired = $mutex.WaitOne(0) }
catch [System.Threading.AbandonedMutexException] { $acquired = $true }
if (-not $acquired) {
    $mutex.Dispose()
    Stop-Launch 'REFUSED: another launcher is already starting the server.' 2
}

try {
    $exeName = [System.IO.Path]::GetFileNameWithoutExtension($Executable)
    $running = @(Get-Process -Name $exeName -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID })
    $holders = @(Get-PortHolders $port)
    $conflicts = @($holders | Where-Object { Test-BindConflict $_.Address $bindAddress })
    $advisory = @($holders | Where-Object { -not (Test-BindConflict $_.Address $bindAddress) })

    if ($running.Count -gt 0 -or $conflicts.Count -gt 0) {
        Write-Host ("REFUSED: a second {0} must not start (bind {1}:{2})." -f $exeName, $bind, $port)
        foreach ($proc in $running) { Write-Host (Format-Process $proc) }
        foreach ($holder in $conflicts) { Write-Host (Format-Listener $holder $port 'listener') }
        foreach ($holder in $advisory) { Write-Host (Format-Listener $holder $port 'note    ') }
        $owners = @(@($running | ForEach-Object { $_.Id }) + @($conflicts | ForEach-Object { $_.Owner }) | Sort-Object -Unique)
        if ($owners.Count -gt 0) {
            Write-Host 'Nothing was started. Stop the holder first:'
            foreach ($owner in $owners) { Write-Host ("  taskkill /F /PID {0}" -f $owner) }
        }
        exit 2
    }

    foreach ($holder in $advisory) { Write-Host (Format-Listener $holder $port 'note    ') }
    if ($Check) {
        Write-Host ("OK: {0}:{1} is free, no {2} running. Would start {3}" -f $bind, $port, $exeName, $Executable)
        exit 0
    }

    $before = @(Get-Process -Name $exeName -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    $command = '/c start "CoffingQuest worldserver" "{0}"' -f $Executable
    Start-Process -FilePath $env:ComSpec -ArgumentList $command -WorkingDirectory $script:Root | Out-Null

    $launched = @()
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 250
        $launched = @(Get-Process -Name $exeName -ErrorAction SilentlyContinue |
            Where-Object { $before -notcontains $_.Id -and $_.Id -ne $PID })
        if ($launched.Count -gt 0) { break }
    }
    if ($launched.Count -eq 0) {
        Show-LogTail $script:Root
        Stop-Launch "FAILED: no $exeName process appeared after launch." 4
    }

    $primary = $null
    $primaryStart = [datetime]::MinValue
    foreach ($proc in $launched) {
        $start = $null
        try { $start = $proc.StartTime } catch { }
        if ($null -ne $start -and ($null -eq $primary -or $start -gt $primaryStart)) {
            $primary = $proc
            $primaryStart = $start
        }
    }
    if ($null -eq $primary) {
        $exited = @($launched | Select-Object -First 1)[0]
        Write-Host ("EXITED  pid {0} stopped before binding {1}:{2}" -f $exited.Id, $bind, $port)
        Show-LogTail $script:Root
        exit 4
    }
    Write-Host ("STARTED  pid {0}  {1}  (not yet bound)" -f $primary.Id, $primary.ProcessName)
    if ($NoWait) { exit 0 }

    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $listener = $null
    while ($clock.Elapsed.TotalSeconds -lt $Wait) {
        Start-Sleep -Seconds 2
        $liveIds = @(Get-Process -Name $exeName -ErrorAction SilentlyContinue |
            Where-Object { $before -notcontains $_.Id } | ForEach-Object { $_.Id })
        if ($liveIds.Count -eq 0) { break }
        $listener = @(Get-PortHolders $port | Where-Object { $liveIds -contains $_.Owner }) | Select-Object -First 1
        if ($listener) { break }
    }

    $liveIds = @(Get-Process -Name $exeName -ErrorAction SilentlyContinue |
        Where-Object { $before -notcontains $_.Id } | ForEach-Object { $_.Id })
    if ($liveIds.Count -eq 0) {
        Write-Host ("EXITED  pid {0} stopped before binding {1}:{2}" -f $primary.Id, $bind, $port)
        Show-LogTail $script:Root
        exit 4
    }
    if (-not $listener) {
        Write-Host ("NOT LISTENING  no {0} bound {1}:{2} within {3}s" -f $exeName, $bind, $port, $Wait)
        Show-LogTail $script:Root
        exit 4
    }

    Write-Host ("LISTENING  {0}:{1}  pid {2}  after {3:N0}s" -f `
        $listener.Address, $port, $listener.Owner, $clock.Elapsed.TotalSeconds)
    exit 0
}
finally {
    [void]$mutex.ReleaseMutex()
    $mutex.Dispose()
}
