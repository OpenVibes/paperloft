package com.openvibes.notessync

import android.os.Bundle
import com.openvibes.notessync.ui.components.NoteActions
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarDuration
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.fadeOut
import androidx.compose.animation.fadeIn
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.EaseOutCubic
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.PermanentNavigationDrawer
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.repository.PageTreeHelper
import com.openvibes.notessync.ui.components.SidebarDrawerContent
import com.openvibes.notessync.ui.screens.ai.AskAiScreen
import com.openvibes.notessync.ui.screens.ai.AskAiViewModel
import com.openvibes.notessync.ui.screens.auth.LoginScreen
import com.openvibes.notessync.ui.screens.auth.LoginViewModel
import com.openvibes.notessync.ui.screens.editor.EditorScreen
import com.openvibes.notessync.ui.screens.editor.EditorViewModel
import com.openvibes.notessync.ui.screens.home.HomeScreen
import com.openvibes.notessync.ui.screens.search.SearchScreen
import com.openvibes.notessync.ui.screens.search.SearchViewModel
import com.openvibes.notessync.ui.screens.settings.SettingsScreen
import com.openvibes.notessync.ui.screens.settings.SettingsViewModel
import com.openvibes.notessync.ui.screens.space.SpaceRoute
import com.openvibes.notessync.ui.screens.tidy.TidyScreen
import com.openvibes.notessync.ui.screens.tidy.TidyViewModel
import com.openvibes.notessync.ui.screens.trash.TrashScreen
import com.openvibes.notessync.ui.theme.NotesSyncTheme
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val container = (application as NotesSyncApp).container

        setContent {
            NotesSyncTheme {
                NotesSyncRoot(container = container)
            }
        }
    }
}

@Composable
private fun NotesSyncRoot(container: AppContainer) {
    val session by container.sessionStore.stateFlow.collectAsStateWithLifecycle(initialValue = null)
    val currentSession = session
    if (currentSession == null) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            CircularProgressIndicator()
        }
        return
    }

    val navController = rememberNavController()
    val startDestination = remember(currentSession.isLoggedIn) {
        if (currentSession.isLoggedIn) "workspace" else "login"
    }

    NavHost(
        navController = navController,
        startDestination = startDestination,
    ) {
        composable("login") {
            val vm: LoginViewModel = viewModel(factory = LoginViewModel.Factory(container))
            LoginScreen(
                viewModel = vm,
                onAuthenticated = {
                    navController.navigate("workspace") {
                        popUpTo("login") { inclusive = true }
                    }
                },
            )
        }

        composable("workspace") {
            WorkspaceShell(
                container = container,
                username = currentSession.username,
                authExpired = currentSession.authExpired,
                onRequireLogin = {
                    navController.navigate("login") {
                        popUpTo("workspace") { inclusive = true }
                    }
                },
            )
        }
    }
}

