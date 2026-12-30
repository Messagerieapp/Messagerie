package fr.louis.messagerie

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Mesure de l'ouverture vue du téléphone : depuis l'appui sur l'icône, et non depuis le début de notre code.
 * Pendant les 40 premières secondes, un petit fil à part regarde si l'écran est figé et note où (noms de
 * fonctions seulement, jamais de contenu). Tout est facultatif : une erreur ici ne change rien à l'appli.
 */
object Demarrage {
    private const val WATCH_MS = 40_000L
    private const val STALL_MS = 400L

    @Volatile private var openedAt = 0L
    @Volatile private var coldProcess = false
    private val stalls = CopyOnWriteArrayList<Map<String, Any>>()
    @Volatile private var watching: Thread? = null

    /** Ouverture de l'écran principal. */
    fun opened() {
        try {
            openedAt = SystemClock.uptimeMillis()
            // processus né il y a moins de 30 s : c'est cette ouverture (ou presque) qui l'a créé
            coldProcess = openedAt - Process.getStartUptimeMillis() < 30_000
            stalls.clear()
            watch(openedAt)
        } catch (_: Throwable) {}
    }

    private fun watch(start: Long) {
        watching?.interrupt()
        val main = Handler(Looper.getMainLooper())
        val mainThread = Looper.getMainLooper().thread
        watching = Thread {
            try {
                while (SystemClock.uptimeMillis() - start < WATCH_MS) {
                    val asked = SystemClock.uptimeMillis()
                    val answered = java.util.concurrent.CountDownLatch(1)
                    main.post { answered.countDown() }
                    if (!answered.await(STALL_MS, java.util.concurrent.TimeUnit.MILLISECONDS)) {
                        // écran figé : on relève où, plusieurs fois, et on garde l'endroit le plus fréquent
                        val seen = HashMap<String, Int>()
                        while (true) {
                            val at = mainThread.stackTrace.take(8).joinToString(" < ") {
                                it.className.substringAfterLast('.') + "." + it.methodName
                            }
                            seen[at] = (seen[at] ?: 0) + 1
                            if (answered.await(250, java.util.concurrent.TimeUnit.MILLISECONDS)) break
                            if (SystemClock.uptimeMillis() - start > WATCH_MS) break
                        }
                        val top = seen.entries.sortedByDescending { it.value }.take(2).map { "${it.value}x ${it.key}" }
                        if (stalls.size < 12) stalls.add(
                            mapOf("a" to (asked - start).toInt(), "ms" to (SystemClock.uptimeMillis() - asked).toInt(), "ou" to top)
                        )
                    }
                    Thread.sleep(100)
                }
            } catch (_: InterruptedException) {
            } catch (_: Throwable) {}
        }.apply { isDaemon = true; name = "mesure-ouverture"; this.start() }
    }

    /** Temps écoulé depuis l'ouverture (ms), et depuis la naissance du processus si elle date de cette ouverture. */
    fun sinceOpen(): Int {
        if (openedAt == 0L) return 0
        val from = if (coldProcess) minOf(openedAt, Process.getStartUptimeMillis()) else openedAt
        return (SystemClock.uptimeMillis() - from).toInt()
    }

    fun info(ctx: Context): Map<String, Any> = mapOf(
        "neuf" to coldProcess,
        "avantEcran" to if (coldProcess) (openedAt - Process.getStartUptimeMillis()).toInt() else 0,
        "figes" to stalls.toList(),
        "android" to history(ctx),
    )

    /** Android 15+ : les derniers lancements, chronométrés par Android lui-même depuis l'appui sur l'icône (ms). */
    private fun history(ctx: Context): List<String> {
        if (Build.VERSION.SDK_INT < 35) return emptyList()
        return try {
            val am = ctx.getSystemService(ActivityManager::class.java)
            am.getHistoricalProcessStartReasons(8).map { s ->
                val t = s.startupTimestamps
                val zero = t.values.minOrNull() ?: 0L
                "raison ${s.reason} type ${s.startType} etat ${s.startupState} : " +
                    t.entries.sortedBy { it.value }.joinToString(", ") { "${it.key}=${(it.value - zero) / 1_000_000}" }
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }
}
