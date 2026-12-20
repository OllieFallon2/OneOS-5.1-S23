# One UI 5.1 guest image (oneos-oneui51 fork)

`OneOS_OneUI5.1_S23_S911BXXS3AWIF.img.gz` is the Galaxy S23's own One UI 5.1 (Android 13, SDK 33), built
2026-12-04 in OneOS's image format. The app knows it (`Images.ONEUI51_S23`) but offers it to no phone and
refuses it by name when picked: see "Why the app does not offer it".

| | |
| --- | --- |
| Source firmware | SM-S911B XSA `S911BXXS3AWIF` (AP `…_meta_OS13.tar.md5`), security patch 2023-10-01 |
| `.img.gz` | 4,691,821,794 bytes, SHA-256 `ad17a65fa59a3c30b54ff41570aec422e375c94587c97f25210a915c205fc8bd` |
| Unpacked (`system.raw`) | 9,618,587,648 bytes, SHA-256 `f810e6adc1dfec31aad5605281b960cd892b2cfe06ff5b18e67dd314d6b616ca` |
| Contents | 8,420 entries: 6,810 files, 1,326 directories; system 7,283, system_ext 739, product 396 |

## How OneOS images are made (upstream)

1. **Partitions out of the firmware**: system, system_ext, product, odm (`scripts/payload-stream.py` for OTA
   payloads). Vendor is never part of a guest image.
2. **MysticGSI** (`scripts/mysticgsi-from-images.py`, MysticGSI's `make.RomPorter`): unpacks the partitions,
   applies its per-SDK, per-OEM patch set (`patches/<sdk>/<oem>`, `patches/all/<release>`), merges
   system_ext and product into `/system/system_ext` and `/system/product` with `/system_ext` and `/product`
   links at the root (`make.py`, `prepare()`; odm is not merged), keeps the stock SELinux labels and writes one
   ext4 image (`_write_image`).
3. **OneOS reads it as ext4**: `guest_prepare.sh` attaches `system.raw` with `losetup -r` and mounts it
   `-t ext4 -o ro` as the guest's root; `scripts/make-overlays.sh` reads files from it with `debugfs`. The
   app takes it as a single gzip and checks the gz size and SHA-256, the ext4 magic at byte 1080, the unpacked
   size and SHA-256 (`PrepareJob.kt`, `Images.kt`).
4. **The package set**: `make-overlays.sh` patches the image's `services.jar` and others (storage, installd,
   vold, keystore and app-id guards); the files are pinned in `PackageSets.kt` and
   `app-android/packages/<set>.sha256`, and root's table in `oneos_root.sh` ties phone, image and set together.

Of MysticGSI's work, OneOS relies on the merged layout and the stock labels. Its Treble additions
(`patches/all/13`: init scripts, `rw-system.sh`, device overlays) serve a GSI booted by its own init; a OneOS
guest has none, and MysticGSI's One UI 13 `rw-system-add.sh` binds over `/vendor`, which in a OneOS session is
One UI's own.

## How this image was made

MysticGSI needs PyPI packages and runs its own prebuilt native tools; neither was usable or acceptable on the
build machine. The same layout was produced with the scripts in `scripts/oneui51/` and Ubuntu's e2fsprogs
1.46.5 (`mke2fs`, `debugfs`, `e2fsck`). Every step is resumable (each run stops by itself in under three
minutes) and holds at most one file in memory.

```sh
T=scripts/oneui51; AP=…/AP_S911BXXS3AWIF_…_OS13.tar.md5; W=work/oneui51
python3 $T/fw2.py unlz4 "$AP" super.img.lz4 $W/super.sparse     # repeat until DONE
python3 $T/fw2.py index $W/super.sparse
for p in system system_ext product; do python3 $T/fw2.py part $W/super.sparse $p $W/$p.img; done  # repeat until DONE
python3 $T/erofs2ext4.py plan  $W/image $W/system.img $W/system_ext.img $W/product.img
python3 $T/erofs2ext4.py mkfs  $W/image
python3 $T/erofs2ext4.py fill  $W/image                         # repeat until DONE
python3 $T/erofs2ext4.py meta  $W/image                         # repeat until DONE
e2fsck -fy $W/image/system.raw                                  # see the note below
python3 $T/erofs2ext4.py gzip  $W/image                         # repeat until DONE
```

- Layout as MysticGSI's: the system image's root; system_ext and product copied to `/system/system_ext` and
  `/system/product` (replacing the `/system/system_ext -> /system_ext` and `/system/product -> /product` links);
  `/system_ext` and `/product` at the root are links to them; `/vendor` and `/odm` stay empty mount points.
- Kept from the EROFS inodes: owner, group, mode, mtime and every xattr (8,420 SELinux labels, 2 file
  capabilities: `run-as`, `simpleperf_app_runner`; 3 `user.pa`).
- Not done (MysticGSI would): no debloat (every Samsung and Google app is in), no `ro.config.knox=false` /
  `ro.config.dmverity=false` (in a OneOS session the guest's props only add to One UI's, and One UI defines
  both), no Treble overlays or init scripts.
- ext4: 4 KiB blocks, 256-byte inodes, no journal (mounted read-only), fixed UUID and hash seed.
- Note: one `debugfs` batch was cut off by the build machine's time limit; the tool clears and rewrites a cut
  batch, and `e2fsck -fy` then only corrected 13 free-block and free-inode counters (passes 1-4 clean).

Checks done: `e2fsck -fn` clean; 65 files (690 MiB, including the three largest) byte-identical to the
firmware's EROFS partitions; labels, owners and capabilities read back with `debugfs stat`; `/system/build.prop`
reads `ro.build.version.oneui=50100`, SDK 33; `gzip -dc` of the `.gz` hashes to the unpacked SHA-256.
Not checked: mounting it on a phone, or any session.

