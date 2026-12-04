package de.julian.schulmanager.schul_manager_2

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream

/** Desktop JVM fixture: exercises exactly the copy routine used by both the
 * Android archive inspector and the PackageInstaller writer. No APK or install. */
fun main() {
    val bytes = ByteArray(150001) { (it % 251).toByte() }
    val digest = OtaVerifiedStream.digest(bytes)
    var checks = 0

    fun verify(name: String, condition: Boolean) {
        check(condition) { name }
        checks++
        println("PASS $name")
    }

    fun copy(data: ByteArray = bytes, size: Long = bytes.size.toLong(),
             sha: String = digest, cancelled: () -> Boolean = { false }): Pair<Boolean, ByteArray> {
        val output = ByteArrayOutputStream()
        val accepted = OtaVerifiedStream.copy(ByteArrayInputStream(data), output, size, sha, cancelled)
        return Pair(accepted, output.toByteArray())
    }

    val valid = copy()
    verify("exact digest and length", valid.first && valid.second.contentEquals(bytes))
    verify("truncated stream rejected", !copy(data = bytes.copyOf(bytes.size - 1)).first)
    val oversized = copy(data = bytes + byteArrayOf(1))
    verify("oversize rejected without writing past expected length",
        !oversized.first && oversized.second.size <= bytes.size)
    val altered = bytes.copyOf().apply { this[70000] = (this[70000].toInt() xor 1).toByte() }
    verify("same-length changed bytes rejected", !copy(data = altered).first)
    verify("invalid expected length rejected before writing",
        copy(size = 0).let { !it.first && it.second.isEmpty() })
    verify("invalid expected digest rejected before writing",
        copy(sha = "bad").let { !it.first && it.second.isEmpty() })
    verify("one GiB bound", !OtaVerifiedStream.validExpectation(1024L * 1024 * 1024 + 1, digest))
    verify("pre-cancelled copy writes nothing",
        copy(cancelled = { true }).let { !it.first && it.second.isEmpty() })
    var polls = 0
    val cancelled = copy(cancelled = { ++polls >= 3 })
    verify("mid-copy cancellation stops transfer",
        !cancelled.first && cancelled.second.isNotEmpty() && cancelled.second.size < bytes.size)
    val output = ByteArrayOutputStream()
    val noProgress = object : InputStream() {
        override fun read(): Int = 0
        override fun read(b: ByteArray, off: Int, len: Int): Int = 0
    }
    verify("zero-progress stream fails", !OtaVerifiedStream.copy(noProgress, output,
        bytes.size.toLong(), digest) && output.size() == 0)
    verify("SHA-256 known vector",
        OtaVerifiedStream.digest("abc".toByteArray()) ==
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    println("ANDROID_OTA_STREAM_FIXTURE_OK $checks")
}
