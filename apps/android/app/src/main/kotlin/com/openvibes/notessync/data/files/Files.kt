package com.openvibes.notessync.data.files

import android.content.ContentResolver
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.OpenableColumns
import com.openvibes.notessync.data.remote.ApiClient
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID

/** `nsfile://<id>` links to uploaded files (CONTRACT §3). */
object FileLinks {
    const val SCHEME = "nsfile://"

    fun fileId(url: String): String? {
        val t = url.trim()
        if (!t.startsWith(SCHEME, ignoreCase = true)) return null
        val id = t.substring(SCHEME.length).lowercase()
        return try {
            UUID.fromString(id); id
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}

/** Disk cache in front of `GET /api/v1/files/<id>`. Uploaded files never change, so a copy is always current. */
class FileCache(context: Context, private val api: ApiClient) {
    private val dir = File(context.cacheDir, "files").apply { mkdirs() }
    private val mutex = Mutex()

    fun cachedFile(id: String): File = File(dir, id)

    suspend fun file(id: String): File = mutex.withLock {
        val f = cachedFile(id)
        if (f.exists() && f.length() > 0) return f
        val bytes = api.fileBytes(id)
        withContext(Dispatchers.IO) {
            val tmp = File(dir, "$id.part")
            tmp.writeBytes(bytes)
            tmp.renameTo(f)
        }
        f
    }

    suspend fun store(id: String, bytes: ByteArray) = withContext(Dispatchers.IO) {
        cachedFile(id).writeBytes(bytes)
    }
}

/** A picked file ready to send: images the server can't read (HEIC…) or huge ones become JPEG. */
data class PreparedFile(val bytes: ByteArray, val filename: String, val mimeType: String) {
    companion object {
        const val MAX_BYTES = 25 * 1024 * 1024
        private val PASS_THROUGH = setOf("image/png", "image/jpeg", "image/gif", "image/webp", "application/pdf")

        class PrepareException(message: String) : Exception(message)

        suspend fun load(resolver: ContentResolver, uri: Uri): PreparedFile = withContext(Dispatchers.IO) {
            val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            } ?: "file"
            val mime = resolver.getType(uri) ?: when {
                name.endsWith(".pdf", true) -> "application/pdf"
                else -> "image/jpeg"
            }
            val bytes = resolver.openInputStream(uri)?.use { it.readBytes() }
                ?: throw PrepareException("$name could not be read.")
            if (mime == "application/pdf") {
                if (bytes.size > MAX_BYTES) throw PrepareException("$name is larger than 25 MB.")
                return@withContext PreparedFile(bytes, name, mime)
            }
            if (!mime.startsWith("image/")) throw PrepareException("$name is not an image or a PDF.")
            if (mime in PASS_THROUGH && bytes.size <= MAX_BYTES) return@withContext PreparedFile(bytes, name, mime)
            // Re-encode as JPEG, at most 4096 px on the long side.
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            var sample = 1
            while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 4096) sample *= 2
            val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
                ?: throw PrepareException("$name could not be read as an image.")
            val out = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.JPEG, 85, out)
            bmp.recycle()
            val jpeg = out.toByteArray()
            if (jpeg.size > MAX_BYTES) throw PrepareException("$name is larger than 25 MB.")
            PreparedFile(jpeg, name.substringBeforeLast('.').ifBlank { "image" } + ".jpg", "image/jpeg")
        }
    }
}
