package app.melo.music.host

import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import java.io.ByteArrayOutputStream

/** The PDF version of a backup-code sheet (BackupCodesFiles.java, v0.6.89). Dart supplies translated lines. */
object BackupSheet {
    private val CODE = Regex("^\\d{1,2}\\. [2-9A-HJ-NP-Z]{5}-[2-9A-HJ-NP-Z]{5}.*$")

    fun isCode(line: String) = CODE.matches(line)

    fun pdf(lines: List<String>): ByteArray {
        val document = PdfDocument()
        try {
            val page = document.startPage(PdfDocument.PageInfo.Builder(595, 842, 1).create())
            fun paint(size: Float, face: Typeface, color: Int) = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = size; typeface = face; this.color = color }
            val title = paint(20f, Typeface.DEFAULT_BOLD, Color.rgb(11, 14, 19))
            val body = paint(11f, Typeface.SANS_SERIF, Color.rgb(60, 70, 85))
            val code = paint(17f, Typeface.create(Typeface.MONOSPACE, Typeface.BOLD), Color.rgb(11, 14, 19))
            var y = 72f
            lines.take(40).forEachIndexed { i, raw ->
                val p = if (i == 0) title else if (isCode(raw)) code else body
                val step = if (i == 0) 30f else if (isCode(raw)) 27f else 17f
                if (raw.isEmpty()) { y += 10f; return@forEachIndexed }
                var rest = raw.take(300)
                while (rest.isNotEmpty() && y <= 842 - 64) {
                    var fit = p.breakText(rest, true, 595f - 128f, null).coerceAtLeast(1)
                    if (fit < rest.length) rest.lastIndexOf(' ', fit).let { if (it > 0) fit = it }
                    page.canvas.drawText(rest.substring(0, fit).trim(), 64f, y, p)
                    rest = rest.substring(fit).trim()
                    y += step
                }
            }
            document.finishPage(page)
            return ByteArrayOutputStream().also(document::writeTo).toByteArray()
        } finally { document.close() }
    }
}
