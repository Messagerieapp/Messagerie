package fr.louis.modevoiture;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;

/** Lecture seule, le temps des messages en attente (Android coupe le son d'une appli invisible sans service). */
public class LectureService extends Service {
  private static final String CHANNEL = "voiture";
  private static final int NOTIF = 7421;
  static boolean running = false;
  private Lecteur lecteur;

  @Override
  public IBinder onBind(Intent i) {
    return null;
  }

  @Override
  public int onStartCommand(Intent intent, int flags, int startId) {
    try {
      foreground();
    } catch (Exception e) {
      // refus d'Android : on lit quand même, sans service au premier plan
    }
    if (intent != null && "stop".equals(intent.getAction())) {
      if (lecteur != null) lecteur.stop(); else end();
      return START_NOT_STICKY;
    }
    if (lecteur == null) {
      running = true;
      lecteur = new Lecteur(this, null);
      lecteur.run(this::end);
    }
    return START_NOT_STICKY;
  }

  private void foreground() {
    NotificationManager nm = getSystemService(NotificationManager.class);
    Notification.Builder b;
    if (Build.VERSION.SDK_INT >= 26) {
      nm.createNotificationChannel(new NotificationChannel(CHANNEL, "Mode voiture", NotificationManager.IMPORTANCE_LOW));
      b = new Notification.Builder(this, CHANNEL);
    } else {
      b = new Notification.Builder(this);
    }
    PendingIntent stop = PendingIntent.getService(this, 0,
        new Intent(this, LectureService.class).setAction("stop"), PendingIntent.FLAG_IMMUTABLE);
    Notification n = b.setSmallIcon(android.R.drawable.ic_lock_silent_mode_off)
        .setContentTitle("Lecture d'un message")
        .addAction(new Notification.Action.Builder(null, "Arrêter", stop).build())
        .build();
    if (Build.VERSION.SDK_INT >= 29) startForeground(NOTIF, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
    else startForeground(NOTIF, n);
  }

  private void end() {
    running = false;
    lecteur = null;
    stopForeground(true);
    stopSelf();
  }

  @Override
  public void onDestroy() {
    running = false;
    if (lecteur != null) lecteur.stop();
    super.onDestroy();
  }
}