## Why the app does not offer it

`Images.ONEUI51_S23` sits in `Images.NOT_YET`, outside `Images.ALL`: no phone profile lists it, no package
set exists for it, and root's table in `oneos_root.sh` does not know it, so nothing can stage or launch it.
A picked file is refused as "Not supported yet" (`ImageIdentifier.R_NOT_YET`, `NotYetImagesTest`).

The SDK rule it fails (`CompatEvaluator`: a guest's SDK equals the host's) protects the phone here. One UI 9's
servicemanager numbers 12 of Android 13's 13 `IServiceManager` methods differently, and its keystore2 maps
Android 13 `IKeystoreMaintenance` calls onto destructive methods (`getState` would run `clearNamespace`).
Offering this image needs, at least: servicemanager code translation in the guest's `libbinder.so` and
`framework.jar`, a keystore2 guard, a package set that `make-overlays.sh` can build from Android 13 smali,
and the guest's own Samsung APEXes instead of One UI 9's.

## Chrome (round 18)
The image's Chrome 111 (versionCode 556311633, Trichrome "32_64": a 32-bit browser, 64-bit
only for WebView) cannot run in this guest: OneOS gives no guest a 32-bit zygote
(guest_props.sh blanks ro.product.cpu.abilist32), so the package manager gave Chrome
primaryCpuAbi arm64-v8a and its Java side asked for libmonochrome.so, which exists only for
armeabi-v7a ("Failed at System.loadLibrary()", no nativeloader line: the library was never
found). Every start crashes, including GMS's background binds to
CustomTabsConnectionService (the random "Chrome keeps stopping"). Fix in the guest: update
Chrome from the Play Store, which delivers a 64-bit build for a 64-bit-only device.
WebView (64-bit libmonochrome_64.so) is not affected.

## Wi-Fi Calling (rounds 24-26 and 30, 2026-12-05 to 12-08)

One UI 5.1 shipped with `ro.telephony.iwlan_operation_mode=legacy`: Samsung's EPDG asks the modem to move the
IMS PDN (`IPC_NET_DATA_HANDOVER`), and One UI 9's modem never answers it (HandoverConnecting, SM_TIMEOUT, no IKE).
The session runs AP-assisted, as One UI 9 does:

