<img src="docs/icon.png" width="96" align="left" alt="">

# FakeID for Mac

**English** · [Deutsch](README.de.md)

Unlocks your Mac's lock screen when the webcam recognises you. Free, open source, entirely on your Mac.

<br clear="left">

[![Video: “Face ID für jeden Mac” – FakeID for Mac on YouTube](docs/video.jpg)](https://youtu.be/1__aYn6X0UU)

▶ **[Watch on YouTube](https://youtu.be/1__aYn6X0UU)** (German, about 3½ minutes, YouTube can auto-translate the subtitles): how it works, setup, unlocking, the light check against photos and videos, password dialogs and the safeguards. There is also a [40-second Short](https://youtube.com/shorts/5XxtqTSALYA).

> **A convenience, not a safe.** A webcam has no depth sensor. The light check (below) is meant to stop photos and videos on a phone, but a determined attacker with a mask or special equipment may still get through, and on a trusted network a printed photo is enough. If that is not acceptable, do not use this.

> **Status: 0.x, early.** The matching, the security logic and the updater are tested automatically. Enrolment and lock screen unlocking have been confirmed on an Intel Mac with macOS 15; filling password dialogs is new and not yet confirmed on real Macs. Please report what you see.

## How it works

1. You wake the locked Mac. Only now does the camera turn on, for two minutes at most. Locking by hand while you sit in front of it is not undone: the first five seconds of input are ignored.
2. Apple's Vision framework finds your face, [AuraFace](https://huggingface.co/fal/AuraFace-v1) turns it into 512 numbers on the Neural Engine, and these are compared with your enrolment.
3. You blink.
4. The screen glows red and blue for about two seconds, in a random order. A real face reflects that light; a phone screen shines with its own light and barely does, and a recorded video cannot know the order. Then your face is recognised once more. On networks you marked as trusted steps 3 and 4 are skipped. The light check can be switched off under *Security*; it is weaker in very bright daylight.
4. FakeID types your password, checking before each key that the screen is still locked.

A status line on the lock screen shows what is happening (look at the camera, blink, unlocking, not recognised, or why FakeID is off). macOS hides app windows there, so this uses an undocumented WindowServer layer; it can be turned off under *General* and simply stays away if a macOS update removes that layer.

## Password dialogs (off by default)

FakeID can also fill in macOS's own password dialogs: administrator requests, System Settings, the Keychain, the Passwords app. Switch it on under *Security*, then press **⌃⌥⌘F** (or the button that appears) while a dialog is open, and blink.

- **Nothing happens without the shortcut or button.** Any program can open a genuine administrator dialog. If your face alone were enough, malware could have it confirmed while you read your mail. Read what the dialog is for: FakeID cannot judge that.
- The blink and the light check are always required, on trusted networks too.
- The password only goes to processes signed by Apple as `SecurityAgent`, a LocalAuthentication dialog or the Passwords app, which must hold the focused password field. This is checked again before every key. One attempt per dialog.
- FakeID never answers its own questions.

Not covered: web pages and other apps' own password fields (on purpose), `sudo` in the Terminal, FileVault and the login window after a restart, and dialogs that show only Touch ID until you choose the password.

The *Test* page tries every part, including a genuine dialog, without changing anything.

## Safeguards

- Nothing is uploaded. The only network traffic is the update check on GitHub.
- The face is stored as numbers, never as a picture, AES-GCM encrypted with a key in the Keychain; the file is readable only by you.
- The password is in your login Keychain and is verified by macOS before it is stored.
- Several matching frames in a row of the same, continuously tracked face are required, and again after the blink.
- Enrolling a face, trusting a network, relaxing recognition and switching on password dialogs need Touch ID or your password.
- Two refused passwords turn FakeID off until you save the password again. Five scans of unknown faces turn it off until you unlock by hand.
- Hardened runtime, no third-party libraries.

### What it does not protect against

- Masks and elaborate setups, see above. The light check is tuned from real measurements; the Test page shows its values (response, match, background) so you can see the margin on your Mac.
- Software already running under your account. It can change FakeID's settings, for example.
- The first login after a restart. FileVault always needs the password itself.
- Trusted networks are recognised by the router's hardware address, which an attacker can imitate.

## Accuracy

Measured with `fakeid-bench`, i.e. the app's own pipeline, on the 6000 pairs of [LFW](http://vis-www.cs.umass.edu/lfw/) (1 without a detected face), one image against one image:

| Threshold | Strangers accepted | Right person missed |
|---|---|---|
| 0.30 | 0.067 % | 2.2 % |
| 0.35 | 0.033 % | 3.9 % |
| **0.45 (default)** | 0 of 3000 | 12.6 % |
| **0.55 (strict)** | 0 of 3000 | 33.6 % |

The highest score of two different people was 0.360. 3000 pairs can show a rate below about 0.1 %, not more, and close relatives are not covered. In the app you are compared with 20 vectors taken by your own camera, many times per second, so misses should be rarer.

## Install

Requires macOS 14 or later and a camera.

1. Download the ZIP from [Releases](https://github.com/dr-apple/fakeid-for-mac/releases/latest) and move `FakeID.app` to `/Applications`.
2. The app is signed with a self-made certificate and **not notarized by Apple**, so macOS blocks the first start. Either allow it under System Settings → Privacy & Security → *Open Anyway*, or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/FakeID.app
   ```
   If you prefer not to trust a binary, build it yourself (below).
3. Follow the four steps in the window, then try everything on the *Test* page.

### Uninstall

*Security → Delete All Data*, turn off *Open at login*, quit, and delete the app.

## Updates

FakeID checks GitHub every six hours (can be turned off) and installs when you say so. All of this must hold:

1. `update.json` carries a valid Ed25519 signature by the key built into your copy,
2. the version is newer,
3. the archive has the size and SHA-256 named there,
4. the new app satisfies the signing requirement of the running one.

macOS ties the Keychain items of apps without an Apple team ID to the exact build. The old version therefore hands the items over to the new one through an anonymous pipe, after checking the signature of the running process (`Sources/FakeID/Handover.swift`).

## Build

```bash
git clone https://github.com/dr-apple/fakeid-for-mac && cd fakeid-for-mac
swift test
./build.sh install
```

`build.sh` fetches the converted model and checks its hash. To convert it yourself see `scripts/convert_model.py`. Self-built copies are signed ad hoc: they cannot install updates and lose their permissions with each rebuild. `scripts/setup-signing.sh` creates your own identity; forks should do that and change the URLs.

Maintainer: `./release.sh 1.2.0 "What is new"`.

## License

MIT, see [LICENSE](LICENSE). AuraFace is Apache-2.0, see [THIRD_PARTY.md](THIRD_PARTY.md).

Inspired by the idea of [FaceUnlock](https://faceunlock.arvidson.tech/) by Arvidson Tech; written from scratch, no code or assets shared, not affiliated. Not affiliated with Apple.
