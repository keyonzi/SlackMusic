# SlackMusic follow-up review

[README](../README.md) · [Token setup](TOKEN.md)

Local review of the uncommitted Apple silicon build. No remote, GitHub PR or baseline commit exists. The follow-up compared the Swift sources and tests with a local snapshot of the original implementation. No live status changes were made for this review.

**Final review** — The standards and specification rechecks found no remaining blockers in the reviewed fixes. The build passed signature verification and 71 offline checks, including wake with both confirmed and unresolved pre-sleep evidence. A single real Music read from the revised app returned a paused track. Live Slack testing remains deferred.

## Spec

| Initial finding | Resolution and regression coverage |
| --- | --- |
| A partial event could discard contradictory metadata | [MusicEvidence](../Sources/Sync.swift) retains the expected track across partial events and manual refresh. A partial skip after an already matched song blocks renewal. Pause and stop notifications also veto stale playing reads. |
| A manual status could change during a slow Music read | [SyncLoop](../Sources/SyncLoop.swift) finishes Music verification first, reads Slack ownership last and rejects superseded responses and reads taking at least three seconds. Tests simulate a manual change during verification, a skip during a read and a delayed reply. |
| A delayed Music start could strand the app | One-shot recovery delays of 4, 12 and 30 seconds for unknown results. Tests cover delayed success, exhaustion, and a different track after wake. |
| No tests drove scheduling and requests together | [LoopTests.swift](../Tests/LoopTests.swift) drives the actual scheduler with a controlled clock and fake profiles. It covers preview isolation, coalescing, pause during a write, expiration, rate limiting, cancellation, and loss of authorization. |

The first follow-up found additional cases around contradictory playback state, pre-sleep metadata and revoked credentials. The revised implementation checks pause and stop events, retires previously confirmed metadata on wake, and clears account verification only after an authentication failure. It leaves the saved credential untouched.

**Residual limits.** A separate Slack read and write cannot be atomic. A manual edit in that short interval can still be overwritten. Transient edits that disappear between reads may go undetected. A contradictory or missing Music notification can delay updates. The safe fallback is to withhold writes and let the old status expire. Refresh Music will not force an unverified song through. A complete playback event or restarting Music may be needed.

## Standards

| Original observation | Change |
| --- | --- |
| Duplicated deadlines | [Sync.swift](../Sources/Sync.swift) now owns clear, renewal and rate-limit deadlines. |
| Synchronous Music calls blocked menu controls | Scheduling is separate from AppKit. [Probe.swift](../Sources/Probe.swift) uses a short-lived child so AppleScript can run on its own main thread. Cancellation terminates an active reader. A stalled child test verifies exit. |
| Positional strings in the UI | Reading parses script results and numeric errors before they reach the sync loop. The command-line diagnostic retains raw fields for troubleshooting. |
| Duplicated credential handling | [Slack.swift](../Sources/Slack.swift) centralizes request construction, endpoint selection and authorization. |

## Security and privacy

- All new tests are offline. No credential was loaded or changed by the review. Preview begins disabled even if a token exists. The Slack integration uses a secure field, a dedicated Keychain item, and the two profile user scopes in the [manifest](../slack-manifest.yaml). These scopes grant broader access than status alone. A connected app holds its token in memory. Disconnect removes local access. Revoke remote authorization separately.
- The shared request path uses fixed HTTPS Slack endpoints, an Authorization header, disabled redirects, an ephemeral session and no shared cache, cookies or credential store. The app logs sanitized results. The standalone diagnostic and one-shot Music reader output include song information. Do not share those outputs unredacted.
- The reader launches the same executable with a fixed flag. It returns before menu initialization, credential access or networking. Metadata travels through an anonymous pipe. Forced exit of the parent can leave a child briefly alive until it exits or times out. Normal cancellation sends termination to the reader.
- The local app is ad hoc signed. macOS may prompt after a rebuild. Approve only the expected app. This review did not exercise real token entry, Keychain reconnection, revocation or a live status write on the rebuilt app.

## Memory and CPU

**Earlier build only.** The revised scheduler allows one active operation, one pending flag and one replaceable timer. The in-memory event history is capped at 20. The temporary Music child adds transient memory during reads. It has no idle polling loop. The revised build has no new idle memory measurement or long-duration leak test.

Measured the repo's running SlackMusic executable via macOS ps every ten seconds for one minute. The first sample showed 1 minute 47 seconds of process uptime, so opening the bundle reused a running instance. No Slack or Keychain actions were taken. Mode was not independently inspected.

| Elapsed seconds | 0 | 10 | 20 | 30 | 40 | 50 | 60 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Resident memory (KiB) | 70928 | 68592 | 68592 | 68448 | 32544 | 32544 | 32544 |
| CPU (%) | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 |

Cumulative CPU time stayed at 1.34 seconds to the precision reported. Resident memory includes shared pages and differs from Activity Monitor's memory footprint. There was no upward trend in this interval. This cannot rule out leaks over hours, heavy skipping, repeated connections or live retries. The helper stopped the process and a subsequent process lookup found no running SlackMusic instance.
