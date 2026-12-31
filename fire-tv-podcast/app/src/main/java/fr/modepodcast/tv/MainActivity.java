package fr.modepodcast.tv;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.util.Collections;

/**
 * Écran de réglages, pensé pour la télécommande : on se déplace avec les flèches
 * et OK fait défiler les choix. Tout est enregistré tout de suite.
 */
public class MainActivity extends Activity {
    private static final int ACCENT = 0xFF7C9CFF;

    private Prefs prefs;
    private LinearLayout list;
    private TextView status;
    private TextView keyRow;
    private boolean capturingKey;

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        prefs = new Prefs(this);

        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(0xFF0B0D14);
        scroll.setFillViewport(true);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(64), dp(36), dp(64), dp(36));
        scroll.addView(root);

        TextView title = text("🌙  Mode Podcast", 34, Color.WHITE);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);
        TextView sub = text("Garde le son, coupe l'image. Appui long sur ta touche pour le noir, n'importe quelle autre touche pour revenir.", 17, 0xFFB0B6C8);
        sub.setPadding(0, dp(6), 0, dp(18));
        root.addView(sub);

        status = text("", 17, Color.WHITE);
        status.setPadding(dp(20), dp(16), dp(20), dp(16));
        root.addView(status, matchWrap());

        list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        list.setPadding(0, dp(18), 0, 0);
        root.addView(list, matchWrap());

        row("▶  Essayer maintenant", new Runnable() { public void run() { tryNow(); } });

        section("Déclenchement");
        keyRow = row("", new Runnable() { public void run() { startCapture(); } });
        choice("Durée de l'appui", "hold", Prefs.HOLD_LABELS, prefs.holdIndex());

        section("Apparence du noir");
        choice("Couleur", "color", Prefs.COLOR_LABELS, prefs.colorIndex());
        choice("Opacité", "opacity", Prefs.OPACITY_LABELS, prefs.opacityIndex());
        toggle("Petit message au début (disparaît après 4 s)", "hint", prefs.showHint());

        section("Pendant le noir");
        toggle("Lecture/Pause sans rallumer l'image", "playpass", prefs.playPassesThrough());
        TextView vol = text("Le volume et le muet ne rallument jamais l'image.", 15, 0xFF8A90A2);
        vol.setPadding(dp(4), dp(6), 0, 0);
        list.addView(vol);
        choice("Minuterie : pause automatique après", "timer", Prefs.TIMER_LABELS, prefs.timerIndex());

        TextView privacy = text("🔒 L'appli ne lit rien de ce que tu regardes, ne demande aucun compte et n'utilise pas Internet.", 15, 0xFF8A90A2);
        privacy.setPadding(0, dp(26), 0, 0);
        list.addView(privacy);

        setContentView(scroll);
        refreshKeyRow();
    }

    @Override protected void onResume() {
        super.onResume();
        Activation.trySelfEnable(this);
        refreshStatus();
        if (list.getChildCount() > 0) list.getChildAt(0).requestFocus();
    }

    // ---------- statut ----------

    private void refreshStatus() {
        boolean on = Activation.isEnabled(this);
        GradientDrawable bg = new GradientDrawable();
        bg.setCornerRadius(dp(14));
        if (on) {
            bg.setColor(0xFF12301F);
            status.setText("✅  Prêt. Pendant une vidéo, garde la touche " + Prefs.keyName(prefs.key())
                    + " enfoncée pour passer au noir.");
        } else {
            bg.setColor(0xFF3A2A10);
            String ip = ipAddress();
            status.setText("⚠️  Une dernière étape, à faire une seule fois.\n"
                    + "Fire TV ne permet pas d'activer ce genre d'appli depuis ses menus : il faut la commande "
                    + "du fichier « activer-mode-podcast » depuis un ordinateur (2 minutes).\n"
                    + "1. Paramètres → Ma Fire TV → Options pour les développeurs → Débogage ADB : Activé\n"
                    + "   (menu absent ? Ma Fire TV → À propos → clique 7 fois sur le nom de l'appareil)\n"
                    + "2. Sur l'ordinateur, lance le script et tape cette adresse : "
                    + (ip == null ? "(adresse dans Paramètres → Ma Fire TV → À propos → Réseau)" : ip)
                    + "\n3. Accepte la fenêtre qui s'affiche sur la télé. C'est fini.");
        }
        status.setBackground(bg);
    }

    private static String ipAddress() {
        try {
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!ni.isUp() || ni.isLoopback()) continue;
                for (InetAddress a : Collections.list(ni.getInetAddresses())) {
                    if (a instanceof Inet4Address && !a.isLoopbackAddress()) return a.getHostAddress();
                }
            }
        } catch (Exception ignored) { }
        return null;
    }

    private void tryNow() {
        PodcastService s = PodcastService.instance;
        if (s == null) {
            status.setText("ℹ️  Le service n'est pas encore activé : fais l'étape ci-dessus, puis réessaie.\n" + status.getText());
            return;
        }
        s.show();
    }

    // ---------- choix de la touche ----------

    private void startCapture() {
        capturingKey = true;
        keyRow.setText("⌨  Appuie maintenant sur la touche à utiliser…  (Retour pour annuler)");
    }

    private void refreshKeyRow() {
        keyRow.setText("Touche (appui long)   ›   " + Prefs.keyName(prefs.key()));
    }

    @Override public boolean dispatchKeyEvent(KeyEvent e) {
        if (capturingKey) {
            int code = e.getKeyCode();
            if (e.getAction() == KeyEvent.ACTION_UP) {
                capturingKey = false;
                if (code != KeyEvent.KEYCODE_BACK && code != KeyEvent.KEYCODE_HOME
                        && code != KeyEvent.KEYCODE_VOLUME_UP && code != KeyEvent.KEYCODE_VOLUME_DOWN
                        && code != KeyEvent.KEYCODE_VOLUME_MUTE) {
                    prefs.setInt("key", code);
                }
                refreshKeyRow();
                refreshStatus();
            }
            return true;
        }
        return super.dispatchKeyEvent(e);
    }

    // ---------- petites briques d'interface ----------

    private void section(String name) {
        TextView t = text(name.toUpperCase(), 14, ACCENT);
        t.setTypeface(Typeface.DEFAULT_BOLD);
        t.setLetterSpacing(0.08f);
        t.setPadding(dp(4), dp(22), 0, dp(6));
        list.addView(t);
    }

    private TextView row(String label, final Runnable onClick) {
        final TextView t = text(label, 20, Color.WHITE);
        t.setFocusable(true);
        t.setClickable(true);
        t.setPadding(dp(20), dp(14), dp(20), dp(14));
        t.setBackground(rowBg(false));
        t.setOnFocusChangeListener(new View.OnFocusChangeListener() {
            @Override public void onFocusChange(View v, boolean has) {
                t.setBackground(rowBg(has));
                t.animate().scaleX(has ? 1.02f : 1f).scaleY(has ? 1.02f : 1f).setDuration(120).start();
            }
        });
        t.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { onClick.run(); }
        });
        LinearLayout.LayoutParams lp = matchWrap();
        lp.topMargin = dp(6);
        list.addView(t, lp);
        return t;
    }

    private void choice(final String label, final String key, final String[] labels, int current) {
        final int[] idx = {Prefs.clamp(current, labels.length)};
        final TextView[] holder = new TextView[1];
        holder[0] = row(label + "   ›   " + labels[idx[0]], new Runnable() {
            public void run() {
                idx[0] = (idx[0] + 1) % labels.length;
                prefs.setInt(key, idx[0]);
                holder[0].setText(label + "   ›   " + labels[idx[0]]);
            }
        });
    }

    private void toggle(final String label, final String key, boolean current) {
        final boolean[] v = {current};
        final TextView[] holder = new TextView[1];
        holder[0] = row(label + "   ›   " + (v[0] ? "Oui" : "Non"), new Runnable() {
            public void run() {
                v[0] = !v[0];
                prefs.setBool(key, v[0]);
                holder[0].setText(label + "   ›   " + (v[0] ? "Oui" : "Non"));
            }
        });
    }

    private GradientDrawable rowBg(boolean focused) {
        GradientDrawable g = new GradientDrawable();
        g.setCornerRadius(dp(12));
        g.setColor(focused ? 0xFF2A3350 : 0xFF161A26);
        if (focused) g.setStroke(dp(2), ACCENT);
        return g;
    }

    private TextView text(String s, int sp, int color) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(sp);
        t.setTextColor(color);
        t.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        return t;
    }

    private static LinearLayout.LayoutParams matchWrap() {
        return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    private int dp(int v) { return Math.round(v * getResources().getDisplayMetrics().density); }
}
