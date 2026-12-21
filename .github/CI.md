# NoNapp CI operating and review guide

Baseline main: `3e07f6b5ddbe023246e3e72eecc7675f1873a191`. Scope: `.github/` only. No application/test files or dependency manifests change.

## Exact changes and cache review

- Add draft-only Fast job and explicitly handle all five PR activity types. Add level/head run titles and head/base/tested-commit summaries.
- Keep the Full job ID and ready/main/manual check name `windows`; use `Deferred (draft) - windows` for its skipped draft placeholder.
- Preserve every Full build, deterministic test, PowerShell parser, installer/rollback/uninstall/recovery/shell-hook assertion, and both win-x64 self-contained single-file publishes verbatim.
- Reduce Full timeout from 20 to 10 minutes; Fast is capped at 5. Disable checkout credential persistence for both jobs. Preserve `contents: read`, existing concurrency and main-only push triggers.
- **No new cache is introduced.** In particular, no cross-commit `bin`/`obj`, NuGet lockfile, virtual environment or test-result cache is added. No dependency/version pin or publish flag changes; framework-dependent builds are not substituted for self-contained publish validation. Native within-job incremental builds remain unchanged. New cache/rebuild experiments are deferred to avoid paying for unmeasured complexity on a 94-second job.


## Meaning of Fast and Full

Draft PRs run one `Fast CI` job. Every ready PR update and every main push runs Full. The explicit PR activity list is `opened`, `synchronize`, `reopened`, `ready_for_review`, `converted_to_draft`. Manual dispatch remains Full; there is no manual Fast override. There are no path filters, schedules, duplicate feature push triggers, or new write permissions.

Workflow run titles identify the level and head SHA. Full jobs keep their original names when Full is requested. During a draft run their skipped placeholders are named `Deferred (draft) - ...`, so a skipped Full placeholder cannot impersonate a successful Full check. Scope summaries record the event head, event base and tested merge commit. A summary describes scope, not success: inspect every actual job conclusion.

The existing PR concurrency group is shared across both levels and all readiness cycles. New PR events cancel superseded runs; main pushes and manual runs retain independent groups. Checkout remains pinned to the event's merge SHA for a PR, not a mutable branch name. No workflow/job run from an older head or older readiness cycle may be accepted as current validation.

## Draft/Ready transition audit

This is a static audit of the checked-in workflow expressions, not a claim that live transitions were exercised. Run `node .github/ci/check-workflow.cjs` from the repository root. It uses Node built-ins, executes no application tests, contacts no network, and checks 18 cases. It intentionally supports this workflow's current layout; run actionlint as well after structural changes.

| Event/transition | Event head | Expected execution | Audit result |
|---|---|---|---|
| opened / synchronize / reopened, draft | current event SHA | Fast only | PASS, both modes tested for each event |
| opened / synchronize / reopened, ready | current event SHA | Full, original names | PASS |
| Draft H1 -> synchronize draft H2 -> Ready H2 | H2 | cancel older PR run; new Full H2 | PASS |
| Ready H2 -> synchronize ready H3 | H3 | new Full H3 | PASS |
| Ready H3 -> Draft H3 | H3 | new Fast; supersede prior Full | PASS |
| Draft H3 -> Ready H3 again | H3, unchanged | new Full; do not reuse earlier readiness run | PASS |
| Ready H3 -> Draft H3 -> update H4 -> Ready H4 | H4 | Fast H4, then new Full H4 | PASS |
| reopened ready at H5 | H5 | Full H5 | PASS |
| main push | pushed SHA | Full | PASS |
| workflow_dispatch | selected ref SHA | Full | PASS; not dispatched |

The local pre-push review also confirmed that the validator rejects two unsafe mutations: bypassing the Full draft gate, and removing the `ready_for_review` event. All 68 extracted inline Bash/PowerShell blocks across the two repositories passed syntax-only parsing. Actionlint 1.7.12 passed with external shellcheck/pyflakes integrations disabled; Bash `-n` and the native PowerShell parser were run separately. Application/browser integration suites were not run locally by this CI-only change.

## Manual merge procedure while protection is unavailable

Both repositories currently report `main` as unprotected. Actions configuration cannot prevent a person with write access from merging or pushing directly. Do not upgrade the subscription, change visibility, or modify billing to address this. Until branch protection/rules are available, a maintainer must perform this procedure for every merge:

