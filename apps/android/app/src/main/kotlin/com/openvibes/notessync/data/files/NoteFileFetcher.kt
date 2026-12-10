package com.openvibes.notessync.data.files

import android.net.Uri
import coil.ImageLoader
import coil.decode.DataSource
import coil.decode.ImageSource
import coil.fetch.FetchResult
import coil.fetch.Fetcher
import coil.fetch.SourceResult
import coil.request.Options
import okio.Path.Companion.toOkioPath

/** Lets Coil load `nsfile://<id>` image URLs through [FileCache], so every image view shows uploaded files. */
class NoteFileFetcher(private val id: String, private val cache: FileCache) : Fetcher {
    override suspend fun fetch(): FetchResult {
        val file = cache.file(id)
        return SourceResult(
            source = ImageSource(file = file.toOkioPath()),
            mimeType = null,
            dataSource = DataSource.DISK,
        )
    }

    class Factory(private val cache: () -> FileCache) : Fetcher.Factory<Uri> {
        override fun create(data: Uri, options: Options, imageLoader: ImageLoader): Fetcher? {
            if (!data.scheme.equals("nsfile", ignoreCase = true)) return null
            val id = FileLinks.fileId(data.toString()) ?: return null
            return NoteFileFetcher(id, cache())
        }
    }
}
