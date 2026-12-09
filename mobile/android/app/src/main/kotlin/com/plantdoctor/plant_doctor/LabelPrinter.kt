package com.plantdoctor.plant_doctor

import android.app.Activity
import android.content.Context
import android.graphics.BitmapFactory
import android.graphics.Rect
import android.graphics.pdf.PdfDocument
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import java.io.FileOutputStream

/**
 * بيطبع صفحات ملصقات الشجر (صور PNG بحجم A4 من Dart) عن طريق شاشة الطباعة تبع Android،
 * وفيها كمان "حفظ كـ PDF".
 */
object LabelPrinter {
    // A4 بالنقاط (1/72 إنش)
    private const val PAGE_W = 595
    private const val PAGE_H = 842

    fun print(activity: Activity, name: String, pages: List<ByteArray>) {
        val manager = activity.getSystemService(Context.PRINT_SERVICE) as PrintManager
        val attrs = PrintAttributes.Builder()
            .setMediaSize(PrintAttributes.MediaSize.ISO_A4)
            .setMinMargins(PrintAttributes.Margins.NO_MARGINS)
            .build()
        manager.print(name, Adapter(name, pages), attrs)
    }

    private class Adapter(private val name: String, private val pages: List<ByteArray>) : PrintDocumentAdapter() {
        override fun onLayout(
            oldAttributes: PrintAttributes?, newAttributes: PrintAttributes, cancellationSignal: CancellationSignal?,
            callback: LayoutResultCallback, extras: Bundle?
        ) {
            if (cancellationSignal?.isCanceled == true) {
                callback.onLayoutCancelled()
                return
            }
            val info = PrintDocumentInfo.Builder("$name.pdf")
                .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                .setPageCount(pages.size)
                .build()
            callback.onLayoutFinished(info, true)
        }

        override fun onWrite(
            ranges: Array<out PageRange>, destination: ParcelFileDescriptor, cancellationSignal: CancellationSignal?,
            callback: WriteResultCallback
        ) {
            val doc = PdfDocument()
            try {
                pages.forEachIndexed { i, png ->
                    val page = doc.startPage(PdfDocument.PageInfo.Builder(PAGE_W, PAGE_H, i + 1).create())
                    val bmp = BitmapFactory.decodeByteArray(png, 0, png.size)
                    page.canvas.drawBitmap(bmp, null, Rect(0, 0, PAGE_W, PAGE_H), null)
                    bmp.recycle()
                    doc.finishPage(page)
                }
                FileOutputStream(destination.fileDescriptor).use { doc.writeTo(it) }
                callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
            } catch (e: Exception) {
                callback.onWriteFailed(e.message)
            } finally {
                doc.close()
            }
        }
    }
}