- `guest_props.sh` sets `ro.telephony.iwlan_operation_mode=AP-assisted` (`ONEOS_A13_IWLAN=legacy` keeps the image's).
- `OneOSA13Iwlan.apk` (`switcher/overlays/a13_iwlan`, static RRO in the guest's `/oem/overlay`, target SDK 28 so
  framework-res's overlayable list does not apply) names `com.sec.epdg` as the IWLAN data, network and
  qualified-networks services; the image leaves those framework strings empty. Android 13's
  `cmd overlay fabricate` takes integers only, so a runtime overlay was not an option.
- `EpdgService_patched.apk` (`patches/a13_epdg_cid.py`): EPDG's apassist `TelephonyAdapter.setupDataCall` read the
  cid from `DataProfile.getProfileId()` bits 12-15; One UI 5.1's framework keeps it in `getCid()`. Without this
  the IMS PDN request was dropped (cid 0) and IMS did not register at all, not even over LTE.

Result: IKE with Optus's ePDG (EAP-AKA), the ePDG tunnel (host `eris` via `ctl.start`, `epdgN` TUN, host netd's
`enableEpdgViaMessage`), IMS registered over IWLAN; Wi-Fi ↔ LTE switching in about 10 s after that.

Round 26 (2026-12-05) turned Wi-Fi Calling off by default: the first registration after a handover timed
out (TimerF on the protected REGISTER) and left the phone without VoLTE for minutes.

Round 30 (2026-12-08), the cause: the IMS PDN keeps its address across a Wi-Fi ↔ LTE handover, and
ConnectivityService swaps the default route of the same rmnet table. It adds the new route first (`::/0 via
fe80::3`, the modem's) and then removes the old one (`via fe80::1`, EPDG's placeholder). netd adds routes
exclusively, so the kernel refuses the add (`Error adding route ... File exists`), and the removal then leaves
the table with no default route. The sec-agree TCP connection to the P-CSCF sits in its persist timer, nothing
reaches the xfrm SAs (their counters stay put), the re-REGISTER times out (708 TimerF) and IMS deregisters,
taking VoLTE with it (VoLTE for about 20 s after turning Wi-Fi Calling off, then nothing). The first
registration after boot is the same: the LTE → IWLAN handover keeps the LTE address. A route added by hand
registered VoLTE within a second.

Fix: `oneos_switch.sh` runs an IMS route guard for the session (`ims_route_guard.log`, ended by
`return_to_oneui.sh`). It watches route deletions (`ip -6 monitor route`), and puts a removed default route of an
`rmnet_dataN` table back while an ip rule still looks the table up and the interface is up with a global address
(rmnet is raw IP, so the gateway named does not matter). Two details it needed in the first sessions with it:
it waits up to 10 s for the interface (on a handover to an rmnet the radio names the same, One UI 9's RIL resets
it, and the guard's single check 0.3 s after the removal gave up at 09:22:37), and it compares tables by number:
`ip monitor` reads netd's table names (`/data/misc/net/rt_tables`) once when it starts, so a table netd named
later shows as `table 1238` there and as `lookup rmnet_data1` in a new `ip rule`; a guard that had run through a
few handovers took the IMS table for unused (09:34:56). With both, three rounds of Wi-Fi Calling on and off
stayed registered (LTE → Wi-Fi in about 3 s; Wi-Fi → LTE re-registers with a one-second flicker), and a default
route removed by hand after them came back in 0.5 s. AP-assisted is the default again (`ONEOS_A13_IWLAN=legacy`: the round 26 behaviour,
Wi-Fi Calling off and hidden; `ONEOS_IMS_ROUTE_GUARD=0`: no guard).

### After a SIM is taken out and put back (0.1.3, 2026-12-12)

Wi-Fi Calling sometimes came back only after about 2½ minutes, with neither Wi-Fi Calling nor VoLTE in
between. After the SIM loads, the IMS PDN comes up fresh on IWLAN, and Samsung's IMS binds its SIP socket
0.05 s later. Every new address on the rmnet interface is `tentative` for about 1.2 s while the kernel runs
duplicate address detection (DAD), and the interface gets two: the ePDG's and a SLAAC one from the router
advertisement through the tunnel. When IMS picked one still tentative, the bind failed (19:47:45: `Could not bind
to [2405:…:428f port=5060]`), the REGISTER never went out (708 TimerF), and IMS throttled the next try for two
minutes (registered 19:50:03). A swap where IMS picked the ready address registered in 2 s (19:52:38). An
address recorder at 100 ms showed each address tentative for 1.2 s.

Fix: `oneos_switch.sh` turns DAD off (`accept_dad=0`) on every `rmnet_data*` for the session. rmnet is raw IP and
point to point, so DAD there has nobody to find. The old values go to `rmnet_accept_dad.saved`, and
`return_to_oneui.sh` puts them back. `ONEOS_IMS_NODAD=0` turns it off. Live test with the setting, two swaps:
registered on the first REGISTER both times, about 4.5 s after the SIM loaded (19:54:19 → 19:54:23 and
19:55:03 → 19:55:07), Wi-Fi Calling back in about 6 s by the user's count. Not yet tested: a whole session started
by the new script, and an in-place return.

### Recreated rmnet interfaces (0.1.4, 2026-12-12)

0.1.3's fix did not last a whole session. RILD deletes and recreates `rmnet_data*` (`rtrmnet created new vnd`),
and a new interface takes `accept_dad` from `conf/default`, which was still 1. From then on, every IWLAN REGISTER
failed with 708 and the 2-minute throttle, while LTE registered normally. A capture (`tcpdump -i any` in the
host namespace, 21:11-21:15) showed IKE and ESP to the ePDG both ways, but no SIP at all on `epdg2` or
`rmnet_data2` (ifindex 179, new). It also showed the neighbour solicitations of DAD for both new addresses
about 1 s before IMS logged `Could not bind to [2405:dc00:6ff:d1c:98e7:… port=5060]` (21:14:35.813). This
outage was first blamed on Device Health Manager (below) after one session each way, but sessions without it
failed the same way.

Fix: `oneos_switch.sh` also sets `conf/default/accept_dad` to 0 for the session (saved in
`rmnet_accept_dad.saved`). `return_to_oneui.sh` restores it, and sets any `rmnet_data*` that is not in the saved
list back to the restored default. Set live at 21:16:47; the next REGISTER at 21:16:51 registered.

## Video pause freeze: lazy HALs (2026-12-08)

Pausing a video in Gallery or Video Player froze the app. On pause, Gallery's Live Text asks mediaserver for
the current frame (`MediaPlayer.semGetCurrentFrame`), holding the player's lock; mediaserver's
`NuPlayer::getCurrentFrame` converts it with `libimageconverter.so`, which looked up
`vendor.samsung.hardware.media.converter.ISehColorConverterStore/default` and waited 5 s at a time for it, again
and again. One UI 9's vendor runs that HAL lazily (`interface aidl ...`, `disabled`, `oneshot`: started by
servicemanager on request, gone when idle); One UI 5.1's ran it from boot. Android 13's native
`ServiceManagerShim::getService` waits with `checkService` only, which never starts a lazy service, so nothing
ever asked for it to start. Started by hand (`ctl.interface_start`), Gallery worked at once.

Fix (`patches/guest_servicemanager_native.py`, `ALIAS`): the guest's native `BpServiceManager::checkService`
is sent as One UI 9's `getService` (same signature), which is `checkService` plus a request to init to start a
declared lazy service; it never blocks. One byte in `libbinder_patched.so` and `libbinder32_patched.so` (code 3
-> 1). Tested in the guest's namespace with its own `service check`: the first call returns "not found" and
starts the HAL, the next finds it; a missing service still returns "not found" at once. Other lazy HALs on
One UI 9's vendor it reaches: `media.mpp`, `frcmc`, `snap`, `hostapd`, `dumpstate`, Samsung's security HALs.

What it leaves: Android 13's shim still polls once a second, so each time the converter had gone idle again
the next scrub waited 1001 ms (Gallery skipped about 116 frames, 14:55-14:56). Making the poll faster would
also multiply the start requests for services that do not exist, so instead `oneos_hal_hold`
(`native/oneos_hal_hold.c`, started by `oneos_switch.sh`, ended by `return_to_oneui.sh`) holds the HALs named in
`ONEOS_HAL_HOLD` (default: the converter) from One UI 9's side for the session, as One UI 5.1 ran them. Tested
15:00: the converter stayed on one pid, no waits or skipped frames while pausing and scrubbing.

Side effect: guest lookups of a service One UI 9 does not declare now each ask init to start it, which init
refuses (`PROP_ERROR_HANDLE_CONTROL_MESSAGE`). Seen every 10 s for `android.hardware.audio.core.IModule/default`:
the session's `oneos_a2dp` loop runs the guest's `dumpsys --pid` on it. Harmless; nothing waits on it.

## Samsung Pass and Samsung's lazy services (0.1.3, 2026-12-09 to 12-12)

Samsung Pass stopped at setup with error 162. The log: the auth framework (`com.samsung.android.authfw`) found no
`SemAuthnrService` ("AuthnrService is null"), so it could not make the account key in the TEE with the device key
(`execSecurelyWithDrk() failed`, `MakePubKeyResponse` null), and Samsung Pass's precondition check reported
`AUTH_FRAMEWORK, 162`. The TEE side was fine: One UI 9's `authfw@1.0` and `drk@2.0` HALs were running.

One UI 5.1's system_server registers 16 services lazily: `ServiceManager.addService(name, Class)` hands them to its
`lazy_service` (`android.os.LazyService`), which creates one on its first `getService`. They are SemAuthnrService,
SemService, blockchain, dsms, rcp, SemVideoTranscodingService and Knox's password_policy, enterprise_license_policy,
remoteinjection, mpos_service, dar, iccc, hdm_service, mum_container_rcp_policy, HcmManagerService and
knoxai_system_service. One UI 5.1's servicemanager asks `lazy_service` on any lookup miss. One UI 9's, which the guest
shares, asks only for names system_server declared first as `#LAZY_PRE_ADD#_<name>` (its `mNameToLazy`), and Android
13's framework never declares them. So none of the 16 ever started in a session (`dumpsys lazy_service`: all under
"Uninitialized services" after two days). A protocol change, not a renumbering: the binder tables could not catch it.

