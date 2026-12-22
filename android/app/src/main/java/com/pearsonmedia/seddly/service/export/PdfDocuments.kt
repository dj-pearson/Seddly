package com.pearsonmedia.seddly.service.export

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.core.graphics.withClip
import androidx.core.graphics.withTranslation
import java.io.OutputStream

/** Plain documents on US Letter paper. Measured in points, 72 to an inch. */
object PdfDocuments {
    const val WIDTH = 612
    const val HEIGHT = 792
    private const val MARGIN = 60
    private const val FOOTER_HEIGHT = 44
    private const val TEXT_WIDTH = WIDTH - 2 * MARGIN
    private const val TEXT_BOTTOM = HEIGHT - MARGIN - FOOTER_HEIGHT

    private fun paint(size: Float, color: Int = Color.BLACK, bold: Boolean = false) = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = size
        this.color = color
        typeface = if (bold) Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD) else Typeface.SANS_SERIF
    }

    private fun layout(text: String, paint: TextPaint) = StaticLayout.Builder.obtain(text, 0, text.length, paint, TEXT_WIDTH)
        .setAlignment(Layout.Alignment.ALIGN_NORMAL).setLineSpacing(3f, 1f).setIncludePad(false).build()

    /** Line ranges that fit on each page, given the room on the first and on the others. */
    internal fun paginate(lineHeights: List<Int>, firstRoom: Int, room: Int): List<IntRange> {
        val pages = mutableListOf<IntRange>()
        var start = 0
        var used = 0
        lineHeights.forEachIndexed { index, height ->
            val limit = if (pages.isEmpty()) firstRoom else room
            if (index > start && used + height > limit) {
                pages += start until index
                start = index
                used = 0
            }
            used += height
        }
        if (start < lineHeights.size || pages.isEmpty()) pages += start until lineHeights.size
        return pages
    }

    /** The laid out pages, apart from the file format, so that they can also be drawn elsewhere. */
    internal class Pages(title: String, subtitle: String, body: String, footer: String, private val pageLabel: (page: Int, of: Int) -> String) {
        private val heading = layout(title, paint(20f, bold = true))
        private val details = layout(subtitle, paint(10.5f, Color.DKGRAY))
        private val text = layout(body, paint(11.5f))
        private val footnote = layout(footer, paint(8.5f, Color.DKGRAY))
        private val bodyTop = MARGIN + heading.height + 6 + details.height + 20
        private val pages = paginate(
            List(text.lineCount) { text.getLineBottom(it) - text.getLineTop(it) }, TEXT_BOTTOM - bodyTop, TEXT_BOTTOM - MARGIN
        )
        val count: Int get() = pages.size

        fun draw(index: Int, canvas: Canvas) {
            fun StaticLayout.drawAt(top: Int) = canvas.withTranslation(MARGIN.toFloat(), top.toFloat()) { draw(this) }
            if (index == 0) {
                heading.drawAt(MARGIN)
                details.drawAt(MARGIN + heading.height + 6)
            }
            val lines = pages[index]
            if (!lines.isEmpty()) {
                val top = if (index == 0) bodyTop else MARGIN
                val from = text.getLineTop(lines.first)
                canvas.withClip(0, top, WIDTH, top + text.getLineBottom(lines.last) - from) { text.drawAt(top - from) }
            }
            footnote.drawAt(TEXT_BOTTOM + 14)
            layout(pageLabel(index + 1, count), paint(8.5f, Color.DKGRAY)).drawAt(TEXT_BOTTOM + 14 + footnote.height + 2)
        }
    }

    fun write(title: String, subtitle: String, body: String, footer: String, pageLabel: (page: Int, of: Int) -> String, stream: OutputStream) {
        val pages = Pages(title, subtitle, body, footer, pageLabel)
        val document = PdfDocument()
        try {
            repeat(pages.count) { index ->
                val page = document.startPage(PdfDocument.PageInfo.Builder(WIDTH, HEIGHT, index + 1).create())
                pages.draw(index, page.canvas)
                document.finishPage(page)
            }
            document.writeTo(stream)
        } finally {
            document.close()
        }
    }
}
