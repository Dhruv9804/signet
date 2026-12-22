# Signet

<img src="docs/screens/icon.png" width="96" alt="Signet icon">

An iPhone app that signs an IPA with **your own** Apple developer certificate and installs it on the
same iPhone. No computer, no third-party servers, no accounts.

Built by [Dhruv](https://github.com/Dhruv9804) with Claude Code.

| Idle | App chosen | Signing | Done | Pairing |
| --- | --- | --- | --- | --- |
| ![](docs/screens/1-idle.png) | ![](docs/screens/2-ready.png) | ![](docs/screens/3-working.png) | ![](docs/screens/4-done.png) | ![](docs/screens/5-pairing.png) |

## What it is for

Developers installing their own builds, or builds they are entitled to run, on devices registered to
their own developer account. Signet does not bypass Apple's rules: every app it installs is signed
with a certificate and provisioning profile Apple issued to you, and stops launching when they expire.

It does not handle App Store (FairPlay-encrypted) apps and refuses them.

## How it works

1. **Import** your signing certificate (`.p12`) and provisioning profile once. They are kept in the
   iPhone's Keychain, on that device only, and never leave it.
2. **Sign.** Signet re-signs the app, its frameworks and its extensions on the phone, and embeds the profile.
3. **Pair.** One time, the iPhone pairs with Signet the way it would pair with a computer on the
   network: Signet advertises itself, you pick it in Settings and type a code.
4. **Install.** A small on-device loopback lets Signet reach the phone's own developer services, hand
   over the signed app, and ask iOS to install it.

Tested end to end on an iPhone running iOS 27.1.

## Requirements and limits

- iOS 27 for computer-free pairing; the app targets iOS 26 or later.
- A paid Apple developer account, because the loopback needs the Network Extension entitlement.
- The target device must be registered in your provisioning profile.
- The `.p12` must use the encryption Keychain Access exports. Files made with OpenSSL 3 defaults are
  rejected at signing; add `-legacy` when exporting with OpenSSL.
- Extensions your profile cannot cover are removed, and the app tells you which.
- A wildcard profile cannot grant special capabilities such as push notifications.
- IPAs over 4 GB (ZIP64) are not supported.

## Build

You need Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a Rust toolchain with the
`aarch64-apple-ios` and `aarch64-apple-ios-sim` targets.

```sh
git clone --recursive https://github.com/Dhruv9804/signet
cd signet

# Core library: device layer + signing
cd Core
CARGO_TARGET_DIR=../Vendor/target IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --release --target aarch64-apple-ios
CARGO_TARGET_DIR=../Vendor/target cargo build --release --target aarch64-apple-ios-sim
cd ..

xcodegen generate
open Signet.xcodeproj
```

Bundle identifiers must be unique to your team. Create `Local.xcconfig` (git-ignored) as described in
`Config.xcconfig` with your own prefix and team, run `xcodegen generate` again, then build and run on
your device. In the simulator the app runs a preview engine and installs nothing.

`TestApp/` is a small unsigned app (app, framework and widget) for trying Signet out. Build it with
`CODE_SIGNING_ALLOWED=NO` and zip its `Payload` folder into an IPA.

## Layout

| Path | What |
| --- | --- |
| `Signet/UI` | The single screen and its sheets |
| `Signet/Core` | IPA reading, identity storage, the engine protocol, the trace log |
| `Signet/Device` | Pairing, loopback, transfer and install |
| `Tunnel` | The loopback packet-tunnel extension |
| `Core` | Rust static library: signing, pairing identity, and the device library's C API |
| `Design/icon.swift` | Draws the app icon |

Debugging: the app writes `signet.log` and `device-library.log` to its Documents folder.

## Credits

- [jkcoxson/idevice](https://github.com/jkcoxson/idevice) (MIT): pairing, tunnel, file transfer and install.
- [apple-codesign](https://github.com/indygreg/apple-platform-rs) (MPL-2.0): code signing.

## License

Signet's own code is released under the [MIT License](LICENSE). The libraries it builds on keep their
own licences: idevice is MIT and apple-codesign is MPL-2.0.

## Contributing

Issues and pull requests are welcome. Nothing is merged without the owner's review.