1. Review the diff, including workflow/security changes. Keep work in draft while iterating; Fast is development feedback only.
2. Make the PR ready. Wait for the automatic `Full CI - <head SHA>` run created by the latest ready/synchronize/reopened event. Do not accept a Fast result, deferred/skipped job, older readiness run, or manual run as a substitute for this PR's Full coverage.
3. Immediately before merge, compare the PR's current head SHA and current base SHA with the Full run's recorded head/base and tested merge SHA. Require all listed Full checks to have actually run and concluded `success`. A workflow-level green badge alone is insufficient. Reject `skipped`, `neutral`, `cancelled`, `timed_out`, missing, or incomplete coverage.
4. If the PR head changes, wait for the new automatic Full run. If main changes, update the PR branch from main, then wait for the resulting automatic Full run against that new head/base. Do not rely on stale integration results.
5. After Ready -> Draft -> Ready, require the newly created Full run even if the head SHA is unchanged. If rapid/out-of-order events or cancellation leave the newest run missing/cancelled, keep the PR unmerged and inspect its current state. A maintainer can initiate a fresh Draft -> Ready transition only after accounting for its cost; never accept an older cancelled or Fast run.
6. Record the accepted run URL, head SHA and base SHA in the merge record, recheck that neither SHA changed, then merge manually only when separately authorized. These CI implementation PRs are to remain draft and unmerged during this task. Monitor the subsequent main-push Full run after any future merge.

When protection becomes available, require every exact Full check listed below, require PRs and up-to-date branches, and configure bypass/direct-push policy explicitly. Do not require `Fast CI` or `Deferred (draft)` names. Drafts may show unmet Full requirements by design; marking ready emits the original Full contexts without path-filter deadlocks. Do not enable a merge queue until `merge_group` coverage is implemented and validated.

## Spending and experimental runs

The **additional experimental Actions budget is at most $10 per month across both repositories**, separate from already existing normal CI. No billing setting is changed and no workflow can enforce this account-wide cap without additional infrastructure/permissions.

For this implementation, publish once and open one draft PR per repository. That permits at most two automatic Fast validation runs; do not perform live readiness-cycle experiments, manual dispatches, or manual reruns. At the configured five-minute Fast timeouts, the two jobs reserve $0.08 compute value in total (5 Linux minutes x $0.006 + 5 Windows minutes x $0.010); reserve $0.10 allowing for setup/cleanup rounding. Actual duration should be much lower. No feature branch push run is expected because push remains main-only.

Track each experimental run by repository, ID, month, OS and `ceil(job seconds/60) * OS rate`, including failed/cancelled attempts. Before any further experiment, subtract actual experimental use already recorded that month from $10 and reserve the complete timeout-based bound. If the remaining budget is unknown or insufficient, do not start it. Future Full checks required for real ready PR updates and main pushes must never be omitted to fit an experimental budget; instead stop discretionary experiments. Other contributors' activity and account usage cannot be capped by this workflow change.

## Cost model (per-job rounding)

Rates verified on 9 November 2026: standard private-repository hosted Linux $0.006/minute, Windows $0.010/minute. Compute value is `sum(ceil(job seconds/60) * OS rate)`; parallel jobs are each billed. Do not apply an additional legacy Windows multiplier. Included account allowances and storage are excluded, so these are compute estimates rather than invoice predictions. [GitHub pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing).

The retained audit contains 557 runs/895 job attempts. Historical duplicate push runs are already addressed on main and receive **zero new savings credit**. The Caddy binary and pip caches are also already merged; warm-cache benefits are a baseline projection, not new savings from this PR. No time savings from test deduplication, new caches or rebuild elimination are assumed here.


