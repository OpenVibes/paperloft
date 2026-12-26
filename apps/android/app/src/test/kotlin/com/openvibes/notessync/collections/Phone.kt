package com.openvibes.notessync.collections

import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.platform.AbstractComposeView
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.AnnotatedString
import androidx.work.Configuration
import androidx.work.WorkManager
import com.openvibes.notessync.AppContainer
import com.openvibes.notessync.MainActivity
import com.openvibes.notessync.NotesSyncApp
import com.openvibes.notessync.data.local.NotesDatabase
import com.openvibes.notessync.data.local.SessionStore
import com.openvibes.notessync.data.local.TextEncryptor
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.shadows.ShadowChoreographer
import java.io.File
import java.time.Duration

/** The app with a database in memory and without the phone's keystore. */
class TestApp : NotesSyncApp() {
    override fun onCreate() {
        // Robolectric doesn't start the library's own provider.
        if (!WorkManager.isInitialized()) WorkManager.initialize(this, Configuration.Builder().build())
        super.onCreate()
    }

    override fun makeContainer() = object : AppContainer(this) {
        override val database: NotesDatabase by lazy { openDatabase() }
        override val sessionStore: SessionStore by lazy {
            SessionStore(this@TestApp, object : TextEncryptor {
                override fun encrypt(plainText: String) = plainText
                override fun decrypt(encoded: String) = encoded
            })
        }
    }
}

/** The real activity, tapped through what a screen reader uses, and drawn to pictures. */
class Phone {
    val app = RuntimeEnvironment.getApplication() as TestApp
    val container get() = app.container
    private val activity: ActivityController<MainActivity> = Robolectric.buildActivity(MainActivity::class.java)

    init {
        // A frame every 16 ms. Without this an open menu, which looks at its place in every frame, never lets go.
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
    }

    fun start() { activity.setup(); settle(600) }
    fun stop() { activity.pause().stop().destroy(); settle(50) }

    /** Runs app work while the main thread goes on. */
    fun <T> wait(work: suspend () -> T): T {
        val job = CoroutineScope(Dispatchers.IO).async { work() }
        until { job.isCompleted }
        job.getCompletionExceptionOrNull()?.let { throw it }
        @Suppress("OPT_IN_USAGE")
        return job.getCompleted()
    }

    /** Lets the screen, its animations and the answers come to rest. The phone's clock is made up, so the waiting is counted. */
    fun settle(millis: Int = 400) = repeat(millis / 16 + 1) {
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(16))
        Thread.sleep(8)
    }

    fun until(what: String = "it", done: () -> Boolean) {
        repeat(700) { if (done()) return; settle(16) }
        throw AssertionError("$what took too long; on screen: ${words()}")
    }

    /** Opens the drawer and the options of a workspace in it. */
    fun optionsOf(space: String) { tap("Open menu"); scrollTo(space); tap(space, long = true, exact = true) }

    fun back() { activity.get().onBackPressedDispatcher.onBackPressed(); settle(400) }

    fun words(): List<String> {
        draw()
        return nodes().flatMap(::all).mapNotNull { text(it).ifBlank { null } }
    }

    fun sees(what: String) = words().any { what in it }

    /** [exact]: nothing else but an icon in front. */
    fun tap(what: String, long: Boolean = false, exact: Boolean = false) {
        val key = if (long) SemanticsActions.OnLongClick else SemanticsActions.OnClick
        var found: SemanticsNode? = null
        for (n in 1..60) {
            draw()
            found = nodes().asReversed().firstNotNullOfOrNull { root -> all(root).filter { it.config.contains(key) && (if (exact) what in listOf(text(it), text(it).substringAfter(' ')) else what in text(it)) }.minByOrNull { text(it).length } }
            if (found != null) break
            settle(60)
        }
        val node = found ?: throw AssertionError("nothing to tap says \"$what\"; on screen: ${words()}")
        node.config[key].action!!()
        settle(500)
    }

    fun type(field: String, words: String) {
        draw()
        val node = nodes().asReversed().firstNotNullOfOrNull { root ->
            all(root).firstOrNull { it.config.contains(SemanticsActions.SetText) && (field in text(it) || it.children.any { c -> field in text(c) }) }
        } ?: throw AssertionError("no field says \"$field\"; on screen: ${words()}")
        node.config[SemanticsActions.SetText].action!!(AnnotatedString(words))
        settle(300)
    }

    /** Scrolls the list on screen until it shows [what] and nothing else but an icon in front. */
    fun scrollTo(what: String) {
        repeat(30) {
            if (words().any { what in listOf(it, it.substringAfter(' ')) }) return
            val list = nodes().asReversed().firstNotNullOf { root -> all(root).lastOrNull { it.config.contains(SemanticsProperties.VerticalScrollAxisRange) } }
            list.config[SemanticsActions.ScrollBy].action!!(0f, 300f)
            settle(300)
        }
        throw AssertionError("no \"$what\" in the list; on screen: ${words()}")
    }

    fun shot(name: String) {
        val out = File(System.getProperty("paperloft.shots") ?: return).apply { mkdirs() }
        draw() // only now are the rows laid out, and only then do their pictures load
        settle(900)
        draw()
        Thread.sleep(700) // pictures come from other threads, in real time
        settle(500)
        val picture = draw()
        File(out, "$name.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun text(n: SemanticsNode): String = (
        n.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() + n.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text } +
            listOfNotNull(n.config.getOrNull(SemanticsProperties.EditableText)?.text)
        ).joinToString(" ")

    /** Only what is really on screen: a closed drawer waits beside it. */
    private fun all(n: SemanticsNode): List<SemanticsNode> {
        val b = n.boundsInWindow
        val here = b.width > 0 && b.height > 0 && b.right > 1 && b.left < app.resources.displayMetrics.widthPixels
        return (if (here) listOf(n) else emptyList()) + n.children.flatMap(::all)
    }

    private fun nodes(): List<SemanticsNode> = windows().mapNotNull { composeView(it)?.getChildAt(0) as? RootForTest }.map { it.semanticsOwner.rootSemanticsNode }

    private fun composeView(v: View): AbstractComposeView? =
        v as? AbstractComposeView ?: (v as? ViewGroup)?.let { g -> (0 until g.childCount).firstNotNullOfOrNull { composeView(g.getChildAt(it)) } }

    @Suppress("UNCHECKED_CAST")
    private fun windows(): List<View> {
        val global = Class.forName("android.view.WindowManagerGlobal")
        val one = global.getMethod("getInstance").invoke(null)
        return (global.getDeclaredField("mViews").apply { isAccessible = true }.get(one) as List<View>).filter { it.isShown && it.width > 0 }
    }

    /** Dialogs on top and in the middle, the way a phone puts its windows together. */
    private fun draw(): Bitmap {
        repeat(40) {
            // While a list row fades out it is a layer that only a real screen can draw.
            try { return drawOnce() } catch (e: IllegalArgumentException) { settle(60) }
        }
        return drawOnce()
    }

    private fun drawOnce(): Bitmap {
        val m = app.resources.displayMetrics
        val picture = Bitmap.createBitmap(m.widthPixels, m.heightPixels, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(picture)
        for (v in windows()) {
            val p = v.layoutParams as? WindowManager.LayoutParams
            if (p != null && p.flags and WindowManager.LayoutParams.FLAG_DIM_BEHIND != 0) canvas.drawColor((p.dimAmount * 255).toInt() shl 24)
            canvas.save()
            canvas.translate((m.widthPixels - v.width) / 2f, (m.heightPixels - v.height) / 2f)
            v.draw(canvas)
            canvas.restore()
        }
        return picture
    }
}
