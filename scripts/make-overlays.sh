#!/bin/sh
# Build the framework overlays that guest_prepare.sh bind-mounts over the
# guest image (services_patched.jar etc.), from the GSI image itself.
#
# Only the dex files that contain a patched class are rebuilt; the rest of each
# jar is copied byte for byte from the image.
#
# Usage: scripts/make-overlays.sh <system.img> [outdir]   (default out/overlays)
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
IMG="$1"
OUT="${2:-$ROOT/out/overlays}"
APKTOOL=${APKTOOL:-$(ls "$ROOT"/mysticgsi/tools/apktool/*.jar 2>/dev/null | head -1)}
# aapt2, zipalign, apksigner and android.jar for the checks and static RROs below.
SDK="${ANDROID_HOME:-/opt/android-sdk}"
BT=$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)
AJ=$(ls "$SDK"/platforms/android-*/android.jar | sort -V | tail -1)
DEBUGFS=$(command -v debugfs || echo /usr/sbin/debugfs)
# A file the image has (ColorOS's own jars are not in a Pixel image).
in_image() { "$DEBUGFS" -R "stat $1" "$IMG" 2>&1 | grep -q '^Inode:'; }
[ -f "$IMG" ] || { echo "usage: $0 <system.img> [outdir]" >&2; exit 2; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"
# Absolute: the zip steps below run in their own directories.
OUT=$(cd "$OUT" && pwd)

# vold: the guest's own vold registers "gvld" instead of "vold" (run 44). Up to
# run 43 it took over "vold" and android.system.vold.IVold/default in the shared
# servicemanager; One UI's vold kept running without its names and cannot be
# restarted (init.rc: reboot_on_failure), so only a reboot gave One UI its
# storage back (docs/inplace-return.md). Only the builds pinned below, by
# sha256; done before services.jar, whose patch (patches/guest_own_vold.py)
# goes with it. Offsets are the Pixel 17 (yogi) build's, then ColorOS 17
# CP2A.260605.016's (the Find N6 and Find X9 Ultra images carry the same vold
# and service.incremental.so):
# - vold 0xde12 / 0x104e7 "vold" -> "gvld": the String16
#   VoldNativeService::start() passes to addService (adrp 0x65100 + add
#   0x65104 / adrp 0x79174 + add 0x79178); the other 9 references are
#   async_safe log tags in forked children. 4 bytes: "gvld" has no '/' or '.',
#   so servicemanager wants no VINTF declaration for it.
# - vold 0x64ac8 / 0x78b64 "tbz w19, #0, +0xd4" -> "b +0xd4":
#   VendorVoldNativeService::try_start always takes its "not declared" path
#   (returns OK), so the guest never registers android.system.vold.IVold/
#   default. Not renamed: a VINTF name servicemanager refuses unless the
#   manifest declares it.
# - service.incremental.so 0x64129 / 0x6536c "vold" -> "gvld": both
#   IncrementalService lookups (adr, and adrp + add with String16(s, 4)); the
#   guest system_server loads it (run 43: incfs v2).
# Function addresses from each binary's .gnu_debugdata symbols; segments: file
# offset == vaddr in all four files. The crashrecovery APEX is pinned too: its
# RescueParty is the guest's one call left that reaches One UI's "vold"
# (RecoverySystem.rebootPromptAndWipeUserData), and only while RescueParty is
# on (AOSP's isDisabled() in both builds), which guest_start.sh checks. On
# ColorOS, OPPO's OplusStorageManagerFeature looks up "vold" too
# (oplus-services.jar, guest_own_vold.py --oplus below). Other images are not
# patched and their guest vold keeps "vold" (no return without a reboot).
# "gvld" falls to service_contexts' catch-all default_android_service, which
# only a permissive session may add and find.
rm -f "$OUT/vold_patched" "$OUT/service.incremental_patched.so"
"$DEBUGFS" -R "dump /system/bin/vold $WORK/vold" "$IMG" 2>/dev/null
"$DEBUGFS" -R "dump /system/lib64/service.incremental.so $WORK/service.incremental.so" "$IMG" 2>/dev/null
"$DEBUGFS" -R "dump /system/apex/com.google.android.crashrecovery.apex $WORK/crashrecovery-google.apex" "$IMG" 2>/dev/null
"$DEBUGFS" -R "dump /system/apex/com.android.crashrecovery.apex $WORK/crashrecovery-aosp.apex" "$IMG" 2>/dev/null
"$DEBUGFS" -R "dump /system/apex/com.google.android.crashrecovery_compressed.apex $WORK/crashrecovery-google-compressed.apex" "$IMG" 2>/dev/null
"$DEBUGFS" -R "dump /system/apex/com.android.crashrecovery.capex $WORK/crashrecovery-aosp.capex" "$IMG" 2>/dev/null
python3 -I - "$WORK" "$OUT/vold_patched" "$OUT/service.incremental_patched.so" <<'PYEOF'
import hashlib, os, sys
work, vold_out, inc_out = sys.argv[1:4]
# The NULs either side: the whole string, not a suffix of a longer one.
NAME = (b"\0vold\0", b"\0gvld\0")
TRY_START = (bytes.fromhex("b3060036"), bytes.fromhex("35000014"))
BUILDS = [
    ("Pixel 17 (yogi)", {
        "vold": "5ecfb2f67a941129a382a150a865d01ad62898d534dafc102ac1fab832b335b7",
        "service.incremental.so": "3add0c259ba1e76378359d556d792136f96ce75197c99ff9d3d7fe850d8e4a92",
        "crashrecovery-google.apex": "fc82e88e3234efc0db0fff5da07e66005f6530e930671a42ac64788421793947",
    }, [("vold", 0xde11, NAME), ("vold", 0x64ac8, TRY_START), ("service.incremental.so", 0x64128, NAME)]),
    # The Pixel 11 Pro (kodiak) image of the same build: the same vold and
    # service.incremental.so, a crashrecovery APEX packaged differently whose
    # service-crashrecovery.jar decompiles to the same smali as yogi's.
    ("Pixel 17 (kodiak)", {
        "vold": "5ecfb2f67a941129a382a150a865d01ad62898d534dafc102ac1fab832b335b7",
        "service.incremental.so": "3add0c259ba1e76378359d556d792136f96ce75197c99ff9d3d7fe850d8e4a92",
        "crashrecovery-google.apex": "8ae8917117e528bc876f8658633a65ed370b32ac1f8b77180909a94a5d1f87b9",
    }, [("vold", 0xde11, NAME), ("vold", 0x64ac8, TRY_START), ("service.incremental.so", 0x64128, NAME)]),
    # The Pixel 9 Pro XL (komodo) image, CP3A.261005.005: the same code at other
    # offsets. start() takes the string at 0xdbcb (adrp 0x653f0 + add 0x653f4; the
    # other 9 references are umount/remountStorageDirs log tags), try_start's tbz
    # on isDeclared() is at +0x68 (0x64db8), service.incremental.so has both
    # lookups (adr 0xc0f7c, adrp + add 0xc3870 with String16(s, 4)) on the string
    # at 0x64328. Its crashrecovery APEX (compressed) has the same
    # RescueParty.isDisabled() as yogi's.
    ("Pixel 17 (komodo)", {
        "vold": "498c6d86fb7232e1b7d486ac6202672aab60837dd1e665bfc303ba14ff31c16a",
        "service.incremental.so": "b519753a86b5389434b170434913e8216c263de73606dd368d1098b04d583e9c",
        "crashrecovery-google.apex": "4c47853948d58166facca39a6b58d00bf47302e38b6e8a8989c622a0e15c6521",
    }, [("vold", 0xdbca, NAME), ("vold", 0x64db8, TRY_START), ("service.incremental.so", 0x64327, NAME)]),
    ("ColorOS 17 CP2A.260605.016 (Find N6, Find X9 Ultra)", {
        "vold": "3df4d13bb9636cb9833a6ee2027d189c6acfd25b0404058ca130afb164a55896",
        "service.incremental.so": "43ae83091df41f9cd43fa985e7b629e09ba9f581d93336d0efb38dd05de1bab8",
        "crashrecovery-aosp.apex": "a8396ec6bebe9511a701315964314aa8a755bef32d20cf4458293ed319bfdcf1",
    }, [("vold", 0x104e6, NAME), ("vold", 0x78b64, TRY_START), ("service.incremental.so", 0x6536b, NAME)]),
    # The Find X9 Ultra IN (global) build of the same release: its vold is
    # the CN one laid out 0x2000 later (the same instructions; start() takes
    # the string at 0x7b178, try_start's tbz is at +0x68 as in the CN build),
    # service.incremental.so has the string and both lookups where the CN one
    # has them, and its compressed crashrecovery APEX holds the same
    # service-crashrecovery.jar as Pixel's yogi, byte for byte.
    ("ColorOS 17 CP2A.260605.016 IN (Find X9 Ultra global)", {
        "vold": "7fe53478f0e482e64a680bd12f6ead83f0501d62cab5d6de085bfeec8acecc5f",
        "service.incremental.so": "25979ef93ee4b1a781c16adc783febdba2462563e5a7e69f4ba24d011d4b8427",
        "crashrecovery-google-compressed.apex": "304784481c167b3d196c9ba8ce8d45ea7b59b04b2c061d0b19ed0a4e93574f50",
    }, [("vold", 0x104e6, NAME), ("vold", 0x7ab64, TRY_START), ("service.incremental.so", 0x6536b, NAME)]),
    # The newer Find X9 Ultra IN OTA (CPH2841IN, security patch 2026-11-01): only vold
    # changed (8 bytes longer; the only "\0vold\0" 4 bytes earlier, try_start's tbz on
    # isDeclared() at the same offset with the same code around it);
    # service.incremental.so and the crashrecovery APEX are the older build's, byte for byte.
    ("ColorOS 17 CP2A.260605.016 IN (Find X9 Ultra global, 2026-11-01)", {
        "vold": "41a7e561a3d0e4a52954aa843d8592dfc6c4aa847c5decdd5fff13386cea0660",
        "service.incremental.so": "25979ef93ee4b1a781c16adc783febdba2462563e5a7e69f4ba24d011d4b8427",
        "crashrecovery-google-compressed.apex": "304784481c167b3d196c9ba8ce8d45ea7b59b04b2c061d0b19ed0a4e93574f50",
    }, [("vold", 0x104e2, NAME), ("vold", 0x7ab64, TRY_START), ("service.incremental.so", 0x6536b, NAME)]),
    # OxygenOS 17 for the OnePlus Pad 4 (OPD2514, OP657AL1, CP2A.260605.016, 2026-10-22; 0.5.41 tablets):
    # vold has the Find X9 Ultra IN layout (the only "\0vold\0" at 0x104e6, try_start's tbz w19, #0, +0xd4
    # at 0x7ab64, each the binary's only one); service.incremental.so and the compressed crashrecovery APEX
    # are that build's, byte for byte.
    ("OxygenOS 17 CP2A.260605.016 (OnePlus Pad 4)", {
        "vold": "092559c64563dff054aee3dbdef02cef34b08694e3af792229f25b0c90ef551b",
        "service.incremental.so": "25979ef93ee4b1a781c16adc783febdba2462563e5a7e69f4ba24d011d4b8427",
        "crashrecovery-google-compressed.apex": "304784481c167b3d196c9ba8ce8d45ea7b59b04b2c061d0b19ed0a4e93574f50",
    }, [("vold", 0x104e6, NAME), ("vold", 0x7ab64, TRY_START), ("service.incremental.so", 0x6536b, NAME)]),
    # Project Infinity-X 4.1 for the Find X9 Ultra (lighthouse, CP2A.260605.016),
    # built from source: its own layout. start() takes the string at 0xe164
    # (adrp 0xe000 + add 0x164), try_start's tbz w19 is at 0x64d8c (+0xd4, as
    # above), service.incremental.so has the string at 0x646c1 with both
    # lookups (adr at 0xc051c, adrp + add at 0xc2a7c). Its compressed
    # crashrecovery APEX (.capex) holds the same service-crashrecovery.jar as
    # Pixel's yogi, byte for byte.
    ("Infinity-X 4.1 CP2A.260605.016 (Find X9 Ultra)", {
        "vold": "7bc11b794ac19af6a2e1e7dc2bcf9baad3f3a673079f574b90132469a303c613",
        "service.incremental.so": "c964e27681a3632a7f83acb1698acffa572b3ece773690bc64444dff7bfaf7a7",
        "crashrecovery-aosp.capex": "1c4fa1a8417b233765db1621f3911b66de230049c39b248f116c3d18a8920ca6",
    }, [("vold", 0xe163, NAME), ("vold", 0x64d8c, TRY_START), ("service.incremental.so", 0x646c0, NAME)]),
    # LineageOS 24.0 (OnePlus 15 infiniti nightly 2026-11-11, CP2A.260605.016),
    # built from source: start() takes "vold" at 0xdf7c (adrp 0xd000 + add 0xf7c at
    # 0x650bc, then String16 and a new VoldNativeService; the binary's only
    # "\0vold\0", the other references are log tags), try_start's tbz w19, #0,
    # +0xd4 is at 0x64aa4 right after the isDeclared() call through the service
    # manager, and service.incremental.so has the string at 0x64481 with its two
    # lookups (adr at 0xbc51c, adrp + add at 0xbea7c). Its compressed crashrecovery
    # APEX (com.android.crashrecovery.capex) has AOSP's RescueParty.isDisabled
    # (persist.sys.disable_rescue, persist.sys.enable_rescue).
    ("LineageOS 24.0 CP2A.260605.016 (infiniti)", {
        "vold": "36191041f9c1bd3e853ed08091dc0bd742f7e1aa0e3a8044a267c18a0f714306",
        "service.incremental.so": "308015cd20592c7bce245a816fb13e045336ef659c326b3107a3bc86c40328ff",
        "crashrecovery-aosp.capex": "cc082be9ba96bcf361c11f7e6d6f23cf2e2abff7f118c855c0f0590e6fdee6b6",
    }, [("vold", 0xdf7b, NAME), ("vold", 0x64aa4, TRY_START), ("service.incremental.so", 0x64480, NAME)]),
    # HyperOS OS4.0 (Xiaomi lhasa, 2026-10): start() takes "vold" at 0xf3fd
    # (adrp 0xf000 + add 0x3fd at 0x6e8f4, the binary's only "\0vold\0"),
    # try_start's tbz w19, #0, +0xd4 is at 0x6e2d4, and service.incremental.so
    # has the string at 0x64746 with its two lookups (adr at 0xc0794, adrp + add
    # at 0xc2e28). Its crashrecovery APEX (com.android.crashrecovery.capex) has
    # AOSP's RescueParty.isDisabled (persist.sys.disable_rescue), and the wipe
    # behind it. The seventh HyperOS run's guest vold took "vold", and the
    # return could only reboot ("vold is not registered").
    ("HyperOS OS4.0 (lhasa)", {
        "vold": "06c00894fa5ce1bb1c6bc7821ef60ae18907ed9d9a213d37987cdfe633c798f7",
        "service.incremental.so": "e7da297ddedc625df330317c2321b5a2fd25f4dd2535f9c65a1490b5b8d6687d",
        "crashrecovery-aosp.capex": "d31bc1ccbb9bd60d2c78f0bd045cbb194838f936aafe2b551ab5d8344c9f2cd8",
    }, [("vold", 0xf3fc, NAME), ("vold", 0x6e2d4, TRY_START), ("service.incremental.so", 0x64745, NAME)]),
    # HyperOS OS4.0.5.0 Global (hongkong, XFRMIXM, 11-19): VoldNativeService::start() takes "vold" at 0x385b1
    # (adrp 0x38000 + add 0x5b1 at 0xa8cd8, then String16; the binary's only "\0vold\0", its other references
    # are log tags around 0xf3200); VendorVoldNativeService::try_start's tbz w19, #0 at 0xa86c8 right after
    # isDeclared("android.system.vold.IVold/default", adr 0x41644) through the service manager's vtable.
    # service.incremental.so has the string at 0x649af (BinderIncrementalService::start's adr, and
    # RealServiceManager::getVoldService's adrp + add). Its compressed crashrecovery APEX has AOSP's
    # RescueParty.isDisabled (persist.sys.enable_rescue, the DeviceConfig flag, eng/userdebug). Without it every
    # return from this image rebooted (A36 test 11-19: "vold is not registered now").
    ("HyperOS OS4.0.5.0 Global (hongkong)", {
        "vold": "5104274bd3e152bceaaf0a2fdf50fff5a9d3c81f47d5bfec8fd3313b0a166887",
        "service.incremental.so": "3b541bd10d4d7553fe31f28de309e3d2566ab1095113abd95ebbfa9cddb02667",
        "crashrecovery-google-compressed.apex": "925502907d50a3e37fec22a9219b3b6633a4712ab815c2ef0bbe04d8e67714b4",
    }, [("vold", 0x385b0, NAME), ("vold", 0xa86c8, TRY_START), ("service.incremental.so", 0x649ae, NAME)]),
    # Nothing OS 5.0 (Metroid, AQ3A.250924.001): start() takes "vold" at 0xe1e8
    # (adrp 0xe000 + add 0x1e8 at 0x64d38, then String16 and a new
    # VoldNativeService; the binary's only "\0vold\0", whose other 9 references
    # are __android_log_print tags around 0xa56c0, as on the Pixel builds).
    # try_start's tbz w19, #0, +0xd4 is at 0x64728, right after the
    # isDeclared("android.system.vold.IVold/default", the string at 0x14316)
    # call through the service manager's vtable +0x48; patched it always takes
    # the not-declared path, which logs and returns 0 without registering the
    # AIDL instance. service.incremental.so has the string at 0x64411 with its
    # two lookups (adr at 0xc005c, adrp + add at 0xc2714). Its compressed
    # crashrecovery APEX holds AOSP's RescueParty.isDisabled -- the same four
    # tests in the same order (persist.sys.enable_rescue,
    # persist.device_config.configuration.disable_rescue_party, eng/userdebug,
    # persist.sys.disable_rescue) -- so guest_start.sh's property check holds.
    ("Nothing OS 5.0 AQ3A.250924.001 (Metroid)", {
        "vold": "536cc0b286923afbb6be2aad9457b8420dbd93e78bfe14fcfdbfef06f6901148",
        "service.incremental.so": "7509ea1a751e70400057bf1afd79876b2630ad0fd1ee2e993ff06a8f1528ca74",
        "crashrecovery-google-compressed.apex": "e2661820811896284537a044664dee933e5fd62a879efe02b5104d1388f43816",
    }, [("vold", 0xe1e7, NAME), ("vold", 0x64728, TRY_START), ("service.incremental.so", 0x64410, NAME)]),
    # Nothing OS 5.0 (Asteroids, the Phone (3a), CQ2A.260522.002-CP2A.260605.016, 2611061007): start() takes
    # "vold" at 0xe1a8 (adrp 0xe000 + add 0x1a8 at 0x64d38, then String16; the binary's only "\0vold\0", its
    # other references log tags around 0xa5980); try_start's tbz w19, #0, +0xd4 at 0x64728 right after
    # isDeclared through the service manager's vtable +0x48, as in Metroid. service.incremental.so and the
    # compressed crashrecovery APEX are Metroid's, byte for byte.
    ("Nothing OS 5.0 (Asteroids)", {
        "vold": "a534a45830cc7d4794f4ee5e0f059c08f4a677f02b7e57e47986e47202ef46fd",
        "service.incremental.so": "7509ea1a751e70400057bf1afd79876b2630ad0fd1ee2e993ff06a8f1528ca74",
        "crashrecovery-google-compressed.apex": "e2661820811896284537a044664dee933e5fd62a879efe02b5104d1388f43816",
    }, [("vold", 0xe1a7, NAME), ("vold", 0x64728, TRY_START), ("service.incremental.so", 0x64410, NAME)]),
    # vivo OriginOS 17 (X500 Pro Max, MediaTek, CP2A.260605.016): start() takes
    # "vold" at 0x10e24 (adrp 0x10000 + add 0xe24 at 0x83a1c, the binary's only
    # "\0vold\0"); try_start's tbz w19, #0, +0xd4 on the isDeclared() result is at
    # 0x83384 (+0x74 into try_start, 0x83310). service.incremental.so has the
    # string at 0x6578e with its two lookups. Its compressed crashrecovery APEX
    # holds Pixel yogi's service-crashrecovery.jar (AOSP RescueParty.isDisabled).
    # Not optional here: vivo's IVold interleaves vendor methods (26 getDuInfo, 27
    # rmFile...), so any guest IVold call reaching One UI's "vold" would run
    # another method on the phone's storage daemon.
    ("vivo OriginOS 17 CP2A.260605.016 (X500 Pro Max)", {
        "vold": "da6af9f4b1152c9ca3b66df5d75ac7a94d4c386d6ce6c991a0151e50e02db4ed",
        "service.incremental.so": "649cb1e9dd6db10f09a038600fe5818f5542f32f0d0350c43c9404b8ffbbc66d",
        "crashrecovery-google-compressed.apex": "f6750712189d56e68dacdb092c418acb092176ed7e33bef4d37d72a15b4970c2",
    }, [("vold", 0x10e23, NAME), ("vold", 0x83384, TRY_START), ("service.incremental.so", 0x6578d, NAME)]),
    # vivo OriginOS 6 CN (PD2609MA, k6993v1_64, MediaTek, 2026-09-01): start()
    # takes "vold" at 0x10e40 (adrp 0x10000 + add 0xe40 at 0x83a1c, the binary's
    # only "\0vold\0"; its 25 other references are log tags: async_safe_format_log
    # in umountStorageDirs, the exFat/Ntfs check and mount logs). try_start
    # (0x83310) has its tbz w19, #0, +0xd4 on the isDeclared() result at 0x83384,
    # as in the global build. service.incremental.so is the global build's, byte
    # for byte. Its uncompressed com.android.crashrecovery.apex has AOSP's
    # RescueParty.isDisabled (the same four tests in the same order), checked by
    # all four observer entry points before executeFactoryReset.
    ("vivo OriginOS 6 CN (PD2609MA, k6993v1_64)", {
        "vold": "db7106d6ff3f45d7b4b2cbb411d6b35233d268b18c9dc971c9bd4166f0836d0b",
        "service.incremental.so": "649cb1e9dd6db10f09a038600fe5818f5542f32f0d0350c43c9404b8ffbbc66d",
        "crashrecovery-aosp.apex": "5bad89011c1d327d211cbe450d28887515c94c16ed1db574f13b050bd7e79333",
    }, [("vold", 0x10e3f, NAME), ("vold", 0x83384, TRY_START), ("service.incremental.so", 0x6578d, NAME)]),
    # OnePlus OxygenOS 16 (CPH2745 16.0.10.601, Android 16): start() takes "vold" at
    # 0xfd4a (adrp 0xf000 + add 0xd4a at 0x75f78, then String16 and a new
    # VoldNativeService; the binary's only "\0vold\0", its other 9 references are
    # log tags around 0xb9734). try_start's tbz w19, #0, +0xd4 is at 0x758e4, right
    # after isDeclared("android.system.vold.IVold/default", adr 0x17f83) through the
    # service manager's vtable +0x48. service.incremental.so has the string at
    # 0x4f883 with its two lookups (adr at 0x98fb8 in BinderIncrementalService::start,
    # adrp + add at 0x9b6a4 with String16(s, 4)). Its crashrecovery APEX
    # (com.android.crashrecovery.apex, erofs) has AOSP's RescueParty.isDisabled
    # (persist.sys.enable_rescue, the DeviceConfig flag, eng/userdebug,
    # persist.sys.disable_rescue). 0.4.67: without it every OxygenOS return rebooted
    # ("vold is not registered", S22 Ultra 96977dcc, A34 deb8690c).
    ("OnePlus OxygenOS 16 BP2A (CPH2745)", {
        "vold": "cd18c5313787c3bd5f182c7bcfb6982d4b23f5629a1c95be41cef2c156d7ebc1",
        "service.incremental.so": "e24c296c9148f71faa35267e535e65d9ed527206e25d929d371eb400cc8f2279",
        "crashrecovery-aosp.apex": "626a82dda7c6cc0dfc7ee26397466b75a3d5d12bdaf0a1cd8d9c521c6142c548",
    }, [("vold", 0xfd49, NAME), ("vold", 0x758e4, TRY_START), ("service.incremental.so", 0x4f882, NAME)]),
    # One UI 9.5 (Galaxy S26 Ultra S948BXXU6ZZKN, 0.5.33): VoldNativeService::start() takes "vold" at 0x12f07
    # (adrp 0x12000 + add 0xf07 at 0xa3fe0, then String16 and operator new; the binary's only "\0vold\0"; its
    # other references: a log tag at 0xe5cfc and Samsung's process dump at 0xa17ec, which strstr()s cmdlines for
    # "vold", zygote64, zygote and android.process.media to dump their stacks: the guest vold then skips its own).
    # try_start's tbz w19, #0, +0xd4 is at 0xa313c, right after isDeclared("android.system.vold.IVold/default",
    # adr 0x1f084 at 0xa30f0) through the service manager's vtable +0x48. service.incremental.so has the string
    # at 0x665b5 with its two lookups (adr at 0xc419c, adrp + add at 0xc66dc with String16(s, 4)). Its compressed
    # crashrecovery APEX has AOSP's RescueParty.isDisabled (persist.sys.enable_rescue, the DeviceConfig flag,
    # eng/userdebug, persist.sys.disable_rescue), so guest_start.sh's property check holds. Without it every
    # One UI 9.5 return rebooted ("vold is not registered now", 13 reports 0.5.27-0.5.32: S25, S25 Ultra, S26 FE,
    # S23, A17, A17 5G).
    ("One UI 9.5 S948BXXU6ZZKN (Galaxy S26 Ultra)", {
        "vold": "aceec3a938ef2a0445fea8e802d2b19c5aa9f43812fc5c4ada79cc177449dd54",
        "service.incremental.so": "9f095536c0f612ce6bdaa70cb3cffd418f59e8f010f581496f65e9d47342dd15",
        "crashrecovery-google-compressed.apex": "42f37d0571bf61cdd2f6e3ce50f24d245db1f59f57b135223549c21944818a5d",
    }, [("vold", 0x12f06, NAME), ("vold", 0xa313c, TRY_START), ("service.incremental.so", 0x665b4, NAME)]),
    # PixelOS 17.0 (onyx, Redmi Turbo 4 Pro / POCO F7, CP2A.260605.016, PixelOS_onyx-17.0-20261115-0723, 0.5.35):
    # VoldNativeService::start() takes "vold" at 0xe00c (adrp 0xe000 + add 0xc at 0x63a60, then String16 and
    # operator new; the binary's only "\0vold\0", its other references are log tags around 0xa1154). try_start's
    # tbz w19, #0, +0xd4 is at 0x6345c, right after isDeclared("android.system.vold.IVold/default", adr 0x13b97 at
    # 0x63410) through the service manager's vtable +0x48. service.incremental.so has the string at 0x64541 with
    # its two lookups (adr at 0xbfe50, adrp + add at 0xc23c0 with String16(s, 4)). Its crashrecovery capex has
    # AOSP's RescueParty.isDisabled (persist.sys.enable_rescue, the DeviceConfig flag, eng/userdebug,
    # persist.sys.disable_rescue).
    ("PixelOS 17.0 CP2A.260605.016 (onyx)", {
        "vold": "e125cb942dcd8075aeaa8fa4b1a93eba9b2883291be1577ea82aa46263278028",
        "service.incremental.so": "65f64a5a2acceac6599c17f0c411d240df471ccb35671767db2bc6c77973c01e",
        "crashrecovery-aosp.capex": "9c91e1be46fc23edd010f94f306e1b337dad6bc525a967c9c7ccc2aa2a75acd2",
    }, [("vold", 0xe00b, NAME), ("vold", 0x6345c, TRY_START), ("service.incremental.so", 0x64540, NAME)]),
    # Evolution X 12.4 (garnet, Redmi Note 13 Pro 5G, CP2A.260605.016, EvolutionX-17.0-20261117-garnet-12.4): the
    # binary's only "\0vold\0" at 0xe1af; try_start's tbz w19, #0, +0xd4 at 0x6262c, right after isDeclared(
    # "android.system.vold.IVold/default", adr 0x13ceb at 0x625e0) through the service manager's vtable +0x48 and
    # mov w19, w0, as in PixelOS. service.incremental.so has the string at 0x64541 (as PixelOS's). Its crashrecovery
    # capex is AOSP's com.android.crashrecovery.
    ("Evolution X 12.4 CP2A.260605.016 (garnet)", {
        "vold": "ace3c3036070caa0b0c1000e60edafd7cb7b1805eb47240ec33fc3efa4cb98a4",
        "service.incremental.so": "518bbff8bc26c46fefbe82ef1884804ca8d74e03ef379a19829037b8841b3099",
        "crashrecovery-aosp.capex": "cbc4c43512e71b213aaa37538988445c867fa811beaa4cbf313f020e5e049e76",
    }, [("vold", 0xe1af, NAME), ("vold", 0x6262c, TRY_START), ("service.incremental.so", 0x64540, NAME)]),
    # One UI 5.1 S911BXXS3AWIF (Android 13, oneos-oneui51 fork; docs/oneui51-image.md). The binary's only
    # "\0vold\0" (0x1e77d) has 81 references: log tags, and Samsung's Process::getProcessIdx, which finds vold
    # itself by strstr(cmdline, "vold") (0x65a30) and must keep doing so. So the string is not renamed: only
    # BinderService<VoldNativeService>::publish (adrp 0x679e8 + add 0x679f0, String16(const char*) at
    # 0x679f8) is pointed at a "gvld" of its own, the last four bytes of the log-only "!@BOOT: vold
    # unlockUserKey FAILED" (0x21df2, one reference, __android_log_buf_print, no format arguments; it now
    # logs "...FAgvld"). Android 13's vold has no VendorVoldNativeService (no android.system.vold.IVold).
    # service.incremental.so's only "\0vold\0" (0x58a1d) has two references, both the IncrementalService
    # lookups (String16 at 0x952e0, String16(s, 4) at 0x977fc). RescueParty is in services.jar on Android 13
    # (guest_own_vold.py drops its rebootPromptAndWipeUserData): no crashrecovery APEX to pin.
    ("One UI 5.1 S911BXXS3AWIF (Android 13)", {
        "vold": "1f31dd7379b17fa11b9e9c77fbb7aff59486d0f633f4e903740762a440507773",
        "service.incremental.so": "68eb08c1c2f027342ff89f75da96c076d0844f6305a7ac91c61983e9f2eb7976",
    }, [("vold", 0x21e0f, (b"ILED\0", b"gvld\0")),
        ("vold", 0x679e8, (bytes.fromhex("a1fdfff0"), bytes.fromhex("c1fdffd0"))),
        ("vold", 0x679f0, (bytes.fromhex("21f41d91"), bytes.fromhex("213c3891"))),
        ("service.incremental.so", 0x58a1c, NAME)]),
]
def read(name):
    p = os.path.join(work, name)
    return bytearray(open(p, "rb").read()) if os.path.isfile(p) else bytearray()
def sha(d):
    return hashlib.sha256(d).hexdigest()
data = {n: read(n) for n in ("vold", "service.incremental.so", "crashrecovery-google.apex", "crashrecovery-aosp.apex", "crashrecovery-google-compressed.apex", "crashrecovery-aosp.capex")}
build = next((b for b in BUILDS if all(sha(data[n]) == want for n, want in b[1].items())), None)
if build is None:
    have = ", ".join("%s %s" % (n, sha(d)[:12] if d else "missing") for n, d in data.items())
    print("vold: not a build this was written against (%s): not patched, the guest vold keeps the name vold" % have)
    sys.exit(0)
for name, off, (old, new) in build[2]:
    d = data[name]
    if d[off:off + len(old)] != old:
        sys.exit("%s: unexpected bytes at %#x, not patching" % (name, off))
    d[off:off + len(old)] = new
open(vold_out, "wb").write(data["vold"])
open(inc_out, "wb").write(data["service.incremental.so"])
print("built %s for %s (registers gvld, not android.system.vold.IVold/default)" % (vold_out, build[0]))
print("built %s (looks up gvld)" % inc_out)
PYEOF
VOLD_GVLD=0
if [ -f "$OUT/vold_patched" ]; then
    chmod 755 "$OUT/vold_patched"
    chmod 644 "$OUT/service.incremental_patched.so"
    VOLD_GVLD=1
fi

# oneos-oneui51 fork: an Android 13 image (One UI 5.1, SDK 33) on a One UI 9 phone takes the Android 13
# forms of the guards below (A13=1; docs/oneui51-image.md). Its binder clients also need the One UI 9
# numbering of servicemanager and a guard for every other interface One UI renumbered (framework.jar and
# libbinder.so, below).
IMAGE_SDK=$("$DEBUGFS" -R "cat /system/build.prop" "$IMG" 2>/dev/null | sed -n 's/^ro.build.version.sdk=//p' | head -n 1)
A13=0
[ "$IMAGE_SDK" = 33 ] && A13=1 && echo "Android 13 image (SDK 33): Android 13 guards, binder ABI bridge for a One UI 9 host"

# services.jar: LocalDisplayAdapter falls back to the active mode when
# SurfaceFlinger has no desired mode specs (see patches/display_mode_specs.py).
"$DEBUGFS" -R "dump /system/framework/services.jar $WORK/services.jar" "$IMG" 2>/dev/null
java -jar "$APKTOOL" d -q -f -r -o "$WORK/services" "$WORK/services.jar"
DISPLAY_DIR=""
if [ "$A13" = 1 ]; then
    # Android 13's LocalDisplayAdapter has no "desired mode specs" path (the guest's own Android 13
    # SurfaceFlinger answers it); nothing to patch.
    grep -rlq "Desired display mode specs from SurfaceFlinger are null" "$WORK/services" &&
        { echo "an Android 13 services.jar with Android 15's display mode specs path: unexpected build" >&2; exit 1; }
    echo "display mode specs: not in Android 13, left alone"
else
SMALI=$(grep -rl "Desired display mode specs from SurfaceFlinger are null" "$WORK/services" | head -1)
[ -n "$SMALI" ] || { echo "LocalDisplayAdapter not found in services.jar" >&2; exit 1; }
python3 -I "$ROOT/switcher/patches/display_mode_specs.py" "$SMALI"
DISPLAY_DIR="$(basename "$(dirname "$(dirname "$(dirname "$(dirname "$(dirname "$SMALI")")")")")")"
fi
# And never let the guest send user-key calls to the host's vold
# (patches/guest_no_vold_keys.py).
KEY_DIRS=$(python3 -I "$ROOT/switcher/patches/guest_no_vold_keys.py" "$WORK/services")
# Skip the host vendor's APEX system services (patches/skip_host_apex_services.py).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/skip_host_apex_services.py" "$WORK/services")"
# Never let the guest reboot or shut down the shared phone (patches/guest_power_guards.py).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_power_guards.py" "$WORK/services")"
# Never let the guest delete or rewrite the phone's data through the shared
# installd, vold or keystore2 (patches/guest_storage_guards.py).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_storage_guards.py" "$WORK/services")"
# oneos-oneui51 0.2.1: but "Clear data"/"Clear cache" should still work for the guest's OWN data. The
# guard above drops the host-installd call; Installer.clearAppData instead records a request that the host
# clear keeper (oneos_switch.sh) carries out on the staged tree (patches/guest_clear_data.py, helper
# OneOSGuestClear). After the guard; a no-op on a tree without Installer.clearAppData.
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_clear_data.py" "$WORK/services" "$ROOT/switcher/patches/OneOSGuestClear.smali")"
# Send installd calls with One UI's transaction codes, block the rest
# (patches/guest_installd_abi.py, table from scripts/host-installd-table.sh).
# The host is the One UI of the image's Android version (0.4.66): One UI 9 (Android 17)
# for SDK 37 images, One UI 8.5 (Android 16, host_installd_a16.txt from the A07/A17/A15
# probes; One UI 8.0's differs only in slot 33, createOatDir, which the proxy blocks
# under 8.5's table, and lacks Samsung's 74-78) for SDK 36 ones.
# An Android 13 image runs on a One UI 9 phone (this fork): One UI 9's table, codes read at runtime.
case "$IMAGE_SDK" in
    37|33) HOST_INSTALLD="$ROOT/switcher/patches/host_installd.txt" ;;
    36) HOST_INSTALLD="$ROOT/switcher/patches/host_installd_a16.txt" ;;
    *) echo "image SDK ${IMAGE_SDK:-unknown}: no host installd table for it" >&2; exit 1 ;;
