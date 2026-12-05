package org.amirmb.wakeflow

import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.text.TextPaint
import android.text.TextUtils
import android.text.format.DateFormat
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/// Draws the two-ring planner clock into a bitmap for the home-screen widget.
/// Mirrors lib/widgets/planner_clock (geometry and styles); the data comes as
/// the JSON snapshot the app pushes (see ClockWidgetService.dart).
object ClockRenderer {
    private const val MIN_MS = 60_000L
    private const val RING_MS = 720 * MIN_MS

    private class Item(
        val start: Long,
        val end: Long,
        val kind: String,
        val status: String?,
        val color: Int,
        val lane: Int,
        val laneCount: Int,
        val liveFrom: Long?,
        val title: String,
    )

    private class Snapshot(val windowStart: Long, val items: List<Item>)

    private class Span(val ring: Int, val startAngle: Float, val sweep: Float)

    private fun parse(json: String?): Snapshot? {
        if (json.isNullOrEmpty()) return null
        return try {
            val root = JSONObject(json)
            val array = root.getJSONArray("items")
            val items = ArrayList<Item>(array.length())
            for (i in 0 until array.length()) {
                val o = array.getJSONObject(i)
                items.add(
                    Item(
                        start = o.getLong("s"),
                        end = o.getLong("e"),
                        kind = o.getString("k"),
                        status = if (o.has("st")) o.getString("st") else null,
                        color = o.getInt("c"),
                        lane = o.optInt("l", 0),
                        laneCount = max(1, o.optInt("n", 1)),
                        liveFrom = if (o.has("lf")) o.getLong("lf") else null,
                        title = o.optString("t", ""),
                    )
                )
            }
            Snapshot(root.getLong("ws"), items)
        } catch (e: Exception) {
            android.util.Log.e("WakeFlow", "bad widget snapshot", e)
            null
        }
    }

    /// Degrees clockwise from 12 for the wall-clock time of [ms] on a 12 h face.
    private fun wallAngle(ms: Long): Float {
        val c = Calendar.getInstance().apply { timeInMillis = ms }
        val seconds = c.get(Calendar.HOUR_OF_DAY) * 3600 +
            c.get(Calendar.MINUTE) * 60 + c.get(Calendar.SECOND)
        return ((seconds % 43200) / 120.0).toFloat()
    }

    private fun split(from: Long, to: Long, windowStart: Long): List<Span> {
        val windowEnd = windowStart + 2 * RING_MS
        val a = max(from, windowStart)
        val b = min(to, windowEnd)
        if (b <= a) return emptyList()
        val spans = ArrayList<Span>(2)
        for (ring in 0..1) {
            val ringStart = windowStart + ring * RING_MS
            val s = max(a, ringStart)
            val e = min(b, ringStart + RING_MS)
            if (e > s) {
                spans.add(Span(ring, wallAngle(s), (e - s) / MIN_MS.toFloat() * 0.5f))
            }
        }
        return spans
    }

    private fun band(r: Float, ring: Int): Pair<Float, Float> =
        if (ring == 0) Pair(r * 0.74f, r * 0.905f) else Pair(r * 0.545f, r * 0.715f)

    private fun laneBand(r: Float, ring: Int, lane: Int, count: Int): Pair<Float, Float> {
        val (inner, outer) = band(r, ring)
        val step = (outer - inner) / count
        val top = outer - step * lane
        return Pair(top - step, top)
    }

    private fun sector(cx: Float, cy: Float, inner: Float, outer: Float, start: Float, sweep: Float): Path {
        val a = start - 90f
        val path = Path()
        path.arcTo(RectF(cx - outer, cy - outer, cx + outer, cy + outer), a, sweep, true)
        path.arcTo(RectF(cx - inner, cy - inner, cx + inner, cy + inner), a + sweep, -sweep, false)
        path.close()
        return path
    }

    private fun withAlpha(color: Int, alpha: Float): Int {
        val a = (alpha.coerceIn(0f, 1f) * 255).toInt()
        return (a shl 24) or (color and 0x00FFFFFF)
    }

