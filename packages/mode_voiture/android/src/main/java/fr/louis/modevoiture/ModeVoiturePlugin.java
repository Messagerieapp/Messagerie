package fr.louis.modevoiture;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;

/** Présent dans tous les moteurs Flutter, y compris celui réveillé par un push appli fermée. */
public class ModeVoiturePlugin implements FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    PluginRegistry.RequestPermissionsResultListener {
  private static final int REQUEST = 7422;
  private MethodChannel channel;
  private Context context;
  private ActivityPluginBinding binding;
  private MethodChannel.Result waiting;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding b) {
    context = b.getApplicationContext();
    channel = new MethodChannel(b.getBinaryMessenger(), "fr.louis.mode_voiture");
    channel.setMethodCallHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding b) {
    channel.setMethodCallHandler(null);
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    try {
      switch (call.method) {
        case "read":
          Voiture.offer(context, new MessageVoiture(str(call, "who"), str(call, "text"), str(call, "room"), str(call, "event"),
              ((Number) call.argument("notif")).intValue(), yes(call, "canReply"), false), yes(call, "group"));
          result.success(null);
          break;
        case "test":
          Voiture.offer(context, new MessageVoiture("Marie", "Tu arrives vers quelle heure ce soir ?", "", "", 0, true, true), false);
          result.success(null);
          break;
        case "state":
          result.success(state());
          break;
        case "save":
          save(call);
          result.success(null);
          break;
        case "devices":
          result.success(Voiture.devices(context));
          break;
        case "ask":
          ask(yes(call, "mic"), result);
          break;
        case "askOverlay":
          context.startActivity(new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:" + context.getPackageName()))
              .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
          result.success(null);
          break;
        default:
          result.notImplemented();
      }
    } catch (Exception e) {
      result.error("voiture", e.getMessage(), null);
    }
  }

  private static String str(MethodCall c, String k) {
    String s = c.argument(k);
    return s == null ? "" : s;
  }

  private static boolean yes(MethodCall c, String k) {
    return Boolean.TRUE.equals(c.argument(k));
  }

  private Map<String, Object> state() {
    SharedPreferences p = Voiture.prefs(context);
    Map<String, Object> m = new HashMap<>();
    m.put("on", p.getBoolean("on", false));
    m.put("reply", p.getBoolean("reply", false));
    m.put("groups", p.getBoolean("groups", true));
    m.put("cars", new ArrayList<>(p.getStringSet("cars", Collections.emptySet())));
    m.put("bluetooth", Voiture.bluetoothAllowed(context));
    m.put("mic", Voiture.micAllowed(context));
    m.put("overlay", Settings.canDrawOverlays(context));
    return m;
  }

  private void save(MethodCall call) {
    SharedPreferences.Editor e = Voiture.prefs(context).edit();
    for (String k : new String[] {"on", "reply", "groups"}) {
      Boolean v = call.argument(k);
      if (v != null) e.putBoolean(k, v);
    }
    List<String> cars = call.argument("cars");
    if (cars != null) e.putStringSet("cars", new HashSet<>(cars));
    e.apply();
  }

  private void ask(boolean mic, MethodChannel.Result result) {
    if (mic ? Voiture.micAllowed(context) : Voiture.bluetoothAllowed(context)) {
      result.success(true);
      return;
    }
    if (binding == null) {
      result.success(false);
      return;
    }
    if (waiting != null) waiting.success(false);
    waiting = result;
    Activity a = binding.getActivity();
    a.requestPermissions(new String[] {
        mic || Build.VERSION.SDK_INT < 31 ? Manifest.permission.RECORD_AUDIO : Manifest.permission.BLUETOOTH_CONNECT}, REQUEST);
  }

  @Override
  public boolean onRequestPermissionsResult(int code, @NonNull String[] permissions, @NonNull int[] results) {
    if (code != REQUEST) return false;
    MethodChannel.Result r = waiting;
    waiting = null;
    if (r != null) r.success(results.length > 0 && results[0] == PackageManager.PERMISSION_GRANTED);
    return true;
  }

  @Override
  public void onAttachedToActivity(@NonNull ActivityPluginBinding b) {
    binding = b;
    b.addRequestPermissionsResultListener(this);
  }

  @Override
  public void onDetachedFromActivity() {
    if (binding != null) binding.removeRequestPermissionsResultListener(this);
    binding = null;
  }

  @Override
  public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding b) {
    onAttachedToActivity(b);
  }

  @Override
  public void onDetachedFromActivityForConfigChanges() {
    onDetachedFromActivity();
  }
}