esac
echo "installd: the image is SDK $IMAGE_SDK, host table $(basename "$HOST_INSTALLD")"
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_installd_abi.py" "$WORK/services" "$HOST_INSTALLD")"
# KnoxGuard 3.0 is never started in a One UI guest (patches/samsung_no_knoxguard30.py): it cannot
# reach the phone's KnoxGuard TA and locked the guest's screen asking for data to report to
# Samsung (A36 runs 9, 10). The old KnoxGuard service stays off through MysticGSI's
# knoxguard_utils_patch (gsi-patches/37/oneui).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/samsung_no_knoxguard30.py" "$WORK/services")"
# netd's Samsung extension with One UI's codes (patches/guest_oemnetd_abi.py, host_oemnetd.txt from
# One UI 9.0): One UI 9.5 numbers IOemNetd differently, and netd is One UI's (A36 run 8). Images
# without IOemNetd (not Samsung's framework) are left alone.
# 0.5.28: the code each IOemNetd call is sent with is chosen on the phone from these tables by its One UI
# (OneOSOemNetdCodes), and installd's from the phone's own table (OneOSInstalldCodes), so a set works on
# One UI 9.0 and 9.5 phones (an S26 updated to One UI 9.5 renumbered both).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_oemnetd_abi.py" "$WORK/services" "90000=$ROOT/switcher/patches/host_oemnetd.txt" "90500=$ROOT/switcher/patches/host_oemnetd_95.txt")"
# No kernel crash from the guest's watchdog (patches/guest_no_sysrq_crash.py).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_no_sysrq_crash.py" "$WORK/services")"
# The guest never touches the phone's weaver slots, where One UI's lock
# protectors live (patches/guest_no_weaver.py).
if [ "$A13" = 1 ]; then
    KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_no_weaver_a13.py" "$WORK/services")"
