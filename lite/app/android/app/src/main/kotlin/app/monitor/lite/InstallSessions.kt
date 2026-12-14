package app.monitor.lite

/** Only for entries returned by PackageInstaller.mySessions. An inactive
 * sealed session can still be waiting for a tap. Give it at least the same
 * six hours as resumeWaiting. Before Android 11 the age is unknown. */
internal const val INSTALL_RETRY_MS = 6 * 3600_000L

internal fun canRetireInstall(
    self: String, target: String?, active: Boolean, sealed: Boolean, ageMs: Long?,
): Boolean = target == self && !active &&
    (!sealed || (ageMs != null && ageMs >= INSTALL_RETRY_MS))

/** Closing an Android session releases its handle but leaves a quota slot
 * occupied. Explicitly abandon any session that did not reach commit. */
internal fun stageInstall(id: Int, abandon: (Int) -> Unit, writeAndCommit: () -> Unit) {
    try {
        writeAndCommit()
    } catch (failure: Exception) {
        runCatching { abandon(id) }.onFailure { failure.addSuppressed(it) }
        throw failure
    }
}
