package com.snag.core

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.os.Build
import android.util.Base64
import androidx.core.graphics.createBitmap
import com.snag.models.SnagAppInfo
import com.snag.models.SnagDevice
import com.snag.models.SnagProject
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID

object SnagAppMetadataProvider {

    fun getDevice(context: Context): SnagDevice {
        val deviceName = getDeviceName(context)
        val model = Build.MODEL
        
        // Use model as hostName for Android to avoid build hash, 
        // but only if it's different from the device name to avoid redundancy.
        val hostName = if (deviceName.caseInsensitiveCompare(model) != 0) {
            model
        } else {
            // If they are the same, try to use the product or brand for some distinction
            "${Build.MANUFACTURER} ${Build.PRODUCT}"
        }
        
        val ip = getIpAddress() ?: "unknown"
        val deviceDescription = "Android ${Build.VERSION.RELEASE}"
        
        // Use a stable, persisted ID so that the Mac app correctly identifies this device
        // across network switches (Wi-Fi, Wired, etc.)
        val prefs = context.getSharedPreferences("snag_prefs", Context.MODE_PRIVATE)
        var stableId = prefs.getString("device_id", null)
        if (stableId == null) {
            stableId = java.util.UUID.randomUUID().toString().lowercase()
            prefs.edit().putString("device_id", stableId).apply()
        }
        
        return SnagDevice(
            deviceName = deviceName,
            deviceDescription = deviceDescription,
            deviceId = stableId,
            hostName = hostName,
            ip = ip
        )
    }

    private fun getHostName(): String {
        // Build.HOST usually returns the build machine name or a hash.
        // On Android, we don't have a reliable user-facing "hostname" like iOS,
        // so we use Build properties that are more readable.
        return Build.MODEL
    }

    private fun getIpAddress(): String? {
        try {
            val interfaces = java.net.NetworkInterface.getNetworkInterfaces() ?: return null
            val interfaceList = interfaces.toList()
            
            // First pass: look for IPv4 on wifi or ethernet
            for (networkInterface in interfaceList) {
                val name = (networkInterface.name ?: "").lowercase()
                if (name.contains("wlan") || name.contains("eth") || name.contains("en0") || name.contains("en1")) {
                    val addresses = networkInterface.inetAddresses
                    while (addresses.hasMoreElements()) {
                        val address = addresses.nextElement()
                        if (!address.isLoopbackAddress && address is java.net.Inet4Address) {
                            return address.hostAddress
                        }
                    }
                }
            }
            
            // Second pass: any IPv4
            for (networkInterface in interfaceList) {
                val addresses = networkInterface.inetAddresses
                while (addresses.hasMoreElements()) {
                    val address = addresses.nextElement()
                    if (!address.isLoopbackAddress && address is java.net.Inet4Address) {
                        return address.hostAddress
                    }
                }
            }
            
            // Third pass: any IPv6 as last resort
            for (networkInterface in interfaceList) {
                val addresses = networkInterface.inetAddresses
                while (addresses.hasMoreElements()) {
                    val address = addresses.nextElement()
                    if (!address.isLoopbackAddress) {
                        return address.hostAddress
                    }
                }
            }
        } catch (e: Exception) {
            // Ignore
        }
        return null
    }

    private fun getDeviceName(context: Context): String {
        val model = Build.MODEL ?: "Unknown"
        val isEmulator = isEmulator()
        
        // Try to get user-assigned name first
        val deviceName = try {
            android.provider.Settings.Global.getString(context.contentResolver, "device_name")
        } catch (_: Exception) {
            null
        }
        
        // On real devices, if the user assigned a name (different from the model name), use it.
        if (!isEmulator && !deviceName.isNullOrBlank() && deviceName.caseInsensitiveCompare(model) != 0) {
            return deviceName
        }
        
        // For emulators or if custom name is same as model/missing
        if (isEmulator) {
            // If the model is a generic "sdk_gphone...", provide a friendlier name
            if (model.startsWith("sdk_gphone") || model.contains("Emulator") || model.contains("Android SDK")) {
                return "Android Emulator"
            }
        }
        
        return model
    }