else
    KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_no_weaver.py" "$WORK/services")"
fi
# Nor removes templates from the phone's fingerprint and face sensors, where
# One UI's enrolments live (patches/guest_no_biometric_cleanup.py).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_no_biometric_cleanup.py" "$WORK/services")"
# And no removal either: "Delete" on a fingerprint or face in the guest's Settings would remove the template of the
# sensor's user 0, One UI's (patches/guest_no_biometric_remove.py; with ONEOS_GUEST_FP_OWN guest_fp_own_cleanup.py
# lets the guest delete its own, under the throwaway user). oneos-oneui51: it was not wired here.
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_no_biometric_remove.py" "$WORK/services")"
# The phone's gatekeeper (screen lock), FRP partition and apexd stay One UI's;
# guest apps get app ids from 15000 (no keystore namespace shared with One UI's
# apps) and the guest makes no users or profiles (their per-user keys share
# aliases with One UI's). patches/guest_no_gatekeeper.py, guest_pdb_readonly.py,
# guest_no_apex_installs.py, guest_app_id_offset.py, guest_no_new_users.py; the KernelSU
# manager keeps One UI's app id (guest_ksu_manager_appid.py, 0.4.39).
# 0.4.63: the PDB start task survives a failed FRP deactivation (guest_pdb_init_survives.py).
# 0.5.00: with One UI's FRP active a guest PDB write fails as an I/O error instead of
# killing system_server's main thread (A34 ColorOS 17, 0514e9ea; guest_pdb_frp_writes_fail.py).
# A synthetic password Keystore refuses does not stop the guest (S26 Ultra LineageOS b5edb256; guest_sp_migration_tolerant.py).
# Android 13: the persistent data block service gets /dev/null for its block (guest_pdb_devnull_a13.py)
# in place of Android 15+'s three PDB guards, whose anchors it does not have.
GUARDS="guest_no_gatekeeper guest_pdb_readonly guest_pdb_frp_writes_fail guest_sp_migration_tolerant guest_pdb_init_survives guest_no_apex_installs guest_app_id_offset guest_ksu_manager_appid guest_no_new_users"
# And its package manager lists the guest's own /apex instead of asking One UI's apexd (guest_apex_flattened_a13.py).
# And an INetd call One UI 9's netd no longer implements is ignored, not fatal (guest_netd_unsupported_a13.py).
# One UI 9's DnsResolver is initialized (IDnsResolverUnstable) before the guest's ConnectivityService (guest_dns_resolver_init_a13.py).
[ "$A13" = 1 ] && GUARDS="guest_no_gatekeeper guest_pdb_devnull_a13 guest_pdb_writes_noop_a13 guest_sp_migration_tolerant guest_no_apex_installs guest_apex_flattened_a13 guest_netd_unsupported_a13 guest_dns_resolver_init_a13 guest_app_id_offset guest_ksu_manager_appid guest_no_new_users"
for g in $GUARDS; do
    NEW=$(python3 -I "$ROOT/switcher/patches/$g.py" "$WORK/services")
    KEY_DIRS="$KEY_DIRS $NEW"
done
# The guest's own screen lock: a PIN, pattern or password kept in the guest's own
# /data/system and checked there, without the phone's gatekeeper, weaver or keystore
# (patches/guest_local_lock.py, helper OneOSGuestLock). It goes in front of
# guest_no_gatekeeper's guard, so it runs after that loop; a framework of another
# shape is left as it is (no guest lock there, as before).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_local_lock.py" "$WORK/services")"
# Android 13 (oneos-oneui51): the same lock with Android 13's verify answers (fromError, fromTimeout(ms));
# guest_local_lock.py leaves Android 13 alone (patches/guest_local_lock_a13.py).
[ "$A13" = 1 ] && KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_local_lock_a13.py" "$WORK/services")"
# The guest's own fingerprint under a throwaway secure user (uid 90), enrolled with the guest PIN and
# wiped on return; needs guest_local_lock's hooks (runs right after it), flag-gated by ONEOS_GUEST_FP_OWN,
# a no-op without the flag (patches/guest_fp_own.py, helper OneOSGuestFp).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_fp_own.py" "$WORK/services")"
# Its cleanup and removal for the guest's own templates (patches/guest_fp_own_cleanup.py; after the two guards).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_fp_own_cleanup.py" "$WORK/services")"
# oneos-oneui51: the guest's own FACE under the same throwaway user 90 (patches/guest_face_own.py; after guest_fp_own.py,
# reuses its OneOSGuestFp uid-90 HAT and mapUser). Remaps the AIDL IFace createSession user 0 -> 90; a no-op without
# guest_fp_own / a FaceStartUserClient. Then removal for the guest's own face (patches/guest_face_own_cleanup.py; after
# guest_no_biometric_remove and guest_face_own, and only when the face session is actually remapped).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_face_own.py" "$WORK/services")"
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_face_own_cleanup.py" "$WORK/services")"
# The guest's own idmap2d instead of One UI's (patches/guest_own_idmap.py).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_own_idmap.py" "$WORK/services")"
# A WebView zygote that cannot start is logged, not fatal (S24 Ultra, Find X9
# Ultra IN, session 77e7789e: system_server died 60 s into boot;
# patches/guest_webview_zygote_safe.py).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_webview_zygote_safe.py" "$WORK/services")"
# A native-only service fails to start instead of waiting on One UI's
# zygote_next (S25 Ultra, Pixel 9 Pro XL, app 0.4.25: Chrome's renderer held
# every process start of the session; patches/guest_no_native_services.py).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_no_native_services.py" "$WORK/services")"
# Samsung's VoLTE app (com.sec.imsservice) keeps android.uid.system in the guest,
# but only from the staged read-only path /system_ext/priv-app/OneOSSecIms
# (guest_prepare.sh, ONEOS_GUEST_SEC_IMS=1): verifySignatures admits that one
# package there despite its Samsung platform signature, and nothing else
# (patches/guest_sec_ims_signature.py, docs/samsung-ims-in-guest.md). Always
# applied; dormant unless such a package is staged at that path.
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_sec_ims_signature.py" "$WORK/services")"
# The wipe paths never delete the phone's secrets: Secretkeeper, the secure
# element, vold's storage and metadata keys (Infinity-X's duress wipe calls
# them directly; patches/guest_no_wipe_secrets.py). Before guest_own_vold.py.
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_no_wipe_secrets.py" "$WORK/services")"
# The guest's StorageManagerService keeps no handle on the phone's own A/B
# updater (patches/guest_no_update_engine.py). oneos_switch.sh stops
# update_engine for the session, and a build whose StorageManagerService
# constructs an UpdateEngine then dies at boot (Nothing OS 5.0, first run);
# a build that has none is left alone (Pixel).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_no_update_engine.py" "$WORK/services")"
# A Samsung charger's power for the guest's BatteryService (0.5.31; patches/battery_charge_power.py): the
# Galaxy's health HAL reports no maximum charging current or voltage, so no guest showed fast charging.
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/battery_charge_power.py" "$WORK/services" "$ROOT/switcher/patches/OneOSChargePower.smali")"
# The guest's own vold as "gvld", with vold_patched above; no guest call left
# that reaches One UI's "vold" (patches/guest_own_vold.py).
if [ "$VOLD_GVLD" = 1 ]; then
    KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_own_vold.py" "$WORK/services")"
fi
# A sound-trigger HAL that refuses a model (Pixel's Now Playing on Samsung's HAL) is not
# rebooted: the reboot took One UI's audio HAL process and the guest's audio down, again
# and again (patches/guest_soundtrigger_no_reboot.py, 0.4.64).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_soundtrigger_no_reboot.py" "$WORK/services")"
# Pixel's Comfort View as a color matrix, like Night Light (run 43: the switch
# did nothing; patches/comfort_view_bridge.py). Left out, with a warning, on an
# image without ColorDisplayService.setUp, and not run for ColorOS: its
# services.jar has the anchor too, but nothing there writes cv_enabled, so its
# system_server stays as it was.
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/comfort_view_bridge.py" "$WORK/services" "$ROOT/switcher/patches/OneOSComfortView.smali")"
# Window blur stays on when the phone is warm (owner, run 45): only the
# thermal term leaves updateBlurEnabled(); Developer options and battery
# saver still turn it off (patches/guest_blur_no_thermal.py).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_blur_no_thermal.py" "$WORK/services")"
echo "Window blur: not turned off by heat (BlurController.updateBlurEnabled)"
# Qualcomm's display additions make a second built-in panel private, and the
# Z Fold's cover becomes display 0 when it folds: no app could use it
# (patches/qti_builtin_display_public.py; nothing in images without them).
KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/qti_builtin_display_public.py" "$WORK/services")"
# One UI images (set oneui95 r3): Privacy Display binder calls safe without a controller (CoreRune flags off).
if [ "$A13" = 1 ]; then
    # One UI 5.1 has neither Privacy Display nor the ignore_mac_permissions_package flag. Its VaultKeeper
    # would reach One UI's own vault HAL: off unconditionally (patches/guest_vaultkeeper_off_a13.py).
    KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/guest_vaultkeeper_off_a13.py" "$WORK/services")" || exit 1
elif "$DEBUGFS" -R "cat /system/build.prop" "$IMG" 2>/dev/null | grep -q '^ro.build.version.oneui='; then
    KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/oneui_privacy_display_null_safe.py" "$WORK/services")" || exit 1
    KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/oneui_privacy_display_controller_always.py" "$WORK/services")" || exit 1
    # Set r6: VaultKeeperService unsupported when no ISehVaultKeeper HAL is registered (S23 family:
    # DmcService's boot-completed phase waited for it forever, setup wizard stuck, watchdog).
    KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/oneui_vaultkeeper_unreachable.py" "$WORK/services")" || exit 1
    # Set r6: a vendor <signer> stanza emptied by ignore_mac_permissions_package is dropped, not fatal
    # ("Unable to load SELinux MMAC policy" on the A07, S23 and Fold8).
    KEY_DIRS="$KEY_DIRS $(python3 -I "$ROOT/switcher/patches/oneui_mmac_empty_signer.py" "$WORK/services")" || exit 1
