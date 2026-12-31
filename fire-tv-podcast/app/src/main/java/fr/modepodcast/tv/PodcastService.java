package fr.modepodcast.tv;

import android.accessibilityservice.AccessibilityService;
import android.content.Context;
import android.graphics.PixelFormat;
import android.media.AudioManager;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityEvent;
import android.widget.FrameLayout;
import android.widget.TextView;

/**
 * Le cœur de l'appli : repère l'appui long sur la touche choisie et pose un voile noir
 * au-dessus de tout (YouTube continue de jouer, le son aussi).
 * Chaque partie est protégée : si l'affichage du voile échoue, la télécommande continue
 * de fonctionner normalement.
 */
public class PodcastService extends AccessibilityService {
    static volatile PodcastService instance;

    // fenêtre d'accessibilité : pas besoin de la permission « superposition », introuvable sur Fire TV
    private static final int TYPE_ACCESSIBILITY_OVERLAY = 2032;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private WindowManager wm;
    private FrameLayout overlay;
    private WindowManager.LayoutParams params;

    private int heldKey = -1;           // touche de déclenchement en cours d'appui
    private boolean firedThisPress;     // le voile vient d'être posé par cet appui
    private int swallowKey = -1;        // touche dont on avale la fin (repeats + relâchement)

    private final Runnable longPress = new Runnable() {
        @Override public void run() {
            if (heldKey != -1 && overlay == null) {
                firedThisPress = true;
                swallowKey = heldKey;
                show();
            }
        }
    };

    private final Runnable sleepTimer = new Runnable() {
        @Override public void run() { pauseMediaAndLetSleep(); }
    };

    private final Runnable hideHint = new Runnable() {
        @Override public void run() {
            if (overlay != null && overlay.getChildCount() > 0) {
                overlay.getChildAt(0).animate().alpha(0f).setDuration(1500).start();
            }
        }
    };

    @Override protected void onServiceConnected() {
        super.onServiceConnected();
        instance = this;
        wm = (WindowManager) getSystemService(Context.WINDOW_SERVICE);
    }

    @Override public boolean onUnbind(android.content.Intent intent) {
        hide();
        instance = null;
        return super.onUnbind(intent);
    }

    @Override public void onDestroy() {
        hide();
        instance = null;
        super.onDestroy();
    }

    @Override public void onAccessibilityEvent(AccessibilityEvent event) { }
    @Override public void onInterrupt() { }

    boolean isShowing() { return overlay != null; }

    @Override protected boolean onKeyEvent(KeyEvent e) {
        try {
            return handleKey(e);
        } catch (Throwable t) {
            // en cas de souci, on laisse passer la touche : la télécommande ne doit jamais se bloquer
            return false;
        }
    }

    private boolean handleKey(KeyEvent e) {
        final int code = e.getKeyCode();
        final int action = e.getAction();
        final Prefs p = new Prefs(this);

        // fin d'un appui déjà traité (déclenchement ou réveil) : on l'avale en entier
        if (code == swallowKey) {
            if (action == KeyEvent.ACTION_UP) { swallowKey = -1; heldKey = -1; }
            return true;
        }

        // --- voile affiché ---
        if (overlay != null) {
            if (isPassThrough(code, p)) return false;   // volume, muet, lecture/pause : sans rallumer
            if (action == KeyEvent.ACTION_DOWN) {
                hide();
                swallowKey = code;                      // la touche sert seulement à rallumer l'image
            }
            return true;
        }

        // --- voile caché : on guette l'appui long sur la touche choisie ---
        if (code != p.key()) return false;

        if (action == KeyEvent.ACTION_DOWN) {
            if (e.getRepeatCount() == 0) {
                heldKey = code;
                firedThisPress = false;
                handler.removeCallbacks(longPress);
                handler.postDelayed(longPress, p.holdMs());
                return false;                           // un appui court garde son rôle habituel
            }
            // certaines télécommandes envoient des répétitions : elles servent aussi de chrono
            if (!firedThisPress && SystemClock.uptimeMillis() - e.getDownTime() >= p.holdMs()) {
                handler.removeCallbacks(longPress);
                longPress.run();
            }
            return true;                                // pas de répétitions vers l'appli pendant l'appui
        }
        if (action == KeyEvent.ACTION_UP) {
            handler.removeCallbacks(longPress);
            heldKey = -1;
            boolean consumed = firedThisPress;
            firedThisPress = false;
            return consumed;
        }
        return false;
    }

    private static boolean isPassThrough(int code, Prefs p) {
        switch (code) {
            case KeyEvent.KEYCODE_VOLUME_UP:
            case KeyEvent.KEYCODE_VOLUME_DOWN:
            case KeyEvent.KEYCODE_VOLUME_MUTE:
            case KeyEvent.KEYCODE_MUTE:
                return true;
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE:
            case KeyEvent.KEYCODE_MEDIA_PLAY:
            case KeyEvent.KEYCODE_MEDIA_PAUSE:
                return p.playPassesThrough();
            default:
                return false;
        }
    }

    /** Pose le voile. Appelé aussi par le bouton « Essayer » de l'appli. */
    void show() {
        if (overlay != null || wm == null) return;
        Prefs p = new Prefs(this);
        try {
            FrameLayout v = new FrameLayout(this);
            v.setBackgroundColor(p.overlayColor());
            if (p.showHint()) {
                TextView hint = new TextView(this);
                hint.setText("🌙  Mode podcast\nAppuie sur une touche pour rallumer l'image");
                hint.setTextColor(0xFF6B6B6B);
                hint.setTextSize(22);
                hint.setGravity(Gravity.CENTER);
                v.addView(hint, new FrameLayout.LayoutParams(
                        FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.CENTER));
            }
            params = new WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.MATCH_PARENT,
                    TYPE_ACCESSIBILITY_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                            | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                            | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                            | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
                            | WindowManager.LayoutParams.FLAG_FULLSCREEN
                            // évite l'écran de veille avec photos, qui réveillerait
                            | WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
                    PixelFormat.TRANSLUCENT);
            params.gravity = Gravity.TOP | Gravity.START;
            v.setAlpha(0f);
            wm.addView(v, params);
            overlay = v;
            v.animate().alpha(1f).setDuration(800).start();   // fondu doux, pas de flash
            handler.postDelayed(hideHint, 4000);
            int min = p.timerMin();
            if (min > 0) handler.postDelayed(sleepTimer, min * 60_000L);
        } catch (Throwable t) {
            overlay = null;
        }
    }

    void hide() {
        handler.removeCallbacks(sleepTimer);
        handler.removeCallbacks(hideHint);
        handler.removeCallbacks(longPress);
        if (overlay != null && wm != null) {
            try { wm.removeView(overlay); } catch (Throwable ignored) { }
        }
        overlay = null;
    }

    /** Minuterie : met le podcast en pause, garde le noir et laisse la Fire TV se mettre en veille. */
    private void pauseMediaAndLetSleep() {
        try {
            AudioManager am = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
            long now = SystemClock.uptimeMillis();
            am.dispatchMediaKeyEvent(new KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PAUSE, 0));
            am.dispatchMediaKeyEvent(new KeyEvent(now, now, KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PAUSE, 0));
        } catch (Throwable ignored) { }
        try {
            if (overlay != null && params != null) {
                params.flags &= ~WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON;
                wm.updateViewLayout(overlay, params);
            }
        } catch (Throwable ignored) { }
    }
}
