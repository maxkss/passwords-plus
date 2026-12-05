# Store listing

The text and answers behind the Chrome Web Store listing. Update this file when the listing changes.

Screenshots and promotional art: [store-media.md](store-media.md). Reviewer build: [reviewer-build.md](reviewer-build.md).

The listing is **unlisted**: anyone with the link can install it, but it doesn't show up in search. That's enough for updates to reach installed browsers.

Item ID: `hmjlkddabiimfaenbbnoddeecnjnfjpa`, so the link is `https://chromewebstore.google.com/detail/hmjlkddabiimfaenbbnoddeecnjnfjpa`. Publisher: Chiro.

## Name

The manifest's name, `STORE_TITLE` in `apps/extension/src/config.ts`: **Passwords Plus - for Apple Passwords**. Apple Passwords, iCloud and Touch ID are named as what the extension works with, never as its maker. The listing says "Not affiliated with or endorsed by Apple Inc."

## Short description

The manifest's description:

> Fill passwords from Apple Passwords, pairing far less often.

## Detailed description

> Use the passwords you keep in Apple Passwords (iCloud Keychain) in your browser, on your Mac or on Windows with iCloud for Windows.
>
> Passwords Plus keeps the connection to Apple's password helper open, so you stay paired for the browser session. With the optional, free Mac companion app, you unlock with Touch ID instead of typing a pairing code.
>
> • Suggestions in login fields: click a field, pick your account
> • Fill from the toolbar button
> • Strong passwords or passphrases for sign-up forms, saved to Apple Passwords
> • Saves new logins and changed passwords to Apple Passwords after you sign in
> • Fills two-factor verification codes saved in Apple Passwords
> • Hide My Email in email fields (optional; needs iCloud+)
> • Opens the Passwords app for the current site
> • Lock any time, and optionally when your computer locks
>
> Password lookup and saving go through Apple's password helper on your own computer, over its encrypted pairing. Settings are saved on your device; logins and suggestions are held in memory only. There is no backend, no analytics and no advertising.
>
> If you turn on Hide My Email, the extension connects to Apple's iCloud with your icloud.com sign-in in this browser. Creating an address sends it and the current site's hostname to Apple. With your permission, the companion app can also suggest the emails on your own contact card.
>
> Needs macOS 14 or later, or Windows with iCloud for Windows, signed in to iCloud with Passwords turned on, and a one-time setup: a command, or the companion app on a Mac. Setup: https://github.com/maxkss/passwords-plus#installation
>
> Free and open source (MIT), a fork of the open-source Better Passwords extension. Not affiliated with or endorsed by Apple Inc.

Category: Tools (Workflow & Planning has no better fit). Language: English.

## Privacy practices

**Single purpose:** Sign in and sign up on websites with the logins kept in Apple Passwords, and optionally with iCloud Hide My Email addresses.

**Permission justifications:**

| Permission | Why |
|---|---|
| `nativeMessaging` | To talk to Apple's password helper, which is built into macOS and part of iCloud for Windows, and to the optional companion app for Touch ID. It is the only way to reach Apple Passwords. |
| Host permissions `https://*/*`, `http://localhost/*`, `http://127.0.0.1/*` | To show login suggestions in the login fields of any site the user visits, and to fill the login the user picks. |
| `activeTab`, `scripting` | To fill the chosen login into the current tab when the user picks it in the toolbar popup. |
| `storage` | To remember the user's settings. |
| `alarms` | To keep the connection to Apple's password helper alive, so the user isn't asked for a new pairing code. |
| `idle` | To lock when the computer's screen locks, if that's turned on. |
| `declarativeNetRequestWithHostAccess` | Only for the opt-in Hide My Email feature: iCloud's web service accepts requests only with icloud.com's Origin, so while the user has it on, a session rule sets that header on the extension's own requests to iCloud. Websites' requests are never modified. |

**Remote code:** No. All code ships in the package.

**Data usage:** Authentication information (usernames and passwords), personally identifiable information (email addresses) and web history (the address of the current site, to look up its logins). Not sold, not used for anything but the single purpose, not used for creditworthiness. Lookup and filling are local; opt-in Hide My Email sends requests and site labels to the user's own iCloud account.

**Privacy policy:** `https://github.com/maxkss/passwords-plus/blob/main/PRIVACY.md`

## Distribution

Free, unlisted, all regions. Homepage `https://github.com/maxkss/passwords-plus`, support `https://github.com/maxkss/passwords-plus/issues`.
