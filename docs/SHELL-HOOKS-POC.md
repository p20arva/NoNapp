# Phase 5 — interactive shell hooks (experimental)

> Opt-in development experiment. Do not permanently modify PowerShell profiles or Clink settings yet. The current background agent must be rebuilt/reinstalled from this branch before shell bridge commands work.

## Design
- Agent listens on a **current-user-only local named pipe**.
- Shell integrations report `BEGIN PID` when the console accepts a nonempty command, and `END PID` before the next prompt.
- No command text, secrets or history are transmitted or logged.
- Agent validates the PID exists and is a PowerShell/CMD process, then associates a generation-safe PID/start-time key with the central TaskRegistry.
- Agent periodically expires shell tasks on process exit; existing process watcher continues independently.
- This early implementation does not yet guarantee behavior under custom prompts, multiline continuation, Ctrl+C, remote sessions, nested prompts, or all Clink versions. These are acceptance gates, not completed features.

## Compile and test (Windows)
```powershell
git fetch origin
git switch feature/interactive-shell-hooks
dotnet build .\src\NoNapp.Agent -c Release
dotnet build .\src\NoNapp.Cli -c Release
dotnet run --project .\tests\NoNapp.Tests -c Release
```

### Explicit temporary testing only
After compiling, `Install-NoNapp.ps1 -SkipAutoStart` installs the experimental build. This overwrites the installed copy and **does not disable any previously configured autostart Run value**; so only do this on a test profile until installer rollback semantics are improved. Alternatively do not install and wait for the Phase 5 test package.

To load PowerShell adapter **temporarily for the current shell session**:
```powershell
. .\integrations\powershell\NoNapp.PowerShell.ps1
```
Do not add to `$PROFILE` yet. Open an elevated PowerShell separately for `powercfg /requests` and test `Start-Sleep -Seconds 30`, then idle state. Manually compare `SYSTEM` before/during/after. Custom prompt compatibility must be checked before release.

CMD adapter is staged under `integrations/clink/nonapp.lua` and is **not** enabled by the installer. Do not install globally until its callbacks have been validated against the installed Clink version.

## Next gates
1. CI builds for agent/CLI and parsing tests.
2. Demonstrate a built-in PowerShell command of sufficient duration produces a request; idle shell does not.
3. Confirm prompt and multiline handling; Ctrl+C, Ctrl+Break, exception recovery.
4. Verify Clink callbacks and user permissions on real CMD.
5. Review secure PID attribution, bounded command lifetime and power request cleanup.
6. Only then design reversible automatic profile integration and installer updates.

## Manual-test timing clarification (2026-10-23)

The interactive test **does not** begin when the parent PowerShell starts. First run `tests/manual/Test-InteractivePowerShell.ps1` and wait until it prints:

```text
Opening disposable PowerShell -NoProfile with the experimental hook.
Inside: run Start-Sleep -Seconds 40...
Type exit to close test shell and automatically restore the prior agent.
```

**In the same test-shell window after those messages**, check `$global:NoNappShellHooksActive` and `$global:NoNappCliPath` (should be True and the feature-branch Release CLI). Then type `Start-Sleep -Seconds 90`. From a **different, elevated** PowerShell, run `powercfg /requests` **while the 90-second command is still running**; expect `SYSTEM` to show the repository build of `NoNapp.Agent.exe`. At the idle prompt after completion, run elevated `powercfg /requests` again; expect no NoNapp SYSTEM request. Finally type `exit` **in the test-shell window** and confirm the parent prints stop/restore messages. Do not confuse a separate regular PowerShell window with the temporary hooked shell.

If `$global:NoNappShellHooksActive` is false/undefined, do not interpret `SYSTEM: None` as a sleep API failure; the hook did not load. If it is true but a test while running shows no request, collect `Get-Command PSConsoleHostReadLine -All | Select-Object Name,CommandType,Source`, along with the test-agent process list, and investigate host hook dispatch. A `Start-Sleep` run **before** the test harness starts cannot validate the feature.

## Verified manual interactive baseline — 2026-10-23

User verified `$global:NoNappShellHooksActive = True` and `$global:NoNappCliPath` pointing to `src/NoNapp.Cli/bin/Release/net10.0-windows/NoNapp.Cli.exe`. In the disposable hooked PowerShell, `Start-Sleep -Seconds 90` ran; elevated `powercfg /requests` during the command showed `SYSTEM: [PROCESS] ...Desktop/NoNapp/src/NoNapp.Agent/bin/Release/net10.0-windows/NoNapp.Agent.exe` and reason `NoNapp: a recognized task is running`, with `DISPLAY: None`. After the command, `SYSTEM: None` was observed. On `exit`, harness printed `Agent stopped.` followed by successful restoration of the previously active installed agent. This demonstrates **automatic hook BEGIN/END** for this normal built-in cmdlet. It does not yet establish Ctrl+C, multiline, exceptions, Windows PowerShell 5.1, custom prompts, or CMD/Clink support.

## Verified Ctrl+C interruption — 2026-10-23

During disposable hooked PowerShell testing, user launched `Start-Sleep -Seconds 120` and **explicitly confirmed pressing Ctrl+C to interrupt it before natural completion**. Elevated `powercfg /requests` showed the repository-build `NoNapp.Agent.exe` under SYSTEM while running, followed by `SYSTEM: None` after interruption; the shell returned to its prompt and `exit` restored the original installed agent. **PASS: hook releases Sleep Guard after Ctrl+C** for this test case. Multiline commands, error handling, nested prompts, and CMD/Clink remain unverified.

## Verified launcher/prompt restoration — 2026-10-30

After feature-branch update to `28162e6` and successful Release CLI build (.NET SDK 10.0.403), user ran `tests/manual/Test-InteractivePowerShell.ps1`, exited the disposable shell and confirmed the parent printed:

```text
[test] Disposable shell closed.
Agent stopped.
Restoring previously active installed agent...
Agent restored: RUNNING
[test] Launcher cleanup finished. The original PowerShell prompt should return.
PS C:\\Users\\Alilo\\Desktop\\NoNapp>
```

**PASS:** no stuck parent prompt in this tested session. The change detached the background agent from PowerShell's redirected native process handles. This test does not independently validate custom prompts, all PowerShell 5.1/7 configurations, multiline commands, exception recovery or CMD/Clink. GitHub Windows CI run #68 on prior head `28162e6` passed.

## Verified multiline and handled exception — 2026-10-30

User ran the opt-in hooked shell in Windows, entering a multiline `if ($true) { Start-Sleep -Seconds 45 }` and a multiline `try { Start-Sleep -Seconds 30; throw "NoNapp test exception" } catch { Write-Host "Exception handled" }`. Elevated `powercfg /requests` showed the branch-built `NoNapp.Agent.exe` SYSTEM request during both executions and `SYSTEM: None` after each, with `DISPLAY: None`. **PASS** for these two cases; nested prompts and unhandled termination still need validation.

The manual test harness now accepts `-Shell WindowsPowerShell`, `-Shell PowerShell7` or `-Shell Auto` (default). Host selection occurs before stopping any installed agent. This explicitly enables compatibility tests without changing global PowerShell profiles.

## Windows PowerShell 5.1 and PowerShell 7.6.9 compatibility — 2026-10-30

The user explicitly selected both shell hosts with the disposable test harness. Windows PowerShell 5.1 (OS build 26100.9711) and PowerShell 7.6.9 each ran `Start-Sleep -Seconds 45`. The elevated `powercfg /requests` checks showed `NoNapp.Agent.exe` under `SYSTEM` during execution and `SYSTEM: None` after completion; `DISPLAY: None` in both. Both host sessions exited cleanly and the parent launcher reported `Agent restored: RUNNING` and returned the prompt. **PASS for the basic lifecycle on both hosts**, not a blanket claim of support for every custom prompt or host.

## Portable CMD / Clink validation (experimental)

