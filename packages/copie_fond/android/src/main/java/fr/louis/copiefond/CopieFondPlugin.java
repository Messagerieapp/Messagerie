package fr.louis.copiefond;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.os.Build;
import android.os.PersistableBundle;
import android.widget.Toast;
import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Présent dans tous les moteurs Flutter, y compris celui qui traite les boutons des notifications appli fermée. */
public class CopieFondPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
  private MethodChannel channel;
  private Context context;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    context = binding.getApplicationContext();
    channel = new MethodChannel(binding.getBinaryMessenger(), "fr.louis.copie_fond");
    channel.setMethodCallHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    channel.setMethodCallHandler(null);
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    String text = call.argument("text");
    if (!"copy".equals(call.method) || text == null) {
      result.notImplemented();
      return;
    }
    try {
      ClipboardManager cm = (ClipboardManager) context.getSystemService(Context.CLIPBOARD_SERVICE);
      ClipData clip = ClipData.newPlainText("Code", text);
      if (Build.VERSION.SDK_INT >= 24) {
        PersistableBundle extras = new PersistableBundle();
        extras.putBoolean("android.content.extra.IS_SENSITIVE", true);
        clip.getDescription().setExtras(extras);
      }
      cm.setPrimaryClip(clip);
      // Android 13 et plus confirme lui-même la copie
      if (Build.VERSION.SDK_INT < 33) Toast.makeText(context, "Code copié", Toast.LENGTH_SHORT).show();
      result.success(null);
    } catch (Exception e) {
      result.error("copie", e.getMessage(), null);
    }
  }
}
