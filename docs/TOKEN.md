# Connect Slack without sharing your token

[README](../README.md) · [Private app manifest](../slack-manifest.yaml) · [Security and reliability review](REVIEW.md)

**Use a personal workspace only.** Preview needs no token. Creating a Slack integration changes the selected workspace. Saving the token creates a Keychain item outside this repository. Only take those steps if you want those changes. The Mac app itself runs from the repo.

## 1. Create your private Slack integration

1. Open [Your Apps](https://api.slack.com/apps) in a browser signed into your personal Slack. Click **Create New App → From an app manifest**.
2. Select the personal workspace. Double-check the workspace name and URL before continuing. If only a work workspace appears, stop and switch accounts.
3. Choose **YAML**. Replace the sample with the entire contents of [slack-manifest.yaml](../slack-manifest.yaml). The manifest contains configuration only. Never add a token to it.
4. Click **Next**, review **Personal SlackMusic**, then **Create**. Keep it private. No redirect URL, server, bot, or public distribution is needed for this single-workspace setup.

## 2. Get a user token

1. Open **OAuth & Permissions** in that Slack app's settings. Under **User Token Scopes**, check for exactly `users.profile:read` and `users.profile:write`. The first lets the app check ownership. The second lets it set and clear custom status. Slack grants profile access beyond status alone. If additional permissions appear, stop and check the manifest.
2. Choose **Install to Workspace**. This authorizes the Slack integration, separate from installing a Mac application. Check the account and workspace on the consent screen, then choose **Allow**. If Slack requires approval, wait for the personal workspace admin. If the workspace requires rotating tokens, this build cannot refresh them.
3. Return to **OAuth & Permissions → OAuth Tokens**. Find **User OAuth Token**, beginning with `xoxp-`. Ignore bot tokens, app-level tokens, client secrets and signing secrets. Keep this page private. If no user token appears, check that the permissions are user scopes and that installation was approved. Reinstall the integration after changing scopes.

## 3. Connect in preview

1. From the project directory run `open build/SlackMusic.app`. Click **Gray music icon → Connect Slack…** near the clock. With an existing credential this loads Keychain directly.
2. Enter the user token only in the masked field, then select **Save to Keychain**. Avoid clipboard history, clipboard sync, shared screens and screenshots. Never put it in a shell, chat, issue, log, source file or environment variable.
3. Select **Verify Slack account…**. This sends the credential to Slack's [auth.test](https://docs.slack.dev/reference/methods/auth.test/) endpoint. Verify the displayed workspace and username. A successful identity check does not test status permissions. If incorrect, choose **Disconnect and forget token…**.
4. **Stop here for preview.** Before enabling live writes, [set up the purple Slack emoji](../README.md#purple-note-inside-slack) or choose **Use standard Slack note**. Review the [known limits](REVIEW.md). Enabling requires a separate confirmation. Anyone able to see your status may then see what you play.

## If something goes wrong

- **Wrong token, invalid_auth or token_revoked** — disconnect, check your personal workspace, then enter a valid user token. Never send the token for troubleshooting.
- **missing_scope** — review user scopes, reinstall the Slack integration if needed and reconnect.
- **Exposed token** — stop the app and revoke access immediately by removing the private integration from the personal workspace. Deleting a local Keychain item alone leaves Slack authorization intact. Reauthorize only after the exposure is resolved.
- **Remove locally** — Disconnect deletes the Keychain item for `local.personal.SlackMusic.user-token`, account `personal`. See [uninstall](../README.md#uninstall) for full cleanup.

Slack references include [app installation](https://docs.slack.dev/app-management/quickstart-app-settings/), [user token types](https://docs.slack.dev/authentication/tokens/) and the [manifest schema](https://docs.slack.dev/reference/app-manifest/).
