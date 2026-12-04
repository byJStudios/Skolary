package de.julian.schulmanager.schul_manager_2

import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest

/** Exact length and digest verification while copying; never writes bytes past
 * the signed length. Does not close the caller's streams or execute anything. */
internal object OtaVerifiedStream {
    private const val maxBytes = 1024L * 1024 * 1024

    fun validExpectation(bytes: Long, sha256: String): Boolean =
        bytes in 1..maxBytes && sha256.matches(Regex("[a-f0-9]{64}"))

    private fun hex(bytes: ByteArray): String =
        bytes.joinToString("") { "%02x".format(it.toInt() and 0xff) }

    fun digest(bytes: ByteArray): String =
        hex(MessageDigest.getInstance("SHA-256").digest(bytes))

    fun copy(input: InputStream, output: OutputStream, expectedBytes: Long,
             expectedDigest: String, cancelled: () -> Boolean = { false }): Boolean {
        if (!validExpectation(expectedBytes, expectedDigest)) return false
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        var count = 0L
        while (true) {
            if (cancelled()) return false
            val read = input.read(buffer)
            if (read < 0) break
            if (read == 0) return false
            count += read
            if (count > expectedBytes) return false
            digest.update(buffer, 0, read)
            output.write(buffer, 0, read)
        }
        if (cancelled() || count != expectedBytes || hex(digest.digest()) != expectedDigest)
            return false
        output.flush()
        return true
    }
}
