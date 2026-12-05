# Touch ID companion

The companion is an optional Mac app (`apps/companion`, Swift). With it, the extension unlocks with Touch ID instead of asking you to type the 6-digit code. Without it, password filling and generation still work through the setup script. Contact email suggestions also need the companion.

Touch ID can't replace the code in Apple's protocol: the code is the pairing password. Instead, after you confirm with Touch ID, the companion reads the code off Apple's own window and hands it to the extension. That needs the Accessibility permission, which the companion holds so that the browser never needs it.

## Pieces

```
extension ── sendNativeMessage ──► passwords-plus-host      (launched by the browser)
                                        │ XPC, both sides check code signatures
                                        ▼
                                   PasswordsPlus --agent      (launched by launchd on demand)
                                        │ Touch ID, then Accessibility
                                        ▼
                                   Apple's helper window (the browser's own copy)
```

| Part                      | What it does                                                                                                                |
| ------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| `PasswordsPlus` (setup) | The app you open. Connects your browsers (writes host manifests), turns on the agent, and asks for Accessibility.           |
| `PasswordsPlus --agent` | Same executable, started by launchd when the host connects. Holds the Accessibility permission. Quits after a quiet minute. |
| `passwords-plus-host`   | The native-messaging host the browser launches. No permissions; it only relays to the agent.                                |
| `CompanionCore`           | Everything testable: framing, code parsing, process checks, manifests.                                                      |

The setup window and the agent are one executable with one signature. That's why the Accessibility permission you grant in setup also covers the agent, and why System Settings lists it as "Passwords Plus".

## Why the agent can't be pointed at the wrong window

The host sends no arguments. The agent works everything out from what the kernel tells it:

1. **Who is asking.** The XPC connection must come from our signed host.
   - Release builds require our Developer ID team.
   - Ad-hoc development builds pin the host's exact cdhash, which `scripts/bundle.sh` writes into `Info.plist`.
   - With neither, the agent refuses every connection.
2. **Which browser.** It looks up the browser as the parent of the connecting host process.
3. **Which helper.** It accepts only processes that:
   - are children of that browser,
   - run from Apple's helper path, and
   - satisfy `anchor apple and identifier "com.apple.PasswordManagerBrowserExtensionHelper"`.
4. **You.** It requires Touch ID, or your login password on Macs without Touch ID.
5. **What it returns.** It returns only six digits, and only if exactly one code is visible. It re-checks the helpers on every read.

Steps 1 to 3 also guard the contact card: the agent reads it only for a browser running Apple's helper. Any program can run our signed host itself and so pass step 1, but macOS lets only browsers start Apple's helper, so step 3 stops it. Without that, any program could read the "Me" card's emails without Contacts permission.

The host checks the agent too: release builds require our team, and development builds require our identifier. The host sends nothing secret to the agent. A fake agent could at worst supply a wrong code, which fails the SRP handshake.

## Installing a release

