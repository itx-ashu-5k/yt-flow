package com.ashish.ytflow.extractor

import android.content.Context
import okhttp3.Cookie
import java.net.URI
import java.util.concurrent.ConcurrentHashMap

/**
 * Private persistent cookie storage (SharedPreferences MODE_PRIVATE) for optional
 * user-imported Instagram, Facebook, and YouTube session cookies (Netscape cookies.txt
 * or HTTP Cookie header string). Never logs or exposes raw cookie values.
 */
object CookieStore {
    private const val PREF_NAME = "ytflow_cookies_store"
    private const val KEY_RAW_COOKIES = "raw_cookies"
    private const val KEY_DEFAULT_DOMAIN = "default_domain"

    private data class StoredCookie(
        val domain: String,
        val name: String,
        val value: String,
        val path: String,
        val secure: Boolean,
    )

    private val parsedByDomain = ConcurrentHashMap<String, MutableList<StoredCookie>>()

    @Volatile
    private var initialized = false

    fun init(context: Context) {
        if (initialized) return
        synchronized(this) {
            if (initialized) return
            val prefs = context.applicationContext
                .getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_RAW_COOKIES, "") ?: ""
            val domain = prefs.getString(KEY_DEFAULT_DOMAIN, "instagram.com") ?: "instagram.com"
            if (raw.isNotBlank()) {
                parseAndCache(raw, domain)
            }
            initialized = true
        }
    }

    fun setRawCookies(
        context: Context,
        rawText: String,
        defaultDomain: String = "instagram.com",
    ): Map<String, Any> {
        val cleanRaw = rawText.trim()
        val cleanDomain = normalizeDomain(defaultDomain).ifBlank { "instagram.com" }
        parsedByDomain.clear()
        if (cleanRaw.isNotEmpty()) {
            parseAndCache(cleanRaw, cleanDomain)
        }
        context.applicationContext
            .getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_RAW_COOKIES, cleanRaw)
            .putString(KEY_DEFAULT_DOMAIN, cleanDomain)
            .apply()
        initialized = true
        return getSummary(context)
    }

    fun clear(context: Context): Map<String, Any> {
        parsedByDomain.clear()
        context.applicationContext
            .getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .edit()
            .clear()
            .apply()
        initialized = true
        return getSummary(context)
    }

    fun getSummary(context: Context? = null): Map<String, Any> {
        if (!initialized && context != null) {
            init(context)
        }
        var count = 0
        val domains = mutableListOf<String>()
        for ((dom, list) in parsedByDomain) {
            if (list.isNotEmpty()) {
                domains.add(dom)
                count += list.size
            }
        }
        domains.sort()
        return mapOf(
            "configured" to (count > 0),
            "count" to count,
            "domains" to domains,
        )
    }

    fun getCookieHeaderForHost(hostRaw: String): String? {
        val host = hostRaw.trim().lowercase().trimEnd('.')
        if (host.isEmpty() || parsedByDomain.isEmpty()) return null
        val matched = LinkedHashMap<String, String>()
        for ((cookieDomain, list) in parsedByDomain) {
            if (domainMatches(host, cookieDomain)) {
                for (c in list) {
                    matched[c.name] = c.value
                }
            }
        }
        if (matched.isEmpty()) return null
        return matched.entries.joinToString("; ") { "${it.key}=${it.value}" }
    }

    fun seedIntoOkHttpCookies(hostRaw: String): List<Cookie> {
        val host = hostRaw.trim().lowercase().trimEnd('.')
        if (host.isEmpty() || parsedByDomain.isEmpty()) return emptyList()
        val out = mutableListOf<Cookie>()
        for ((cookieDomain, list) in parsedByDomain) {
            if (!domainMatches(host, cookieDomain)) continue
            for (c in list) {
                try {
                    val b = Cookie.Builder()
                        .domain(cookieDomain)
                        .path(c.path)
                        .name(c.name)
                        .value(c.value)
                    if (c.secure) b.secure()
                    out.add(b.build())
                } catch (_: Exception) {
                }
            }
        }
        return out
    }

    private fun parseAndCache(rawText: String, defaultDomain: String) {
        val lines = rawText.replace("\r\n", "\n").replace('\r', '\n').split('\n')
        var foundTabEntries = false
        for (lineRaw in lines) {
            val line = lineRaw.trim()
            if (line.isEmpty() || line.startsWith("#")) continue
            val parts = line.split('\t')
            if (parts.size >= 7) {
                foundTabEntries = true
                val dom = normalizeDomain(parts[0])
                val path = parts[2].ifBlank { "/" }
                val secure = parts[3].equals("TRUE", ignoreCase = true)
                val name = parts[5].trim()
                val value = parts[6].trim()
                if (dom.isNotEmpty() && name.isNotEmpty()) {
                    addEntry(StoredCookie(dom, name, value, path, secure))
                }
            }
        }
        if (foundTabEntries) return

        // Support raw HTTP "Cookie: k1=v1; k2=v2" header format
        val headerBody = rawText
            .removePrefix("Cookie:")
            .removePrefix("cookie:")
            .replace("\r", " ")
            .replace("\n", ";")
            .trim()
        val domainTarget = normalizeDomain(defaultDomain).ifBlank { "instagram.com" }
        for (pair in headerBody.split(';')) {
            val eqIdx = pair.indexOf('=')
            if (eqIdx <= 0) continue
            val name = pair.substring(0, eqIdx).trim()
            val value = pair.substring(eqIdx + 1).trim()
            if (name.isNotEmpty() && !name.contains(' ')) {
                addEntry(StoredCookie(domainTarget, name, value, "/", true))
            }
        }
    }

    private fun addEntry(entry: StoredCookie) {
        val list = parsedByDomain.getOrPut(entry.domain) { mutableListOf() }
        list.removeAll { it.name == entry.name }
        list.add(entry)
    }

    private fun normalizeDomain(raw: String): String {
        val s = raw.trim().lowercase()
        if (s.startsWith("http://") || s.startsWith("https://")) {
            return try {
                URI(s).host?.lowercase()?.trimStart('.') ?: ""
            } catch (_: Exception) {
                ""
            }
        }
        return s.trimStart('.').trimEnd('.')
    }

    private fun domainMatches(reqHost: String, cookieDomain: String): Boolean {
        return reqHost == cookieDomain || reqHost.endsWith(".$cookieDomain")
    }
}
