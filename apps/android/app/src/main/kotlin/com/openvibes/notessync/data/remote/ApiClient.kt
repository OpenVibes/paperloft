package com.openvibes.notessync.data.remote

import com.openvibes.notessync.data.sync.SyncRemoteApi
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.security.cert.CertificateException
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLException
import javax.net.ssl.SSLPeerUnverifiedException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

interface AuthSessionAccessor {
    suspend fun getBaseUrl(): String
    suspend fun getAccessToken(): String?
    suspend fun getRefreshToken(): String?
    suspend fun onTokensRefreshed(response: AuthResponse)
    suspend fun onSessionExpired()
}

sealed class ApiException(message: String, cause: Throwable? = null) : Exception(message, cause) {
    class NetworkError(message: String, cause: Throwable? = null) : ApiException(message, cause)
    class Unauthorized(val errorCode: String, message: String) : ApiException(message)
    class HttpError(
        val httpCode: Int,
        val errorCode: String,
        message: String,
    ) : ApiException(message)

    /** The address says https, but a Paperloft server answers there without encryption, at [httpUrl]. */
    class ServerUsesHttp(val httpUrl: String, cause: Throwable? = null) : ApiException(
        "This server uses http, not https. Without https, your password is only safe on your own network or a VPN such as Tailscale.",
        cause,
    )
}

/** What to tell someone whose phone got no answer. Tailscale addresses are 100.64.0.0 to 100.127.255.255. */
internal fun networkErrorMessage(host: String, e: IOException): String {
    val noAnswer = e is ConnectException || e is SocketTimeoutException || e is NoRouteToHostException || e is UnknownHostException
    if (!noAnswer) return e.message ?: "Unable to reach server."
    val parts = host.split('.').map { it.toIntOrNull() }
    val tailscale = host.endsWith(".ts.net") ||
        (parts.size == 4 && parts[0] == 100 && (parts[1] ?: 0) in 64..127)
    return if (tailscale) {
        "Can't reach your server at $host. Open Tailscale on this phone, check that it's connected with the right account, and try again."
    } else {
        "Can't reach the server at $host. Check the address and your connection, and that the server is on."
    }
}

