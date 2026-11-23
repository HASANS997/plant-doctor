package com.plantdoctor.plant_doctor

import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * الجزء الخاص بـ Android من التطبيق. بيتواصل مع Dart عن طريق قناة "plant_doctor/native":
 * - getClipboardImage: الصورة المنسوخة (Flutter بيقرأ نص بس من الحافظة).
 * - getSharedImage: صورة انشاركت للتطبيق وهو مسكّر ("مشاركة ← Plant Doctor").
 * - getFilesDir: مجلد التطبيق الخاص، منحفظ فيه سجل الفحوصات.
 * - sharedImage (من Android لـ Dart): صورة انشاركت والتطبيق مفتوح.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pendingShared: ByteArray? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // إذا التطبيق انفتح من "مشاركة"، منقرأ الصورة هلق، و Dart بيطلبها لما يجهز الموديل
        pendingShared = readSharedImage(intent)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "plant_doctor/native").apply {
            setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "getClipboardImage" -> result.success(readClipboardImage())
                        "getSharedImage" -> {
                            result.success(pendingShared)
                            pendingShared = null
                        }
                        "getFilesDir" -> result.success(filesDir.absolutePath)
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("NATIVE", e.message, null)
                }
            }
        }
    }

    // صورة انشاركت والتطبيق مفتوح أصلاً
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val bytes = readSharedImage(intent) ?: return
        channel?.invokeMethod("sharedImage", bytes)
    }

    @Suppress("DEPRECATION")
    private fun readSharedImage(intent: Intent?): ByteArray? {
        if (intent?.action != Intent.ACTION_SEND) return null
        val extra: Uri? = if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        }
        val uri = extra ?: intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri ?: return null
        return try {
            contentResolver.openInputStream(uri)?.use { it.readBytes() }
        } catch (e: Exception) {
            null
        }
    }

    /** بيرجّع بايتات أول صورة بالحافظة، أو null إذا ما في صورة منسوخة. */
    private fun readClipboardImage(): ByteArray? {
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboard.primaryClip ?: return null
        for (i in 0 until clip.itemCount) {
            val uri = clip.getItemAt(i).uri ?: continue
            val type = contentResolver.getType(uri) ?: ""
            if (type.isNotEmpty() && !type.startsWith("image/")) continue
            contentResolver.openInputStream(uri)?.use { return it.readBytes() }
        }
        return null
    }
}
