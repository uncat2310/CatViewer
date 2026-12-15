package org.ehviewer.mobile

import android.content.Context
import android.content.Intent
import android.provider.Settings
import androidx.compose.runtime.Immutable
import androidx.core.content.FileProvider
import androidx.core.net.toUri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import org.json.JSONObject
import java.io.File
import java.util.concurrent.TimeUnit

val CURRENT_APP_VERSION: String get() = BuildConfig.VERSION_NAME
private const val RELEASES_API_URL = "https://api.github.com/repos/uncat2310/CatViewer/releases/latest"
private const val RELEASES_PAGE_URL = "https://github.com/uncat2310/CatViewer/releases/latest"
private const val MAX_APK_BYTES = 120L * 1024 * 1024
private const val MIN_APK_BYTES = 512L * 1024

internal fun displayReleaseNotes(raw: String): String {
    val lines = raw
        .replace(Regex("""(?is)<details\b[^>]*>\s*<summary>[^<]*(?:SHA-?256|校验值)[^<]*</summary>.*?</details>"""), "")
        .replace(Regex("""(?i)</?(?:details|summary)\b[^>]*>"""), "\n")
        .replace(Regex("""\[([^\]\n]+)\]\(https?://[^)\n]*\)"""), "$1")
        .replace(Regex("""\*\*([^*\n]+)\*\*|`([^`\n]+)`"""), "$1$2")
        .replace(Regex("""(?m)^[ \t]*#{1,6}[ \t]+"""), "")
        .replace(Regex("""(?m)^[ \t]*[-*+][ \t]+"""), "• ")
        .lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.toList()
    val bullets = lines.filter { it.startsWith("• ") }
    return bullets.ifEmpty { lines }.take(4).joinToString("\n") {
        if (it.codePointCount(0, it.length) <= 56) it else it.substring(0, it.offsetByCodePoints(0, 55)) + "…"
    }
}

@Immutable
data class ReleaseAsset(val name: String, val downloadUrl: String, val size: Long)

@Immutable
data class AppUpdateInfo(
    val currentVersion: String,
    val latestVersion: String,
    val hasUpdate: Boolean,
    val downloadUrl: String,
    val assetSize: Long,
    val releaseUrl: String,
    val releaseNotes: String
)

@Immutable
data class UpdateDownloadProgress(
    val downloaded: Long,
    val total: Long,
    val percent: Int,
    val message: String
)

internal data class SemVer(val major: Long, val minor: Long, val patch: Long, val prerelease: Boolean)

internal fun parseSemver(raw: String): SemVer? {
    val trimmed = raw.trim().trimStart('v', 'V')
    if (trimmed.isEmpty()) return null
    val dash = trimmed.indexOf('-')
    val plus = trimmed.indexOf('+')
    val splitAt = listOf(dash, plus).filter { it >= 0 }.minOrNull()
    val core = if (splitAt != null) trimmed.substring(0, splitAt) else trimmed
    val isPre = dash >= 0 && (plus < 0 || dash < plus) && dash < trimmed.lastIndex
    val parts = core.split('.')
    if (parts.isEmpty() || parts.size > 3) return null
    val major = parts[0].toLongOrNull() ?: return null
    val minor = parts.getOrNull(1)?.toLongOrNull() ?: if (parts.size > 1) return null else 0L
    val patch = parts.getOrNull(2)?.toLongOrNull() ?: if (parts.size > 2) return null else 0L
    return SemVer(major, minor, patch, isPre)
}

internal fun isNewerVersion(current: String, latest: String): Boolean {
    val cur = parseSemver(current) ?: return false
    val lat = parseSemver(latest) ?: return false
    if (lat.major != cur.major) return lat.major > cur.major
    if (lat.minor != cur.minor) return lat.minor > cur.minor
    if (lat.patch != cur.patch) return lat.patch > cur.patch
    return cur.prerelease && !lat.prerelease
}

