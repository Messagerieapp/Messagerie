package fr.louis.bandeau;

import android.content.Context;
import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Présent dans tous les moteurs Flutter, y compris celui qui affiche les notifications appli fermée. */
public class BandeauPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private MethodChannel channel;
    private Context context;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "fr.louis.bandeau");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        if ("possible".equals(call.method)) {
            result.success(Bandeau.possible(context));
        } else if ("finDans".equals(call.method)) {
            Number id = call.argument("id");
            Number ms = call.argument("ms");
            if (id != null && ms != null) Bandeau.finDans(context, id.intValue(), ms.longValue());
            result.success(null);
        } else {
            result.notImplemented();
        }
    }
}
