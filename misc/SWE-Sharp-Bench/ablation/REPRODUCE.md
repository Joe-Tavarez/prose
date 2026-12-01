# Reproducing the IS755 Roslyn ablation

This guide shows how to rerun the experiment: OpenHands with gpt-oss:20b on 36 SWE-Sharp-Bench tasks, under three
conditions (text, roslyn, roslyn-enforced), three repeats each. It also covers testing the agents' patches and
rebuilding the tables in `results/final/`. [SETUP_NOTES.md](SETUP_NOTES.md) is the full lab notebook: why each choice was made,
bugs found along the way, and caveats. This file is just the steps.

## Overview

Steps 1 to 6 are one-time setup. A run then has three stages:

| Stage | Step | Where | What happens | Output |
|---|---|---|---|---|
| Agent runs | 7 | `ablation-sandbox` | The agent works on each task and its changes are saved as a patch. No tests run here. | `predictions.json` per pass |
| Testing | 8 | `Ubuntu` + Docker | The harness applies each patch in the task's Docker image and runs the task's tests. | Test report: which tasks are resolved |
| Analysis | 9 | sandbox, then `Ubuntu` | Run records and test reports are combined into the tables. | `results/final/` |

## What you need

| Part | Version used | Where |
|---|---|---|
| This repo | `harness-fixes` (runner, harness fixes, analysis, results) | github.com/Joe-Tavarez/prose |
| Roslyn API + MCP server + AGENTS.md | `main` @ 4bb048a (API built from 67f289a; 4bb048a only changes AGENTS.md) | github.com/Joe-Tavarez/RoslynAnalyzerApi |
| OpenHands CLI | 1.16.0 (openhands-sdk/tools 1.21.0, litellm 1.109.1; full pin list in `sandbox/oh-freeze.txt`) | PyPI, via `uv` |
| Model | `gpt-oss:20b` in Ollama, context 65,536, `OLLAMA_DEBUG=1` | ollama.com |
| Testing | SWE-Sharp-Bench harness (`harness/`, swebench 3.0.0), Docker images built locally | this repo |
| .NET | SDKs 6.0.428, 7.0.410, 8.0.428, 9.0.321, 10.0.404, plus the exact SDK each task's harness image uses (`harness_sdk.json`) | dot.net |

Hardware and OS used: Windows 11 with WSL2, one 16 GB GPU (gpt-oss:20b fits fully: 12.8 GB), and Docker
Desktop with WSL integration. Two WSL distros are involved:
- **`Ubuntu`:** testing the patches (Docker) and the analysis's second step.
- **`ablation-sandbox`:** all agent runs. The agent has no Windows drive, no Windows interop, and a firewall that
  only allows Ollama and the Roslyn ports.

A full rerun (9 passes x 36 tasks) took about 1.5 days on this machine: 3 to 4.5 hours per pass, plus testing.

## 1. Windows side

1. Install Ollama and set `OLLAMA_DEBUG=1` in the user environment. The runner refuses to start without it: it
   reads Ollama's debug log to detect prompts Ollama truncated.
2. Run Ollama with a 65,536-token context, then `ollama pull gpt-oss:20b`. To check the context:
   `curl localhost:11434/api/ps`.
3. Install Docker Desktop, with WSL integration enabled for `Ubuntu`.
4. Clone both repos to `C:\Repos` (that is, `/mnt/c/Repos` in WSL):
   - `git clone -b harness-fixes https://github.com/Joe-Tavarez/prose C:\Repos\prose`
   - `git clone https://github.com/Joe-Tavarez/RoslynAnalyzerApi C:\Repos\RoslynAnalyzerApi`

## 2. Test environment (`Ubuntu` distro)

```bash
cd /mnt/c/Repos/prose/misc/SWE-Sharp-Bench/harness
uv venv --python 3.12 .venv && uv pip install --python .venv/bin/python -e .   # swebench==3.0.0
.venv/bin/python -m swe_sharp_bench.convert_csv_to_json      # -> data/tasks/swe-sharp-bench.json (150 tasks)
.venv/bin/python scripts/select_sample.py --size 36 --seed 755   # -> data/tasks/sample.{json,txt}
```