fi
# A dex the added OneOS classes push past 65536 method references (the Pixel 9
# Pro XL's classes2: 65568) gets them moved to a dex of their own after the
# last one: one jar, one class loader, so they keep their package access.
# Builds that fit are unchanged.
if ! java -jar "$APKTOOL" b -q -o "$WORK/rebuilt.jar" "$WORK/services" 2> "$WORK/apktool.err"; then
    FULL=$(sed -n 's/.*Could not smali folder: \(smali[_a-z0-9]*\).*/\1/p' "$WORK/apktool.err" | head -1)
    if [ -z "$FULL" ] || ! grep -q 'Unsigned short value out of range' "$WORK/apktool.err" ||
       [ -z "$(cd "$WORK/services/$FULL" && find . -name 'OneOS*.smali')" ]; then
        cat "$WORK/apktool.err" >&2
        exit 1
    fi
    LAST=$(ls -d "$WORK"/services/smali_classes* 2>/dev/null | sed 's/.*smali_classes//' | sort -n | tail -1)
    OWN="smali_classes$((${LAST:-1} + 1))"
    (cd "$WORK/services/$FULL" && find . -name 'OneOS*.smali') | while read -r f; do
        mkdir -p "$WORK/services/$OWN/$(dirname "$f")"
        mv "$WORK/services/$FULL/$f" "$WORK/services/$OWN/$f"
        echo "services.jar: $FULL is past 65536 method references, $f moved to $OWN"
    done
    java -jar "$APKTOOL" b -q -o "$WORK/rebuilt.jar" "$WORK/services"
    KEY_DIRS="$KEY_DIRS $OWN"
fi
cp "$WORK/services.jar" "$OUT/services_patched.jar"
for d in $(printf '%s\n' "$DISPLAY_DIR" $KEY_DIRS | sort -u); do
    DEX="$(echo "$d" | sed 's/^smali_//; s/^smali$/classes/').dex"
    rm -rf "$WORK/dex" && mkdir -p "$WORK/dex"
    unzip -q -o "$WORK/rebuilt.jar" "$DEX" -d "$WORK/dex"
    (cd "$WORK/dex" && zip -q -0 "$OUT/services_patched.jar" "$DEX")
    echo "built $OUT/services_patched.jar (replaced $DEX)"
done
# A dex-container services.jar needs all rebuilt dex files; no class may go missing (scripts/dex-container-fix.py).
python3 -I "$ROOT/scripts/dex-container-fix.py" "$WORK/services.jar" "$WORK/rebuilt.jar" "$OUT/services_patched.jar"




# product/framework/ims-ext-common.jar: QtiImsExtConnector retries a failed
# bind every 60 s instead of every 500 ms (patches/qti_ims_ext_backoff.py).
# Not a guard jar: guest_prepare.sh binds it only when it is there.
if in_image /system/product/framework/ims-ext-common.jar; then
    "$DEBUGFS" -R "dump /system/product/framework/ims-ext-common.jar $WORK/ims-ext-common.jar" "$IMG" 2>/dev/null
    java -jar "$APKTOOL" d -q -f -r -o "$WORK/imsext" "$WORK/ims-ext-common.jar"
    DIRS=$(python3 -I "$ROOT/switcher/patches/qti_ims_ext_backoff.py" "$WORK/imsext")
    java -jar "$APKTOOL" b -q -o "$WORK/imsext-rebuilt.jar" "$WORK/imsext"
    cp "$WORK/ims-ext-common.jar" "$OUT/ims-ext-common_patched.jar"
    for d in $DIRS; do
        DEX="$(echo "$d" | sed 's/^smali_//; s/^smali$/classes/').dex"
        rm -rf "$WORK/idex" && mkdir -p "$WORK/idex"
        unzip -q -o "$WORK/imsext-rebuilt.jar" "$DEX" -d "$WORK/idex"
        (cd "$WORK/idex" && zip -q -0 "$OUT/ims-ext-common_patched.jar" "$DEX")
        echo "built $OUT/ims-ext-common_patched.jar (replaced $DEX)"
    done
else
    rm -f "$OUT/ims-ext-common_patched.jar"
    echo "ims-ext-common.jar: not in the image, nothing to patch"
fi




# Signal bars in any other AOSP-based guest (run 43, Pixel 17): the same missing
# indication as ColorOS's run 34 (both SIMs at level 0 all session; Pixel's
# stacked dual-SIM icon at level 0 even looked like a row of "!"), but no
# OplusSignalSmooth to hook. TeleService's own TelephonyComponentFactory
# injection loads oneos-telephony.jar for the one component
# SignalStrengthController: OneOSTelephonyComponentFactory returns the image's
# controller and starts OneOSSignalPoll on it (patches/OneOSSignalPollAosp.smali,
# GET_SIGNAL_STRENGTH every 20 s with the screen on). The static RRO
# OneOSPhoneInjection.apk (switcher/overlays/phone_injection) names it in
# TeleService's xml/telephony_injection. No Google dex changes: telephony-common.jar
# is on the boot class path and in the boot image. guest_prepare.sh puts the jar
# in a read-only overlay layer on the guest's system_ext and the RRO in its
# /oem/overlay, only on the files oneos-telephony.sha256 names
# (ONEOS_GUEST_SIGNAL_POLL=0 leaves it out). Built only when (a) the image has
# telephony-common.jar and TeleService.apk, (b) is not ColorOS
# (oplus-telephony-common_patched.jar polls there), (c) TeleService's injection
# config is empty, (d) TeleService declares no overlayable resources (an /oem
# overlay may then override any), (e) no RRO in the image overrides that config
# (9 target com.android.phone in the Pixel image, TrebleDroid's among them), and
# (f) patches/aosp_signal_poll_check.py finds every class, member and message
# the jar relies on as expected: there is no ART verifier here, and
# check-dex.py below is not one.
INJ_TC=/system/framework/telephony-common.jar
INJ_TS=/system/priv-app/TeleService/TeleService.apk
INJ_RRO="$ROOT/switcher/overlays/phone_injection"
rm -f "$OUT/oneos-telephony.jar" "$OUT/oneos-telephony.sha256" "$OUT/OneOSPhoneInjection.apk"
INJ_WHY=""
if ! in_image "$INJ_TC" || ! in_image "$INJ_TS"; then
    INJ_WHY="no $INJ_TC or $INJ_TS in the image"
else
    "$DEBUGFS" -R "dump $INJ_TS $WORK/TeleService.apk" "$IMG" 2>/dev/null
    "$DEBUGFS" -R "dump $INJ_TC $WORK/telephony-common.jar" "$IMG" 2>/dev/null
    INJ_XML=$("$BT/aapt2" dump resources "$WORK/TeleService.apk" 2>/dev/null |
        grep -A1 ' xml/telephony_injection$' | sed -n 's/.*(file) \([^ ]*\) type=XML.*/\1/p' | head -1)
    if [ -z "$INJ_XML" ]; then
        INJ_WHY="TeleService.apk has no xml/telephony_injection"
    elif ! "$BT/aapt2" dump xmltree --file "$INJ_XML" "$WORK/TeleService.apk" > "$WORK/inj_xml.txt" 2>/dev/null ||
         ! grep -Eq '^ *A: jar=""( \(Raw: ""\))?$' "$WORK/inj_xml.txt" ||
         ! grep -Eq '^ *A: package=""( \(Raw: ""\))?$' "$WORK/inj_xml.txt"; then
        INJ_WHY="TeleService.apk's $INJ_XML is not empty:$(grep -E '^ *A: (jar|package)=' "$WORK/inj_xml.txt" | tr -s ' \n' ' ')"
    elif [ -n "$("$BT/aapt2" dump overlayable "$WORK/TeleService.apk" 2>/dev/null | head -n 3)" ]; then
        INJ_WHY="TeleService.apk declares overlayable resources"
    else
        INJ_PHONE_RROS=0
        INJ_OVERRIDES=""
        for d in /system/product/overlay /system/overlay /system/system_ext/overlay; do
            in_image "$d" || continue
            rm -rf "$WORK/ovl" && mkdir -p "$WORK/ovl"
            "$DEBUGFS" -R "rdump $d $WORK/ovl" "$IMG" 2>/dev/null || true
            find "$WORK/ovl" -type f -name '*.apk' > "$WORK/ovl.txt"
            while read -r a; do
                "$BT/aapt2" dump badging "$a" 2>/dev/null | grep -q "targetPackage='com.android.phone'" || continue
                INJ_PHONE_RROS=$((INJ_PHONE_RROS + 1))
                if "$BT/aapt2" dump resources "$a" 2>/dev/null | grep -q ' xml/telephony_injection$'; then
                    INJ_OVERRIDES="$INJ_OVERRIDES${INJ_OVERRIDES:+, }$d/${a#"$WORK"/ovl/*/}"
                fi
            done < "$WORK/ovl.txt"
        done
        rm -rf "$WORK/ovl" "$WORK/ovl.txt"
        echo "signal poll injection: $INJ_PHONE_RROS RRO(s) in the image target com.android.phone"
        # An image RRO that sets xml/telephony_injection itself (Nothing OS 5.0:
        # product/overlay/TelephonyResCommon_Sys.apk, Qualcomm's factory) used to
        # rule the poll out. Run 10 showed the guest's static overlay order:
        # system_ext < product < vendor < oem, so ours in /oem (guest_prepare.sh)
        # comes last and wins; from system_ext it lost, and Qualcomm's factory,
        # loading now that the read-only layer made its jars "protected",
        # crash-looped com.android.phone (org.codeaurora.ims is not on its class
        # path). That order only holds without an overlay ordering file, so an
        # image with one is still left out.
        if [ -n "$INJ_OVERRIDES" ]; then
            for c in /system/overlay/config/config.xml /system/product/overlay/config/config.xml \
                     /product/overlay/config/config.xml /system/system_ext/overlay/config/config.xml \
                     /system_ext/overlay/config/config.xml /system/etc/overlay/config.xml; do
                in_image "$c" && INJ_WHY="$INJ_WHY${INJ_WHY:+, }$INJ_OVERRIDES overrides xml/telephony_injection and $c sets the overlay order"
            done
            [ -n "$INJ_WHY" ] || echo "signal poll injection: $INJ_OVERRIDES overrides xml/telephony_injection; ours goes in /oem, which comes after it"
        fi
        if [ -z "$INJ_WHY" ]; then
            # Another image's jar that apktool cannot read only leaves this out,
            # like every other reason here: not a failed build.
            if ! java -jar "$APKTOOL" d -q -f -r -o "$WORK/tc" "$WORK/telephony-common.jar"; then
                INJ_WHY="apktool could not decode telephony-common.jar"
            elif INJ_CHECK=$(python3 -I "$ROOT/switcher/patches/aosp_signal_poll_check.py" "$WORK/tc" 2>&1); then
                echo "$INJ_CHECK"
            else
                INJ_WHY="patches/aosp_signal_poll_check.py: $INJ_CHECK"
            fi
            rm -rf "$WORK/tc"
        fi
    fi
fi
if [ -n "$INJ_WHY" ]; then
    echo "signal poll injection: not built ($INJ_WHY)"
else
    mkdir -p "$WORK/inj/smali/oneos/telephony"
    cp "$ROOT/switcher/patches/OneOSTelephonyComponentFactory.smali" "$WORK/inj/smali/oneos/telephony/"
    cp "$ROOT/switcher/patches/OneOSSignalPollAosp.smali" "$WORK/inj/smali/oneos/telephony/OneOSSignalPoll.smali"
    printf '%s\n' "version: 3.0.3" "apkFileName: oneos-telephony.jar" "sdkInfo:" "  minSdkVersion: 29" \
        "doNotCompress:" "- dex" > "$WORK/inj/apktool.yml"
    java -jar "$APKTOOL" b -q -o "$OUT/oneos-telephony.jar" "$WORK/inj"
    # The files the jar was checked against, as paths in the guest's root:
    # guest_prepare.sh enables the injection only when the image has these.
    for f in "$INJ_TC" "$INJ_TS"; do
        echo "$(sha256sum < "$WORK/$(basename "$f")" | cut -d' ' -f1) ${f#/}"
    done > "$OUT/oneos-telephony.sha256"
    "$BT/aapt2" compile --dir "$INJ_RRO/res" -o "$WORK/inj_rro.zip"
    "$BT/aapt2" link -o "$WORK/inj_rro.apk" -I "$AJ" --manifest "$INJ_RRO/AndroidManifest.xml" \
        --min-sdk-version 35 --target-sdk-version 37 "$WORK/inj_rro.zip"
    # TeleService reads the component name verbatim: one text node, no whitespace.
    "$BT/aapt2" dump xmltree --file res/xml/telephony_injection.xml "$WORK/inj_rro.apk" > "$WORK/inj_rro_xml.txt"
    if ! grep -q "^ *T: 'com.android.internal.telephony.SignalStrengthController'\$" "$WORK/inj_rro_xml.txt" ||
       ! grep -Eq '^ *A: jar="/system_ext/framework/oneos-telephony\.jar"( \(Raw: .*\))?$' "$WORK/inj_rro_xml.txt" ||
       ! grep -Eq '^ *A: package="oneos\.telephony\.OneOSTelephonyComponentFactory"( \(Raw: .*\))?$' "$WORK/inj_rro_xml.txt"; then
        echo "phone_injection overlay: unexpected telephony_injection.xml:" >&2
        cat "$WORK/inj_rro_xml.txt" >&2
        exit 1
    fi
    "$BT/zipalign" -p -f 4 "$WORK/inj_rro.apk" "$WORK/inj_rro-aligned.apk"
    "$BT/apksigner" sign --ks "${KEYSTORE:-$HOME/.android/debug.keystore}" \
        --ks-pass pass:android --ks-key-alias androiddebugkey --key-pass pass:android \
        --out "$OUT/OneOSPhoneInjection.apk" "$WORK/inj_rro-aligned.apk"
    rm -f "$OUT/OneOSPhoneInjection.apk.idsig"
    echo "built $OUT/oneos-telephony.jar, oneos-telephony.sha256 and OneOSPhoneInjection.apk (signal poll through TeleService's TelephonyComponentFactory injection)"
fi
rm -rf "$WORK/inj" "$WORK/TeleService.apk" "$WORK/telephony-common.jar"

# A Pixel (AOSP) or ColorOS guest's camera calls with One UI's transaction codes
# (patches/pixel_camera_abi.py and pixel_camera_native.py, docs/pixel-guest.md
# "What differs"): the image's framework.jar as framework_patched.jar and its
# native client libraries as libcamera_client_patched.so and
# libcameracompatbilityinfo_patched.so (the legacy camera API and the NDK ride
# on those). guest_prepare.sh binds them and guards.txt pins them. ColorOS's
# ICameraService has Oplus methods and its own numbering (21-28), the same
# treatment as the Pixels'. scripts/patch-framework-camera.sh and
# patch-camera-native.sh do the same for a set whose image is no longer on the
# server, from files pulled from the phone.
# HyperOS (0.4.31): on top of its own framework_patched.jar (hyperos_framework.py's
# CameraStatus, made above in this run), so the set carries both.
rm -f "$OUT/framework_patched.jar" "$OUT/libcamera_client_patched.so" "$OUT/libcameracompatbilityinfo_patched.so"
# ONEOS_NO_CAMERA_ABI=1: no camera bridge in this set (0.4.66, the Android 16 OxygenOS set for One UI 8
# phones: the host tables here are One UI 9's; One UI 8's camera numbering is not on the server yet).
# The guest's camera then does not work; everything else is built as usual.
# 0.5.22 first assumed a One UI image (One UI 9.5 S948BXXU6ZZKN) spoke the phone's ICameraService.
IMAGE_ONEUI=$("$DEBUGFS" -R "cat /system/build.prop" "$IMG" 2>/dev/null | sed -n 's/^ro.build.version.oneui=//p' | head -n 1)
# (It is not: One UI 9.5's ICameraService has injectSessionParamsN at 9, so every later code is
# One UI 9.0's next method. A One UI image gets the bridge like any other.)
# One UI 9.5's software floating features for guest_prepare.sh's merge (switcher/patches/oneui95_floating_add.txt).
rm -f "$OUT/oneui_floating_add.txt"
[ "$IMAGE_ONEUI" = 90500 ] && cp "$ROOT/switcher/patches/oneui95_floating_add.txt" "$OUT/oneui_floating_add.txt" &&
    echo "oneui_floating_add.txt: $(grep -c '^SEC_FLOATING_FEATURE_' "$OUT/oneui_floating_add.txt") software features of One UI 9.5"
