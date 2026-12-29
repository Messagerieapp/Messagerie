package fr.louis.messagerie

import android.Manifest
import android.app.Activity
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.provider.CalendarContract
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.TimeZone

/**
 * Agenda du téléphone (Google Agenda et tout agenda synchronisé) : rendez-vous affichés dans le bandeau
 * de l'accueil. Seule écriture : les anniversaires saisis à la main sur une fiche, répétés chaque année.
 */
object Agenda {
    const val REQUEST = 7412
    private var waiting: MethodChannel.Result? = null

    fun granted(c: Context) = c.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

    fun ask(a: Activity, result: MethodChannel.Result) {
        if (granted(a)) return result.success(true)
        try { waiting?.success(false) } catch (_: Exception) {}
        waiting = result
        a.requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR), REQUEST)
    }

    fun canWrite(c: Context) = granted(c) &&
        c.checkSelfPermission(Manifest.permission.WRITE_CALENDAR) == PackageManager.PERMISSION_GRANTED

    fun askWrite(a: Activity, result: MethodChannel.Result) {
        if (canWrite(a)) return result.success(true)
        try { waiting?.success(false) } catch (_: Exception) {}
        waiting = result
        a.requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR), REQUEST)
    }

    private const val NOTE = "Ajouté par Messagerie"

    /** Agenda où écrire : le principal du compte Google, sinon le premier agenda modifiable. */
    private fun target(c: Context): Long? {
        val cal = CalendarContract.Calendars.CONTENT_URI
        val proj = arrayOf(
            CalendarContract.Calendars._ID,
            CalendarContract.Calendars.ACCOUNT_TYPE,
            CalendarContract.Calendars.ACCOUNT_NAME,
            CalendarContract.Calendars.OWNER_ACCOUNT,
            CalendarContract.Calendars.VISIBLE,
        )
        var best: Long? = null
        var bestScore = -1
        c.contentResolver.query(cal, proj,
            "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL}>=${CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR}",
            null, "${CalendarContract.Calendars._ID} ASC")?.use { cur ->
            while (cur.moveToNext()) {
                var s = 0
                if (cur.getString(1) == "com.google") s += 4
                if (cur.getString(2) != null && cur.getString(2) == cur.getString(3)) s += 2
                if (cur.getInt(4) == 1) s += 1
                if (s > bestScore) { bestScore = s; best = cur.getLong(0) }
            }
        }
        return best
    }

    private fun monthDay(ms: Long): Int {
        val k = Calendar.getInstance(TimeZone.getTimeZone("UTC"))
        k.timeInMillis = ms
        return k.get(Calendar.MONTH) * 100 + k.get(Calendar.DAY_OF_MONTH)
    }

    /** Même anniversaire déjà dans l'agenda (ajouté à la main, importé, appli réinstallée…) : on le garde. */
    private fun existing(c: Context, title: String, start: Long): Long? {
        c.contentResolver.query(CalendarContract.Events.CONTENT_URI,
            arrayOf(CalendarContract.Events._ID, CalendarContract.Events.DTSTART),
            "${CalendarContract.Events.TITLE}=? AND ${CalendarContract.Events.RRULE} LIKE '%YEARLY%' AND ${CalendarContract.Events.DELETED}=0",
            arrayOf(title), null)?.use { cur ->
            while (cur.moveToNext()) if (monthDay(cur.getLong(1)) == monthDay(start)) return cur.getLong(0)
        }
        return null
    }

    /** Demande à Google Agenda d'envoyer tout de suite (sinon il le fait de lui-même un peu plus tard). */
    private fun push() {
        try {
            val b = Bundle()
            b.putBoolean(ContentResolver.SYNC_EXTRAS_MANUAL, true)
            ContentResolver.requestSync(null, CalendarContract.AUTHORITY, b)
        } catch (_: Exception) {}
    }

    /** Crée ou déplace l'évènement annuel (journée entière). Renvoie son identifiant, null si impossible. */
    fun saveBirthday(c: Context, id: Long?, title: String, start: Long, rrule: String): Long? {
        if (!canWrite(c)) return null
        return try {
            val v = ContentValues().apply {
                put(CalendarContract.Events.TITLE, title)
                put(CalendarContract.Events.DTSTART, start)
                putNull(CalendarContract.Events.DTEND)
                put(CalendarContract.Events.DURATION, "P1D")
                put(CalendarContract.Events.ALL_DAY, 1)
                put(CalendarContract.Events.EVENT_TIMEZONE, "UTC")
                put(CalendarContract.Events.RRULE, rrule)
            }
            if (id != null) {
                val n = c.contentResolver.update(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id), v, null, null)
                if (n > 0) { push(); return id }
            }
            existing(c, title, start)?.let { return it }
            v.put(CalendarContract.Events.CALENDAR_ID, target(c) ?: return null)
            v.put(CalendarContract.Events.DESCRIPTION, NOTE)
            v.put(CalendarContract.Events.AVAILABILITY, CalendarContract.Events.AVAILABILITY_FREE)
            val uri = c.contentResolver.insert(CalendarContract.Events.CONTENT_URI, v) ?: return null
            push()
            ContentUris.parseId(uri)
        } catch (_: Exception) { null }
    }

    /** Retire l'évènement, seulement si c'est l'appli qui l'a créé. */
    fun deleteBirthday(c: Context, id: Long?): Long? {
        if (id == null || !canWrite(c)) return null
        return try {
            c.contentResolver.delete(CalendarContract.Events.CONTENT_URI,
                "${CalendarContract.Events._ID}=? AND ${CalendarContract.Events.DESCRIPTION}=?", arrayOf(id.toString(), NOTE))
            push()
            id
        } catch (_: Exception) { null }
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