    fun render(context: Context, json: String?, size: Int, nowMs: Long): Bitmap {
        val night = (context.resources.configuration.uiMode and
            Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val surface = if (night) 0xFF1C1B22.toInt() else 0xFFFFFBFE.toInt()
        val onSurface = if (night) 0xFFE6E1E5.toInt() else 0xFF1C1B1F.toInt()
        val handColor = if (night) 0xFFF2B8B5.toInt() else 0xFFB3261E.toInt()

        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val k = size / 320f
        val cx = size / 2f
        val cy = size / 2f
        val r = size / 2f - 1f

        val snapshot = parse(json)
        val windowStart = snapshot?.windowStart ?: 0L
        val inWindow = snapshot != null && nowMs >= windowStart &&
            nowMs < windowStart + 2 * RING_MS
        // Yesterday's snapshot is not shown against today's clock.
        val items = if (inWindow) snapshot!!.items else emptyList()
        val currentRing = if (!inWindow) 0 else if (nowMs - windowStart < RING_MS) 0 else 1

        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
        val line = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

        // Face
        fill.color = withAlpha(surface, 0.94f)
        canvas.drawCircle(cx, cy, r, fill)
        for (ring in 0..1) {
            val (inner, outer) = band(r, ring)
            fill.color = withAlpha(onSurface, 0.07f)
            val path = Path()
            path.addCircle(cx, cy, outer, Path.Direction.CW)
            path.addCircle(cx, cy, inner, Path.Direction.CCW)
            canvas.drawPath(path, fill)
        }

        // Ticks and numerals
        for (i in 0 until 60) {
            val hour = i % 5 == 0
            val a = Math.toRadians(i * 6.0 - 90.0)
            val from = r * (if (hour) 0.925f else 0.955f)
            line.color = withAlpha(onSurface, if (hour) 0.45f else 0.22f)
            line.strokeWidth = (if (hour) 2f else 1f) * k
            line.pathEffect = null
            canvas.drawLine(
                cx + cos(a).toFloat() * from, cy + sin(a).toFloat() * from,
                cx + cos(a).toFloat() * r, cy + sin(a).toFloat() * r, line,
            )
        }
        val text = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(onSurface, 0.75f)
            textAlign = Paint.Align.CENTER
            textSize = size * 0.05f
        }
        for (h in 1..12) {
            val a = Math.toRadians(h * 30.0 - 90.0)
            val x = cx + cos(a).toFloat() * r * 0.47f
            val y = cy + sin(a).toFloat() * r * 0.47f
            canvas.drawText(h.toString(), x, y - (text.descent() + text.ascent()) / 2f, text)
        }

        // Items (the app sends suggestions first so they sit underneath)
        val dash = DashPathEffect(floatArrayOf(4f * k, 3f * k), 0f)
        for (item in items) {
            for (span in split(item.start, item.end, windowStart)) {
                val dim = if (span.ring == currentRing) 1f else 0.55f
                val (inner, outer) = laneBand(r, span.ring, item.lane, item.laneCount)
                val trim = if (span.sweep > 3f) 0.4f else 0f
                val path = sector(
                    cx, cy, inner, outer, span.startAngle + trim,
                    max(span.sweep - 2 * trim, 0.8f),
                )
                var fillAlpha = 0.3f
                var strokeAlpha = 1f
                var strokeWidth = 1.5f
                var dashed = false
                var stroke = true
                when (item.kind) {
                    "plan" -> { fillAlpha = 0.22f; strokeAlpha = 0.5f; strokeWidth = 1f }
                    "commitment" -> { fillAlpha = 0.12f; strokeAlpha = 0.6f; strokeWidth = 1f }
                    "break" -> { fillAlpha = 0.12f; dashed = true }
                    "quick" -> { fillAlpha = 0.9f; stroke = false }
                    else -> when (item.status) {
                        "completed" -> { fillAlpha = 0.92f; stroke = false }
                        "partial" -> { fillAlpha = 0.5f }
                        "skipped" -> { fillAlpha = 0.08f; strokeAlpha = 0.6f; dashed = true }
                        "active" -> { fillAlpha = 0.35f; strokeWidth = 2.5f }
                        else -> { fillAlpha = 0.3f }
                    }
                }
                fill.color = withAlpha(item.color, fillAlpha * dim)
                canvas.drawPath(path, fill)
                if (stroke) {
                    line.color = withAlpha(item.color, strokeAlpha * dim)
                    line.strokeWidth = strokeWidth * k
                    line.pathEffect = if (dashed) dash else null
                    canvas.drawPath(path, line)
                    line.pathEffect = null
                }
            }
            // The running part of a timer, up to now.
            val live = item.liveFrom
            if (live != null && item.kind == "block") {
                for (span in split(live, nowMs, windowStart)) {
                    val (inner, outer) = laneBand(r, span.ring, item.lane, item.laneCount)
                    fill.color = withAlpha(item.color, 0.85f)
                    canvas.drawPath(
                        sector(cx, cy, inner, outer, span.startAngle, max(span.sweep, 0.5f)),
                        fill,
                    )
                }
            }
        }

        // Hand
        val (handInner, handOuter) = band(r, currentRing)
        val handAngle = Math.toRadians(wallAngle(nowMs) - 90.0)
        val dx = cos(handAngle).toFloat()
        val dy = sin(handAngle).toFloat()
        val tailX = cx + dx * r * 0.36f
        val tailY = cy + dy * r * 0.36f
        val tipX = cx + dx * (handOuter + r * 0.02f)
        val tipY = cy + dy * (handOuter + r * 0.02f)
        line.strokeCap = Paint.Cap.ROUND
        line.color = surface
        line.strokeWidth = 5f * k
        canvas.drawLine(tailX, tailY, tipX, tipY, line)
        line.color = handColor
        line.strokeWidth = 2.5f * k
        canvas.drawLine(tailX, tailY, tipX, tipY, line)
        val dotR = (handInner + handOuter) / 2f
        fill.color = surface
        canvas.drawCircle(cx + dx * dotR, cy + dy * dotR, 6f * k, fill)
        fill.color = handColor
        canvas.drawCircle(cx + dx * dotR, cy + dy * dotR, 4f * k, fill)

        // Hub: the time and what is happening now.
        val pattern = if (DateFormat.is24HourFormat(context)) "HH:mm" else "h:mm"
        text.color = onSurface
        text.textSize = size * 0.11f
        val current = items.firstOrNull {
            (it.kind == "block" || it.kind == "quick" || it.kind == "break") &&
                (it.liveFrom != null || (nowMs >= it.start && nowMs < it.end))
        }
        val timeY = cy + (if (current == null) -(text.descent() + text.ascent()) / 2f
            else -size * 0.02f)
        canvas.drawText(SimpleDateFormat(pattern, Locale.getDefault()).format(Date(nowMs)), cx, timeY, text)
        if (current != null && current.title.isNotEmpty()) {
            text.textSize = size * 0.05f
            text.color = withAlpha(onSurface, 0.8f)
            val label = TextUtils.ellipsize(
                current.title, text, r * 0.66f, TextUtils.TruncateAt.END,
            ).toString()
            canvas.drawText(label, cx, timeY + size * 0.075f, text)
        }
        return bitmap
    }
}
