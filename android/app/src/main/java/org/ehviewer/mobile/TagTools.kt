package org.ehviewer.mobile

import android.content.Context
import org.json.JSONObject

internal object TagTools {
    private val paint = Regex(
        """(?i)(?:^|;)\s*background(?:-color|-image)?\s*:\s*(?:(?:radial|linear)-gradient\([^#;]*(?:#[a-f0-9]{3,6}\s*,\s*)?)?#([a-f0-9]{6}|[a-f0-9]{3})\b"""
    )

    fun color(style: String): Int? {
        val hex = paint.find(style)?.groupValues?.get(1) ?: return null
        return (if (hex.length == 3) hex.map { "$it$it" }.joinToString("") else hex).toIntOrNull(16)
    }

    fun key(namespace: String, raw: String) = namespace.lowercase() + ":" + raw.trim().replace('_', ' ').lowercase()

    // The dictionary is immutable after publication. Never wait on asset I/O during composition.
    @Volatile private var names: JSONObject? = null

    fun cachedTranslations(keys: List<String>): Map<String, String>? = names?.let { labels(it, keys) }

    fun translations(context: Context, tags: Map<String, List<String>>): Map<String, String> =
        translations(context, tags.flatMap { (namespace, values) -> values.map { key(namespace, it) } })

    @Synchronized
    fun translations(context: Context, keys: List<String>): Map<String, String> {
        val db = names ?: runCatching {
            context.assets.open("TagTranslations.json").bufferedReader().use { JSONObject(it.readText()) }
        }.getOrElse { JSONObject() }.also { names = it }
        return labels(db, keys)
    }

    private fun labels(db: JSONObject, keys: List<String>): Map<String, String> = buildMap {
        for (key in keys) {
            db.optString(key).takeIf { it.isNotEmpty() }?.let { put(key, it) }
        }
    }
}

internal fun leadingCatalogTags(keys: List<String>, colors: Map<String, Int>): List<String> {
    if (colors.isEmpty()) return keys.take(3)
    return buildList(3) {
        for (key in keys) {
            if (key in colors) add(key)
            if (size == 3) return@buildList
        }
        for (key in keys) {
            if (key !in colors) add(key)
            if (size == 3) break
        }
    }
}

internal data class SavedSearch(val query: String, val mask: Int) {
    val valid get() = (mask != 0 || query.isNotBlank()) && mask in 0 until allCategoryBits
    val encoded get() = "$mask:$query"
    val title get() = if (mask == 0) query else {
        val (excluded, included) = categories.partition { mask and it.mask != 0 }
        val summary = if (excluded.size <= included.size) {
            "排除" + excluded.joinToString("、") { it.label }
        } else {
            "仅看" + included.joinToString("、") { it.label }
        }
        if (query.isEmpty()) summary else "$query · $summary"
    }

    companion object {
        fun decode(text: String): SavedSearch? {
            if (':' !in text) return null
            val mask = text.substringBefore(':').toIntOrNull() ?: return null
            return SavedSearch(text.substringAfter(':'), mask).takeIf { it.valid }
        }
    }
}