# Its native listener's switch is a jump table: renumber the native Bp calls, leave the listener.
[ -n "$IMAGE_ONEUI" ] && export ONEOS_CAMERA_NATIVE_SKIP_BN=1
# Android 13 image on a One UI 9 phone (oneos-oneui51 fork): the binder ABI bridge.
# - framework.jar: every guest proxy of an interface served by a One UI daemon the guest shares
#   throws before transact() when One UI numbers or types that method differently
#   (patches/guest_host_aidl_guard.py), and the Java IServiceManager speaks One UI 9's numbering
#   (patches/guest_servicemanager_codes.py). No camera bridge: the guest's camera stays off
#   (ICameraService is guarded like the rest).
# - libbinder.so (lib64 and lib): BpServiceManager with One UI 9's codes
#   (patches/guest_servicemanager_native.py) as libbinder_patched.so and libbinder32_patched.so.
rm -f "$OUT/libbinder_patched.so" "$OUT/libbinder32_patched.so"
if [ "$A13" = 1 ]; then
    export ONEOS_NO_CAMERA_ABI=1 ONEOS_NO_CAMERA_NATIVE=1
    "$DEBUGFS" -R "dump /system/framework/framework.jar $WORK/framework-a13.jar" "$IMG" 2>/dev/null
    APKTOOL="$APKTOOL" "$ROOT/scripts/patch-built-jar.sh" "$WORK/framework-a13.jar" "$ROOT/switcher/patches/guest_host_aidl_guard.py" "$WORK/framework-a13-guard.jar"
    APKTOOL="$APKTOOL" "$ROOT/scripts/patch-built-jar.sh" "$WORK/framework-a13-guard.jar" "$ROOT/switcher/patches/guest_servicemanager_codes.py" "$WORK/framework-a13-sm.jar"
    # KeyStore.state(int) without keystore2's getState (gone in Android 15): patches/guest_keystore_state_a13.py.
    APKTOOL="$APKTOOL" "$ROOT/scripts/patch-built-jar.sh" "$WORK/framework-a13-sm.jar" "$ROOT/switcher/patches/guest_keystore_state_a13.py" "$OUT/framework_patched.jar"
    rm -f "$WORK/framework-a13.jar" "$WORK/framework-a13-guard.jar" "$WORK/framework-a13-sm.jar"
    "$DEBUGFS" -R "dump /system/lib64/libbinder.so $WORK/libbinder64.so" "$IMG" 2>/dev/null
    "$DEBUGFS" -R "dump /system/lib/libbinder.so $WORK/libbinder32.so" "$IMG" 2>/dev/null
    [ "$(python3 -I "$ROOT/switcher/patches/guest_servicemanager_native.py" "$WORK/libbinder64.so" "$OUT/libbinder_patched.so")" = changed ] ||
        { echo "libbinder.so (lib64): servicemanager codes not translated" >&2; exit 1; }
    if [ -s "$WORK/libbinder32.so" ]; then
        [ "$(python3 -I "$ROOT/switcher/patches/guest_servicemanager_native.py" "$WORK/libbinder32.so" "$OUT/libbinder32_patched.so")" = changed ] ||
            { echo "libbinder.so (lib): servicemanager codes not translated" >&2; exit 1; }
    fi
    chmod 644 "$OUT"/libbinder*_patched.so
    rm -f "$WORK/libbinder64.so" "$WORK/libbinder32.so"
    echo "binder ABI bridge: framework_patched.jar, libbinder_patched.so$([ -f "$OUT/libbinder32_patched.so" ] && echo ", libbinder32_patched.so")"
fi
if [ "${ONEOS_NO_CAMERA_ABI:-0}" = 1 ]; then
    echo "camera bridge: left out (ONEOS_NO_CAMERA_ABI=1)"
    rm -f "$WORK/framework-cam.jar"
elif in_image /system/framework/framework.jar; then
    [ -f "$WORK/framework-cam.jar" ] || "$DEBUGFS" -R "dump /system/framework/framework.jar $WORK/framework-cam.jar" "$IMG" 2>/dev/null
    "$ROOT/scripts/patch-framework-camera.sh" "$WORK/framework-cam.jar" "$OUT"
    rm -f "$WORK/framework-cam.jar"
fi
# ONEOS_NO_CAMERA_NATIVE=1: the Java bridge only (One UI 9.5 first boots: its BnCameraServiceListener
# switch is a jump table pixel_camera_native.py does not patch yet).
if [ "${ONEOS_NO_CAMERA_NATIVE:-0}" = 1 ]; then
    echo "camera bridge: native client libraries left out (ONEOS_NO_CAMERA_NATIVE=1)"
elif [ "${ONEOS_NO_CAMERA_ABI:-0}" != 1 ] && in_image /system/lib64/libcamera_client.so && in_image /system/lib64/libcameracompatbilityinfo.so; then
    "$DEBUGFS" -R "dump /system/lib64/libcamera_client.so $WORK/libcamera_client.so" "$IMG" 2>/dev/null
    "$DEBUGFS" -R "dump /system/lib64/libcameracompatbilityinfo.so $WORK/libcameracompatbilityinfo.so" "$IMG" 2>/dev/null
    "$ROOT/scripts/patch-camera-native.sh" "$WORK/libcamera_client.so" "$WORK/libcameracompatbilityinfo.so" "$OUT"
    rm -f "$WORK/libcamera_client.so" "$WORK/libcameracompatbilityinfo.so"
fi

# telephony-common.jar: the SMS service centre as an international number
# (patches/guest_smsc_international.py, 0.4.39). Samsung's radio answers
# getSmscAddress as "972...",145; AOSP kept the digits and dropped the type, so
# the guest's SMS named an unknown-type service centre (over IMS: SIP 404).
# And (patches/guest_sms_invalid_response.py, 0.4.58): Samsung's radio HAL
# answers every SEND_SMS without a result payload, so a text the modem sent
# came back as error 66 (INVALID_RESPONSE) and showed as not sent; 66 now
# counts as sent (a failed send keeps its own error).
# telephony-common.jar is on the boot class path: built only next to a
# framework_patched.jar (that set's boot image is not used already).
rm -f "$OUT/telephony-common_patched.jar"
if [ -f "$OUT/framework_patched.jar" ] && in_image /system/framework/telephony-common.jar; then
    "$DEBUGFS" -R "dump /system/framework/telephony-common.jar $WORK/telephony-common.jar" "$IMG" 2>/dev/null
    "$ROOT/scripts/patch-built-jar.sh" "$WORK/telephony-common.jar" "$ROOT/switcher/patches/guest_smsc_international.py" "$WORK/telephony-common_smsc.jar"
    if [ "$A13" = 1 ]; then
        "$ROOT/scripts/patch-built-jar.sh" "$WORK/telephony-common_smsc.jar" "$ROOT/switcher/patches/guest_sms_invalid_response.py" "$WORK/telephony-common_sms.jar"
        # Allowed network types as One UI 9's AIDL radio HAL takes them (LTE_CA as LTE): patches/guest_radio_raf_aidl_a13.py.
        "$ROOT/scripts/patch-built-jar.sh" "$WORK/telephony-common_sms.jar" "$ROOT/switcher/patches/guest_radio_raf_aidl_a13.py" "$OUT/telephony-common_patched.jar"
        rm -f "$WORK/telephony-common_sms.jar"
    else
        "$ROOT/scripts/patch-built-jar.sh" "$WORK/telephony-common_smsc.jar" "$ROOT/switcher/patches/guest_sms_invalid_response.py" "$OUT/telephony-common_patched.jar"
    fi
    rm -f "$WORK/telephony-common.jar" "$WORK/telephony-common_smsc.jar"
fi

# ART rejects a whole class for an empty try range, which a patcher leaves when
# it drops the only call inside a try block (run 26: Installer, system_server
# died at boot). Fail the build instead.
JARS=""
for j in services_patched.jar oplus-services_patched.jar ims-ext-common_patched.jar oplus-telephony-common_patched.jar \
         oneos-telephony.jar miui-services_patched.jar apprecovery.proinstaller_patched.jar framework_patched.jar \
         miui-wifi-service_patched.jar miui-telephony-common_patched.jar telephony-common_patched.jar vivo-services_patched.jar \
         vivo-telephony-common-platform-ex_patched.jar framework-adapter_patched.jar; do
    [ -f "$OUT/$j" ] && JARS="$JARS $OUT/$j"
done
python3 -I "$ROOT/scripts/check-dex.py" $JARS

# The phone refuses jars that were not built with the guards above
# (guest_prepare.sh checks these hashes, and needs oplus-services_patched.jar
# whenever the image has oplus-services.jar, miui-services_patched.jar and
# apprecovery.proinstaller_patched.jar whenever it has miui-services.jar). vold_patched and
# service.incremental_patched.so are listed with the services_patched.jar that
# looks up "gvld": guest_prepare.sh binds all three or none of them.
{
    echo "# framework overlays built by scripts/make-overlays.sh with the storage, installd, power, sysrq, weaver, biometric, gatekeeper, pdb, apexd, appid15000, nousers, nativeservices, wipesecrets and ksuappid guards, and the secims carve-out (com.sec.imsservice kept in android.uid.system from /system_ext/priv-app/OneOSSecIms only)"
    echo "# installd and IOemNetd codes read on the phone at runtime (OneOSInstalldCodes, OneOSOemNetdCodes): One UI 9.0 and 9.5 phones"
    echo "# charger power from Samsung's charging_type in BatteryService (OneOSChargePower)"
    [ "$VOLD_GVLD" = 1 ] && echo "# guest vold name: gvld (vold_patched, service.incremental_patched.so and services_patched.jar)"
    # HyperOS images (miui-services_patched.jar) and Pixel images list their
    # files in the order and with the notes each set was built with.
    if [ -f "$OUT/miui-services_patched.jar" ]; then
        echo "# HyperOS: miui-services_patched.jar and apprecovery.proinstaller_patched.jar (patches/miui_guards.py)"
        [ -f "$OUT/framework_patched.jar" ] && echo "# HyperOS: framework_patched.jar (patches/hyperos_framework.py, CameraStatus as One UI's cameraserver writes it; 0.4.31: and One UI's camera transaction codes, patches/pixel_camera_abi.py)"
        [ -f "$OUT/miui-wifi-service_patched.jar" ] && echo "# HyperOS: miui-wifi-service_patched.jar (patches/hyperos_hal_ext.py, Xiaomi's HAL extension casts only on Xiaomi's)"
        [ -f "$OUT/miui-telephony-common_patched.jar" ] && echo "# HyperOS: miui-telephony-common_patched.jar (patches/hyperos_telephony.py, the IMS controller without an IMS phone)"
        [ -f "$OUT/telephony-common_patched.jar" ] && echo "# telephony-common_patched.jar: the SMS service centre as an international number (patches/guest_smsc_international.py); SEND_SMS error 66 (sent, no result payload) counted as sent (patches/guest_sms_invalid_response.py)"
        [ -f "$OUT/libcamera_client_patched.so" ] && echo "# libcamera_client_patched.so, libcameracompatbilityinfo_patched.so: the native camera client with One UI's codes (patches/pixel_camera_native.py)"
        (cd "$OUT" && sha256sum services_patched.jar $([ -f oplus-services_patched.jar ] && echo oplus-services_patched.jar) \
            miui-services_patched.jar apprecovery.proinstaller_patched.jar framework_patched.jar miui-wifi-service_patched.jar \
            miui-telephony-common_patched.jar \
            $([ "$VOLD_GVLD" = 1 ] && echo vold_patched service.incremental_patched.so) \
            $([ -f telephony-common_patched.jar ] && echo telephony-common_patched.jar) \
            $([ -f libcamera_client_patched.so ] && echo libcamera_client_patched.so) \
            $([ -f libcameracompatbilityinfo_patched.so ] && echo libcameracompatbilityinfo_patched.so))
    else
        if [ "$A13" = 1 ]; then
            echo "# Android 13 image (oneos-oneui51 fork): the Android 13 guards (guest_no_weaver_a13, guest_pdb_devnull_a13, guest_vaultkeeper_off_a13), KnoxGuard not started"
            echo "# framework_patched.jar: binder calls One UI numbers differently throw before transact (patches/guest_host_aidl_guard.py); IServiceManager with One UI 9's codes (patches/guest_servicemanager_codes.py); KeyStore.state(int) asks the guest's StorageManager when keystore2 has no getState (patches/guest_keystore_state_a13.py)"
            echo "# libbinder_patched.so, libbinder32_patched.so: BpServiceManager with One UI 9's codes (patches/guest_servicemanager_native.py)"
            echo "# host build: S911BXXUAGZIF (switcher/patches/oneui51/host_aidl_S911BXXUAGZIF.tab)"
        else
        [ -f "$OUT/framework_patched.jar" ] && echo "# framework_patched.jar: the image's framework.jar with One UI's camera transaction codes (patches/pixel_camera_abi.py)"
        fi
        [ -f "$OUT/telephony-common_patched.jar" ] && echo "# telephony-common_patched.jar: the SMS service centre as an international number (patches/guest_smsc_international.py); SEND_SMS error 66 (sent, no result payload) counted as sent (patches/guest_sms_invalid_response.py)"
        [ -f "$OUT/libcamera_client_patched.so" ] && echo "# libcamera_client_patched.so, libcameracompatbilityinfo_patched.so: the native camera client with One UI's codes (patches/pixel_camera_native.py)"
        [ -f "$OUT/vivo-services_patched.jar" ] && echo "# vivo: vivo-services_patched.jar (patches/vivo_guards.py: no IOemNetd to One UI's netd, vivo-only HAL extensions; and the storage guards)"
        [ -f "$OUT/vivo-telephony-common-platform-ex_patched.jar" ] && echo "# vivo: vivo-telephony-common-platform-ex_patched.jar (patches/vivo_telephony.py: MtkRIL ready without MediaTek's mtkradioex services)"
        (cd "$OUT" && sha256sum services_patched.jar $([ -f oplus-services_patched.jar ] && echo oplus-services_patched.jar) \
            $([ -f vivo-services_patched.jar ] && echo vivo-services_patched.jar) \
            $([ -f vivo-telephony-common-platform-ex_patched.jar ] && echo vivo-telephony-common-platform-ex_patched.jar) \
            $([ -f framework-adapter_patched.jar ] && echo framework-adapter_patched.jar) \
            $([ "$VOLD_GVLD" = 1 ] && echo vold_patched service.incremental_patched.so) \
            $([ -f framework_patched.jar ] && echo framework_patched.jar) \
            $([ -f telephony-common_patched.jar ] && echo telephony-common_patched.jar) \
            $([ -f libcamera_client_patched.so ] && echo libcamera_client_patched.so) \
            $([ -f libcameracompatbilityinfo_patched.so ] && echo libcameracompatbilityinfo_patched.so) \
            $([ -f libbinder_patched.so ] && echo libbinder_patched.so) \
            $([ -f libbinder32_patched.so ] && echo libbinder32_patched.so))
    fi
} > "$OUT/guards.txt"

