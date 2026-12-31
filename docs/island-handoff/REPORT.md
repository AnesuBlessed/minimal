# Island redesign and performance report

**Awaiting implementation.** The starting code is [288c342](https://github.com/AnesuBlessed/minimal/commit/288c342e9f8f7bbfe4360b3f68183e0aca0ff1e2). See the [assignment](TASK.md), [starting measurements](optimization-phase5.md) and [earlier review](REVIEW.md).

Update this report on the implementation branch. Replace the status above when work begins. Keep the original reference data unchanged.

## Progress

- [ ] 0 · Verify the starting revision and environment.
- [ ] 1 · Reproduce the baseline and define measurement endpoints.
- [ ] 2 · Reduce idle and retained memory and unnecessary work.
- [ ] 3 · Improve latency, readiness and first input.
- [ ] 4 · Establish shared visual and motion rules.
- [ ] 5 · Implement and inspect all nine views.
- [ ] 6 · Test the dormant Island, interruptions and supporting surfaces.
- [ ] 7 · Compare complete builds and identify remaining gaps.
- [ ] 8 · Verify the branch, commit this report and link the evidence.

## Revisions and test conditions

Record the branch, starting SHA, last tested code SHA, commits, renderer, machine, display, fixtures, workload, commands and any deployment. Group results by environment. Compare builds measured under the same conditions.

## Performance

Enter the sample count, median, slowest result and evidence link for each measured case. Identify each endpoint. Mark each outcome as met, missed, blocked or unverified. Laptop targets need comparable hardware results.

| Target | Before | After | Outcome | Evidence |
| --- | --- | --- | --- | --- |
| Fresh idle shell PSS ≤80 MiB | | | Unverified | |
| Settled PSS after three tours and long-run growth | | | Unverified | |
| Settings visible <200 ms | | | Unverified | |
| Repeat Island switches <80 ms | | | Unverified | |
| Launcher, clipboard and picker maps <50 ms each | | | Unverified | |
| Foot input ready <100 ms | | | Unverified | |
| Lock screen visible <500 ms | | | Unverified | |
| Whole-host idle task starts ≤50/min | | | Unverified | |
| Frame gaps, input response, GPU and energy | | | Unverified | |
| Notification delivery, bursts and recovery | | | Unverified | |

## Visual review

Link to synthetic before and after captures, light and dark modes, difficult states, motion and relevant measurements. Record accessibility and keyboard results.

| View | Changes | Visual evidence | Interaction and performance checks |
| --- | --- | --- | --- |
| Home | | | |
| Weather | | | |
| Music | | | |
| System | | | |
| Calendar | | | |
| Control Center | | | |
| Notifications | | | |
| Battery and Power | | | |
| Settings | | | |
| Dormant states and supporting surfaces | | | |

## Verification and follow-up

List test and CI links, pass/fail/skip counts, rejected experiments, rollback steps, remaining risks, hardware-only procedures and the next action for each open target. Include only sanitized evidence that a GitHub reviewer can access.
