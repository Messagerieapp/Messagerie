package fr.louis.modevoiture;

import android.app.NotificationManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.net.Uri;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

/** Envoi direct au serveur de l'utilisateur, comme la réponse rapide des notifications. */
final class Envoi {
  interface Done {
    void on(boolean ok);
  }

  private Envoi() {}

  static void send(Context ctx, MessageVoiture m, String text, Done done) {
    if (m.test) {
      done.on(true);
      return;
    }
    Context c = ctx.getApplicationContext();
    // même identifiant à chaque essai : le serveur n'enregistre le message qu'une fois
    String txn = "v" + System.currentTimeMillis();
    new Thread(() -> {
      boolean ok = false;
      SharedPreferences p = c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
      String token = p.getString("flutter.token", null);
      String hs = p.getString("flutter.hs", null);
      if (token != null && hs != null) {
        String room = hs.replaceFirst("/+$", "") + "/_matrix/client/v3/rooms/" + Uri.encode(m.room);
        for (int i = 0; i < 3 && !ok; i++) {
          try {
            if (i > 0) Thread.sleep(2000);
            String body = new JSONObject().put("msgtype", "m.text").put("body", text).toString();
            int code = call("PUT", room + "/send/m.room.message/" + txn, token, body);
            ok = code < 300;
            if (code >= 400 && code < 500 && code != 429) break;
          } catch (Exception ignored) {
          }
        }
        if (ok) {
          try { // a répondu : lu partout, notification retirée
            call("POST", room + "/receipt/m.read/" + Uri.encode(m.event), token, "{}");
          } catch (Exception ignored) {
          }
        }
      }
      boolean sent = ok;
      Voiture.main.post(() -> {
        if (sent) {
          NotificationManager nm = c.getSystemService(NotificationManager.class);
          if (nm != null) nm.cancel(m.notif);
        }
        done.on(sent);
      });
    }).start();
  }

  private static int call(String method, String url, String token, String body) throws Exception {
    HttpURLConnection h = (HttpURLConnection) new URL(url).openConnection();
    try {
      h.setRequestMethod(method);
      h.setConnectTimeout(8000);
      h.setReadTimeout(8000);
      h.setDoOutput(true);
      h.setRequestProperty("Authorization", "Bearer " + token);
      h.setRequestProperty("Content-Type", "application/json");
      try (OutputStream o = h.getOutputStream()) {
        o.write(body.getBytes(StandardCharsets.UTF_8));
      }
      return h.getResponseCode();
    } finally {
      h.disconnect();
    }
  }
}
