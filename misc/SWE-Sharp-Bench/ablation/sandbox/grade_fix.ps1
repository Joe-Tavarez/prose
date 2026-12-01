# (In the repo since 2026-11-30, unchanged apart from these two lines. Ran from C:\Users\jtava\ablation-batch\grade_fix.ps1;
#  its paths are that machine's. See ../REPRODUCE.md.)
# Grades each pass of the full re-run (fix-r1..r3 x text/roslyn/roslyn-enforced) as soon as the sandbox batch
# writes ~/ablation/fixbatch/<run id>.done. Safe to re-run: graded passes (<id>.graded here) are skipped.
# Stops when ~/ablation/fixbatch/PAUSED exists or all nine are graded. Log: C:\Users\jtava\ablation-batch\grade.log
$dir = "C:\Users\jtava\ablation-batch"
$log = "$dir\grade.log"
$fb = "\\wsl.localhost\ablation-sandbox\home\runner\ablation\fixbatch"
function Log($m) { "$(Get-Date -Format s) $m" | Out-File -Append -Encoding utf8 $log }
$passes = @()
foreach ($r in 1..3) { foreach ($c in @(@("text", "text"), @("roslyn", "roslyn"), @("enforced", "roslyn-enforced"))) {
    $passes += , @("fix-r$r-$($c[0])", $c[1]) } }

Log "fix: grader started"
foreach ($p in $passes) {
    $id, $cond = $p
    if (Test-Path "$dir\$id.graded") { continue }
    while (-not (Test-Path "$fb\$id.done")) {
        if (Test-Path "$fb\PAUSED") { Log "fix: batch paused ($(Get-Content "$fb\PAUSED")); grader stops"; exit 1 }
        Start-Sleep -Seconds 300
    }
    $pred = "$dir\$id.json"
    Copy-Item "\\wsl.localhost\ablation-sandbox\home\runner\ablation\runs\$id\$cond\predictions.json" $pred  # byte-exact
    Log "$id predictions copied ($((Get-Item $pred).Length) bytes); grading"
    $cmd = "cd /mnt/c/Repos/prose/misc/SWE-Sharp-Bench/harness && .venv/bin/python -m swe_sharp_bench.cli " +
           "--dataset_name data/tasks/sample.json --predictions_path /mnt/c/Users/jtava/ablation-batch/$id.json " +
           "--run_id $id --namespace '' --max_workers 3 > /mnt/c/Users/jtava/ablation-batch/$id.grade.log 2>&1; echo exit `$?"
    $r = wsl.exe -d Ubuntu -- bash -lc $cmd
    Log "$id graded: $r (report: harness\openhands-1.16.0__gpt-oss-20b__$cond.$id.json)"
    if ("$r" -match "exit 0") { Get-Date -Format s | Out-File "$dir\$id.graded" }
}
Log "fix: all nine passes graded"
