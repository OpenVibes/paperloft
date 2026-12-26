package com.openvibes.notessync.collections

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The real screens on made-up notes: what a person taps, and with `-Dpaperloft.shots=<folder>` a picture of each,
 * on a small and a large phone, light and dark, and once with large text.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(application = TestApp::class, sdk = [35], qualifiers = "w360dp-h780dp-xhdpi")
class ScreensTest {
    private fun with(demo: DemoServer, work: Phone.() -> Unit) {
        val phone = Phone()
        phone.wait {
            phone.container.sessionStore.saveAuthSession(demo.url, demo.auth)
            demo.spaces.forEach { phone.container.database.workspaceDao().upsert(it) }
            phone.container.database.pageDao().upsertAll(demo.pages)
        }
        phone.start()
        try { phone.work() } finally { phone.stop(); demo.web.shutdown() }
    }

    private fun Phone.tour(set: String) {
        shot("android-home-$set")
        tap("Open menu"); shot("android-drawer-$set")
        scrollTo("Minuteloft"); shot("android-drawer-end-$set"); back()
        optionsOf("Hookmill"); shot("android-options-$set")
        tap("Open as a page"); shot("android-cards-$set")
        tap("List", exact = true)
        until("who made the pages") { sees("Hookmill  ·  1 sub-page") }
        shot("android-list-$set")
        tap("Options for Hookmill"); tap("Delete collection"); shot("android-delete-$set")
        tap("Cancel")
        back()
        optionsOf("Texloft"); tap("Open as a page"); shot("android-empty-$set")
        back()
        tap("Open menu"); tap("Settings"); tapInSettings("Look through them", set)
        until("the suggestions") { sees("Kiln wiring notes") }
        shot("android-tidy-$set")
        back(); back()
    }

    private fun Phone.tapInSettings(what: String, set: String) {
        scrollTo(what)
        shot("android-keys-$set")
        tap(what)
    }

    @Test fun `small and light`() = with(DemoServer()) { tour("360-light") }

    @Test @Config(qualifiers = "w360dp-h780dp-night-xhdpi") fun `small and dark`() = with(DemoServer()) { tour("360-dark") }

    @Test @Config(qualifiers = "w412dp-h915dp-xhdpi") fun `large and light`() = with(DemoServer()) { tour("412-light") }

    @Test @Config(qualifiers = "w412dp-h915dp-night-xhdpi") fun `large and dark`() = with(DemoServer()) { tour("412-dark") }

    @Test fun `large text`() {
        RuntimeEnvironment.setFontScale(1.3f)
        with(DemoServer()) { tour("360-large-text") }
    }

    @Test fun `one page, 300 pages and a workspace of one's own`() = with(DemoServer()) {
        for ((name, shot) in listOf("Studio" to "workspace", "Minuteloft" to "one", "Refgrove" to "300")) {
            optionsOf(name); tap("Open as a page"); shot("android-$shot-360-light")
            back()
        }
    }

    @Test fun `search, sort, colour, rename and the way from a page to its collection`() = with(DemoServer()) {
        tap("Launch thread")
        tap("🧵 Hookmill", exact = true)
        assertTrue(sees("What Hookmill writes lands here") && sees("8 pages"))
        type("Search in Hookmill", "drawer")
        until("the search") { sees("Second draft") && !sees("Week 51 ideas") }
        assertTrue("where a page inside is", sees("Launch thread"))
        type("Search in Hookmill", "nowhere")
        until("nothing found") { sees("No page in Hookmill has “nowhere” in it.") }
        type("Search in Hookmill", "")
        until("all again") { sees("Week 51 ideas") }
        tap("My order"); tap("Title", exact = true)
        assertEquals("TITLE", container.spaceLooks.of("posts").sort.name)

        tap("Options for Hookmill"); tap("Color"); tap("Green", exact = true)
        until("the colour") { wait { container.workspaceRepository.get("posts")!!.color } == "green" }
        tap("Options for Hookmill"); tap("Rename"); type("Hookmill", "Posts"); tap("Save")
        until("the name") { sees("Posts") && wait { container.workspaceRepository.get("posts")!!.name } == "Posts" }
        assertEquals("Hookmill", wait { container.workspaceRepository.get("posts")!!.appName })
    }

    @Test fun `delete, undo and move`() = with(DemoServer()) {
        fun pagesInside() = wait { container.database.pageDao().getInWorkspace("posts").map { it.id }.toSet() }
        val before = pagesInside()
        for (trash in listOf(false, true)) {
            optionsOf("Hookmill"); tap("Open as a page")
            tap("Options for Hookmill"); tap("Delete collection")
            if (trash) tap("Move its pages to the Trash")
            tap("Delete collection", exact = true)
            until("the message") { sees("“Hookmill” is gone. Its pages are in ${if (trash) "the Trash" else "Personal"}.") }
            assertFalse("its own page closes", sees("What Hookmill writes lands here"))
            assertEquals(emptySet<String>(), pagesInside())
            assertEquals(trash, wait { container.pageRepository.getPage("post1")!!.deletedAt != null })
            tap("Undo", exact = true)
            until("the way back") { pagesInside() == before && sees("What Hookmill writes lands here") }
            assertEquals(null, wait { container.pageRepository.getPage("post1")!!.deletedAt })
            back()
        }
        tap("Glaze tests on Friday", long = true); tap("Move to")
        assertTrue(sees("Collections"))
        shot("android-move-360-light")
        tap("Texloft")
        until("the move") { wait { container.pageRepository.getPage("glaze")!!.workspaceId } == "tex" }
        tap("Undo", exact = true)
        until("the page is back") { wait { container.pageRepository.getPage("glaze")!!.workspaceId } == "minutes" }
    }

    @Test fun `an older server`() {
        val demo = DemoServer("0.8.0")
        with(demo) {
            until("the version") { container.serverAge.isOld.value }
            optionsOf("Garden")
            assertFalse(sees("Color"))
            tap("Open as a page")
            assertFalse(sees("Add cover"))
            tap("List", exact = true)
            settle(300)
            back()
            tap("Open menu"); tap("Settings")
            until("the keys") { scrollTo("Claude on my laptop"); true }
            shot("android-old-server-360-light")
            assertFalse(sees("Set app") || sees("Tidy up"))
            tap("Create API token")
            assertFalse(sees("This key is for"))
            tap("Cancel")
            assertTrue("nothing new is even asked", demo.paths.none { it.startsWith("collections") || it == "pages-made-by" })
        }
    }
}