class ApiClient(
    private val sessionAccessor: AuthSessionAccessor,
    private val httpClient: OkHttpClient = defaultOkHttpClient(),
) : SyncRemoteApi {

    internal val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        explicitNulls = true
    }

    private val refreshMutex = Mutex()
    private val mediaTypeJson = "application/json; charset=utf-8".toMediaType()

    suspend fun health(serverUrlOverride: String? = null): HealthResponse {
        val base = serverUrlOverride?.trim()?.trimEnd('/') ?: sessionAccessor.getBaseUrl()
        return noticingPlainHttp(base) { fetchHealth(base) }
    }

    private suspend fun fetchHealth(base: String, client: OkHttpClient = httpClient): HealthResponse {
        val url = buildUrl(base, "api", "v1", "health")
        return executeUnauthenticated("GET", url, body = null, client = client) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    /**
     * Turns the cryptic TLS error of an https address on an http server into [ApiException.ServerUsesHttp].
     * Only the health check is tried over http, never the request itself: that may hold a password, so
     * switching is the person's choice.
     */
    private suspend fun <T> noticingPlainHttp(serverUrl: String, request: suspend () -> T): T =
        try {
            request()
        } catch (e: ApiException.NetworkError) {
            val httpUrl = if (e.isNotTls()) plainHttpUrl(serverUrl) else null
            throw if (httpUrl != null) ApiException.ServerUsesHttp(httpUrl, e) else e
        }

    /** A TLS failure other than a bad certificate, which means the server does speak https. */
    private fun Throwable.isNotTls(): Boolean {
        val chain = generateSequence(this) { it.cause }.toList()
        return chain.any { it is SSLException } &&
            chain.none { it is SSLPeerUnverifiedException || it is CertificateException }
    }

    private suspend fun plainHttpUrl(serverUrl: String): String? {
        val https = serverUrl.trim().trimEnd('/').toHttpUrlOrNull()?.takeIf { it.isHttps } ?: return null
        val http = https.newBuilder().scheme("http").port(https.port).build().toString().trimEnd('/')
        return try {
            fetchHealth(http, probeClient)
            http
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        }
    }

    private val probeClient: OkHttpClient by lazy {
        httpClient.newBuilder().callTimeout(5, TimeUnit.SECONDS).followRedirects(false).build()
    }

    suspend fun register(
        serverUrl: String,
        username: String,
        password: String,
        deviceName: String,
    ): AuthResponse {
        val url = buildUrl(serverUrl, "api", "v1", "auth", "register")
        val payload = json.encodeToString(RegisterRequest(username, password, deviceName))
        return noticingPlainHttp(serverUrl) {
            executeUnauthenticated("POST", url, payload.toRequestBody(mediaTypeJson)) { bodyStr ->
                json.decodeFromString(bodyStr)
            }
        }
    }

    suspend fun login(
        serverUrl: String,
        username: String,
        password: String,
        deviceName: String,
    ): AuthResponse {
        val url = buildUrl(serverUrl, "api", "v1", "auth", "login")
        val payload = json.encodeToString(LoginRequest(username, password, deviceName))
        return noticingPlainHttp(serverUrl) {
            executeUnauthenticated("POST", url, payload.toRequestBody(mediaTypeJson)) { bodyStr ->
                json.decodeFromString(bodyStr)
            }
        }
    }

    suspend fun logout() {
        val refreshToken = sessionAccessor.getRefreshToken() ?: return
        val base = sessionAccessor.getBaseUrl()
        val url = try {
            buildUrl(base, "api", "v1", "auth", "logout")
        } catch (_: Exception) {
            return
        }
        val payload = json.encodeToString(LogoutRequest(refreshToken))
        try {
            executeAuthenticated("POST", url, payload.toRequestBody(mediaTypeJson)) { }
        } catch (_: Exception) {
            // Contract §5.2: clients treat any failure of logout as success.
        }
    }

    suspend fun me(): MeResponse {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "me")
        return executeAuthenticated("GET", url, body = null) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    suspend fun listTokens(): TokenListResponse {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "tokens")
        return executeAuthenticated("GET", url, body = null) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    suspend fun createToken(name: String, app: String? = null): CreateTokenResponse {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "tokens")
        val payload = json.encodeToString(CreateTokenRequest(name, app))
        return executeAuthenticated("POST", url, payload.toRequestBody(mediaTypeJson)) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    suspend fun deleteToken(tokenId: String) {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "tokens", tokenId)
        executeAuthenticated("DELETE", url, body = null) { }
    }

    /** A signed-in request with JSON both ways; returns the answer as it came. */
    internal suspend fun send(method: String, path: List<String>, query: Map<String, String> = emptyMap(), body: String? = null): String {
        val url = buildUrlBuilder(sessionAccessor.getBaseUrl(), "api", "v1", *path.toTypedArray())
            .apply { query.forEach { (name, value) -> addQueryParameter(name, value) } }
            .build()
        return executeAuthenticated(method, url, body?.toRequestBody(mediaTypeJson)) { it }
    }

    override suspend fun push(request: SyncPushRequest): SyncPushResponse {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "sync", "push")
        val payload = json.encodeToString(request)
        return executeAuthenticated("POST", url, payload.toRequestBody(mediaTypeJson)) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    override suspend fun pull(since: Long, limit: Int): SyncPullResponse {
        val base = sessionAccessor.getBaseUrl()
        val url = buildUrlBuilder(base, "api", "v1", "sync", "pull")
            .addQueryParameter("since", since.toString())
            .addQueryParameter("limit", limit.toString())
            .build()
        return executeAuthenticated("GET", url, body = null) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    suspend fun search(
        query: String,
        mode: String = "hybrid",
        limit: Int = 20,
        includeTrash: Boolean = false,
    ): SearchResponse {
        val base = sessionAccessor.getBaseUrl()
        val url = buildUrlBuilder(base, "api", "v1", "search")
            .addQueryParameter("q", query)
            .addQueryParameter("mode", mode)
            .addQueryParameter("limit", limit.toString())
            .addQueryParameter("include_trash", includeTrash.toString())
            .build()
        return executeAuthenticated("GET", url, body = null) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    suspend fun askAi(
        question: String,
        pageId: String? = null,
        limit: Int = 8,
    ): AskResponse {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "ai", "ask")
        val payload = json.encodeToString(AskRequest(question = question, pageId = pageId, limit = limit))
        return executeAuthenticated("POST", url, payload.toRequestBody(mediaTypeJson)) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    suspend fun transformAi(
        action: String,
        text: String,
        instruction: String? = null,
        pageId: String? = null,
    ): TransformResponse {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "ai", "transform")
        val payload = json.encodeToString(
            TransformRequest(
                action = action,
                text = text,
                instruction = instruction,
                pageId = pageId,
            )
        )
        return executeAuthenticated("POST", url, payload.toRequestBody(mediaTypeJson)) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    suspend fun getRelatedPages(pageId: String, limit: Int = 5): RelatedResponse {
        val base = sessionAccessor.getBaseUrl()
        val url = buildUrlBuilder(base, "api", "v1", "pages", pageId, "related")
            .addQueryParameter("limit", limit.toString())
            .build()
        return executeAuthenticated("GET", url, body = null) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    /** Older versions of a page, newest first, without their text. */
    suspend fun getRevisions(pageId: String, limit: Int = 200): List<PageRevision> {
        val url = buildUrlBuilder(sessionAccessor.getBaseUrl(), "api", "v1", "pages", pageId, "revisions")
            .addQueryParameter("limit", limit.toString())
            .build()
        return executeAuthenticated("GET", url, body = null) { json.decodeFromString<PageRevisionsResponse>(it).revisions }
    }

    /** One version with its text. */
    suspend fun getRevision(pageId: String, rev: Int): PageRevision {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "pages", pageId, "revisions", rev.toString())
        return executeAuthenticated("GET", url, body = null) { json.decodeFromString<PageRevisionResponse>(it).revision }
    }

    suspend fun getAiStatus(): AiStatusResponse {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "ai", "status")
        return executeAuthenticated("GET", url, body = null) { bodyStr ->
            json.decodeFromString(bodyStr)
        }
    }

    // ---- Note-taking taste (CONTRACT §4)

    suspend fun getNoteTaste(): NoteTaste {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "me", "taste")
        return executeAuthenticated("GET", url, body = null) { json.decodeFromString(it) }
    }

    suspend fun setNoteTaste(taste: String): NoteTaste {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "me", "taste")
        val payload = json.encodeToString(NoteTasteRequest(taste))
        return executeAuthenticated("PUT", url, payload.toRequestBody(mediaTypeJson)) { json.decodeFromString(it) }
    }

    // ---- Files and text import (CONTRACT §6.6)

    private fun filePart(bytes: ByteArray, filename: String, mimeType: String): RequestBody =
        MultipartBody.Builder()
            .setType(MultipartBody.FORM)
            .addFormDataPart("file", filename, bytes.toRequestBody(mimeType.toMediaType()))
            .build()

    suspend fun uploadFile(bytes: ByteArray, filename: String, mimeType: String): UploadedFile {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "files")
        return executeAuthenticated("POST", url, filePart(bytes, filename, mimeType), client = slowClient) {
            json.decodeFromString<FileUploadResponse>(it).file
        }
    }

    suspend fun importText(bytes: ByteArray, filename: String, mimeType: String): TextImportResponse {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "import", "text")
        return executeAuthenticated("POST", url, filePart(bytes, filename, mimeType), client = slowClient) {
            json.decodeFromString(it)
        }
    }

    /** The bytes of an uploaded file (refreshes the access token once if it has expired). */
    suspend fun fileBytes(id: String): ByteArray {
        val url = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "files", id)
        fun request(token: String) = Request.Builder().url(url).get().header("Authorization", "Bearer $token").build()
        var token = sessionAccessor.getAccessToken()?.takeIf { it.isNotBlank() } ?: tryRefreshToken(null)
        var resp = awaitCall(request(token), slowClient)
        if (resp.code == 401) {
            token = tryRefreshToken(token)
            resp = awaitCall(request(token), slowClient)
        }
        if (resp.code in 200..299) return resp.bytes
        val err = parseErrorBody(resp.text())
        throw ApiException.HttpError(resp.code, err?.code ?: "http_${resp.code}", err?.message ?: "Could not load the file (${resp.code}).")
    }

    private val slowClient: OkHttpClient by lazy {
        httpClient.newBuilder().readTimeout(10, TimeUnit.MINUTES).writeTimeout(5, TimeUnit.MINUTES).build()
    }

    private fun buildUrlBuilder(baseUrl: String, vararg segments: String): HttpUrl.Builder {
        val normalized = baseUrl.trim().trimEnd('/')
        val parsed = try {
            normalized.toHttpUrl()
        } catch (e: IllegalArgumentException) {
            throw ApiException.NetworkError("Invalid server URL: $baseUrl", e)
        }
        val builder = parsed.newBuilder()
        for (segment in segments) {
            builder.addPathSegment(segment)
        }
        return builder
    }

    private fun buildUrl(baseUrl: String, vararg segments: String): HttpUrl =
        buildUrlBuilder(baseUrl, *segments).build()

    private suspend fun <T> executeUnauthenticated(
        method: String,
        url: HttpUrl,
        body: RequestBody?,
        client: OkHttpClient = httpClient,
        parser: (String) -> T,
    ): T {
        val request = Request.Builder()
            .url(url)
            .method(method, body)
            .header("Accept", "application/json")
            .build()
        val response = awaitCall(request, client)
        return handleResponse(response, parser)
    }

    private suspend fun <T> executeAuthenticated(
        method: String,
        url: HttpUrl,
        body: RequestBody?,
        client: OkHttpClient = httpClient,
        parser: (String) -> T,
    ): T {
        val token = sessionAccessor.getAccessToken()
        if (token.isNullOrBlank()) {
            // Try refreshing once if a refresh token is present
            val refreshed = tryRefreshToken(failedAccessToken = null)
            val retryReq = Request.Builder()
                .url(url)
                .method(method, body)
                .header("Accept", "application/json")
                .header("Authorization", "Bearer $refreshed")
                .build()
            return handleResponse(awaitCall(retryReq, client), parser)
        }

        val firstReq = Request.Builder()
            .url(url)
            .method(method, body)
            .header("Accept", "application/json")
            .header("Authorization", "Bearer $token")
            .build()

        val firstResp = awaitCall(firstReq, client)
        val firstCode = firstResp.code
        val firstBodyStr = firstResp.text()

        if (firstCode in 200..299) {
            return parser(firstBodyStr)
        }

        val parsedErr = parseErrorBody(firstBodyStr)
        if (firstCode == 401 && parsedErr?.code == "token_expired") {
            val newAccessToken = tryRefreshToken(failedAccessToken = token)
            val retryReq = Request.Builder()
                .url(url)
                .method(method, body)
                .header("Accept", "application/json")
                .header("Authorization", "Bearer $newAccessToken")
                .build()
            val retryResp = awaitCall(retryReq, client)
            return handleResponse(retryResp, parser, markUnauthorizedAsExpired = true)
        }

        if (firstCode == 401) {
            sessionAccessor.onSessionExpired()
            throw ApiException.Unauthorized(
                errorCode = parsedErr?.code ?: "unauthorized",
                message = parsedErr?.message ?: "Authentication required.",
            )
        }

        throw ApiException.HttpError(
            httpCode = firstCode,
            errorCode = parsedErr?.code ?: "http_$firstCode",
            message = parsedErr?.message ?: "HTTP error $firstCode",
        )
    }

    private suspend fun tryRefreshToken(failedAccessToken: String?): String = refreshMutex.withLock {
        val currentAccess = sessionAccessor.getAccessToken()
        if (!currentAccess.isNullOrBlank() && currentAccess != failedAccessToken) {
            return@withLock currentAccess
        }

        val refreshToken = sessionAccessor.getRefreshToken()
        if (refreshToken.isNullOrBlank()) {
            sessionAccessor.onSessionExpired()
            throw ApiException.Unauthorized("unauthorized", "Missing refresh token. Please sign in again.")
        }

        val refreshUrl = buildUrl(sessionAccessor.getBaseUrl(), "api", "v1", "auth", "refresh")
        val payload = json.encodeToString(RefreshRequest(refreshToken))
        val request = Request.Builder()
            .url(refreshUrl)
            .post(payload.toRequestBody(mediaTypeJson))
            .header("Accept", "application/json")
            .build()

        val response = awaitCall(request)
        val code = response.code
        val bodyStr = response.text()
        if (code in 200..299) {
            val authResp = json.decodeFromString<AuthResponse>(bodyStr)
            sessionAccessor.onTokensRefreshed(authResp)
            return@withLock authResp.accessToken
        }

        val err = parseErrorBody(bodyStr)
        if (code == 401) {
            sessionAccessor.onSessionExpired()
            throw ApiException.Unauthorized(
                errorCode = err?.code ?: "unauthorized",
                message = err?.message ?: "Session expired. Please sign in again.",
            )
        }

        throw ApiException.HttpError(
            httpCode = code,
            errorCode = err?.code ?: "http_$code",
            message = err?.message ?: "Token refresh failed ($code).",
        )
    }

    private suspend fun <T> handleResponse(
        response: Reply,
        parser: (String) -> T,
        markUnauthorizedAsExpired: Boolean = false,
    ): T {
        val code = response.code
        val bodyStr = response.text()
        if (code in 200..299) {
            return parser(bodyStr)
        }
        val err = parseErrorBody(bodyStr)
        if (code == 401) {
            if (markUnauthorizedAsExpired) {
                sessionAccessor.onSessionExpired()
            }
            throw ApiException.Unauthorized(
                errorCode = err?.code ?: "unauthorized",
                message = err?.message ?: "Authentication failed.",
            )
        }
        throw ApiException.HttpError(
            httpCode = code,
            errorCode = err?.code ?: "http_$code",
            message = err?.message ?: "Request failed ($code).",
        )
    }

    private fun parseErrorBody(body: String): ApiErrorBody? {
        if (body.isBlank()) return null
        return try {
            json.decodeFromString<ApiErrorEnvelope>(body).error
        } catch (_: Exception) {
            null
        }
    }

    /** A whole reply, already read from the network. */
    private class Reply(val code: Int, val bytes: ByteArray) {
        fun text(): String = bytes.toString(Charsets.UTF_8)
    }

    /**
     * Reads the reply on OkHttp's own thread. Callers often run on the UI thread, where reading the rest of a
     * reply that has not fully arrived yet fails with a NetworkOnMainThreadException.
     */
    private suspend fun awaitCall(request: Request, client: OkHttpClient = httpClient): Reply =
        suspendCancellableCoroutine { cont: CancellableContinuation<Reply> ->
            val call = client.newCall(request)
            cont.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    if (cont.isActive) {
                        cont.resumeWithException(
                            ApiException.NetworkError(networkErrorMessage(call.request().url.host, e), e)
                        )
                    }
                }

                override fun onResponse(call: Call, response: Response) {
                    val reply = try {
                        response.use { Reply(it.code, it.body?.bytes() ?: ByteArray(0)) }
                    } catch (e: IOException) {
                        return onFailure(call, e)
                    }
                    if (cont.isActive) cont.resume(reply)
                }
            })
        }

    companion object {
        fun defaultOkHttpClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(60, TimeUnit.SECONDS)
            .writeTimeout(30, TimeUnit.SECONDS)
            .build()
    }
}