# surfaceflinger: skip the Qualcomm composer extension client, so every frame
# goes through the plain IComposerClient.executeCommands path. Samsung's
# composer answered ColorOS's qtiExecuteCommands batches with BAD_VALUE on
# every frame (black panel). At 0x470bc8 "cbz x8, 0x470c14" (no extension ->
# skip IQtiComposer3Client::fromBinder) becomes "b 0x470c14"; SurfaceFlinger
# then takes its own "Failed to get QtiComposer3Client service" fallback.
# Code segment: file offset == vaddr (LOAD 0x1d0000). Only for the exact builds
# below: the Find N6 and Find X9 Ultra CN images share one binary; the Find X9
# Ultra IN image (CPH2841IN) has the same code 0x5b0 later (0x471178, after
# AIBinder_getExtension, before IQtiComposer3Client::fromBinder), same bytes.
"$DEBUGFS" -R "dump /system/bin/surfaceflinger $WORK/surfaceflinger" "$IMG" 2>/dev/null
ONEOS_IMAGE_ONEUI="$IMAGE_ONEUI" python3 -I - "$WORK/surfaceflinger" "$OUT/surfaceflinger_patched" <<'PYEOF'
import hashlib, os, sys
src, dst = sys.argv[1], sys.argv[2]
data = bytearray(open(src, "rb").read())
# One UI image (0.5.22): Samsung's own SurfaceFlinger on Samsung's composer, the pair One UI itself
# runs on these phones; its QTI composer client stays.
if os.environ.get("ONEOS_IMAGE_ONEUI"):
    if os.path.exists(dst):
        os.remove(dst)
    print("surfaceflinger: One UI image, Samsung's own build runs as it is")
    sys.exit(0)
SITES = {"9896c0cba131": 0x470bc8, "a09087821954": 0x471178,
         # Find X9 Ultra IN, newer OTA (CPH2841IN, security patch 2026-11-01): the same
         # bl AIBinder_getExtension / ldr x8 / cbz x8 / bl IQtiComposer3Client::fromBinder at 0x475d24.
         "9dd1117ff4ab": 0x475d24,
         # Nothing OS 5.0 (Metroid, SDK 37): same three instructions, at 0x452a50
         # (bl AIBinder_getExtension, ldr x8, cbz x8 -> +0x4c, bl IQtiComposer3Client::fromBinder).
         "e5a8726a6687": 0x452a50,
         # Nothing OS 5.0 (Asteroids, the Phone (3a), SDK 37, 2611061007): the same three
         # instructions at 0x452770 (cbz x8 -> +0x4c between getExtension and fromBinder).
         "cd253fa4b83b": 0x452770,
         # OnePlus OxygenOS 16 (CPH2745, Android 16): a status check (tbnz) comes between the
         # load and the cbz; cbz x8 -> +0x4c at 0x5d9bb8, the same bytes (code segment 0x2a0000,
         # file offset == vaddr).
         "b8dc0a4def28": 0x5d9bb8,
         # OnePlus OxygenOS 17 for the Pad 4 (OPD2514, CP2A.260605.016, 0.5.41 tablets): bl
         # AIBinder_getExtension at 0x470a50, ldr x8, cbz x8 -> +0x4c at 0x470a58, then bl
         # IQtiComposer3Client::fromBinder (code segment 0x1d0000, file offset == vaddr).
         "57239975c39b": 0x470a58}
# vivo OriginOS 17 (MediaTek, X500 Pro Max CP2A.260605.016): after init, main()
# registers MediaTek's MtkSF_ext as vendor.mediatek.framework.mtksf_ext.IMtkSF_ext/
# default, a VINTF-stable binder only the guest's own manifest declares. One UI's
# servicemanager refuses it and the failed addService is a LOG(FATAL) (line 163):
# surfaceflinger aborts, black panel. At 0x657250 "cbz x8, 0x6573c8" (no IMtkSF_ext
# descriptor -> log "can't start MtkSF_ext", go on to the main loop at 0x65737c,
# where the registered path also ends) becomes "b 0x6573c8": the extension is never
# created; only MediaTek's vendor clients use it. This build has no QTI client.
# vivo OriginOS 6 CN (PD2609MA, k6993v1_64): the same code 0x6060 later, cbz x8 at
# 0x65d2b0 -> "can't start MtkSF_ext" at 0x65d428, which rejoins the main loop at
# 0x65d3dc where the registered path ends.
MTK_SITES = {"f693da9ab9b2": (0x657250, "c80b00b4", "5e000014"),
             "2b227833b558": (0x65d2b0, "c80b00b4", "5e000014")}
mtk = MTK_SITES.get(hashlib.sha1(data).hexdigest()[:12])
if mtk:
    moff, mold, mnew = mtk
    if data[moff:moff + 4] != bytes.fromhex(mold) or b"IQtiComposer3Client" in data:
        sys.exit("surfaceflinger: unexpected bytes at %#x, not patching" % moff)
    data[moff:moff + 4] = bytes.fromhex(mnew)
    # vivo: SurfaceFlinger reads ro.vivo.device.type itself and drives the second
    # panel only as "foldable"; it reads ro.oneos.vivo.dtype instead (same length),
    # which guest_props.sh sets per ONEOS_GUEST_VIVO_FOLD, so the apps can keep the
    # phone build's "phone" (fold mode 2; tenth CN run: vivo's apps took foldable
    # paths their phone build lacks) while both panels work.
    VT, VN = b"ro.vivo.device.type\0", b"ro.oneos.vivo.dtype\0"
    if data.count(VT) == 1 and VN not in data:
        data = data.replace(VT, VN)
        print("surfaceflinger: reads ro.oneos.vivo.dtype for vivo's device type")
    elif VT in data:
        sys.exit("surfaceflinger: ro.vivo.device.type %d times, not patching" % data.count(VT))
    open(dst, "wb").write(data)
    print("built %s (MediaTek MtkSF_ext not registered)" % dst)
    sys.exit(0)
if b"IMtkSF_ext" in data:
    sys.exit("surfaceflinger: a MediaTek build with MtkSF_ext this was not written against, not patching")
off = SITES.get(hashlib.sha1(data).hexdigest()[:12])
if off is None and b"IQtiComposer3Client" not in data:
    # Google's own build (Pixel image): no QTI composer client to skip.
    if os.path.exists(dst):
        os.remove(dst)
    print("surfaceflinger: no QTI composer client in this build, not patched (the image's runs)")
    sys.exit(0)
if off is None:
    sys.exit("surfaceflinger: unexpected build, not patching")
old, new = bytes.fromhex("680200b4"), bytes.fromhex("13000014")
if data[off:off + 4] != old:
    sys.exit("surfaceflinger: unexpected bytes at %#x, not patching" % off)
data[off:off + 4] = new
open(dst, "wb").write(data)
print("built %s (QTI composer client skipped)" % dst)
PYEOF
[ ! -f "$OUT/surfaceflinger_patched" ] || chmod 755 "$OUT/surfaceflinger_patched"

# libsensorservice.so (vivo OriginOS 17, X500 Pro Max): convertToSensorEvent reads
# two sensor types with vivo's own payload, where AOSP and One UI's sensor HAL
# send a scalar: HINGE_ANGLE (36) as 16 floats of "data" (vivo's foldables), and
# LIGHT (5) the same whenever ro.product.brand is not "Android" (in a session it
# is One UI's). The first hinge or light event from One UI's HAL then failed the
# union's tag check ("bad access: a wrong tag", _Tag = data) and SensorService
# aborted system_server (fourth OriginOS run). The switch's jump table (43
# halfwords at 0x18290, target = 0x45dd0 + 4 * entry) sends both types to the
# scalar branch every other scalar type takes (entry 0x1ef, 0x4658c), as AOSP
# does. Only the exact build below; the image's library otherwise.
rm -f "$OUT/libsensorservice_patched.so"
"$DEBUGFS" -R "dump /system/lib64/libsensorservice.so $WORK/libsensorservice.so" "$IMG" 2>/dev/null
python3 -I - "$WORK/libsensorservice.so" "$OUT/libsensorservice_patched.so" <<'PYEOF'
import hashlib, os, struct, sys
src, dst = sys.argv[1], sys.argv[2]
data = bytearray(open(src, "rb").read()) if os.path.isfile(src) else bytearray()
PINS = {"f43b606820527ceca41e989f8863a6fbc60f2b4b7b205f9415c514e0a7ccf826":
        [(0x18290 + 2 * 5, 0x1dd, 0x1ef), (0x18290 + 2 * 36, 0x0fa, 0x1ef)],
        # vivo OriginOS 6 CN (PD2609MA): the same switch with the same 43 entries,
        # table at 0x18250, target = 0x45de0 + 4 * entry: 0x1ef (0x4659c) is the
        # scalar branch (tag 4, one float), 0x1dd LIGHT's brand check + data read,
        # 0x0fa HINGE_ANGLE's data read.
        "a06232e1f7e32b630ecd812c87566ec2629540c245aea7d263b55a4b134ef609":
        [(0x18250 + 2 * 5, 0x1dd, 0x1ef), (0x18250 + 2 * 36, 0x0fa, 0x1ef)],
        # One UI 5.1 S911BXXS3AWIF (Android 13, oneos-oneui51 fork): Samsung's DEVICE_ORIENTATION (27) read as a
        # vec3, where One UI 9's sensor HAL now sends a scalar (One UI 9's own convertToSensorEvent reads it as
        # one): the first orientation event failed the tag check (_Tag = vec3) and SensorService aborted the
        # guest's system_server (seventh S23 session, 2026-12-04). Switch: 43 halfwords at 0x16730, target =
        # 0x36e98 + 4 * entry; entry 0x0 is the scalar branch every other scalar type takes (tag 4, the float
        # to data[0], where the vec3 branch puts x), 0x1c0 the vec3 branch. The only type whose payload
        # differs between the two builds' tables.
        "30ec2a321e2d3a44b7147ccfddde88006bb14b925abe3cc8783b68a1f0d22abf":
        [(0x16730 + 2 * 27, 0x1c0, 0x000)]}
patches = PINS.get(hashlib.sha256(data).hexdigest())
if patches is None:
    print("libsensorservice: not a build this was written against, the image's runs")
    sys.exit(0)
for off, old, new in patches:
    if struct.unpack_from("<H", data, off)[0] != old:
        sys.exit("libsensorservice: unexpected jump table entry at %#x, not patching" % off)
    struct.pack_into("<H", data, off, new)
open(dst, "wb").write(data)
print("built %s (sensor events read with the payload One UI's sensor HAL sends)" % dst)
PYEOF
rm -f "$WORK/libsensorservice.so"
[ ! -f "$OUT/libsensorservice_patched.so" ] || chmod 644 "$OUT/libsensorservice_patched.so"

# libcomposer_ext.so (vivo OriginOS 17, MediaTek): ComposerExt::ClientImpl::Init asks for
# vendor.mediatek.hardware.composer_ext@1.0::IComposerExt 21 times 100 ms apart. Samsung's
# vendor has none, and SurfaceFlinger runs it on its main thread at every display power-mode
# change (and system_server's sensorservice once): 2.1 s of a frozen screen per change, two
# per fold, the bulk of the 20-25 s cover/inner switch of the seventh OriginOS run. After the
# first failed lookup and its log line, "mov w0, #0x86a0" (the 100 ms usleep's argument) at
# 0x1ca28 becomes "b 0x1cec0", the loop's own "retries used up" exit (mov w0, #-0x70): the
# same -112 result and state as after 21 tries, at once. guest_prepare.sh binds it.
rm -f "$OUT/libcomposer_ext_patched.so"
"$DEBUGFS" -R "dump /system/system_ext/lib64/libcomposer_ext.so $WORK/libcomposer_ext.so" "$IMG" 2>/dev/null
python3 -I - "$WORK/libcomposer_ext.so" "$OUT/libcomposer_ext_patched.so" <<'PYEOF'
import hashlib, os, sys
src, dst = sys.argv[1], sys.argv[2]
data = bytearray(open(src, "rb").read()) if os.path.isfile(src) else bytearray()
PINS = {"ad21236f78393660e11c2b5b28ec6de249d14409b4eda4ed242ff150a37b6bf6":
        ((0x1ca28, "00d49052", "26010014"), [(0x1cec0, "e00d8012"), (0x1ca30, "86990094")])}
pin = PINS.get(hashlib.sha256(data).hexdigest())
if pin is None:
    print("libcomposer_ext: not a build this was written against, the image's runs" if data else "libcomposer_ext: not in the image")
    sys.exit(0)
(off, old, new), checks = pin
for o, want in checks + [(off, old)]:
    if data[o:o + 4].hex() != want:
        sys.exit("libcomposer_ext: unexpected bytes at %#x, not patching" % o)
data[off:off + 4] = bytes.fromhex(new)
open(dst, "wb").write(data)
print("built %s (one IComposerExt lookup, not 21 x 100 ms)" % dst)
PYEOF
rm -f "$WORK/libcomposer_ext.so"
[ ! -f "$OUT/libcomposer_ext_patched.so" ] || chmod 644 "$OUT/libcomposer_ext_patched.so"

# bootanimation on every panel (patch-bootanim-multidisplay.py; guest_prepare.sh
# binds it under the image's own name): without Android's multidisplay flag it
# drew on the Fold's inner panel only, the cover black when started folded.
for l in libbootanimation_preapex libbootanimation; do
    rm -f "$OUT/${l}_patched.so" "$WORK/$l.so"
    "$DEBUGFS" -R "dump /system/lib64/$l.so $WORK/$l.so" "$IMG" 2>/dev/null
    [ -s "$WORK/$l.so" ] || continue
    python3 -I "$ROOT/scripts/patch-bootanim-multidisplay.py" "$WORK/$l.so" "$OUT/${l}_patched.so" || rm -f "$OUT/${l}_patched.so"
done


# Patch one dex of a system APK and splice it back with the signing block as
# it was (scripts/apk-replace-dex.py): PackageManager does not check the digests
# of an APK on a system partition and still reads the platform certificate.
# patch_apk_dex <apk> <out apk> <patcher in switcher/patches> <class the image
# must have> <what it does>. The patcher refuses a body it was not written for;
# then nothing is built.
patch_apk_dex() {
    rm -f "$2"
    if ! unzip -p "$1" 'classes*.dex' 2>/dev/null | grep -aq "$4"; then
        echo "$(basename "$1"): no $4, $5: not built"
        return 0
    fi
    rm -rf "$WORK/pad"
    java -jar "$APKTOOL" d -q -f -r -o "$WORK/pad" "$1"
    if PAD_DIRS=$(python3 -I "$ROOT/switcher/patches/$3" "$WORK/pad") && [ -n "$PAD_DIRS" ]; then
        # Rebuild the dex files the patcher changed only (one per line it printed);
        # the others are left out of the build, and each goes back in turn.
        for d in "$WORK"/pad/smali*; do
            echo "$PAD_DIRS" | grep -qx "$(basename "$d")" || rm -rf "$d"
        done
        java -jar "$APKTOOL" b -q -o "$WORK/pad-rebuilt.apk" "$WORK/pad"
        rm -rf "$WORK/pad-dex" "$WORK/pad-dex.jar" && mkdir -p "$WORK/pad-dex"
        PAD_IN="$1"; PAD_N=0; PAD_ALL=""
        for PAD_DIR in $PAD_DIRS; do
            PAD_DEX="$(echo "$PAD_DIR" | sed 's/^smali_//; s/^smali$/classes/').dex"
            unzip -q -o "$WORK/pad-rebuilt.apk" "$PAD_DEX" -d "$WORK/pad-dex"
            (cd "$WORK/pad-dex" && zip -q -0 "$WORK/pad-dex.jar" "$PAD_DEX")
            PAD_N=$((PAD_N + 1))
            python3 -I "$ROOT/scripts/apk-replace-dex.py" "$PAD_IN" "$PAD_DEX" "$WORK/pad-dex/$PAD_DEX" "$WORK/pad-step$PAD_N.apk"
            PAD_IN="$WORK/pad-step$PAD_N.apk"; PAD_ALL="$PAD_ALL $PAD_DEX"
        done
        python3 -I "$ROOT/scripts/check-dex.py" "$WORK/pad-dex.jar"
        mv -f "$PAD_IN" "$2"
        rm -f "$WORK"/pad-step*.apk
        echo "built $2 ($5,$PAD_ALL)"
    else
        echo "$(basename "$1"): $5: not built (see above)"
    fi
    rm -rf "$WORK/pad" "$WORK/pad-rebuilt.apk" "$WORK/pad-dex" "$WORK/pad-dex.jar"
}


