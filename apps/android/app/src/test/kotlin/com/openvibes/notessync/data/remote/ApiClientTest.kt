package com.openvibes.notessync.data.remote

import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.io.IOException
import java.net.ServerSocket
import java.security.cert.CertificateException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import javax.net.ssl.SSLException
import javax.net.ssl.SSLHandshakeException
import kotlin.concurrent.thread

class ApiClientTest {

    private lateinit var server: MockWebServer

    private class FakeSessionAccessor(
        private var baseUrl: String,
        var accessToken: String?,
        var refreshToken: String?,
    ) : AuthSessionAccessor {
        var expiredCalled = false

        override suspend fun getBaseUrl(): String = baseUrl
        override suspend fun getAccessToken(): String? = accessToken
        override suspend fun getRefreshToken(): String? = refreshToken
        override suspend fun onTokensRefreshed(response: AuthResponse) {
            accessToken = response.accessToken
            refreshToken = response.refreshToken
        }

        override suspend fun onSessionExpired() {
            expiredCalled = true
        }
    }

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    @Test
    fun refreshesTokenOnceOnTokenExpiredAndRetriesOriginalRequest() = runTest {
        val accessor = FakeSessionAccessor(
            baseUrl = server.url("/").toString().trimEnd('/'),
            accessToken = "old-access",
            refreshToken = "old-refresh",
        )
        val client = ApiClient(accessor)

        // 1. Original /me call returns 401 token_expired
        server.enqueue(
            MockResponse()
                .setResponseCode(401)
                .setBody("""{"error":{"code":"token_expired","message":"Token expired"}}""")
        )
        // 2. Refresh call succeeds with rotated tokens
        server.enqueue(
            MockResponse()
                .setResponseCode(200)
                .setBody(
                    """{
                        "user":{"id":"u1","username":"devtest_u","created_at":"2026-12-01T00:00:00.000Z"},
                        "access_token":"new-access",
                        "refresh_token":"new-refresh",
                        "expires_in":3600
                    }"""
                )
        )
        // 3. Retried /me call succeeds
        server.enqueue(
            MockResponse()
                .setResponseCode(200)
                .setBody("""{"user":{"id":"u1","username":"devtest_u","created_at":"2026-12-01T00:00:00.000Z"}}""")
        )

        val me = client.me()
        assertEquals("devtest_u", me.user.username)
        assertEquals("new-access", accessor.accessToken)
        assertEquals("new-refresh", accessor.refreshToken)

        val req1 = server.takeRequest()
        assertEquals("/api/v1/me", req1.path)
        assertEquals("Bearer old-access", req1.getHeader("Authorization"))

        val req2 = server.takeRequest()
        assertEquals("/api/v1/auth/refresh", req2.path)
        assertTrue(req2.body.readUtf8().contains("old-refresh"))

        val req3 = server.takeRequest()
        assertEquals("/api/v1/me", req3.path)
        assertEquals("Bearer new-access", req3.getHeader("Authorization"))
    }

    @Test
    fun concurrentExpiredRequestsRefreshOnlyOnce() = runTest {
        val accessor = FakeSessionAccessor(
            baseUrl = server.url("/").toString().trimEnd('/'),
            accessToken = "expired-jwt",
            refreshToken = "refresh-1",
        )
        val client = ApiClient(accessor)
        val refreshCount = AtomicInteger(0)

        server.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
            override fun dispatch(request: okhttp3.mockwebserver.RecordedRequest): MockResponse {
                return when (request.path) {
                    "/api/v1/auth/refresh" -> {
                        val n = refreshCount.incrementAndGet()
                        MockResponse()
                            .setResponseCode(200)
                            .setBody(
                                """{
                                    "user":{"id":"u1","username":"devtest_a","created_at":"2026-12-01T00:00:00.000Z"},
                                    "access_token":"fresh-jwt-$n",
                                    "refresh_token":"refresh-2",
                                    "expires_in":3600
                                }"""
                            )
                    }
                    "/api/v1/me" -> {
                        if (request.getHeader("Authorization") == "Bearer expired-jwt") {
                            MockResponse()
                                .setResponseCode(401)
                                .setBody("""{"error":{"code":"token_expired","message":"Expired"}}""")
                        } else {
                            MockResponse()
                                .setResponseCode(200)
                                .setBody("""{"user":{"id":"u1","username":"devtest_a","created_at":"2026-12-01T00:00:00.000Z"}}""")
                        }
                    }
                    else -> MockResponse().setResponseCode(404)
                }
            }
        }

