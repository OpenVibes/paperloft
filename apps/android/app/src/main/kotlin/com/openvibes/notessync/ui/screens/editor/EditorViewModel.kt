package com.openvibes.notessync.ui.screens.editor

import android.content.ContentResolver
import android.net.Uri
import com.openvibes.notessync.data.files.PreparedFile
import com.openvibes.notessync.markdown.FormatEdit
import com.openvibes.notessync.markdown.InlineFormatting
import com.openvibes.notessync.markdown.NoteColor
import kotlin.coroutines.cancellation.CancellationException
import androidx.compose.ui.text.TextRange
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.openvibes.notessync.AppContainer
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.remote.ApiException
import com.openvibes.notessync.data.remote.PageRevision
import com.openvibes.notessync.data.remote.SearchResultDto
import com.openvibes.notessync.data.repository.PageTreeHelper
import com.openvibes.notessync.markdown.BlockEditorOperations
import com.openvibes.notessync.markdown.BlockTargetType
import com.openvibes.notessync.markdown.CalloutType
import com.openvibes.notessync.markdown.EditorEditResult
import com.openvibes.notessync.markdown.MarkdownBlock
import com.openvibes.notessync.markdown.MarkdownParser
import com.openvibes.notessync.markdown.MarkdownSerializer
import com.openvibes.notessync.markdown.editableText
import com.openvibes.notessync.markdown.withId
import com.openvibes.notessync.ui.components.Cover
import com.openvibes.notessync.ui.components.CoverPreset
import com.openvibes.notessync.util.ConflictTitleHelper
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.launch

sealed class RelatedPagesState {
    data object Idle : RelatedPagesState()
    data object Loading : RelatedPagesState()
    data object LocalOnly : RelatedPagesState()
    data object Offline : RelatedPagesState()
    data class Unavailable(val message: String) : RelatedPagesState()
    data class Loaded(val items: List<SearchResultDto>) : RelatedPagesState()
}

data class EditorUiState(
    val isLoading: Boolean = true,
    val page: PageEntity? = null,
    val title: String = "",
    val blocks: List<MarkdownBlock> = listOf(MarkdownBlock.Paragraph(text = "")),
    val focusedBlockId: String? = null,
    val selections: Map<String, TextRange> = emptyMap(),
    val compositions: Map<String, TextRange?> = emptyMap(),
    val focusHandoff: FocusHandoff? = null,
    val breadcrumbs: List<PageEntity> = emptyList(),
    val subPages: List<PageEntity> = emptyList(),
    val allActivePages: List<PageEntity> = emptyList(),
    val workspaces: List<WorkspaceEntity> = emptyList(),
    val currentWorkspace: WorkspaceEntity? = null,
    val isConflictCopy: Boolean = false,
    val relatedState: RelatedPagesState = RelatedPagesState.Idle,
    /** "Uploading photo.jpg…" while an upload or text import runs. */
    val fileJob: String? = null,
    /** One-off message (errors, "Imported 120 characters") shown in a snackbar. */
    val fileMessage: String? = null,
    /** [fileMessage] can be taken back with undo (a restored version). */
    val messageHasUndo: Boolean = false,
    val canUndo: Boolean = false,
    val canRedo: Boolean = false,
) {
    fun toDocumentState(): EditorDocumentState = EditorDocumentState(
        blocks = blocks,
        focusedBlockId = focusedBlockId,
        selections = selections,
        compositions = compositions,
        focusHandoff = focusHandoff,
    )

    fun withDocumentState(doc: EditorDocumentState): EditorUiState = copy(
        blocks = doc.blocks,
        focusedBlockId = doc.focusedBlockId,
        selections = doc.selections,
        compositions = doc.compositions,
        focusHandoff = doc.focusHandoff,
    )

    val slashQuery: String?
        get() {
            val fid = focusedBlockId ?: return null
            val block = blocks.find { it.id == fid } as? MarkdownBlock.Paragraph ?: return null
            val cursor = selections[fid]?.start?.coerceIn(0, block.text.length) ?: block.text.length
            val prefix = block.text.substring(0, cursor)
            if (!prefix.startsWith("/")) return null
            val query = prefix.removePrefix("/")
            if (query.contains(' ') || query.contains('\n')) return null
            return query
        }
}

