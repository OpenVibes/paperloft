package com.openvibes.notessync.ui.screens.editor

import android.app.Activity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.DriveFileMove
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.EmojiEmotions
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.QuestionAnswer
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material.icons.outlined.StarOutline
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.coerceAtLeast
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.markdown.BlockTargetType
import com.openvibes.notessync.markdown.MarkdownBlock
import com.openvibes.notessync.markdown.MarkdownTable
import com.openvibes.notessync.markdown.editableText
import com.openvibes.notessync.ui.components.ActionSheet
import com.openvibes.notessync.ui.components.BarButton
import com.openvibes.notessync.ui.components.ConflictBadge
import com.openvibes.notessync.ui.components.Cover
import com.openvibes.notessync.ui.components.CoverBanner
import com.openvibes.notessync.ui.components.CoverPickerSheet
import com.openvibes.notessync.ui.components.EmojiPickerSheet
import com.openvibes.notessync.ui.components.HighlightedSnippetText
import com.openvibes.notessync.ui.components.MovePageDialog
import com.openvibes.notessync.ui.components.NoteActions
import com.openvibes.notessync.ui.components.PageGlyph
import com.openvibes.notessync.ui.components.PageTile
import com.openvibes.notessync.ui.components.QuietNote
import com.openvibes.notessync.ui.components.SectionTitle
import com.openvibes.notessync.ui.components.SheetAction
import com.openvibes.notessync.ui.components.SheetGap
import com.openvibes.notessync.ui.components.TableFooter
import com.openvibes.notessync.ui.components.TableRow
import com.openvibes.notessync.ui.components.TableUi
import com.openvibes.notessync.ui.components.rememberTableWidths
import com.openvibes.notessync.util.TimeUtil

/** Space for the top bar under the status bar, and the cover's height below the status bar. */
private val BAR = 56.dp
private val COVER = 190.dp