@Composable
private fun WorkspaceShell(
    container: AppContainer,
    username: String?,
    authExpired: Boolean,
    onRequireLogin: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val innerNav = rememberNavController()
    val drawerState = rememberDrawerState(initialValue = DrawerValue.Closed)

    val allNonPurged by container.pageRepository.observeAllNonPurged()
        .collectAsStateWithLifecycle(initialValue = emptyList())
    val workspaces by container.workspaceRepository.observeActive()
        .collectAsStateWithLifecycle(initialValue = emptyList())
    val activePages = remember(allNonPurged) { PageTreeHelper.activePages(allNonPurged) }
    val trashedPages = remember(allNonPurged) { PageTreeHelper.trashedPages(allNonPurged) }
    val syncStatus by container.syncEngine.status.collectAsStateWithLifecycle()

    val navBackStack by innerNav.currentBackStackEntryAsState()
    val currentRoute = navBackStack?.destination?.route ?: "home"
    val selectedPageId = navBackStack?.arguments?.getString("pageId")
    val selectedSpaceId = navBackStack?.arguments?.getString("spaceId")
    val serverIsOld by container.serverAge.isOld.collectAsStateWithLifecycle()

    val screenWidthDp = LocalConfiguration.current.screenWidthDp
    val isExpandedTablet = screenWidthDp >= 840
    val showDrawerButton = !isExpandedTablet

    LaunchedEffect(Unit) {
        container.syncCoordinator.triggerSyncNow()
    }
    // Each time the app comes to the front, because the server may have been updated meanwhile.
    LifecycleStartEffect(container) {
        val asking = scope.launch { container.serverAge.ask() }
        onStopOrDispose { asking.cancel() }
    }

    fun closeDrawerIfNeeded() {
        if (!isExpandedTablet) {
            scope.launch { drawerState.close() }
        }
    }

    fun openPage(pageId: String) {
        closeDrawerIfNeeded()
        innerNav.navigate("editor/$pageId") {
            launchSingleTop = true
        }
    }

    fun openSpace(id: String) {
        closeDrawerIfNeeded()
        innerNav.navigate("space/$id") { launchSingleTop = true }
    }

    fun createAndOpenPage(parentId: String?, workspaceId: String? = null) {
        closeDrawerIfNeeded()
        scope.launch {
            val created = container.pageRepository.createPage(parentId = parentId, workspaceId = workspaceId)
            innerNav.navigate("editor/${created.id}") {
                launchSingleTop = true
            }
        }
    }

    val snackbar = remember { SnackbarHostState() }

    /** Says what happened and offers to take it back. */
    fun offerUndo(message: String, undo: suspend () -> Unit) {
        scope.launch {
            snackbar.currentSnackbarData?.dismiss()
            val answer = snackbar.showSnackbar(message, actionLabel = "Undo", duration = SnackbarDuration.Long)
            if (answer == SnackbarResult.ActionPerformed) undo()
        }
    }

    val repo = container.pageRepository
    val spaces = container.workspaceRepository
    val openSpaceId by rememberUpdatedState(selectedSpaceId)
    val latestPages by rememberUpdatedState(allNonPurged)
    val openPageId by rememberUpdatedState(if (currentRoute.startsWith("editor")) selectedPageId else null)
    val actions = remember(container) {
        NoteActions(
            open = ::openPage,
            create = ::createAndOpenPage,
            rename = { id, title -> scope.launch { repo.renamePage(id, title) } },
            setIcon = { id, icon -> scope.launch { repo.setIcon(id, icon) } },
            toggleFavorite = { id -> scope.launch { repo.toggleFavorite(id) } },
            move = { id, parentId, workspaceId, changeWorkspace ->
                scope.launch {
                    val before = repo.getPage(id) ?: return@launch
                    if (!repo.movePage(id, parentId, workspaceId, changeWorkspace)) return@launch
                    offerUndo("Page moved") { repo.putBack(before) }
                }
            },
            trash = { id ->
                scope.launch {
                    val hidden = PageTreeHelper.collectSubtreeIds(latestPages, id)
                    repo.moveToTrash(id)
                    if (openPageId in hidden) innerNav.popBackStack("home", inclusive = false)
                    closeDrawerIfNeeded()
                    offerUndo("Moved to Trash") { repo.restoreFromTrash(id) }
                }
            },
            createWorkspace = { name, icon -> scope.launch { spaces.create(name, icon) } },
            renameWorkspace = { id, name -> scope.launch { spaces.rename(id, name) } },
            setWorkspaceIcon = { id, icon -> scope.launch { spaces.setIcon(id, icon) } },
            setWorkspaceColor = { id, color -> scope.launch { spaces.setColor(id, color) } },
            setWorkspaceCover = { id, cover -> scope.launch { spaces.setCover(id, cover) } },
            openSpace = ::openSpace,
            deleteWorkspace = { id, trash ->
                scope.launch {
                    val wasOpen = openSpaceId == id
                    // Its page leaves first, or it would show a workspace that is gone.
                    if (wasOpen) innerNav.popBackStack("home", inclusive = false)
                    val look = container.spaceLooks.of(id)
                    val deleted = spaces.delete(id, trash) ?: return@launch
                    closeDrawerIfNeeded()
                    val pages = if (deleted.parents.isEmpty()) "" else " Its pages are in ${if (trash) "the Trash" else "Personal"}."
                    offerUndo("“${deleted.workspace.name}” is gone.$pages") {
                        val now = spaces.bringBack(deleted)
                        container.spaceLooks.set(now, look)
                        if (wasOpen) openSpace(now)
                    }
                }
            },
        )
    }

    fun go(route: String) {
        closeDrawerIfNeeded()
        innerNav.navigate(route) {
            if (route == "home") popUpTo("home") { inclusive = false }
            launchSingleTop = true
        }
    }

    val drawerContent: @Composable () -> Unit = {
        SidebarDrawerContent(
            username = username,
            workspaces = workspaces,
            pages = activePages,
            trashedCount = trashedPages.size,
            selectedPageId = if (currentRoute.startsWith("editor")) selectedPageId else null,
            selectedSpaceId = selectedSpaceId,
            serverIsOld = serverIsOld,
            currentRoute = currentRoute,
            syncStatus = syncStatus,
            actions = actions,
            onHome = { go("home") },
            onSearch = { go("search") },
            onAskAi = { go("ask_ai") },
            onTrash = { go("trash") },
            onSettings = { go("settings") },
            onSyncNow = { container.syncCoordinator.triggerSyncNow() },
        )
    }

    val hostContent: @Composable () -> Unit = {
        WorkspaceNavHost(
            innerNav = innerNav,
            container = container,
            workspaces = workspaces,
            activePages = activePages,
            trashedPages = trashedPages,
            syncStatus = syncStatus,
            authExpired = authExpired,
            showDrawerButton = showDrawerButton,
            onOpenDrawer = { scope.launch { drawerState.open() } },
            drawerOpen = isExpandedTablet || drawerState.targetValue == DrawerValue.Open,
            actions = actions,
            serverIsOld = serverIsOld,
            onRequireLogin = onRequireLogin,
            say = { text -> scope.launch { snackbar.showSnackbar(text) } },
            offerUndo = ::offerUndo,
        )
    }

    Box(Modifier.fillMaxSize()) {
    if (isExpandedTablet) {
        PermanentNavigationDrawer(
            drawerContent = drawerContent,
            content = hostContent,
        )
    } else {
        ModalNavigationDrawer(
            drawerState = drawerState,
            drawerContent = drawerContent,
            content = hostContent,
        )
        // Registered after the NavHost inside the drawer content, so it takes precedence over it:
        // Back closes an open drawer before it navigates back.
        BackHandler(enabled = drawerState.isOpen) {
            scope.launch { drawerState.close() }
        }
    }
        // Above the round button on Home, and above the keyboard: a line behind it has an Undo nobody can see.
        SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).navigationBarsPadding().imePadding().padding(bottom = if (currentRoute == "home") 84.dp else 8.dp))
    }
}