The tester does **not** install Clink globally or alter any `cmd.exe` AutoRun registry entry.
Download the portable ZIP from the [official Clink releases](https://github.com/chrisant996/clink/releases), verify its published SHA-256 checksum if the release provides one, and extract it to a dedicated folder. **Do not use the setup EXE or turn on autorun for this test.**

Build both feature-branch projects before running:

```powershell
dotnet build .\src\NoNapp.Agent -c Release
dotnet build .\src\NoNapp.Cli -c Release
.\tests\manual\Test-InteractiveCMD.ps1 -ClinkExe "C:\Tools\clink\clink_x64.exe"
```

Replace the sample Clink path with the extracted portable EXE. The script temporarily stops any running installed NoNapp agent, starts the feature build, sets session-local `NONAPP_CLI_PATH`, `NONAPP_CLINK_TRACE`, `CLINK_NOAUTORUN` and `CLINK_PATH`, and opens a disposable `cmd /D` session. It creates a disposable Clink profile. Those environment values are restored after closing CMD and the original agent is restarted. It does not alter PowerShell profiles or install Clink.

Inside the temporary CMD, wait for the `[NoNapp test] Clink hook active` message. Then enter:

```cmd
timeout /t 45 /nobreak
```

While it runs, use a different **elevated PowerShell** to run `powercfg /requests`: expect the repository-built `NoNapp.Agent.exe` under `SYSTEM`. After command completion and at the idle CMD prompt, repeat `powercfg /requests`: expect `SYSTEM: None`, unless another program has an unrelated power request. Exit CMD using `exit`, check parent prompt and `Agent restored: RUNNING` status.

**Important limitations:** This is a test of the portable executable on Windows, not a guarantee that all Clink installations have identical callbacks. If the hook banner never appears, or sleep is not prevented while `timeout` runs, report the CMD text, Clink version, and the two powercfg snapshots. Do not install the adapter in your regular Clink profile yet. Test CMD Ctrl+C and multiple sessions only after this baseline passes.

## Verified portable CMD + Clink baseline — 2026-10-30

User ran portable `Clink v1.9.35.fa48d0` using `tests/manual/Test-InteractiveCMD.ps1 -ClinkExe "C:\\Tools\\clink\\clink_x64.exe"`. CMD printed `[NoNapp test] Clink hook active; CMD PID 30468`. The `timeout /t 45 /nobreak` command completed (displayed `Waiting for 0 seconds`). Elevated `powercfg /requests` during its execution showed the feature-branch `NoNapp.Agent.exe` under `SYSTEM`, with reason `NoNapp: a recognized task is running`; afterward it showed `SYSTEM: None`. `DISPLAY: None` throughout. Parent test script reported `[test] Temporary CMD closed.`, `Agent stopped.`, `[test] Installed agent restored: RUNNING`, and return to the parent prompt. **PASS:** baseline interactive CMD integration works without global Clink install or registry AutoRun. Still unverified: interrupt/error paths, multiple concurrent CMD windows, long-run stability and Windows version variations.

## Verified failed-command CMD test — 2026-10-30

User ran `cmd /c exit /b 7` followed by `echo %ERRORLEVEL%` in the portable Clink temporary CMD; output remained `7`. Subsequent `timeout /t 45 /nobreak` showed feature-agent `SYSTEM` during execution and `SYSTEM: None` afterward; parent harness restored original installed agent and prompt. **PASS** for this failure/ERRORLEVEL scenario. No broad claim that every CMD error scenario is covered.

## Concurrent CMD verification — PASS (2026-10-30)

The same test launcher now accepts `-Sessions 2` (default 1), opens **two independent temporary Clink profiles** under one common test agent, and does not restore the original installed agent until both CMD sessions are closed. Run:

```powershell
.\tests\manual\Test-InteractiveCMD.ps1 -ClinkExe "C:\Tools\clink\clink_x64.exe" -Sessions 2
```

In CMD session 1 start `timeout /t 120 /nobreak`; soon afterward start `timeout /t 45 /nobreak` in CMD session 2. Elevated `powercfg /requests` should show the feature agent SYSTEM request while both run, still active after CMD session 2 completes (as long as CMD 1 is running), then SYSTEM None after CMD 1 also completes. Exit **both** temporary CMD windows for cleanup; never run two copies of the overall launcher simultaneously. The test was confirmed on real Windows using portable Clink v1.9.35, CMD PIDs 15924 and 21448. Elevated `powercfg /requests` retained a NoNapp SYSTEM request in three cases: both commands running, one command completed while the other continued, and the first completed CMD exited while the other command continued. After the final command completed, `SYSTEM: None`. Both windows were then closed; the harness restored the installed agent (`RUNNING`) and returned the parent PowerShell prompt. **PASS:** independent overlapping shell holds with release after the last work completes. The harness waits for both CMD windows to *exit* before cleanup, but the power request does not require the windows to exit. Other concurrency and process-failure scenarios remain unverified.

## Shell Bridge hardening — 2026-10-30 (pending CI / Windows retest)

- Atomic `ShellHoldTracker` serializes BEGIN, END and process-exit sweep with `TaskRegistry`, preventing an exit sweep from removing a key before its SYSTEM request has been registered. Duplicate messages are idempotent. Deterministic parallel and overlap test cases added.
- Named-pipe input is restricted to 64 ASCII bytes plus line termination and a two-second deadline, rather than accepting arbitrarily long lines. CLI acknowledgements also have a two-second timeout so an unresponsive agent cannot stall the shell prompt indefinitely.
- **Remaining security blocker:** `CurrentUserOnly` restricts connecting users, but a client can still submit the PID of a different shell belonging to the same user. Checking the PID's executable name is not proof of ownership. A safe per-client identity binding is required before permanent integration or public release. This has **not** been resolved by the changes above.
- None of these changes are deemed passed on hardware until CI and real Windows tests succeed. Keep PR #4 in draft.
\n## Real Windows identity-regression result — 2026-10-30\n\nOn feature commit `c921268`, the user built Release Agent and CLI successfully and ran all **41/41 deterministic tests**, including seven process-ancestry cases. GitHub Actions Windows CI #110 completed successfully. Separate disposable PowerShell 7 and portable CMD/Clink sessions each produced an active `SYSTEM` request while their work was running and `SYSTEM: None` after the work completed. Both test harnesses shut down the feature agent and restored the installed agent (`RUNNING`); the parent prompts returned. **PASS: compatibility with the new client-identity checks**, not a full adversarial security audit.\n\n`ShellClientIdentity` binds a named-pipe message to the connecting CLI's process ID and a supported-shell parent chain, with PID/start-time sanity checks. It does *not* authenticate actual command execution, guarantee all OS process-tree observations, or prevent a determined malicious process executing as the same Windows user from spoofing a parent relationship. Further negative client tests and abrupt termination tests are still required before opting users into persistent hooks.\n

## Live negative PID and abrupt-shell-exit test — PASS on Windows (2026-11-02)

The isolated `tests/manual/Test-ShellBridge-Security.ps1` harness uses temporary PowerShell processes. It sends BEGIN and END claiming the PID of an unrelated live shell, expecting both CLI exit codes to equal 1. Then a separate child sends BEGIN for its own PID, which should be accepted. That child is forcibly terminated without END; the agent's process-exit sweeper should release the request.

From a normal PowerShell, after building the feature-branch Release Agent and CLI:

```powershell
dotnet build .\src\NoNapp.Agent -c Release
dotnet build .\src\NoNapp.Cli -c Release
.\tests\manual\Test-ShellBridge-Security.ps1 -Shell PowerShell7
```

At prompts A/B/C inspect `powercfg /requests` in a separate elevated PowerShell: A should show no NoNapp SYSTEM hold; B should show the feature-agent SYSTEM request; C should show SYSTEM None following forced termination. The harness stops the feature agent and attempts to restore the previously-running installed agent. It does not change profiles, Clink, HKCU Run or power plans. Do not run other NoNapp test harnesses concurrently.

This scenario was subsequently confirmed by the user's console output and A/B/C elevated power snapshots on 2026-11-02. Process ancestry is defense-in-depth, not a security guarantee against malicious same-user processes capable of parent spoofing.


### Elevated power-state observations — 2026-11-02

The user's three consecutive elevated `powercfg /requests` snapshots matched the expected checkpoints in `Test-ShellBridge-Security.ps1`: A `SYSTEM: None`, B feature-branch NoNapp Agent held `SYSTEM` with reason `NoNapp: a recognized task is running`, C `SYSTEM: None` after forced child termination. **PASS for the A/B/C power behavior**, including recovery without END. GitHub Windows CI #120 completed successfully. The matching harness output was subsequently provided and confirmed both negative-message rejections and successful restoration of the installed agent.

### Confirmed full harness output — 2026-11-02

- Release Agent and CLI both built successfully on the feature branch.
- Negative target: independent PowerShell PID `21884`. The script printed `[PASS] Unrelated live PID rejected for BEGIN and END (exit code 1).`
- Legitimate child: PowerShell PID `33764`. The script printed `[PASS] Legitimate child PID 33764 accepted its own BEGIN.`
- Elevated power measurements A/B/C: `SYSTEM: None` before real work, repository NoNapp Agent's `SYSTEM` request while active, `SYSTEM: None` after forced child termination without END.
- The script printed `Agent stopped.`, `[test] Installed agent restored: RUNNING` and returned the original parent PowerShell prompt.
- **PASS for this Windows live denial and crash-recovery case**, not a generalized guarantee against all same-user spoofing or all Windows versions. PR #4 stays draft pending remaining integration/reliability gates.

## Combined ProcessWatcher + Shell Bridge regression — PASS (2026-11-02)

A deterministic mixed-source test now exercises the shared `TaskRegistry`: watcher and shell holds use different keys, share a single power request, and releasing either source leaves the other active. Both release orders and expired-shell cleanup are tested.

For a real Windows integration check, after Release Agent and CLI builds and a successful CI run, execute in a **normal non-elevated PowerShell**, with no other NoNapp test harness running:

```powershell
.\tests\manual\Test-CombinedGuards.ps1
```

This isolated script temporarily switches to the repository-built agent, launches a disposable PowerShell `-File` task recognized by ProcessWatcher, then sends a legitimate Shell Bridge BEGIN for the launching PowerShell PID. It prompts for four snapshots via **separate elevated PowerShell** `powercfg /requests`: **A** watcher alone = SYSTEM held; **B** watcher plus shell = held; **C** watcher terminated and swept while shell stays active = held; **D** shell END as last task = SYSTEM None. It stops test processes, stops the feature agent and restores the previously running installed agent. Do not run it from within a NoNapp manual test shell; leave other jobs idle during the snapshots. CI builds/tests and PowerShell syntax parse must pass before hardware testing. This manual test was completed on real Windows on 2026-11-02. The user built Agent and CLI Release, passed all 58/58 tests, and ran the script with a watched PowerShell -File process PID 33660. Four elevated powercfg /requests snapshots matched A/B/C/D: SYSTEM held for watcher-only, held with both sources, held after watcher ended while Shell Bridge was still active, then SYSTEM None after the shell END. The test harness printed `Installed agent restored: RUNNING`, cleanup completed, and the parent PowerShell prompt returned. **PASS** for this scenario. The process watcher and shell bridge keep distinct registrations in the shared TaskRegistry, with one visible guard request. Windows CI #130 succeeded.

## Custom prompt and nested PowerShell prompt — PowerShell 7 PASS (2026-11-02)

The experimental PowerShell adapter now sends `shell-end` from its prompt wrapper only when `$NestedPromptLevel -eq 0`. A nested prompt suspends its outer command, so it must not clear that outer command's SYSTEM request. This was confirmed in the real PowerShell 7 test described below; Windows PowerShell 5.1 was subsequently confirmed in the 2026-11-02 result below.

After successful CI, build the feature Agent and CLI Release, then launch a separate disposable PowerShell 7 session with:

```powershell
.\tests\manual\Test-InteractivePowerShell.ps1 -Shell PowerShell7 -CustomPrompt
```

The prompt in that new test window should show `NoNappCustom>`. At idle, elevated `powercfg /requests` should show no NoNapp SYSTEM request. In the disposable session enter `$host.EnterNestedPrompt()` (PowerShell's nested prompt). While inside it, check elevated `powercfg /requests`: it should show the repository NoNapp Agent under SYSTEM. Type `exit` **once** to return to the outer prompt; check elevated `powercfg /requests` again: it should show `SYSTEM: None`. Then run `Start-Sleep -Seconds 45` and verify the usual held/idle lifecycle. Finally type `exit` at the outer prompt and confirm the launcher restores the installed agent and original parent prompt. **Do not type `exit` in the original launching PowerShell.**

Repeat using `-Shell WindowsPowerShell -CustomPrompt` only after the first host passes. Do not install this adapter in user PowerShell profiles yet. A custom prompt *redefined after* loading the adapter is not automatically rewrapped; that integration remains a separate gate.

### PowerShell 7 manual result — 2026-11-02

After updating to `e008ca4` and building Release Agent/CLI, the user ran `Test-InteractivePowerShell.ps1 -Shell PowerShell7 -CustomPrompt`. The disposable shell displayed `NoNappCustom>`. Elevated `powercfg /requests` snapshots showed `SYSTEM: None` before nested entry; the repository-built NoNapp Agent under `SYSTEM` while `$host.EnterNestedPrompt()` was active; and `SYSTEM: None` after exiting only that nested prompt. A subsequent `Start-Sleep -Seconds 45` showed `SYSTEM` held during execution and `SYSTEM: None` afterward. The launcher then printed `Agent restored: RUNNING` and returned the parent PowerShell prompt. **PASS** for custom-prompt preservation, nested hold and regular command lifecycle on PowerShell 7. CI #138 completed successfully. Windows PowerShell 5.1 was subsequently verified; prompts redefined after loading the hook remain unverified.

### Windows PowerShell 5.1 manual result — 2026-11-02

The user ran `Test-InteractivePowerShell.ps1 -Shell WindowsPowerShell -CustomPrompt`. The disposable Windows PowerShell 5.1 session displayed `NoNappCustom>` and entered `$host.EnterNestedPrompt()` successfully. Five elevated `powercfg /requests` observations were `SYSTEM: None` while idle, repository NoNapp Agent holding `SYSTEM` while nested, `SYSTEM: None` after exiting the nested prompt, NoNapp `SYSTEM` held during `Start-Sleep -Seconds 45`, and `SYSTEM: None` after the command. The launcher reported `Agent restored: RUNNING` and returned the original parent prompt. **PASS** for custom prompt preservation, nested hold and ordinary command lifecycle on Windows PowerShell 5.1. The distinct tests on PowerShell 7 and Windows PowerShell 5.1 are now complete; this does not yet cover prompts redefined after hook installation or debugger/unhandled-error paths.

## Complex CMD / Clink scenario — Windows PASS (2026-11-02)

After CI passes, from a normal PowerShell run `Test-InteractiveCMD.ps1 -ClinkExe "C:\Tools\clink\clink_x64.exe" -Scenario ComplexCMD` (after rebuilding Release Agent and CLI). This opt-in mode opens one disposable CMD with a temporary portable Clink profile, creates three temporary batch files and restores the installed NoNapp agent after the disposable CMD exits. It neither modifies global CMD AutoRun nor installs Clink.

In the temporary CMD, run each line **separately**:

```cmd
call "%NONAPP_CMD_TEST_DIR%\long-task.cmd"
call "%NONAPP_CMD_TEST_DIR%\nested-task.cmd"
call "%NONAPP_CMD_TEST_DIR%\fail-task.cmd"
echo %ERRORLEVEL%
```

The first command sleeps 45 seconds inside a directly called batch. The second runs an inner `cmd.exe /D /C` that calls the same long task. At each command, elevated `powercfg /requests` should show the feature NoNapp Agent SYSTEM hold while the work runs and SYSTEM None when it returns to the interactive prompt. The failed batch returns exit code 7: `echo %ERRORLEVEL%` should show `7`. This tests Clink hooks alongside ProcessWatcher recognition of the inner `cmd.exe /C ...cmd` child, but does not prove all possible nested-batch lifetimes. Type `exit` at the test CMD prompt after all checks and confirm the original installed agent is restored to RUNNING.

The `-Scenario Baseline` default and `-Sessions 2` existing tests remain unchanged. Run the two-session overlap test separately (not with ComplexCMD).

### Actual Windows test results — 2026-11-02

The user completed the isolated `-Scenario ComplexCMD` run with Clink v1.9.35, disposable CMD PID 12812. Release Agent/CLI builds and **61/61** deterministic tests passed. Both direct `long-task.cmd` and nested `nested-task.cmd` returned normally; elevated `powercfg /requests` showed the repository agent under SYSTEM while each was running and `SYSTEM: None` after each returned to CMD's idle prompt. `fail-task.cmd` returned exit code **7** and the interactive `echo %ERRORLEVEL%` displayed **7**. The launcher stopped the feature agent, restored the installed agent to RUNNING and returned the original PowerShell prompt. **PASS for these scenarios.** CI #148 succeeded. The displayed launcher banner prematurely expanded `%ERRORLEVEL%` to `0`; a subsequent test-only change in `11f6ca3` escapes the percent signs to preserve the literal instruction. It does not modify the guard mechanism.

## Opt-in PowerShell profile integration — isolated tests PASS, production opt-in pending

The new `integrations/shellhooks/Manage-NoNappPowerShellProfile.ps1` offers `Status`, `Enable`, and `Disable` for **one explicit per-user ConsoleHost profile**, chosen using `-Shell PowerShell7` or `-Shell WindowsPowerShell`. Enable requires an explicit compatible `-CliPath` and writes a delimited managed block, a backup of the original profile (if present), and a journal under `%LOCALAPPDATA%\NoNapp\ShellHooks`. It does not modify registry, execution policy, global profiles or Clink. Disable removes only the original tracked block, leaving later personal edits intact, and refuses to overwrite changed or duplicated managed blocks. New ConsoleHost sessions pick up changes; existing sessions do not.

**Do not enable real personal profiles yet:** review results of CI smoke test `tests/manual/Test-PowerShellProfileManager.ps1` and test the manager against disposable `-ProfilePath` with explicit `-StateRoot` first. This is an opt-in profile hook, not a production-ready installer or integrated feature binary deployment. The manager currently does **not** install or configure portable Clink, which remains a separate gate.

Example isolated developer check:

```powershell
.\tests\manual\Test-PowerShellProfileManager.ps1
```

### Isolated Windows test confirmation — 2026-11-02

Windows CI #174 and the user's local PowerShell 7.6.9 test both passed the full `Test-PowerShellProfileManager.ps1` scenario on feature commit `5a4a778`: existing profile Enable, idempotent Enable, Disable retaining personal prompt and edits, idempotent Disable, initially missing WindowsPowerShell profile Enable/Disable, second Enable with a distinct immutable backup, and refusal to remove a manually altered managed block. The exact final test line was `PASS: existing and missing profiles; idempotence; user edits; tamper rejection`.

All operations in the local test targeted a unique temporary profile and temporary state directory. They do NOT validate live auto-loading from the user's actual `$PROFILE`, installing matching production CLI/Agent binaries, or a Clink installation/uninstallation. Those remain gating tests; keep PR #4 draft and do not enable hooks permanently yet.

## Disposable profile load/unload lifecycle — PowerShell 7 PASS, Windows PowerShell 5.1 pending

`tests/manual/Test-PowerShellProfileLifecycle.ps1` uses a unique temporary profile and state directory, the repository-built Agent/CLI, and separately launched disposable ConsoleHost windows. It calls `Manage-NoNappPowerShellProfile.ps1` Enable/Status/Disable, explicitly sources the **temporary** managed profile in a fresh ConsoleHost started with `-NoProfile`, verifies the NoNapp hook and preserved `NoNappProfile>` custom prompt, and verifies byte-exact restoration plus an absent hook after Disable in another fresh process. It restores any previously-running installed agent and does not touch the real `$PROFILE` or registry. This deliberately tests loading the managed profile **by explicit dot-source**, not automatic PowerShell startup-profile discovery; automatic loading with a real profile location is still a separate acceptance gate.

After a successful CI run, from a normal PowerShell 7 session:

```powershell
cd "$HOME\Desktop\NoNapp"
git pull --ff-only
dotnet build .\src\NoNapp.Agent -c Release
dotnet build .\src\NoNapp.Cli -c Release
.\tests\manual\Test-PowerShellProfileLifecycle.ps1 -Shell PowerShell7
```

In the disposable `NoNappProfile>` console, run `Start-Sleep -Seconds 45`. Check elevated `powercfg /requests` during the command (feature agent `SYSTEM` held) and after it returns to idle (`SYSTEM: None`). Close the disposable console with `exit`. The launcher then disables the temporary profile, launches a second process to verify the hook is absent while the custom prompt remains, and restores the installed agent. If the script errors, it preserves the temporary directory for inspection instead of pretending cleanup succeeded. Repeat with `-Shell WindowsPowerShell` only after the first host passes.

### PowerShell 7 managed-profile lifecycle result — 2026-11-02

Windows CI #186 succeeded on feature commit `6b8d4bd`, including the corrected capturable Status output and profile-manager smoke test. On the user's Windows PowerShell 7.6.9 host, `Test-PowerShellProfileLifecycle.ps1 -Shell PowerShell7` completed successfully using a unique temporary profile and state directory. Fresh temporary ConsoleHost output reported `Managed temporary profile loaded. NoNappShellHooksActive=True.` and displayed the preserved custom `NoNappProfile>` prompt. Elevated `powercfg /requests` measurements were A (idle) `SYSTEM: None`, B (during `Start-Sleep -Seconds 45`) NoNapp feature Agent SYSTEM active, C (after command) `SYSTEM: None`. Launcher printed `[PASS] Enabled temporary profile loaded the hook and preserved the custom prompt.`, `DISABLED`, `[PASS] PowerShell7: managed temporary profile Enable, hook load, Disable, and fresh-session unload.`, `Installed agent restored: RUNNING`, and `Launcher cleanup finished`. **PASS for explicit temporary profile loading/unloading**; does not validate automatic `$PROFILE` discovery or permanent hooks. Repeat for Windows PowerShell 5.1 next.

### Windows PowerShell 5.1 managed-profile lifecycle result — 2026-11-02

The user ran `Test-PowerShellProfileLifecycle.ps1 -Shell WindowsPowerShell` on Windows. A disposable new ConsoleHost explicitly loaded the managed temporary profile, showed `NoNappShellHooksActive=True`, preserved `NoNappProfile>`, and held the feature agent SYSTEM request during `Start-Sleep -Seconds 45`. Elevated `powercfg /requests` A/B/C showed `SYSTEM: None` / active feature NoNapp request / `SYSTEM: None`. The launcher printed `[PASS] Enabled temporary profile loaded the hook and preserved the custom prompt.`, disabled the managed block, printed `[PASS] WindowsPowerShell: managed temporary profile Enable, hook load, Disable, and fresh-session unload.`, restored installed agent to RUNNING, and returned the parent prompt. Both supported PowerShell generations now PASS the isolated explicit-load lifecycle. Automatic real `$PROFILE` startup loading and Clink opt-in remain unverified.

## Experimental reversible Clink scripts-folder opt-in — pending Windows validation

The new `integrations/shellhooks/Manage-NoNappClink.ps1` manages one `nonapp-managed.lua` file in an **explicitly selected, existing Clink scripts directory**. It has `Status`, `Enable` and `Disable` actions. `Enable` requires the path to a feature-compatible `NoNapp.Cli.exe`, writes an explicitly configured CLI path into a managed copy of the Lua adapter and records a checksum/journal under `%LOCALAPPDATA%\NoNapp\ShellHooks\Clink`. It never edits global CMD AutoRun, the PATH, existing Clink profiles, or other Lua files. An already-existing `nonapp-managed.lua` or a modified managed file is never overwritten/deleted. `Disable` removes only the exact checksum-verified managed file. This does **not** install or configure Clink itself; the selected directory must already be loaded by Clink. Do not use it on a real Clink directory until the isolated smoke tests pass and the installed agent/CLI versions are compatible.

Isolated CI and Windows smoke test (no persistent shell configuration changes):

```powershell
cd "$HOME\Desktop\NoNapp"
git pull --ff-only
.\tests\manual\Test-NoNappClinkManager.ps1
```

The test checks initial Status, Enable, idempotent second Enable, checksum-preserving Disable, repeated Disable, unchanged third-party Lua script, collision refusal and protection against deleting an edited NoNapp script. It uses a unique temporary scripts directory and state root and removes both on exit. An end-to-end live Clink loading/unloading regression from a disposable Clink profile remains a separate gate.

### Clink manager local PASS and disposable CMD lifecycle — 2026-11-02

User executed `Test-NoNappClinkManager.ps1` in Windows PowerShell 5.1 on branch `95011a5`. It returned `PASS: Clink opt-in enable/status/disable, idempotence, collisions and tamper preservation`. CI #202 also passed. The generated managed Lua initializer contained the expected absolute feature CLI path. This confirms **isolated manager behavior**, not CMD injection or persistent installation.

`tests/manual/Test-ClinkManagedLifecycle.ps1` now opens one disposable CMD process using the known portable Clink executable (default `C:\Tools\clink\clink_x64.exe`) and a managed Lua file in a temporary scripts directory. It explicitly unsets `NONAPP_CLI_PATH` in the child environment so the embedded managed CLI path is exercised, sets `CLINK_NOAUTORUN=1`, and runs Clink `inject --scripts ... --profile ...` without registry/AutoRun/PATH changes. The test starts the feature Agent while preserving/restoring the previously installed agent, checks manager enable/status and disable/status, and cleans up only its temporary state. Before the user enters `exit` in disposable CMD, they must verify the Clink hook-active banner and inspect elevated `powercfg /requests`: idle SYSTEM None, during `timeout /t 45 /nobreak` SYSTEM held by feature NoNapp Agent, after command SYSTEM None. The script's PASS means managed script enable/disable succeeded; **operator-reported banner and A/B/C power measurements are required** before claiming end-to-end success.

After Windows CI succeeds, use:

```powershell
cd "$HOME\Desktop\NoNapp"
git pull --ff-only
.\tests\manual\Test-ClinkManagedLifecycle.ps1 -ClinkExe 'C:\Tools\clink\clink_x64.exe'
```

Keep PR #4 draft; do not enable Clink in the persistent user scripts folder until live disposable test passes and production CLI/Agent deployment has an upgrade/rollback strategy.

### Portable Clink live managed lifecycle PASS — 2026-11-02

User executed `Test-ClinkManagedLifecycle.ps1 -ClinkExe 'C:\Tools\clink\clink_x64.exe'` after updating to `cbcc19a`. Disposable CMD reported Clink `v1.9.35.fa48d0` and `[NoNapp test] Clink hook active; CMD PID 4904`. During a single `timeout /t 45 /nobreak` command, elevated `powercfg /requests` showed `SYSTEM: None` before, `SYSTEM` held by `src\NoNapp.Agent\bin\Release\net10.0-windows\NoNapp.Agent.exe` with `NoNapp: a recognized task is running` during, and `SYSTEM: None` after. The managed Lua was enabled in the temporary directory, then disabled after disposable CMD exit, with `[PASS] Managed Clink Lua enabled for disposable CMD then removed after exit.` The script stopped the temporary feature Agent, restored the installed Agent to `RUNNING`, and returned the parent PowerShell prompt. Windows CI #206 succeeded on the same branch commit. **PASS: disposable Clink injection and real power-state A/B/C.** Automatic per-user Clink loading, installed feature-compatible Agent/CLI, version upgrade/rollback, and uninstall are still pending.

## Installer hardening — initial branch-only implementation (not yet Windows approved)

The per-user installer now publishes Agent and CLI into temporary staging **before stopping any existing agent**, then backs up installed binary files and tracks the existing HKCU `Run\NoNapp` entry before replacing files. If replacement or startup fails it attempts to stop the new agent, restore the previous binaries and login entry, and restart the previously running agent. It offers `-ValidateOnly` to build both self-contained binaries without changing the installation, but it still needs live Windows validation and failure-injection verification before production deployment. The installer refuses upgrade while managed PowerShell/Clink journal files exist: disable hooks explicitly first. It never enables hooks implicitly.

The uninstaller now refuses removal if managed hook journals are present, stops the agent before file changes, removes only the known two NoNapp binaries and its login startup entry, and **preserves logs, shell-hook state and unknown files**. This intentionally changes earlier `-KeepLogs` semantics: logs are kept by default until a separately reviewed cleanup action exists.

**No permanent installation or upgrade should be performed yet.** CI now parses installer and integration PowerShell scripts. Next gates are running `installer\Install-NoNapp.ps1 -ValidateOnly` on Windows, testing rollback in an isolated install root, and validating live install/update/uninstall with explicit approval. The production installer still uses the normal per-user installation directory; do not use it for an isolated live test without a further testable directory override.

## Isolated transactional installer fault injection — awaiting CI and Windows validation

The installer now delegates binary replacement and rollback to `installer/NoNapp.InstallTransaction.ps1`, whose process-status, stop/start, and login startup calls can be replaced by test callbacks. The same code is exercised by `tests/manual/Test-InstallerRollback.ps1` with ten temporary-directory scenarios: faults BeforeStop, AfterAgentCopy, AfterCliCopy, AfterRunEntry and AfterStart for both initially RUNNING and initially STOPPED Agent. Each scenario verifies old Agent/CLI bytes, old Run value and original running status. It does not call the real installed CLI, alter the real registry, or modify real startup. Installer still uses `-ValidateOnly` for nonmutating release publish checks. If rollback fails, staged old binaries are intentionally retained for recovery.

After CI success, run `.\\tests\\manual\\Test-InstallerRollback.ps1` in normal PowerShell. **A green isolated fault-injection suite does not prove real installation rollback**; an installed Agent/CLI lifecycle test, installed startup behavior and safe uninstall still require separate Windows acceptance. Do not run normal install/uninstall yet; PR remains draft.

### Real binaries in disposable install root — Windows PASS (2026-11-02)

`tests/manual/Test-InstallerRealBinaries.ps1` publishes real self-contained Agent and CLI, then uses the shared deployment transaction against an isolated directory and in-memory Run-entry callbacks. With explicit `-AllowAgentInterruption`, it temporarily stops **only a verified installed NoNapp Agent**, exercises fresh install, running-agent upgrade, and injected failure rollback, verifies SHA256 binary hashes and running Agent executable path, and attempts to restore the originally running installed Agent on cleanup. It does not write the real HKCU Run entry or installed executables. **It temporarily interrupts system sleep protection** while testing; do not run when jobs are active. If setup or cleanup fails, examine warnings and `NoNapp.Cli.exe doctor` before continuing. This test is not run by CI; CI only parses its syntax. Do not run before new CI passes.

**Observed local PASS, 2026-11-02:** on commit `5431e29`, `Test-InstallerRealBinaries.ps1 -AllowAgentInterruption` completed successfully in Windows PowerShell. User output showed published self-contained binaries, installed Agent stop, `[PASS] Fresh temporary install: real Agent/CLI started from isolated directory.`, `[PASS] Temporary upgrade: running Agent stopped and restarted from isolated directory.`, `[PASS] Live injected failure: temporary executable backups restored, Agent restarted.`, `[test] Installed Agent restored: RUNNING`, `[PASS] Installed Agent and original files/Registry state verified after cleanup.`, and final `PASS: real Agent/CLI temporary install, upgrade and rollback without installed file/registry edits`. CI #236 completed success. **Still pending**: test actual production installation/upgrade/uninstaller and automatic profile/Clink loading with an explicit opt-in rollback/recovery plan.

### Installed-upgrade preflight wired into installer — 2026-11-02 (pending live verification)

The real installer now reruns `Test-NoNappUpgradeReadiness` logic immediately before invoking the deployment transaction on an existing installation, rejecting mismatched Agent process path, non-standard Run entries, missing binary files, or active managed hook journals. It also preserves an intentionally absent HKCU `Run\NoNapp` entry during upgrade (default automatic startup is still offered for a fresh installation). The user previously reported a read-only installed preflight PASS with Agent RUNNING and startup CONFIGURED. **Do not run an actual installed upgrade yet**: durable backups that survive successful installation and a tested post-success downgrade/restore operation are still missing; real upgrade and uninstall remain untested. The currently implemented rollback covers in-transaction failures only, with staging removed upon success.

## Durable prior-version checkpoint (experimental; production restore not yet approved)

On an existing installed Agent/CLI pair, the installer now creates a unique immutable recovery directory under `%LOCALAPPDATA%\NoNapp\Recovery\checkpoint-<guid>` **before the deployment transaction**. Each checkpoint retains old Agent/CLI binaries and a `checkpoint.json` manifest recording SHA-256 values, original per-user `Run\NoNapp` value (or absence), original Agent RUNNING/STOPPED state and target installation path. A successful upgrade does **not** delete the checkpoint. Interrupted checkpoint creation is kept in `.pending-...` and never treated as complete; generated checkpoints use a rename to become visible only after metadata and binary copies are written. The helper `Test-NoNappRecoveryCheckpoint` validates hashes and destination identity and refuses tampered/missing checkpoint contents. `Restore-NoNappRecoveryCheckpoint` reuses the installation transaction with original startup/running state, but must remain **experimental**, not an end-user production command, until isolated CI and real Windows checks pass. Checkpoints do not protect against malicious same-user modifications to both binaries and manifest; additional manifest trust/ownership requirements remain before public release.

CI runs `tests/manual/Test-RecoveryCheckpoint.ps1` with temporary directories and mock process/Run entry callbacks. Until verified, do not run a normal installed upgrade or manually invoke recovery on the actual installed NoNapp. An approved recovery CLI wrapper, post-restart verification and safe cleanup/retention policy are pending.

### Optional real-binaries checkpoint round-trip — pending Windows live acceptance

`tests/manual/Test-InstallerRealBinaries.ps1 -AllowAgentInterruption -TestCheckpointRecovery` extends the already-tested temporary install exercise. After stopping a verified installed Agent, it creates a durable checkpoint of the *feature* Agent/CLI in an isolated installation, substitutes the original installed Agent/CLI binaries in that isolated directory (the hashes must differ), then restores the checkpoint and verifies binary SHA256 hashes, isolated running Agent path, simulated AutoStart state and checkpoint retention. The installed executables and real Run entry are never edited; installed Agent is restarted during cleanup. This has a temporary sleep-protection interruption: **run only with no jobs active**, after CI passes. A rollback to a production installed version remains untested; this round trip is only between two real executable versions in a temporary directory.

**Real-binary checkpoint round-trip local PASS (2026-11-02).** User executed `Test-InstallerRealBinaries.ps1 -AllowAgentInterruption -TestCheckpointRecovery` on `b1e4470`. Actual self-contained Agent/CLI versions ran from a disposable install directory. Fresh install, running upgrade, injected rollback, intermediate installed-version binary swap, checkpoint restore, and installed agent restoration to RUNNING all passed. Real installed executable hashes and HKCU Run were checked unchanged. Production installed upgrade and production restore command remain unverified.

## Recovery command preview — experimental (2026-11-02)

`installer/Recovery-NoNapp.ps1` exposes read-only `-Action List` (default) and `-Action Preview -CheckpointId <32-character-hex-id>` for completed checkpoints under `%LOCALAPPDATA%\NoNapp\Recovery`. Each listed checkpoint is validated for metadata, installed destination identity, hash integrity and canonical installed AutoStart executable path. Checkpoint selection accepts an ID only, never arbitrary external paths; managed reparse points are rejected. No registry write, Agent stop/start or installed file modification is performed by the public command. The underlying `Invoke-NoNappAuthorizedRecovery` is **internal experimental code**, requires explicit approval, a clean preflight and an extra safety checkpoint; it is not exposed as a production `Apply` action. Do not use the internal restore directly on an installed system yet. CI executes temporary-root `Test-RecoveryCommand.ps1`; live installed recoveries, failure recovery and trust/retention policies remain pending.

```powershell
.\installer\Recovery-NoNapp.ps1 -Action List
# Only after List reports a VALID checkpoint:
.\installer\Recovery-NoNapp.ps1 -Action Preview -CheckpointId '<id from List>'
```

**Recovery read-only command local Windows PASS — 2026-11-02.** User ran `Test-RecoveryCommand.ps1` on branch `5da7c64` and obtained `PASS: recovery catalog, preview, checkpoint tamper, traversal and unauthorized restore rejection`. Next, `Recovery-NoNapp.ps1 -Action List` reported `[recovery] READ-ONLY. No Agent, installed file or registry changes.` and `[recovery] No completed checkpoints found.` This is expected prior to the first real installed-path upgrade. CI #296 had already passed. The user-facing restore/apply operation remains disabled; no production upgrade or rollback has been performed.

### Consent-gated Recovery Integration local Windows PASS — 2026-11-03

User ran `tests/manual/Test-RecoveryIntegration.ps1` after updating to `ad22c8c`. On a temporary install tree, the combined consent/restore path refused unauthorized recovery, created a current-version safety checkpoint, restored the original Agent/CLI test bytes, verified the previous STOPPED/no-AutoStart state and retained the safety checkpoint. Terminal output ended with `PASS: integrated recovery refuses unauthorized requests and restores files/state with safety checkpoint`. Windows CI #316 passed the same isolated integration. This is **not** an installed-path restore and uses mocked callbacks; user-facing Apply remains disabled pending real executable and recovery/rollback acceptance.

## Consolidated final acceptance (2026-11-03, pending Windows execution)

The existing read-only `Recovery-NoNapp.ps1` still supports only `List` and `Preview`. The internal (not public) recovery integration has been wired into the **real-binaries disposable test**, which now verifies that missing consent or incorrect confirmation leave the temporary binaries and checkpoint count unchanged; correct confirmation restores the previous feature version while retaining the intermediate real-binary version as a safety checkpoint. The original installed executable hashes, actual HKCU Run value, and original installed Agent state must pass the existing cleanup checks.

Run the combined local acceptance from normal PowerShell **after Windows CI passes**:

```powershell
cd "$HOME\Desktop\NoNapp"
git pull --ff-only
.\tests\manual\Test-FinalAcceptance.ps1
```

This runs the isolated manager, transaction, readiness, checkpoint, catalog, consent and integration checks without interrupting the installed Agent. When no user jobs are active, the **separately opt-in** full acceptance is:

```powershell
.\tests\manual\Test-FinalAcceptance.ps1 -AllowAgentInterruption
```

The second form temporarily stops and restores the installed Agent and tests actual Agent/CLI executables in a disposable directory, **not** the production installation. If it fails, preserve the diagnostics and examine installed Agent `status`/`doctor` before continuing. The installed-path upgrade, production Apply, automatic hook activation, and safe live uninstall are **still pending explicit rollout approval**. CI syntax-checks the interactive real-binaries script; it does not run it on the hosted runner.

## Final consolidated Windows acceptance — PASS, 2026-11-03

User ran `Test-FinalAcceptance.ps1 -AllowAgentInterruption` on feature commit `1cf438f`. Every isolated manager/transaction/readiness/checkpoint/consent/integration suite passed. In the live disposable-binaries phase the test published real self-contained Agent/CLI, temporarily stopped the installed Agent, performed fresh install, running upgrade, injected rollback, intermediate original-version swap and consent-gated recovery. Both missing consent and invalid confirmation were rejected without modifying the temporary binary hashes or checkpoint inventory. An authorized restore verified the desired binary hashes and the safety checkpoint containing the replaced intermediate version. Cleanup verified original installed binaries and real HKCU Run unchanged; installed Agent restored `RUNNING`. Final line: `[PASS] Final acceptance: isolated suites and real-binary Recovery/Consent completed`. GitHub Windows CI #328 succeeded on the corresponding branch.

**Disposition:** all *isolated* implementation and recovery acceptance gates completed; stop repeating these unless code changes. Remaining production rollout gates are deliberately distinct:

1. **Production recovery apply entrypoint:** user-facing `Recovery-NoNapp.ps1` remains List/Preview only; the underlying consent-gated internal function must be packaged, reviewed, and proven before allowing recovery on installed files. A durable safety checkpoint exists, but checkpoint creation and restore must survive power/process interruption and file-permission problems.
2. **Real installed-path upgrade:** explicitly approved maintenance window with no active tasks, status/preflight, preservation of original binaries/Run entry and post-update verification; only then execute non-`ValidateOnly` installer. Do not perform unattended production upgrade.
3. **Persistent shell activation:** reversible, opt-in deployment to actual PowerShell profiles and Clink discovery directory with fresh-session checks, reboot, and re-disable/uninstall verification. Disposable tests alone do not constitute persistent activation.
4. **Safe uninstall and public release:** verify uninstall/rollback on disposable user profile, preservation of backups/logs, no accidental process/system changes, documentation and CI review. Merge/tag/release only after explicit approval.

**Current status:** PR #4 draft, main untouched, installed binaries and startup unmodified by tests. CI #328 PASS; do not claim public release readiness yet.

## Production installed-path upgrade — Windows PASS, 2026-11-03

At feature revision `9268165`, user completed preflight with `Agent: RUNNING` and login startup `CONFIGURED`; independently backed up the previous installed Agent/CLI and SHA-256 plus HKCU Run entry at `%LOCALAPPDATA%\NoNapp\PreUpgrade-20261103-104200`. Then `installer/Install-NoNapp.ps1` published both self-contained executables, re-ran installed-readiness successfully, and created durable previous-version checkpoint `checkpoint-02df5475b45442319dc55c1d5a37e017`. Transaction replaced actual installed executables and verified Agent `RUNNING`. Post-upgrade `doctor`: Agent RUNNING, login auto-start CONFIGURED, Agent executable FOUND, error log none. Read-only Recovery List reported the checkpoint VALID, prior AgentRunning TRUE and prior AutoStart TRUE. User finished with `[PASS] Real installed upgrade completed; Agent RUNNING.` **This closes the real installed upgrade gate, not real checkpoint restoration, persistent PowerShell/Clink activation, or live uninstall.** Retain both backup locations. PR #4 remains draft, main not merged; no release/tag approved.

## Persistent current-user shell activation — staged, NOT enabled on user machine (2026-11-03)

The reversible opt-in manager `installer/Manage-NoNappPersistentHooks.ps1` supports `-Action Status`, `Enable -ClinkExe <existing Clink executable>`, and `Disable`. PowerShell integration uses the already-tested profile managers for Windows PowerShell and PowerShell 7 and keeps per-profile backups/journals. CMD integration embeds the installed NoNapp CLI in a separate managed Lua file, registers a dedicated script directory using Clink's supported `installscripts` command, and (only if the current user's CMD AutoRun is absent) opts into Clink's `autorun install`. This **changes future CMD behavior** and is not enabled by the NoNapp installer. An existing CMD AutoRun is blocked rather than overwritten, regardless of its contents. `Disable` uses the manager journals and refuses to remove an altered owned AutoRun. All changes are user-scoped; no SYSTEM or machine-level Clink install is attempted.

**First local action, read-only:**
```powershell
cd "$HOME\Desktop\NoNapp"
git pull --ff-only
.\installer\Manage-NoNappPersistentHooks.ps1 -Action Status
```

Inspect status, current user CMD AutoRun and known portable Clink path before any Enable. Run `Enable` only after the owner confirms that no active commands need protection and that a change to new CMD/PowerShell sessions is acceptable. Actual profile/Clink persistent activation, fresh-session A/B/C `powercfg /requests`, reboot and reversible Disable remain **pending live Windows acceptance**. If the existing AutoRun is present, do not force-enable: inspect and design an ownership-preserving integration first. If setup errors, do not manually delete profile blocks/journals; preserve diagnostics. An isolated CI smoke test checks Status and rejection of a nonexistent Clink executable. CI does not perform permanent activation.

## Existing Clink AutoRun compatibility (2026-11-03)

Clink 1.9.35 installed via WinGet may configure CMD AutoRun itself while remaining absent from the PowerShell PATH. The user's observed value is "C:\Program Files (x86)\clink\clink.bat" inject --autorun --profile ~\clink.

The persistent manager now accepts a standalone quoted Clink batch launcher only when it is in the same directory as the explicitly selected Clink command binary. Chained commands, redirected output, foreign launchers and altered switches remain blocked. With an existing Clink entry, the manager only registers its dedicated NoNapp Lua scripts directory via Clink installscripts; it never invokes autorun install/uninstall on the pre-existing entry. The exact AutoRun is verified unchanged after registration and stored for diagnostic comparison. Disable deregisters only NoNapp's scripts, removes managed Lua/profile blocks and leaves third-party AutoRun untouched. CI tests recognition without registry edits.

For the real Windows activation, identify an existing Clink command executable in the recorded installation directory and pass its full path using -ClinkExe. Do not run Enable until CI passes, no protected jobs are active and the installed Agent/CLI compatibility is confirmed. Real activation/Disable/reboot gates remain open and PR #4 stays draft.

## Real persistent shell hook activation — Windows setup PASS, runtime gates pending (2026-11-03)

User ran `installer/Manage-NoNappPersistentHooks.ps1 -Action Enable -ClinkExe 'C:\Program Files (x86)\clink\clink_x64.exe'` against the already-upgraded installed Agent/CLI. Clink reported version `1.9.35.fa48d0`. Output confirmed the pre-existing CMD AutoRun was recognized and preserved, Windows PowerShell and PowerShell 7 ConsoleHost profiles were both enabled with individual backup paths, the managed Clink Lua script was created, and `clink installscripts` registered `%LOCALAPPDATA%\NoNapp\ShellHooks\ClinkScripts`. The post-enable `Status` command confirmed both profiles `ENABLED`, Clink `ENABLED`, CMD AutoRun `PRESENT`, and persistent Clink `MANAGED`. Installed CLI `doctor` still reported Agent `RUNNING`, login auto-start `CONFIGURED`, executable `FOUND`, and error log `none`.

**Gate completed: live persistent registration and immediately healthy installed Agent.** This does **not** yet prove runtime BEGIN/END from fresh PowerShell 5.1, PowerShell 7 or CMD, release after command completion, recovery after Ctrl+C, reboot persistence, or safe reversal with `Disable`. Compare `powercfg /requests` before/during/after from a separate elevated `powershell.exe -NoProfile` console to avoid the measuring console itself triggering a NoNapp shell hook. Do not perform a production upgrade/uninstall while hooks are active. PR #4 remains draft.

## Real Windows PowerShell 5.1 persistent command lifecycle — PASS (2026-11-03)

Following successful production persistent hook activation, user opened a **fresh Windows PowerShell 5.1** console (no disposable harness). `$global:NoNappShellHooksActive` returned `True`. During `Start-Sleep -Seconds 60`, a second elevated PowerShell running `powercfg /requests` showed `SYSTEM: [PROCESS] ...AppData\\Local\\Programs\\NoNapp\\NoNapp.Agent.exe` and `NoNapp: a recognized task is running`, with `DISPLAY: None`. After the command completed and the prompt returned, a repeated `powercfg /requests` showed `SYSTEM: None` and `DISPLAY: None`. **PASS:** actual installed persistent Windows PowerShell hook automatically raises and clears the SYSTEM request around a built-in command. This is the observed manual output, not an automated assertion. PowerShell 7, CMD/Clink, interrupts, reboot, rollback/Disable and uninstall are separate remaining live gates.

## Real PowerShell 7.6.9 persistent hook lifecycle — PASS (2026-11-03)

User opened a fresh PowerShell 7.6.9 shell with permanent NoNapp ConsoleHost integration and confirmed `$global:NoNappShellHooksActive` returned `True`. During `Start-Sleep -Seconds 60`, an elevated separate `powercfg /requests` showed `SYSTEM: [PROCESS] ...AppData\\Local\\Programs\\NoNapp\\NoNapp.Agent.exe` with `NoNapp: a recognized task is running`; `DISPLAY: None`. After return to prompt, another `powercfg /requests` reported `SYSTEM: None`, `DISPLAY: None`. **PASS** for production-installed persistent PowerShell 7.6.9 lifecycle on a built-in cmdlet. Windows PowerShell 5.1 and PowerShell 7.6.9 both now have independently verified real-world active/idle behavior. CMD/Clink and reboot / reversible Disable remain outstanding gates; PR #4 remains draft.

## Real persistent CMD / Clink 1.9.35 command lifecycle — PASS (2026-11-03)

The user opened a fresh ordinary `cmd.exe` after persistent hook activation. Its startup banner showed `Clink v1.9.35.fa48d0`. The user ran `echo Clink test` and `timeout /t 60 /nobreak`. In a separate elevated PowerShell, `powercfg /requests` during the timeout showed `SYSTEM: [PROCESS] ...AppData\\Local\\Programs\\NoNapp\\NoNapp.Agent.exe` and reason `NoNapp: a recognized task is running`, with `DISPLAY: None`. A second check after returning to the CMD prompt showed `SYSTEM: None`, `DISPLAY: None`. **PASS:** production-installed CMD/Clink persistent hook active/idle request lifecycle. The observed timeout final line printed `Waiting for 0 seconds`, consistent with return to prompt; elapsed wall-clock time was not independently measured. Combined live baselines now PASS for Windows PowerShell 5.1, PowerShell 7.6.9 and CMD/Clink 1.9.35. Ctrl+C recovery, reboot persistence and reversible Disable remain separate open gates. Keep PR #4 draft.

## Real persistent CMD / Clink premature interruption lifecycle — PASS for guard release (2026-11-03)

In a fresh CMD with Clink v1.9.35.fa48d0, user ran `timeout /t 120 /nobreak`. The submitted output showed `Waiting for 114 seconds, press CTRL+C to quit ...` followed by a return to the `C:\\Users\\Alilo>` prompt *before* the full timeout elapsed. An elevated, separate `powercfg /requests` displayed `SYSTEM: [PROCESS] ...AppData\\Local\\Programs\\NoNapp\\NoNapp.Agent.exe` / `NoNapp: a recognized task is running` while active; a subsequent check after the CMD prompt returned displayed `SYSTEM: None`. `DISPLAY: None` in both snapshots. **PASS: no leaked SYSTEM hold after premature command termination.** The provided terminal transcript is consistent with a Ctrl+C interruption, but does not independently log the actual keypress; avoid inferring more than the observation. PowerShell interrupt tests in the real persistent sessions, reboot persistence, reversible Disable/restore and uninstall remain distinct live gates; PR #4 is still draft.

## Real PowerShell 7.6.9 persistent Ctrl+C interruption — PASS (2026-11-03)

The user opened a normal PowerShell 7.6.9 with permanent ConsoleHost hooks; `$global:NoNappShellHooksActive` returned `True`. They ran `Start-Sleep -Seconds 120` and explicitly confirmed pressing **Ctrl+C** to interrupt it (the keypress does not appear in the terminal transcript). While it was running, a separate elevated `powercfg /requests` showed `SYSTEM: [PROCESS] ...AppData\\Local\\Programs\\NoNapp\\NoNapp.Agent.exe` with `NoNapp: a recognized task is running`; `DISPLAY: None`. After Ctrl+C and return to the PowerShell prompt, a second `powercfg /requests` showed `SYSTEM: None` and `DISPLAY: None`. **PASS:** real production-installed persistent PowerShell 7 hook releases its SYSTEM sleep request after explicit Ctrl+C interruption. Windows reboot persistence and reversible Disable still await live acceptance; keep PR #4 draft.

## Real reboot persistence — independent no-profile verification PASS (2026-11-03)

User rebooted Windows and confirmed that a fresh PowerShell 7.6.9 session automatically had `$global:NoNappShellHooksActive = True`. Installed CLI `doctor` after reboot showed Agent `RUNNING`, login auto-start `CONFIGURED`, Agent executable `FOUND` and error log `none`. During a `Start-Sleep -Seconds 60` command, an initial measurement from another PowerShell with a loaded profile showed the NoNapp SYSTEM hold in both samples; this was not by itself evidence of a stuck hold because the measuring shell's hook could create the request during `powercfg`.

The user then repeated all three measurements from a **separate `pwsh.exe -NoProfile` console**, verifying `$global:NoNappShellHooksActive` was unset there. Its elevated `powercfg /requests` snapshots were `SYSTEM: None` before the work, `SYSTEM: [PROCESS] ...AppData\\Local\\Programs\\NoNapp\\NoNapp.Agent.exe` with `NoNapp: a recognized task is running` during `Start-Sleep -Seconds 60` in a regular hooked PowerShell 7, and `SYSTEM: None` after completion; `DISPLAY: None` throughout. **PASS: reboot autostart, persistent PowerShell 7 hook autoload, and automatic SYSTEM acquire/release after reboot.** Do not extrapolate reboot persistence to untested CMD or PowerShell 5.1 without separate post-reboot tests. Reversible Disable and restoration of managed profiles/Clink scripts are still pending live acceptance. PR #4 remains draft.

## Real persistent hooks Disable and preservation — PASS (2026-11-03)

After Windows PowerShell 5.1, PowerShell 7.6.9, CMD/Clink runtime and reboot tests, user opened PowerShell 7 without a profile and ran `installer/Manage-NoNappPersistentHooks.ps1 -Action Disable` on the actual installed current-user hooks. Output confirmed `NoNapp Clink: DISABLED; only managed Lua removed`, the dedicated `%LOCALAPPDATA%\\NoNapp\\ShellHooks\\ClinkScripts` path uninstalled, and both `PowerShell7` and `WindowsPowerShell` managed profile blocks removed. A separate `Status` repeated both PowerShell hooks `DISABLED`, Clink `DISABLED`, `CMD AutoRun: PRESENT` and `NoNapp persistent Clink activation: NOT MANAGED`. User captured the CMD AutoRun string before and after Disable and `$before -ceq $after` returned `True`. Installed CLI `doctor` after Disable showed Agent `RUNNING`, login auto-start `CONFIGURED`, executable `FOUND`, error log `none`. **PASS:** real Disable removes only NoNapp-managed hooks, preserves the existing Clink AutoRun value and leaves the installed Agent healthy. The exact string comparison confirms value equality, not a separate byte-level registry export. Re-enabling hooks, runtime retest after re-enable and production uninstall/recovery are *not* yet verified. Keep PR #4 draft.

## Real persistent hooks re-enable after Disable — PASS (2026-11-03)

Following the previous confirmed live Disable, the user executed `installer/Manage-NoNappPersistentHooks.ps1 -Action Enable -ClinkExe 'C:\Program Files (x86)\clink\clink_x64.exe'` in PowerShell 7. Output confirmed an existing Clink CMD AutoRun was recognized and preserved, new per-profile backups were created for both PowerShell 7 and Windows PowerShell, the managed Lua script was enabled, and `%LOCALAPPDATA%\NoNapp\ShellHooks\ClinkScripts` was registered again. Both immediate and separately invoked `-Action Status` outputs showed PowerShell7 `ENABLED`, WindowsPowerShell `ENABLED`, Clink `ENABLED`, CMD AutoRun `PRESENT`, and persistent Clink `MANAGED`. Installed CLI `doctor` still reported Agent `RUNNING`, login auto-start `CONFIGURED`, executable `FOUND`, and error log `none`.

**PASS:** live managed configuration restoration across Enable → Disable → Enable; Agent health preserved. **Not yet verified:** actual fresh-shell command protection/release *after* this re-enable; preserve this distinction. Keep PR #4 draft pending runtime recheck and remaining production release gates.

## Live runtime retest after Enable → Disable → Enable — PASS (2026-11-03)

Following the successful reactivation of both managed PowerShell ConsoleHost profiles and the dedicated Clink scripts directory, the user performed **fresh-shell** real Windows runtime checks:

- **PowerShell 7.6.9:** `$global:NoNappShellHooksActive` returned `True`. User ran `Start-Sleep -Seconds 30`. The separately captured `powercfg /requests` snapshots showed `SYSTEM: [PROCESS] ...AppData\\Local\\Programs\\NoNapp\\NoNapp.Agent.exe` with `NoNapp: a recognized task is running` during the command, and `SYSTEM: None` after it returned to the prompt. `DISPLAY: None` in both snapshots.
- **CMD / Clink 1.9.35:** A fresh CMD displayed the Clink version banner. User ran `timeout /t 30 /nobreak`; output ended `Waiting for  0 seconds, press CTRL+C to quit ...` and returned to the prompt. The corresponding `powercfg /requests` snapshots showed the installed NoNapp Agent holding `SYSTEM` during execution and `SYSTEM: None` afterward, with `DISPLAY: None`.

**PASS: managed configuration re-enable restored the observed real command-guard lifecycle** in both PowerShell 7 and CMD/Clink. Thus the live Enable → Disable → Enable cycle, followed by PowerShell/CMD runtime acquire/release, is now verified. The latest monitoring-console transcripts do not individually show a `-NoProfile` flag; a prior independent baseline used `pwsh.exe -NoProfile` to rule out a self-generated measurement hold. Do not claim broader behavior than the paired observed results. Real uninstall, production recovery restore and all public-release gates remain separate decisions. PR #4 stays Draft.

## Production recovery inventory and read-only preview — PASS (2026-11-03)

After the live persistent hook Enable → Disable → Enable acceptance, user ran `git pull --ff-only` and then `installer/Recovery-NoNapp.ps1 -Action List` on the real installation. The command announced `READ-ONLY` and showed a single checkpoint `02df5475b45442319dc55c1d5a37e017` with `Status VALID`, `PriorAgentRunning True`, `PriorAutoStart True`, and no reported problem.

The user then ran `Recovery-NoNapp.ps1 -Action Preview -CheckpointId '02df5475b45442319dc55c1d5a37e017'`. Preview reported:
- Existing Agent SHA-256: `507DA7BC389E39EB9C132B85AFF01776CCDC0C693817CE3F989ACA35E0086755`
- Existing CLI SHA-256: `0A51759375DB2A043204D521F9AAA2470912AC6A9FF2A4D87BA4BCE336635E98`
- Restore Agent SHA-256: `42E658CA7BB178DA33E510BCE265B1B029A59318163249F718252D0720128F4A`
- Restore CLI SHA-256: `9834EE4D33A7126AAF011865377050B228BCFD4B87B05605276B237DA390635C`
- `RestoreRunning True`, `RestoreAutoStart True`, `WillModifySystem False`.

The tool explicitly stated `Preview only. Restore application is not enabled through this command.` Installed CLI `doctor` afterward reported `Agent: RUNNING`, `Login auto-start: CONFIGURED`, `Agent executable: FOUND`, and `Error log: none`.

**PASS:** the real prior-version checkpoint is readable, passes hash/integrity/installation-target checks, and produces a non-mutating recovery plan while the current Agent remains healthy. **NOT tested:** any recovery apply on production installed binaries. The public entrypoint exposes only List/Preview; consent-gated restore is internal and has passed isolated tests, not this production gate. Because managed shell hooks are currently active, the read-only upgrade/recovery readiness function should refuse an installed-binary replacement until hooks are intentionally disabled. Keep PR #4 draft; no live restore, uninstall, merge, tag or release was authorized.

## Production recovery/upgrade safety preflight — observed live block (2026-11-03)

While both production PowerShell and CMD/Clink managed hooks remained enabled, the user ran `installer/Test-NoNappUpgradeReadiness.ps1`. The command explicitly reported `Read-only upgrade readiness check: no build, stop, registry edits or file writes`, with Agent `RUNNING` and login auto-start `CONFIGURED`. It printed installed Agent SHA-256 `507DA7BC389E39EB9C132B85AFF01776CCDC0C693817CE3F989ACA35E0086755` and CLI SHA-256 `0A51759375DB2A043204D521F9AAA2470912AC6A9FF2A4D87BA4BCE336635E98`, matching the hashes observed in the earlier Recovery Preview. The preflight warned `Managed PowerShell profile journal exists; disable hooks before upgrade` and `Managed Clink journal exists; disable hook before upgrade`, then threw `BLOCKED: upgrade readiness checks failed. Installed NoNapp was not changed.` Installed `doctor` afterward still reported Agent `RUNNING`, auto-start `CONFIGURED`, executable `FOUND` and error log `none`.

**PASS:** real installed preflight fails closed with active hooks and leaves the current system healthy. This does not demonstrate production Recovery Apply, which remains intentionally unavailable from `Recovery-NoNapp.ps1`.

## Additional isolated recovery guard coverage

`tests/manual/Test-RecoveryActiveHooksGuard.ps1` uses a temporary mock installation and checkpoint, valid explicit consent and a complete expected `RESTORE <checkpoint-id>` confirmation. It checks independent PowerShell-journal, Clink-journal and combined states, each required to fail at the **readiness gate** before any changes. It asserts the temporary executables' hashes remain unchanged, no extra safety checkpoint is created and no start/stop/startup mutation callback is called. CI and the isolated FinalAcceptance suite exercise this. The test does not touch the user's installed Agent, real HKCU Run, personal profiles, Clink registry, or production checkpoint.

## Live Windows verification of isolated active-hook Recovery guard — PASS (2026-11-03)

User fast-forwarded local `feature/interactive-shell-hooks` checkout to `ce03a8c` and ran `tests/manual/Test-RecoveryActiveHooksGuard.ps1` in PowerShell 7.6.9. All four expected lines were observed:

- `[PASS] PowerShell active hook(s) reject fully consented recovery before mutation.`
- `[PASS] Clink active hook(s) reject fully consented recovery before mutation.`
- `[PASS] Both active hook(s) reject fully consented recovery before mutation.`
- `PASS: isolated recovery is fail-closed for PowerShell, Clink and combined hooks, preserving all state.`

Immediately afterward, a **real, read-only** `Manage-NoNappPersistentHooks.ps1 -Action Status` confirmed PowerShell 7 and Windows PowerShell managed blocks `ENABLED`, Clink `ENABLED`, CMD AutoRun `PRESENT`, Clink persistent activation `MANAGED`. Installed CLI `doctor` confirmed Agent `RUNNING`, auto-start `CONFIGURED`, executable `FOUND`, errors `none`.

The two GitHub Actions runs for the related commit `ce03a8c` also completed successfully: runs `41645537499` and `41645547499`.

**PASS:** safety preflight rejects correctly consented isolated restore for three active-hook configurations without mutating its isolated installation, and the actual NoNapp installation remains healthy. It **does not verify** a production Recovery Apply or production uninstall, which are still pending release gates. No Agent interruption was performed.

## Real Windows isolated Final Acceptance suite — PASS (2026-11-03)

The user pulled feature HEAD `82a61e5` and ran `tests/manual/Test-FinalAcceptance.ps1` **without** `-AllowAgentInterruption` in PowerShell 7.6.9. All nine isolated test scripts completed successfully:

1. PowerShell profile manager (enable/disable, idempotence, user edits and tamper refusal).
2. Clink managed scripts (enable/disable, idempotence, collision and tamper refusal).
3. Installer rollback (10 fault-injection cases covering both initial Agent running states; 2 successful deployments).
4. Upgrade readiness (running/stopped states, rogue/duplicate processes, changed startup, live-hook journal representations, missing CLI).
5. Durable recovery checkpoints (STOPPED/RUNNING, tamper refusal).
6. Recovery catalog, preview, path traversal and unauthorized restore rejection.
7. Exact recovery consent validation.
8. Integrated consent-gated isolated recovery (creates and retains a current-version safety checkpoint).
9. Fully consented recovery refusal for PowerShell, Clink and combined active hook journals.

The test explicitly printed `[PASS] Isolated installation, recovery, consent, PowerShell and Clink suites`, `Real-binaries test skipped (requires -AllowAgentInterruption)`, and `Installed Agent and real Windows startup were not changed.` Post-test installed `doctor` still reported `Agent: RUNNING`, `Login auto-start: CONFIGURED`, executable `FOUND` and error log `none`.

**PASS:** observed on real Windows; the isolated exercise did not stop the installed Agent or prove production restore/uninstall success. PR #4 remains Draft.

## Isolated uninstall preflight guard (new automated safety coverage)

The production `Uninstall-NoNapp.ps1` invokes the extracted read-only `Assert-NoNappUninstallHookReadiness` check before attempting to stop an Agent. It refuses active PowerShell or Clink managed journals as before. The guard is testable with an explicit temporary `HookStateRoot`; the new `tests/manual/Test-UninstallActiveHooksGuard.ps1` checks missing journal root, unrelated files, PowerShell journal, Clink journal, and combined state, and statically verifies the production uninstaller invokes the guard before its first Agent stop. The test **never calls the real uninstaller**, and checks its temporary executable hashes and unrelated file preservation. This is a *safety preflight test*, not proof of a complete real uninstall.

## Live Windows isolated uninstall safety guard — PASS (2026-11-03)

User fast-forwarded local `feature/interactive-shell-hooks` to `8daf699` and ran `tests/manual/Test-UninstallActiveHooksGuard.ps1` in PowerShell 7.6.9. The observed output was:

- `[PASS] Uninstaller preflight allows absent hooks and ignores unrelated files.`
- `[PASS] PowerShell managed hooks block uninstall before Agent stop.`
- `[PASS] Clink managed hooks block uninstall before Agent stop.`
- `[PASS] Both managed hooks block uninstall before Agent stop.`
- `PASS: isolated uninstall preflight blocks active hooks and preserves files/state.`

Follow-up real `Manage-NoNappPersistentHooks.ps1 -Action Status` returned both PowerShell7 and WindowsPowerShell `ENABLED`, Clink `ENABLED`, `CMD AutoRun: PRESENT`, Clink persistent activation `MANAGED`. Installed CLI `doctor` returned Agent `RUNNING`, login auto-start `CONFIGURED`, Agent executable `FOUND`, and `Error log: none`.

**PASS:** isolated uninstaller refusal for active managed hook configurations; installed NoNapp remains healthy. The test **does not actually invoke production Uninstall-NoNapp.ps1** and thus does not prove the runtime rejection path or full uninstall/reinstall success. No uninstallation, Agent interruption, recovery apply, merge or release took place; PR #4 remains draft.

## Real installed-state uninstall readiness check — PASS (2026-11-03)

After the isolated uninstaller test passed, the user executed `git pull --ff-only` (already up to date), dot-sourced `installer/NoNapp.UninstallReadiness.ps1`, and invoked the **same read-only guard used by production Uninstall-NoNapp.ps1**, `Assert-NoNappUninstallHookReadiness -HookStateRoot (Join-Path $env:LOCALAPPDATA 'NoNapp\\ShellHooks')`. The guard threw its expected `Active managed shell hooks found...` error. The caller caught this specific refusal and printed `[PASS] Uninstall correctly blocked by active hooks.` A subsequent installed CLI `doctor` reported Agent `RUNNING`, login auto-start `CONFIGURED`, executable `FOUND`, errors `none`.

**PASS:** the live machine's *real managed-hook journal state* is rejected by the production uninstall guard. The full `Uninstall-NoNapp.ps1` script was **not executed**; neither real uninstallation nor a true end-to-end uninstall/reinstall has yet been tested. The test intentionally did not stop or modify the installed Agent, user profiles, CMD AutoRun, Clink scripts or HKCU startup. Both CI runs on `834a0b9` completed with success (`41652219599`, `41652230757`). PR #4 remains Draft.

## Isolated install → uninstall → reinstall lifecycle test (2026-11-03)

The user's original fixed-path production Uninstaller now delegates its existing operations to a shared transaction with injectable callbacks. It still checks managed hooks before stopping the installed Agent, only deletes known NoNapp executables, preserves unknown files, and removes the current-user Run entry. The transaction performs its own guard before mutations, so the test can exercise the same logic with a disposable install root and simulated Agent/Run state. The existing isolated uninstall guard test's static assertion has been adapted to the new wrapper and transaction.

New `tests/manual/Test-InstallerUninstallLifecycle.ps1` tests first installation, active-hook refusal, failed stop, Agent still running, uninstall with an unrelated file preserved, reinstall of a different sentinel version, removal of an empty directory, and repeated uninstall. It is in Windows CI and the isolated Final Acceptance suite. **No production install/uninstall was performed.** This is *source-level transaction integration* with sentinel files rather than executable-level Windows application installation; the live end-to-end release gate remains untested. PR #4 remains Draft.

## Live Windows isolated install/uninstall/reinstall lifecycle — PASS (2026-11-03)

User fast-forwarded `feature/interactive-shell-hooks` to `ec2c98b` and ran `tests/manual/Test-InstallerUninstallLifecycle.ps1` in PowerShell 7.6.9. Output confirmed:

- `PASS: deployment transaction installed Agent/CLI and verified RUNNING.` and `[PASS] Isolated initial install.`
- `[PASS] Active hooks reject uninstall before mutation.`
- `[PASS] Stop failure preserves binaries and startup.`
- `[PASS] Remaining Agent blocks removal.`
- A warning `Unknown files remain in installation directory and were preserved.`, followed by `[PASS] Uninstall preserves unrelated file.`; preserving that unrelated sentinel is **expected and desirable**.
- A second deployment transaction succeeded, then `[PASS] Reinstall restores different version and startup.`
- `PASS: isolated install/uninstall/reinstall lifecycle and repeated uninstall.`

Post-test `Manage-NoNappPersistentHooks.ps1 -Action Status` showed managed PowerShell 7 and Windows PowerShell profile blocks `ENABLED`, Clink `ENABLED`, CMD AutoRun `PRESENT`, and persistent Clink integration `MANAGED`. Installed CLI `doctor` showed Agent `RUNNING`, login auto-start `CONFIGURED`, installed executable `FOUND`, error log `none`.

The two GitHub Windows Actions runs on commit `ec2c98b` completed with `success` (runs `41656038436`, `41656045322`).

**PASS:** both real Windows execution of the isolated transaction-level lifecycle test and current installed Agent/hook health. The test uses sentinel test files and simulated running/startup callbacks; it **does not** prove end-to-end executable-level physical uninstall/reinstall of production NoNapp. Review of PR #4 remains pending and PR is Draft; no merge, release or real uninstall was performed.

## Live Windows full isolated FinalAcceptance retest after uninstall lifecycle refactor — PASS (2026-11-03)

After updating the checkout to `4910efb`, the user ran `tests/manual/Test-FinalAcceptance.ps1` **without** `-AllowAgentInterruption`. The output showed that **all eleven isolated test scripts** passed: PowerShell profile management, Clink management, ten injected installer rollback cases and two isolated deployment cases, upgrade readiness, recovery checkpoint validation, recovery list/preview, recovery consent, recovery integration, active-hook recovery refusal, uninstall preflight refusal, and the full isolated install → uninstall → reinstall lifecycle. The final suite printed `[PASS] Isolated installation, recovery, consent, PowerShell and Clink suites`, `Real-binaries test skipped (requires -AllowAgentInterruption)`, and `Installed Agent and real Windows startup were not changed.`

Installed CLI `doctor` after the suite confirmed Agent `RUNNING`, login auto-start `CONFIGURED`, executable `FOUND`, error log `none`. The deliberate warning about preserving an unrelated file in a temporary install was expected.

**PASS:** post-refactor isolated regression acceptance on Windows. **Scope limit:** `Test-FinalAcceptance.ps1` did not run the real-binary interruption/isolated executable test and did not perform physical uninstall/reinstall of the installed NoNapp or real production Recovery Apply. PR #4 remains Draft, with no merge, tag or release.

## Code review: retry Windows power-request release failures — CI PASS (2026-11-03)

Final review identified a retryability issue in `ProcessWatcher.End`: the observed process was removed before `TaskRegistry.End` could complete. If `PowerClearRequest` failed, later reconciliation could not retry. The watcher now invokes the registry release **before** removing the observation, and on a `Win32Exception` retains it for a later 2-second reconciliation pass. The shell expiry sweeper now catches release failures and retries on a later tick. Deterministic .NET tests use an injected one-time power-release failure to verify retained holds and successful subsequent removal, including the watcher path.

**Verified:** GitHub Windows Actions runs `41699050884` and `41699057957` on commit `ded0a0019e681340db5752ecdb75105d09d3bc8b` both completed with `success`. The observed user's existing installed Agent was not replaced or interrupted for this review. **Still pending:** a post-change local deterministic and isolated acceptance rerun, any production real-binary recovery apply, and actual uninstall/reinstall. PR #4 is still Draft, no merge/tag/release.

## Live Windows post-release-retry regression suite — PASS (2026-11-03)

User fast-forwarded their local `feature/interactive-shell-hooks` checkout to `e8c976b` and ran the updated deterministic .NET suite on PowerShell 7.6.9. It ended with **`All 72 tests passed`**. New injected-failure assertions included:
- shell `END` release failure retains a retryable registry hold, then a second release succeeds;
- expiry sweeper retains a failed power-request release for a later retry;
- watcher retains its tracked process after an injected `PowerClearRequest` failure and a second release clears both process observation and registry state.

The diagnostic line `[watcher] Power request release failed for pid=9176; retrying: Injected PowerClearRequest failure` was an **intentional test fault injection**, followed by successful retry and `active=0`, not a genuine Windows error.

The user also executed `tests/manual/Test-FinalAcceptance.ps1` without `-AllowAgentInterruption`. All **eleven** isolated PowerShell/Clink, installer rollback, upgrade readiness, recovery, hook-guard, and uninstall/reinstall lifecycle scripts passed. It explicitly reported that the real-binaries test was skipped and installed Agent/startup were not changed. Follow-up installed CLI `doctor`: Agent `RUNNING`, auto-start `CONFIGURED`, executable `FOUND`, error log `none`.

Two GitHub Actions runs for prior documentation commit `e8c976b` completed successfully: `41707587242` and `41707598756`.

**PASS:** deterministic Windows power-release retry coverage and full isolated regression suite, while existing installation remains healthy. **Not yet verified:** physical production Agent rebuild/install of retry changes, real production Recovery Apply, or real uninstall/reinstall. PR #4 remains Draft; no merge, tag, or public release.

## Real published Agent/CLI, checkpoint recovery and temporary uninstall — Windows PASS (2026-11-03)

User fast-forwarded the feature branch to `c3034b8`, then ran `dotnet run --project tests/NoNapp.Tests/NoNapp.Tests.csproj -c Release`. The deterministic suite finished **`All 80 tests passed`**, including retry of failed shell END while the originating shell remains alive, cancellation of a pending END when the next command begins, the failed sweep retry, and ProcessWatcher retry. The diagnostic `Injected PowerClearRequest failure` was deliberate test fault injection, immediately followed by successful retry, **not** an actual Windows error.

The user executed **`tests/manual/Test-InstallerRealBinaries.ps1 -AllowAgentInterruption -TestCheckpointRecovery -TestIsolatedUninstall`** against the locally built feature branch. It published actual self-contained Windows x64 Agent and CLI executables successfully. The script verified ownership of the installed running Agent, then **temporarily stopped the real installed Agent** while keeping its binaries and HKCU Run entry untouched. It then exercised:

- Fresh install of actual published Agent/CLI into a disposable temporary directory with successful Agent start and process-path/hash checks.
- Upgrade of the temporary running Agent/CLI and restart from that temporary directory.
- Injected deployment failure with successful rollback of temporary executable hashes and restart.
- Deployment of the old installed executable pair into the temporary directory to provide a genuinely different intermediate version.
- Recovery refusal for missing explicit interruption permission and invalid confirmation; temporary binaries and checkpoint inventory remained unchanged.
- Actual consent-gated recovery to the feature binary version from a disposable checkpoint, including verification of binaries, running state, simulated startup entry, and retention of the intermediate-version safety checkpoint.
- Execution of the **production-shared uninstall transaction** against the temporary directory, stopping the temporary Agent, removing only temporary Agent/CLI files, and clearing its **simulated** startup.
- Restoration of the original installed Agent to `RUNNING`, verification of unchanged installed Agent/CLI SHA256 hashes, unchanged **real HKCU Run** entry and original Agent process/path/running state. Temporary test data was cleaned.

The final harness printed **`[PASS] Installed Agent and original files/Registry state verified after cleanup.`** and `PASS: real Agent/CLI temporary install, upgrade and rollback without installed file/registry edits`. Follow-up real installed CLI `doctor` returned Agent `RUNNING`, login auto-start `CONFIGURED`, executable `FOUND` and error log `none`.

The two Windows GitHub Actions runs for source commit `c3034b8349906835c6cdb37c9c44d5a480ba7f1f` both completed with `success`: `41708607849` and `41708616270`.

**PASS:** real-binary disposable install/upgrade/rollback, consented checkpoint Recovery round-trip and uninstall; safe restoration of the original installed Agent. The test **did temporarily interrupt** the installed Agent, but **did not** uninstall, replace, update or restore production installed binary files or real startup. Production `Recovery-NoNapp.ps1` still exposes only List/Preview, and full production uninstall/reinstall remains untested. No merge, tag or release; PR #4 stays Draft.
