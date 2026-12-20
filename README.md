<div align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="96" alt="">
  <h1>Apple Cart</h1>
  <p>See where your Mac’s power goes. Choose when to charge. Keep everyday tools in the menu bar.</p>
  <p><b>Apple silicon · macOS 26+ · SwiftUI + AppKit</b></p>
  <p><a href="https://harrisonfischberg.com/apps/apple-cart/">Website</a> · <a href="#build-from-source">Build from source</a> · <a href="docs/battery-validation.md">Battery validation</a> · <a href="LICENSE">MIT</a></p>
</div>

[![Apple Cart showing the flow of power to the Mac and battery](docs/gallery/01-power.webp)](docs/gallery/README.md)

[View all six screenshots](docs/gallery/README.md)

## [Download Apple Cart for Mac (.dmg)](https://github.com/HarrisonFischberg/apple-cart-macos/releases/latest/download/AppleCart.dmg)

**Apple Cart 1.0.4 · Build 7** requires an Apple silicon Mac running macOS 26 or later. Signed by Rare Creatures LLC and notarized by Apple. [Release notes and checksum](https://github.com/HarrisonFischberg/apple-cart-macos/releases/tag/1.0.4-7).

Open the disk image, drag AppleCart to Applications and launch it there. Look for the menu bar icon. Enable the tools you want in Settings. If you have build 1, install this DMG manually once. In build 2 or later, open **Settings → General → Check now** to check for signed updates. Automatic checks are optional and off by default.

For heat protection, install the helper in **Settings → Battery**. If macOS requests approval, enable AppleCart under **General → Login Items & Extensions → Background App Activity** in System Settings. Confirm that the helper shows **Ready**.

This snapshot includes the Swift source, privileged helper, tests and build configuration. Screenshots show example readings.

## In the current source

With Battery enabled, **Icon only** shows live charge and power status. A cart appears when Battery is off or a reading is unavailable. If charging continues above the target, choose **Review** below the limit to check what macOS reported.

Open the Battery shield and scroll to **Last seven days**. Hover over the chart to preview a reading, click to select it, or focus the chart and use the arrow keys. **Latest** resumes following new samples. The details include events within five minutes of the reading.

System appears in the popup by default. Drag either bottom corner to resize the popup. In **Copy text from screen**, the trash button clears the displayed result and leaves the clipboard and its history intact.

Enable **Settings → System → Mic Mute** and press **Control–Option–Command–M** to mute or unmute the macOS default input. You can choose K or U with the same modifiers, turn off the shortcut, or use the popup button.

Mic Mute uses the device’s Core Audio mute control. It affects every app using that input. Check that your voice app uses the same microphone and that Apple Cart confirms **Muted**. A different input has its own mute state. Quitting Apple Cart leaves the device setting unchanged. Devices without a writable mute control show as unavailable.

## A closer look

- **Battery** lets you set a charge limit, top up for a trip and review seven days of readings. The shield opens the protection dashboard. It shows the requested target alongside the limit reported by macOS.
- **Flux** maps power between your charger, Mac, battery and connected accessories. With Reduce Motion enabled, arrows show the direction of flow.
- **System** charts CPU, GPU and memory use. **Keep awake** can stop when you unplug or reach your charge limit.
- **Clipboard** keeps searchable history on your Mac. Copy text from a selected screen area, or lower the volume when switching audio devices.

<p align="center">
  <img src="docs/images/apple-cart-clipboard.webp" width="31%" alt="Clipboard history and pinned clips">
  <img src="docs/images/apple-cart-volume.webp" width="31%" alt="Volume Guard with a 70% limit">
  <img src="docs/images/apple-cart-fan.webp" width="31%" alt="Fan settings with system control selected">
</p>

<details>
<summary>See the Settings window</summary>

![Apple Cart Menu Bar settings](docs/images/settings.png)
</details>

## Before you enable hardware controls

Start with **Settings → Battery → Monitor only**. Use one charge controller at a time. Leave fans on System while you [verify battery behavior](docs/battery-validation.md). Hardware support varies across Macs and OS versions. Heat protection cannot guarantee a maximum temperature.

Some controls require the privileged helper. Review the [helper entry point](Helper/main.swift), [client checks](Packages/AppleCartKit/Sources/HelperProtocol/HelperXPC.swift) and [hardware code](Packages/AppleCartKit/Sources/HelperCore) before installing it. The helper is optional for browsing the interface.

## Build from source

Use Xcode with Swift 6.2 or newer, the macOS 26 SDK and [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.46 or newer. The fetch script checks the pinned Sparkle download against its SHA-256 digest.

```sh
git clone https://github.com/HarrisonFischberg/apple-cart-macos.git
cd apple-cart-macos
scripts/fetch-sparkle.sh
swift test --package-path Packages/AppleCartKit
xcodegen generate
open AppleCart.xcodeproj
```

For a local Debug build, set `AC_TEAM_ID` in `project.yml` to your team ID and regenerate the project. Select the AppleCart scheme and run on My Mac. Both targets must use the same team. Release builds require Developer ID for helper communication. The release process sets the app build number in the staging copy after project generation.

## Update verification

Sparkle checks the [signed feed](updates/appcast.xml) on GitHub. A check shares your IP address and app version with GitHub. The feed and DMG must both verify against the public Ed25519 key in the app. A release also needs an increasing build number, Developer ID signing and Apple notarization. Forks should use their own signing keys, bundle IDs and feed URL.

## Review the code

| Area | Start here |
| --- | --- |
| Menu bar and tool registration | [AppDelegate.swift](App/AppDelegate.swift) |
| Charge decisions and verification | [ChargeLimiter.swift](Packages/AppleCartKit/Sources/Core/ChargeLimiter.swift) |
| Interface | [SwiftUI views](Packages/AppleCartKit/Sources/UI) |
| Tests | [AppleCartKit tests](Packages/AppleCartKit/Tests) |

No account or analytics. Battery history and clipboard data stay on your Mac. Please remove personal information from screenshots and logs before filing an issue.

[MIT license](LICENSE) · [Sparkle license](docs/Sparkle-LICENSE.txt) · Independent project by [Harrison Fischberg](https://harrisonfischberg.com/). Unaffiliated with Apple Inc.