@Composable
private fun WorkspaceNavHost(
    innerNav: androidx.navigation.NavHostController,
    container: AppContainer,
    workspaces: List<WorkspaceEntity>,
    activePages: List<PageEntity>,
    trashedPages: List<PageEntity>,
    syncStatus: com.openvibes.notessync.data.sync.SyncStatus,
    authExpired: Boolean,
    showDrawerButton: Boolean,
    onOpenDrawer: () -> Unit,
    drawerOpen: Boolean,
    actions: NoteActions,
    serverIsOld: Boolean,
    onRequireLogin: () -> Unit,
    say: (String) -> Unit,
    offerUndo: (message: String, undo: suspend () -> Unit) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val onOpenPage = actions.open

    NavHost(
        navController = innerNav,
        startDestination = "home",
        // A page comes in from the side it will leave to: short, and out of the way.
        enterTransition = { fadeIn(tween(180)) + slideInHorizontally(tween(260, easing = EaseOutCubic)) { it / 10 } },
        exitTransition = { fadeOut(tween(120)) },
        popEnterTransition = { fadeIn(tween(180)) },
        popExitTransition = { fadeOut(tween(140)) + slideOutHorizontally(tween(200, easing = EaseOutCubic)) { it / 10 } },
    ) {
        composable("home") {
            HomeScreen(
                workspaces = workspaces,
                activePages = activePages,
                syncStatus = syncStatus,
                authExpired = authExpired,
                showDrawerButton = showDrawerButton,
                serverIsOld = serverIsOld,
                onOpenDrawer = onOpenDrawer,
                onOpenSearch = { innerNav.navigate("search") },
                onOpenAskAi = { innerNav.navigate("ask_ai") },
                actions = actions,
                onSyncNow = { container.syncCoordinator.triggerSyncNow() },
                onReSignIn = onRequireLogin,
            )
        }

        composable(
            route = "editor/{pageId}",
            arguments = listOf(navArgument("pageId") { type = NavType.StringType }),
        ) { backStackEntry ->
            val pageId = backStackEntry.arguments?.getString("pageId").orEmpty()
            val vm: EditorViewModel = viewModel(
                key = "editor-$pageId",
                factory = EditorViewModel.Factory(pageId, container),
            )
            EditorScreen(
                viewModel = vm,
                actions = actions,
                drawerOpen = drawerOpen,
                onNavigateBack = { innerNav.popBackStack() },
                onOpenPage = onOpenPage,
                onOpenAskAiForPage = { pid -> innerNav.navigate("ask_ai?pageId=$pid") },
            )
        }

        composable(
            route = "space/{spaceId}",
            arguments = listOf(navArgument("spaceId") { type = NavType.StringType }),
        ) { entry ->
            val id = entry.arguments?.getString("spaceId").orEmpty()
            SpaceRoute(id, container, workspaces, activePages, serverIsOld, drawerOpen, actions, say, onGone = {
                innerNav.popBackStack("home", inclusive = false)
            }, onNavigateBack = { innerNav.popBackStack() })
        }

        composable("tidy") {
            val vm: TidyViewModel = viewModel(factory = TidyViewModel.Factory(container))
            val state by vm.uiState.collectAsStateWithLifecycle()
            TidyScreen(
                state = state,
                onMove = { ids, name -> vm.move(ids, name) { message, undo -> offerUndo(message) { undo()?.let(say) } } },
                onRetry = vm::load,
                onNavigateBack = { innerNav.popBackStack() },
            )
        }

        composable("search") {
            val vm: SearchViewModel = viewModel(factory = SearchViewModel.Factory(container))
            SearchScreen(
                viewModel = vm,
                onNavigateBack = { innerNav.popBackStack() },
                onOpenPage = onOpenPage,
            )
        }

        composable(
            route = "ask_ai?pageId={pageId}",
            arguments = listOf(
                navArgument("pageId") {
                    type = NavType.StringType
                    nullable = true
                    defaultValue = null
                }
            ),
        ) { backStackEntry ->
            val scopedId = backStackEntry.arguments?.getString("pageId")
            val vm: AskAiViewModel = viewModel(
                key = "ask_ai-${scopedId ?: "all"}",
                factory = AskAiViewModel.Factory(scopedId, container),
            )
            AskAiScreen(
                viewModel = vm,
                onNavigateBack = { innerNav.popBackStack() },
                onOpenPage = onOpenPage,
            )
        }

        composable("trash") {
            TrashScreen(
                trashedPages = trashedPages,
                onNavigateBack = { innerNav.popBackStack() },
                onRestore = { id -> scope.launch { container.pageRepository.restoreFromTrash(id) } },
                onPurge = { id -> scope.launch { container.pageRepository.purgePage(id) } },
                onEmptyTrash = { scope.launch { container.pageRepository.emptyTrash() } },
            )
        }

        composable("settings") {
            val vm: SettingsViewModel = viewModel(factory = SettingsViewModel.Factory(container))
            SettingsScreen(
                viewModel = vm,
                onNavigateBack = { innerNav.popBackStack() },
                onLoggedOut = onRequireLogin,
                onTidyUp = { innerNav.navigate("tidy") },
            )
        }
    }
}