# Pixel's status bar (run 42): SystemUIGoogle's StatusBarContentInsetsProvider
# leaves ongoing_appops_dot_min_padding (20dp, for the privacy dot) on the end
# side and only rounded_corner_content_padding on the start side, which points to
# the framework's 0dp here (Pixel's vendor overlay sets it; the guest runs on
# Samsung's vendor partition): the battery sat 47-60 px further from the right
# edge than the clock from the left, on both panels. This static RRO
# (switcher/overlays/pixel_statusbar, signed like the grid overlay) makes both
# paddings 8dp and keeps a 4dp end padding on the inner panel (sw600dp, 0dp in
# the image); guest_prepare.sh puts it in the guest's /oem/overlay when the
# guest has SystemUIGoogle. Built only when the image's SystemUIGoogle has the
# three dimens and declares no overlayable resources (an /oem overlay may then
# override any of them), and not when the image gives one of them a value for a
# configuration the overlay lacks and a phone panel can match: that target
# value would win over the overlay's (sw1000dp and up is ignored here).
SYSUI=/system/system_ext/priv-app/SystemUIGoogle/SystemUIGoogle.apk
# Infinity-X (0.4.33): AOSP's SystemUI has the same insets provider and the same
# gap (rounded_corner_content_padding points to the framework's 0dp on Samsung's
# vendor; A56 report a321c25b: "the clock padding on status bar is too close to
# the right corner"). Not ColorOS's SystemUI (same package, OPPO's own layout):
# an image with oplus-telephony-common.jar keeps its own.
if ! in_image "$SYSUI" && ! in_image /system/system_ext/framework/oplus-telephony-common.jar &&
   in_image /system/system_ext/priv-app/SystemUI/SystemUI.apk; then
    SYSUI=/system/system_ext/priv-app/SystemUI/SystemUI.apk
fi
SB_RRO="$ROOT/switcher/overlays/pixel_statusbar"
SB_DIMENS="rounded_corner_content_padding ongoing_appops_dot_min_padding status_bar_padding_end"
# "<name> <(config)>" for each of those dimens in an APK's resource dump.
sb_cfgs() {
    awk -v names=" $SB_DIMENS " '
        /^ *resource 0x/ { n = $3; cur = ""; if (sub(/^dimen\//, "", n) && index(names, " " n " ")) cur = n; next }
        cur != "" && /^ *\(/ { print cur, $1 }' "$1"
}
rm -f "$OUT/OneOSPixelStatusBar.apk"
if in_image "$SYSUI"; then
    "$DEBUGFS" -R "dump $SYSUI $WORK/SystemUIGoogle.apk" "$IMG" 2>/dev/null
    "$BT/aapt2" dump resources "$WORK/SystemUIGoogle.apk" > "$WORK/sysui_res.txt" 2>/dev/null || true
    SB_MISSING=""
    for d in $SB_DIMENS; do
        grep -q " dimen/$d\$" "$WORK/sysui_res.txt" || SB_MISSING="$SB_MISSING $d"
    done
    SB_OVERLAYABLE=$("$BT/aapt2" dump overlayable "$WORK/SystemUIGoogle.apk" 2>/dev/null | head -n 3) || true
    if [ -n "$SB_MISSING" ]; then
        echo "$(basename "$SYSUI"): no dimen$SB_MISSING, status bar overlay not built"
    elif [ -n "$SB_OVERLAYABLE" ]; then
        echo "$(basename "$SYSUI") declares overlayable resources, status bar overlay not built"
    else
        # No deduping: aapt2 drops the sw600dp value equal to the default one,
        # and the image's sw600dp 0dp would then win on the inner panel.
        "$BT/aapt2" compile --dir "$SB_RRO/res" -o "$WORK/sb.zip"
        "$BT/aapt2" link -o "$WORK/sb.apk" -I "$AJ" --manifest "$SB_RRO/AndroidManifest.xml" \
            --min-sdk-version 35 --target-sdk-version 36 --no-resource-deduping "$WORK/sb.zip"
        "$BT/aapt2" dump resources "$WORK/sb.apk" > "$WORK/sb_res.txt"
        sb_cfgs "$WORK/sb_res.txt" > "$WORK/sb_cfgs.txt"
        SB_UNCOVERED=$(sb_cfgs "$WORK/sysui_res.txt" | while read -r n c; do
            grep -qxF "$n $c" "$WORK/sb_cfgs.txt" && continue
            sw=$(echo "$c" | sed -n 's/^(sw\([0-9][0-9]*\)dp.*/\1/p')
            [ -n "$sw" ] && [ "$sw" -ge 1000 ] && continue
            printf ' %s%s' "$n" "$c"
        done) || true
        if [ "$(wc -l < "$WORK/sb_cfgs.txt")" != 4 ]; then
            echo "pixel_statusbar overlay: unexpected resources ($(tr '\n' ' ' < "$WORK/sb_cfgs.txt")), not built" >&2
            exit 1
        elif [ -n "$SB_UNCOVERED" ]; then
            echo "$(basename "$SYSUI") has$SB_UNCOVERED, which the overlay does not cover: status bar overlay not built"
        else
            "$BT/zipalign" -p -f 4 "$WORK/sb.apk" "$WORK/sb-aligned.apk"
            "$BT/apksigner" sign --ks "${KEYSTORE:-$HOME/.android/debug.keystore}" \
                --ks-pass pass:android --ks-key-alias androiddebugkey --key-pass pass:android \
                --out "$OUT/OneOSPixelStatusBar.apk" "$WORK/sb-aligned.apk"
            rm -f "$OUT/OneOSPixelStatusBar.apk.idsig"
            echo "built $OUT/OneOSPixelStatusBar.apk (Pixel status bar insets: $(tr '\n' ' ' < "$WORK/sb_cfgs.txt"))"
        fi
    fi
else
    echo "SystemUIGoogle.apk (or an AOSP SystemUI.apk): not in the image, no status bar overlay"
fi

# Patch one dex of a system APK and splice it back with the signing block as
# it was (scripts/apk-replace-dex.py): PackageManager does not check the digests
# of an APK on a system partition and still reads the platform certificate.
# patch_apk_dex <apk> <out apk> <patcher in switcher/patches> <class the image
# must have> <what it does>. The patcher refuses a body it was not written for;
# then nothing is built.
# Quick settings on a tablet-width panel. Nothing OS's SystemUI has
# config_use_split_notification_shade for (land) and (sw600dp-land) but no
# sw600dp-port value, so on the Z Fold's inner panel in portrait (sw902dp) it
# fell back to the () phone shade and the tiles were stretched over 2256 px,
# while config_use_large_screen_shade_header, which does have an (sw600dp)
# value, had already gone large-screen: the two disagreed (the owner, first
# Nothing runs). The overlay gives both a value under sw600dp, which covers
# portrait as well; the cover panel is below 600dp and keeps the phone shade.
# Built only when the image's SystemUI has both bools and declares no
# overlayable resources (an /oem overlay may then override any of them).
QS_SYSUI=""
for p in /system_ext/priv-app/SystemUI/SystemUI.apk /system/system_ext/priv-app/SystemUI/SystemUI.apk; do
    in_image "$p" && { QS_SYSUI=$p; break; }
done
QS_RRO="$ROOT/switcher/overlays/nothing_tablet_qs"
QS_BOOLS="config_use_split_notification_shade config_use_large_screen_shade_header"
rm -f "$OUT/OneOSTabletQs.apk" "$OUT/SystemUI_patched.apk"
if [ -n "$QS_SYSUI" ]; then
    "$DEBUGFS" -R "dump $QS_SYSUI $WORK/SystemUI.apk" "$IMG" 2>/dev/null
    "$BT/aapt2" dump resources "$WORK/SystemUI.apk" > "$WORK/qs_res.txt" 2>/dev/null || true
    QS_MISSING=""
    for b in $QS_BOOLS; do
        grep -q " bool/$b\$" "$WORK/qs_res.txt" || QS_MISSING="$QS_MISSING $b"
    done
    QS_OVERLAYABLE=$("$BT/aapt2" dump overlayable "$WORK/SystemUI.apk" 2>/dev/null | head -n 3) || true
    if [ -n "$QS_MISSING" ]; then
        echo "SystemUI.apk: no bool$QS_MISSING, tablet quick settings overlay not built"
    elif [ -n "$QS_OVERLAYABLE" ]; then
        echo "SystemUI.apk declares overlayable resources, tablet quick settings overlay not built"
    else
        # The tile sizes are not resources: run 10 had sw600dp dimens here,
        # scaled from the image's own, and the overlay enabled above Nothing's
        # own, with no effect. The panel draws at a density of its own
        # (SystemUI_patched.apk below).
        "$BT/aapt2" compile --dir "$QS_RRO/res" -o "$WORK/qs.zip"
        "$BT/aapt2" link -o "$WORK/qs.apk" -I "$AJ" --manifest "$QS_RRO/AndroidManifest.xml" \
            --min-sdk-version 35 --target-sdk-version 36 --no-resource-deduping "$WORK/qs.zip"
        "$BT/zipalign" -p -f 4 "$WORK/qs.apk" "$WORK/qs-aligned.apk"
        "$BT/apksigner" sign --ks "${KEYSTORE:-$HOME/.android/debug.keystore}" \
            --ks-pass pass:android --ks-key-alias androiddebugkey --key-pass pass:android \
            --out "$OUT/OneOSTabletQs.apk" "$WORK/qs-aligned.apk"
        rm -f "$OUT/OneOSTabletQs.apk.idsig"
        echo "built $OUT/OneOSTabletQs.apk (split shade and large-screen header from sw600dp)"
    fi
    # Nothing's quick settings panel at the screen's own density on a panel of
    # sw600dp and up (switcher/patches/nothing_qs_density.py): it lays itself
    # out as if every screen were 420 dp wide, which on the Fold's inner panel
    # is 859 dpi, tiles twice the size and half the panel off the screen. One
    # method in one dex; scripts/apk-replace-dex.py puts that dex back without
    # touching the signing block, so PackageManager, which does not check the
    # digests of an APK on a system partition, still reads the platform
    # certificate. Only for the build the patch was written for: the patcher
    # refuses any other body.
    patch_apk_dex "$WORK/SystemUI.apk" "$OUT/SystemUI_patched.apk" nothing_qs_density.py \
        'Lcom/nothing/systemui/qs/workspace/workspace/CellLayoutKt;' \
        "quick settings at the screen's density from sw600dp"
else
    echo "SystemUI.apk: not in the image, no tablet quick settings overlay"
fi


# Per-panel display cutout for the Z Fold (switcher/overlays/fold_display_cutout).
# An image whose framework-res leaves config_displayUniqueIdArray empty takes
# the cutout from Samsung's vendor framework overlay, which /vendor shares with
# the guest, and applies the cover's punch hole to whichever panel is on: the
# inner panel, which has no cutout on this phone, got a phantom 108 px notch
# (Nothing OS run 7). The overlay names the cover panel only (arrays.xml says
# why not the inner); in run 10 the inner then had no cutout and a 24 dp status
# bar inset. guest_prepare.sh installs it on the Z Fold (F8U) only, since the
# ids and the hole are that phone's.
CO_RRO="$ROOT/switcher/overlays/fold_display_cutout"
CO_ARRAYS="config_displayUniqueIdArray config_displayCutoutPathArray"
CO_DIMENS="status_bar_height status_bar_height_default status_bar_height_portrait"
rm -f "$OUT/OneOSFoldCutout.apk"
if in_image /system/framework/framework-res.apk; then
    "$DEBUGFS" -R "dump /system/framework/framework-res.apk $WORK/framework-res.apk" "$IMG" 2>/dev/null
    "$BT/aapt2" dump resources "$WORK/framework-res.apk" > "$WORK/co_res.txt" 2>/dev/null || true
    CO_MISSING=""
    for a in $CO_ARRAYS; do
        grep -q " array/$a\$" "$WORK/co_res.txt" || CO_MISSING="$CO_MISSING $a"
    done
    for d in $CO_DIMENS; do
        grep -q " dimen/$d\$" "$WORK/co_res.txt" || CO_MISSING="$CO_MISSING $d"
    done
    CO_OVERLAYABLE=$("$BT/aapt2" dump overlayable "$WORK/framework-res.apk" 2>/dev/null | head -n 3) || true
    if [ -n "$CO_MISSING" ]; then
        echo "framework-res.apk: no$CO_MISSING, fold cutout overlay not built"
    elif [ -n "$CO_OVERLAYABLE" ]; then
        echo "framework-res.apk declares overlayable resources, fold cutout overlay not built"
    else
        # vivo centres its dynamic island on the cutout's bounding box, taking
        # bottom - width/2 as the lens centre (DynamicCapsuleContainer.updateCutoutValue).
        # One UI's 0..108 box put it at 73 px, under the lens (19..89, centre 54; F8U run
        # 21). A vivo image gets the lens itself, the same circle One UI's spec draws
        # (host_holes: M 0,19 a 35,35 ...); the status bar height stays 54dp. Cutout specs
        # are relative to the panel's top centre (CutoutSpecification): the shared
        # 505..575 box lies right of the cover, so no cutout reached the guest at all
        # (run 23: empty bounds); the lens is written centre-relative, as One UI's spec.
        CO_RES="$CO_RRO/res"
        CO_NOTE="cover 505,0-575,108"
        if in_image /system/framework/vivo-services.jar; then
            # In fold mode vivo's SurfaceFlinger names the cover "local:secondary" (run 22:
            # the numeric id never matched, no cover cutout at all), so both names.
            rm -rf "$WORK/co_res" && cp -r "$CO_RRO/res" "$WORK/co_res" &&
                sed -i -e 's#<item>M 505,0 L 575,0 L 575,108 L 505,108 Z</item>#<item>M 0,19 a 35,35 0 1,0 0,70 a 35,35 0 1,0 0,-70 Z</item>\n        <item>M 0,19 a 35,35 0 1,0 0,70 a 35,35 0 1,0 0,-70 Z</item>#' \
                       -e 's#<item>local:4630946379103915412</item>#<item>local:4630946379103915412</item>\n        <item>local:secondary</item>#' "$WORK/co_res/values/arrays.xml"
            [ "$(grep -c '<item>M 0,19 a 35,35 0 1,0 0,70 a 35,35 0 1,0 0,-70 Z</item>' "$WORK/co_res/values/arrays.xml")" = 2 ] &&
                grep -q '<item>local:secondary</item>' "$WORK/co_res/values/arrays.xml" ||
                { echo "fold cutout overlay: the cover path is not the expected one, vivo lens not applied" >&2; exit 1; }
            CO_RES="$WORK/co_res"; CO_NOTE="cover lens 505,19-575,89 (vivo island)"
        fi
        "$BT/aapt2" compile --dir "$CO_RES" -o "$WORK/co.zip"
        "$BT/aapt2" link -o "$WORK/co.apk" -I "$AJ" --manifest "$CO_RRO/AndroidManifest.xml" \
            --min-sdk-version 35 --target-sdk-version 36 --no-resource-deduping "$WORK/co.zip"
        "$BT/zipalign" -p -f 4 "$WORK/co.apk" "$WORK/co-aligned.apk"
        "$BT/apksigner" sign --ks "${KEYSTORE:-$HOME/.android/debug.keystore}" \
            --ks-pass pass:android --ks-key-alias androiddebugkey --key-pass pass:android \
            --out "$OUT/OneOSFoldCutout.apk" "$WORK/co-aligned.apk"
        rm -f "$OUT/OneOSFoldCutout.apk.idsig"
        echo "built $OUT/OneOSFoldCutout.apk (inner panel no cutout and 24dp status bar, $CO_NOTE and 54dp)"; rm -rf "$WORK/co_res"
    fi
else
    echo "framework-res.apk: not in the image, no fold cutout overlay"
fi

# The guest's own APEX payloads, which guest_prepare.sh loop-mounts into the
# container ($STAGE/<name>_payload.img). Extracting them on the phone picked up
# the HOST's modules (Google-signed tethering next to ColorOS's OPPO-signed
# NetworkStack: PackageManagerService "Signature mismatch ... shared user
# android.uid.networkstack"), so take them from the image here.
# OPPO's CN images carry com.android.<name>.apex/.capex; a global image (the
# Find X9 Ultra IN, CPH2841IN) carries Google's mainline builds of the same
# modules instead, com.google.android.<name>[_tplus]_compressed.apex (the
# compressed layout: original_apex inside) or com.google.android.<name>.apex.
# The module name inside is com.android.<name> either way, which is what
# guest_prepare.sh mounts the payload as.
# Pixel 17 (yogi) has no /system/framework/framework-telecom.jar: android.telecom
# is in its telephonycore module (framework-telecom.jar, service-telecom.jar).
# One UI's telephonycore has neither (One UI, like ColorOS, keeps the platform
# jar), so run 38's guest zygote died preloading SystemServiceRegistry
# (NoClassDefFoundError for android.telecom.TelecomFrameworkInitializer). Such an
# image gets its own telephonycore, and its conscrypt and profiling: One UI's
# newer builds of those call into ART and framework APIs Pixel's lack
# (javax.crypto KEM/KDF, ActivityManagerLocal.crashApplication,
# Process.setProcessThreadGroup). guest_prepare.sh mounts these only when
# staged; ColorOS's images have the platform jar, so their sets are unchanged.
EXTRA=""
# One UI 9.5 (S948BXXU6ZZKN) brings modules One UI 9.0 does not have at all (telephonycore,
# npumanager, webapp): the guest's derive_classpath found no fragment for them and the zygote
# died preloading SystemServiceRegistry (NoClassDefFoundError, A36 first run 2026-11-18).
if "$DEBUGFS" -R "cat /system/build.prop" "$IMG" 2>/dev/null | grep -q '^ro.build.version.oneui='; then
    EXTRA="telephonycore npumanager webapp"
    echo "One UI image: also the image's $EXTRA (modules One UI 9.0 has none of)"
fi
if ! in_image /system/framework/framework-telecom.jar; then
    EXTRA="$EXTRA telephonycore conscrypt profiling"
    echo "no platform framework-telecom.jar: also the image's $EXTRA"
fi
# Android 13 image (oneos-oneui51 fork): every module of the image, under its own module name
# (scripts/a13-apex-payloads.py: a13.<module>_payload.img and a13_apex.txt), for guest_prepare.sh's
# A13_ON_A17 path; the per-module payloads below are not made for it. Not the CTS shim (nothing to run).
# adbd's module is needed for its libraries: ART's debugger plugin (libadbconnection.so) links
# libadbconnection_client.so from it, and zygote64 aborted without it (second S23 session, 2026-12-04). No guest
# adbd runs from it unless ONEOS_GUEST_ADBD=1; One UI's adbd keeps serving the phone.
rm -f "$OUT"/a13.*_payload.img "$OUT/a13_apex.txt"
A13_PAYLOAD_NAMES=""
if [ "$A13" = 1 ]; then
    mkdir -p "$WORK/a13apex"
    for f in $("$DEBUGFS" -R "ls -p /system/apex" "$IMG" 2>/dev/null | awk -F/ '$6 ~ /\.(apex|capex)$/ { print $6 }'); do
        case "$f" in *cts.shim*) continue ;; esac
        "$DEBUGFS" -R "dump /system/apex/$f $WORK/a13apex/$f" "$IMG" 2>/dev/null
        [ -s "$WORK/a13apex/$f" ] || { echo "/system/apex/$f: not read from the image" >&2; exit 1; }
    done
    python3 -I "$ROOT/scripts/a13-apex-payloads.py" "$OUT" "$WORK"/a13apex/*
    rm -rf "$WORK/a13apex"
    A13_PAYLOAD_NAMES="skip"
fi
for name in art i18n runtime sdkext nfcservices tethering crashrecovery cellbroadcast \
            extservices permission wifi appsearch mediaprovider adservices rkpd \
            healthfitness ondevicepersonalization configinfrastructure bt $EXTRA; do
    if [ -n "$A13_PAYLOAD_NAMES" ]; then rm -f "$OUT/${name}_payload.img"; continue; fi
    rm -f "$WORK/m.apex" "$WORK/m.capex"
    for f in com.android.$name.apex com.android.$name.capex com.google.android.$name.apex \
             com.google.android.${name}_compressed.apex com.google.android.${name}_tplus_compressed.apex; do
        "$DEBUGFS" -R "dump /system/apex/$f $WORK/m.capex" "$IMG" 2>/dev/null
        [ -s "$WORK/m.capex" ] || continue
        # Compressed (original_apex inside) or a plain APEX.
        if unzip -l "$WORK/m.capex" original_apex >/dev/null 2>&1; then
            unzip -p "$WORK/m.capex" original_apex > "$WORK/m.apex"
        else
            mv "$WORK/m.capex" "$WORK/m.apex"
        fi
        echo "payload $name: from /system/apex/$f"
        break
    done
    if [ -s "$WORK/m.apex" ]; then
        unzip -p "$WORK/m.apex" apex_payload.img > "$OUT/${name}_payload.img"
        echo "payload $name: $(file -b "$OUT/${name}_payload.img" | cut -d, -f1)"
    else
        rm -f "$OUT/${name}_payload.img"
        echo "payload $name: not in the image (the host's module stays)"
    fi
done

# OneOS inside the guest (app-android/guest): "Back to One UI" from its screen
# or its Quick Settings tile. guest_prepare.sh puts it in every guest's /oem as
# app/OneOSGuest/OneOSGuest.apk, from $STAGE/OneOSGuest.apk. The release build,
# signed with the OneOS key: cd app-android && ./gradlew :guest:assembleRelease
GUEST_APK=$(ls "$ROOT"/app-android/guest/build/outputs/apk/release/*.apk 2>/dev/null | head -1)
ONEOS_CERT=37560f7ba9e82a7977c239b77a47c7fa6df0f381cdad44810ffdcab12295f83a
if [ -z "$GUEST_APK" ]; then
    rm -f "$OUT/OneOSGuest.apk"
    echo "OneOS guest app not built (app-android: ./gradlew :guest:assembleRelease): no OneOSGuest.apk copied"
elif ! "$BT/apksigner" verify --print-certs "$GUEST_APK" 2>/dev/null | grep -q "certificate SHA-256 digest: $ONEOS_CERT"; then
    rm -f "$OUT/OneOSGuest.apk"
    echo "$GUEST_APK is not signed with the OneOS release key: not copied" >&2
    exit 1
else
    cp -f "$GUEST_APK" "$OUT/OneOSGuest.apk"
    echo "copied $GUEST_APK to $OUT/OneOSGuest.apk (OneOS app in the guest)"
fi

# Google Play services for a Pixel guest (docs/pixel-guest.md, "Google
# services"). Pixel 17 ships GmsCore only inside the product APEX
# /system/product/apex/com.google.android.gmssystem*.apex, which the phone's
# apexd never activates, so the guest's package manager never scanned it
# ("Missing required system package: com.google.android.gms", runs 40-42). Its
# payload (EROFS, ~155 MB: the GmsCore APK and two XMLs) is staged here;
# guest_prepare.sh loop-mounts it at the guest's /apex/com.google.android.gmssystem
# and presents the APK as a plain product priv-app (ONEOS_GUEST_GMS, default on).
# Staged only when exactly one priv-app/PrebuiltGmsCore*/PrebuiltGmsCore*.apk is
# inside and it is com.google.android.gms; deploy-phone.sh pushes it like the
# other payloads.
EXTRACT_EROFS=${EXTRACT_EROFS:-$ROOT/mysticgsi/tools/bin/Linux/x86_64/extract.erofs}
GMSAPEX=$("$DEBUGFS" -R "ls -p /system/product/apex" "$IMG" 2>/dev/null |
    awk -F/ '$6 ~ /^com\.google\.android\.gmssystem.*\.apex$/ { print $6; exit }')
# Pixel's layout: its product PrebuiltGmsCore folder (app_chimera) waiting for
# the APK; vivo OriginOS 17's: product priv-app/GmsCore with only GmsCore's m
# folder (guest_prepare.sh presents the APK in whichever the image has). The
# ColorOS images carry the same APEX but their own GmsCore in my_product/priv-app,
# and neither folder.
if [ -n "$GMSAPEX" ] && { in_image /my_product/priv-app/GmsCore ||
        ! { in_image /system/product/priv-app/PrebuiltGmsCore/app_chimera || in_image /system/product/priv-app/GmsCore/m; }; }; then
    echo "payload gmssystem: $GMSAPEX is there but in neither Pixel's nor vivo's layout (no product PrebuiltGmsCore/app_chimera or GmsCore/m, or its own GmsCore in my_product): none staged"
    GMSAPEX=""
fi
GP="$OUT/gmssystem_payload.img"
rm -f "$GP"
if [ -z "$GMSAPEX" ]; then
    echo "payload gmssystem: no /system/product/apex/com.google.android.gmssystem*.apex in the image, none staged (no Google services from an APEX)"
else
    [ -x "$EXTRACT_EROFS" ] || { echo "payload gmssystem: $EXTRACT_EROFS missing, cannot check the payload" >&2; exit 1; }
    rm -f "$WORK/g.apex" "$WORK/g.capex"
    "$DEBUGFS" -R "dump /system/product/apex/$GMSAPEX $WORK/g.capex" "$IMG" 2>/dev/null
    [ -s "$WORK/g.capex" ] || { echo "payload gmssystem: could not dump /system/product/apex/$GMSAPEX" >&2; exit 1; }
    # Compressed (original_apex inside) or a plain APEX, as above.
    if unzip -l "$WORK/g.capex" original_apex >/dev/null 2>&1; then
        unzip -p "$WORK/g.capex" original_apex > "$WORK/g.apex"
        rm -f "$WORK/g.capex"
    else
        mv "$WORK/g.capex" "$WORK/g.apex"
    fi
    unzip -p "$WORK/g.apex" apex_payload.img > "$GP"
    rm -f "$WORK/g.apex"
    # The APK guest_prepare.sh binds. EROFS (Pixel's) or ext4, which
    # guest_prepare.sh's mount_payload tells apart by the same magic.
    GMS_FS=ext4
    if [ "$(od -An -tx4 -j1024 -N4 "$GP" | tr -d ' ')" = e0f5e1e2 ]; then
        GMS_FS=erofs
        GMS_IN=$("$EXTRACT_EROFS" -i "$GP" -p 2>/dev/null |
            sed -n 's#.*type=FILE .*fsConfig=\[/\(priv-app/PrebuiltGmsCore[^/ ]*/PrebuiltGmsCore[^/ ]*\.apk\) .*#\1#p')
    else
        GMS_IN=""
        for d in $("$DEBUGFS" -R "ls -p /priv-app" "$GP" 2>/dev/null | awk -F/ '$6 ~ /^PrebuiltGmsCore/ { print $6 }'); do
            GMS_IN="$GMS_IN $("$DEBUGFS" -R "ls -p /priv-app/$d" "$GP" 2>/dev/null |
                awk -F/ -v d="$d" '$6 ~ /^PrebuiltGmsCore.*\.apk$/ { print "priv-app/" d "/" $6 }')"
        done
    fi
    GMS_N=$(echo $GMS_IN | wc -w)
    if [ "$GMS_N" != 1 ]; then
        rm -f "$GP"
        echo "payload gmssystem: $GMSAPEX has $GMS_N PrebuiltGmsCore APKs in its payload (one expected): none staged, no Google services in the guest"
    else
        # Its package name and version, from the APK itself.
        rm -rf "$WORK/gx" && mkdir -p "$WORK/gx"
        if [ "$GMS_FS" = erofs ]; then
            (cd "$WORK/gx" && "$EXTRACT_EROFS" -i "$GP" -X "/$GMS_IN" -o "$WORK/gx" -s >/dev/null 2>&1) || true
        else
            "$DEBUGFS" -R "dump /$GMS_IN $WORK/gx/g.apk" "$GP" 2>/dev/null || true
        fi
        GX=$(find "$WORK/gx" -type f -name '*.apk' | head -1)
        GMS_APK_SIZE=""; GMS_BADGING=""
        if [ -n "$GX" ]; then
            GMS_APK_SIZE=$(stat -c %s "$GX")
            GMS_BADGING=$("$BT/aapt2" dump badging "$GX" 2>/dev/null | sed -n '1s/^package: //p')
        fi
        rm -rf "$WORK/gx"
        case "$GMS_BADGING" in
            "name='com.google.android.gms' "*) ;;
            *) rm -f "$GP"
               echo "payload gmssystem: $GMS_IN in $GMSAPEX is not GmsCore (${GMS_BADGING:-unreadable}): none staged" >&2
               exit 1 ;;
        esac
        echo "payload gmssystem: from /system/product/apex/$GMSAPEX ($GMS_FS, $(stat -c %s "$GP") bytes)"
        echo "payload gmssystem: $GMS_IN, $GMS_APK_SIZE bytes, $(echo "$GMS_BADGING" | cut -d' ' -f1-2)"
    fi
