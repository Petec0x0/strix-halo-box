<#
.SYNOPSIS
  strix - use the Strix Halo box from any project (Windows client; client/strix is the Linux/macOS one).

.DESCRIPTION
  The box runs one "mode" at a time (only one fits in its 128 GB):
    qwen     Qwen3.8-Flash-Next for coding (opencode model strix/Qwen3.8-Flash-Next-UD-Q4_K_XL)
    inkling  Inkling-2-Mini + ComfyUI images: what content-gen uses (boot default)
    video    ComfyUI alone, for LTX-2.3 video clips
    deepseek DeepSeek V4.1 Flash Coder, experimental: ~3 min to load, 2-3x slower
             than Qwen, needs disk swap on the box (opencode model
             strix/DeepSeek-V4.1-Flash-1017-Coder)

  Every command makes sure the SSH tunnel is up (in the background, reconnecting
  after sleep or Wi-Fi drops) and waits until the model is really loaded.

    strix status              what's loaded, tunnel state, box memory
    strix qwen                switch to Qwen and wait until it answers (~70 s)
    strix inkling             switch back to Inkling + ComfyUI
    strix video               ComfyUI alone (content-gen --animate does this itself)
    strix deepseek            switch to DeepSeek and wait until it answers (~3 min)
    strix code [args]         ensure Qwen, then open opencode on it in this folder
                              (strix code run "msg" for a one-shot prompt)
    strix code -DeepSeek      the same on DeepSeek instead of Qwen
    strix tunnel [start|stop|status]
    strix opencode-config     print the opencode provider block for your global config

  Add -Force to switch even while ComfyUI is rendering (it would kill that job).
  Settings: ~\.config\strix\config (written by client\install.ps1), overridden by
  $env:STRIX_HOST, $env:STRIX_USER, $env:STRIX_KEY.

  Installed by client\install.ps1 into ~\.local\bin; source: the strix-halo-box repo.
#>
$ErrorActionPreference = 'Stop'

