// Run from ios on the Mac with xcrun swiftc -O -whole-module-optimization CatViewer/Models/Models.swift
// CatViewer/Core/{Stores,HTMLDocument,HTMLParser}.swift Benchmarks/main.swift -o /tmp/reader-bench
// Use -D BASELINE with the 2.1.15 sources. Fixtures never access the network or the real app library.
import Foundation

@inline(never)
func measure(_ name: String, _ operation: () -> Int) {
    let expected = operation()
    var samples = [Double]()
    for _ in 0..<7 {
        let start = DispatchTime.now().uptimeNanoseconds
        let checksum = operation()
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        precondition(expected == checksum)
        samples.append(Double(elapsed) / 1_000_000)
    }
    print(name, "median ms", samples.sorted()[3], "checksum", expected)
}

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
let store = DownloadStore(directory: root)
let book = Gallery(url: "https://e-hentai.org/g/42/abcdef0123/", title: "Sample", pages: 2_000)
let record = DownloadRecord(gallery: book, quality: .standard)

@inline(never)
func scan() -> Int {
#if BASELINE
    var missing: [Int] = []
    for p in 1...book.pages {
        let dest = store.pageFileURL(gallery: book, page: p, quality: .standard)
        let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size <= 0 { missing.append(p) }
    }
#else
    let missing = store.missingPages(for: record)
#endif
    return missing.reduce(0, +)
}

measure("initial 2000-page scan", scan)
for p in 1...book.pages {
    let dest = store.pageFileURL(gallery: book, page: p, quality: .standard)
    if p == 1 { try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true) }
    try Data([123]).write(to: dest)
    if p == 100 { measure("resume 100/2000", scan) }
}
measure("scan 2000/2000", scan)
measure("count 2000/2000") { store.downloadedCount(for: record) }

let history = (1...20_000).map {
    Gallery(url: "https://e-hentai.org/g/\($0)/abcdef0123/", title: "Book \($0)", pages: 128)
}
measure("history list, 200 pages in one book, 20k entries") {
    var list = history
    var checksum = 0
    for _ in 1...200 {
#if BASELINE
        list.removeAll { $0.key == book.key }
        list.insert(book, at: 0)
#else
        if let updated = list.promoting(book) { list = updated }
#endif
        checksum += list.count + (list.first?.pages ?? 0)
    }
    return checksum
}

let pageStarts = (0..<500).map { PageBoundary(startIndex: $0 * 25, page: $0 + 1) }
measure("12500 visible page lookups") {
    (0..<12_500).reduce(0) { $0 + pageStarts.pageNumber(forItemIndex: $1, fallback: 1) }
}
let html = "<div class=\"itg\">" + (1...100).map { i in
    """
    <div class="gl1t"><div class="gl3t"><img src="https://ehgt.org/t/\(i).jpg"></div>
    <a href="/g/\(i)/abcdef0123/"><span class="glink">Sample \(i) &amp; 日文</span></a>
    <div class="gt" title="language:chinese">chinese</div><span>64 pages</span></div>
    """
}.joined() + "</div>"
measure("parse 100 galleries x10") {
    var count = 0
    for _ in 0..<10 {
        let parsed = try! HTMLParser.catalog(base: URL(string: "https://e-hentai.org/")!, html: html)
        count += parsed.galleries.reduce(0) { $0 + $1.pages }
    }
    return count
}