fi


# The guest's own APEX payloads run on One UI's /linkerconfig (guest_prepare.sh
# binds it), whose namespaces are linked from One UI's APEX manifests. Where the
# image's module needs more (OriginOS CN: vivo's wifi APEX needs libnativehelper.so
# for libvivowifi-service.so; third CN run: UnsatisfiedLinkError, system_server
# died), guest_prepare.sh adds those links in a guest-only copy of ld.config.txt.
# This table is each staged payload's requireNativeLibs: "<apex> <namespace> <lib>...".
rm -f "$OUT/oneos-apex-requires.txt"
for p in "$OUT"/*_payload.img; do
    [ -f "$p" ] || continue
    rm -f "$WORK/m.pb"
    "$DEBUGFS" -R "dump /apex_manifest.pb $WORK/m.pb" "$p" 2>/dev/null || true
    [ -s "$WORK/m.pb" ] || continue
    python3 -I - "$WORK/m.pb" >> "$OUT/oneos-apex-requires.txt" <<'PYEOF'
import sys
b = open(sys.argv[1], "rb").read()
def varint(i):
    r = s = 0
    while True:
        x = b[i]; i += 1; r |= (x & 0x7f) << s; s += 7
        if x < 0x80:
            return r, i
i, f = 0, {}
while i < len(b):
    k, i = varint(i)
    n, w = k >> 3, k & 7
    if w == 0:
        v, i = varint(i)
    elif w == 2:
        l, i = varint(i); v = b[i:i + l]; i += l
    elif w == 1:
        v = b[i:i + 8]; i += 8
    elif w == 5:
        v = b[i:i + 4]; i += 4
    else:
        sys.exit("apex_manifest.pb: wire type %d" % w)
    f.setdefault(n, []).append(v)
# ApexManifest: 1 name, 8 requireNativeLibs
name = f[1][0].decode()
req = [x.decode() for x in f.get(8, [])]
if req:
    print(name, name.replace(".", "_"), " ".join(req))
PYEOF
done
[ -s "$OUT/oneos-apex-requires.txt" ] && echo "built $OUT/oneos-apex-requires.txt ($(wc -l < "$OUT/oneos-apex-requires.txt") payloads with native requirements)" || rm -f "$OUT/oneos-apex-requires.txt"

# Calls into OneOS's helper classes must reach methods the jar defines: a patcher
# that overwrote another's helper (eleventh CN run: OneOSVivoFeatures.listed gone,
# the zygote died at boot) fails the build here instead of on the phone.
RJ=""
for j in "$OUT"/*_patched.jar "$OUT"/oneos-telephony.jar; do [ -f "$j" ] && RJ="$RJ $j"; done
[ -z "$RJ" ] || python3 -I "$ROOT/scripts/check-oneos-refs.py" "$BT/dexdump" $RJ
