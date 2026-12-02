package fr.louis.messagerie

import android.app.Activity
import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager

/**
 * « Ok Claude » écran verrouillé : allume l'écran, demande le déverrouillage (empreinte, visage ou code),
 * puis ouvre Claude. Invisible : elle se ferme aussitôt.
 */
class OkClaudeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                    WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD
            )
        }
        try { getSystemService(NotificationManager::class.java)?.cancel(7302) } catch (_: Throwable) {}
        val km = getSystemService(KeyguardManager::class.java)
        if (Build.VERSION.SDK_INT >= 26 && km != null && km.isKeyguardLocked) {
            km.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
                override fun onDismissSucceeded() = open()
                override fun onDismissCancelled() = finish()
                override fun onDismissError() = finish()
            })
        } else {
            open()
        }
    }

    private fun open() {
        @Suppress("DEPRECATION")
        val launch = intent.getParcelableExtra<Intent>("launch")
        if (launch != null) {
            try { startActivity(launch) } catch (_: Exception) {}
        }
        finish()
    }
}
