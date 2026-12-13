package org.ehviewer.mobile

import androidx.work.WorkInfo
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.system.measureNanoTime

class StorePerformanceTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun downloadQueueSkipsOnlyCompleteCanonicalFiles() {
        val folder = temp.newFolder()
        fun missing() = missingDownloadPages(folder, 5).toList()
        assertEquals((1..5).toList(), missingDownloadPages(File(folder, "new"), 5).toList())
        assertEquals((1..5).toList(), missing())
        for (name in listOf("00001.image", "00004.image", "000002.image", "3.image", "00006.image", "00002.image.part")) {
            File(folder, name).writeText("page")
        }
        File(folder, "00002.image").mkdir()
        File(folder, "00005.image").createNewFile()
        assertEquals(listOf(2, 3, 5), missing())
        assertEquals(0, missingDownloadPages(folder, 1).size)
        assertEquals(0, missingDownloadPages(folder, 0).size)
        File(folder, "100000.image").writeText("page")
        assertEquals(99999, missingDownloadPages(folder, 100000).last())
    }

    private fun book(id: Int) = Gallery("https://e-hentai.org/g/$id/0123456789/", "Book $id", pages = 250)

    @Test fun snapshotsPreserveOldVersionsAndInsertionOrderAcrossBooksAndRemoval() {
        val books = List(17) { book(it + 1) }
        val expected = linkedMapOf<String, Entry>()
        var snapshot = LibrarySnapshot()
        val versions = mutableListOf<Pair<LibrarySnapshot, List<Entry>>>()
        repeat(500) { n ->
            val gallery = books[(n / 5) % books.size]
            val entry = Entry(gallery, page = n % 7, timestamp = n.toLong(), favorite = n % 3 == 0)
            if (entry.page == 0 && !entry.favorite) expected.remove(gallery.key) else expected[gallery.key] = entry
            snapshot = snapshot.updated(entry)
            assertEquals(expected[gallery.key], snapshot[gallery.key])
            versions.add(snapshot to expected.values.toList())
        }
        for ((saved, values) in versions) assertEquals(values, saved.values.toList())
    }

    @Test fun unmodifiedStartupDoesNotCopyLibrariesOrDownloads() {
        val book = book(1)
        val history = mapOf(book.key to Entry(book, 10))
        val downloads = mapOf(book.key to DownloadRecord(book, PictureQuality.Standard))
        assertSame(history, mergePreloadedLibrary(history, emptyMap(), emptySet(), false))
        assertSame(downloads, mergePreloadedDownloads(downloads, emptyMap(), emptySet()))
    }

    @Test fun scanOnlyChangedDownloadsAndKeepPreviousCountsImmutable() {
        val index = DownloadCounts()
        val books = (1..100).map { DownloadRecord(book(it), PictureQuality.Standard) }.associateBy { it.gallery.key }
        val key = books.keys.first()
        var scans = 0
        fun scan(record: DownloadRecord): Int = if (record.gallery.key == key) ++scans else { scans++; 0 }
        val initial = index.refresh(books, emptyMap(), ::scan)
        assertEquals(100, scans)
        index.refresh(books, emptyMap(), ::scan)
        assertEquals(100, scans)
        val id = UUID(1, 0)
        index.refresh(books, mapOf(key to (id to WorkInfo.State.RUNNING)), ::scan)
        val done = index.refresh(books, mapOf(key to (id to WorkInfo.State.SUCCEEDED)), ::scan)
        assertEquals(102, scans)
        assertEquals(1, initial[key])
        assertEquals(102, done[key])
        assertEquals(99, index.refresh(books - key, emptyMap(), ::scan).size)
        assertEquals(102, scans)
        index.refresh(books, emptyMap(), ::scan)
        assertEquals(103, scans)
    }

    @Test fun evictionReadsEachMissingTimestampOnceAndUsesRecentReadsFirst() {
        var stats = 0
        val files = List(1000) { i ->
            object : File("$i.image") {
                override fun lastModified(): Long {
                    stats++
                    return (i * 431L) % 1000
                }
            }
        }
        val ordered = evictionOrder(files, mapOf(files.first().path to 1100L))
        assertEquals(999, stats)
        assertEquals((1L..999L).toList() + 1100L, ordered.map { it.second })
        assertSame(files.first(), ordered.last().first)
    }

    @Test fun repeatedBoundariesSelectLastPageAfterRemovalsAndDuplicates() {
        val starts = List(2048) { PageBoundary((it / 3) * 20, it + 1) }
        for (item in -1..14500 step 7) {
            val expected = starts.lastOrNull { it.startIndex <= item.coerceAtLeast(0) }?.page
            assertEquals(expected, pageForItemIndex(starts, item, 1))
        }
    }

    @Test fun cancelledPrefetchDoesNotCancelLiveCatalogRequest() = runBlocking {
        val flights = ConcurrentHashMap<String, CompletableDeferred<String>>()
        val prefetch = async(start = CoroutineStart.UNDISPATCHED) {
            flights.joinOrFetch("page") { awaitCancellation() }
        }
        val reader = async(start = CoroutineStart.UNDISPATCHED) {
            flights.joinOrFetch("page") { "recovered" }
        }
        prefetch.cancelAndJoin()
        assertEquals("recovered", reader.await())
        assertEquals(0, flights.size)
    }

    @Test fun simultaneousRequestsReuseOneFetchEvenWhenOneWaiterLeaves() = runBlocking {
        val flights = ConcurrentHashMap<String, CompletableDeferred<String>>()
        val gate = CompletableDeferred<String>()
        val owner = async(start = CoroutineStart.UNDISPATCHED) {
            flights.joinOrFetch("page") { gate.await() }
        }
        fun request() = async(start = CoroutineStart.UNDISPATCHED) {
            flights.joinOrFetch("page") { error("duplicate fetch") }
        }
        val live = request()
        request().cancelAndJoin()
        gate.complete("catalog")
        assertEquals("catalog", owner.await())
        assertEquals("catalog", live.await())
        assertEquals(0, flights.size)
    }

    // Opt-in JVM comparison, no timing assertions. Set CATVIEWER_BENCHMARK=1 and rerun this test.
    @Test fun compareProgressPublication() {
        if (System.getenv("CATVIEWER_BENCHMARK") != "1") return
        val entries = (1..5000).map { Entry(book(it), 1) }.associateBy { it.gallery.key }
        val updates = List(200) { Entry(entries.values.last().gallery, it + 2, it.toLong()) }
        fun previous(): Map<String, Entry> {
            val flow = MutableStateFlow(entries)
            for (entry in updates) flow.value = flow.value + (entry.gallery.key to entry)
            return flow.value
        }
        fun optimized(): Map<String, Entry> {
            val flow = MutableStateFlow(LibrarySnapshot(entries))
            for (entry in updates) flow.value = flow.value.updated(entry)
            return flow.value.asMap
        }
        val baseline = LongArray(9)
        val current = LongArray(9)
        repeat(12) { iteration ->
            val index = iteration % baseline.size
            val old: Map<String, Entry>
            val new: Map<String, Entry>
            baseline[index] = measureNanoTime { old = previous() }
            current[index] = measureNanoTime { new = optimized() }
            assertEquals(old, new)
        }
        println("5000 books / 200 progress updates + final map, median ns: ${baseline.sorted()[4]} -> ${current.sorted()[4]}")
    }
}
