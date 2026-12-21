# OneOS 5.1

<p>
  <img alt="Status: experimental" src="https://img.shields.io/badge/status-experimental-5B3FCB?style=flat-square&labelColor=2B3445">
  <img alt="Version 0.2.1" src="https://img.shields.io/badge/version-0.2.1-1C5FD6?style=flat-square&labelColor=2B3445">
  <img alt="Galaxy S23" src="https://img.shields.io/badge/device-Galaxy%20S23%20(SM--S911B)-1C5FD6?style=flat-square&labelColor=2B3445">
  <img alt="Root: KernelSU" src="https://img.shields.io/badge/root-KernelSU-1C5FD6?style=flat-square&labelColor=2B3445">
</p>

**Run One UI 5.1 next to One UI 9 on the Galaxy S23, and switch between them without flashing anything.**

This is a fork of **[OneOS](https://github.com/fahadalijaved/OneOS) by
[fahadalijaved](https://github.com/fahadalijaved)** and its contributors. Nearly all of the work here is
theirs: the app, the container switch, the guards that keep One UI's data safe, and the return to One UI.
This fork adds one thing: it makes the Galaxy S23's own **One UI 5.1 (Android 13)** start as a guest on the
S23's **One UI 9 (Android 17)**. If you want any of the other systems OneOS supports (ColorOS, Pixel,
HyperOS, Nothing OS, OxygenOS and more), or another phone, use
[upstream OneOS](https://github.com/fahadalijaved/OneOS), not this fork.

One UI 9 stays installed. One UI 5.1 lives in a folder on the phone and starts on One UI 9's kernel as a
container with its own zygote and system_server. You switch from the OneOS app and come back with
**Back to One UI** (the OneOS app inside One UI 5.1), or by holding **Volume Up + Volume Down** for 3
seconds.

> [!WARNING]
> **This fork is very experimental. It frequently crashes at random and can break your phone's data. Do not try this unless you know what you are doing.**
> OneOS replaces core parts of a running system as root, and running an Android 13 system on Android 17's
> services is further outside what Samsung ever intended than upstream OneOS. **Back up your accounts and
> data first, and remove the screen lock (PIN, pattern, password, fingerprint, face) before switching.**
> Only use a phone you can afford to reset. Nothing here is supported by Samsung or Google, or by the
> upstream OneOS team: please report problems with this fork here, not upstream.

## Requirements

| | |
| --- | --- |
| Phone | Galaxy S23, **SM-S911B** (Snapdragon 8 Gen 2, `dm1q`). Other models are refused. |
| Software | **One UI 9** (Android 17) (S911BXXUAGZIF) |
| Root | KernelSU (tested). Magisk and APatch are detected but untested. |
| Space | About 15 GB free: the 4.7 GB download, the 9.6 GB unpacked image, plus room for One UI 5.1's data |
| Battery and heat | At least 30 % charged and under 42 °C |

## Getting started

**Before anything else:**

1. **Back up your accounts and data** (Samsung Cloud, Google, Smart Switch, photos).
2. Make sure your S23 is running OneUI 9 (S911BXXUAGZIF). This port was **only** tested on this version. If you have updated to S911BXXSAGZK4 (November 2026 patch), you will need to downgrade to S911BXXUAGZIF using Odin.
3. **Remove your screen lock.** Settings › Lock screen › Screen lock type › **None** or **Swipe**. OneOS will
   not switch while a lock is set.
4. **Root** the phone using DFRoot and keep it charged and cool.

**Then:**

1. **Download the app**: `OneOS-5.1-0.2.1.apk` from the
   [latest release](https://github.com/OllieFallon2/OneOS/releases/latest). Install it on **One UI 9** (not
   from inside One UI 5.1) and allow it in your root manager. The One UI 5.1 files the app needs are
   built into the APK, so it downloads nothing else.
2. **Get the One UI 5.1 image**: `OneOS_OneUI5.1_S23_S911BXXS3AWIF.img.gz` (4.7 GB).
   - Download: [Google Drive](https://drive.google.com/file/d/14iTH93LWC5YRMcoGWxLfblBffUIYL1GR/view?usp=sharing)
   - Or build it yourself from Samsung's `S911BXXS3AWIF` firmware: see
     [docs/oneui51-image.md](docs/oneui51-image.md).

   The app checks the file's size and SHA-256, so only this exact build is accepted:

   ```
   ad17a65fa59a3c30b54ff41570aec422e375c94587c97f25210a915c205fc8bd  OneOS_OneUI5.1_S23_S911BXXS3AWIF.img.gz
   ```
3. In OneOS tap **I have the file**, pick the image, then **Set up**. Setup takes about 15 minutes: keep
   OneOS open and the phone plugged in. One UI 9 keeps working meanwhile.
4. Tap **Switch**. The first boot of One UI 5.1 takes a few minutes and runs its setup wizard.
5. To come back, tap **Back to One UI** in One UI 5.1, or hold **Volume Up + Volume Down** for 3 seconds.
   Stuck on the logo? Hold **Power + Volume Down** to restart into One UI 9.

**Setting up biometrics:** OneOS 5.1 contains support for all types of biometric unlock (Password, Pattern, PIN, Fingerprint, Face) in One UI 5.1. Set them up normally how you would on any other Samsung device.

**Updating the app:** install the new APK from One UI 9, open OneOS and tap **Update** so the session
files on the phone are refreshed. Your One UI 5.1 apps and data are kept.

**Removing it:** in OneOS open **Advanced › Remove OneOS data**. It deletes One UI 5.1 and everything in it
(apps, accounts, files) and the session logs; One UI 9 and its data are not touched. Then uninstall the app.

## Known issues in 0.2.1

- **Tap-to-pay does not work.** Samsung Pay (Samsung Wallet) and Google Wallet payments are unavailable in
  One UI 5.1. NFC itself works, but payments run through the phone's secure payment chip, which One UI 9
  controls and which One UI 5.1 is kept away from so that payments keep working in One UI 9. A solution will
  be looked for, but it cannot be promised, given how OneOS runs One UI 5.1 on top of One UI 9.
- **The first boot after a fresh setup can hang** on the permission controller. This will result in an auto-return to One UI 9. Switch again to One UI 5.1 and the second boot works.
- **Apps installed before 0.1.9 are not set up for 32-bit apps yet.** A 32-bit app that shows a web page
  inside it (Android System WebView) can crash. Update **Android System WebView** from the Play Store (or
  reinstall the app concerned) and it is set up from then on.
- **Chrome must be updated from the Play Store** before you use it. The preinstalled version crashes when
  opened; the Play Store update replaces it and works normally.
- **Missing apps:** Clock, Calculator, Samsung Notes, Voice Recorder, Samsung Internet and Samsung Email
  are not in the image. Install them from the Galaxy Store.
- **Some apps behave strangely:** I am yet to investigate this further, but apps such as Google Drive do not open correctly. Similarly, TIDAL does not let you sign in and states 'You have been blocked'.
- **Samsung Pass needs updating** from the Galaxy Store before you set it up. The version in the image fails
  at the account sign-in step with error 163.
- **Fingerprints and face survive a reinstall of One UI 5.1.** One UI 5.1's fingerprints and face are now its
  own. But, like any biometric, they are held by the phone's secure hardware outside One UI 5.1's data, so **Remove OneOS
  data** does not delete them: delete them in One UI 5.1's Settings first.
- **MMS pictures you send** can show as blank on your side; the recipient still gets them.
- **eSIMs cannot be managed inside One UI 5.1.** An eSIM set up in One UI 9 still works for mobile data in
  One UI 5.1 and can be chosen as the data SIM, but the SIM manager's eSIMs section stays empty — One UI 5.1
  cannot list, add, switch or delete eSIM profiles. Add and manage eSIMs from One UI 9; One UI 5.1 then uses
  any enabled profile automatically. Data-only eSIMs also show no phone number, which is normal. (The phone
  has no eSIM HAL; Samsung drives the eSIM through the modem, and One UI 5.1's eSIM manager cannot reach it
  across One UI 9.)
- Harmless: after each return One UI 9's thermal service restarts once. Nothing to do.

## What this fork changes

On top of upstream OneOS 0.5.56:

- **Android 13 on Android 17.** Upstream only runs a guest whose Android version matches the phone's. This
  fork lets One UI 5.1 (SDK 33) start on One UI 9 (SDK 37). It translates the binder interfaces that were
  renumbered between the two (servicemanager, keystore, installd, camera and others), and supplies Android
  13's own APEX modules, binder libraries and patched framework jars (the `oneui51` package set).
- **Camera** on One UI 9's camera service, including document scanning, the scene optimizer and Bixby
  Vision, by lending One UI 5.1's camera AI models to the phone's SNAP service for the session
  ([docs/oneui51-camera](docs/oneui51-camera/README.md)).
- **Mobile data, calls over Wi-Fi, eSIM and the S23's carrier settings**, set up for an Android 13 guest.
- **Quieter logging** at One UI's own levels during a session, for less heat and battery use.
- **Settings opens first time** (it no longer closes on its first launch after boot).
- **Samsung Pass and Samsung's lazy services** (0.1.3): 16 system services One UI 5.1 starts on first use
  (Samsung Pass's authenticator, Blockchain Keystore, Knox and others) never started on One UI 9's servicemanager;
  the session now starts them ([docs/oneui51-image.md](docs/oneui51-image.md)).
- **Wi-Fi Calling after a SIM swap** (0.1.3): back in seconds instead of about 2½ minutes. A fresh IMS address was still
  being checked for duplicates when Samsung's IMS bound to it, so its first registration failed. Duplicate address
  detection is off on the mobile data interfaces for the session (see docs/oneui51-image.md). 0.1.4 also covers the
  interfaces the modem recreates during a session, which had brought back failed Wi-Fi Calling registrations.
- **Battery usage in Device care** (0.1.4): the battery pane's graph and screen-on and screen-off times work, using
  One UI 5.1's Device Health Manager, which upstream hides in One UI guests.
- **Returning with an app open** (0.1.4): a return no longer ends in a reboot when an app such as Gallery
  still holds session files.
- **Memory management** (0.1.6, important): before 0.1.6, One UI 5.1's apps never got the priorities Android uses
  to close background apps when RAM runs low, so nothing could be closed. In a long session with many apps
  opened, RAM could fill completely and the phone crashed and rebooted (a kernel panic). This was an oversight
  present since the first release; 0.1.6 fixes it, and updating is strongly recommended.
- **Face and fingerprint are One UI 5.1's own** (0.2.0): both can be enrolled, changed and deleted freely in
  One UI 5.1's Settings with no glitches or bugs. Each guest biometric is held under a throwaway secure user,
  apart from One UI 9's own fingerprints and face, so adding or removing them in One UI 5.1 never touches One
  UI 9's ([docs/oneui51-image.md](docs/oneui51-image.md)). Fingerprint isolation shipped in the 0.1 stack;
  0.2.0 does the same for face, opening the 0.2 stack.
- **adb over USB, and clearing app data** (0.2.1): adb over USB now stays connected in One UI 5.1. It could
  drop before — the USB gadget was left bound internally but detached from the computer — and OneOS now
  re-binds the USB controller during the session if that happens, so the connection to a computer holds (and
  recovers by itself if it drops). Separately, **Clear data** and **Clear cache** in One UI 5.1's Settings now
  actually clear an app's data and cache; before, they silently did nothing. The clear is done within One UI
  5.1 and never touches One UI 9's own copy of the app.
- **Unexpected returns to One UI 9, part 2** (0.1.10): when a request to Samsung's Knox integrity service failed
  on its way to One UI 9, One UI 5.1 stopped and dropped back to One UI 9, even with 0.1.7's fix. It now gets
  an error back and keeps running. Also: OneOS no longer offers **Update** after every session (since 0.1.5).
- **32-bit apps** (0.1.9): One UI 5.1 runs 32-bit (`armeabi-v7a`, `armeabi`) apps again, with its own 32-bit
  app process. Upstream OneOS ran 64-bit apps only.
- **Storage used by app updates** (0.1.8): each app update in One UI 5.1 left the old version's copy behind,
  so OneOS's storage kept growing. Old copies are now removed at the next switch.
- **Unexpected returns to One UI 9** (0.1.7): One UI 5.1 could stop and drop back to One UI 9 on its own, often
  overnight, when it first used one of Samsung's Knox security services in a session started soon after a phone
  restart. Those services are now started at the switch and kept running for the session.
- **NFC** (0.1.5): NFC is on in One UI 5.1, and tags and cards are read and passed to apps, as in One UI 9. One UI 5.1's NFC stack used to hang at start-up on One UI 9's NFC firmware. The session
  now applies a one-instruction fix to it ([docs/oneui51-image.md](docs/oneui51-image.md)). Tap-to-pay is not
  included (see Known issues).
- **Returning with frozen apps** (0.1.5): a return no longer ends in a reboot when Samsung's app freezer had
  paused apps in One UI 5.1.
- **Only One UI 5.1, only on the S23**: the other systems, phones and OEM patch code were removed, along
  with update checks against upstream's releases, so this app never offers or downloads upstream builds.

Every change is in the commit history on top of upstream's `OneOS 0.5.56` commit.

## How it works

1. `docs/oneui51-image.md`: the S23's One UI 5.1 firmware is turned into a OneOS system image (system,
   system_ext and product merged into one ext4 image).
2. The app checks the phone and the image (size and SHA-256), then, as root, stages the image and the
   `oneui51` package set in `/data/local/tmp/oneos`.
3. `switcher/assets/oneos_switch.sh` stops One UI 9's zygote and system_server (the kernel, vendor services
   and radio keep running), and `guest_prepare.sh` / `guest_start.sh` start One UI 5.1's framework in a
   mount namespace whose `/system` is the image and whose `/data` is the stage.
4. Guards keep One UI 5.1 away from One UI 9's data and keys, and a check stops the session if setup ever
   mounts over One UI 9's own partitions.
5. `return_to_oneui.sh` stops the guest, undoes every mount and property the session added, and gives the
   phone back to One UI 9.

## Building from source

```sh
git clone https://github.com/OllieFallon2/OneOS.git
cd OneOS && git checkout oneui51-app
cd app-android
./gradlew test
./gradlew :app:assembleFullRelease -Poneos.packSets=true
```

Requirements: JDK 21, the Android SDK with platform `android-37`. The full app also packs the `oneui51`
package set from `out/oneui51-s911b/`, which is not in this repository because it holds Samsung's code. Every
file must match `app-android/packages/oneui51.sha256`, so the set has to come from the same `S911BXXS3AWIF`
firmware. Release builds are signed with a key from `~/.oneos-release/keystore.properties`; debug builds
use your machine's debug key. More in [app-android/README.md](app-android/README.md).

## Where the files come from

This repository holds no system images or firmware. The One UI 5.1 image is made from Samsung's own
`S911BXXS3AWIF` firmware, outside this repository. The release APK carries the `oneui51` package set
(files taken and patched from that same firmware), so the app can run without downloading anything.

## License

Apache License 2.0, as upstream OneOS: see [LICENSE](LICENSE). Parts come from other projects and keep their
own terms: see [NOTICE](NOTICE) and [CREDITS.md](CREDITS.md).

## Credits

- **[OneOS](https://github.com/fahadalijaved/OneOS)** by **[fahadalijaved](https://github.com/fahadalijaved)**:
  the project this fork is built on, and almost all of the code in it.
- OneOS's contributors, whose work is in this fork too:
  [Josh Skinner (@thatjoshguy67)](https://github.com/thatjoshguy67),
  [@vdcoolok](https://github.com/vdcoolok),
  [@fouadd123](https://github.com/fouadd123),
  [@Sa12008s](https://github.com/Sa12008s),
  [@syedarhamraza](https://github.com/syedarhamraza),
  [@bidaighrissi1-stack](https://github.com/bidaighrissi1-stack),
  [@Energobro](https://github.com/Energobro),
  [@ankaserdev](https://github.com/ankaserdev),
  [@jinkun1998](https://github.com/jinkun1998),
  [@crisazas](https://github.com/crisazas),
  [@asarr22](https://github.com/asarr22), and others. See upstream's README for who did what.
- **[OneLineage](https://github.com/WeWaffles/OneLineage)** by **WeWaffles**: the container hot-switch OneOS
  started from.
- **[MysticGSI](https://github.com/MysticGSI/mysticgsi)**: the image layout OneOS uses.
- **[OneUIProject](https://github.com/OneUIProject)**: SESL, oneui-design and oneui-icons give the app its One
  UI look.
- **[ducttape33](https://github.com/ducttape33)** and **[kett1m](https://github.com/kett1m)**:
  [backdownload](https://github.com/kett1m/backdownload).
- The full list with licenses is in [CREDITS.md](CREDITS.md).
- One UI 5.1 port: **[OllieFallon2](https://github.com/OllieFallon2)**.

Not affiliated with Samsung, Google or the upstream OneOS team. Galaxy and One UI are trademarks of Samsung
Electronics; Android of Google LLC.
