package com.openvibes.notessync.markdown

/**
 * An uploaded PDF alone in its paragraph: `[📄 name.pdf](nsfile://<id>)` (CONTRACT §3). The apps show it as a
 * reader. Pictures are `![…]`, so any other `nsfile://` link is a PDF.
 */
data class PdfLink(val name: String, val fileId: String) {
    companion object {
        private val REGEX = Regex("""^\[([^\]]*)]\(nsfile://([0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})\)\s*$""")

        fun parse(text: String): PdfLink? {
            if (!text.startsWith("[")) return null
            val m = REGEX.matchEntire(text) ?: return null
            return PdfLink(m.groupValues[1].replace("📄", "").trim().ifEmpty { "PDF" }, m.groupValues[2].lowercase())
        }
    }
}