Each `companion-v*` release on GitHub has the app as a disk image, `passwords-plus-<version>-mac.dmg`, signed with a Developer ID and notarized. The newest one is also at a fixed address, [`releases/download/mac-app/passwords-plus-mac.dmg`](https://github.com/maxkss/passwords-plus/releases/download/mac-app/passwords-plus-mac.dmg), where the extension's download links point. Open it, drag **Passwords Plus** to Applications, open it from there, and set it up as below ("In the window"). The app doesn't update itself: install a newer release over it.

If a release was built without the Developer ID secrets (see [release.md](release.md#companion-app)), it's ad hoc signed and not notarized instead. macOS then refuses to open it the first time: click **Done**, go to **System Settings › Privacy & Security**, and click **Open Anyway** (or run `xattr -dr com.apple.quarantine "/Applications/Passwords Plus.app"`). Such an app is a new app to macOS with every version, so after an update click **Remove Setup**, then **Turn On**, and allow Accessibility (and Contacts) again.

## Building and trying it

To build it yourself instead, sign it with an Apple Development certificate (`security find-identity -v -p codesigning` lists yours; a free Apple account in Xcode gives you one) and install it in /Applications:

```sh
cd apps/companion
swift test
scripts/bundle.sh --sign "Apple Development: Your Name (XXXXXXXXXX)"
ditto "dist/Passwords Plus.app" "/Applications/Passwords Plus.app" && rm -rf dist/*.app
open "/Applications/Passwords Plus.app"
```

Why both:

- **The certificate:** macOS ties the background agent's registration and the Accessibility and Contacts permissions to the app's signature. A team-signed build keeps them across rebuilds. An ad-hoc build (`scripts/bundle.sh` without `--sign`) is a new app every time: the old registration then fails with "Launch Constraint Violation", and the permissions must be granted again.
- **/Applications:** a single copy in a fixed place. Replacing an app in place, or having two copies with the same identity, can leave macOS checking the agent against an older build.

In the window:

1. Click **Connect**. This writes the bridge manifest (the same one as `scripts/setup-mac.sh`) and the companion's manifest for every installed browser.
2. Click **Turn On** for the background agent. macOS may ask you to allow it in Login Items.
3. Click **Allow…**, then turn on Passwords Plus under Accessibility.
4. Optionally, click **Allow…** for Contacts. The extension then suggests the emails on your contact card ("Me") in email fields. They are read when the extension asks, kept in the extension's memory for ten minutes, and never stored.

Reload the extension. Its popup now unlocks with Touch ID, and so does the inline menu ("Unlock with Touch ID").

If the agent won't start, `launchctl print gui/$(id -u)/io.github.maxkss.passwordsplus.agent` shows why. "Launch Constraint Violation" in a crash report means a stale registration: click **Remove Setup**, then **Turn On** again. A rebuilt app also re-registers by itself when its window opens.

Signed releases: `scripts/bundle.sh --version 1.2.3 --sign "Developer ID Application: …"`, then notarize. See [release.md](release.md).

## Keeping the extension up to date

This fork isn't in the browser stores, and a browser never updates an extension loaded from a folder. The app can do it instead, for Chromium browsers:

1. In the app's window, under **Extension**, click **Download**. The app downloads the newest `extension-v*` release into `~/Library/Application Support/Passwords Plus/Extension` and shows the folder in Finder.
2. In the browser, open the Extensions page (`chrome://extensions`), turn on **Developer mode**, remove a copy of Passwords Plus loaded from elsewhere, and drag the folder in.

From then on, new versions install themselves:

- The agent looks at this repository's releases on GitHub at most once a day (when the extension talks to it) and downloads a newer one to wait beside the folder. It doesn't touch the folder itself: swapping the files under a running extension would mix two versions.
- The extension asks the app which version it holds. When that's newer, it waits for a moment that costs nothing (locked, or a day later, your next break), asks the app to put the new version in the folder, and restarts itself. While unlocked, the popup offers **Update** to do it now. It's the same as for a store update.
- Other browsers loading the same folder find the new version there and restart the same way.

What the app checks before a download can become the next version:

- It comes from `github.com/maxkss/passwords-plus/releases/download/…`, over HTTPS, and matches the SHA-256 GitHub lists for the file.
- Its manifest key gives this fork's extension ID, and its version is the release's.
- It's newer than what the app holds. It never goes back to an older version.
- It holds only plain files, no links.

The download isn't signed with a key of our own, so it's trusted as much as a zip downloaded from the releases page by hand. See the [threat model](threat-model.md).

Things to know:

- **Developer mode has to stay on.** Chromium turns extensions loaded from a folder off without it.
- The extension knows the app keeps its folder from `install.json` in it (`{"updates":"app"}`). A copy loaded from anywhere else, such as a build folder, never updates this way.
- To stop the updates, remove the extension from the browser and delete the folder. The agent only keeps a folder that's there.
- Firefox isn't covered: it needs add-ons signed by Mozilla.

## Known limits

- macOS reports Apple's helper at its real location (`/System/Volumes/Preboot/Cryptexes/…`), behind the `/System/Cryptexes` link. Both are accepted; the code-signature check is what matters.
- The agent finds the browser through its parent process. A browser that launches native hosts through an intermediate process would not work. Chromium browsers and Firefox launch hosts directly.
`- Accessibility can be removed only in System Settings. **Remove Setup** in the app removes the browser connections and the agent.