class EditorViewModel(
    private val pageId: String,
    private val container: AppContainer,
) : ViewModel() {

    private val _uiState = MutableStateFlow(EditorUiState())
    val uiState: StateFlow<EditorUiState> = _uiState.asStateFlow()

    private var lastSerializedFromEditor: String? = null
    private var lastTitleFromEditor: String? = null
    private var lastLoadedRev: Int = -1

    // Writes this editor has started that Room has not finished, and the highest local_version they
    // produced. combine() re-delivers the last page whenever the page list changes, so right after a
    // keystroke it can hand back the page as it was before the write. Such stale emissions must never
    // replace the blocks being edited (that re-created the focused text field and dropped keystrokes).
    private var pendingWrites = 0
    private var lastWrittenLocalVersion = -1
    private val history = EditHistory()
    private var relatedJob: Job? = null
    private var loadedRelatedForRev: Int? = null

    init {
        viewModelScope.launch {
            combine(
                container.pageRepository.observePage(pageId),
                container.pageRepository.observeActivePages(),
                container.pageRepository.observeActiveWorkspaces(),
            ) { page, activePages, workspaces ->
                Triple(page, activePages, workspaces)
            }.collect { (page, activePages, workspaces) ->
                if (page == null) {
                    _uiState.update { it.copy(isLoading = false, page = null, allActivePages = activePages, workspaces = workspaces, currentWorkspace = null) }
                    return@collect
                }

                val activeMap = activePages.associateBy { it.id }
                val liveWsIds = workspaces.map { it.id }.toSet()
                val currentWs = PageTreeHelper.effectiveWorkspaceId(page.id, activeMap, liveWsIds)
                    ?.let { id -> workspaces.find { it.id == id } }
                val breadcrumbs = PageTreeHelper.breadcrumbsFor(page.id, activeMap)
                val subPages = activePages
                    .filter { it.parentId == page.id }
                    .sortedWith(PageTreeHelper.PAGE_ORDER_COMPARATOR)

                val isInitialLoad = _uiState.value.isLoading
                val staleEmission = pendingWrites > 0 || page.localVersion < lastWrittenLocalVersion
                // Only a real change of title or content from elsewhere (sync pull, MCP) re-parses the
                // page; a new rev from our own push leaves the editor alone.
                val externalUpdate = !isInitialLoad &&
                    !staleEmission &&
                    !page.dirty &&
                    (page.content != lastSerializedFromEditor || page.title != lastTitleFromEditor)
                if (!staleEmission) lastLoadedRev = page.rev

                if (isInitialLoad || externalUpdate) {
                    // A long page takes a while to parse; while it opens nobody can type yet, so it is done
                    // off the main thread and the opening animation stays smooth.
                    val parsed = if (isInitialLoad) withContext(Dispatchers.Default) { MarkdownParser.parse(page.content) }
                    else MarkdownParser.parse(page.content)
                    val parsedBlocks = reuseBlockIds(
                        previous = if (isInitialLoad) emptyList() else _uiState.value.blocks,
                        parsed = parsed.ifEmpty { listOf(MarkdownBlock.Paragraph(text = "")) },
                    )
                    lastSerializedFromEditor = page.content
                    lastTitleFromEditor = page.title
                    lastLoadedRev = page.rev

                    history.reset(EditSnapshot(page.title, parsedBlocks, page.icon, page.cover))
                    _uiState.update {
                        it.copy(
                            isLoading = false,
                            canUndo = false,
                            canRedo = false,
                            page = page,
                            title = page.title,
                            blocks = parsedBlocks,
                            breadcrumbs = breadcrumbs,
                            subPages = subPages,
                            allActivePages = activePages,
                            workspaces = workspaces,
                            currentWorkspace = currentWs,
                            isConflictCopy = ConflictTitleHelper.isConflictCopy(page.title),
                        )
                    }
                } else {
                    if (!staleEmission) history.adoptLooks(page.icon, page.cover)
                    _uiState.update {
                        it.copy(
                            page = page,
                            breadcrumbs = breadcrumbs,
                            subPages = subPages,
                            allActivePages = activePages,
                            workspaces = workspaces,
                            currentWorkspace = currentWs,
                            isConflictCopy = ConflictTitleHelper.isConflictCopy(page.title),
                        )
                    }
                }

                if (page.rev == 0) {
                    _uiState.update { it.copy(relatedState = RelatedPagesState.LocalOnly) }
                } else if (loadedRelatedForRev != page.rev) {
                    loadedRelatedForRev = page.rev
                    loadRelatedPages()
                }
            }
        }
    }

    fun refreshRelatedPages() {
        loadRelatedPages()
    }

    private fun loadRelatedPages() {
        val currentPage = _uiState.value.page ?: return
        if (currentPage.rev == 0) {
            _uiState.update { it.copy(relatedState = RelatedPagesState.LocalOnly) }
            return
        }
        relatedJob?.cancel()
        relatedJob = viewModelScope.launch {
            _uiState.update { it.copy(relatedState = RelatedPagesState.Loading) }
            try {
                val resp = container.apiClient.getRelatedPages(pageId, limit = 5)
                _uiState.update { it.copy(relatedState = RelatedPagesState.Loaded(resp.results)) }
            } catch (_: ApiException.NetworkError) {
                _uiState.update { it.copy(relatedState = RelatedPagesState.Offline) }
            } catch (e: ApiException.HttpError) {
                val msg = if (e.errorCode == "ai_unavailable") {
                    "Related pages unavailable (AI service offline)"
                } else {
                    e.message ?: "Unable to load related pages"
                }
                _uiState.update { it.copy(relatedState = RelatedPagesState.Unavailable(msg)) }
            } catch (e: Exception) {
                _uiState.update {
                    it.copy(relatedState = RelatedPagesState.Unavailable(e.message ?: "Unavailable"))
                }
            }
        }
    }

    fun onTitleChange(newTitle: String) {
        val trimmed = newTitle.take(500)
        _uiState.update { it.copy(title = trimmed, isConflictCopy = ConflictTitleHelper.isConflictCopy(trimmed)) }
        persistChanges(trimmed, _uiState.value.blocks, typing = "title")
    }

    fun onFocusBlock(blockId: String?, cursorAtEnd: Boolean = false) {
        _uiState.update { state ->
            state.withDocumentState(
                EditorStateMachine.onFocusBlock(
                    state = state.toDocumentState(),
                    blockId = blockId,
                    cursorAtEnd = cursorAtEnd,
                )
            )
        }
        noteCaret()
    }

    fun onFocusConfirmed(blockId: String) {
        _uiState.update { state ->
            state.withDocumentState(
                EditorStateMachine.onFocusConfirmed(
                    state = state.toDocumentState(),
                    blockId = blockId,
                )
            )
        }
    }

    fun onBlockValueChange(
        blockId: String,
        newText: String,
        newSelection: TextRange,
        newComposition: TextRange?,
    ) {
        var titleToPersist: String? = null
        var blocksToPersist: List<MarkdownBlock>? = null
        val before = _uiState.value.blocks
        _uiState.update { state ->
            val out = EditorStateMachine.onBlockValueChange(
                state = state.toDocumentState(),
                blockId = blockId,
                newText = newText,
                newSelection = newSelection,
                newComposition = newComposition,
            )
            if (out.contentChanged) {
                titleToPersist = state.title
                blocksToPersist = out.state.blocks
            }
            state.withDocumentState(out.state)
        }
        val title = titleToPersist
        val blocks = blocksToPersist
        if (title != null && blocks != null) {
            persistChanges(title, blocks, typingRun(blockId, before, blocks))
        } else {
            noteCaret()
        }
    }

    /** Names the typing this change belongs to, or null when it did more than change one block's text. */
    private fun typingRun(blockId: String, before: List<MarkdownBlock>, after: List<MarkdownBlock>): String? {
        if (before.size != after.size) return null
        val old = before.find { it.id == blockId } ?: return null
        val new = after.find { it.id == blockId } ?: return null
        if (old::class != new::class) return null
        return EditHistory.typingIn(blockId, old.editableText() ?: return null, new.editableText() ?: return null)
    }

    private fun noteCaret() {
        val s = _uiState.value
        history.caret(s.focusedBlockId, s.focusedBlockId?.let { s.selections[it] })
    }

    // ---- Undo

    fun undo() = show(history.current, history.undo())

    fun redo() = show(history.current, history.redo())

    private fun show(from: EditSnapshot?, target: EditSnapshot?) {
        if (from == null || target == null) return
        _uiState.update { state ->
            // The keyboard stays when it was open, and never opens because of an undo.
            val focus = target.focusedBlockId?.takeIf { id -> state.focusedBlockId != null && target.blocks.any { it.id == id } }
            state.copy(
                title = target.title,
                isConflictCopy = ConflictTitleHelper.isConflictCopy(target.title),
                blocks = target.blocks,
                focusedBlockId = focus,
                selections = if (focus != null && target.selection != null) state.selections + (focus to target.selection) else state.selections,
                compositions = emptyMap(),
                focusHandoff = null,
                canUndo = history.canUndo,
                canRedo = history.canRedo,
            )
        }
        if (from.title != target.title || from.blocks != target.blocks) save(target.title, target.blocks)
        if (from.icon != target.icon) saving { container.pageRepository.setIcon(pageId, target.icon) }
        if (from.cover != target.cover) saving { container.pageRepository.setCover(pageId, target.cover) }
    }

    // ---- Older versions

    suspend fun versions(): List<PageRevision> = container.apiClient.getRevisions(pageId)

    suspend fun versionText(rev: Int): String = container.apiClient.getRevision(pageId, rev).content.orEmpty()

    fun restoreVersion(markdown: String, from: String) {
        val blocks = MarkdownParser.parse(markdown).ifEmpty { listOf(MarkdownBlock.Paragraph(text = "")) }
        _uiState.update { it.copy(blocks = blocks, focusedBlockId = null, compositions = emptyMap(), focusHandoff = null) }
        persistChanges(_uiState.value.title, blocks)
        _uiState.update { it.copy(fileMessage = "Restored the version from $from", messageHasUndo = true) }
    }

    fun currentMarkdown(): String = MarkdownSerializer.serialize(_uiState.value.blocks)

    fun onEnterKeyPressed(blockId: String) {
        var titleToPersist: String? = null
        var blocksToPersist: List<MarkdownBlock>? = null
        _uiState.update { state ->
            val out = EditorStateMachine.onEnterKeyPressed(state.toDocumentState(), blockId)
            if (out.contentChanged) {
                titleToPersist = state.title
                blocksToPersist = out.state.blocks
            }
            state.withDocumentState(out.state)
        }
        val title = titleToPersist
        val blocks = blocksToPersist
        if (title != null && blocks != null) {
            persistChanges(title, blocks)
        }
    }

    fun onBackspaceAtStart(blockId: String): Boolean {
        var handled = false
        var titleToPersist: String? = null
        var blocksToPersist: List<MarkdownBlock>? = null
        _uiState.update { state ->
            val (out, didHandle) = EditorStateMachine.onBackspaceAtStart(state.toDocumentState(), blockId)
            handled = didHandle
            if (out.contentChanged) {
                titleToPersist = state.title
                blocksToPersist = out.state.blocks
            }
            state.withDocumentState(out.state)
        }
        val title = titleToPersist
        val blocks = blocksToPersist
        if (title != null && blocks != null) {
            persistChanges(title, blocks)
        }
        return handled
    }

    fun toggleTodo(blockId: String) {
        val updated = BlockEditorOperations.toggleTodo(_uiState.value.blocks, blockId)
        _uiState.update { it.copy(blocks = updated) }
        persistChanges(_uiState.value.title, updated)
    }

    fun indentFocused() {
        val fid = _uiState.value.focusedBlockId ?: return
        val updated = BlockEditorOperations.indentBlock(_uiState.value.blocks, fid)
        _uiState.update { it.copy(blocks = updated) }
        persistChanges(_uiState.value.title, updated)
    }

    fun outdentFocused() {
        val fid = _uiState.value.focusedBlockId ?: return
        val updated = BlockEditorOperations.outdentBlock(_uiState.value.blocks, fid)
        _uiState.update { it.copy(blocks = updated) }
        persistChanges(_uiState.value.title, updated)
    }

    fun convertFocusedBlock(target: BlockTargetType, clearSlashCommand: Boolean = false) {
        var titleToPersist: String? = null
        var blocksToPersist: List<MarkdownBlock>? = null
        _uiState.update { state ->
            val out = EditorStateMachine.convertFocusedBlock(
                state = state.toDocumentState(),
                target = target,
                clearSlashCommand = clearSlashCommand,
            )
            if (out.contentChanged) {
                titleToPersist = state.title
                blocksToPersist = out.state.blocks
            }
            state.withDocumentState(out.state)
        }
        val title = titleToPersist
        val blocks = blocksToPersist
        if (title != null && blocks != null) {
            persistChanges(title, blocks)
        }
    }

    fun convertFocusedToImage(alt: String, url: String) {
        var titleToPersist: String? = null
        var blocksToPersist: List<MarkdownBlock>? = null
        _uiState.update { state ->
            val out = EditorStateMachine.convertFocusedBlock(
                state = state.toDocumentState(),
                target = BlockTargetType.IMAGE,
                clearSlashCommand = true,
                imageUrl = url,
                imageAlt = alt,
            )
            if (out.contentChanged) {
                titleToPersist = state.title
                blocksToPersist = out.state.blocks
            }
            state.withDocumentState(out.state)
        }
        val title = titleToPersist
        val blocks = blocksToPersist
        if (title != null && blocks != null) {
            persistChanges(title, blocks)
        }
    }

    fun toggleFocusedTodoOrBullet() {
        val state = _uiState.value
        val fid = state.focusedBlockId ?: return
        val block = state.blocks.find { it.id == fid } ?: return
        val target = if (block is MarkdownBlock.TodoItem) {
            BlockTargetType.PARAGRAPH
        } else {
            BlockTargetType.TODO
        }
        convertFocusedBlock(target, clearSlashCommand = false)
    }

    fun wrapFocusedSelection(prefix: String, suffix: String = prefix) {
        val state = _uiState.value
        val fid = state.focusedBlockId ?: return
        val block = state.blocks.find { it.id == fid } ?: return
        val text = block.editableText() ?: return
        val sel = state.selections[fid] ?: TextRange(text.length)
        val start = sel.min.coerceIn(0, text.length)
        val end = sel.max.coerceIn(start, text.length)

        val newText = text.substring(0, start) + prefix + text.substring(start, end) + suffix + text.substring(end)
        val newCursor = if (start == end) {
            TextRange(start + prefix.length)
        } else {
            TextRange(start + prefix.length, end + prefix.length)
        }

        val updatedBlocks = BlockEditorOperations.updateBlockText(state.blocks, fid, newText)
        _uiState.update {
            it.copy(
                blocks = updatedBlocks,
                selections = it.selections + (fid to newCursor),
                compositions = it.compositions + (fid to null),
            )
        }
        persistChanges(state.title, updatedBlocks)
    }

    fun insertLinkInFocused(label: String, url: String) {
        val state = _uiState.value
        val fid = state.focusedBlockId ?: state.blocks.lastOrNull()?.id ?: return
        val block = state.blocks.find { it.id == fid } ?: return
        val text = block.editableText() ?: return
        val sel = state.selections[fid] ?: TextRange(text.length)
        val start = sel.min.coerceIn(0, text.length)
        val end = sel.max.coerceIn(start, text.length)

        val selectedText = text.substring(start, end)
        val effectiveLabel = label.ifBlank { selectedText.ifBlank { url } }
        val markdownLink = "[$effectiveLabel]($url)"
        val newText = text.substring(0, start) + markdownLink + text.substring(end)
        val newCursor = TextRange(start + markdownLink.length)

        val updatedBlocks = BlockEditorOperations.updateBlockText(state.blocks, fid, newText)
        _uiState.update {
            it.copy(
                blocks = updatedBlocks,
                focusedBlockId = fid,
                selections = it.selections + (fid to newCursor),
                compositions = it.compositions + (fid to null),
            )
        }
        persistChanges(state.title, updatedBlocks)
    }

    // ---- Colors and the highlighter

    private fun applyFormatEdit(edit: (String, Int, Int) -> FormatEdit) {
        val state = _uiState.value
        val fid = state.focusedBlockId ?: return
        val block = state.blocks.find { it.id == fid } ?: return
        val text = block.editableText() ?: return
        val sel = state.selections[fid] ?: TextRange(text.length)
        val e = edit(text, sel.min.coerceIn(0, text.length), sel.max.coerceIn(0, text.length))
        if (e.text == text) return
        val updatedBlocks = BlockEditorOperations.updateBlockText(state.blocks, fid, e.text)
        _uiState.update {
            it.copy(
                blocks = updatedBlocks,
                selections = it.selections + (fid to TextRange(e.selStart, e.selEnd)),
                compositions = it.compositions + (fid to null),
            )
        }
        persistChanges(state.title, updatedBlocks)
    }

    fun setColorOnFocused(color: NoteColor?, background: Boolean) =
        applyFormatEdit { t, a, b -> InlineFormatting.setColor(t, a, b, color, background) }

    fun toggleHighlightOnFocused() = applyFormatEdit { t, a, b -> InlineFormatting.toggleHighlight(t, a, b) }

    // ---- Uploads and text import (CONTRACT §6.6)

    /** The block a picked file goes after; captured before the picker opens and steals focus. */
    private var fileAnchor: String? = null

    fun rememberFileAnchor() {
        val state = _uiState.value
        fileAnchor = state.focusedBlockId ?: state.blocks.lastOrNull { it.editableText()?.isNotEmpty() != false }?.id
    }

    fun consumeFileMessage() = _uiState.update { it.copy(fileMessage = null, messageHasUndo = false) }

    private fun insertMarkdownAtAnchor(markdown: String) {
        val parsed = MarkdownParser.parse(markdown).ifEmpty { listOf(MarkdownBlock.Paragraph(text = markdown.trim())) }
        val state = _uiState.value
        val anchor = fileAnchor?.takeIf { id -> state.blocks.any { it.id == id } } ?: state.blocks.lastOrNull()?.id
        var res = BlockEditorOperations.insertBlocksAfter(state.blocks, anchor, parsed)
        // An empty paragraph (e.g. the one the slash command was typed in) is replaced, not kept.
        val anchorBlock = state.blocks.find { it.id == anchor }
        if (anchorBlock is MarkdownBlock.Paragraph && anchorBlock.text.isBlank()) {
            res = res.copy(blocks = res.blocks.filterNot { it.id == anchor })
        }
        applyEditorResult(res)
    }

    private fun describe(e: Throwable, verb: String): String = when (e) {
        is ApiException.NetworkError -> "Could not $verb: your server is not reachable."
        is ApiException.HttpError -> "Could not $verb: ${e.message}"
        is ApiException.Unauthorized -> "Could not $verb: sign in again."
        else -> "Could not $verb: ${e.message ?: "unknown error"}"
    }

    fun uploadFiles(resolver: ContentResolver, uris: List<Uri>) {
        if (uris.isEmpty()) return
        viewModelScope.launch {
            val lines = mutableListOf<String>()
            uris.forEachIndexed { n, uri ->
                _uiState.update { it.copy(fileJob = if (uris.size > 1) "Uploading ${n + 1} of ${uris.size}…" else "Uploading…") }
                try {
                    val f = PreparedFile.load(resolver, uri)
                    val up = container.apiClient.uploadFile(f.bytes, f.filename, f.mimeType)
                    container.fileCache.store(up.id, f.bytes)
                    lines += up.markdown
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    _uiState.update { it.copy(fileMessage = describe(e, "upload the file")) }
                }
            }
            _uiState.update { it.copy(fileJob = null) }
            if (lines.isNotEmpty()) {
                insertMarkdownAtAnchor(lines.joinToString("\n\n"))
                onFocusBlock(null)  // a PDF or picture has no text to type in: no keyboard over it
            }
        }
    }

    fun importText(resolver: ContentResolver, uri: Uri) {
        viewModelScope.launch {
            _uiState.update { it.copy(fileJob = "Reading text…") }
            try {
                val f = PreparedFile.load(resolver, uri)
                val r = container.apiClient.importText(f.bytes, f.filename, f.mimeType)
                if (r.text.isBlank()) {
                    _uiState.update { it.copy(fileJob = null, fileMessage = "No text found in ${f.filename}.") }
                    return@launch
                }
                _uiState.update { it.copy(fileJob = null) }
                insertMarkdownAtAnchor(r.text)
                val pages = if (r.pages > 1) " from ${r.pages} pages" else ""
                _uiState.update { it.copy(fileMessage = "Imported ${r.chars} characters$pages.") }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _uiState.update { it.copy(fileJob = null, fileMessage = describe(e, "import the text")) }
            }
        }
    }

    fun triggerSlashOnFocused() {
        val state = _uiState.value
        val fid = state.focusedBlockId ?: state.blocks.lastOrNull()?.id ?: return
        val block = state.blocks.find { it.id == fid } ?: return
        if (block is MarkdownBlock.Paragraph && block.text.isEmpty()) {
            val updated = BlockEditorOperations.updateBlockText(state.blocks, fid, "/")
            _uiState.update {
                it.copy(
                    blocks = updated,
                    focusedBlockId = fid,
                    selections = it.selections + (fid to TextRange(1)),
                )
            }
        } else {
            val inserted = MarkdownBlock.Paragraph(text = "/")
            val res = BlockEditorOperations.insertBlocksAfter(state.blocks, fid, listOf(inserted))
            applyEditorResult(res)
        }
    }

    fun appendOrFocusTrailingParagraph() {
        val state = _uiState.value
        val last = state.blocks.lastOrNull()
        if (last is MarkdownBlock.Paragraph && last.text.isEmpty()) {
            onFocusBlock(last.id, cursorAtEnd = true)
            return
        }
        val newPara = MarkdownBlock.Paragraph(text = "")
        val res = BlockEditorOperations.insertBlocksAfter(state.blocks, last?.id, listOf(newPara))
        applyEditorResult(res)
    }

    fun updateCodeLanguage(blockId: String, language: String) {
        val updated = _uiState.value.blocks.map { block ->
            if (block is MarkdownBlock.Code && block.id == blockId) {
                block.copy(language = language.trim())
            } else {
                block
            }
        }
        _uiState.update { it.copy(blocks = updated) }
        persistChanges(_uiState.value.title, updated)
    }

    fun updateCalloutType(blockId: String, type: CalloutType) {
        val updated = _uiState.value.blocks.map { block ->
            if (block is MarkdownBlock.Callout && block.id == blockId) {
                block.copy(type = type)
            } else {
                block
            }
        }
        _uiState.update { it.copy(blocks = updated) }
        persistChanges(_uiState.value.title, updated)
    }

    fun updateImageBlock(blockId: String, alt: String, url: String) {
        val updated = _uiState.value.blocks.map { block ->
            if (block is MarkdownBlock.Image && block.id == blockId) {
                block.copy(alt = alt, url = url)
            } else {
                block
            }
        }
        _uiState.update { it.copy(blocks = updated) }
        persistChanges(_uiState.value.title, updated)
    }

    /** A table edited in the grid: [markdown] is the table's canonical Markdown. */
    fun updateTableBlock(blockId: String, markdown: String) {
        val updated = _uiState.value.blocks.map { block ->
            if (block is MarkdownBlock.Table && block.id == blockId) block.copy(rawMarkdown = markdown) else block
        }
        if (updated == _uiState.value.blocks) return
        val old = (_uiState.value.blocks.find { it.id == blockId } as? MarkdownBlock.Table)?.rawMarkdown
        _uiState.update { it.copy(blocks = updated) }
        persistChanges(_uiState.value.title, updated, old?.let { EditHistory.typingInTable(blockId, it, markdown) })
    }

    fun removeBlock(blockId: String) {
        val res = BlockEditorOperations.removeBlock(_uiState.value.blocks, blockId)
        applyEditorResult(res)
    }

    fun selectedTextOrWholePage(): Pair<String, Boolean> {
        val state = _uiState.value
        val fid = state.focusedBlockId
        if (fid != null) {
            val block = state.blocks.find { it.id == fid }
            val text = block?.editableText()
            val sel = state.selections[fid]
            if (text != null && sel != null && !sel.collapsed) {
                val start = sel.min.coerceIn(0, text.length)
                val end = sel.max.coerceIn(start, text.length)
                val slice = text.substring(start, end)
                if (slice.isNotBlank()) return slice to true
            }
        }
        return MarkdownSerializer.serialize(state.blocks) to false
    }

    fun insertAiMarkdownBelow(markdown: String) {
        val parsed = MarkdownParser.parse(markdown).ifEmpty {
            listOf(MarkdownBlock.Paragraph(text = markdown.trim()))
        }
        val state = _uiState.value
        val res = BlockEditorOperations.insertBlocksAfter(state.blocks, state.focusedBlockId, parsed)
        applyEditorResult(res)
    }

    fun replaceWithAiMarkdown(markdown: String, hadSelection: Boolean) {
        val state = _uiState.value
        val fid = state.focusedBlockId
        if (hadSelection && fid != null) {
            val block = state.blocks.find { it.id == fid }
            val text = block?.editableText()
            val sel = state.selections[fid]
            if (text != null && sel != null && !sel.collapsed) {
                val start = sel.min.coerceIn(0, text.length)
                val end = sel.max.coerceIn(start, text.length)
                val cleanReplacement = markdown.trimEnd('\n')
                val replaced = text.substring(0, start) + cleanReplacement + text.substring(end)
                val updatedBlocks = BlockEditorOperations.updateBlockText(state.blocks, fid, replaced)
                val newCursor = TextRange(start + cleanReplacement.length)
                _uiState.update {
                    it.copy(
                        blocks = updatedBlocks,
                        selections = it.selections + (fid to newCursor),
                        compositions = it.compositions + (fid to null),
                    )
                }
                persistChanges(state.title, updatedBlocks)
                return
            }
        }

        val parsed = MarkdownParser.parse(markdown).ifEmpty {
            listOf(MarkdownBlock.Paragraph(text = markdown.trim()))
        }
        val firstId = parsed.first().id
        _uiState.update {
            it.copy(
                blocks = parsed,
                focusedBlockId = firstId,
                selections = mapOf(firstId to TextRange(0)),
            )
        }
        persistChanges(state.title, parsed)
    }

    suspend fun runAiTransform(action: String, text: String, instruction: String?): String =
        container.apiClient.transformAi(
            action = action,
            text = text,
            instruction = instruction,
            pageId = pageId,
        ).result

    fun setIcon(icon: String?) {
        history.current?.let { record(it.copy(icon = icon)) }
        saving { container.pageRepository.setIcon(pageId, icon) }
    }

    fun setCover(cover: String?) {
        history.current?.let { record(it.copy(cover = cover)) }
        saving { container.pageRepository.setCover(pageId, cover) }
    }

    /** A new cover is one of the geometric pictures, picked at random. */
    fun addCover() = setCover(Cover(Cover.Source.Preset(CoverPreset.random().name)).raw)

    /** Uploads one picture and makes it the page's cover. */
    fun uploadCover(resolver: ContentResolver, uri: Uri) {
        viewModelScope.launch {
            _uiState.update { it.copy(fileJob = "Uploading cover…") }
            try {
                val f = PreparedFile.load(resolver, uri)
                val up = container.apiClient.uploadFile(f.bytes, f.filename, f.mimeType)
                container.fileCache.store(up.id, f.bytes)
                setCover("nsfile://${up.id}")
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _uiState.update { it.copy(fileMessage = describe(e, "upload the cover")) }
            } finally {
                _uiState.update { it.copy(fileJob = null) }
            }
        }
    }

    fun toggleFavorite() {
        viewModelScope.launch { container.pageRepository.toggleFavorite(pageId) }
    }

    fun resolveConflictCopy() = onTitleChange(ConflictTitleHelper.stripConflictSuffix(_uiState.value.title))

    fun createSubPage(onCreated: (String) -> Unit) {
        viewModelScope.launch {
            val child = container.pageRepository.createPage(parentId = pageId)
            onCreated(child.id)
        }
    }

    fun exportMarkdown(): String = MarkdownSerializer.serialize(_uiState.value.blocks)

    private fun applyEditorResult(result: EditorEditResult) {
        _uiState.update { state ->
            state.withDocumentState(
                EditorStateMachine.applyEditResult(
                    state = state.toDocumentState(),
                    result = result,
                    fromBlockId = state.focusedBlockId,
                    preFromText = state.focusedBlockId?.let { id ->
                        state.blocks.find { it.id == id }?.editableText()
                    }.orEmpty(),
                )
            )
        }
        persistChanges(_uiState.value.title, result.blocks)
    }

    /** Saves an edit and makes it a step to undo; [typing] joins letters typed in one go (see [EditHistory.record]). */
    private fun persistChanges(title: String, blocks: List<MarkdownBlock>, typing: String? = null) {
        val s = _uiState.value
        val looks = history.current
        record(
            EditSnapshot(title, blocks, looks?.icon, looks?.cover, s.focusedBlockId, s.focusedBlockId?.let { s.selections[it] }),
            typing,
        )
        save(title, blocks)
    }

    private fun record(next: EditSnapshot, typing: String? = null) {
        history.record(next, typing)
        _uiState.update { it.copy(canUndo = history.canUndo, canRedo = history.canRedo) }
    }

    private fun save(title: String, blocks: List<MarkdownBlock>) {
        val serialized = MarkdownSerializer.serialize(blocks)
        lastSerializedFromEditor = serialized
        lastTitleFromEditor = title
        saving {
            val version = container.pageRepository.updateTitleAndContent(pageId, title, serialized)
            if (version != null && version > lastWrittenLocalVersion) lastWrittenLocalVersion = version
        }
    }

    private fun saving(write: suspend () -> Unit) {
        pendingWrites++
        viewModelScope.launch {
            try {
                write()
            } finally {
                pendingWrites--
            }
        }
    }

    /**
     * When a remote change re-parses the page, give each new block the id of the block that was at
     * the same position with the same kind, so the focused text field, its caret and the other
     * blocks' fields survive the update.
     */
    private fun reuseBlockIds(previous: List<MarkdownBlock>, parsed: List<MarkdownBlock>): List<MarkdownBlock> {
        if (previous.isEmpty()) return parsed
        return parsed.mapIndexed { index, block ->
            val old = previous.getOrNull(index)
            if (old != null && old::class == block::class) block.withId(old.id) else block
        }
    }

    class Factory(
        private val pageId: String,
        private val container: AppContainer,
    ) : ViewModelProvider.Factory {
        @Suppress("UNCHECKED_CAST")
        override fun <T : ViewModel> create(modelClass: Class<T>): T =
            EditorViewModel(pageId, container) as T
    }
}
