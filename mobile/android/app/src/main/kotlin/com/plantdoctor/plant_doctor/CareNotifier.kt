package com.plantdoctor.plant_doctor

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

/**
 * إشعارات تذكيرات العناية (سقاية، تسميد، علاج، فحص).
 *
 * Dart بيحسب الخطة (إشعار واحد باليوم فيه مهام هاليوم، الساعة 9 الصبح) وبيبعتها لهون.
 * منحفظها، ومنحط منبّه غير دقيق (setAndAllowWhileIdle: ما بدو إذن المنبّهات الدقيقة)
 * لكل يوم. بعد إعادة تشغيل الموبايل المنبّهات بتروح، فـ [BootReceiver] بيرجّع يحطها من المحفوظ.
 * كل يوم بيطلع إشعاره مرة وحدة بس، حتى لو الخطة انبعتت كذا مرة.
 */
object CareNotifier {
    const val CHANNEL = "care_reminders"
    private const val PREFS = "care_notifications"
    private const val KEY_PLAN = "plan"
    private const val KEY_SHOWN = "shown_days"
    private const val KEY_CHANNEL_NAME = "channel_name"
    private const val BASE_CODE = 7000
    private const val MAX = 14

    /** الخطة الجديدة بتحل محل القديمة. قائمة فاضية = ما في إشعارات. */
    fun schedule(ctx: Context, plan: List<Map<String, Any?>>, channelName: String?) {
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val arr = JSONArray()
        for (item in plan.take(MAX)) arr.put(JSONObject(item))
        val edit = prefs.edit().putString(KEY_PLAN, arr.toString())
        if (channelName != null) edit.putString(KEY_CHANNEL_NAME, channelName)
        edit.apply()
        apply(ctx)
    }

    /** بيحط المنبّهات من الخطة المحفوظة (بعد ما يلغي القديمة). */
    fun apply(ctx: Context) {
        val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        for (i in 0 until MAX) {
            pending(ctx, i, null, PendingIntent.FLAG_NO_CREATE)?.let { am.cancel(it); it.cancel() }
        }
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val arr = JSONArray(prefs.getString(KEY_PLAN, "[]"))
        val now = System.currentTimeMillis()
        for (i in 0 until minOf(arr.length(), MAX)) {
            val o = arr.getJSONObject(i)
            val at = o.getLong("at")
            if (at < now - 60_000) continue // فات وقتها
            val pi = pending(ctx, i, o.toString(), PendingIntent.FLAG_UPDATE_CURRENT) ?: continue
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, maxOf(at, now + 2_000), pi)
        }
    }

    private fun pending(ctx: Context, i: Int, json: String?, flag: Int): PendingIntent? {
        val intent = Intent(ctx, CareAlarmReceiver::class.java).setAction("com.plantdoctor.CARE_ALARM_$i")
        if (json != null) intent.putExtra("item", json)
        return PendingIntent.getBroadcast(ctx, BASE_CODE + i, intent, flag or PendingIntent.FLAG_IMMUTABLE)
    }

    fun show(ctx: Context, json: String) {
        val o = JSONObject(json)
        val day = o.optString("day")
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val shown = prefs.getStringSet(KEY_SHOWN, emptySet())!!.toMutableSet()
        if (day.isNotEmpty() && day in shown) return // إشعار هاليوم طلع قبل
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 33 && !nm.areNotificationsEnabled()) return
        ensureChannel(ctx, nm, prefs.getString(KEY_CHANNEL_NAME, null) ?: "Care reminders")
        val open = PendingIntent.getActivity(
            ctx, 0,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val body = o.optString("body")
        val n = android.app.Notification.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_leaf)
            .setContentTitle(o.optString("title"))
            .setContentText(body)
            .setStyle(android.app.Notification.BigTextStyle().bigText(body))
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        nm.notify(1, n)
        // منخلّي آخر شي 30 يوم بس
        shown.add(day)
        val keep = shown.sorted().takeLast(30).toSet()
        prefs.edit().putStringSet(KEY_SHOWN, keep).apply()
    }

    private fun ensureChannel(ctx: Context, nm: NotificationManager, name: String) {
        nm.createNotificationChannel(NotificationChannel(CHANNEL, name, NotificationManager.IMPORTANCE_DEFAULT))
    }
}

class CareAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val json = intent.getStringExtra("item") ?: return
        try {
            CareNotifier.show(context, json)
        } catch (_: Exception) {
        }
    }
}

/** بعد إعادة تشغيل الموبايل: منرجّع نحط المنبّهات. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        try {
            CareNotifier.apply(context)
        } catch (_: Exception) {
        }
    }
}
