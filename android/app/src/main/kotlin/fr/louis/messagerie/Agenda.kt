package fr.louis.messagerie

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.CalendarContract
import io.flutter.plugin.common.MethodChannel

/**
 * Agenda du téléphone (Google Agenda et tout agenda synchronisé) : rendez-vous affichés dans le bandeau
 * de l'accueil, comme les anniversaires. Lecture seule ; rien n'est modifié dans l'agenda.
 */
object Agenda {
    const val REQUEST = 7412
    private var waiting: MethodChannel.Result? = null

    fun granted(c: Context) = c.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

    fun ask(a: Activity, result: MethodChannel.Result) {
        if (granted(a)) return result.success(true)
        try { waiting?.success(false) } catch (_: Exception) {}
        waiting = result
        a.requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR), REQUEST)
    }

    fun onPermission(granted: Boolean) {
        val r = waiting ?: return
        waiting = null
        r.success(granted)
    }

    /** Occurrences entre [from] et [to] (ms), agendas visibles seulement, sans les refus ni les annulés. */
    fun events(c: Context, from: Long, to: Long): List<Map<String, Any?>> {
        if (!granted(c)) return emptyList()
        val proj = arrayOf(
            CalendarContract.Instances.EVENT_ID,
            CalendarContract.Instances.BEGIN,
            CalendarContract.Instances.END,
            CalendarContract.Instances.TITLE,
            CalendarContract.Instances.ALL_DAY,
            CalendarContract.Instances.EVENT_LOCATION,
            CalendarContract.Instances.CALENDAR_DISPLAY_NAME,
            CalendarContract.Instances.DISPLAY_COLOR,
            CalendarContract.Instances.VISIBLE,
            CalendarContract.Instances.SELF_ATTENDEE_STATUS,
            CalendarContract.Instances.STATUS,
            CalendarContract.Instances.OWNER_ACCOUNT,
        )
        val out = ArrayList<Map<String, Any?>>()
        try {
            CalendarContract.Instances.query(c.contentResolver, proj, from, to)?.use { cur ->
                while (cur.moveToNext()) {
                    if (cur.getInt(8) != 1) continue
                    if (cur.getInt(9) == CalendarContract.Attendees.ATTENDEE_STATUS_DECLINED) continue
                    if (!cur.isNull(10) && cur.getInt(10) == CalendarContract.Events.STATUS_CANCELED) continue
                    // l'agenda « Anniversaires » de Google fait doublon avec le rappel d'anniversaire de l'appli
                    val owner = cur.getString(11) ?: ""
                    if (owner.contains("#contacts@") || owner.contains("addressbook#")) continue
                    out.add(mapOf(
                        "id" to cur.getLong(0),
                        "begin" to cur.getLong(1),
                        "end" to cur.getLong(2),
                        "title" to (cur.getString(3) ?: ""),
                        "allDay" to (cur.getInt(4) == 1),
                        "location" to (cur.getString(5) ?: ""),
                        "calendar" to (cur.getString(6) ?: ""),
                        "color" to (if (cur.isNull(7)) null else cur.getInt(7)),
                    ))
                }
            }
        } catch (_: Exception) {}
        return out
    }

    /** Ouvre le rendez-vous dans l'appli d'agenda (Google Agenda). */
    fun open(a: Activity, id: Long, begin: Long, end: Long): Boolean {
        return try {
            val i = Intent(Intent.ACTION_VIEW, ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id))
                .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, begin)
                .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, end)
            a.startActivity(i)
            true
        } catch (_: Exception) {
            try {
                val day = CalendarContract.CONTENT_URI.buildUpon().appendPath("time").build()
                a.startActivity(Intent(Intent.ACTION_VIEW, ContentUris.withAppendedId(day, begin)))
                true
            } catch (_: Exception) { false }
        }
    }
}
