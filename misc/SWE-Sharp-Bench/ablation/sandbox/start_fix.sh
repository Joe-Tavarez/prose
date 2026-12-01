#!/bin/bash
# (In the repo since 2026-11-30, unchanged apart from these two lines. Ran as ~/ablation/start_fix.sh in the sandbox;
#  REPRODUCE.md step 7.)
# Full re-run after the context budget fix (started 2026-11-17): 3 rounds x (text, roslyn, roslyn-enforced),
# one run id per pass, settings ~/ablation/openhands-gpt-oss-20b-ctx48k. Same command resumes after a restart
# (finished passes and finished runs are skipped).
# Per pass: if more than 3 runs are bad (invalid: Ollama cut / condenser check; or refused: sandbox probe,
# Ollama log mirror), stop after the current task and write ~/ablation/fixbatch/PAUSED. Delete PAUSED to go on.
# Writes ~/ablation/fixbatch/<run id>.done after each complete pass (the Windows grader waits for these),
# ~/ablation/fixbatch/status.log (one line per pass) and ~/ablation/fixbatch/all.done at the end.
F=~/ablation/fixbatch
mkdir -p $F
cd ~/ablation/runner || exit 1
if [ -f $F/PAUSED ]; then echo "paused: $(cat $F/PAUSED)"; exit 1; fi
OH=~/ablation/openhands-gpt-oss-20b-ctx48k
MAX_BAD=3

bad_count() {  # prints: <bad> <done> <details>
python3 - "$1" "$2" <<'EOF'
import json, glob, os, sys
run, cond = sys.argv[1:]
bad, n, why = 0, 0, []
for f in glob.glob(os.path.expanduser(f"~/ablation/runs/{run}/{cond}/*/run.json")):
    r = json.load(open(f)); n += 1
    err = r.get("error") or ""
    if r.get("invalid"):
        bad += 1; why.append(f"{r['instance_id']}: invalid {'; '.join(r['invalid'])[:120]}")
    elif "sandbox check failed" in err or "Ollama" in err:
        bad += 1; why.append(f"{r['instance_id']}: refused {err[:120]}")
print(bad, n, " | ".join(why))
EOF
}

for spec in "fix-r1-text text" "fix-r1-roslyn roslyn" "fix-r1-enforced roslyn-enforced" \
            "fix-r2-text text" "fix-r2-roslyn roslyn" "fix-r2-enforced roslyn-enforced" \
            "fix-r3-text text" "fix-r3-roslyn roslyn" "fix-r3-enforced roslyn-enforced"; do
  set -- $spec; RUN=$1; COND=$2; L=~/ablation/$RUN.log
  [ -f $F/$RUN.done ] && continue
  echo "=== start $(date -Is) ===" >> $L
  python3 run_tasks.py --run-id $RUN --conditions $COND --openhands $OH >> $L 2>&1 &
  PID=$!
  paused=""
  while kill -0 $PID 2>/dev/null; do
    sleep 20
    read b n why < <(bad_count $RUN $COND)
    if [ "$b" -gt $MAX_BAD ]; then
      # stop after the current task: wait for the next task header (or the end), then kill the runner
      h=$(grep -c '^\S* \[[0-9]*/36\]' $L)
      while kill -0 $PID 2>/dev/null && [ "$(grep -c '^\S* \[[0-9]*/36\]' $L)" -le "$h" ]; do sleep 2; done
      kill -9 $PID 2>/dev/null; sleep 2
      find /srv/ablation/work -mindepth 1 -maxdepth 1 -user "$(id -un)" -exec rm -rf {} + 2>/dev/null
      paused="$(date -Is) $RUN: $b bad runs of $n (> $MAX_BAD): $why"
      break
    fi
  done
  wait $PID 2>/dev/null; rc=$?
  read b n why < <(bad_count $RUN $COND)
  if [ -n "$paused" ]; then
    echo "=== PAUSED $paused ===" >> $L; echo "$paused" > $F/PAUSED; echo "PAUSED $paused" >> $F/status.log; exit 1
  fi
  echo "=== exit $rc $(date -Is) ===" >> $L
  if [ "$rc" -ne 0 ] || [ "$n" -ne 36 ]; then
    msg="$(date -Is) $RUN: runner exit $rc with $n/36 runs done; see $L"
    echo "$msg" > $F/PAUSED; echo "STOPPED $msg" >> $F/status.log; exit 1
  fi
  echo "$(date -Is) $RUN done: 36 runs, $b bad${why:+: $why}" >> $F/status.log
  date -Is > $F/$RUN.done
done
date -Is > $F/all.done