The 407 successful historical jobs have median 94s (2 billed Windows minutes), P95 126s (3). Latest main was 100s, also 2 minutes/$0.020. [Main evidence](https://github.com/p20arva/NoNapp/actions/runs/42696451377). Fast is unmeasured; removing Agent/CLI builds, isolated integration tests and publishing from the draft path is budgeted at 1-2 Windows minutes ($0.010-$0.020). Full remains 2 minutes/$0.020 in the representative model; tail runs can cost 3+ minutes.

| Fast share of 100 PR events | Windows billed minutes | Representative compute value |
|---|---:|---:|
| 0% | 200 | $2.00 |
| 25% | 175-200 | $1.75-$2.00 |
| 50% | 150-200 | $1.50-$2.00 |
| 75% | 125-200 | $1.25-$2.00 |
| 100% | 100-200 | $1.00-$2.00; cannot merge without separate Full |

At 50% draft use, additional savings are 0-25%. NoNapp may provide faster feedback without crossing a billed-minute boundary; no dollar saving is guaranteed. No extra paid gate job is added.


For monthly planning: `P*((1-q)*F+q*f)+M*F`, where P counts PR events, q is their Fast fraction, F/f are Full/Fast costs and M is main pushes. The tables count readiness/conversion events among the 100; if instead budgeting 100 pushed commits, add each extra Ready event at Full cost and each extra conversion-to-draft event at Fast cost. Cancellation savings and historical duplicate push waste are not credited. Historical draft proportions are unknown. Cache misses and slow jobs must be rounded separately, not after aggregation.

## Required Full checks

- `windows`

## Full coverage preservation matrix

Fast subset: Windows deterministic C# tests, parsing the PowerShell scripts, and an isolated entrypoint test for read-only Recovery actions and refusal of missing or incorrect Apply consent.

Every listed Full run block, its step condition, OS matrix and checkout history requirement was compared with baseline and retained unchanged. Infra/tool actions are additionally checked by actionlint and cache review.

| Full job ID | Existing check/test step | Existing OS coverage | Full after change | Fast |
|---|---|---|---|---|
| windows | Build prototype | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Build background agent | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Build CLI | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Deterministic tests | windows-latest | unchanged | same command block |
| windows | Parse manual PowerShell test scripts | windows-latest | unchanged | same command block |
| windows | Verify reversible PowerShell profile manager | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Verify opt-in Clink script manager | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Fault-injection installer rollback (isolated) | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Upgrade readiness preflight (isolated) | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Durable recovery checkpoint restore (isolated) | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Recovery command catalog and preview (isolated) | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Recovery consent isolated test | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Consent-gated recovery integration (isolated) | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Reject recovery while persistent hooks are active (isolated) | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Refuse uninstall while managed hooks are active (isolated) | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Install uninstall reinstall lifecycle (isolated) | windows-latest | expanded | Stop, file lock and startup failures with rollback checks |
| windows | Persistent hook disable fault injection (isolated) | windows-latest | new | Clink, AutoRun and managed file rollback |
| windows | Startup entry isolation in a disposable registry key | windows-latest | new | Preserves unrelated values and subkeys |
| windows | Verify read-only recovery List and Preview separation | windows-latest | static check | Apply remains an explicit action |
| windows | Recognize pre-existing Clink AutoRun without ownership | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Persistent hooks status and fail-closed preflight | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Publish self-contained executables | windows-latest | unchanged | Full only; Fast subset documented separately |
| windows | Real executable install and uninstall in disposable paths | windows-latest | new | No installed Agent on the runner; simulated login startup |

All essential test code remains untouched, including repeated same-OS invocations. Full retains the entire baseline command set; Fast does not claim to replace it.

## Limitations and remaining risks

Full CI also runs the Agent singleton lease, rollback fault injection, production admission and consent, and public Recovery entrypoint tests. All these recovery tests use isolated paths or simulated callbacks.

- Unprotected branches allow bypass of this manual policy; a green Fast run is not a security boundary. Review is still necessary for workflow changes.
- GitHub concurrency does not guarantee event queue ordering. A very rapid transition may cancel an otherwise current run; fail closed under the manual procedure and require a fresh current Full run, never an older green result.
- Default checkout tests the event merge commit. Later head/base changes invalidate acceptance; compare both immediately before merging.
- This task audits transitions statically to avoid experimental spending; live readiness transitions and new cold/warm benchmarks are deliberately not performed.
- Cache/tool/network outages, runner image drift and unpinned Python dependency resolution can change durations. Existing pip installs still resolve normally; no installed environment is frozen.
- Deferred jobs may display a skipped UI indicator. They are explicitly named deferred and must not be accepted as completed Full validation. Full contexts only have their original names in ready/main/manual Full mode.
- No automatic budget or merge enforcement is claimed. Do not enable auto-merge for these PRs.

## Acceptance checklist

- [x] Explicit five-event trigger list; main pushes and existing manual dispatch remain Full.
- [x] Draft-only Fast; Ready/Full selection validated for all transitions, including second Ready at unchanged SHA.
- [x] Existing Full names preserved in Full mode; deferred/skipped names cannot impersonate Full validation.
- [x] Existing push deduplication, cancellation, read-only permissions and version pins preserved.
- [x] Every original Full command/step guard, OS matrix and historical checkout depth preserved.
- [x] Workflow syntax, expression contexts, inline shell syntax and transition audit pass before publication.
- [x] Cache hit/miss behavior reviewed; no unverified new cache or application behavior change.
- [x] Manual merge procedure, per-job cost model and $10/month experimental policy documented.
- [ ] Draft PR's automatic Fast check observed; record its actual rounded cost in the experiment ledger.
- [ ] A maintainer later marks ready and verifies every live Full check for the current head/base before any merge.
- [ ] New live warm/cold timing and repeated readiness transitions verified only if later authorized and budgeted.
- [ ] Branch protection configured/verified when available; until then manual procedure is mandatory policy, not enforced by GitHub.
