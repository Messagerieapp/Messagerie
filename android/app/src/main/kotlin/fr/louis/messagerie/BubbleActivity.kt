package fr.louis.messagerie

import android.content.Intent

/**
 * Écran de la mini-fenêtre (bulle Android) : une conversation entière, utilisable par-dessus les
 * autres applis. Même code que l'appli (mêmes canaux), mais un point d'entrée Dart à part.
 */
class BubbleActivity : MainActivity() {
    override val inBubble = true

    override fun getDartEntrypointFunctionName(): String = "bubbleMain"

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        bubbleChannel?.invokeMethod("key", intent.getStringExtra(Bubble.KEY))
    }
}
