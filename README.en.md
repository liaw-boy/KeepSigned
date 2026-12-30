<p align="center">
  <img src="docs/images/icon.png" alt="KeepSigned icon" width="112">
</p>

<h1 align="center">KeepSigned</h1>

<p align="center">
  Apps you install on an iPhone with a free Apple ID stop opening after 7 days.<br>
  KeepSigned waits in the Mac menu bar, signs them again before that, and reinstalls them over Wi-Fi.
</p>

<p align="center">
  <a href="https://github.com/liaw-boy/KeepSigned/releases/latest/download/KeepSigned.zip"><b>Download KeepSigned.zip</b></a> ·
  <a href="#install">Install</a> ·
  <a href="#setup-wizard">Setup wizard</a> ·
  <a href="#updates-and-going-back">Updates and going back</a> ·
  <a href="#privacy-and-safety">Privacy and safety</a> ·
  <a href="README.md">繁體中文</a>
</p>

<p align="center">
  <img src="docs/images/wizard.png" alt="The setup wizard: 10 steps on the left, instructions and check results for the current step on the right" width="760">
</p>

- No coding needed: a 10-step wizard takes you through the setup.
- Your password is not stored. Signing uses the Apple ID you are signed in to in Xcode.
- Uses Apple's own tools (`xcodebuild`, `devicectl`), with no third-party signing service.

> KeepSigned works with apps you have the **source project** for (`.xcodeproj` or `.xcworkspace`). It cannot install `.ipa` files.

## What you need

- A Mac with macOS 15 or later and at least 40 GB free, because Xcode is large
- An iPhone or iPad, and a cable for the first setup
- An Apple ID (a free one is enough)
- The project folder of the app, from its author. To practise, download this repository's source (Code > Download ZIP) and pick `SampleApp/SampleApp.xcodeproj`. The sample is not part of `KeepSigned.zip`.

The interface is in Traditional Chinese.

## Install

### With commands (no warning appears)

This **skips the macOS (Gatekeeper) first-launch check**. Only do it with files from this project's Releases page. To keep the check, use the browser method below.

```sh
curl -fL -o /tmp/KeepSigned.zip https://github.com/liaw-boy/KeepSigned/releases/latest/download/KeepSigned.zip
ditto -x -k /tmp/KeepSigned.zip /Applications
open /Applications/KeepSigned.app
```

### With a browser

1. Download `KeepSigned.zip` from [Releases](https://github.com/liaw-boy/KeepSigned/releases/latest), open it and move `KeepSigned.app` to Applications.
2. The app is not notarized by Apple, so macOS blocks the first launch. Press Done, open System Settings > Privacy & Security, scroll to the bottom and press Open Anyway next to KeepSigned.

A seal icon appears in the menu bar and the setup wizard opens.

## Setup wizard

The wizard checks each step and ticks it off.

1. Install Xcode from the App Store.
2. Open Xcode once, accept the licence and install the iOS platform.
3. Sign in to your Apple ID in Xcode (Settings > Accounts).
4. Choose a prefix such as `dev.bluefox` that all your apps will share. Pick something unrelated to your real name, and do not change it later.
5. Connect the iPhone with a cable, unlock it and trust the Mac.
6. Turn on Developer Mode on the iPhone (Settings > Privacy & Security). It restarts.
7. Choose the app's `.xcodeproj`.
8. Install it, then trust your Apple ID on the iPhone under Settings > General > VPN & Device Management.
9. Recommended: in Xcode's Devices and Simulators window, tick Connect via network, so no cable is needed later.
10. Turn on launch at login.

## Daily use

- Click the seal to see how many days each app has left.
- KeepSigned checks every hour and signs again 2 days before an app expires. You get a notification if that fails, and it tries again after 1 hour, then at longer gaps of up to 8 hours.
- If the iPhone cannot be found, KeepSigned skips it and looks again every hour. You get a notification when less than a day is left.
- After you point an app at another project or device, press 立即續簽 (Renew now) once by hand. Automatic signing starts after that.
- **The Mac must be on**, and the iPhone must be on the same Wi-Fi or connected by cable.
- The tick in the seal becomes an exclamation mark when an app has less than a day left, the last attempt failed, an app set to renew automatically has no expiry date yet, or the settings or app list cannot be read or saved.
- The menu can open the log file. Usual causes of a failure are a locked iPhone, a different network, or Xcode being signed out. The log can contain personal details, such as your Apple ID email, Team ID, device ID, bundle IDs and file paths with your Mac user name. Remove them before you share it.

## Limits of a free Apple ID

Apple sets these, and KeepSigned cannot get around them:

- Signatures last 7 days.
- At most 3 self-signed apps on one iPhone at a time.
- At most 10 new App IDs every 7 days.
- Some features, such as push notifications, are not available.

## Updates and going back

KeepSigned checks for new versions by itself, and you can check from the menu. Changes are in [CHANGELOG.md](CHANGELOG.md); items under Unreleased are not in the download yet.

Older versions stay on the [Releases](https://github.com/liaw-boy/KeepSigned/releases) page, back to 0.1.2. To go back, quit KeepSigned, download that version's `KeepSigned.zip` and replace the app in Applications.

## Privacy and safety

- KeepSigned has no server and collects no data. It does not ask for or send your Apple ID or password.
- KeepSigned itself connects only to GitHub, to check for updates. When signing, Xcode connects to Apple with your account.
- Updates must carry this project's signature, or they are refused.
- Code and build scripts in an app project run on your Mac as you. **Only add projects you trust.**

See [SECURITY.md](SECURITY.md).

## Build and test

```sh
brew install xcodegen
xcodegen generate
xcodebuild test -project KeepSigned.xcodeproj -scheme KeepSigned -destination 'platform=macOS'
```

To make your own app work with KeepSigned, set its bundle ID to `$(BUNDLE_ID_PREFIX).yourapp` and use automatic signing. See `SampleApp/project.yml`.

## Licence

[MIT](LICENSE)