    private fun String.caseInsensitiveCompare(other: String): Int {
        return this.lowercase().compareTo(other.lowercase())
    }

    private fun isEmulator(): Boolean {
        val brand = Build.BRAND ?: ""
        val device = Build.DEVICE ?: ""
        val fingerprint = Build.FINGERPRINT ?: ""
        val hardware = Build.HARDWARE ?: ""
        val model = Build.MODEL ?: ""
        val manufacturer = Build.MANUFACTURER ?: ""
        val product = Build.PRODUCT ?: ""

        return (brand.startsWith("generic") && device.startsWith("generic"))
                || fingerprint.startsWith("generic")
                || fingerprint.startsWith("unknown")
                || hardware.contains("goldfish")
                || hardware.contains("ranchu")
                || model.contains("google_sdk")
                || model.contains("Emulator")
                || model.contains("Android SDK built for x86")
                || manufacturer.contains("Genymotion")
                || product.contains("sdk_google")
                || product.contains("google_sdk")
                || product.contains("sdk")
                || product.contains("sdk_x86")
                || product.contains("vbox86p")
                || product.contains("emulator")
                || product.contains("simulator")
    }

    fun getProject(context: Context, projectName: String): SnagProject {
        return SnagProject(
            projectName = projectName,
            appIcon = null,
            bundleId = context.packageName ?: "unknown"
        )
    }

    /**
     * Reads the cached app icon, or returns null if not yet cached.
     * Use [ensureAppIconCached] to populate the cache off the hot path.
     */
    fun getCachedAppIcon(context: Context): String? {
        return try {
            val file = appIconCacheFile(context)
            if (file.exists()) file.readText() else null
        } catch (_: Exception) {
            null
        }
    }

    /**
     * Generates and persists the app icon Base64 to disk if not already cached.
     * Safe to call repeatedly; the encoded icon is small enough to keep in cacheDir.
     */
    fun ensureAppIconCached(context: Context): String? {
        val cached = getCachedAppIcon(context)
        if (cached != null) return cached

        val encoded = getAppIconBase64(context) ?: return null
        try {
            appIconCacheFile(context).writeText(encoded)
        } catch (_: Exception) {
            // Disk write failures are non-fatal; we still return the encoded icon.
        }
        return encoded
    }

    private fun appIconCacheFile(context: Context): File {
        return File(context.cacheDir, "snag_app_icon.b64")
    }

    private val launchId = UUID.randomUUID().toString()

    internal fun appInfo(context: Context, allowsMocks: Boolean, allowsScreenshots: Boolean) = SnagAppInfo(
        bundleId = context.packageName,
        isReactNative = isReactNative(),
        supportsMocks = allowsMocks,
        supportsSimulation = allowsMocks,
        supportsScreenshots = allowsScreenshots && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q,
        launchId = launchId
    )

    fun isReactNative(): Boolean {
        return try {
            Class.forName("com.facebook.react.bridge.ReactContext")
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun getAppIconBase64(context: Context): String? {
        return try {
            val packageManager = context.packageManager
            val applicationInfo = context.applicationInfo
            val icon = packageManager.getApplicationIcon(applicationInfo)
            
            val bitmap = if (icon is BitmapDrawable) {
                icon.bitmap
            } else {
                val width = icon.intrinsicWidth.takeIf { it > 0 } ?: 100
                val height = icon.intrinsicHeight.takeIf { it > 0 } ?: 100
                val bitmap = createBitmap(width, height)
                val canvas = Canvas(bitmap)
                icon.setBounds(0, 0, canvas.width, canvas.height)
                icon.draw(canvas)
                bitmap
            }
            
            val outputStream = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, outputStream)
            val byteArray = outputStream.toByteArray()
            Base64.encodeToString(byteArray, Base64.NO_WRAP)
        } catch (e: Exception) {
            null
        }
    }
}

