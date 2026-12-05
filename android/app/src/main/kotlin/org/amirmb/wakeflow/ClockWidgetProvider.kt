package org.amirmb.wakeflow

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.RemoteViews
import kotlin.math.min

/// Home-screen widget showing the planner clock. The app pushes a snapshot of
/// the day (ClockWidgetService.dart); the hand and the running part are drawn
/// for the current time on every refresh. Refreshes come from the app, every
/// few minutes from a non-waking inexact alarm, and the system's own period.
class ClockWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) update(context, manager, id)
        schedule(context)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        newOptions: Bundle,
    ) {
        update(context, manager, id)
    }

    override fun onEnabled(context: Context) = schedule(context)

    override fun onDisabled(context: Context) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarms.cancel(tickIntent(context))
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_TICK) refreshAll(context)
    }

    companion object {
        const val ACTION_TICK = "org.amirmb.wakeflow.CLOCK_WIDGET_TICK"
        private const val PREFS = "clock_widget"
        private const val KEY_SNAPSHOT = "snapshot"
        private const val TICK_MS = 5 * 60 * 1000L

        fun saveSnapshot(context: Context, json: String) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putString(KEY_SNAPSHOT, json).apply()
        }

        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, ClockWidgetProvider::class.java))
            for (id in ids) update(context, manager, id)
        }

        private fun update(context: Context, manager: AppWidgetManager, id: Int) {
            try {
                val options = manager.getAppWidgetOptions(id)
                val density = context.resources.displayMetrics.density
                val widthDp = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 160)
                val heightDp = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 160)
                // Big bitmaps do not fit through RemoteViews, so cap the size.
                val size = (min(widthDp, heightDp) * density).toInt().coerceIn(160, 600)
                val json = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                    .getString(KEY_SNAPSHOT, null)
                val bitmap = ClockRenderer.render(context, json, size, System.currentTimeMillis())
                val views = RemoteViews(context.packageName, R.layout.clock_widget)
                views.setImageViewBitmap(R.id.clock_image, bitmap)
                val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
                if (launch != null) {
                    views.setOnClickPendingIntent(
                        R.id.clock_root,
                        PendingIntent.getActivity(
                            context, 0, launch,
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                        ),
                    )
                }
                manager.updateAppWidget(id, views)
            } catch (e: Exception) {
                android.util.Log.e("WakeFlow", "clock widget update failed", e)
            }
        }

        private fun tickIntent(context: Context): PendingIntent {
            val intent = Intent(context, ClockWidgetProvider::class.java).setAction(ACTION_TICK)
            return PendingIntent.getBroadcast(
                context, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        /// Non-waking and inexact on purpose: a few minutes of drift in the
        /// hand is fine and costs no battery.
        private fun schedule(context: Context) {
            val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            alarms.setInexactRepeating(
                AlarmManager.RTC,
                System.currentTimeMillis() + TICK_MS,
                TICK_MS,
                tickIntent(context),
            )
        }
    }
}
