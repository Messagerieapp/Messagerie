package fr.modepodcast.tv;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Au démarrage ou après une mise à jour : se réactive si Fire OS a coupé le service. */
public class BootReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context c, Intent i) {
        Activation.trySelfEnable(c);
    }
}
