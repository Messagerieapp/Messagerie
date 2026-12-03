package fr.louis.messagerie

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import org.json.JSONObject

/**
 * Widget d'écran d'accueil : les messages non lus (3 conversations au plus), un toucher ouvre Messagerie.
 * L'appli écrit le contenu (« widgetData ») après chaque synchro, y compris au réveil par push.
 */
class HomeWidget : AppWidgetProvider() {
    override fun onUpdate(ctx: Context, mgr: AppWidgetManager, ids: IntArray) {
        for (id in ids) mgr.updateAppWidget(id, views(ctx))
    }

    companion object {
        fun refresh(ctx: Context) {
            val mgr = AppWidgetManager.getInstance(ctx)
            val ids = mgr.getAppWidgetIds(ComponentName(ctx, HomeWidget::class.java))
            if (ids.isEmpty()) return
            val v = views(ctx)
            for (id in ids) mgr.updateAppWidget(id, v)
        }

        private fun views(ctx: Context): RemoteViews {
            val raw = ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getString("flutter.widgetData", null)
            val v = RemoteViews(ctx.packageName, R.layout.home_widget)
            var title = "Messagerie"
            val lines = arrayOf(R.id.widget_line1, R.id.widget_line2, R.id.widget_line3)
            val texts = arrayOf("", "", "")
            try {
                if (raw != null) {
                    val j = JSONObject(raw)
                    val n = j.optInt("unread")
                    title = if (n == 0) "Aucun message non lu" else if (n == 1) "1 conversation non lue" else "$n conversations non lues"
                    val items = j.optJSONArray("items")
                    if (items != null) for (i in 0 until minOf(3, items.length())) texts[i] = items.optString(i)
                }
            } catch (_: Exception) {}
            v.setTextViewText(R.id.widget_title, title)
            for (i in 0 until 3) {
                v.setTextViewText(lines[i], texts[i])
                v.setViewVisibility(lines[i], if (texts[i].isEmpty()) android.view.View.GONE else android.view.View.VISIBLE)
            }
            val open = PendingIntent.getActivity(
                ctx, 4720, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            v.setOnClickPendingIntent(R.id.widget_root, open)
            return v
        }
    }
}
