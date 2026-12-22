package com.pearsonmedia.seddly.ui.navigation

import android.content.Intent
import android.net.Uri
import androidx.core.content.IntentCompat
import androidx.core.net.toUri

/** Where an intent from outside the app asks to go. */
sealed interface LaunchTarget {
    /** A full id, or the shortened one a share link carries. */
    data class Commitment(val idOrPrefix: String) : LaunchTarget
    data class SharedImage(val uri: Uri) : LaunchTarget
    data object Ledger : LaunchTarget
    data object Review : LaunchTarget
    data object Subscription : LaunchTarget

    companion object {
        private val ID = Regex("[0-9a-f]{8}(?:-?[0-9a-f-]{0,28})")

        /** Null when the intent asks for nothing the app supports. Any app can send one, so nothing in it is trusted. */
        fun from(intent: Intent?, ownPackage: String): LaunchTarget? = when (intent?.action) {
            Intent.ACTION_SEND -> IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
                ?.takeIf { isForeignContent(it, ownPackage) }
                ?.let(::SharedImage)
            Intent.ACTION_VIEW -> intent.dataString?.let(::fromLink)
            else -> null
        }

        /**
         * A file:// URI, or one of this app's own providers, could make the app
         * read its own private files on another app's behalf.
         */
        private fun isForeignContent(uri: Uri, ownPackage: String): Boolean =
            uri.scheme == "content" && uri.authority?.substringAfter('@')?.startsWith(ownPackage) == false

        /** The same links iOS accepts; see DeepLink.swift. */
        fun fromLink(link: String): LaunchTarget? {
            val uri = link.toUri()
            val host = uri.host?.lowercase()
            val path = uri.pathSegments.orEmpty()
            return when (uri.scheme?.lowercase()) {
                "seddly" -> when (host) {
                    "commitment" -> commitment(path.singleOrNull())
                    "ledger" -> Ledger
                    "review" -> Review
                    "subscription" -> Subscription
                    else -> null
                }
                "https" -> if ((host == "seddly.com" || host == "www.seddly.com") && path.size == 2 && path[0] == "c") {
                    commitment(path[1])
                } else {
                    null
                }
                else -> null
            }
        }

        private fun commitment(id: String?): LaunchTarget? =
            id?.lowercase()?.takeIf { ID.matches(it) }?.let(::Commitment)
    }
}