$ConfFile = Join-Path $env:USERPROFILE '.config\strix\config'
function Get-Conf([string]$name) {
    if (-not (Test-Path $ConfFile)) { return $null }
    $line = Get-Content $ConfFile | Where-Object { $_ -like "$name=*" } | Select-Object -Last 1
    if ($line) { return $line.Substring($name.Length + 1).Trim() }
    return $null
}
$BoxHost = if ($env:STRIX_HOST) { $env:STRIX_HOST } else { Get-Conf 'STRIX_HOST' }
$BoxUser = if ($env:STRIX_USER) { $env:STRIX_USER } else { Get-Conf 'STRIX_USER' }
$Key     = if ($env:STRIX_KEY)  { $env:STRIX_KEY }  else { Get-Conf 'STRIX_KEY' }
if ($Key -and $Key.StartsWith('~')) { $Key = Join-Path $env:USERPROFILE $Key.Substring(1).TrimStart('/', '\') }
$LlmUrl   = 'http://127.0.0.1:18080/v1'
$ComfyUrl = 'http://127.0.0.1:8188'
$QwenId    = 'Qwen3.8-Flash-Next-UD-Q4_K_XL'
$InklingId = 'Inkling-2-Mini'
$DeepSeekId = 'DeepSeek-V4.1-Flash-1017-Coder'
$StateDir = Join-Path $env:LOCALAPPDATA 'strix'
$PidFile  = Join-Path $StateDir 'tunnel.pid'
$LogFile  = Join-Path $StateDir 'tunnel.log'

$cmd = if ($args.Count -gt 0) { [string]$args[0] } else { 'help' }
$rest = @($args | Select-Object -Skip 1)
$Force = $false
$DeepSeek = $false
$rest = @($rest | Where-Object {
    if ($_ -in '-Force', '--force') { $script:Force = $true; $false }
    elseif ($_ -in '-DeepSeek', '--deepseek') { $script:DeepSeek = $true; $false }
    else { $true } })

function Write-Step([string]$msg) { Write-Host "strix: $msg" }

function Assert-Configured {
    if (-not ($BoxHost -and $BoxUser -and $Key)) {
        throw "not configured - run client\install.ps1 -BoxHost <ip> -User <name> -Key <path> (or set STRIX_HOST/STRIX_USER/STRIX_KEY)"
    }
    if (-not (Test-Path $Key)) { throw "SSH key $Key not found - see 'Add this PC' in the strix-halo-box README" }
}

function Invoke-Box([string]$remoteCmd) {
    Assert-Configured
    $ErrorActionPreference = 'Continue'   # PowerShell 5.1 would turn ssh's stderr into a terminating error
    $out = & ssh -i $Key -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 "$BoxUser@$BoxHost" $remoteCmd 2>&1 |
        ForEach-Object { "$_" }
    if ($LASTEXITCODE -ne 0) {
        throw "Can't run '$remoteCmd' on $BoxUser@$BoxHost (ssh exit $LASTEXITCODE): $($out -join ' ')`n" +
              "Is the box on and reachable? If its IP changed: `$env:STRIX_HOST = '<new ip>'"
    }
    return $out
}

function Get-Json([string]$url, [int]$timeout = 5) {
    try { return Invoke-RestMethod -Uri $url -TimeoutSec $timeout -UseBasicParsing } catch { return $null }
}

function Get-LoadedModel {
    $m = Get-Json "$LlmUrl/models"
    if ($m -and $m.data) { return [string]$m.data[0].id }
    return $null
}

function Test-ComfyUp { return [bool](Get-Json "$ComfyUrl/system_stats") }

function Get-ComfyBusy {
    $q = Get-Json "$ComfyUrl/queue"
    if (-not $q) { return 0 }
    return @($q.queue_running).Count + @($q.queue_pending).Count
}

# ---- tunnel ---------------------------------------------------------------

function Get-TunnelListener {
    Get-NetTCPConnection -LocalPort 18080 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
}

function Get-ManagedTunnel {
    if (-not (Test-Path $PidFile)) { return $null }
    $p = Get-Process -Id ([int](Get-Content $PidFile -Raw)) -ErrorAction SilentlyContinue
    if ($p -and $p.ProcessName -match 'powershell|pwsh') { return $p }
    return $null
}

function Start-Tunnel {
    if (Get-TunnelListener) { return }   # ours, or one started by hand
    Assert-Configured
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    # A loop that's already running (e.g. retrying a dropped connection) is left
    # to reconnect -- starting another would orphan it.
    $p = Get-ManagedTunnel
    if (-not $p) {
        $p = Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList @(
            '-NoProfile', '-File', "`"$PSCommandPath`"", 'tunnel-run')
        Set-Content -Path $PidFile -Value $p.Id
    }
    for ($i = 0; $i -lt 20; $i++) {
        Start-Sleep -Milliseconds 500
        if (Get-TunnelListener) { Write-Step "tunnel up (background, pid $($p.Id))"; return }
    }
    throw "The tunnel isn't up yet (its background loop keeps retrying; 'strix tunnel stop' ends it). " +
          "Last lines of $LogFile`n$((Get-Content $LogFile -Tail 5 -ErrorAction SilentlyContinue) -join "`n")"
}

function Stop-Tunnel {
    $p = Get-ManagedTunnel
    if (-not $p) {
        $l = Get-TunnelListener
        if ($l) { Write-Step "the tunnel on port 18080 wasn't started by strix (pid $($l.OwningProcess)); close its window to stop it" }
        else { Write-Step 'no tunnel running' }
        return
    }
    Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Stop-Process -Id $p.Id -Force
    Remove-Item $PidFile -ErrorAction SilentlyContinue
    Write-Step 'tunnel stopped'
}

function Invoke-TunnelLoop {   # runs hidden, started by Start-Tunnel
    $ErrorActionPreference = 'Continue'   # an ssh warning on stderr must never end the loop
    while ($true) {
        Add-Content $LogFile "[$(Get-Date -Format s)] connecting to $BoxUser@$BoxHost"
        & ssh -N -i $Key -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ExitOnForwardFailure=yes -o ServerAliveInterval=15 `
            -o ServerAliveCountMax=3 -L 18080:127.0.0.1:18080 -L 8188:127.0.0.1:8188 "$BoxUser@$BoxHost" 2>&1 |
            ForEach-Object { Add-Content $LogFile "[$(Get-Date -Format s)] ssh: $_" }   # plain text, not PS error records
        Add-Content $LogFile "[$(Get-Date -Format s)] tunnel dropped (exit $LASTEXITCODE), retrying in 5 s"
        Start-Sleep -Seconds 5
    }
}

# ---- modes ----------------------------------------------------------------

function Test-ModeReady([string]$mode) {
    switch ($mode) {
        'qwen'    { return (Get-LoadedModel) -eq $QwenId }
        'inkling' { return ((Get-LoadedModel) -eq $InklingId) -and (Test-ComfyUp) }
        'video'   { return (-not (Get-LoadedModel)) -and (Test-ComfyUp) }
        'deepseek' { return (Get-LoadedModel) -eq $DeepSeekId }
    }
}

function Switch-Mode([string]$mode) {
    Start-Tunnel
    if (Test-ModeReady $mode) { Write-Step "$mode is already loaded and answering"; return }
    $busy = Get-ComfyBusy
    if ($busy -gt 0 -and $mode -ne 'video' -and -not $Force) {
        throw "ComfyUI is busy ($busy job(s) - probably a content-gen render). Switching to $mode would " +
              "kill it. Wait for it to finish, or add -Force."
    }
    Write-Step "switching the box to $mode..."
    Invoke-Box "~/strix-setup/llm-switch.sh $mode" | Out-Null
    $limit = switch ($mode) { 'qwen' { 300 } 'deepseek' { 600 } default { 180 } }
    $unit = switch ($mode) { 'deepseek' { 'llama-deepseek' } 'video' { 'comfyui' } default { "gufo-$mode" } }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-ModeReady $mode)) {
        if ($sw.Elapsed.TotalSeconds -gt $limit) {
            throw "$mode didn't answer within $limit s. On the box: journalctl --user -u $unit -n 30"
        }
        Write-Host -NoNewline '.'
        Start-Sleep -Seconds 3
    }
    if ($sw.Elapsed.TotalSeconds -ge 3) { Write-Host '' }
    Write-Step ("{0} ready after {1:N0} s" -f $mode, $sw.Elapsed.TotalSeconds)
}

function Get-OpencodeProvider {   # the provider block, as JSON
    return @"
{
  "strix": {
    "npm": "@ai-sdk/openai-compatible",
    "name": "Strix Halo (Gufo)",
    "options": { "baseURL": "$LlmUrl" },
    "models": {
      "$InklingId": { "name": "Inkling 2 Mini (Strix Halo)", "limit": { "context": 131072, "output": 32768 } },
      "$QwenId": { "name": "Qwen3.8 Flash Next (Strix Halo)", "limit": { "context": 262144, "output": 32768 } },
      "$DeepSeekId": { "name": "DeepSeek V4.1 Flash Coder (Strix Halo)", "limit": { "context": 65536, "output": 16384 } }
    }
  }
}
"@
}

function Invoke-OpencodeOn([string]$model, [object[]]$opencodeArgs) {
    # opencode v2's TUI has no --model flag, and its shared background server
    # ignores per-call config. So: a private --standalone server, plus an extra
    # config (provider + default model) merged over your own. Works on a PC with
    # no opencode setup at all, and leaves your global default model alone.
    if (-not (Get-Command opencode -ErrorAction SilentlyContinue)) { throw "opencode isn't installed (https://opencode.ai)" }
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    $cfg = Join-Path $StateDir "opencode-$model.json"
    Set-Content -Path $cfg -Encoding ASCII -Value ('{ "$schema": "https://opencode.ai/config.json", "model": "strix/' +
        $model + '", "provider": ' + (Get-OpencodeProvider) + ' }')
    $old = $env:OPENCODE_CONFIG
    $env:OPENCODE_CONFIG = $cfg
    try {
        if ($opencodeArgs.Count -gt 0 -and $opencodeArgs[0] -eq 'run') {
            & opencode run --standalone @($opencodeArgs | Select-Object -Skip 1)
        } else {
            & opencode --standalone @opencodeArgs
        }
    } finally {
        if ($null -eq $old) { Remove-Item Env:OPENCODE_CONFIG -ErrorAction SilentlyContinue } else { $env:OPENCODE_CONFIG = $old }
    }
}

function Show-Status {
    $l = Get-TunnelListener
    $managed = Get-ManagedTunnel
    if ($l) {
        $who = if ($managed) { "strix background tunnel, pid $($managed.Id)" } else { "started by hand, pid $($l.OwningProcess)" }
        Write-Host "tunnel     up ($who)"
    } else { Write-Host 'tunnel     down (any strix command starts it)' }
    try {
        foreach ($line in (Invoke-Box '~/strix-setup/llm-switch.sh status; free -g | grep ^Mem:')) {
            if ($line -match '^Mem:\s+(\d+)\s+(\d+)') { Write-Host "memory     $($Matches[2]) of $($Matches[1]) GB used" }
            else { Write-Host $line }
        }
    } catch { Write-Host "box        unreachable: $($_.Exception.Message.Split("`n")[0])" }
    if ($l) {
        $m = Get-LoadedModel
        Write-Host ("LLM        {0}" -f $(if ($m) { $m } else { 'none answering' }))
        $comfy = if (Test-ComfyUp) { "up, $(Get-ComfyBusy) job(s) queued/running" } else { 'not answering' }
        Write-Host "ComfyUI    $comfy"
    }
}

switch ($cmd) {
    'status'     { Show-Status }
    'qwen'       {
        Switch-Mode 'qwen'
        Write-Step "in a project folder run: strix code   (or in opencode pick strix/$QwenId with /models)"
    }
    'inkling'    { Switch-Mode 'inkling' }
    'video'      { Switch-Mode 'video' }
    'deepseek'   {
        Switch-Mode 'deepseek'
        Write-Step "in a project folder run: strix code -DeepSeek   (or in opencode pick strix/$DeepSeekId with /models)"
    }
    'code'       {
        if ($DeepSeek) { Switch-Mode 'deepseek'; Invoke-OpencodeOn $DeepSeekId $rest }
        else { Switch-Mode 'qwen'; Invoke-OpencodeOn $QwenId $rest }
    }
    'tunnel'     {
        $sub = if ($rest.Count -gt 0) { $rest[0] } else { 'start' }
        switch ($sub) {
            'start'  { Start-Tunnel; if (Get-TunnelListener) { Write-Step 'tunnel is up' } }
            'stop'   { Stop-Tunnel }
            'status' { Show-Status }
            default  { throw "usage: strix tunnel [start|stop|status]" }
        }
    }
    'tunnel-run' { Assert-Configured; Invoke-TunnelLoop }
    'opencode-config' { Write-Output '"provider":'; Write-Output (Get-OpencodeProvider) }
    default      { Get-Help $PSCommandPath -Detailed | Out-Host }
}
