package com.android.server.pm;

import java.io.File;
import java.io.FileOutputStream;

/**
 * OneOS: make "Clear data" and "Clear cache" actually work in the guest (oneos-oneui51 0.2.1).
 *
 * guest_storage_guards drops every host-installd clear/destroy call, because the only installd is One UI 9's
 * and it would act on the phone's real /data. So in the guest those Settings buttons silently did nothing:
 * app data persisted, and an app that clears itself (WhatsApp) hit a wall and crash-looped. The guest's
 * system_server runs as uid 1000 and cannot delete the app-owned staged dirs itself (DAC), and there is no
 * guest-namespace installd to ask.
 *
 * Installer.clearAppData calls {@link #request} (guest_clear_data.py injects the call) instead of reaching the
 * host installd. It drops a request file "&lt;userId&gt;@&lt;flags&gt;@&lt;pkg&gt;" in {@link #QUEUE}, which is in
 * the guest's /data/system -- shared with the host namespace, where the staged tree lives at $STAGE/data. The
 * host-side keeper in oneos_switch.sh (oneos_clear_keep), running as root there, reads the request and wipes the
 * staged CE/DE dirs honouring the storage and cache-only flags, never touching the phone's real /data.
 *
 * Every call catches Throwable and never throws: a failure here must not take system_server down; it only means
 * the clear does nothing, exactly as before this patch.
 */
public final class OneOSGuestClear {
    /** The request queue the host-side clear keeper watches. In the guest's /data/system (shared with the host). */
    private static final String QUEUE = "/data/system/oneos_clearq";

    private OneOSGuestClear() {
    }

    /**
     * Record a clear-data/clear-cache request for the host keeper to carry out.
     *
     * @param pkg    the package whose data is being cleared
     * @param userId the Android user id (CE/DE path component)
     * @param flags  installd storage flags: STORAGE_DE 0x1, STORAGE_CE 0x2, CLEAR_CACHE_ONLY 0x100,
     *               CLEAR_CODE_CACHE_ONLY 0x200
     */
    public static void request(String pkg, int userId, int flags) {
        if (pkg == null || pkg.isEmpty()) {
            return;
        }
        // The filename encodes the request; a package name never holds these, but reject them defensively.
        if (pkg.indexOf('/') >= 0 || pkg.indexOf('@') >= 0) {
            return;
        }
        try {
            File dir = new File(QUEUE);
            dir.mkdirs();
            StringBuilder name = new StringBuilder();
            name.append(userId);
            name.append('@');
            name.append(flags);
            name.append('@');
            name.append(pkg);
            File req = new File(dir, name.toString());
            // Create/refresh the request file (empty); the keeper deletes it once the wipe is done.
            new FileOutputStream(req).close();
        } catch (Throwable t) {
            // never break clearAppData
        }
    }
}
