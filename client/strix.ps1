<#
.SYNOPSIS
  strix - use the Strix Halo box from any project (Windows client; client/strix is the Linux/macOS one).

.DESCRIPTION
  The box runs one "mode" at a time (only one fits in its 128 GB):
    qwen     Qwen3.8-Flash-Next for coding (opencode model strix/Qwen3.8-Flash-Next-UD-Q4_K_XL)
    re       Dual-model RE stack: Qwen4-35B-A3B Q8_0 (:18080, 262K) +
             Qwen3.8-27B Q8_0 (:18081, 131K) running side-by-side (alias: dual-re)
    content  Qwen4-35B-A3B + ComfyUI images: what content-gen uses (boot default;
             old name: inkling)
    video    ComfyUI alone, for LTX-2.3 video clips

  Every command makes sure the SSH tunnel is up (in the background, reconnecting
  after sleep or Wi-Fi drops) and waits until the model is really loaded.

    strix status              what's loaded, tunnel state, box memory
    strix qwen                switch to Qwen3.8-Flash-Next and wait until it answers (~70 s)
    strix re                  switch to dual-RE mode (Qwen4 Q8_0 + Qwen3.8-27B Q8_0)
    strix content             switch back to Qwen4 + ComfyUI (strix inkling still works)
    strix video               ComfyUI alone (content-gen --animate does this itself)
    strix code [args]         ensure Qwen, then open opencode on it in this folder
                              (strix code run "msg" for a one-shot prompt)
    strix re-code [args]      ensure dual-RE mode, then open opencode on Qwen4 Q8_0
                              (with strix-deep/Qwen3.8-27B-Q8_0 available via /models)
    strix tunnel [start|stop|status]
    strix opencode-config     print the opencode provider block for your global config
    strix delete-files <sha256>...
                              delete the box's copies of these files (ComfyUI outputs
                              and uploads, matched by content); content-gen uses this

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
$LlmUrl       = 'http://127.0.0.1:18080/v1'
$DeepLlmUrl   = 'http://127.0.0.1:18081/v1'
$ComfyUrl     = 'http://127.0.0.1:8188'
$QwenId       = 'Qwen3.8-Flash-Next-UD-Q4_K_XL'
$ContentId    = 'Qwen4-35B-A3B'
$RePrimaryId  = 'Qwen4-35B-A3B-Q8_0'
$ReDeepId     = 'Qwen3.8-27B-Q8_0'
$StateDir = Join-Path $env:LOCALAPPDATA 'strix'
$PidFile  = Join-Path $StateDir 'tunnel.pid'
$LogFile  = Join-Path $StateDir 'tunnel.log'

$cmd = if ($args.Count -gt 0) { [string]$args[0] } else { 'help' }
$rest = @($args | Select-Object -Skip 1)
$Force = $false
$rest = @($rest | Where-Object { if ($_ -in '-Force', '--force') { $script:Force = $true; $false } else { $true } })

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

function Get-LoadedModel([string]$url = $LlmUrl) {
    $m = Get-Json "$url/models"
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
            -o ServerAliveCountMax=3 -L 18080:127.0.0.1:18080 -L 18081:127.0.0.1:18081 -L 8188:127.0.0.1:8188 -L 8189:127.0.0.1:8189 "$BoxUser@$BoxHost" 2>&1 |
            ForEach-Object { Add-Content $LogFile "[$(Get-Date -Format s)] ssh: $_" }   # plain text, not PS error records
        Add-Content $LogFile "[$(Get-Date -Format s)] tunnel dropped (exit $LASTEXITCODE), retrying in 5 s"
        Start-Sleep -Seconds 5
    }
}

# ---- modes ----------------------------------------------------------------

