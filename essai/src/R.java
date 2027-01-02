package essai.bandeau;
import android.app.*; import android.content.*; import android.util.Log; import fr.louis.bandeau.Bandeau;
public class R extends BroadcastReceiver {
  public void onReceive(Context c, Intent i) {
    String cmd = i.getStringExtra("cmd"); int id = i.getIntExtra("id", 1); int s = i.getIntExtra("s", 0);
    NotificationManager nm = c.getSystemService(NotificationManager.class);
    if ("etat".equals(cmd)) { Log.i("ESSAI", "possible=" + Bandeau.possible(c) + " actives=" + nm.getActiveNotifications().length); return; }
    if ("vide".equals(cmd)) { nm.cancelAll(); return; }
    NotificationChannel ch = new NotificationChannel("m", "Messages", NotificationManager.IMPORTANCE_HIGH); nm.createNotificationChannel(ch);
    PendingIntent open = PendingIntent.getActivity(c, id, new Intent(c, A.class), PendingIntent.FLAG_IMMUTABLE);
    PendingIntent rep = PendingIntent.getBroadcast(c, 99, new Intent(c, R.class).putExtra("cmd", "etat"), PendingIntent.FLAG_MUTABLE);
    Person p = new Person.Builder().setName("Marie").build();
    Notification.Builder b = new Notification.Builder(c, "m").setSmallIcon(android.R.drawable.ic_dialog_email).setContentIntent(open).setAutoCancel(true)
      .setCategory("msg").setWhen(System.currentTimeMillis())
      .setStyle(new Notification.MessagingStyle(new Person.Builder().setName("Moi").build()).addMessage("Coucou " + id, System.currentTimeMillis(), p))
      .addAction(new Notification.Action.Builder(null, "Marquer comme lu", open).build())
      .addAction(new Notification.Action.Builder(null, "Répondre", rep).addRemoteInput(new RemoteInput.Builder("t").setLabel("Ta reponse").build()).build());
    boolean tenir = s > 0 && Bandeau.possible(c);
    if (tenir) b.setFullScreenIntent(open, true);
    nm.notify(id, b.build());
    if (tenir) Bandeau.finDans(c, id, s * 1000L);
    Log.i("ESSAI", "poste id=" + id + " s=" + s + " tenir=" + tenir);
  }
}
