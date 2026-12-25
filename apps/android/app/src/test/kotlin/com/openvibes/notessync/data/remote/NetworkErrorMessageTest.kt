package com.openvibes.notessync.data.remote

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.UnknownHostException

class NetworkErrorMessageTest {
    @Test
    fun `a tailscale address points to Tailscale`() {
        val raw = "failed to connect to /100.64.0.9 (port 8800) from /192.168.1.5 (port 45534) after 10000ms"
        val m = networkErrorMessage("100.64.0.9", SocketTimeoutException(raw))
        assertTrue(m, m.contains("Open Tailscale on this phone"))
        assertFalse(m, m.contains("45534"))
        assertTrue(networkErrorMessage("notes.example.ts.net", UnknownHostException()).contains("Tailscale"))
    }

    @Test
    fun `other addresses do not mention Tailscale`() {
        for (host in listOf("100.20.0.9", "192.168.1.8", "notes.example.com")) {
            val m = networkErrorMessage(host, ConnectException("refused"))
            assertFalse(m, m.contains("Tailscale"))
            assertTrue(m, m.contains(host))
        }
    }

    @Test
    fun `other failures keep their own message`() {
        assertEquals("stream was reset", networkErrorMessage("100.64.0.9", IOException("stream was reset")))
    }
}
