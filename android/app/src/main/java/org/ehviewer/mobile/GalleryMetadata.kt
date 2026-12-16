package org.ehviewer.mobile

import okhttp3.HttpUrl
import org.json.JSONObject
import java.util.Locale

internal fun Gallery.needsMetadata() = pages <= 0 || cover.isBlank() || tagKeys.isEmpty()

// Never replace a populated card or use an API result for a different site, gallery or token.
internal fun mergeMetadata(
    list: HttpUrl, items: List<Gallery>, payload: JSONObject
): Map<String, Gallery> {
    val rows = payload.optJSONArray("gmetadata") ?: return emptyMap()
    val requested = items.mapNotNull { item ->
        val url = galleryAddress(item.url)?.takeIf { it.host == list.host } ?: return@mapNotNull null
        (url.pathSegments[1] to url.pathSegments[2]) to item
    }.toMap()
    return buildMap {
        for (i in 0 until rows.length()) {
            val row = rows.optJSONObject(i) ?: continue
            if (row.has("error")) continue
            val card = requested[row.optString("gid") to row.optString("token")] ?: continue
            val tags = card.tagKeys.ifEmpty {
                val values = row.optJSONArray("tags") ?: return@ifEmpty emptyList()
                List(values.length()) { values.optString(it) }.filter { ':' in it }
                    .map { TagTools.key(it.substringBefore(':'), it.substringAfter(':')) }.distinct()
            }
            val updated = card.copy(
                pages = card.pages.takeIf { it > 0 } ?: row.optInt("filecount").coerceAtLeast(0),
                cover = card.cover.ifBlank { row.optString("thumb").takeIf { it.startsWith("https://") }
                    ?.let { HtmlParser.safeImage(list, it) }.orEmpty() },
                category = card.category.ifBlank { row.optString("category").takeUnless { row.isNull("category") }.orEmpty() },
                rating = card.rating.ifBlank {
                    row.optDouble("rating").takeIf { it in 0.0..5.0 }?.let { String.format(Locale.ROOT, "%.1f", it) }.orEmpty()
                },
                language = card.language.ifBlank {
                    tags.firstOrNull { it.startsWith("language:") && it != "language:translated" && it != "language:rewrite" }
                        ?.substringAfter(':').orEmpty()
                },
                tagKeys = tags
            )
            if (updated != card) put(card.url, updated)
        }
    }
}