        val r1 = async { client.me() }
        val r2 = async { client.me() }
        assertEquals("devtest_a", r1.await().user.username)
        assertEquals("devtest_a", r2.await().user.username)
        assertEquals(1, refreshCount.get())
    }

    @Test
    fun failedRefreshMarksSessionExpired() = runTest {
        val accessor = FakeSessionAccessor(
            baseUrl = server.url("/").toString().trimEnd('/'),
            accessToken = "expired-jwt",
            refreshToken = "bad-refresh",
        )
        val client = ApiClient(accessor)

        server.enqueue(
            MockResponse()
                .setResponseCode(401)
                .setBody("""{"error":{"code":"token_expired","message":"Expired"}}""")
        )
        server.enqueue(
            MockResponse()
                .setResponseCode(401)
                .setBody("""{"error":{"code":"unauthorized","message":"Invalid refresh token"}}""")
        )

        var caught: ApiException.Unauthorized? = null
        try {
            client.me()
        } catch (e: ApiException.Unauthorized) {
            caught = e
        }

        assertEquals("unauthorized", caught?.errorCode)
        assertTrue(accessor.expiredCalled)
    }

    @Test
    fun aiUnavailableReturnsTypedHttpError() = runTest {
        val accessor = FakeSessionAccessor(
            baseUrl = server.url("/").toString().trimEnd('/'),
            accessToken = "jwt",
            refreshToken = "ref",
        )
        val client = ApiClient(accessor)

        server.enqueue(
            MockResponse()
                .setResponseCode(503)
                .setBody("""{"error":{"code":"ai_unavailable","message":"Ollama is down"}}""")
        )

        var caught: ApiException.HttpError? = null
        try {
            client.askAi("Summarize notes")
        } catch (e: ApiException.HttpError) {
            caught = e
        }

        assertEquals(503, caught?.httpCode)
        assertEquals("ai_unavailable", caught?.errorCode)
    }

    /** Android refuses network reads on the UI thread, so a reply must never be read where it was asked for. */
    private fun threadThatReadsTheReply(call: suspend (ApiClient) -> Unit): String {
        val reader = AtomicReference("nobody")
        val http = OkHttpClient.Builder().eventListener(object : EventListener() {
            override fun responseBodyEnd(call: Call, byteCount: Long) = reader.set(Thread.currentThread().name)
        }).build()
        val accessor = FakeSessionAccessor(server.url("/").toString().trimEnd('/'), "access", "refresh")
        Executors.newSingleThreadExecutor { Thread(it, "ui") }.asCoroutineDispatcher().use { ui ->
            runBlocking { withContext(ui) { call(ApiClient(accessor, http)) } }
        }
        return reader.get()
    }

    @Test
    fun repliesAreNotReadOnTheUiThread() {
        val auth = """{"user":{"id":"u1","username":"u","created_at":"2026-12-01T00:00:00.000Z"},""" +
            """"access_token":"a","refresh_token":"r","expires_in":3600}"""
        // The body comes a moment after the headers, as it does over a real network.
        fun late(body: String) = MockResponse().setBody(body).setBodyDelay(200, TimeUnit.MILLISECONDS)

        server.enqueue(late(auth))
        val login = threadThatReadsTheReply { it.login(server.url("/").toString(), "user", "password1", "Phone") }
        server.enqueue(late("""{"user":{"id":"u1","username":"u","created_at":"2026-12-01T00:00:00.000Z"}}"""))
        val me = threadThatReadsTheReply { it.me() }
        server.enqueue(late("picture"))
        val file = threadThatReadsTheReply { assertEquals("picture", String(it.fileBytes("f1"))) }

        for (reader in listOf(login, me, file)) assertTrue("read on $reader", !reader.startsWith("ui") && reader != "nobody")
    }

    @Test
    fun aReplyCutOffHalfWayIsANetworkError() = runTest {
        server.enqueue(MockResponse().setBody("x".repeat(100_000)).setSocketPolicy(SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY))
        val accessor = FakeSessionAccessor(server.url("/").toString().trimEnd('/'), "access", "refresh")
        try {
            ApiClient(accessor).me()
            fail("should have failed")
        } catch (e: ApiException.NetworkError) {
            assertTrue(!e.message.isNullOrBlank())
        }
    }

    /** Like uvicorn: answers anything that isn't plain HTTP, such as a TLS hello, with a plain 400. */
    private fun <T> withPlainHttpServer(health: String, block: suspend (port: Int, requests: List<String>) -> T): T {
        val requests = CopyOnWriteArrayList<String>()
        ServerSocket(0).use { socket ->
            thread(isDaemon = true) {
                while (!socket.isClosed) {
                    try {
                        socket.accept().use { peer ->
                            val buffer = ByteArray(8192)
                            val text = String(buffer, 0, peer.getInputStream().read(buffer).coerceAtLeast(0), Charsets.ISO_8859_1)
                            val isHttp = text.startsWith("GET ") || text.startsWith("POST ")
                            if (isHttp) requests += text
                            val (status, body) = if (isHttp) "200 OK" to health else "400 Bad Request" to "Invalid HTTP request received."
                            peer.getOutputStream().write(
                                "HTTP/1.1 $status\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body".toByteArray()
                            )
                        }
                    } catch (_: IOException) {
                    }
                }
            }
            return runBlocking { block(socket.localPort, requests) }
        }
    }

    private val healthy = """{"status":"ok","version":"0.4.0","db":true,"ollama":true}"""

    @Test
    fun httpsAddressOfAnHttpServerOffersHttpWithoutSendingThePassword() = withPlainHttpServer(healthy) { port, requests ->
        val client = ApiClient(FakeSessionAccessor("", null, null))
        val calls = listOf<suspend (String) -> Any>(
            { client.login(it, "user", "password1", "Phone") },
            { client.register(it, "user", "password1", "Phone") },
            { client.health(it) },
        )
        for (call in calls) {
            try {
                call("https://127.0.0.1:$port/")
                fail("should have failed")
            } catch (e: ApiException.ServerUsesHttp) {
                assertEquals("http://127.0.0.1:$port", e.httpUrl)
            }
        }
        assertEquals(3, requests.size)
        assertTrue(requests.all { it.startsWith("GET /api/v1/health ") && "password1" !in it })
    }

    @Test
    fun httpIsNotOfferedWhenAnotherKindOfServerAnswers() = withPlainHttpServer("<html></html>") { port, _ ->
        try {
            ApiClient(FakeSessionAccessor("", null, null)).login("https://127.0.0.1:$port", "user", "password1", "Phone")
            fail("should have failed")
        } catch (e: ApiException.NetworkError) {
            assertTrue(generateSequence<Throwable>(e) { it.cause }.any { it is SSLException })
        }
    }

    @Test
    fun httpIsNotOfferedForABadCertificate() = runTest {
        val broken = OkHttpClient.Builder().addInterceptor { chain ->
            if (chain.request().isHttps) throw SSLHandshakeException("untrusted").apply { initCause(CertificateException()) }
            chain.proceed(chain.request())
        }.build()
        server.enqueue(MockResponse().setBody(healthy))
        try {
            ApiClient(FakeSessionAccessor("", null, null), broken)
                .login("https://127.0.0.1:${server.port}", "user", "password1", "Phone")
            fail("should have failed")
        } catch (_: ApiException.NetworkError) {
        }
        assertEquals(0, server.requestCount)
    }

    @Test
    fun readsOlderVersionsOfAPage() = runTest {
        server.enqueue(MockResponse().setBody("""{"revisions":[{"rev":4,"title":"Trip","icon":null,"source":"mcp","created_at":"2026-12-26T01:00:00.000Z","chars":12}]}"""))
        server.enqueue(MockResponse().setBody("""{"revision":{"rev":4,"title":"Trip","icon":null,"source":"mcp","created_at":"2026-12-26T01:00:00.000Z","chars":12,"content":"Pack a coat."}}"""))
        val client = ApiClient(FakeSessionAccessor(server.url("/").toString().trimEnd('/'), "token", "refresh"))

        val list = client.getRevisions("p1")
        assertEquals(listOf(4), list.map { it.rev })
        assertEquals("mcp", list.single().source)
        assertEquals("Pack a coat.", client.getRevision("p1", 4).content)
        assertEquals("/api/v1/pages/p1/revisions?limit=200", server.takeRequest().path)
        assertEquals("/api/v1/pages/p1/revisions/4", server.takeRequest().path)
    }
}
