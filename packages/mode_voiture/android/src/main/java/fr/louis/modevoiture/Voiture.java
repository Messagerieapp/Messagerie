package fr.louis.modevoiture;

import android.Manifest;
import android.annotation.SuppressLint;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothClass;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.speech.SpeechRecognizer;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** Réglages, voiture reliée ou non, et file des messages à lire (fil principal uniquement). */
public final class Voiture {
  /** L'appli y met de quoi libérer puis reprendre le micro (« Ok Claude »). */
  public interface Micro {
    void busy(boolean busy);
  }

  public static Micro micro;

  static final Handler main = new Handler(Looper.getMainLooper());
  private static final ArrayDeque<MessageVoiture> queue = new ArrayDeque<>();
  private static final LinkedHashSet<String> seen = new LinkedHashSet<>();
  /** Un lecteur (service ou bandeau) vide la file en ce moment. */
  private static boolean reading = false;
  private static long lastStep = 0;

  private Voiture() {}

  static SharedPreferences prefs(Context c) {
    return c.getSharedPreferences("mode_voiture", Context.MODE_PRIVATE);
  }

  static boolean bluetoothAllowed(Context c) {
    return Build.VERSION.SDK_INT < 31
        || c.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED;
  }

  static boolean micAllowed(Context c) {
    return c.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED;
  }

  /** Réponse à la voix possible : réglage, micro, affichage par-dessus, reconnaissance vocale présente. */
  static boolean replyReady(Context c) {
    return prefs(c).getBoolean("reply", false)
        && micAllowed(c)
        && Settings.canDrawOverlays(c)
        && SpeechRecognizer.isRecognitionAvailable(c);
  }

  @SuppressLint("MissingPermission")
  private static Set<BluetoothDevice> bonded(Context c) {
    try {
      BluetoothManager m = (BluetoothManager) c.getSystemService(Context.BLUETOOTH_SERVICE);
      BluetoothAdapter a = m == null ? null : m.getAdapter();
      Set<BluetoothDevice> s = a == null || !bluetoothAllowed(c) ? null : a.getBondedDevices();
      return s == null ? Collections.emptySet() : s;
    } catch (Exception e) {
      return Collections.emptySet();
    }
  }

  @SuppressLint("MissingPermission")
  static List<Map<String, Object>> devices(Context c) {
    List<Map<String, Object>> out = new ArrayList<>();
    for (BluetoothDevice d : bonded(c)) {
      Map<String, Object> m = new HashMap<>();
      BluetoothClass k = d.getBluetoothClass();
      int type = k == null ? 0 : k.getDeviceClass();
      m.put("address", d.getAddress());
      m.put("name", d.getName() == null ? d.getAddress() : d.getName());
      m.put("car", type == BluetoothClass.Device.AUDIO_VIDEO_CAR_AUDIO || type == BluetoothClass.Device.AUDIO_VIDEO_HANDSFREE);
      out.add(m);
    }
    return out;
  }

  /** La voiture choisie est-elle reliée, avec le son qui passe par elle ? */
  @SuppressLint("MissingPermission")
  static boolean inCar(Context c) {
    Set<String> cars = prefs(c).getStringSet("cars", Collections.emptySet());
    if (cars.isEmpty()) return false;
    AudioManager am = (AudioManager) c.getSystemService(Context.AUDIO_SERVICE);
    if (am == null) return false;
    Set<String> outputs = new HashSet<>();
    for (AudioDeviceInfo i : am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
      int t = i.getType();
      if (t != AudioDeviceInfo.TYPE_BLUETOOTH_A2DP && t != AudioDeviceInfo.TYPE_BLUETOOTH_SCO && t != 26 /* BLE_HEADSET */) continue;
      outputs.add(String.valueOf(i.getProductName()));
      if (Build.VERSION.SDK_INT >= 28) outputs.add(i.getAddress());
    }
    if (outputs.isEmpty()) return false;
    for (BluetoothDevice d : bonded(c)) {
      if (!cars.contains(d.getAddress())) continue;
      if (outputs.contains(d.getAddress()) || (d.getName() != null && outputs.contains(d.getName()))) return true;
      // le nom affiché peut différer : Android sait dire si l'appareil est relié, sans l'exposer officiellement
      try {
        if (Boolean.TRUE.equals(BluetoothDevice.class.getMethod("isConnected").invoke(d))) return true;
      } catch (Throwable ignored) {
      }
    }
    return false;
  }

  static boolean inCall(Context c) {
    AudioManager am = (AudioManager) c.getSystemService(Context.AUDIO_SERVICE);
    return am != null && am.getMode() != AudioManager.MODE_NORMAL;
  }

  /** Ajoute un message, une seule fois (plusieurs moteurs de l'appli peuvent notifier le même). */
  static void offer(Context ctx, MessageVoiture m, boolean group) {
    Context c = ctx.getApplicationContext();
    if (!m.test) {
      SharedPreferences p = prefs(c);
      if (!p.getBoolean("on", false) || (group && !p.getBoolean("groups", true))) return;
      if (!inCar(c) || inCall(c)) return;
      if (!seen.add(m.event)) return;
      if (seen.size() > 200) seen.remove(seen.iterator().next());
    }
    queue.add(m);
    while (queue.size() > 5) queue.poll(); // une rafale : les derniers seulement
    // filet : un lecteur muet depuis 3 minutes est considéré comme arrêté
    if (!reading || System.currentTimeMillis() - lastStep > 180_000) start(c);
  }

  /** Message suivant, ou null : la lecture est finie. */
  static MessageVoiture next() {
    lastStep = System.currentTimeMillis();
    MessageVoiture m = queue.poll();
    reading = m != null;
    return m;
  }

  private static void start(Context c) {
    reading = true;
    lastStep = System.currentTimeMillis();
    ReponseActivity.shown = false;
    boolean reply = replyReady(c);
    if (reply) {
      try {
        c.startActivity(new Intent(c, ReponseActivity.class)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_ANIMATION));
      } catch (Exception e) {
        reply = false;
      }
    }
    if (!reply) {
      readOnly(c);
    } else {
      // Android a refusé le bandeau sans le dire : on lit quand même
      main.postDelayed(() -> { if (!ReponseActivity.shown) readOnly(c); }, 4000);
    }
  }

  private static void readOnly(Context c) {
    if (LectureService.running) return;
    try {
      Intent i = new Intent(c, LectureService.class);
      if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i); else c.startService(i);
    } catch (Exception e) {
      // démarrage refusé en arrière-plan : lecture directe, tant que l'appli est réveillée
      new Lecteur(c, null).run(() -> {});
    }
  }
}
