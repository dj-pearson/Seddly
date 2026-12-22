package com.pearsonmedia.seddly.data.remote

import com.pearsonmedia.seddly.BuildConfig

/** Supplied at build time. Blank values switch the matching feature off. */
data class BackendConfig(
    val supabaseUrl: String = BuildConfig.SUPABASE_URL,
    val anonKey: String = BuildConfig.SUPABASE_ANON_KEY,
    val googleWebClientId: String = BuildConfig.GOOGLE_WEB_CLIENT_ID
) {
    val isConfigured: Boolean get() = supabaseUrl.isNotBlank() && anonKey.isNotBlank()
    val isGoogleSignInConfigured: Boolean get() = isConfigured && googleWebClientId.isNotBlank()
}