@Composable
fun EditorScreen(
    viewModel: EditorViewModel,
    actions: NoteActions,
    /** The sidebar is open over this page, so the status bar belongs to it. */
    drawerOpen: Boolean,
    onNavigateBack: () -> Unit,
    onOpenPage: (String) -> Unit,
    onOpenAskAiForPage: (String) -> Unit,
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val focusManager = LocalFocusManager.current
    val clipboard = LocalClipboardManager.current

    var showEmojiPicker by remember { mutableStateOf(false) }
    var showCoverPicker by remember { mutableStateOf(false) }
    var showMenu by remember { mutableStateOf(false) }
    var showHistory by remember { mutableStateOf(false) }
    var showMoveDialog by remember { mutableStateOf(false) }
    var showLinkDialog by remember { mutableStateOf(false) }
    var showImageInsertDialog by remember { mutableStateOf(false) }
    var showAiTransformSheet by remember { mutableStateOf(false) }
    var showConflictDialog by remember { mutableStateOf(false) }
    var showSyncErrorDialog by remember { mutableStateOf(false) }
    var aiSourceSnapshot by remember { mutableStateOf("" to false) }
    var showColorDialog by remember { mutableStateOf(false) }

    // Images and PDFs: upload them into the page, or read their text into it (CONTRACT §6.6).
    val context = LocalContext.current
    val snackbarHostState = remember { SnackbarHostState() }
    val fileTypes = remember { arrayOf("image/*", "application/pdf") }
    val pickFilesToUpload = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        viewModel.uploadFiles(context.contentResolver, uris)
    }
    val pickPdfs = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        viewModel.uploadFiles(context.contentResolver, uris)
    }
    val pickCoverPicture = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) viewModel.uploadCover(context.contentResolver, uri)
    }
    val pickFileToImport = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) viewModel.importText(context.contentResolver, uri)
    }
    val clearSlashCommand = {
        val fid = state.focusedBlockId
        if (fid != null && state.slashQuery != null) {
            viewModel.onBlockValueChange(fid, "", TextRange.Zero, null)
        }
    }
    val startUpload = {
        clearSlashCommand()
        viewModel.rememberFileAnchor()
        pickFilesToUpload.launch(fileTypes)
    }
    val startPdf = {
        clearSlashCommand()
        viewModel.rememberFileAnchor()
        pickPdfs.launch(arrayOf("application/pdf"))
    }
    val startImport = {
        clearSlashCommand()
        viewModel.rememberFileAnchor()
        pickFileToImport.launch(fileTypes)
    }
    // Every table's rows are items of the page's list, so a table of any size costs only the rows on screen.
    // What the user does in a table is kept here, outside the rows.
    val tables = remember { mutableMapOf<String, TableUi>() }

    /** A cell being typed in is saved first, so undo takes back what is on the screen. */
    fun step(action: () -> Unit) {
        tables.values.forEach { if (it.editing != null) { it.commit(); it.editing = null } }
        action()
    }

    LaunchedEffect(state.fileMessage) {
        val message = state.fileMessage ?: return@LaunchedEffect
        val answer = snackbarHostState.showSnackbar(
            message,
            actionLabel = if (state.messageHasUndo) "Undo" else null,
            duration = if (state.messageHasUndo) SnackbarDuration.Long else SnackbarDuration.Short,
        )
        if (answer == SnackbarResult.ActionPerformed) step(viewModel::undo)
        viewModel.consumeFileMessage()
    }

    val page = state.page
    val cover = Cover.parse(page?.cover)
    val listState = rememberLazyListState()
    val density = LocalDensity.current
    val statusBar = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()

    // 0 = the top bar floats on the cover (or on nothing), 1 = the page has scrolled under it.
    val coverGone by remember(cover != null) {
        derivedStateOf {
            val end = with(density) { (if (cover != null) COVER - BAR else 1.dp).toPx() }
            if (listState.firstVisibleItemIndex > 0) 1f else (listState.firstVisibleItemScrollOffset / end).coerceIn(0f, 1f)
        }
    }
    val titleGone by remember(cover != null) {
        derivedStateOf {
            val at = with(density) { (if (cover != null) COVER + 70.dp else 90.dp).toPx() }
            listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset > at
        }
    }
    val barTitle by animateFloatAsState(if (titleGone) 1f else 0f, label = "title")
    val over = if (cover != null) 1f - ((coverGone - 0.75f) / 0.25f).coerceIn(0f, 1f) else 0f
    StatusBarIcons(light = over > 0.5f && cover?.isPale == false && !drawerOpen)

    Scaffold(
        contentWindowInsets = WindowInsets(0),
        snackbarHost = { SnackbarHost(snackbarHostState, Modifier.navigationBarsPadding()) },
        bottomBar = {
            if (state.focusedBlockId != null) {
                Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).navigationBarsPadding().imePadding()) {
                    val slashQuery = state.slashQuery
                    if (slashQuery != null) {
                        SlashCommandMenu(
                            query = slashQuery,
                            onSelectBlockType = { target ->
                                if (target == BlockTargetType.IMAGE) {
                                    showImageInsertDialog = true
                                } else {
                                    viewModel.convertFocusedBlock(target, clearSlashCommand = true)
                                }
                            },
                            onSelectAi = {
                                aiSourceSnapshot = viewModel.selectedTextOrWholePage()
                                showAiTransformSheet = true
                            },
                            onDismiss = { clearSlashCommand() },
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                            onUploadFile = startUpload,
                            onImportText = startImport,
                            onImportPdf = startPdf,
                        )
                    }
                    FormattingToolbar(
                        onBold = { viewModel.wrapFocusedSelection("**") },
                        onItalic = { viewModel.wrapFocusedSelection("*") },
                        onCode = { viewModel.wrapFocusedSelection("`") },
                        onStrike = { viewModel.wrapFocusedSelection("~~") },
                        onLink = { showLinkDialog = true },
                        onIndent = viewModel::indentFocused,
                        onOutdent = viewModel::outdentFocused,
                        onCheckbox = viewModel::toggleFocusedTodoOrBullet,
                        onSlash = viewModel::triggerSlashOnFocused,
                        onAi = {
                            aiSourceSnapshot = viewModel.selectedTextOrWholePage()
                            showAiTransformSheet = true
                        },
                        onDismissKeyboard = {
                            focusManager.clearFocus()
                            viewModel.onFocusBlock(null)
                        },
                        onHighlight = viewModel::toggleHighlightOnFocused,
                        onColor = { showColorDialog = true },
                        onAttach = startUpload,
                    )
                }
            }
        },
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding)) {
            if (state.isLoading) {
                // Pages open in a blink; a spinner would only flash.
            } else if (page == null) {
                QuietNote("This page is gone", "It was deleted, or moved to Trash on another device.", Modifier.align(Alignment.Center))
            } else BoxWithConstraints(Modifier.fillMaxSize()) {
                // On a tablet the page stays a readable width in the middle.
                val side = ((maxWidth - 760.dp) / 2).coerceAtLeast(22.dp)
                val columnWidth = maxWidth - side * 2
                val grids = HashMap<String, MarkdownTable>()
                val gridWidths = HashMap<String, List<Dp>>()
                for (block in state.blocks) {
                    if (block !is MarkdownBlock.Table) continue
                    key(block.id) {
                        val ui = tables.getOrPut(block.id) { TableUi() }
                        val table = remember(block.rawMarkdown) { MarkdownTable.parse(block.rawMarkdown) }
                        if (table != null && !ui.raw) {
                            ui.table = table
                            ui.onChange = { viewModel.updateTableBlock(block.id, it.serialize()) }
                            grids[block.id] = table
                            gridWidths[block.id] = rememberTableWidths(table, columnWidth)
                        }
                    }
                }

                LaunchedEffect(state.focusedBlockId) {
                    val fid = state.focusedBlockId ?: return@LaunchedEffect
                    val blockIdx = state.blocks.indexOfFirst { it.id == fid }
                    if (blockIdx >= 0) {
                        // The header is item 0; a grid is its header row, its rows and the buttons under it.
                        val itemIndex = 1 + state.blocks.take(blockIdx).sumOf { b -> grids[b.id]?.let { it.rows.size + 2 } ?: 1 }
                        val isVisible = listState.layoutInfo.visibleItemsInfo.any { it.index == itemIndex }
                        if (!isVisible) listState.animateScrollToItem(itemIndex)
                    }
                }

                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = side, end = side, top = if (cover == null) statusBar + BAR else 0.dp, bottom = 48.dp),
                ) {
                    item(key = "page-header") {
                        PageHeader(
                            page = page,
                            state = state,
                            cover = cover,
                            side = side,
                            coverHeight = COVER + statusBar,
                            onOpenPage = onOpenPage,
                            onIcon = { showEmojiPicker = true },
                            onCover = { showCoverPicker = true },
                            onAddCover = viewModel::addCover,
                            onTitleChange = viewModel::onTitleChange,
                            onTitleFocus = { viewModel.onFocusBlock(null) },
                            onTitleDone = { state.blocks.firstOrNull()?.let { viewModel.onFocusBlock(it.id, cursorAtEnd = true) } },
                            onConflict = { showConflictDialog = true },
                            onSyncError = { showSyncErrorDialog = true },
                        )
                    }

                    // Block list
                    for (block in state.blocks) {
                        val table = grids[block.id]
                        val ui = tables[block.id]
                        val widths = gridWidths[block.id]
                        if (table != null && ui != null && widths != null) {
                            items(table.rows.size + 1, key = { "${block.id}:$it" }, contentType = { if (it == 0) "table-head" else "table-row" }) { n ->
                                Box(Modifier.padding(top = if (n == 0) 6.dp else 0.dp)) {
                                    TableRow(ui, table, n - 1, widths, onOpenPage, editable = true)
                                }
                            }
                            item(key = "${block.id}:end", contentType = "table-end") {
                                TableFooter(ui, table, onEditRaw = { ui.raw = true }, onDelete = { viewModel.removeBlock(block.id) })
                            }
                            continue
                        }
                        item(key = block.id, contentType = block::class) { Box(Modifier.padding(vertical = 2.dp)) { BlockRow(
                            block = block,
                            isFocused = state.focusedBlockId == block.id,
                            keepMountedForHandoff = state.focusHandoff?.fromBlockId == block.id,
                            selection = state.selections[block.id] ?: TextRange.Zero,
                            composition = state.compositions[block.id],
                            onFocusBlock = { viewModel.onFocusBlock(block.id, cursorAtEnd = true) },
                            onFocusConfirmed = { viewModel.onFocusConfirmed(block.id) },
                            onValueChange = { tfv ->
                                viewModel.onBlockValueChange(block.id, tfv.text, tfv.selection, tfv.composition)
                            },
                            onEnterPressed = { viewModel.onEnterKeyPressed(block.id) },
                            onBackspaceAtStart = { viewModel.onBackspaceAtStart(block.id) },
                            onToggleTodo = { viewModel.toggleTodo(block.id) },
                            onOpenPage = onOpenPage,
                            onUpdateCodeLanguage = { lang -> viewModel.updateCodeLanguage(block.id, lang) },
                            onUpdateCalloutType = { type -> viewModel.updateCalloutType(block.id, type) },
                            onEditImage = { alt, url -> viewModel.updateImageBlock(block.id, alt, url) },
                            onDeleteBlock = { viewModel.removeBlock(block.id) },
                            emptyHint = if (state.blocks.size == 1) "Write something, or type / for blocks" else "",
                    onShowTable = { tables[block.id]?.raw = false },
                        ) } }
                    }

                    item(key = "editor-tap-area") {
                        Box(
                            Modifier.fillMaxWidth().height(72.dp).clickable(
                                interactionSource = remember { MutableInteractionSource() }, indication = null,
                                onClickLabel = "Write more",
                            ) { viewModel.appendOrFocusTrailingParagraph() },
                        )
                    }

                    if (state.subPages.isNotEmpty()) {
                        item(key = "subpages") { SectionTitle("Sub-pages", Modifier.padding(top = 20.dp, bottom = 6.dp)) }
                        items(state.subPages, key = { "sub-${it.id}" }) { child ->
                            LinkedPage(child.icon, child.title, null) { onOpenPage(child.id) }
                        }
                    }

                    // Only pages worth showing: no spinner and no "nothing found" at the end of every note.
                    val related = (state.relatedState as? RelatedPagesState.Loaded)?.items.orEmpty()
                        .filter { hit -> state.subPages.none { it.id == hit.pageId } }
                    if (related.isNotEmpty()) {
                        item(key = "related") { SectionTitle("Related", Modifier.padding(top = 24.dp, bottom = 6.dp)) }
                        items(related, key = { "related-${it.pageId}" }) { hit ->
                            LinkedPage(hit.icon, hit.title, hit.snippet.takeIf { it.isNotBlank() }) { onOpenPage(hit.pageId) }
                        }
                    }
                    item(key = "end") { Spacer(Modifier.navigationBarsPadding().height(24.dp)) }
                }
            }

            // The top bar floats: clear over the cover, solid once the page scrolls under it.
            Column(Modifier.fillMaxWidth()) {
                val solid = if (cover != null) 1f - over else 1f
                Row(
                    Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background.copy(alpha = solid))
                        .statusBarsPadding().height(BAR).padding(horizontal = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    BarButton(Icons.AutoMirrored.Outlined.ArrowBack, "Back", onNavigateBack, over = over)
                    Text(
                        listOfNotNull(page?.icon, state.title.ifBlank { "Untitled" }).joinToString(" "),
                        style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f).padding(horizontal = 6.dp).alpha(barTitle),
                    )
                    if (page != null) {
                        if (state.canUndo || state.canRedo) {
                            BarButton(Icons.AutoMirrored.Outlined.Undo, "Undo", { step(viewModel::undo) }, over = over, enabled = state.canUndo)
                            BarButton(Icons.AutoMirrored.Outlined.Redo, "Redo", { step(viewModel::redo) }, over = over, enabled = state.canRedo)
                        }
                        BarButton(Icons.Outlined.MoreHoriz, "Page options", { showMenu = true }, over = over)
                    }
                }
                AnimatedVisibility(state.fileJob != null) {
                    Row(
                        Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background).padding(horizontal = 22.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp)
                        Text(state.fileJob.orEmpty(), style = MaterialTheme.typography.labelLarge)
                    }
                }
            }
        }
    }

    if (showMenu && page != null) {
        fun pick(action: () -> Unit) { showMenu = false; action() }
        ActionSheet(state.title.ifBlank { "Untitled" }, page.icon, { showMenu = false }) {
            SheetAction(
                if (page.isFavorite) Icons.Outlined.Star else Icons.Outlined.StarOutline,
                if (page.isFavorite) "Remove from Favorites" else "Add to Favorites",
            ) { pick(viewModel::toggleFavorite) }
            SheetAction(Icons.Outlined.QuestionAnswer, "Ask about this page") { pick { onOpenAskAiForPage(page.id) } }
            SheetAction(Icons.Outlined.AutoAwesome, "Rewrite with AI") {
                pick { aiSourceSnapshot = viewModel.selectedTextOrWholePage(); showAiTransformSheet = true }
            }
            SheetGap()
            SheetAction(Icons.Outlined.Add, "Add sub-page") { pick { viewModel.createSubPage(onOpenPage) } }
            SheetAction(Icons.Outlined.PictureAsPdf, "Import PDF") { pick(startPdf) }
            if (cover == null) SheetAction(Icons.Outlined.Image, "Add cover") { pick(viewModel::addCover) }
            else SheetAction(Icons.Outlined.Image, "Change cover") { pick { showCoverPicker = true } }
            SheetGap()
            SheetAction(Icons.Outlined.History, "Page History") { pick { showHistory = true } }
            SheetAction(Icons.AutoMirrored.Outlined.DriveFileMove, "Move to…") { pick { showMoveDialog = true } }
            SheetAction(Icons.Outlined.ContentCopy, "Copy as Markdown") { pick { clipboard.setText(AnnotatedString(viewModel.exportMarkdown())) } }
            SheetGap()
            SheetAction(Icons.Outlined.DeleteOutline, "Move to Trash", danger = true) { pick { actions.trash(page.id) } }
        }
    }

    if (showCoverPicker) {
        CoverPickerSheet(
            current = Cover.parse(state.page?.cover),
            onSelect = { raw ->
                viewModel.setCover(raw)
                if (raw == null || Cover.parse(raw)?.isPicture != true) showCoverPicker = false
            },
            onUploadPicture = {
                showCoverPicker = false
                pickCoverPicture.launch(arrayOf("image/*"))
            },
            onDismiss = { showCoverPicker = false },
        )
    }

    if (showEmojiPicker) {
        EmojiPickerSheet(
            currentIcon = state.page?.icon,
            onSelect = viewModel::setIcon,
            onDismiss = { showEmojiPicker = false },
        )
    }

    val movePage = state.page
    if (showMoveDialog && movePage != null) {
        MovePageDialog(movePage, state.allActivePages, state.workspaces, actions) { showMoveDialog = false }
    }

    if (showHistory) HistorySheet(viewModel) { showHistory = false }

    if (showColorDialog) {
        ColorPickerDialog(
            onPick = { color, background ->
                viewModel.setColorOnFocused(color, background)
                showColorDialog = false
            },
            onDismiss = { showColorDialog = false },
        )
    }

    if (showLinkDialog) {
        LinkInsertDialog(
            activePages = state.allActivePages,
            onInsert = viewModel::insertLinkInFocused,
            onDismiss = { showLinkDialog = false },
        )
    }

    if (showImageInsertDialog) {
        ImageEditDialog(
            initialAlt = "Image",
            initialUrl = "https://",
            onSave = { alt, url ->
                viewModel.convertFocusedToImage(alt = alt, url = url)
                showImageInsertDialog = false
            },
            onDismiss = { showImageInsertDialog = false },
        )
    }

    if (showAiTransformSheet) {
        AiTransformSheet(
            sourceText = aiSourceSnapshot.first,
            isSelection = aiSourceSnapshot.second,
            onRunTransform = viewModel::runAiTransform,
            onInsertBelow = viewModel::insertAiMarkdownBelow,
            onReplace = { md -> viewModel.replaceWithAiMarkdown(md, aiSourceSnapshot.second) },
            onOpenPage = { targetId ->
                showAiTransformSheet = false
                onOpenPage(targetId)
            },
            onDismiss = { showAiTransformSheet = false },
        )
    }

    if (showConflictDialog) {
        AlertDialog(
            onDismissRequest = { showConflictDialog = false },
            title = { Text("Conflict copy") },
            text = {
                Text(
                    "This page was created during sync because another device had overlapping edits on the original note. " +
                        "Review both notes, then remove the conflict label or delete this copy."
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        viewModel.resolveConflictCopy()
                        showConflictDialog = false
                    }
                ) {
                    Text("Mark resolved")
                }
            },
            dismissButton = {
                TextButton(onClick = { showConflictDialog = false }) { Text("Close") }
            },
        )
    }

    if (showSyncErrorDialog) {
        AlertDialog(
            onDismissRequest = { showSyncErrorDialog = false },
            title = { Text("Sync rejected this page") },
            text = { Text(state.page?.syncError ?: "Unknown sync error") },
            confirmButton = {
                TextButton(onClick = { showSyncErrorDialog = false }) { Text("OK") }
            },
        )
    }
}

