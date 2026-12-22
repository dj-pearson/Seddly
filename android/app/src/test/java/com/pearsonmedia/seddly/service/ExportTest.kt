package com.pearsonmedia.seddly.service

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.service.export.Export
import com.pearsonmedia.seddly.service.export.ExportFiles
import com.pearsonmedia.seddly.service.export.LedgerExport
import com.pearsonmedia.seddly.service.export.LedgerFormat
import com.pearsonmedia.seddly.service.export.PdfDocuments
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.context
import com.pearsonmedia.seddly.support.runTimed
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.GraphicsMode
import java.io.ByteArrayOutputStream
import java.io.File
import java.time.LocalDate
import java.time.ZoneId

@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ExportTest {
    private val zone = ZoneId.of("Pacific/Auckland")
    private val now = LocalDate.of(2026, 3, 1).atTime(1, 0).atZone(zone).toInstant().toEpochMilli()
    private val row = commitment(id = "a", entityName = "=HYPERLINK(1)", summary = "Pay, \"in full\"\nby Friday").copy(
        fullText = "original", deadline = LocalDate.of(2026, 3, 9).atTime(12, 0).atZone(zone).toInstant().toEpochMilli(),
        dollarAmount = 1234567.5, notes = "-5", createdAt = 0, updatedAt = 1000
    )

    @Test
    fun `csv is quoted, dated and cannot run formulas`() {
        val csv = LedgerExport.csv(listOf(row), zone)
        assertEquals(
            "ID,Entity,Summary,Deadline,Amount,Status,Confidence,Source,Category,Screenshot Date,Notes,Created,Updated\r\n" +
                "a,'=HYPERLINK(1),\"Pay, \"\"in full\"\"\nby Friday\",2026-03-09,1234567.5,pending,0,manual,uncategorized,,'-5," +
                "1970-01-01T00:00:00Z,1970-01-01T00:00:01Z\r\n",
            csv
        )
    }

    @Test
    fun `json keeps the text as it is and includes the original`() {
        val export = LedgerFormat.JSON.export(listOf(row), now, zone)
        assertEquals("seddly-2026-03-01.json", export.fileName)
        val written = ByteArrayOutputStream().also(export.write).toString()
        val saved = Json.parseToJsonElement(written).jsonObject.getValue("commitments").jsonArray.single().jsonObject
        assertEquals("=HYPERLINK(1)", saved.getValue("entity").jsonPrimitive.content)
        assertEquals("original", saved.getValue("full_text").jsonPrimitive.content)
        assertEquals("2026-03-09", saved.getValue("deadline").jsonPrimitive.content)
    }

    @Test
    fun `files are saved, shared with read access, and failures are reported`() = runTimed {
        val files = ExportFiles(context)
        val export = Export("a.csv", "text/csv") { it.write("x".toByteArray()) }
        val target = File(context.cacheDir, "picked.csv").apply { writeText("longer than before") }
        assertTrue(files.save(export, Uri.fromFile(target)))
        assertEquals("x", target.readText())
        assertFalse(files.save(export, Uri.fromFile(File("/nowhere/a.csv"))))

        val chooser = checkNotNull(files.share(export, "Share"))
        @Suppress("DEPRECATION")
        val send = checkNotNull(chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT))
        assertTrue(send.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
        assertNotNull(send.clipData)
        files.share(Export("b.csv", "text/csv") { }, "Share")
        assertEquals("Only the newest file stays", listOf("b.csv"), File(context.cacheDir, ExportFiles.DIRECTORY).list()!!.toList())
    }

    @Test
    fun `lines fill pages without losing or repeating one`() {
        val pages = PdfDocuments.paginate(List(10) { 10 }, firstRoom = 35, room = 45)
        assertEquals(listOf(0..2, 3..6, 7..9), pages)
        assertEquals("A line taller than a page still gets one", listOf(0..0, 1..1), PdfDocuments.paginate(listOf(90, 10), 35, 45))
        assertEquals(1, PdfDocuments.paginate(emptyList(), 35, 45).size)
    }

    /** Robolectric cannot write a PDF, so this draws the same pages as pictures. */
    @Test
    fun `a long summary keeps every line`() {
        val body = List(120) { "Item ${it + 1}: Fix the heater in the hall and send the invoice for the visit. Overdue." }.joinToString("\n")
        val pages = PdfDocuments.Pages("Acme", "Dispute summary, March 1, 2026", body, "Written by AI.", { page, of -> "Page $page of $of" })
        assertEquals(4, pages.count)
        repeat(pages.count) { index ->
            val image = Bitmap.createBitmap(PdfDocuments.WIDTH, PdfDocuments.HEIGHT, Bitmap.Config.ARGB_8888)
            Canvas(image).apply { drawColor(Color.WHITE) }.let { pages.draw(index, it) }
            File("build/outputs/screens/pdf_${index + 1}.png").apply { parentFile!!.mkdirs() }.outputStream()
                .use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
    }
}
