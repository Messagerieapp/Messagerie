package fr.modepodcast.tv;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.PackageManager;
import android.provider.Settings;
import android.text.TextUtils;

/** Vérifie si le service est actif et, si la permission a été donnée une fois, le réactive tout seul. */
final class Activation {
    static String component(Context c) {
        return new ComponentName(c, PodcastService.class).flattenToString();
    }

    static boolean isEnabled(Context c) {
        String list = Settings.Secure.getString(c.getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
        if (list == null) return false;
        String me = component(c);
        String shortMe = c.getPackageName() + "/." + PodcastService.class.getSimpleName();
        for (String s : TextUtils.split(list, ":")) {
            if (s.equalsIgnoreCase(me) || s.equalsIgnoreCase(shortMe)) return true;
        }
        return false;
    }

    static boolean canSelfEnable(Context c) {
        return c.checkCallingOrSelfPermission(android.Manifest.permission.WRITE_SECURE_SETTINGS)
                == PackageManager.PERMISSION_GRANTED;
    }

    /** Ajoute le service à la liste sans retirer ceux déjà activés. */
    static boolean trySelfEnable(Context c) {
        if (isEnabled(c)) return true;
        if (!canSelfEnable(c)) return false;
        try {
            String list = Settings.Secure.getString(c.getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
            String me = component(c);
            String next = TextUtils.isEmpty(list) ? me : list + ":" + me;
            Settings.Secure.putString(c.getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES, next);
            Settings.Secure.putInt(c.getContentResolver(), Settings.Secure.ACCESSIBILITY_ENABLED, 1);
            return true;
        } catch (Exception e) {
            return false;
        }
    }
}