/** Light status bar icons over a dark cover; the theme's own ones everywhere else. */
@Composable
private fun StatusBarIcons(light: Boolean) {
    val view = LocalView.current
    val dark = isSystemInDarkTheme()
    val window = (view.context as? Activity)?.window ?: return
    DisposableEffect(light, dark) {
        val bars = WindowCompat.getInsetsController(window, view)
        bars.isAppearanceLightStatusBars = !light && !dark
        onDispose { bars.isAppearanceLightStatusBars = !dark }
    }
}

/** The top of a page: cover edge to edge, a big icon sitting on its lower edge, where the page lives, its title. */
@Composable
private fun PageHeader(
    page: PageEntity,
    state: EditorUiState,
    cover: Cover?,
    side: Dp,
    coverHeight: Dp,
    onOpenPage: (String) -> Unit,
    onIcon: () -> Unit,
    onCover: () -> Unit,
    onAddCover: () -> Unit,
    onTitleChange: (String) -> Unit,
    onTitleFocus: () -> Unit,
    onTitleDone: () -> Unit,
    onConflict: () -> Unit,
    onSyncError: () -> Unit,
) {
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    // Every edit waits a moment before it syncs; only a longer wait is worth a word.
    val justNow = TimeUtil.formatRelativeTime(page.updatedAt) == "just now"
    val titleFocus = remember { FocusRequester() }
    LaunchedEffect(page.id) {
        if (state.title.isEmpty() && state.blocks.singleOrNull()?.editableText()?.isEmpty() == true) titleFocus.requestFocus()
    }
    Column(Modifier.fillMaxWidth().padding(bottom = 14.dp)) {
        if (cover != null) {
            Box(
                Modifier.layout { measurable, constraints ->
                    val px = side.roundToPx()
                    val w = constraints.maxWidth + px * 2
                    val p = measurable.measure(constraints.copy(minWidth = w, maxWidth = w))
                    layout(constraints.maxWidth, p.height) { p.place(-px, 0) }
                },
            ) {
                CoverBanner(cover = cover, height = coverHeight, onClick = onCover)
                if (!cover.isPale) {
                    Box(Modifier.fillMaxWidth().height(110.dp).background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.36f), Color.Transparent))))
                }
            }
        }
        if (!page.icon.isNullOrBlank()) {
            Box(
                Modifier
                    .pulledUp(if (cover != null) 38.dp else 0.dp)
                    .offset(x = (-6).dp)
                    .clip(RoundedCornerShape(16.dp))
                    .clickable(onClickLabel = "Change icon", onClick = onIcon)
                    .padding(6.dp),
            ) { PageGlyph(page.icon, 58.dp) }
        }
        Column(Modifier.fillMaxWidth()) {
            if (page.icon.isNullOrBlank() || cover == null) {
                Row(Modifier.offset(x = (-10).dp).padding(top = if (cover != null) 8.dp else 0.dp)) {
                    if (page.icon.isNullOrBlank()) Ghost(Icons.Outlined.EmojiEmotions, "Add icon", onIcon)
                    if (cover == null) Ghost(Icons.Outlined.Image, "Add cover", onAddCover)
                }
            }
            val place = listOfNotNull(state.currentWorkspace?.let { null to listOfNotNull(it.icon, it.name).joinToString(" ") }) +
                state.breadcrumbs.map { it.id to listOfNotNull(it.icon, it.title.ifBlank { "Untitled" }).joinToString(" ") }
            if (place.isNotEmpty()) {
                Row(Modifier.fillMaxWidth().padding(top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    place.forEachIndexed { i, (id, name) ->
                        if (i > 0) Text("  ›  ", style = MaterialTheme.typography.bodySmall, color = quiet)
                        Text(name, style = MaterialTheme.typography.bodySmall, color = quiet, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false)
                                .then(if (id != null) Modifier.clip(RoundedCornerShape(6.dp)).clickable { onOpenPage(id) } else Modifier)
                                .padding(vertical = 4.dp))
                    }
                }
            }
            BasicTextField(
                value = state.title,
                onValueChange = {
                    // A title is one line: Enter goes on to the text, and a pasted line break becomes a space.
                    onTitleChange(if ('\n' in it) it.trimEnd('\n').replace(Regex("\\s*\n\\s*"), " ") else it)
                    if (it.endsWith('\n')) onTitleDone()
                },
                textStyle = MaterialTheme.typography.headlineLarge.copy(color = MaterialTheme.colorScheme.onSurface),
                cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Next),
                keyboardActions = KeyboardActions(onNext = { onTitleDone() }),
                modifier = Modifier.fillMaxWidth().padding(top = 2.dp).focusRequester(titleFocus).onFocusChanged { if (it.isFocused) onTitleFocus() },
                decorationBox = { inner ->
                    Box {
                        if (state.title.isEmpty()) {
                            Text("Untitled", style = MaterialTheme.typography.headlineLarge, color = quiet.copy(alpha = 0.4f))
                        }
                        inner()
                    }
                },
            )
            Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    "Edited " + TimeUtil.formatRelativeTime(page.updatedAt) + if (page.dirty && !justNow) "  ·  not synced yet" else "",
                    style = MaterialTheme.typography.bodySmall, color = quiet.copy(alpha = 0.85f),
                )
                if (state.isConflictCopy) ConflictBadge(onClick = onConflict)
                if (!page.syncError.isNullOrBlank()) {
                    Text("Not accepted by the server", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.clickable(onClick = onSyncError))
                }
            }
        }
    }
}

/** Moves something up over what is above it, and everything below follows. */
private fun Modifier.pulledUp(by: Dp) = layout { measurable, constraints ->
    val p = measurable.measure(constraints)
    val dy = by.roundToPx()
    layout(p.width, (p.height - dy).coerceAtLeast(0)) { p.place(0, -dy) }
}

@Composable
private fun Ghost(icon: ImageVector, label: String, onClick: () -> Unit) {
    val color = MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        Modifier.clip(RoundedCornerShape(10.dp)).clickable(onClick = onClick).heightIn(min = 40.dp).padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(17.dp), tint = color)
        Text(label, style = MaterialTheme.typography.bodyMedium, color = color)
    }
}

@Composable
private fun LinkedPage(icon: String?, title: String, snippet: String?, onClick: () -> Unit) {
    Row(
        Modifier.offset(x = (-10).dp).fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable(onClick = onClick).padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PageTile(icon, size = 36.dp)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title.ifBlank { "Untitled" }, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (snippet != null) HighlightedSnippetText(snippet = snippet, style = MaterialTheme.typography.bodySmall, maxLines = 1)
        }
    }
}