internal fun isAllowedUpdateUrl(url: HttpUrl): Boolean {
    if (url.scheme != "https" || url.port != 443 || url.username.isNotEmpty() || url.password.isNotEmpty()) {
        return false
    }
    val host = url.host.lowercase()
    return host == "github.com" ||
        host == "api.github.com" ||
        host.endsWith(".githubusercontent.com")
}

internal fun selectAndroidAsset(assets: List<ReleaseAsset>): ReleaseAsset? {
    val validApks = assets.filter { asset ->
        asset.name.lowercase().endsWith(".apk") &&
            asset.downloadUrl.toHttpUrlOrNull()?.let(::isAllowedUpdateUrl) == true
    }
    return validApks.firstOrNull {
        val lower = it.name.lowercase()
        "catviewer" in lower || "android" in lower
    } ?: validApks.firstOrNull()
}

class AppUpdater(private val context: Context, private val network: Network) {
    fun cleanupStaleUpdates() {
        val dir = File(context.cacheDir, "updates")
        if (!dir.isDirectory) return
        val now = System.currentTimeMillis()
        dir.listFiles().orEmpty().forEach { file ->
            if (now - file.lastModified() > 600_000L) file.delete()
        }
    }

    suspend fun checkLatestRelease(): AppUpdateInfo = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(RELEASES_API_URL)
            .header("Accept", "application/vnd.github+json")
            .header("X-GitHub-Api-Version", "2022-11-28")
            .header("User-Agent", "CatViewer-Android/$CURRENT_APP_VERSION")
            .build()
        val client = network.client().newBuilder()
            .followRedirects(true)
            .followSslRedirects(true)
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .build()

        val bodyText = try {
            client.newCall(request).execute().use { resp ->
                if (!resp.isSuccessful) {
                    throw ReaderFailure("GitHub 更新服务返回状态 ${resp.code}，请稍后再试。")
                }
                resp.body?.string().orEmpty()
            }
        } catch (error: ReaderFailure) {
            throw error
        } catch (_: java.net.SocketTimeoutException) {
            throw ReaderFailure("连接 GitHub 检查更新超时，请检查代理或网络。")
        } catch (_: Exception) {
            throw ReaderFailure("无法连接 GitHub 检查更新，请检查网络或代理。")
        }

        val json = runCatching { JSONObject(bodyText) }.getOrNull()
            ?: throw ReaderFailure("解析更新信息失败。")
        val tag = json.optString("tag_name").trim().trimStart('v', 'V')
        if (tag.isBlank()) throw ReaderFailure("未找到有效的版本标签。")

        val assetsArray = json.optJSONArray("assets")
        val assets = buildList {
            if (assetsArray != null) {
                for (i in 0 until assetsArray.length()) {
                    val item = assetsArray.optJSONObject(i) ?: continue
                    add(
                        ReleaseAsset(
                            name = item.optString("name"),
                            downloadUrl = item.optString("browser_download_url"),
                            size = item.optLong("size", 0L)
                        )
                    )
                }
            }
        }
        val chosen = selectAndroidAsset(assets)
        val releaseUrl = json.optString("html_url").toHttpUrlOrNull()
            ?.takeIf(::isAllowedUpdateUrl)?.toString() ?: RELEASES_PAGE_URL

