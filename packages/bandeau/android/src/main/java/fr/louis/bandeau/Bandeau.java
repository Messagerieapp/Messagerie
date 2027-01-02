package fr.louis.bandeau;

import android.app.KeyguardManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.content.ComponentName;
import android.content.Context;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PersistableBundle;
import android.os.PowerManager;
import android.service.notification.StatusBarNotification;
import java.util.HashMap;
import java.util.Map;

/**
 * Durée du bandeau de notification. Android le retire de lui-même au bout de 5 s environ et n'offre pas de
 * réglage par appli, mais il laisse en place une notification « prioritaire » (fullScreenIntent). On s'en sert
 * téléphone déverrouillé seulement. Cinq secondes avant la fin choisie, la même notification est reposée sans
 * priorité, sur un canal sans son : Android reprend alors son compte à rebours habituel et replie le bandeau.
 * (La reposer « silencieuse » la replierait aussi, mais couperait une réponse en train d'être écrite dans le
 * bandeau. Ici Android attend la fin de la réponse, et ne la remontre pas si on l'a balayée vers le haut.)
 */
public final class Bandeau {
    /** Canal de la notification reposée : bandeau permis, ni son ni vibration. */
    public static final String CANAL = "messages_suite";
    /** Une fois la priorité retirée, Android garde encore le bandeau sa durée habituelle. */
    private static final long ANDROID_MS = 5_000;
    private static final int JOB_BASE = 0x42000000;
    private static final int FLAG_FSI_REFUSE = 0x00004000; // Notification.FLAG_FSI_REQUESTED_BUT_DENIED (Android 14)
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final Map<Integer, Long> FINS = new HashMap<>();

    private Bandeau() {}

    /** Écran allumé et déverrouillé. Sinon jamais de fullScreenIntent : il ouvrirait l'appli tout seul. */
    public static boolean possible(Context ctx) {
        try {
            if (Build.VERSION.SDK_INT < 26) return false;
            PowerManager pm = ctx.getSystemService(PowerManager.class);
            KeyguardManager km = ctx.getSystemService(KeyguardManager.class);
            return pm != null && km != null && pm.isInteractive() && !km.isKeyguardLocked();
        } catch (Throwable t) {
            return false;
        }
    }

    /** Bandeau de la notification [id] replié dans [total] ms. Un nouveau message de la même conversation repart à zéro. */
    public static void finDans(Context context, final int id, long total) {
        final long ms = Math.max(1_000, total - ANDROID_MS);
        final Context ctx = context.getApplicationContext();
        final long at = System.currentTimeMillis() + ms;
        synchronized (FINS) {
            FINS.put(id, at);
        }
        MAIN.postDelayed(() -> fin(ctx, id, at), ms);
        // appli fermée : Android met son processus en pause au bout de quelques secondes ; une tâche le garde éveillé
        try {
            PersistableBundle x = new PersistableBundle();
            x.putInt("id", id);
            x.putLong("at", at);
            JobInfo.Builder b = new JobInfo.Builder(JOB_BASE | (id & 0xFFFFFF), new ComponentName(ctx, FinBandeauJob.class))
                    .setExtras(x);
            if (Build.VERSION.SDK_INT >= 31) b.setExpedited(true);
            else b.setOverrideDeadline(0);
            JobScheduler js = ctx.getSystemService(JobScheduler.class);
            if (js.schedule(b.build()) != JobScheduler.RESULT_SUCCESS && Build.VERSION.SDK_INT >= 31) {
                js.schedule(b.setExpedited(false).setOverrideDeadline(0).build());
            }
        } catch (Throwable ignored) {
        }
    }

    static void fin(Context ctx, int id, long at) {
        synchronized (FINS) {
            Long prevu = FINS.get(id);
            if (prevu != null && prevu != at) return; // un message plus récent a relancé la durée
            FINS.put(id, 0L); // fait : le minuteur et la tâche ne la reposent pas deux fois
        }
        replier(ctx, id);
    }

    /** Même notification, sans priorité ni son : Android la replie tout seul. */
    static void replier(Context ctx, int id) {
        try {
            NotificationManager nm = ctx.getSystemService(NotificationManager.class);
            for (StatusBarNotification sbn : nm.getActiveNotifications()) {
                if (sbn.getId() != id) continue;
                Notification n = sbn.getNotification();
                // permission « plein écran » refusée : Android a mis ce drapeau à la place de l'intention
                if (n.fullScreenIntent == null && (n.flags & FLAG_FSI_REFUSE) == 0) continue; // déjà fait, ou jamais prolongée
                NotificationChannel c = new NotificationChannel(CANAL, "Messages (fin du bandeau, sans son)", NotificationManager.IMPORTANCE_HIGH);
                c.setSound(null, null);
                c.enableVibration(false);
                nm.createNotificationChannel(c);
                Notification suite = Notification.Builder.recoverBuilder(ctx, n)
                        .setFullScreenIntent(null, false)
                        .setChannelId(CANAL)
                        .setOnlyAlertOnce(!possible(ctx)) // verrouillé entre-temps : ne pas rallumer l'écran
                        .build();
                suite.flags &= ~FLAG_FSI_REFUSE;
                nm.notify(sbn.getTag(), id, suite);
            }
        } catch (Throwable ignored) {
        }
    }
}