Fix: `oneos_switch.sh` writes `tmp/a13_lazy.sh`, which the UI activator runs once per guest system_server. It waits
for `lazy_service`'s list of uninitialized names to hold still, then asks `lazy_service` for each one
(`ILazyService.getService`, code 1), as One UI 5.1's servicemanager would on first use, and checks that the name is
registered. Log: `lazy_services.log`. `ONEOS_A13_LAZY=0`: off; `ONEOS_A13_LAZY_SKIP="<names>"`: leave those alone.

Tested: by hand on 2026-12-09 (all 16 created, the same system_server; Samsung Pass set up and added itself to the
home screen), and the helper itself on 2026-12-12 on a freshly set up One UI 5.1 (16 started in 2 s, the same
system_server).
Whole sessions started by the new `oneos_switch.sh` (2026-12-12): all 16 started by themselves within seconds of the
home screen, system_server unchanged.

After a fresh install, setting up Samsung Pass then fails with **error 163**: the sign-in step
(`PassAccountOperation.accountSignIn`) is rejected by the authenticator trusted app (`tlcFidoAuthnr: TA did not send a
valid result`, ret 1010; `cannot decode tag. decodedTag = 0, tag = 14098`). The Samsung Pass that ships in the image is
too old for that step. **Updating Samsung Pass from the Galaxy Store fixes it** (2026-12-12): setup then went through
and Pass added itself to the home screen. Ruled out on the way: the leftover fingerprints (deleting and enrolling them
again changed nothing), the account and sales-code properties.

`$STAGE/lazy_skip` (optional, root's): names the starter leaves uninitialized, one per line, for testing a subset
without a rebuild. The app's Update deletes it, so write it after an update.

The cleaner fix would be the guest's `LazyService.addService` sending `#LAZY_PRE_ADD#_<name>` itself, so services stay
lazy; that needs One UI 9's exact pre-add parcel first.

## Battery usage: Device Health Manager (0.1.4, 2026-12-12)

Device care's battery pane showed "learning usage patterns" with 0 minutes of screen-on and screen-off time,
even though BatteryStats was fine (1h47m screen on since charge). Device care reads Device Health Manager's
provider `com.sec.android.sdhms.fasprovider` (`DC.BatteryDataRepository: SecurityException ... provider not
found`). `guest_prepare.sh` hides `SamsungDeviceHealthManagerService` in every One UI guest, because upstream
hit crashes from the S26 Ultra's SIOP thermal tables on other phones. This image is the S23's own
(S911BXXS3AWIF), so its tables match the phone. 0.1.4 keeps the app when the guest is One UI 5.1 on One UI 9
(`A13_ON_A17`); `ONEOS_GUEST_SDHMS=0` hides it again. With it kept, the provider registered, and its databases
(`sec_batterystats*`, `fas.db` and others) began recording.

The graph filled in at once. Screen-on and screen-off time only count time on battery: the first off-charger
stretch recorded 96 s, and the pane's totals come from an hourly summary, so they fill in with use.

## Return rebooted from a Gallery namespace (0.1.4, 2026-12-12)

An in-place return ended in the failsafe reboot (about 2 minutes of black screen, then a cold boot into One UI
9). Gallery (pid 6194) had a mount namespace of its own with 49 stage mounts. `return_to_oneui.sh` unmounts
those inside that namespace through `nsenter -t <pid> -m -- $BB umount`. After 48 of them, the guest's `/data`
bind was gone there, so `$BB` (`/data/adb/ksu/bin/busybox`) no longer existed in that namespace: `nsenter: can't
execute`. The namespace kill that followed spent 70 s waiting (a full `/proc` scan per try), the process was still
listed, and the "stage still mounted" check rebooted.

Fix: busybox is run as `/proc/$$/root$BB`, which resolves through the return script's own root from inside the
target namespace, with `$BB` as the fallback. `kill_ns` now waits only on the pids it killed, up to 5 s, and
counts a zombie as gone. Tested: return with Gallery in the background, in place, no reboot.

## ICCC transport failures and the "Update" after every session (0.1.10, 2026-12-13)

**ICCC.** At 14:16:51 the guest's system_server aborted in a binder thread: `IcccManagerService.getDeviceInfo`
→ `iccc_device_info` (libandroid_servers) → `TZ_ICCC_device_info` (`hidl_comm_iccc_client.so`) → the unchecked
`Return<void>`'s `~return_status` → `assertOk`: "Failed HIDL return status not checked". Unlike 0.1.7's crash,
icccserv had been running since 09:31 (`oneos_hal_keep.log`: last restart 09:27); the transport error itself was
no longer in any log. OneOS returned to One UI 9 at 14:17:21 ("guest zygote/system_server gone for 30s").

The client never checks a Return: its 16 `~return_status` and 5 `onValueRetrieval` calls abort on any transport
failure. `return_status` (A13 libhidlbase) is a `Status` (exception at 0, std::string message at 8) with
`mCheckedStatus` at 0x20; a `Return<int32_t>` value is at 0x24. 0.1.10's `guest_prepare.sh` binds a copy
(`oneos_a13_iccc.lib`, hash-checked before and after) over `system/lib64/hidl_comm_iccc_client.so`:
- two stubs in the r-x segment's zero tail (0x3be0, 0x3bf0; the segment's filesz/memsz go 0x1be0 → 0x1c0c);
- `bl ~return_status` → stub 1: set `mCheckedStatus`, then the real destructor (no abort, the message freed);
- `bl onValueRetrieval` → stub 2: on a failed status store -1 as the value; set `mCheckedStatus`; return;
- the call at 0x3188 (`IMemory::getPointer`, local, returns a pointer) is left as it was.