`harness/data/` is gitignored, because `sample.json` holds the gold patches. The sample is deterministic: 36
tasks from 17 repos, seed 755. spectre-console-1303 is excluded at analysis time, not here: its harness image
fails even for the gold patch (.NET 7.0.100 NuGet bug), which leaves 35 tasks in the results.

Optional check that the test images work: run step 8b with `--predictions_path gold --run_id gold-all-36`, which
tests the real fixes. 35 of 36 should resolve; spectre-console-1303 is the one that fails.

## 3. .NET SDKs

In WSL, install the five SDKs listed above into `~/.dotnet`. Then install the per-task exact SDKs:
`ablation/install_sdks.sh` installs one isolated root per version listed in `harness_sdk.json`, each with the
6.0 and 7.0 runtimes, mirroring the harness images. `harness_sdk.py` regenerates `harness_sdk.json` from the
harness's own version map.

## 4. The sandbox distro

Create a new WSL distro named `ablation-sandbox` (Ubuntu 26.04 was used). Then, from `ablation/sandbox/`:

1. **As root:** `provision_root.sh`. This sets up packages, the `runner` user (uid 1000) and the `agent` user
   (uid 1001), the directories under `/srv/ablation`, and the probe binary (instructions in the script).
2. **Copy prepared files:** copy the SDK roots, `~/.dotnet`, the NuGet package folder (`/srv/nuget`) and the repo
   cache from `Ubuntu` with a tar pipe. This keeps the bits identical to the tested dry runs; see SETUP_NOTES
   "Sandbox".
3. **As runner:** `setup_runner.sh sandbox/oh-freeze.txt`. This:
   - builds RoslynAnalyzerApi `main` into `/opt/roslyn` and records the commit in `/opt/roslyn/COMMIT`;
   - clones prose `harness-fixes` to `~/src/prose`, linked from `~/ablation/runner`;
   - copies `harness/data/tasks/*.json`;
   - installs OpenHands 1.16.0 pinned to `oh-freeze.txt`. It prints "OpenHands env identical to the tested one"
     when the pins match.
4. **As root:** `provision_root.sh --lock`, then `wsl --terminate ablation-sandbox` from Windows. After this the
   sandbox has no `/mnt/c` and no interop. Never unregister binfmt handlers in this distro: they are shared by every
   WSL distro and by Docker Desktop (SETUP_NOTES "Sandbox").
5. **Optional, adversarial check:** `python3 sandbox/verify_agent.py`, run as runner. It tries 19 escapes as the
   agent would, and all 19 should be blocked.

Updating the runner afterwards: the sandbox has no `/mnt/c`, so sync with a tar pipe, run from `cmd.exe` (not
PowerShell 5.1, which corrupts binary pipes):
`wsl -d Ubuntu -e tar -C /mnt/c/Repos/prose/misc/SWE-Sharp-Bench -cf - ablation | wsl -d ablation-sandbox -e tar -C /home/runner/src/prose/misc/SWE-Sharp-Bench -xf -`

## 5. Agent settings

In the sandbox, as runner:

```bash
cd ~/ablation/runner
python3 gen_settings.py ~/ablation/openhands-gpt-oss-20b-ctx48k --model openai/gpt-oss:20b
cp sandbox/roslyn-mcp.json ~/ablation/openhands-gpt-oss-20b-ctx48k/roslyn/mcp.json
```

This writes byte-identical `agent_settings.json` files for `text/` and `roslyn/`. The settings are:
- `max_input_tokens` 48,000, `max_output_tokens` 8,192, `reasoning_effort` high;
- condenser: `max_tokens` 41,000, `keep_first` 2;
- critic off, public skills off.

