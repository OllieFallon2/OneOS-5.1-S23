"""Let the guest delete ITS OWN face when it enrols under the throwaway secure user (oneos-oneui51 fork).

The face sibling of the removal half of guest_fp_own_cleanup.py. guest_no_biometric_remove.py guards every
*RemovalClient.startHalOperation (fingerprint AND face) so the guest can never delete a template from the
phone's sensor, because the session used to be One UI's user 0. With guest_face_own.py the guest's FACE
session is user 90 (createSession remapped), so a face it can enumerate or remove is its own; One UI's User_0
is never reachable through it. This un-guards FaceRemovalClient so Settings can delete a guest face.

SAFETY: only applied when guest_face_own.py has run (FaceStartUserClient carries its "OneOS face-own" marker).
Without the remap the face session is still One UI's user 0, and un-guarding removal would let the guest delete
One UI's real faces, so this patch then does nothing. At runtime the un-guard is gated on OneOSGuestFp.on()
(ONEOS_GUEST_FP_OWN, which face-own rides on); off -> the guard runs exactly as before.

Does NOT touch the face InternalCleanupClient (auto-cleanup of unknown templates): guest_prepare.sh keeps the
guest's own face list (FACE_OWN) instead of replacing it with One UI's, so orphans do not build up, and leaving
that client guarded is the conservative choice (it only ever declines to remove, never removes One UI's faces).

Runs after guest_no_biometric_remove.py and guest_face_own.py. A jar already carrying this, or without the face
remap / the removal client, is left alone: a note on stderr, nothing on stdout, exit 0 (make-overlays.sh set -e).

Usage: guest_face_own_cleanup.py <smali root dir>
Prints the smali_* directories it changed, one per line.
"""
import os
import sys

FP = "Lcom/android/server/locksettings/OneOSGuestFp;"
# guest_face_own.py's remap, as an instruction (survives apktool's dex round-trip, unlike a comment) and unique
# to FaceStartUserClient: its presence means the face session is remapped to user 90, so removal is safe to un-guard.
FACE_REMAP = FP + "->mapUser(I)I"
FSU_REL = os.path.join("com", "android", "server", "biometrics", "sensors", "face", "aidl",
                       "FaceStartUserClient.smali")
REMOVAL_REL = os.path.join("com", "android", "server", "biometrics", "sensors", "face", "aidl",
                           "FaceRemovalClient.smali")
# The guard guest_no_biometric_remove.py inserts: its comment in a fresh build, its first instruction in a
# rebuilt + re-decoded jar (comments are gone then).
REMOVAL_MARK = ("    # OneOS: the sensors are the phone's; a fingerprint or face listed here is One UI's. Never removed.",
                'const-string v0, "BiometricsRemoval"')


def one(root, rel):
    hits = [os.path.join(d, f) for d, _, fs in os.walk(root) for f in fs
            if os.path.join(d, f).endswith(os.sep + rel)]
    return hits[0] if len(hits) == 1 else None


def guard_end(lines, start):
    """Index of the guard's return-void (the first at or after start)."""
    for k in range(start, len(lines)):
        if lines[k].strip() == "return-void":
            return k
    sys.exit("guest_face_own_cleanup: guard has no return-void")


def main(root):
    fsu = one(root, FSU_REL)
    removal = one(root, REMOVAL_REL)
    if not fsu or not removal:
        print("guest_face_own_cleanup: no FaceStartUserClient/FaceRemovalClient; left alone", file=sys.stderr)
        return
    if FACE_REMAP not in open(fsu, encoding="utf-8").read():
        print("guest_face_own_cleanup: face session not remapped (run guest_face_own.py first); left alone",
              file=sys.stderr)
        return

    lines = open(removal, encoding="utf-8").read().split("\n")
    if any(f"{FP}->on()Z" in l for l in lines):
        print("guest_face_own_cleanup: already applied", file=sys.stderr)
        return

    # Find the guard's start: its comment line, else the first guard instruction after the method header.
    idx = [k for k, l in enumerate(lines) if l == REMOVAL_MARK[0]]
    if len(idx) != 1:
        h = [k for k, l in enumerate(lines) if l.startswith(".method") and "startHalOperation()V" in l]
        idx = [k for k, l in enumerate(lines) if h and k > h[0] and l.strip() == REMOVAL_MARK[1]][:1]
    if len(idx) != 1:
        sys.exit(f"guest_face_own_cleanup: removal guard not found once in {removal}")
    s = idx[0]
    e = guard_end(lines, s)

    pre = [
        "    # OneOS face-own: this session is the throwaway user 90; a guest face may be deleted",
        "    # (patches/guest_face_own_cleanup.py).",
        f"    invoke-static {{}}, {FP}->on()Z",
        "",
        "    move-result v0",
        "",
        "    if-nez v0, :oneos_face_own_r_skip",
        "",
    ]
    lines[e + 1:e + 1] = ["", "    :oneos_face_own_r_skip"]
    lines[s:s] = pre + ["    :oneos_face_own_r_guard"]
    open(removal, "w", encoding="utf-8").write("\n".join(lines))

    print("guest_face_own_cleanup: with ONEOS_GUEST_FP_OWN the guest deletes its own face templates",
          file=sys.stderr)
    print(os.path.relpath(removal, root).split(os.sep)[0])


if __name__ == "__main__":
    main(sys.argv[1])
