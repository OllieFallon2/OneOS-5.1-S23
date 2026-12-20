"""The guest's own face, under the throwaway secure user One UI never owns (oneos-oneui51 fork).

The face sibling of guest_fp_own.py. The guest drives the phone's AOSP AIDL face HAL
(android.hardware.biometrics.face.IFace/default, Samsung's FaceProvider behind it), and One UI owns
user 0: dumpsys face shows One UI's faces under "current User : 0", so a face enrolled in the guest
collides with One UI's own face data and cannot be kept apart or freely removed.

guest_fp_own.py already does the lock/gatekeeper work that is biometric-agnostic: OneOSGuestFp enrols a
throwaway gatekeeper user (uid 90) with the guest PIN and hands back a real HardwareAuthToken, and its
mapUser(I)I turns user 0 into uid 90. Face enrolment uses that same HAT, so this patch needs only the one
remaining hook, the face mirror of guest_fp_own's hook 3:

  * FaceStartUserClient.startHalOperation, at createSession: mapUser(userId) turns user 0 into uid 90, so
    the guest's face templates are stored and matched in that user's own folder, never One UI's User_0.

Depends on guest_fp_own.py having run (it supplies OneOSGuestFp and the uid-90 HAT). Runs AFTER it. A tree
without OneOSGuestFp or without FaceStartUserClient, or one already carrying this patch, is left alone:
a note on stderr, nothing on stdout, exit 0, so make-overlays.sh (set -e) still builds the image.

Usage: guest_face_own.py <smali root dir>
Prints the smali_* directories (dex files) it changed, one per line.
"""
import os
import re
import sys

HELPER_REL = os.path.join("com", "android", "server", "locksettings", "OneOSGuestFp.smali")
FSU_REL = os.path.join("com", "android", "server", "biometrics", "sensors", "face", "aidl",
                       "FaceStartUserClient.smali")

FP = "Lcom/android/server/locksettings/OneOSGuestFp;"
MARK = "# OneOS face-own:"
# Applied-marker: the mapUser call is an instruction (survives apktool's dex round-trip, unlike the comment)
# and is unique to FaceStartUserClient, so its presence means this patch already ran.
MAP_CALL = FP + "->mapUser(I)I"

# The createSession interface line whose user id we remap. Non-range invoke, four registers:
#   {objReg, sensorIdReg, userIdReg, callbackReg}. createSession(sensorId, userId, callback), so the
# userId is the THIRD register in the brace list. Parsed (not hardcoded) because the face client may
# allocate registers differently from the fingerprint one.
CREATESESSION = re.compile(
    r"^\s*invoke-interface \{([^}]*)\}, "
    r"Landroid/hardware/biometrics/face/IFace;->createSession\(IIL"
    r"android/hardware/biometrics/face/ISessionCallback;\)"
    r"Landroid/hardware/biometrics/face/ISession;\s*$",
    re.MULTILINE)

REG = re.compile(r"^[vp]\d+$")


def one(root, rel):
    hits = [os.path.join(d, f) for d, _, fs in os.walk(root) for f in fs
            if os.path.join(d, f).endswith(os.sep + rel)]
    return hits[0] if len(hits) == 1 else None


def smali_dir(path, root):
    """The smali_classesN (or smali) directory a file lives in, relative to root."""
    return os.path.relpath(path, root).split(os.sep)[0]


def main(root):
    helper = one(root, HELPER_REL)
    fsu = one(root, FSU_REL)
    if not helper:
        print("guest_face_own: OneOSGuestFp absent (run guest_fp_own.py first); left alone", file=sys.stderr)
        return
    if not fsu:
        print("guest_face_own: no FaceStartUserClient; left alone", file=sys.stderr)
        return
    text = open(fsu, encoding="utf-8").read()
    if MAP_CALL in text:
        print("guest_face_own: already applied", file=sys.stderr)
        return

    hits = list(CREATESESSION.finditer(text))
    if len(hits) != 1:
        sys.exit(f"guest_face_own: IFace.createSession found {len(hits)} times, expected once")
    m = hits[0]
    regs = [r.strip() for r in m.group(1).split(",")]
    if len(regs) != 4 or not all(REG.match(r) for r in regs):
        sys.exit(f"guest_face_own: unexpected createSession registers {m.group(1)!r}")
    user = regs[2]  # objReg, sensorIdReg, userIdReg, callbackReg
    # mapUser's {user} invoke form needs a v0-v15 register; a p-register or v16+ would not encode.
    if not user.startswith("v") or int(user[1:]) > 15:
        sys.exit(f"guest_face_own: userId register {user} not usable for a mapUser remap")

    block = (
        f"    {MARK} the guest's face lives under a throwaway user, not One UI's user 0 (guest_face_own.py).\n"
        f"    invoke-static {{{user}}}, {FP}->mapUser(I)I\n\n"
        f"    move-result {user}\n\n"
    )
    line_start = text.rfind("\n", 0, m.start()) + 1
    text = text[:line_start] + block + text[line_start:]
    open(fsu, "w", encoding="utf-8").write(text)

    print("guest_face_own: the guest enrols its own face under a throwaway secure user (uid 90)",
          file=sys.stderr)
    print(smali_dir(fsu, root))


if __name__ == "__main__":
    main(sys.argv[1])