Every `TZ_ICCC_*` function starts from an error result (read and write -1, attestation 7, device info and
status 8) that only the HAL's callback replaces, so a failed call reports an error to its caller. Tested: the
copy built on the phone by the script's own busybox steps matched the Mac-built hash, and the session's
system_server mapped the bound copy.

**Update after every session.** 0.1.5's NFC fix wrote `libnfc-nxpsn_patched.so` into the stage at each switch.
The app's stage check (`StageStatus.verify`, and `oneos_root.sh`'s) treats any `*_patched*` or `*.so` file it
did not prepare as a changed stage (`R_IMAGE_FILES_CHANGED`), so Home offered "Update" after every return; the
update removed the file and the next switch wrote it again (upstream fixed the same for its own session files in
0.5.56). It is now `oneos_a13_nfc.lib`, and the old name is removed at the switch.

## Face and fingerprint owned by One UI 5.1 (0.2.0, 2026-12-20)

One UI 5.1's biometrics run on AOSP's AIDL HALs (`android.hardware.biometrics.fingerprint.IFingerprint`,
`...face.IFace`) with Samsung's engines behind them; each HAL session is scoped to a user id, and Gatekeeper
mints the per-user `HardwareAuthToken`. The 0.1 stack already isolated fingerprints: the guest enrols its own
under a throwaway secure "user 90" (not an Android user) so they never collide with the fingerprints user 0
holds in One UI 9 (`patches/guest_fp_own.py`, `OneOSGuestFp`). Face, until now, still shared One UI 9's own
user-0 face data, so enrolling or deleting a face in One UI 5.1 reached into One UI 9's.

0.2.0 does the same for face. `FaceStartUserClient` (`biometrics/sensors/face/aidl`) remaps the user id it
passes to `IFace.createSession(IIL...;)` through `OneOSGuestFp->mapUser(I)I` (0 → 90), exactly as the
fingerprint client does, so the guest's face session enrols under the same throwaway secure user and reuses
its `HardwareAuthToken` (`patches/guest_face_own.py`). The applied-marker is the `mapUser` call itself — an
instruction, which survives apktool's smali→dex→smali rebuild where a comment would not, and is unique to
`FaceStartUserClient`. `FaceRemovalClient.startHalOperation` is un-guarded only when `OneOSGuestFp->on()Z`
is true, so One UI 5.1 can delete its own face while One UI 9's faces stay protected by the biometric-remove
guard (`patches/guest_face_own_cleanup.py`). Face-own rides on the same `ONEOS_GUEST_FP_OWN` flag, set from
`guards.txt` at prepare time, so no hand-edit of `OneOSGuestFp` was needed. Result: enrol, change and delete
both face and fingerprint freely in One UI 5.1's Settings, each kept apart from One UI 9's own.

## 32-bit apps: the guest's own 32-bit zygote (0.1.9, 2026-12-13)

Upstream gives no guest a 32-bit zygote: the switch stops One UI's `zygote_secondary` and `guest_props.sh`
blanks the 32-bit ABI lists, so 32-bit-only apps could not be installed. Everything else is there: the
Snapdragon 8 Gen 2's A510 and A710 cores run AArch32, One UI 9's kernel has `CONFIG_COMPAT=y`, the image
has `app_process32`, the 32-bit ART, bionic and `/system/lib`, and the set has `libbinder32_patched.so`.
With the lists blank Android 13's 32-bit runtime does not start at all ("ro.product.cpu.abilist32 is not
expected to be empty"), in or out of zygote mode.

0.1.9 (`ONEOS_A13_ZYGOTE32`, default on):
- `guest_props.sh` keeps One UI's ABI lists (`arm64-v8a,armeabi-v7a,armeabi`, the image's) and writes
  `data/oneos_zygote32`.
- `guest_start.sh` starts `app_process32 -Xzygote /system/bin --zygote --socket-name=zygote_secondary
  --enable-lazy-preload` before the primary zygote, with the primary's environment, its two sockets
  (`zygote_secondary`, `usap_pool_secondary`) made by `socket_exec` (now in the `oneui51` set). A 32-bit
  zygote ignores the socket name for its sockets: they must be those two. Started again if it exits, up to
  10 times, until the return begins.
