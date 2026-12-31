package fr.modepodcast.tv;

import android.content.Context;
import android.content.SharedPreferences;
import android.view.KeyEvent;

/** Réglages de l'appli, avec des valeurs par défaut qui marchent sans rien toucher. */
final class Prefs {
    static final int[] HOLD_MS = {600, 1000, 1500, 2000};
    static final String[] HOLD_LABELS = {"Court (0,6 s)", "Normal (1 s)", "Long (1,5 s)", "Très long (2 s)"};

    static final int[] COLORS = {0xFF000000, 0xFF04060F, 0xFF120000};
    static final String[] COLOR_LABELS = {"Noir total", "Bleu nuit", "Rouge nuit"};

    static final int[] OPACITY = {100, 95, 85, 70};
    static final String[] OPACITY_LABELS = {"100 % (noir complet)", "95 %", "85 %", "70 % (on devine l'image)"};

    static final int[] TIMER_MIN = {0, 15, 30, 45, 60, 90, 120};
    static final String[] TIMER_LABELS = {"Désactivée", "15 min", "30 min", "45 min", "1 h", "1 h 30", "2 h"};

    private final SharedPreferences sp;

    Prefs(Context c) { sp = c.getSharedPreferences("reglages", Context.MODE_PRIVATE); }

    int key()           { return sp.getInt("key", KeyEvent.KEYCODE_MENU); }
    int holdIndex()     { return sp.getInt("hold", 1); }
    int colorIndex()    { return sp.getInt("color", 0); }
    int opacityIndex()  { return sp.getInt("opacity", 0); }
    int timerIndex()    { return sp.getInt("timer", 0); }
    boolean showHint()  { return sp.getBoolean("hint", true); }
    boolean playPassesThrough() { return sp.getBoolean("playpass", true); }

    int holdMs()  { return HOLD_MS[clamp(holdIndex(), HOLD_MS.length)]; }
    int timerMin() { return TIMER_MIN[clamp(timerIndex(), TIMER_MIN.length)]; }
    int overlayColor() {
        int base = COLORS[clamp(colorIndex(), COLORS.length)] & 0x00FFFFFF;
        int alpha = Math.round(OPACITY[clamp(opacityIndex(), OPACITY.length)] * 2.55f);
        return (alpha << 24) | base;
    }

    void setInt(String k, int v) { sp.edit().putInt(k, v).apply(); }
    void setBool(String k, boolean v) { sp.edit().putBoolean(k, v).apply(); }

    static int clamp(int i, int n) { return i < 0 || i >= n ? 0 : i; }

    static String keyName(int code) {
        switch (code) {
            case KeyEvent.KEYCODE_MENU: return "Menu (☰)";
            case KeyEvent.KEYCODE_MEDIA_REWIND: return "Retour rapide (⏪)";
            case KeyEvent.KEYCODE_MEDIA_FAST_FORWARD: return "Avance rapide (⏩)";
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE: return "Lecture/Pause (⏯)";
            case KeyEvent.KEYCODE_DPAD_CENTER: return "OK (centre)";
            case KeyEvent.KEYCODE_DPAD_UP: return "Haut";
            case KeyEvent.KEYCODE_DPAD_DOWN: return "Bas";
            case KeyEvent.KEYCODE_DPAD_LEFT: return "Gauche";
            case KeyEvent.KEYCODE_DPAD_RIGHT: return "Droite";
            case KeyEvent.KEYCODE_BACK: return "Retour (↩)";
            default:
                String s = KeyEvent.keyCodeToString(code);
                return s.startsWith("KEYCODE_") ? s.substring(8) : s;
        }
    }
}
