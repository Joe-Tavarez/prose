# (In the repo since 2026-11-30, unchanged apart from these two lines. Ran from C:\Users\jtava\ablation-batch\restart-all.ps1;
#  its paths are that machine's. See ../REPRODUCE.md.)
# Restarts the IS755 full re-run after a Windows restart. Safe to run at any time: a step whose process is
# already running is skipped, so nothing ever runs twice.
# Order: checks (Ollama, Docker) -> 1 Ollama log mirror -> 2 sandbox batch (start_fix.sh) -> 3 grader
# (grade_fix.ps1) -> 4 redo of fix-r1-roslyn imagesharp-2298 (redo_r1_roslyn.sh) -> 5 redo grader (grade_redo.ps1).
# Log: C:\Users\jtava\ablation-batch\restart.log
$ErrorActionPreference = "Stop"
$dir = "C:\Users\jtava\ablation-batch"
$fb = "\\wsl.localhost\ablation-sandbox\home\runner\ablation\fixbatch"
$mirrorJson = "\\wsl.localhost\ablation-sandbox\home\runner\ablation\ollama\mirror.json"
function Say($m, $color = "Gray") {
    Write-Host $m -ForegroundColor $color
    "$(Get-Date -Format s) $m" | Out-File -Append -Encoding utf8 "$dir\restart.log"
}
function Fail($m) { Say "STOPPED: $m" Red; Say "Nothing after this step was started." Red; exit 1 }
function Running($pattern) {
    @(Get-CimInstance Win32_Process -Filter "Name='wsl.exe' or Name='powershell.exe'" |
      Where-Object { $_.CommandLine -match $pattern -and $_.ProcessId -ne $PID }).Count -gt 0
}
function OllamaUp { try { Invoke-RestMethod http://127.0.0.1:11434/api/version -TimeoutSec 3 } catch { $null } }
function DockerUp { $v = wsl.exe -d Ubuntu -- docker info --format '{{.ServerVersion}}' 2>$null; if ($LASTEXITCODE -eq 0) { "$v".Trim() } }

Say "=== restart-all $(Get-Date -Format s) ===" Cyan

# --- check: Ollama (debug logging on, gpt-oss:20b present) ---
if ([Environment]::GetEnvironmentVariable('OLLAMA_DEBUG', 'User') -ne '1') {
    Fail "OLLAMA_DEBUG is not 1 in the user environment; the runner refuses runs without it (SETUP_NOTES.md)."
}
if (-not (OllamaUp)) {
    Say "Ollama is not running; starting it..." Yellow
    Start-Process "$env:LOCALAPPDATA\Programs\Ollama\ollama app.exe"
    $t = 0; while (-not (OllamaUp) -and $t -lt 90) { Start-Sleep 3; $t += 3 }
}
$v = OllamaUp
if (-not $v) { Fail "Ollama did not answer on 127.0.0.1:11434 within 90 s." }
$tags = (Invoke-RestMethod http://127.0.0.1:11434/api/tags -TimeoutSec 10).models.name
if ($tags -notcontains 'gpt-oss:20b') { Fail "Ollama is up but has no gpt-oss:20b model." }
Say "OK  Ollama $($v.version) running, gpt-oss:20b present, OLLAMA_DEBUG=1" Green

# --- check: Docker (Docker Desktop, used from the Ubuntu distro for grading) ---
if (-not (DockerUp)) {
    Say "Docker is not running; starting Docker Desktop..." Yellow
    Start-Process "$env:LOCALAPPDATA\Programs\DockerDesktop\Docker Desktop.exe"
    $t = 0; while (-not (DockerUp) -and $t -lt 240) { Start-Sleep 5; $t += 5 }
}
$d = DockerUp
if (-not $d) { Fail "Docker did not answer from the Ubuntu distro within 4 min (Docker Desktop's WSL integration?)." }
Say "OK  Docker $d reachable from Ubuntu" Green

if (Test-Path "$fb\PAUSED") { Say "NOTE: the batch is PAUSED ($(Get-Content "$fb\PAUSED")). Steps 2-3 will exit at once; decide before deleting PAUSED." Yellow }

# --- 1 mirror ---
if (Running 'ollama_log_mirror\.ps1') { Say "1 mirror: already running, skipped" }
else {
    Start-Process -WindowStyle Hidden powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','C:\Repos\prose\misc\SWE-Sharp-Bench\ablation\sandbox\ollama_log_mirror.ps1'
    Say "1 mirror: started"
}
# the batch refuses runs unless the mirror heartbeat is fresh, so wait for it
$t = 0; $fresh = $false
while (-not $fresh -and $t -lt 60) {
    try {
        $m = Get-Content $mirrorJson -Raw | ConvertFrom-Json
        $age = ((Get-Date).ToUniversalTime() - [datetime]::Parse($m.utc).ToUniversalTime()).TotalSeconds
        $fresh = ($age -lt 15) -and (-not $m.error)
    } catch { }
    if (-not $fresh) { Start-Sleep 2; $t += 2 }
}
if (-not $fresh) { Fail "the Ollama log mirror heartbeat ($mirrorJson) is not fresh after 60 s." }
Say "OK  mirror heartbeat fresh (ollamaDebug=$($m.ollamaDebug))" Green

# --- 2 batch ---
if (Running 'start_fix\.sh') { Say "2 batch: already running, skipped" }
elseif (Test-Path "$fb\all.done") { Say "2 batch: all nine passes done, skipped" }
else {
    Start-Process -WindowStyle Hidden wsl.exe -ArgumentList '-d','ablation-sandbox','-u','runner','--','bash','-l','/home/runner/ablation/start_fix.sh'
    Say "2 batch: started (resumes; finished runs are skipped)"
}

# --- 3 grader ---
if (Running 'grade_fix\.ps1') { Say "3 grader: already running, skipped" }
else {
    Start-Process -WindowStyle Hidden powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','C:\Users\jtava\ablation-batch\grade_fix.ps1'
    Say "3 grader: started (graded passes are skipped)"
}

# --- 4 redo ---
if (Running 'redo_r1_roslyn\.sh') { Say "4 redo: already running, skipped" }
elseif (Test-Path "$fb\fix-r1-roslyn-redo.done") { Say "4 redo: done, skipped" }
else {
    Start-Process -WindowStyle Hidden wsl.exe -ArgumentList '-d','ablation-sandbox','-u','runner','--','bash','-l','/home/runner/ablation/redo_r1_roslyn.sh'
    Say "4 redo: started (waits for round 3)"
}

# --- 5 redo grader ---
if (Running 'grade_redo\.ps1') { Say "5 redo grader: already running, skipped" }
elseif (Test-Path "$dir\fix-r1-roslyn-redo.graded") { Say "5 redo grader: done, skipped" }
else {
    Start-Process -WindowStyle Hidden powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','C:\Users\jtava\ablation-batch\grade_redo.ps1'
    Say "5 redo grader: started"
}

# (step 6, the second-model pilot, was removed 2026-11-19: the pilot was stopped by the user and abandoned;
#  its data is in prose ablation/results/pilot-second-model/)

Say "=== all steps done. Status: ===" Cyan
wsl.exe -d ablation-sandbox -u runner -- bash -c 'cat ~/ablation/fixbatch/status.log ~/ablation/fixbatch/PAUSED ~/ablation/fixbatch/REDO_FAILED 2>/dev/null; tail -n 2 $(ls -t ~/ablation/fix-r*.log | head -1)'
Get-Content "$dir\grade.log" -Tail 3