`text/mcp.json` has no servers. `roslyn/mcp.json` points at the MCP wrapper on 127.0.0.1:5051. roslyn-enforced
reuses the roslyn directory.

## 6. Start the Ollama log mirror (Windows)

```powershell
Start-Process -WindowStyle Hidden powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','C:\Repos\prose\misc\SWE-Sharp-Bench\ablation\sandbox\ollama_log_mirror.ps1'
```

The runner can't see Windows files, so this script copies Ollama's `server.log` into the sandbox. Before every
run, the runner checks that the mirror's heartbeat is fresh and that `OLLAMA_DEBUG` is on. After every run, it
marks the run invalid if Ollama truncated a prompt or cut a reply.

## 7. Agent runs: produce the patches, no tests yet (sandbox, as runner)

This step runs the agents and saves their patches. It does not run any task's tests: those run in step 8. The
runner only builds the code, before and after the agent, to count compile errors the agent added.

Start with a dry run:

```bash
cd ~/ablation/runner
python3 run_tasks.py --run-id dry --dry-run --conditions text roslyn roslyn-enforced \
    --openhands ~/ablation/openhands-gpt-oss-20b-ctx48k
```

The dry run does everything except call the LLM: workspace with history only up to `base_commit`, restore,
baseline build, Roslyn servers, sandbox probe. Check `~/ablation/runs/dry/summary.md`. The only expected flags
are the baseline compile errors in efcore-27428 and csvhelper-2132 and the Roslyn `/health` warnings on 6 tasks.

One pass is one condition over all 36 tasks:

```bash
python3 run_tasks.py --run-id fix-r1-text --conditions text --openhands ~/ablation/openhands-gpt-oss-20b-ctx48k
```

The defaults are the ones used: 100 steps, 120-minute wall clock (a safety net only), the solution picked without
looking at the gold patch, and the agent run as the `agent` user. Running the same command again resumes: finished
runs are skipped, and interrupted ones are redone from scratch.

**Roslyn agent file (`AGENTS.md`).** You don't place it by hand: the runner does it.
- **Source:** `agent/AGENTS.md` in RoslynAnalyzerApi. `setup_runner.sh` (step 4) clones `main` to
  `~/src/RoslynAnalyzerApi`, and `~/src/RoslynAnalyzerApi/agent/AGENTS.md` is the runner's default `--agents-md`.
- **Where it goes:** for every roslyn and roslyn-enforced run, `run_tasks.py` copies it to the root of the task's
  workspace as `AGENTS.md`. It adds it to the workspace's `.git/info/exclude`, so it never appears in the patch.
  It refuses to run if the repo already has its own `AGENTS.md` at `base_commit`. OpenHands loads a root
  `AGENTS.md` into the system prompt, and the runner checks after each run that the file appears there word for
  word. The text condition never gets it.
- **Checking you have the same file:** each run records `agentsMdSha256` in `config.json` and `run.json`. All 223
  roslyn and roslyn-enforced runs used
  `ab04dd623f79877258ba60fa3115b4f5ed02c31a07c6e0a54a03a5cae0a0c106` (RoslynAnalyzerApi `4bb048a`, LF line
  endings). A checkout made with Windows Git and `core.autocrlf=true` has CRLF line endings, so it hashes
  differently. Check with `sha256sum ~/src/RoslynAnalyzerApi/agent/AGENTS.md`. A resumed run refuses to continue
  if the hash changed.

The experiment ran 9 passes in this order: `fix-r{1,2,3}-{text,roslyn,enforced}`, rounds in order, conditions
text, roslyn, roslyn-enforced within each round. `sandbox/start_fix.sh` runs exactly that. It also pauses when
more than 3 runs in a pass are invalid or refused, and writes a `fixbatch/<run id>.done` marker after each pass.
Copy it to `~/ablation/` and run it with `bash -l`.

Outputs per pass: `~/ablation/runs/<run id>/<condition>/<instance>/` holding `run.json`, `events.jsonl`,
`patch.diff` and the Roslyn call logs, plus `predictions.json` and `summary.md`.

