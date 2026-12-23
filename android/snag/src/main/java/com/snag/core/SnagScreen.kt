package com.snag.core

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import android.graphics.RectF
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.view.PixelCopy
import android.view.View
import android.view.WindowManager
import android.view.inspector.WindowInspector
import androidx.annotation.RequiresApi
import androidx.core.graphics.createBitmap
import com.snag.models.SnagScreenshot
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import kotlin.coroutines.resume

/** Takes pictures of the app's own windows for the desktop app. Windows marked FLAG_SECURE are never read. */
internal object SnagScreen {

    /** The longest side of a picture, in pixels. */
    private const val MAX_PIXELS = 1_300
    private const val QUALITY = 60

    private class Layer(val view: View, val bounds: Rect, val dim: Float)

    suspend fun capture(knownHash: String?): SnagScreenshot {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return SnagScreenshot(status = "unsupported")
        val takenAt = System.currentTimeMillis() / 1000.0
        val layers = withContext(Dispatchers.Main) { layers() } ?: return SnagScreenshot(status = "secure", takenAt = takenAt)
        if (layers.isEmpty()) return SnagScreenshot(status = "inactive", takenAt = takenAt)
        val jpeg = withContext(Dispatchers.Default) { draw(layers) } ?: return SnagScreenshot(status = "inactive", takenAt = takenAt)
        val hash = MessageDigest.getInstance("SHA-256").digest(jpeg).take(8).joinToString("") { "%02x".format(it) }
        if (hash == knownHash) return SnagScreenshot(status = "unchanged", hash = hash, takenAt = takenAt)
        return SnagScreenshot(status = "taken", image = Base64.encodeToString(jpeg, Base64.NO_WRAP), hash = hash, takenAt = takenAt)
    }

    /** The windows on screen from back to front: the activity, then its dialogs and menus. Null when one is secure. */
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun layers(): List<Layer>? {
        val views = WindowInspector.getGlobalWindowViews().filter { it.isShown && it.width > 0 && it.height > 0 && it.windowVisibility == View.VISIBLE }
        val layers = views.map { view ->
            val params = view.layoutParams as? WindowManager.LayoutParams
            if (params != null && params.flags and WindowManager.LayoutParams.FLAG_SECURE != 0) return null
            val place = IntArray(2).also(view::getLocationOnScreen)
            val dims = params != null && params.flags and WindowManager.LayoutParams.FLAG_DIM_BEHIND != 0
            Layer(view, Rect(place[0], place[1], place[0] + view.width, place[1] + view.height), if (dims) params!!.dimAmount else 0f)
        }
        // An activity that is still there under the one in front covers the same place, so only the last such layer counts.
        val back = layers.indexOfLast { layer -> layer.dim == 0f && layers.all { layer.bounds.contains(it.bounds) } }
        return if (back > 0) layers.drop(back) else layers
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private suspend fun draw(layers: List<Layer>): ByteArray? {
        val area = Rect(layers.first().bounds).apply { layers.forEach { union(it.bounds) } }
        val scale = minOf(1f, MAX_PIXELS.toFloat() / maxOf(area.width(), area.height()))
        val picture = createBitmap((area.width() * scale).toInt().coerceAtLeast(1), (area.height() * scale).toInt().coerceAtLeast(1))
        val canvas = Canvas(picture)
        var drawn = 0
        for (layer in layers) {
            val bitmap = createBitmap((layer.bounds.width() * scale).toInt().coerceAtLeast(1), (layer.bounds.height() * scale).toInt().coerceAtLeast(1))
            if (copy(layer.view, bitmap)) {
                if (layer.dim > 0) canvas.drawColor((layer.dim * 255).toInt().coerceIn(0, 255) shl 24)
                val left = (layer.bounds.left - area.left) * scale
                val top = (layer.bounds.top - area.top) * scale
                canvas.drawBitmap(bitmap, null, RectF(left, top, left + bitmap.width, top + bitmap.height), null)
                drawn++
            }
            bitmap.recycle()
        }
        if (drawn == 0) return null
        val out = ByteArrayOutputStream()
        picture.compress(Bitmap.CompressFormat.JPEG, QUALITY, out)
        picture.recycle()
        return out.toByteArray()
    }

    /** Copies what the window last drew, scaled to [bitmap]. False when the window went away or has drawn nothing. */
    @RequiresApi(Build.VERSION_CODES.Q)
    private suspend fun copy(view: View, bitmap: Bitmap): Boolean = suspendCancellableCoroutine { result ->
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val request = PixelCopy.Request.Builder.ofWindow(view).setDestinationBitmap(bitmap).build()
                PixelCopy.request(request, Runnable::run) { result.resume(it.status == PixelCopy.SUCCESS) }
            } else {
                // Before Android 14 only an activity's own window can be read.
                val window = activity(view.findViewById<View>(android.R.id.content)?.context)?.window?.takeIf { it.decorView === view }
                if (window == null) result.resume(false)
                else PixelCopy.request(window, bitmap, { result.resume(it == PixelCopy.SUCCESS) }, Handler(Looper.getMainLooper()))
            }
        } catch (_: IllegalArgumentException) {
            // The window's surface is already gone.
            result.resume(false)
        }
    }

    private tailrec fun activity(context: Context?): Activity? = when (context) {
        is Activity -> context
        is ContextWrapper -> activity(context.baseContext)
        else -> null
    }
}
