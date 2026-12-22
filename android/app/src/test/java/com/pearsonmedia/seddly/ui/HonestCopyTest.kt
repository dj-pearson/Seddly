package com.pearsonmedia.seddly.ui

import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** Copy the app must never carry again: praise nobody gave, rewards nobody pays, and promises the code does not keep. */
class HonestCopyTest {
    private val praiseAndRewards = listOf(
        "testimonial", "5-star", "five-star", "\u2605", "rated 4", "rated 5", "top-rated", "loved by", "trusted by", "join thousands", "happy users",
        "app of the", "refer a friend", "referral", "invite friends", "free month"
    )
    private val promises = listOf(
        "free trial", "limited time", "only today", "nothing leaves", "never leaves", "never leave your", "everything stays on",
        "100%", "guarantee", "military-grade", "end-to-end"
    )

    private fun search(files: List<File>, phrases: List<String>) = files.flatMap { file ->
        val text = file.readText().lowercase()
        phrases.filter { it in text }.map { "${file.name}: $it" }
    }

    @Test
    fun `no invented praise or rewards anywhere, no absolute promises in the copy`() {
        val sources = File("src/main").walkTopDown().filter { it.extension == "xml" || it.extension == "kt" }.toList()
        check(sources.size > 50) { "Looking in the wrong place" }
        assertEquals(emptyList<String>(), search(sources, praiseAndRewards))
        assertEquals(emptyList<String>(), search(listOf(File("src/main/res/values/strings.xml")), promises))
    }
}
