package com.openvibes.notessync.ui.screens.editor

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.DriveFileMove
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.QuestionAnswer
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material.icons.outlined.StarOutline
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.openvibes.notessync.data.repository.PageTreeHelper
import com.openvibes.notessync.markdown.BlockTargetType
import com.openvibes.notessync.markdown.MarkdownBlock
import com.openvibes.notessync.markdown.MarkdownTable
import com.openvibes.notessync.ui.components.ConflictBadge
import com.openvibes.notessync.ui.components.EmojiPickerSheet
import com.openvibes.notessync.ui.components.ChangeCoverChip
import com.openvibes.notessync.ui.components.Cover
import com.openvibes.notessync.ui.components.CoverBanner
import com.openvibes.notessync.ui.components.CoverPickerSheet
import com.openvibes.notessync.ui.components.CoverPreset
import androidx.compose.ui.layout.layout
import com.openvibes.notessync.ui.components.HighlightedSnippetText
import com.openvibes.notessync.ui.components.PagePickerDialog
import com.openvibes.notessync.ui.components.TableFooter
import com.openvibes.notessync.ui.components.TableRow
import com.openvibes.notessync.ui.components.TableUi
import com.openvibes.notessync.ui.components.rememberTableWidths
import com.openvibes.notessync.util.TimeUtil

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditorScreen(
    viewModel: EditorViewModel,
    showDrawerButton: Boolean,
    onOpenDrawer: () -> Unit,
    onNavigateBack: () -> Unit,
    onOpenPage: (String) -> Unit,
    onOpenAskAiForPage: (String) -> Unit,
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val focusManager = LocalFocusManager.current
    val clipboard = LocalClipboardManager.current

    var showEmojiPicker by remember { mutableStateOf(false) }
    var showCoverPicker by remember { mutableStateOf(false) }
    var showOverflowMenu by remember { mutableStateOf(false) }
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
    LaunchedEffect(state.fileMessage) {
        val message = state.fileMessage ?: return@LaunchedEffect
        snackbarHostState.showSnackbar(message)
        viewModel.consumeFileMessage()
    }

    Scaffold(
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
          Column {
            TopAppBar(
                title = {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        if (state.breadcrumbs.isNotEmpty()) {
                            val parent = state.breadcrumbs.last()
                            Text(
                                text = "${parent.icon.orEmpty()} ${parent.title.ifBlank { "Untitled" }}".trim(),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier
                                    .weight(1f, fill = false)
                                    .clickable { onOpenPage(parent.id) },
                            )
                        } else {
                            Text(
                                text = state.title.ifBlank { "Untitled" },
                                style = MaterialTheme.typography.titleMedium,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false),
                            )
                        }
                        if (state.isConflictCopy) {
                            ConflictBadge(onClick = { showConflictDialog = true })
                        }
                        if (!state.page?.syncError.isNullOrBlank()) {
                            IconButton(
                                onClick = { showSyncErrorDialog = true },
                                modifier = Modifier.size(24.dp),
                            ) {
                                Icon(
                                    Icons.Outlined.ErrorOutline,
                                    contentDescription = "Sync error",
                                    tint = MaterialTheme.colorScheme.error,
                                    modifier = Modifier.size(18.dp),
                                )
                            }
                        }
                    }
                },
                navigationIcon = {
                    if (showDrawerButton) {
                        IconButton(onClick = onOpenDrawer) {
                            Icon(Icons.Outlined.Menu, contentDescription = "Menu")
                        }
                    } else {
                        IconButton(onClick = onNavigateBack) {
                            Icon(Icons.AutoMirrored.Outlined.ArrowBack, contentDescription = "Back")
                        }
                    }
                },
                actions = {
                    val page = state.page
                    if (page != null) {
                        IconButton(onClick = viewModel::toggleFavorite) {
                            Icon(
                                imageVector = if (page.isFavorite) Icons.Outlined.Star else Icons.Outlined.StarOutline,
                                contentDescription = "Favorite",
                                tint = if (page.isFavorite) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        IconButton(
                            onClick = {
                                aiSourceSnapshot = viewModel.selectedTextOrWholePage()
                                showAiTransformSheet = true
                            }
                        ) {
                            Icon(Icons.Outlined.AutoAwesome, contentDescription = "AI transform")
                        }
                        IconButton(onClick = { onOpenAskAiForPage(page.id) }) {
                            Icon(Icons.Outlined.QuestionAnswer, contentDescription = "Ask AI about this page")
                        }
                        Box {
                            IconButton(onClick = { showOverflowMenu = true }) {
                                Icon(Icons.Outlined.MoreVert, contentDescription = "More options")
                            }
                            DropdownMenu(
                                expanded = showOverflowMenu,
                                onDismissRequest = { showOverflowMenu = false },
                            ) {
                                DropdownMenuItem(
                                    text = { Text("Add sub-page") },
                                    leadingIcon = { Icon(Icons.Outlined.Add, contentDescription = null) },
                                    onClick = {
                                        showOverflowMenu = false
                                        viewModel.createSubPage(onOpenPage)
                                    },
                                )
                                if (page.cover == null) {
                                    DropdownMenuItem(
                                        text = { Text("Add cover") },
                                        leadingIcon = { Icon(Icons.Outlined.Image, contentDescription = null) },
                                        onClick = {
                                            showOverflowMenu = false
                                            viewModel.setCover(Cover(Cover.Source.Preset(CoverPreset.suggested(page.id).name)).raw)
                                        },
                                    )
                                } else {
                                    DropdownMenuItem(
                                        text = { Text("Change cover") },
                                        leadingIcon = { Icon(Icons.Outlined.Image, contentDescription = null) },
                                        onClick = {
                                            showOverflowMenu = false
                                            showCoverPicker = true
                                        },
                                    )
                                }
                                DropdownMenuItem(
                                    text = { Text("Import PDF") },
                                    leadingIcon = { Icon(Icons.Outlined.PictureAsPdf, contentDescription = null) },
                                    onClick = {
                                        showOverflowMenu = false
                                        startPdf()
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("Move to…") },
                                    leadingIcon = { Icon(Icons.AutoMirrored.Outlined.DriveFileMove, contentDescription = null) },
                                    onClick = {
                                        showOverflowMenu = false
                                        showMoveDialog = true
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("Copy Markdown") },
                                    leadingIcon = { Icon(Icons.Outlined.ContentCopy, contentDescription = null) },
                                    onClick = {
                                        showOverflowMenu = false
                                        clipboard.setText(AnnotatedString(viewModel.exportMarkdown()))
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("Move to Trash", color = MaterialTheme.colorScheme.error) },
                                    leadingIcon = {
                                        Icon(
                                            Icons.Outlined.DeleteOutline,
                                            contentDescription = null,
                                            tint = MaterialTheme.colorScheme.error,
                                        )
                                    },
                                    onClick = {
                                        showOverflowMenu = false
                                        viewModel.moveToTrash(onNavigateBack)
                                    },
                                )
                            }
                        }
                    }
                },
            )
            val fileJob = state.fileJob
            if (fileJob != null) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 4.dp),
                ) {
                    CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp)
                    Text(fileJob, style = MaterialTheme.typography.labelLarge)
                }
            }
          }
        },
        bottomBar = {
            if (state.focusedBlockId != null) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .navigationBarsPadding()
                        .imePadding(),
                ) {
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
                            onDismiss = {
                                val fid = state.focusedBlockId
                                if (fid != null) {
                                    viewModel.onBlockValueChange(fid, "", TextRange.Zero, null)
                                }
                            },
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
        val page = state.page
        if (state.isLoading) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding),
                contentAlignment = Alignment.Center,
            ) {
                CircularProgressIndicator()
            }
            return@Scaffold
        }

        if (page == null) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding),
                contentAlignment = Alignment.Center,
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Page not found or deleted", style = MaterialTheme.typography.titleMedium)
                    OutlinedButton(onClick = onNavigateBack) { Text("Back") }
                }
            }
            return@Scaffold
        }

        val listState = rememberLazyListState()
        BoxWithConstraints(Modifier.fillMaxSize().padding(padding)) {
        val columnWidth = maxWidth - 40.dp
        // Every table's rows are items of this list of their own, so a table of any size costs only the rows on
        // screen. What the user does in a table is kept here, outside the rows.
        val tables = remember { mutableMapOf<String, TableUi>() }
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
                if (!isVisible) {
                    listState.animateScrollToItem(itemIndex)
                }
            }
        }

        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(horizontal = 20.dp, vertical = 14.dp),
        ) {
            // Header: Cover + Icon + Large Title + Meta
            item(key = "page-header") {
                val cover = Cover.parse(page.cover)
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(bottom = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (cover != null) {
                        // Edge to edge: undo the list's 20 dp side and 14 dp top padding.
                        Box(
                            modifier = Modifier.layout { measurable, constraints ->
                                val side = 20.dp.roundToPx()
                                val top = 14.dp.roundToPx()
                                val w = constraints.maxWidth + side * 2
                                val p = measurable.measure(constraints.copy(minWidth = w, maxWidth = w))
                                layout(constraints.maxWidth, (p.height - top).coerceAtLeast(0)) { p.place(-side, -top) }
                            },
                        ) {
                            CoverBanner(cover = cover, onClick = { showCoverPicker = true })
                            ChangeCoverChip(
                                onClick = { showCoverPicker = true },
                                modifier = Modifier.align(Alignment.BottomEnd).padding(horizontal = 14.dp, vertical = 6.dp),
                            )
                        }
                        Spacer(Modifier.height(4.dp))
                    }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Surface(
                            onClick = { showEmojiPicker = true },
                            color = MaterialTheme.colorScheme.surfaceVariant,
                            shape = RoundedCornerShape(8.dp),
                        ) {
                            Text(
                                text = page.icon ?: "Add icon",
                                fontSize = if (page.icon != null) 24.sp else 13.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(
                                    horizontal = if (page.icon != null) 10.dp else 10.dp,
                                    vertical = 5.dp,
                                ),
                            )
                        }
                        if (cover == null) {
                            Surface(
                                onClick = { viewModel.setCover(Cover(Cover.Source.Preset(CoverPreset.suggested(page.id).name)).raw) },
                                color = MaterialTheme.colorScheme.surfaceVariant,
                                shape = RoundedCornerShape(8.dp),
                            ) {
                                Text(
                                    text = "Add cover",
                                    fontSize = 13.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                                )
                            }
                        }
                        Text(
                            text = buildString {
                                append("Updated ")
                                append(TimeUtil.formatRelativeTime(page.updatedAt))
                                if (page.dirty) append(" · Unsynced")
                            },
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }

                    BasicTextField(
                        value = state.title,
                        onValueChange = viewModel::onTitleChange,
                        textStyle = MaterialTheme.typography.headlineLarge.copy(
                            color = MaterialTheme.colorScheme.onSurface,
                        ),
                        cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                        modifier = Modifier
                            .fillMaxWidth()
                            .onFocusChanged { if (it.isFocused) viewModel.onFocusBlock(null) },
                        decorationBox = { inner ->
                            Box {
                                if (state.title.isEmpty()) {
                                    Text(
                                        "Untitled",
                                        style = MaterialTheme.typography.headlineLarge,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.45f),
                                    )
                                }
                                inner()
                            }
                        },
                    )
                }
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
                    onShowTable = { tables[block.id]?.raw = false },
                ) } }
            }

            // Tap-to-continue area below blocks
            item(key = "editor-tap-area") {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(56.dp)
                        .clickable { viewModel.appendOrFocusTrailingParagraph() },
                )
            }

            // Sub-pages section
            item(key = "subpages-section") {
                HorizontalDivider(modifier = Modifier.padding(vertical = 8.dp))
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            "Sub-pages",
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        TextButton(onClick = { viewModel.createSubPage(onOpenPage) }) {
                            Icon(Icons.Outlined.Add, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("Add sub-page")
                        }
                    }

                    if (state.subPages.isEmpty()) {
                        Text(
                            "No sub-pages yet.",
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    } else {
                        for (child in state.subPages) {
                            Surface(
                                color = MaterialTheme.colorScheme.surfaceContainer,
                                shape = RoundedCornerShape(8.dp),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { onOpenPage(child.id) },
                            ) {
                                Row(
                                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    if (!child.icon.isNullOrBlank()) {
                                        Text(child.icon)
                                    } else {
                                        Icon(
                                            Icons.Outlined.Description,
                                            contentDescription = null,
                                            modifier = Modifier.size(16.dp),
                                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                    }
                                    Text(
                                        text = child.title.ifBlank { "Untitled" },
                                        style = MaterialTheme.typography.bodyMedium,
                                        modifier = Modifier.weight(1f),
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // Related pages section
            item(key = "related-section") {
                Spacer(Modifier.height(12.dp))
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            "Related pages",
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        IconButton(
                            onClick = viewModel::refreshRelatedPages,
                            modifier = Modifier.size(28.dp),
                        ) {
                            Icon(Icons.Outlined.Refresh, contentDescription = "Refresh related", modifier = Modifier.size(16.dp))
                        }
                    }

                    when (val rel = state.relatedState) {
                        is RelatedPagesState.Idle, is RelatedPagesState.Loading -> {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp)
                                Text(
                                    "Finding related notes…",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                        is RelatedPagesState.LocalOnly -> {
                            Text(
                                "Sync this page first to discover semantically related notes.",
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        is RelatedPagesState.Offline -> {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Icon(
                                    Icons.Outlined.CloudOff,
                                    contentDescription = null,
                                    modifier = Modifier.size(16.dp),
                                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                                Text(
                                    "AI needs a connection to show related pages.",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                        is RelatedPagesState.Unavailable -> {
                            Text(
                                rel.message,
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        is RelatedPagesState.Loaded -> {
                            if (rel.items.isEmpty()) {
                                Text(
                                    "No related pages found yet.",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            } else {
                                for (item in rel.items) {
                                    Surface(
                                        color = MaterialTheme.colorScheme.surfaceContainer,
                                        shape = RoundedCornerShape(8.dp),
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clickable { onOpenPage(item.pageId) },
                                    ) {
                                        Column(
                                            modifier = Modifier.padding(12.dp),
                                            verticalArrangement = Arrangement.spacedBy(4.dp),
                                        ) {
                                            Row(
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                Text(item.icon ?: "📄")
                                                Text(
                                                    item.title.ifBlank { "Untitled" },
                                                    style = MaterialTheme.typography.bodyMedium,
                                                )
                                            }
                                            if (item.snippet.isNotBlank()) {
                                                HighlightedSnippetText(
                                                    snippet = item.snippet,
                                                    style = MaterialTheme.typography.labelMedium,
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                Spacer(Modifier.height(36.dp))
            }
        }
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

    if (showMoveDialog && state.page != null) {
        val currentId = state.page!!.id
        val excluded = remember(state.allActivePages, currentId) {
            PageTreeHelper.collectSubtreeIds(state.allActivePages, currentId)
        }
        PagePickerDialog(
            title = "Move page to",
            pages = state.allActivePages,
            excludedIds = excluded,
            allowRootOption = true,
            onSelect = { dest -> viewModel.movePage(dest?.id) },
            onDismiss = { showMoveDialog = false },
        )
    }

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