function Test-ModeReady([string]$mode) {
    switch ($mode) {
        'qwen'    { return (Get-LoadedModel) -eq $QwenId }
        're'      { return ((Get-LoadedModel $LlmUrl) -eq $RePrimaryId) -and ((Get-LoadedModel $DeepLlmUrl) -eq $ReDeepId) }
        'content' { return ((Get-LoadedModel) -eq $ContentId) -and (Test-ComfyUp) }
        'video'   { return (-not (Get-LoadedModel)) -and (Test-ComfyUp) }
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
    $limit = if ($mode -in 'qwen', 're') { 300 } else { 180 }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-ModeReady $mode)) {
        if ($sw.Elapsed.TotalSeconds -gt $limit) {
            $unitHint = switch ($mode) {
                'content' { 'llama-qwen4' }
                'video'   { 'comfyui' }
                're'      { 'llama-qwen4-q8 -u llama-qwen38-27b' }
                default   { "gufo-$mode" }
            }
            throw "$mode didn't answer within $limit s. On the box: journalctl --user -u $unitHint -n 30"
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
    "name": "Strix Halo (Primary :18080)",
    "options": { "baseURL": "$LlmUrl" },
    "models": {
      "$RePrimaryId": { "name": "Qwen4 35B-A3B Q8_0 (Strix Halo, re mode)", "limit": { "context": 262144, "output": 32768 } },
      "$ContentId": { "name": "Qwen4 35B-A3B Q4_K_M (Strix Halo, content mode)", "limit": { "context": 131072, "output": 32768 } },
      "$QwenId": { "name": "Qwen3.8 Flash Next (Strix Halo, qwen mode)", "limit": { "context": 262144, "output": 32768 } }
    }
  },
  "strix-deep": {
    "npm": "@ai-sdk/openai-compatible",
    "name": "Strix Halo (Deep RE :18081)",
    "options": { "baseURL": "$DeepLlmUrl" },
    "models": {
      "$ReDeepId": { "name": "Qwen3.8 27B Q8_0 Dense (Strix Halo, re mode)", "limit": { "context": 131072, "output": 32768 } }
    }
  }
}
"@
}

function Invoke-OpencodeOnModel([string]$defaultModel, [object[]]$opencodeArgs) {
    # opencode v2's TUI has no --model flag, and its shared background server
    # ignores per-call config. So: a private --standalone server, plus an extra
    # config (provider + default model) merged over your own. Works on a PC with
    # no opencode setup at all, and leaves your global default model alone.
    if (-not (Get-Command opencode -ErrorAction SilentlyContinue)) { throw "opencode isn't installed (https://opencode.ai)" }
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    $cfg = Join-Path $StateDir 'opencode-strix.json'
    Set-Content -Path $cfg -Encoding ASCII -Value ('{ "$schema": "https://opencode.ai/config.json", "model": "' +
        $defaultModel + '", "provider": ' + (Get-OpencodeProvider) + ' }')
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
        $m = Get-LoadedModel $LlmUrl
        Write-Host ("LLM :18080 {0}" -f $(if ($m) { $m } else { 'none answering' }))
        $m2 = Get-LoadedModel $DeepLlmUrl
        if ($m2) { Write-Host ("LLM :18081 {0}" -f $m2) }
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
    { $_ -in 're', 'dual-re' } {
        Switch-Mode 're'
        Write-Step "dual-RE ready: :18080 ($RePrimaryId) + :18081 ($ReDeepId). Run: strix re-code"
    }
    { $_ -in 'content', 'inkling' } { Switch-Mode 'content' }
    'video'      { Switch-Mode 'video' }
    'code'       { Switch-Mode 'qwen'; Invoke-OpencodeOnModel "strix/$QwenId" $rest }
    're-code'    { Switch-Mode 're'; Invoke-OpencodeOnModel "strix/$RePrimaryId" $rest }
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
    'delete-files' {
        $hashes = @($rest | ForEach-Object { "$_".ToLower() })
        if ($hashes.Count -eq 0 -or ($hashes | Where-Object { $_ -notmatch '^[0-9a-f]{64}$' })) {
            throw "usage: strix delete-files <sha256> [<sha256> ...]"
        }
        Invoke-Box ("~/strix-setup/delete-outputs.sh " + ($hashes -join ' ')) | Write-Output
    }
    default      { Get-Help $PSCommandPath -Detailed | Out-Host }
}
