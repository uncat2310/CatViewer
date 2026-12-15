package org.ehviewer.mobile

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AppUpdaterTest {
    @Test
    fun releaseSummaryIsBriefAndSkipsChecksums() {
        val long = "阅读".repeat(300)
        val text = displayReleaseNotes("### 更新\r\n- **同步**\r\n- $long\n<details><summary>SHA-256</summary>abc</details>")
        assertEquals("• 同步\n• " + "阅读".repeat(26) + "阅…", text)
        assertEquals(4, displayReleaseNotes((1..6).joinToString("\n") { "- 说明 $it" }).lines().size)
        assertEquals("📚".repeat(55) + "…", displayReleaseNotes("📚".repeat(60)))
        assertEquals("", displayReleaseNotes("  "))
        assertEquals("说明", displayReleaseNotes("[说明](https://example.org)"))
    }

    @Test
    fun semverComparisonHandlesTagsAndPrereleases() {
        assertTrue(isNewerVersion("0.5.0", "2.0.0"))
        assertTrue(isNewerVersion("2.0.0", "v2.0.1"))
        assertTrue(isNewerVersion("2.0.0-beta.1", "2.0.0"))
        assertFalse(isNewerVersion("2.0.0", "2.0.0"))
        assertFalse(isNewerVersion("2.0.0", "1.9.9"))
        assertFalse(isNewerVersion("2.0.0", "2.0.0-beta.2"))
        assertNull(parseSemver("not-a-version"))
    }

    @Test
    fun updateUrlAllowlistBlocksUntrustedHosts() {
        assertTrue(isAllowedUpdateUrl("https://api.github.com/repos/uncat2310/CatViewer/releases/latest".toHttpUrl()))
        assertTrue(isAllowedUpdateUrl("https://github.com/uncat2310/CatViewer/releases/download/v2.0.0/CatViewer-Android_2.0.0.apk".toHttpUrl()))
        assertTrue(isAllowedUpdateUrl("https://objects.githubusercontent.com/github-production-release-asset/123".toHttpUrl()))
        assertFalse(isAllowedUpdateUrl("http://github.com/uncat2310/CatViewer/releases/download/v2.0.0/app.apk".toHttpUrl()))
        assertFalse(isAllowedUpdateUrl("https://evilgithub.com/app.apk".toHttpUrl()))
        assertFalse(isAllowedUpdateUrl("https://github.com:8443/app.apk".toHttpUrl()))
    }

    @Test
    fun selectsAndroidApkAndIgnoresDesktopExeAndUntrustedLinks() {
        val assets = listOf(
            ReleaseAsset(
                name = "CatViewer-Desktop_2.0.0_x64_portable.exe",
                downloadUrl = "https://github.com/uncat2310/CatViewer/releases/download/v2.0.0/CatViewer-Desktop_2.0.0_x64_portable.exe",
                size = 18_000_000
            ),
            ReleaseAsset(
                name = "CatViewer-Android_2.0.0.apk",
                downloadUrl = "https://github.com/uncat2310/CatViewer/releases/download/v2.0.0/CatViewer-Android_2.0.0.apk",
                size = 2_200_000
            ),
            ReleaseAsset(
                name = "evil-catviewer.apk",
                downloadUrl = "https://evil.example.com/evil-catviewer.apk",
                size = 1_500_000
            )
        )
        val picked = selectAndroidAsset(assets)
        assertEquals("CatViewer-Android_2.0.0.apk", picked?.name)
    }
}
