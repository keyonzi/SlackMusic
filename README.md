# SlackMusic

A local Apple silicon menu bar app. A white music note on a **purple square** near the clock means syncing is enabled. A **gray square** means preview, paused, or suspended. Click for the detected track, account, errors and controls. No Dock icon, launch daemon, helper service or background polling loop. The app always starts in preview, even after a restart.

## Start here

| Goal | Instructions |
| --- | --- |
| Get a Slack user token | [Step-by-step token guide](docs/TOKEN.md) · [Manifest to paste into Slack](slack-manifest.yaml) |
| Run without Slack | [Build and open in preview](#build-and-run-locally) |
| Check risks and resource use | [Local PR review, security and memory measurements](docs/REVIEW.md) |
| Stop the app | [Emergency stop](#stop-first) · [Uninstall](#uninstall) |
| Fix playback or connection errors | [Diagnostics](#troubleshooting-and-diagnostics) |

**Preview is the default.** A saved token does not enable syncing. The [follow-up review](docs/REVIEW.md) covers the fixes and remaining limits. When syncing is enabled, Slack shows the note next to your name. Hover over it or open your profile to see the song and artist. [Slack status display](https://slack.com/help/articles/201864558-Set-your-Slack-status-and-availability)

## Stop first

- **Pause syncing** cancels scheduled sync work. The menu still shows Music changes.
- **Stop now and quit** or **Quit** exits the process, including its Music event subscription. A submitted request may still complete. No final Slack request is necessary. Music statuses expire on Slack within about three minutes of the last successful write. To clear sooner, quit first and clear your status in Slack.
- If the menu freezes, run the following from the repo in Terminal. It targets only the running app with this bundle identifier and this build path. No Slack or Keychain access. If you moved the bundle, use Activity Monitor → SlackMusic → Force Quit instead.

```sh
./build/stop
```

If Start at Login was enabled, disable it in System Settings → General → Login Items & Extensions to prevent the next launch. Revoke the personal Slack app in your workspace to cut off its access independently.

## Build and run locally

From the project directory, quit any previous build first.

```sh
sh build.sh
open build/SlackMusic.app
```

The script compiles Swift, runs offline tests, validates the plist and ad hoc signs and verifies the app. No package manager, downloads or installation. It targets Apple silicon macOS 14+, tested for compilation on macOS 27.3.1 with Command Line Tools and Swift 6.3.3. It selects installed SDK 26.5 because SDK 27.0 failed to import Swift here. Otherwise it uses the active SDK. Generated binaries and module cache stay under build/. Rebuilding an ad hoc signed app may trigger new permission or Keychain prompts. Only approve a build you trust.

Allow Music Automation if prompted. macOS may save permission and launch records outside this repo. No Accessibility, screen recording, microphone or Full Disk Access is needed. Start at Login uses SMAppService only when explicitly selected. It is off by default. macOS may deny registration for an ad hoc build outside Applications. Leave it disabled to avoid system changes.

## Connect a personal Slack workspace

Follow the [token setup guide](docs/TOKEN.md) to create a private Slack integration, obtain the **User OAuth Token**, save it in macOS Keychain and confirm your account. The token goes only in **Gray music icon → Connect Slack…**. You can verify your account without enabling syncing. Never paste credentials into chat, terminal commands, files or Git.

After a restart, use **Connect Slack** to load the saved credential and **Verify Slack account** again. **Enable syncing** requires separate confirmation. If a manual override is detected, clear your status yourself and choose **Resume after override**. An existing status, including emoji alone, will suspend updates again.

## Purple note inside Slack

The Mac icon and Slack status emoji are independent. SlackMusic requests the custom `:slackmusic:` emoji by default.

1. In your personal Slack workspace, open the emoji picker in a message field. Choose **Add Emoji → Upload Image**, select [slackmusic.png](Assets/slackmusic.png), name it **slackmusic** and save. This makes the emoji available to others in the workspace. An admin may need to approve or add it. [Slack instructions](https://slack.com/help/articles/206870177-Add-custom-emoji-and-aliases-to-your-workspace)
2. Click the Mac music icon and check that **Slack emoji • :slackmusic:** is shown. This does not turn on syncing. If syncing is already enabled, the app checks ownership before updating the emoji.
3. If the custom emoji is unavailable, choose **Use standard Slack note** before enabling syncing. Quitting or disconnecting resets this choice. The uploaded emoji remains in Slack.

## Behavior and limits

Music posts an undocumented notification called `com.apple.Music.playerInfo`. The app waits 1.3 seconds after a burst. A short-lived copy of the same executable runs the read-only Music script and returns its result through a pipe. This keeps the menu responsive. The reader has no Slack or Keychain code on its execution path. It exits after one reading and has a 12-second safety timeout.

The script checks title, artist and state twice. Playing data that conflicts with a pause, stop or retained track event blocks publication. A partial event cannot discard a conflicting track. Refresh Music retries the read without deleting that evidence. A complete new playing event can resolve it. If verification stays blocked, pause and resume Music or restart Music. On wake the app discards previously matched evidence so a changed song can be detected. Unknown results get up to three additional checks after 4, 12 and 30 seconds. Stopped and closed states get one extra check. No repeating timer runs in the background.

There is no continuous Music or Slack poll. During live playback, Slack expiration is set to three minutes and renewed after about two minutes following fresh Music and Slack reads. A pause or stop starts a 30-second grace period. On resumption the pending clear is canceled. Unverified data is allowed to expire. Typical changes aim for under ten seconds. No guarantee applies during delayed or missing Music events, slow networks, sleep or rate limits. If the menu is stale use Refresh Music. Two sources reporting the same stale data cannot be distinguished from correct playback.

The status uses the selected musical note emoji and up to 100 UTF-16 units of “Title — Artist”, preserving whole characters. One request sequence runs at a time. Skips supersede pending reads. Writes are spaced by at least seven seconds per process. HTTP 429 waits for Retry-After (60s fallback). Network and server errors back off from 2 to 60 seconds. Retries sample current playback and read Slack again. See [Slack rate limits](https://docs.slack.dev/apis/web-api/rate-limits/).

Ownership is the exact text, emoji and expiration returned for a successful write in this session. After verifying Music, the app checks that tuple immediately before replacing or clearing. It discards superseded reads and retries Slack reads taking three seconds or longer. A manual edit or early clear observed at the next check suspends updates. A restarted app cannot claim an old status. Let it expire before enabling again. Slack offers no conditional profile update here. A change between read and write, a manual clear only seen after expiration, or an edit reverted between reads may be impossible to detect. After an uncertain write, a fresh Slack read must match the submitted status exactly to confirm ownership. A different manual status still suspends syncing.

## Troubleshooting and diagnostics

- **Diagnostics** shows up to 20 recent events in memory with timing, playback states, numeric AppleScript errors, sanitized Slack failures and retries. No tokens, account identifiers, profile bodies or song titles in that history. The menu itself shows the current song and verified account.
- For a standalone read, run `./build/diagnostic`. For a five-minute event test run `./build/diagnostic --events` and stop with Control-C. Terminal output contains track details. Don't share it unredacted. The probe never contacts Slack. It samples once at startup and after bursts of events, with a single follow-up for stopped or uncertain transitions.
- If Music appears closed, run outside restrictive shells with Music open. For -1743 check System Settings → Privacy & Security → Automation → SlackMusic (or the launching terminal for the diagnostic) → Music. For -1712 finish any permission prompt and refresh. If notifications stop after a macOS update, compare a one-shot read with event mode while skipping.
- A missing icon may be hidden by menu bar crowding or a notch. Confirm the app is running, then check near the clock. Hover over the icon to check the sync mode. If the app is unresponsive use the stop command above.
- A long playback pause clears the song while keeping Slack verified. An unexpected read, clear or write response triggers up to two automatic rechecks. If it persists, check Diagnostics and choose Refresh Music. Only authentication failures require verification again.
- For invalid credentials or missing scopes, disconnect, review the two user scopes and reinstall the Slack integration in the personal workspace if needed. If unexpected replies persist after refreshing, pause syncing and check Slack’s current profile schema. Never log request headers or raw responses.

## Uninstall

Choose **Uninstall…** and confirm to cancel syncing, unregister this app’s login item if enabled, remove its Keychain token and quit. Move only `build/SlackMusic.app` to Trash. To remove all generated files, remove the repo’s build folder after quitting. Keep the source if you want to rebuild.

If the app cannot start, use the stop command, disable its Login Item and remove only the Keychain Access entry for service `local.personal.SlackMusic.user-token`, account `personal`. Disable SlackMusic under Automation if desired. Remove the private app in your personal Slack workspace to revoke server access. Local disconnect and uninstall do not revoke the remote token.

## Verification record

The original one-shot probe returned “closed” in the sandbox even with Music running. Outside the sandbox the first AppleScript request timed out, then succeeded. Music sent incomplete playing events during a transition. The initial polling diagnostic was replaced with a bounded event-driven test.

### Event-driven checks

- Confirmed “Leave This House” by Colin James against the listener’s non-library Apple Music playlist selection. Two independent startup reads agreed. No polling was needed between events.
- “Freedom” by Foxy Shazam matched the listener’s selection. The first playing event was 23 seconds after a stop, with the playhead already at 23.9 seconds when sampled. Actual audible start time is unknown. A one-time follow-up read was added after transient stops. It cannot guarantee a ten-second response if Music delays or drops events.
- Two playing events a second apart (Journey then Sublime) resolved to “Ensenada” by Sublime. The pause event and script agreed within a second. A manual sample 45 seconds later showed the same paused position (14.621 seconds).
- The listener confirmed the library tracks. Resume registered at 15.78 seconds. Autoplay picked “Mother” by Danzig, which matched both the event and script about one second later.
- The original preview started and the emergency stop helper successfully terminated it. [Memory and CPU measurements](docs/REVIEW.md#memory-and-cpu) cover that earlier version only. The user reported successful status updates on the earlier build.
- The revised app passed signature verification and the offline checks. A one-shot read from the rebuilt binary detected a paused song, artist and position. [Decision tests](Tests/Tests.swift) and [scheduler tests](Tests/LoopTests.swift) run via `sh build.sh`. Run `./build/tests` to repeat them without rebuilding. They use simulated profiles and a test subprocess, with no live Slack or Keychain access.
- The user confirmed the purple `:slackmusic:` emoji appeared in their live Slack status. The full live smoke test below, Keychain reconnection, login registration, uninstall, physical sleep/wake and real Music restart were not independently verified in this review.

### Live smoke test after explicit opt-in

Verify the personal account, start with an empty status and enable syncing. Check emoji and text, skip quickly and compare the final song after ten seconds. Play longer than two minutes to confirm renewal in Diagnostics. Pause for about 35 seconds and check clearing. Resume, set a manual Slack status, then skip and confirm suspension. Clear the manual status and explicitly resume. Quit while a song plays and verify the status expires within about three minutes. Record failures without tokens or profile dumps.
