package com.openvibes.notessync.ui.components

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.FileProvider
import com.openvibes.notessync.NotesSyncApp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/** Opens an uploaded file (`nsfile://<id>`) in another app: a PDF viewer, the gallery… */
@Composable
fun rememberFileOpener(): (String) -> Unit {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    return remember(context, scope) { { id -> scope.launch { openNoteFile(context, id) } } }
}

suspend fun openNoteFile(context: Context, id: String) {
    val app = context.applicationContext as NotesSyncApp
    val file = try {
        app.container.fileCache.file(id)
    } catch (e: Exception) {
        Toast.makeText(context, "Couldn't download the file: ${e.message ?: "network error"}", Toast.LENGTH_LONG).show()
        return
    }
    val mime = withContext(Dispatchers.IO) { sniffMime(file) }
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
    val intent = Intent(Intent.ACTION_VIEW)
        .setDataAndType(uri, mime)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
    try {
        context.startActivity(intent)
    } catch (_: ActivityNotFoundException) {
        Toast.makeText(context, "No app on this phone can open this file.", Toast.LENGTH_LONG).show()
    }
}

private fun sniffMime(file: File): String {
    val head = ByteArray(12)
    val n = file.inputStream().use { it.read(head) }
    if (n < 4) return "application/octet-stream"
    return when {
        head.startsWith("%PDF") -> "application/pdf"
        head[0] == 0x89.toByte() && head.startsWith("\u0089PNG", 1) -> "image/png"
        head[0] == 0xFF.toByte() && head[1] == 0xD8.toByte() -> "image/jpeg"
        head.startsWith("GIF8") -> "image/gif"
        head.startsWith("RIFF") && n >= 12 && String(head, 8, 4, Charsets.ISO_8859_1) == "WEBP" -> "image/webp"
        else -> "image/*"
    }
}

private fun ByteArray.startsWith(prefix: String, skip: Int = 0): Boolean {
    val p = prefix.substring(skip).toByteArray(Charsets.ISO_8859_1)
    if (size < skip + p.size) return false
    return p.indices.all { this[skip + it] == p[it] }
}