        AppUpdateInfo(
            currentVersion = CURRENT_APP_VERSION,
            latestVersion = tag,
            hasUpdate = isNewerVersion(CURRENT_APP_VERSION, tag),
            downloadUrl = chosen?.downloadUrl.orEmpty(),
            assetSize = chosen?.size ?: 0L,
            releaseUrl = releaseUrl,
            releaseNotes = if (json.isNull("body")) "" else displayReleaseNotes(json.optString("body"))
        )
    }

    suspend fun downloadApk(
        info: AppUpdateInfo,
        onProgress: (UpdateDownloadProgress) -> Unit
    ): File = withContext(Dispatchers.IO) {
        var currentUrl = info.downloadUrl.toHttpUrlOrNull()?.takeIf(::isAllowedUpdateUrl)
            ?: throw ReaderFailure("无效或不受信任的更新下载地址。")
        onProgress(UpdateDownloadProgress(0L, info.assetSize, 0, "正在连接下载服务器…"))

        val client = network.client().newBuilder()
            .followRedirects(false)
            .followSslRedirects(false)
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(60, TimeUnit.SECONDS)
            .build()

        var response: okhttp3.Response? = null
        try {
            for (hop in 0 until 7) {
                currentCoroutineContext().ensureActive()
                val req = Request.Builder()
                    .url(currentUrl)
                    .header("User-Agent", "CatViewer-Android/$CURRENT_APP_VERSION")
                    .build()
                val resp = client.newCall(req).execute()
                if (resp.isRedirect) {
                    val location = resp.header("Location")
                    resp.close()
                    val nextUrl = location?.let(currentUrl::resolve)
                        ?: throw ReaderFailure("更新重定向缺少目标地址。")
                    if (!isAllowedUpdateUrl(nextUrl)) {
                        throw ReaderFailure("已拦截不受信任的更新重定向域名。")
                    }
                    currentUrl = nextUrl
                    continue
                }
                if (!resp.isSuccessful) {
                    val code = resp.code
                    resp.close()
                    throw ReaderFailure("下载更新失败（HTTP $code）。")
                }
                response = resp
                break
            }
            val resp = response ?: throw ReaderFailure("更新下载重定向次数过多。")
            val body = resp.body ?: throw ReaderFailure("服务器未返回更新安装包内容。")
            val total = body.contentLength().takeIf { it > 0L } ?: info.assetSize
            if (total > MAX_APK_BYTES) throw ReaderFailure("更新包体积异常超出安全上限。")

            val dir = File(context.cacheDir, "updates").apply { mkdirs() }
            val safeTag = info.latestVersion.filter { it.isLetterOrDigit() || it == '.' || it == '-' || it == '_' }
                .ifBlank { "latest" }
            val target = File(dir, "CatViewer-Update-$safeTag.apk")
            target.delete()

            atomicWriteFile(dir, "CatViewer-Update-$safeTag-", target) { part ->
                var downloaded = 0L
                val header = ByteArray(4)
                var headerRead = 0
                var lastEmit = 0L
                val buffer = ByteArray(16 * 1024)
                body.byteStream().use { input ->
                    part.outputStream().buffered().use { output ->
                        while (true) {
                            currentCoroutineContext().ensureActive()
                            val n = input.read(buffer)
                            if (n < 0) break
                            if (headerRead < 4) {
                                val take = minOf(4 - headerRead, n)
                                System.arraycopy(buffer, 0, header, headerRead, take)
                                headerRead += take
                                if (headerRead == 4 && !header.contentEquals(zipMagic)) {
                                    throw ReaderFailure("下载的文件不是有效的 APK 安装包。")
                                }
                            }
                            downloaded += n
                            if (downloaded > MAX_APK_BYTES) {
                                throw ReaderFailure("更新包体积超出安全上限。")
                            }
                            output.write(buffer, 0, n)
                            val now = System.currentTimeMillis()
                            if (now - lastEmit >= 120L || (total > 0 && downloaded >= total)) {
                                lastEmit = now
                                val pct = if (total > 0) ((downloaded * 100L) / total).toInt().coerceIn(0, 100) else 0
                                onProgress(UpdateDownloadProgress(downloaded, total, pct, "正在下载 v${info.latestVersion}…"))
                            }
                        }
                    }
                }
                if (downloaded < MIN_APK_BYTES) {
                    throw ReaderFailure("下载的安装包不完整，请重试。")
                }
                onProgress(UpdateDownloadProgress(downloaded, total.coerceAtLeast(downloaded), 100, "校验完成，准备安装…"))
            }
            target
        } finally {
            response?.close()
        }
    }

    /** Returns true if installer activity launched, false if user must grant "Install unknown apps" first. */
    fun launchInstaller(apk: File): Boolean {
        if (!context.packageManager.canRequestPackageInstalls()) {
            val permIntent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, "package:${context.packageName}".toUri())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(permIntent)
            return false
        }
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", apk)
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
        return true
    }
}
