package com.pearsonmedia.seddly.domain

import java.text.Normalizer

/** Name comparison for people and companies, matching EntityMatcher.swift. */
object EntityMatcher {
    const val SUGGESTION_THRESHOLD = 0.6

    private val ignoredTokens = setOf("from", "at", "the", "of", "and", "inc", "llc", "co", "corp")
    private val marks = Regex("\\p{M}+")
    private val whitespace = Regex("\\s+")
    private val nonAlphanumeric = Regex("[^\\p{L}\\p{N}]+")

    /** Names with the same key are the same entity. Anything looser is only suggested. */
    fun key(name: String): String =
        Normalizer.normalize(name.lowercase(), Normalizer.Form.NFD)
            .replace(marks, "").trim().replace(whitespace, " ")

    /** Token overlap plus a small containment and edit-distance bonus, 0..1. */
    fun similarity(a: String, b: String): Double {
        val tokensA = tokens(a)
        val tokensB = tokens(b)
        if (tokensA.isEmpty() || tokensB.isEmpty()) return 0.0
        val tokenScore = tokensA.intersect(tokensB).size.toDouble() / minOf(tokensA.size, tokensB.size)
        val keyA = key(a)
        val keyB = key(b)
        val containsScore = if (keyA in keyB || keyB in keyA) 0.3 else 0.0
        val editScore = if (keyA.length < 20 && keyB.length < 20) {
            maxOf(0.0, 1 - editDistance(keyA, keyB).toDouble() / maxOf(keyA.length, keyB.length)) * 0.3
        } else {
            0.0
        }
        return minOf(1.0, tokenScore * 0.7 + containsScore + editScore)
    }

    private fun tokens(name: String): Set<String> =
        key(name).split(nonAlphanumeric).filter { it.isNotEmpty() && it !in ignoredTokens }.toSet()

    fun editDistance(a: String, b: String): Int {
        if (a.isEmpty()) return b.length
        if (b.isEmpty()) return a.length
        var previous = IntArray(b.length + 1) { it }
        for (i in a.indices) {
            val current = IntArray(b.length + 1)
            current[0] = i + 1
            for (j in b.indices) {
                current[j + 1] = minOf(
                    previous[j] + if (a[i] == b[j]) 0 else 1,
                    previous[j + 1] + 1,
                    current[j] + 1
                )
            }
            previous = current
        }
        return previous[b.length]
    }
}
