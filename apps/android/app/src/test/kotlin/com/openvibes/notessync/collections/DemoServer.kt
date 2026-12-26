package com.openvibes.notessync.collections

import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.remote.AuthResponse
import com.openvibes.notessync.data.remote.UserDto
import com.openvibes.notessync.util.TimeUtil
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import java.time.Instant

/** Made-up notes, and a server that answers just enough for the screens to look finished. */
class DemoServer(private val version: String = "0.9.0") {
    val web = MockWebServer()
    val url: String get() = web.url("/").toString()
    val paths = mutableListOf<String>()

    private fun ago(minutes: Int) = TimeUtil.formatUtcMs(Instant.now().minusSeconds(minutes * 60L))
    private val json = { body: String -> MockResponse().setHeader("Content-Type", "application/json").setBody(body) }

    init {
        web.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path!!.removePrefix("/api/v1/").removePrefix("/").substringBefore('?')
                synchronized(paths) { paths += path }
                val old = version.startsWith("0.8")
                return when {
                    path == "health" -> json("""{"status":"ok","version":"$version","db":true,"ollama":true}""")
                    path == "sync/pull" -> json("""{"pages":[],"cursor":1,"has_more":false,"workspaces":[]}""")
                    path == "sync/push" -> json("""{"results":[],"cursor":1,"workspace_results":[]}""")
                    path == "me/taste" -> json("""{"taste":""}""")
                    path == "tokens" -> json("""{"tokens":[{"id":"1","name":"Drafts",${if (old) "" else "\"app_name\":\"Hookmill\","}"created_at":"${ago(9000)}","last_used_at":"${ago(4)}"},{"id":"2","name":"Claude on my laptop","created_at":"${ago(20000)}"}]}""")
                    old -> MockResponse().setResponseCode(404).setBody("""{"detail":"Not Found"}""")
                    path == "pages-made-by" -> json("""{"made_by":{${(1..8).joinToString { """"post$it":{"source":"${if (it == 3) "app" else "mcp"}","app_name":${if (it == 3) "null" else "\"Hookmill\""},"key_name":null}""" }}}}""")
                    path == "collections/suggestions" -> json(
                        """{"groups":[
                        {"basis":"app","app_name":"Hookmill","note":"Made with a key for Hookmill.","pages":[
                          {"id":"a","title":"Post about the greenhouse","icon":"🏡","updated_at":"${ago(70)}","sub_pages":2},{"id":"b","title":"Alt text for the harbour set, short and plain","icon":null,"updated_at":"${ago(300)}","sub_pages":0}]},
                        {"basis":"key","key_name":"Claude on my laptop","note":"Made with the key “Claude on my laptop”, which wasn't for a named app at the time.","pages":[{"id":"c","title":"Kiln wiring notes","icon":null,"updated_at":"${ago(3000)}","sub_pages":0}]},
                        {"basis":"unknown","note":"Written by an agent before Paperloft kept track of keys, so it can't know which app they are from.","pages":[{"id":"d","title":"Meeting summary","icon":"🧭","updated_at":"${ago(90000)}","sub_pages":0}]}]}"""
                    )
                    else -> MockResponse().setResponseCode(404).setBody("""{"error":{"code":"not_found","message":"Not found"}}""")
                }
            }
        }
        web.start()
    }

    val auth = AuthResponse(UserDto("u", "demo", ago(90000)), "access", "refresh", 3600)

    val spaces = listOf(
        space("garden", "Garden", "🌿", color = "green"), space("studio", "Studio", null, color = "purple"),
        space("posts", "Hookmill", "🧵", "Hookmill", "blue", "preset:harbour"), space("papers", "Refgrove", "📑", "Refgrove", "orange"),
        space("tex", "Texloft", null, "Texloft"), space("minutes", "Minuteloft", "🧭", "Minuteloft"),
    )

    private fun space(id: String, name: String, icon: String?, app: String? = null, color: String? = null, cover: String? = null) = WorkspaceEntity(
        id, name, icon, listOf("garden", "studio", "posts", "tex", "minutes", "papers").indexOf(id).toDouble(), ago(9000), ago(9000), false, 1, 1, 1,
        kind = if (app == null) "own" else "app", appName = app, color = color, cover = cover, known = 3,
    )

    private fun page(id: String, title: String, icon: String?, space: String?, cover: String?, content: String, minutes: Int, parent: String? = null, favorite: Boolean = false) =
        PageEntity(id, parent, title, icon, content, minutes.toDouble(), favorite, ago(minutes + 500), ago(minutes), null, false, 1, 1, 1, false, 1, null, cover, space)

    val pages = listOf(
        page("start", "Getting started", "👋", null, null, "Welcome. Everything here is made up.\n", 12, favorite = true),
        page("reading", "Reading list", "📚", null, "preset:dunes", "- A book about paper\n- A book about glue\n", 200, favorite = true),
        page("spring", "Spring planting", "🌱", "garden", "preset:meadow", "Sow after the last frost.\n", 60),
        page("poster", "Poster ideas", "🖼️", "studio", "preset:overprint", "# Two inks\n\nTeal over orange. The overlap is the third colour.\n", 80),
        page("samples", "Paper samples", null, "studio", null, "Uncoated, 120 g. The grey one takes ink best.\n", 95),
        page("post1", "Launch thread", "🧵", "posts", "preset:ribbons", "Seven posts, one idea each.\n\nStart with the drawer that would not close.\n", 4),
        page("post2", "Week 51 ideas", "🗓️", "posts", null, "- A film of the kiln cooling\n- Why the index has no arrows\n", 130),
        page("post3", "Alt text for the harbour set, short and plain, in the order the eye goes", null, "posts", "preset:tiles", "Short, plain, in the order the eye goes. One sentence for each picture and no more than that.\n", 1500),
        page("post4", "Replies worth keeping", "💬", "posts", "preset:night", "", 3000),
        page("post5", "", null, "posts", null, "A page nobody named yet.\n", 9000),
        page("post6", "Post about the greenhouse", "🏡", "posts", "preset:poppies", "> [!TIP]\n> Say what broke before what works.\n\nThe door sticks in the rain.\n", 12000),
        page("post7", "Numbers of the year", "📊", "posts", null, "| Month | Posts |\n|---|---|\n| May | 12 |\n\nMost people came for the mistakes.\n", 90000),
        page("draft", "Second draft", null, "posts", null, "Shorter, with the drawer first.\n", 5, parent = "post1"),
        page("glaze", "Glaze tests on Friday", "🧭", "minutes", null, "Decided: glaze tests on Friday.\n", 45),
    ) + (1..300).map {
        page("paper$it", listOf("Attention in small rooms", "A quiet index", "Notes on paper folding", "How agents share a desk", "The cost of a long title that goes on for longer than it should")[it % 5] + " $it",
            "📑".takeIf { _ -> it % 3 == 0 }, "papers", listOf(null, "preset:dunes", null, "preset:saturn", "preset:blue", null, "preset:arches")[it % 7],
            "The summary of paper $it, in one plain sentence that is long enough to wrap.\n\n- and a point\n", it * 77)
    }
}
