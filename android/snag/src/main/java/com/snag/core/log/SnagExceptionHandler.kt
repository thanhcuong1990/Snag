package com.snag.core.log

import kotlinx.coroutines.CoroutineExceptionHandler

/** Android ends the app on an uncaught exception, so a failure in Snag's own background work is logged instead. */
internal val snagExceptionHandler = CoroutineExceptionHandler { _, throwable ->
    SnagInternalLogger.e(throwable, "Snag: background work failed")
}