- `oneos_switch.sh` binds both sockets onto themselves, as for the primary zygote; `return_to_oneui.sh`
  takes the binds off.
- The A13 odrefresh step compiles for `zygote64_32`: the image's `/system/framework/arm` boot image does
  not match the bound framework.jar ("expected 5 uncompressed dex files, but found 6").

Tested: the 32-bit zygote ran on the new `dalvik-cache/arm` boot image with both sockets bound. Samsung
Calculator reinstalled with `--abi armeabi-v7a` ran in `app_process32` (996 `/system/lib` mappings, no
`lib64`) and worked normally. Waze 4.28.0.1 (32-bit only) reached its map. Older Waze 3.x failed in its own
engine (the platform's pre-BoringSSL `OPENSSL_add_all_algorithms_noconf`), as on any Android 6+ phone.

Known gap: a package's secondary ABI is derived at install, or on a first boot or system update. Every
package installed while the lists were blank has `secondaryCpuAbi` null (330 of 330), so a 32-bit app
loading code from one of them fails: WebView loaded `lib/arm64-v8a/libwebviewchromium.so` into Waze
("is 64-bit instead of 32-bit"). Reinstalling or updating the provider fixes it (WebView then had
`secondaryCpuAbi=armeabi-v7a`). Not yet automatic.

## Old app versions' code folders kept (0.1.8, 2026-12-13)

Owner: storage kept shrinking with each switch. The stage's `data/app` held 11 code folders that no package
record named (1.2 GB: three Instagrams, four Google Homes, older Drive, Play Store, Steam, Netflix, Good Lock):
every app update left the previous version's folder. installd's `rmPackageDir` is never sent to One UI 9
(`guest_installd_abi.py`, fail closed), and `guest_prepare.sh`'s cleanup of folders no record uses (0.4.83)
only removes older versions and unused preinstalled copies with `packages.xml` as whole text. ColorOS writes
it so; Android 13 writes binary XML (ABX), so on One UI 5.1 only uninstalled apps' folders went.

Fix (`guest_props.sh`, `ONEOS_A13_TEXT_XML`): `persist.sys.binary_xml=false` for the session (memory only,
removed on return). `android.util.Xml` reads it once in the zygote and parses both forms, so the guest
rewrites `packages.xml` as text and the existing cleanup handles it at the next switch. Tested: the first
session wrote text within minutes (519 records, 515 listed packages); a dry run of the cleanup named the 11
folders and an unused Device care update copy (the package runs from `/system/priv-app/SmartManager_v5`);
the next switch logged "Code folders of older versions of installed apps removed: 12", and every affected
package's current code path was present. Install staging folders (`vmdl*.tmp`, 1.25 GB from cut-off
installs) are left to the existing three-day rule.

## Security HALs started on first use: system_server abort (0.1.7, 2026-12-13)

A session started at 00:23, right after a phone boot, returned to One UI 9 by itself at 03:44
(`auto_return.log`: "guest zygote/system_server gone for 30s"). No reboot: the return was clean, and its kill
loop was the first to thaw v1-frozen apps ("Thawed 5 process(es)"). The guest's system_server had aborted at
03:44:12 in a binder thread: `IcccManagerService.getDeviceInfo` -> JNI `iccc_device_info` ->
`hidl_comm_iccc_client.so` `TZ_ICCC_device_info` -> `return_status::assertOk`, "Failed HIDL return status not
checked" (a transport error on an unchecked HIDL return aborts). Memory was fine all night (0.1.6).

One UI 9's `vendor.samsung.hardware.tlc.iccc@1.0-service` (`icccserv`) is `interface ... disabled oneshot`: init
starts it on the first lookup. It has no LazyServiceRegistrar, so once up it stays up. The switch's baseline props
had no `init.svc.icccserv` (never started since boot), and the running instance started at 03:44:10,
`ro.boottime.icccserv` 12705 s: started for the guest's first ICCC call of the session, which failed two seconds
later. One UI 5.1 runs these HALs from boot, so its client never met one that was not up.

