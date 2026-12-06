package fr.louis.messagerie

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel

/** « + » → Position : position actuelle (demande l'autorisation la première fois). */
object Position {
    const val REQUEST = 7411
    private var waiting: MethodChannel.Result? = null

    fun get(a: Activity, result: MethodChannel.Result) {
        val fine = a.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = a.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (!fine && !coarse) {
            try { waiting?.error("denied", "remplacé", null) } catch (_: Exception) {}
            waiting = result
            a.requestPermissions(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), REQUEST)
            return
        }
        locate(a, result)
    }

    fun onPermission(a: Activity, granted: Boolean) {
        val r = waiting ?: return
        waiting = null
        if (granted) locate(a, r) else r.error("denied", "position refusée", null)
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun locate(ctx: Context, result: MethodChannel.Result) {
        val lm = ctx.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val providers = try { lm.getProviders(true) } catch (_: Exception) { emptyList<String>() }
        if (providers.isEmpty()) {
            result.error("off", "localisation désactivée", null)
            return
        }
        val main = Handler(Looper.getMainLooper())
        var done = false
        fun reply(l: Location?) {
            if (done) return
            done = true
            if (l == null) result.error("none", "position indisponible", null)
            else result.success(mapOf("lat" to l.latitude, "lon" to l.longitude, "acc" to l.accuracy.toDouble()))
        }
        // dernière position connue (moins de 2 minutes) : tout de suite
        val last = providers.mapNotNull { p -> try { lm.getLastKnownLocation(p) } catch (_: Exception) { null } }.maxByOrNull { it.time }
        if (last != null && System.currentTimeMillis() - last.time < 120_000) {
            reply(last)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val provider = when {
                providers.contains("fused") -> "fused"
                providers.contains(LocationManager.GPS_PROVIDER) -> LocationManager.GPS_PROVIDER
                providers.contains(LocationManager.NETWORK_PROVIDER) -> LocationManager.NETWORK_PROVIDER
                else -> providers.first()
            }
            val cancel = CancellationSignal()
            main.postDelayed({ cancel.cancel(); reply(last) }, 15_000)
            try {
                lm.getCurrentLocation(provider, cancel, ctx.mainExecutor) { l -> reply(l ?: last) }
            } catch (_: Exception) {
                reply(last)
            }
        } else {
            reply(last)
        }
    }
}
