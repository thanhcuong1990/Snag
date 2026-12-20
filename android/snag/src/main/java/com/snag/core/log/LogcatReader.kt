package com.snag.core.log

import kotlinx.coroutines.isActive
import kotlin.coroutines.CoroutineContext

class LogcatReader(
    private val coroutineContext: CoroutineContext
) {
    @Volatile
    private var activeProcess: Process? = null

    fun readStream(onLine: (String) -> Unit) {
        val format = chosenFormat ?: probeFormat() ?: return
        if (!coroutineContext.isActive) return

        var process: Process? = null
        try {
            process = logcat(format)
            activeProcess = process
            process.inputStream.bufferedReader().useLines { lines ->
                lines.takeWhile { coroutineContext.isActive }.forEach(onLine)
            }
        } catch (e: Exception) {
            SnagInternalLogger.w(e, "logcat stream with format '%s' failed; the format is probed again next time", format)
            chosenFormat = null
        } finally {
            activeProcess = null
            process?.destroy()
        }
    }

    /** Tears down the long-running logcat process if active. */
    fun stop() {
        activeProcess?.destroy()
        activeProcess = null
    }

    private fun probeFormat(): String? {
        for (format in CANDIDATE_FORMATS) {
            if (!coroutineContext.isActive) return null

            var process: Process? = null
            try {
                process = logcat("-d -t 1 $format")
                if (process.waitFor() == 0) {
                    chosenFormat = format
                    return format
                }
            } catch (e: Exception) {
                SnagInternalLogger.w(e, "logcat format '%s' is not supported", format)
            } finally {
                process?.destroy()
            }
        }
        return null
    }

    private fun logcat(arguments: String): Process =
        ProcessBuilder(listOf("logcat") + arguments.split(" ")).start()

    companion object {
        private val CANDIDATE_FORMATS = listOf(
            "-v threadtime -v year -v zone",
            "-v threadtime",
            "-v time"
        )

        @Volatile
        private var chosenFormat: String? = null
    }
}
