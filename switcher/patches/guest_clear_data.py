"""Make "Clear data" / "Clear cache" work in the guest (oneos-oneui51 0.2.1).

guest_storage_guards drops the host-installd clearAppData call (it would wipe One UI 9's real
/data). On its own that leaves the guest's clear buttons doing nothing: app data persisted, and
an app that clears itself (WhatsApp) hit a wall and crash-looped. This patch makes the guest's
Installer.clearAppData ALSO record the request for the guest's own staged tree. It injects, at the
top of the method, a call to OneOSGuestClear.request(packageName, userId, flags) and copies the
helper class in beside Installer. A root keeper in the host namespace (oneos_switch.sh,
oneos_clear_keep) reads the request from /data/system/oneos_clearq and does the wipe on the staged
CE/DE dirs, honouring the storage and cache-only flags, never touching the phone's real /data.

The guard's nop stays (no host wipe); this only adds the request emit. Runs after
guest_storage_guards.py. A tree without Installer.clearAppData, or already carrying this patch, is
left alone (a note on stderr, nothing on stdout, exit 0) so make-overlays.sh (set -e) still builds.

Usage: guest_clear_data.py <smali root dir> [helper smali]
Prints the smali_* directories (dex files) it changed, one per line.
"""
import os
import re
import shutil
import sys

INSTALLER_REL = os.path.join("com", "android", "server", "pm", "Installer.smali")
HELPER = "Lcom/android/server/pm/OneOSGuestClear;"
# clearAppData(uuid, packageName, userId, flags, ceDataInode): p2=packageName, p3=userId, p4=flags.
METHOD = re.compile(
    r"^\.method public (?:final )?clearAppData\(Ljava/lang/String;Ljava/lang/String;IIJ\)V$")
CALL = [
    "    # OneOS: record the clear for the guest's staged tree; the host keeper wipes it (guest_clear_data.py).",
    "    invoke-static {p2, p3, p4}, " + HELPER + "->request(Ljava/lang/String;II)V",
    "",
]


def one(root, rel):
    hits = [os.path.join(d, f) for d, _, fs in os.walk(root) for f in fs
            if os.path.join(d, f).endswith(os.sep + rel)]
    return hits[0] if len(hits) == 1 else None


def main(root, helper_smali=None):
    inst = one(root, INSTALLER_REL)
    if not inst:
        print("guest_clear_data: no Installer.smali; left alone", file=sys.stderr)
        return
    lines = open(inst, encoding="utf-8").read().split("\n")
    if any(HELPER in l for l in lines):
        print("guest_clear_data: already applied", file=sys.stderr)
        return
    starts = [i for i, l in enumerate(lines) if METHOD.match(l)]
    if len(starts) != 1:
        print("guest_clear_data: clearAppData(...IIJ)V not found exactly once; left alone", file=sys.stderr)
        return

    # Insert the request-emit right before the first body line (a .line or an opcode), i.e. after the
    # method's leading directives (.locals / .registers / .param / .annotation .. .end annotation / .prologue).
    j = starts[0] + 1
    in_anno = False
    while j < len(lines):
        s = lines[j].strip()
        if s.startswith(".annotation"):
            in_anno = True
            j += 1
            continue
        if in_anno:
            if s == ".end annotation":
                in_anno = False
            j += 1
            continue
        if s == "" or s.startswith((".locals", ".registers", ".param", ".prologue")):
            j += 1
            continue
        break
    if j >= len(lines) or lines[j].strip() == ".end method":
        sys.exit("guest_clear_data: could not find the clearAppData body")
    lines[j:j] = CALL
    open(inst, "w", encoding="utf-8").write("\n".join(lines))

    # Helper class, in the same dex as Installer (beside it).
    dst = os.path.join(os.path.dirname(inst), "OneOSGuestClear.smali")
    src = helper_smali or os.path.join(os.path.dirname(os.path.abspath(__file__)), "OneOSGuestClear.smali")
    shutil.copyfile(src, dst)

    print("guest_clear_data: clearAppData records a request; the host keeper wipes the staged data",
          file=sys.stderr)
    print(os.path.relpath(inst, root).split(os.sep)[0])


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