Fix (`oneos_switch.sh`, `ONEOS_HAL_KEEP`): the init services `icccserv`, `hdmtlc-hal-service`, `ddarserv` and
`ucmtlc-hal-service` (Knox's same-pattern security HALs; not payment, trusted UI, DRM provisioning or display)
are started at the switch, and `oneos_hal_keep` (a busybox loop, ended by `return_to_oneui.sh`) starts any that
stops again within 20 s. They are left running after the return. Tested: `ctl.stop icccserv` mid-session was
started again 17 s later with the guest's system_server untouched. After a phone restart with an immediate
switch, all four started at 09:31:42 (session 09:31:41), before the guest's system_server (09:33:23), with no
`icccserv` in the baseline.

## App OOM priorities and the out-of-memory panic (0.1.6, 2026-12-13)

A serious bug, present since v0.1. About 86 minutes into a session the phone hard-rebooted:
`/proc/reset_reason` KPON, panic "System is deadlocked on memory" from `out_of_memory`. The panic's task list
(`/proc/last_kmsg`) had 280 tasks, every one with `oom_score_adj` -1000, apps included (system_server,
Chrome, YouTube, eBay). Free RAM was 12 MB. With nothing killable, the kernel's OOM killer panics.

Cause: no guest app ever got an OOM priority. Samsung's Android 13 `ProcessList.setOomAdj(IIII)` sends
priorities with Samsung's own "re-entry LMK" command, number 11 (cmd, pid, uid, adj, extra), whenever
`DynamicHiddenApp.LMK_ENABLE_REENTRY_LMK` is set (hard-coded true). In Android 14+ lmkd, command 11 means
something else, and One UI 9's lmkd, the only lmkd in a session, dropped every one ("LMK_PROCS_PRIO received
invalid packet format", about 8,500 lines a boot). v0.1 had noticed those lines but only silenced them
(`log.tag.lmkd=F`, guest_props.sh). Every app kept the zygote's -1000, so lmkd could not close background
apps and memory filled up over a long session.

Fix (`switcher/patches/a13_lmkd_procprio_dex.py`, applied to the set's `services_patched.jar`): both readers of
the flag (`ProcessList.setOomAdj(IIII)` and `BGProtectManager.setCustomADJAndGetProcState`) get
`const/4 v2, 0; nop` in place of `sget-boolean v2, LMK_ENABLE_REENTRY_LMK`. setOomAdj then sends the standard
`LMK_PROCPRIO` (command 1: pid, uid, adj). This is a 4-byte dex edit at each place, with the dex SHA-1 and
Adler-32 recomputed and every other jar entry copied unchanged. Tested: in a session, the guest's foreground
app is at 0, services and recent apps at 100-800, and cached apps at 900-999.

Samsung's other lmkd commands (10 parameter, 12 launch pid, 13 camera kill boost, 14 re-entry mode) still
reach One UI 9's lmkd under their old numbers. None of them sets priorities. They are not changed in 0.1.6.

## NFC (0.1.5, 2026-12-12)

Up to 0.1.4 the guest had no NFC: NfcNci was hidden and the guest's NFC feature files were emptied. With NfcNci
kept, the A13 NXP stack (`/system/lib64/libnfc-nxpsn.so`, MW 13.09) started on One UI 9's NFC HAL
(`android.hardware.nfc@1.2`, controller firmware 1.1.32). It then waited forever in `nfcManager_doInitialize` for
`NFA_DM_ENABLE_EVT`, and NfcService's watchdog aborted it every 90 s. The last stack log line was HCI's
"after updating NFCEE id c0" (the eSE), which looked like an eSE wait. It was not: skipping the eSE's APDU pipe
check changed nothing.

Cause, read from the live process: `nfa_sys_cback_notify_enable_complete` sends `NFA_DM_ENABLE_EVT` only when
`nfa_sys_cb.enable_cplt_flags` (+0xb0) equals `enable_cplt_mask` (+0xb2). On this firmware the T4T NFCEE
subsystem (NFA id 9) reports enable-complete although the stack never put it in the mask: flags 0x06ec, mask
0x04ec. Every subsystem the stack waits for was ready.

Fix (`guest_prepare.sh`): at the switch, the image's `libnfc-nxpsn.so` (sha256 4e23dc67…) is copied to the stage,
one instruction is changed at file offset 0xa2128 (`cmp w8, w9` → `bics wzr, w9, w8`: "every bit of the mask is
set"), the result is checked (61e29ce5…) and bound over the image's file for the session. Any other hash leaves
NFC hidden as before. `ONEOS_A13_NFC=0` turns it off. Tested: Settings shows NFC on, tags are discovered and read
(MIFARE Classic, NDEF check, presence check), and NfcService has no watchdog aborts.

Not included: payments. SecureElement (the guest's OMAPI service) stays hidden, and nothing in the session
writes to the eSE or its applets, so Samsung Wallet and Google Wallet tap-to-pay do not work in One UI 5.1. One
UI 9's payments are not affected.

## Return rebooted on frozen apps (0.1.5, 2026-12-12)

The failsafe rebooted a return again (22:43:34-22:45:49): the guest's AR Emoji and Notes were in state D,
waiting in `__refrigerator`. Samsung's app freezer (Freecess, also in One UI 5.1's framework) uses the cgroup v1
freezer: it moves apps into `/dev/freezer/frozen`, which stays FROZEN. SIGKILL does not reach a task there until
it is thawed, and the return only thawed cgroup v2 (`cgroup.freeze`). Gate B's 5 s wait also rescanned all of
`/proc` with `stat` on every try, which took 2 min 15 s.

Fix (`return_to_oneui.sh`): `thaw_v1` moves every task of a FROZEN or FREEZING v1 freezer group to the freezer
root before the kill loop (attaching to a thawed group thaws the task). One UI 9's apps are not running during a
return, so these are all the guest's. `kill_ns` and Gate B thaw each pid the same way before killing it, and Gate
B waits on the survivors only. A return after this change was clean (43 s, no reboot), but no app was frozen
in that test, so the thaw path itself has not run on the phone yet.

## CSC carrier configuration (/optics), rounds 27-28 (2026-12-05)

The guest's `/optics`, `/prism` and `/omr` are empty folders, so `SemCscFeature` finds no carrier features
(e.g. `CscFeature_RIL_SupportEsim` false: `SecSimFeatureProviderImpl.isMultiSimModel()` false on the dual-SIM
S23, and Settings > Connections hides SIM manager; search still reaches it). Round 27 loop-mounted the
firmware's own `optics.img` (HOME_CSC S911BOXM3AWGJ, 30 MB, in `guards.txt`) on `/optics`. That boot froze
on the lock screen: RoleService re-granted the default roles in `onUserStarting` (the package/CSC state had
changed), waited 30 s on the PermissionController, whose process never started, and timed out; the boot
never reached `boot_progress_enable_screen`, input dispatch stayed disabled, user 0 never finished unlocking.
Round 28: off by default (`ONEOS_A13_OPTICS=1` turns it on). Open: why the PermissionController does not start
during `systemReady` (the same stall as a fresh first boot); fixing that should let the CSC go back on.

## Heat (round 29, 2026-12-05)

The phone stayed warm in One UI 5.1 where One UI 9 cooled down. What was found and changed:

- **Framework and system_server ran JIT-compiled.** OneOS binds its own `framework.jar`, `services.jar` and
  `telephony-common.jar`, so the image's boot image and system_server odex no longer match. `guest_start.sh`'s
  odrefresh step rebuilt them, but (a) the image's `boot-image.prof`/`services.jar.prof` name the image's dex
  checksums, so dex2oat dropped the framework's part ("Dex checksum mismatch while verifying profile": boot.oat
  6.5 MB, the framework not in it); (b) the 32-bit boot image aborts dex2oat (`image_writer.cc:3141`) and odrefresh
  stopped before the system_server jars; (c) `odrefresh --compile` removes everything in apexdata while the factory
  ART module has a boot image on /system, so all of it was rebuilt (40 s of eight cores) at every boot. Now:
  `guest_prepare.sh` keeps the image's own jars in the guest's `/data/oneos_prof/orig`; `guest_start.sh` makes
  matching profiles with the ART module's profman and binds them, runs `odrefresh --zygote-arch=zygote64
  --force-compile` once, and then skips odrefresh while the jars and profiles are unchanged
  (`apexdata/com.android.art/oneos_jars`, `oneos_prof_key`). boot.oat 17 MB, `services.jar` odex 88 MB.
- **Every app ran from its vdex (status verify).** The guest's package manager cannot compile: installd is One UI
  9's and OneOS blocks its dexopt call. `/data/local/tmp/oneos_app_dexopt.sh` (written by `guest_prepare.sh`, run by
  the app storage loop 2 and 33 minutes after boot) asks the package manager anyway only to read each APK's class
  loader context from its "Running dexopt" log line, then runs dex2oat64 itself (`speed`, 3 threads on the little
  cores, nice 10) for the apps with a process and a core list; once per APK and boot image (`/data/oneos_dexopt.list`,
  log `/data/oneos_dexopt.log`). `ONEOS_A13_DEXOPT=0` turns it off. `speed` odex files are large (Play Store
  259 MB): budget a few GB.
- **Session loops.** Idle with the screen on, about 0.6 cores and 18-24 process starts a second, most of it OneOS's
  own shell loops. Slower after boot: watchdog feeder (2 s -> 15 s while a system_server holds /dev/watchdog),
  UI activator wait (2 -> 10 s), zygote keeper (2 -> 5 s), return-key watcher check (5 -> 15 s), heat cap
  (10 -> 30 s), host net loop (60 -> 120 s), guest app storage loop (10 -> 30 s after 3 min), audio keeper
  (3 -> 10 s after 5 min), session watcher's request poll (1 -> 5 s after 5 min, libtimer scan once a minute).
  The panel keeper is off for this image (One UI's adaptive 24 Hz on a still screen is right; it kicked every
  30 s for nothing); the stereo helper is off where the guest's own libaudioflinger has DualSpkControl (it turned
  the earpiece amplifier back on 55 times a day, an app_process each time); `ONEOS_DIAG=0` skips the three
  rounds of boot diagnostics (about 40 dumpsys each). Logging: `ONEOS_FULL_LOGS=0`, `ONEOS_VERBOSE_BOOT=0`.
- **MMS over mobile data**: OneOS's rule 14999 (table 4242) took the MMS socket, which is explicitly bound to the
  MMS network, onto the default route; the rule now matches only sockets without the explicitly-selected fwmark bit
  (`fwmark 0x0/0x10000`). The MMSC answers 200 OK.

## Key attestation and Play Integrity (round 29, 2026-12-05)

Every Play Integrity verdict failed in the guest, basic included (TIDAL: "You have been blocked" at sign-in), while
the Android 16/17 images pass with genuine certificates. One UI 9's keystore2 is shared with the guest; to attest a
key it asks `sec_key_att_app_id_provider` which app the caller is, through Android 14's
`android.security.keystore.IKeyAttestationApplicationIdProvider`. Android 13's SystemServer registers that name with
the old `android.security.keymaster` interface: keystore2 got "Binder invocation to an incorrect interface" (a
SecurityException, so `keystore_attestation_id.cpp` never drops its cached binder) and "get_aaid returned status
27" for every key. Fixed by:

- `patches/OneOSAaid.java` (in `OneOSEdmStub.dex`): answers the name with the Android 14+ interface and parcel layout
  (packages of the uid, long version codes, raw signing certificates), started by the UI activator as soon as the
  guest system_server exists; registers itself again when another binder holds the name. `ONEOS_A13_AAID=0`: off.
- `patches/a13_aaid_name.py`: the guest's own registration in `services_patched.jar` renamed to
  `sec_key_att_app_id_oneosa13` (same-length dex string, checksum and signature recomputed), so keystore2's first
  live provider in a session is OneOSAaid.

Remote key provisioning (`IRemoteProvisioning`) is not there in the guest either; keystore2 then uses the factory
attestation key.

## Known broken / left as is (2026-12-05)

- Wi-Fi Calling: off and hidden by default (see above; `ONEOS_A13_IWLAN=AP-assisted` for the experimental setup).
- SIM manager missing from Settings > Connections (reachable from search): no CSC carrier configuration in the
  guest (`/optics` off by default, see above).
- RoleService's default-role grant at boot waits 30 s on a PermissionController that does not start yet; boot
  continues after the timeout (one frozen lock screen seen with `/optics` on).
- Camera: native camera API1/NDK clients refused (Java camera2 works); see docs/oneui51-camera/README.md.
- Not in the image: Google Assistant.
