package com.plantdoctor.plant_doctor

import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning

/**
 * الجزء الخاص بـ Android من التطبيق. بيتواصل مع Dart عن طريق قناة "plant_doctor/native":
 * - getClipboardImage: الصورة المنسوخة (Flutter بيقرأ نص بس من الحافظة).
 * - getSharedImage: صورة انشاركت للتطبيق وهو مسكّر ("مشاركة ← Plant Doctor").
 * - getFilesDir: مجلد التطبيق الخاص، منحفظ فيه سجل الفحوصات.
 * - scheduleCareNotifications / requestNotificationPermission: إشعارات التذكيرات (CareNotifier.kt).
 * - openUrl: بيفتح رابط بالمتصفح.
 * - scanQr: بيمسح ملصق QR (ماسح Google الجاهز) وبيرجّع النص، أو null إذا المستخدم لغى.
 * - printPages: بيطبع صفحات الملصقات (PNG بحجم A4)، أو بيحفظها PDF (LabelPrinter.kt).
 * - sharedImage (من Android لـ Dart): صورة انشاركت والتطبيق مفتوح.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pendingShared: ByteArray? = null
    private var permissionResult: MethodChannel.Result? = null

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
                        "scheduleCareNotifications" -> {
                            @Suppress("UNCHECKED_CAST")
                            val plan = call.argument<List<Map<String, Any?>>>("plan") ?: emptyList()
                            CareNotifier.schedule(this@MainActivity, plan, call.argument<String>("channel"))
                            result.success(true)
                        }
                        "requestNotificationPermission" -> requestNotificationPermission(result)
                        "openUrl" -> {
                            // رابط خارجي (صور المرض على Google) بالمتصفح
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url"))))
                            result.success(true)
                        }
                        "scanQr" -> scanQr(result)
                        "printPages" -> {
                            @Suppress("UNCHECKED_CAST")
                            val pages = call.argument<List<ByteArray>>("pages") ?: emptyList()
                            LabelPrinter.print(this@MainActivity, call.argument<String>("name") ?: "labels", pages)
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("NATIVE", e.message, null)
                }
            }
        }
    }

    private fun scanQr(result: MethodChannel.Result) {
        val options = GmsBarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
            .enableAutoZoom()
            .build()
        GmsBarcodeScanning.getClient(this, options).startScan()
            .addOnSuccessListener { result.success(it.rawValue) }
            .addOnCanceledListener { result.success(null) }
            .addOnFailureListener { e -> result.error("SCAN", e.message, null) }
    }

    /** إذن الإشعارات (Android 13+ بيسأل المستخدم). بيرجّع true إذا مسموح. */
    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        permissionResult?.success(false)
        permissionResult = result
        requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), NOTIF_REQUEST)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != NOTIF_REQUEST) return
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        permissionResult?.success(granted)
        permissionResult = null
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

    companion object {
        private const val NOTIF_REQUEST = 4201
    }
}
