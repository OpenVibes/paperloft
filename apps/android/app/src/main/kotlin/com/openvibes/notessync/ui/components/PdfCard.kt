package com.openvibes.notessync.ui.components

import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.ChevronLeft
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.openvibes.notessync.NotesSyncApp
import com.openvibes.notessync.markdown.PdfLink
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File

/** An open PDF. Android's renderer allows one page at a time, so everything goes through one lock. */
private class PdfPages(file: File) {
    private val fd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    private val renderer = try {
        PdfRenderer(fd)
    } catch (e: Exception) {
        fd.close()
        throw e
    }
    private val lock = Mutex()
    private var closed = false
    val count: Int = renderer.pageCount

    /** Width divided by height of the first page. */
    val shape: Float = renderer.openPage(0).use { it.width.toFloat() / it.height.coerceAtLeast(1) }

    suspend fun page(index: Int, width: Int): Bitmap? = withContext(Dispatchers.IO) {
        lock.withLock {
            if (closed) return@withLock null
            renderer.openPage(index).use { p ->
                val h = (width.toFloat() * p.height / p.width.coerceAtLeast(1)).toInt().coerceIn(1, width * 4)
                Bitmap.createBitmap(width, h, Bitmap.Config.ARGB_8888).also {
                    it.eraseColor(android.graphics.Color.WHITE)
                    p.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                }
            }
        }
    }

    suspend fun close() = withContext(NonCancellable + Dispatchers.IO) {
        lock.withLock {
            if (!closed) { closed = true; renderer.close(); fd.close() }
        }
    }
}

private sealed interface PdfState {
    data object Loading : PdfState
    data class Failed(val message: String) : PdfState
    data class Ready(val pages: PdfPages) : PdfState
}

/**
 * A PDF in the page, to read right there: swipe sideways for the next page, tap to open it in the phone's own
 * PDF app (for zooming and searching).
 */
@Composable
fun PdfCard(link: PdfLink, onDelete: () -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val openOutside = rememberFileOpener()
    var attempt by remember { mutableIntStateOf(0) }
    var menu by remember { mutableStateOf(false) }
    var page by rememberSaveable(link.fileId) { mutableIntStateOf(0) }
    val state by produceState<PdfState>(PdfState.Loading, link.fileId, attempt) {
        value = PdfState.Loading
        var pages: PdfPages? = null
        try {
            val file = (context.applicationContext as NotesSyncApp).container.fileCache.file(link.fileId)
            pages = withContext(Dispatchers.IO) { PdfPages(file) }
            value = PdfState.Ready(pages)
            kotlinx.coroutines.awaitCancellation()
        } catch (e: CancellationException) {
            throw e
        } catch (_: SecurityException) {
            value = PdfState.Failed("This PDF is protected with a password.")
        } catch (e: Exception) {
            value = PdfState.Failed("Couldn't open the PDF: ${e.message ?: "unknown error"}")
        } finally {
            pages?.close()
        }
    }
    val shape = RoundedCornerShape(10.dp)
    Column(
        modifier
            .fillMaxWidth()
            .clip(shape)
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, shape),
    ) {
        val ready = state as? PdfState.Ready
        val pager = rememberPagerState(initialPage = page) { ready?.pages?.count ?: 1 }
        LaunchedEffect(pager, ready) { if (ready != null) androidx.compose.runtime.snapshotFlow { pager.settledPage }.collect { page = it } }
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.height(44.dp).padding(start = 10.dp)) {
            Icon(Icons.Outlined.PictureAsPdf, contentDescription = null, tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                link.name,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (ready != null && ready.pages.count > 1) {
                IconButton(onClick = { scope.launch { pager.animateScrollToPage(pager.currentPage - 1) } }, enabled = pager.currentPage > 0, modifier = Modifier.size(32.dp)) {
                    Icon(Icons.Outlined.ChevronLeft, contentDescription = "Previous page")
                }
                Text("${pager.currentPage + 1}/${ready.pages.count}", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                IconButton(onClick = { scope.launch { pager.animateScrollToPage(pager.currentPage + 1) } }, enabled = pager.currentPage < ready.pages.count - 1, modifier = Modifier.size(32.dp)) {
                    Icon(Icons.Outlined.ChevronRight, contentDescription = "Next page")
                }
            }
            Box {
                IconButton(onClick = { menu = true }, modifier = Modifier.size(40.dp)) {
                    Icon(Icons.Outlined.MoreVert, contentDescription = "PDF options", modifier = Modifier.size(20.dp))
                }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(
                        text = { Text("Open in another app") },
                        leadingIcon = { Icon(Icons.AutoMirrored.Outlined.OpenInNew, contentDescription = null) },
                        onClick = { menu = false; openOutside(link.fileId) },
                    )
                    DropdownMenuItem(text = { Text("Delete PDF", color = MaterialTheme.colorScheme.error) }, onClick = { menu = false; onDelete() })
                }
            }
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        when (val s = state) {
            PdfState.Loading -> Box(Modifier.fillMaxWidth().aspectRatio(0.77f), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
            }
            is PdfState.Failed -> Column(Modifier.fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(s.message, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Row {
                    TextButton(onClick = { attempt++ }) { Text("Try again") }
                    TextButton(onClick = { openOutside(link.fileId) }) { Text("Open in another app") }
                }
            }
            is PdfState.Ready -> HorizontalPager(pager, modifier = Modifier.fillMaxWidth().aspectRatio(s.pages.shape), key = { it }) { i ->
                var width by remember { mutableIntStateOf(0) }
                val bitmap by produceState<Bitmap?>(null, s.pages, i, width) { if (width > 0) value = s.pages.page(i, width) }
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(Color.White)
                        .onSizeChanged { width = it.width }
                        .clickable(onClickLabel = "Open in another app") { openOutside(link.fileId) },
                ) {
                    bitmap?.let { Image(it.asImageBitmap(), contentDescription = "${link.name}, page ${i + 1}", contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize()) }
                }
            }
        }
    }
}