## 8. Test the patches (`Ubuntu`, Docker)

This step runs each task's tests against the agent's patch. (The harness and its reports call this "evaluation"
or "grading"; in this guide it is "testing".) Do it once per pass, after step 7 has finished that pass.

**8a. Copy the pass's patches out of the sandbox.** The sandbox has no Docker, so the tests run in `Ubuntu`. Copy
`\\wsl.localhost\ablation-sandbox\home\runner\ablation\runs\<run id>\<condition>\predictions.json` to somewhere
`Ubuntu` can read, e.g. `C:\ablation-batch\<run id>.json`.

**8b. Run the tests:**

```bash
cd /mnt/c/Repos/prose/misc/SWE-Sharp-Bench/harness
.venv/bin/python -m swe_sharp_bench.cli --dataset_name data/tasks/sample.json \
    --predictions_path /mnt/c/ablation-batch/<run id>.json --run_id <run id> --namespace '' --max_workers 3
```

For each of the 36 tasks, this:
1. builds the task's Docker image, with the repo at `base_commit` and the exact .NET SDK;
2. applies the agent's patch;
3. runs the task's tests.

**8c. Read the result.** A task is **resolved** when both of these hold:
- every FAIL_TO_PASS test (the tests the real fix makes pass) now passes;
- every PASS_TO_PASS test (the tests that passed before) still passes.

An empty patch, a patch that doesn't apply, or code that doesn't compile counts as not resolved.

The command writes a report, `harness/openhands-1.16.0__gpt-oss-20b__<condition>.<run id>.json`, which lists the
resolved tasks. Per-task test logs are under `harness/logs/run_evaluation/<run id>/<model>/<instance>/`
(`harness/logs/` is gitignored). All 36 tasks are tested; spectre-console-1303 is left out in step 9, because its
image fails even for the gold patch.

**Automating it:**
- `sandbox/grade_fix.ps1` does 8a and 8b for each pass as soon as step 7 writes that pass's `.done` marker.
- `sandbox/restart-all.ps1` restarts the log mirror, the agent runs and the testing script after a Windows reboot.
  It skips anything already running or finished.

Both scripts use this machine's paths (`C:\Users\jtava\ablation-batch`), so adjust them before reuse.

## 9. Analysis

1. **In the sandbox:** `python3 analysis/final_extract.py > final_runs.jsonl` writes one line per run. It reads
   the nine `fix-r*` passes from `~/ablation/runs`.
2. **In `Ubuntu`:** `harness/.venv/bin/python analysis/final_combine.py final_runs.jsonl <harness dir> <out dir>`
   joins those lines with the test reports and logs from step 8.

It writes the per-run CSV, the tables (`final_results.md`) and `final_stats.json`. The committed output is in
`results/final/`, and its `README.md` defines every column. Results reported (105 runs per condition):
- **Resolved:** text 15, roslyn 14, roslyn-enforced 14.
- **Compile-error rate added** (non-empty patches): 32.9%, 24.3% and 13.2%.
- **Significance:** only roslyn-enforced vs text on compile errors is significant (exact within-task permutation
  p < 0.001).

## Things that will bite you

- **Runs before the context budget fix (2026-11-17) are invalid.** Use the 48K settings above, not 64K.
  SETUP_NOTES "Context budget fix" explains why.
- **`hitStepLimit` in `run.json` is wrong.** It counts actions, but the step limit counts model turns. Use the
  `MaxIterationsReached` event, as `analysis/step_limit.py` does.
- **The three data JSON files show as modified in some Git clients.** The files under
  `data/supplementary_data/instance_level_statistics/` are marked as LFS in `.gitattributes` but committed as full
  content. They are not really modified.
- **Old hashes in records.** Commit hashes inside the run records and `/opt/roslyn/COMMIT` predate a 2026-11-30
  history rewrite. SETUP_NOTES "Code versions and git history rewrite" maps old hashes to new.
