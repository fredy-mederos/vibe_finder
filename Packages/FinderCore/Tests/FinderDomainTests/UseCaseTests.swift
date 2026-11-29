import Foundation
import Synchronization
import Testing
@testable import FinderDomain

/// Builds items the way a scan would, with only what a test cares about.
func makeItem(_ path: String, kind: Kind, subkind: String = "", size: Int64 = 1, modified: Date = .distantPast,
              inProject: Bool = false, isUnclear: Bool = false) -> FileItem {
    FileItem(facts: FileFacts(path: path, size: size, modified: modified, inProject: inProject),
             classification: Classification(kind: kind, subkind: subkind, source: .fileType, isUnclear: isUnclear))
}

@Suite struct ArrangeItemsTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test func byDateSplitsIntoPeriods() {
        let now = date(2026, 11, 27)
        let items = [
            makeItem("/a/today.png", kind: .screenshots, modified: date(2026, 11, 27)),
            makeItem("/a/week.png", kind: .screenshots, modified: date(2026, 11, 22)),
            makeItem("/a/month.png", kind: .screenshots, modified: date(2026, 11, 2)),
            makeItem("/a/march.png", kind: .screenshots, modified: date(2026, 3, 9)),
            makeItem("/a/march2.png", kind: .screenshots, modified: date(2026, 3, 2)),
            makeItem("/a/old.png", kind: .screenshots, modified: date(2023, 6, 1)),
            makeItem("/a/song.mp3", kind: .music, modified: date(2026, 11, 27)),
        ]
        let result = ArrangeItems(calendar: calendar).execute(items, request: BrowseRequest(kind: .screenshots), now: now)
        #expect(result.count == 6)
        #expect(result.sections.map(\.key) == [.today, .previous7Days, .previous30Days, .month(year: 2026, month: 3), .year(2023)])
        #expect(result.sections[3].items.map(\.name) == ["march.png", "march2.png"])
    }

    @Test func searchMatchesNamesWithoutCaseOrAccentsAndContentHits() {
        let items = [
            makeItem("/a/Factura Marzo.pdf", kind: .pdfs),
            makeItem("/a/contract.pdf", kind: .pdfs),
            makeItem("/a/scan.pdf", kind: .pdfs),
        ]
        let request = BrowseRequest(kind: .pdfs, terms: SearchTerms.parse("FACTÚRA marzo"), contentMatches: ["/a/scan.pdf"],
                                    arrangement: .name)
        let result = ArrangeItems().execute(items, request: request)
        #expect(result.sections.flatMap(\.items).map(\.name) == ["Factura Marzo.pdf", "scan.pdf"])
    }

    @Test func subkindsAreCountedBeforeNarrowing() {
        let items = [
            makeItem("/a/1.png", kind: .screenshots, subkind: "Mac"),
            makeItem("/a/2.png", kind: .screenshots, subkind: "Android"),
            makeItem("/a/3.png", kind: .screenshots, subkind: "Android"),
        ]
        let result = ArrangeItems().execute(items, request: BrowseRequest(kind: .screenshots, subkind: "Mac", arrangement: .size))
        #expect(result.count == 1)
        #expect(result.subkinds == [SubkindCount(name: "Android", count: 2), SubkindCount(name: "Mac", count: 1)])
    }

    @Test func everythingIsGroupedByKindInSidebarOrder() {
        let items = [makeItem("/a/x.mp3", kind: .music), makeItem("/a/x.png", kind: .screenshots), makeItem("/a/x.pdf", kind: .pdfs)]
        let result = ArrangeItems().execute(items, request: BrowseRequest(kind: nil, terms: ["x"]))
        #expect(result.sections.map(\.key) == [.kind(.screenshots), .kind(.music), .kind(.pdfs)])
    }

    @Test func byTypeAndFolder() {
        let items = [
            makeItem("/b/1.png", kind: .images, subkind: "PNG"),
            makeItem("/a/2.png", kind: .images, subkind: "PNG"),
            makeItem("/a/3.svg", kind: .images, subkind: "Vector"),
        ]
        let arrange = ArrangeItems()
        #expect(arrange.execute(items, request: BrowseRequest(kind: .images, arrangement: .type)).sections.map(\.key)
            == [.subkind("PNG"), .subkind("Vector")])
        #expect(arrange.execute(items, request: BrowseRequest(kind: .images, arrangement: .folder)).sections.map(\.key)
            == [.folder("/a"), .folder("/b")])
    }
}

@Suite struct SummaryTests {
    @Test func summarizesPerKind() {
        let items = [
            makeItem("/a/1.png", kind: .screenshots, subkind: "Mac", size: 10, modified: Date(timeIntervalSince1970: 1)),
            makeItem("/a/2.png", kind: .screenshots, subkind: "Mac", size: 20, modified: Date(timeIntervalSince1970: 2)),
            makeItem("/a/a.pdf", kind: .pdfs, subkind: "PDF", size: 5),
        ]
        let summary = SummarizeLibrary(recentCount: 1).execute(items)
        #expect(summary.count == 3)
        #expect(summary.size == 35)
        #expect(summary.kinds[.screenshots]?.count == 2)
        #expect(summary.kinds[.screenshots]?.recent.map(\.name) == ["2.png"])
        #expect(summary.kinds[.music] == nil)
    }

    @Test func projectFilesAreHiddenUnlessAsked() {
        let items = [makeItem("/p/icon.png", kind: .images, inProject: true), makeItem("/a/pic.png", kind: .images)]
        var settings = LibrarySettings(folders: [])
        #expect(VisibleItems().execute(items, settings: settings).map(\.name) == ["pic.png"])
        settings.includesProjectFiles = true
        #expect(VisibleItems().execute(items, settings: settings).count == 2)
    }
}

@Suite struct LibrarySettingsTests {
    @Test func standardFoldersAndAFolderOfProjectsByItsUsualNames() {
        #expect(LibrarySettings.standard(home: "/Users/me").folders == [
            "/Users/me/Documents", "/Users/me/Desktop", "/Users/me/Downloads",
            "/Users/me/Pictures", "/Users/me/Movies", "/Users/me/Music",
        ])
        let entries = ["Library", "Proyectos", "Documents", "Developer", "Recipes", "Applications"]
        let folders = LibrarySettings.standard(home: "/Users/me", homeEntries: entries).folders
        #expect(folders.suffix(2) == ["/Users/me/Developer", "/Users/me/Proyectos"])
        #expect(folders.filter { $0 == "/Users/me/Documents" }.count == 1)
        #expect(!folders.contains("/Users/me/Recipes"))
    }
}

@Suite struct PolicyTests {
    @Test func imageFacts() {
        let png = makeItem("/a/x.png", kind: .images, isUnclear: true)
        let jpg = makeItem("/a/x.jpg", kind: .photos, isUnclear: true)
        #expect(ImageFactsPolicy.classification(for: jpg, facts: ImageFacts(width: 4032, height: 3024, cameraModel: "iPhone 15 Pro"))?.kind == .photos)
        #expect(ImageFactsPolicy.classification(for: png, facts: ImageFacts(width: 1179, height: 2556))
            == Classification(kind: .screenshots, subkind: "iPhone", source: .metadata))
        #expect(ImageFactsPolicy.classification(for: png, facts: ImageFacts(width: 2556, height: 1179))?.subkind == "iPhone")
        #expect(ImageFactsPolicy.classification(for: png, facts: ImageFacts(width: 800, height: 600, isMarkedScreenshot: true))?.kind == .screenshots)
        #expect(ImageFactsPolicy.classification(for: png, facts: ImageFacts(width: 64, height: 64))?.subkind == "Icons")
        // The same screen size in a JPEG says nothing, and neither does an ordinary size.
        #expect(ImageFactsPolicy.classification(for: jpg, facts: ImageFacts(width: 1179, height: 2556)) == nil)
        #expect(ImageFactsPolicy.classification(for: png, facts: ImageFacts(width: 1000, height: 700)) == nil)
    }

    @Test func imageLabelsOnlyMoveWhenConfident() {
        let png = makeItem("/a/x.png", kind: .images, isUnclear: true)
        #expect(ImageLabelPolicy.classification(for: png, labels: [ImageLabel("screenshot", 0.9)])?.kind == .screenshots)
        #expect(ImageLabelPolicy.classification(for: png, labels: [ImageLabel("screenshot", 0.3)]) == nil)
        #expect(ImageLabelPolicy.classification(for: png, labels: [ImageLabel("receipt", 0.8)])?.subkind == "Scans & documents")
        #expect(ImageLabelPolicy.classification(for: png, labels: [ImageLabel("chart", 0.8)])?.subkind == "Diagrams & charts")
        #expect(ImageLabelPolicy.classification(for: png, labels: [ImageLabel("beach", 0.99)]) == nil)
    }

    @Test func mediaFacts() {
        let video = makeItem("/a/x.mp4", kind: .videos, subkind: "MP4", isUnclear: true)
        #expect(MediaFactsPolicy.classification(for: video, facts: MediaFacts(width: 1179, height: 2556))?.kind == .screenRecordings)
        // 16:9 is what cameras film in, whatever the size: never a screen recording by size alone.
        #expect(MediaFactsPolicy.classification(for: video, facts: MediaFacts(width: 1920, height: 1080)) == nil)
        #expect(MediaFactsPolicy.classification(for: video, facts: MediaFacts(width: 720, height: 1280)) == nil)
        #expect(MediaFactsPolicy.classification(for: video, facts: MediaFacts(width: 1242, height: 2208)) == nil)
        #expect(MediaFactsPolicy.classification(for: video, facts: MediaFacts(artist: "Band"))?.kind == .musicVideos)
        let song = makeItem("/a/x.mp3", kind: .music, subkind: "MP3", isUnclear: true)
        #expect(MediaFactsPolicy.classification(for: song, facts: MediaFacts(duration: 200, artist: "Band"))?.source == .metadata)
        #expect(MediaFactsPolicy.classification(for: song, facts: MediaFacts(duration: 3))?.subkind == "Sound effects")
        let memo = makeItem("/a/x.m4a", kind: .music, subkind: "AAC", isUnclear: true)
        #expect(MediaFactsPolicy.classification(for: memo, facts: MediaFacts(duration: 90))?.subkind == "Voice & recordings")
        #expect(MediaFactsPolicy.detail(for: MediaFacts(duration: 225, width: 1920, height: 1080)) == "3:45 · 1920 × 1080")
        #expect(DetailFormat.duration(3729) == "1:02:09")
    }

    @Test func informativeVideoNames() {
        #expect(VideoCategoryPolicy.isInformative(name: "Daft Punk - Around the World.mp4"))
        #expect(!VideoCategoryPolicy.isInformative(name: "videoplayback (3).mp4"))
        #expect(!VideoCategoryPolicy.isInformative(name: "SpITfOQVyGpKJFSiRItoLA.mp4"))
    }
}

// MARK: - Enrichment

private final class MemoryCache: EnrichmentCaching {
    let records = Mutex<[String: EnrichmentRecord]>([:])

    func loadAll() -> [String: CachedEnrichment] {
        records.withLock { $0.mapValues {
            CachedEnrichment(size: $0.item.size, modified: $0.item.modified, classification: $0.item.classification,
                             detail: $0.item.detail, artworkPath: $0.item.artworkPath, measuredSize: $0.item.measuredSize,
                             summary: $0.item.summary, stages: $0.stages)
        } }
    }

    func save(_ records: [EnrichmentRecord]) {
        self.records.withLock { stored in records.forEach { stored[$0.item.path] = $0 } }
    }

    func prune(keeping paths: Set<String>) {
        records.withLock { $0 = $0.filter { paths.contains($0.key) } }
    }

    func removeAll() {
        records.withLock { $0 = [:] }
    }
}

private struct StubImageInspector: ImageInspecting {
    var facts: ImageFacts?
    func facts(forImageAt path: String) -> ImageFacts? { facts }
}

private struct StubImageClassifier: ImageUnderstanding {
    var labels: [ImageLabel]
    func labels(forImageAt path: String) -> [ImageLabel] { labels }
}

private struct StubRecognizer: TextRecognizing {
    func recognizeText(inImageAt path: String) -> String? { "Sign in to continue" }
}

private struct StubLanguageModel: LanguageUnderstanding {
    var isAvailable = true
    func documentCategory(name: String, folder: String, excerpt: String) async throws -> DocumentCategory? {
        excerpt.contains("Total due") ? .invoice : .other
    }
    func videoCategory(name: String, folder: String) async throws -> VideoCategory? { .musicVideo }
}

private struct StubExtractor: TextExtracting {
    func canExtractText(from item: FileItem) -> Bool { item.kind == .pdfs }
    func text(of item: FileItem) -> String? { "Invoice 42\nTotal due: 10 €" }
}

private struct StubScanner: LibraryScanning {
    var files: [FileFacts]
    func scan(_ request: ScanRequest) -> ScanOutput { ScanOutput(files: files) }
}

@Suite struct EnrichmentTests {
    private let settings = LibrarySettings(folders: ["/a"])

    private func enrich(_ items: [FileItem], with useCase: EnrichLibrary, settings: LibrarySettings? = nil) async -> [FileItem] {
        var result: [FileItem] = []
        for await batch in useCase.run(items.map { PendingItem(item: $0) }, settings: settings ?? self.settings) { result += batch.items }
        return result
    }

    @Test func unclearImageGoesThroughMetadataThenModelThenText() async {
        let cache = MemoryCache()
        let useCase = EnrichLibrary(enrichers: [
            ImageMetadataEnricher(inspector: StubImageInspector(facts: ImageFacts(width: 1000, height: 700))),
            ImageUnderstandingEnricher(classifier: StubImageClassifier(labels: [ImageLabel("screenshot", 0.9)])),
            ImageTextEnricher(recognizer: StubRecognizer()),
        ], cache: cache)
        let item = makeItem("/a/x.png", kind: .images, subkind: "PNG", isUnclear: true)
        let enriched = await enrich([item], with: useCase)
        #expect(enriched.count == 1)
        #expect(enriched[0].kind == .screenshots)
        #expect(enriched[0].source == .vision)
        #expect(enriched[0].detail == "1000 × 700")
        #expect(!enriched[0].isUnclear)
        let stored = cache.records.withLock { $0["/a/x.png"] }
        #expect(stored?.text == .replace("Sign in to continue"))
        #expect(stored?.stages == [.imageMetadata, .imageUnderstanding, .imageText])
    }

    @Test func metadataSettlesItBeforeAnyModelIsAsked() async {
        let useCase = EnrichLibrary(enrichers: [
            ImageMetadataEnricher(inspector: StubImageInspector(facts: ImageFacts(width: 1179, height: 2556))),
            ImageUnderstandingEnricher(classifier: StubImageClassifier(labels: [ImageLabel("illustrations", 0.99)])),
        ], cache: MemoryCache())
        let enriched = await enrich([makeItem("/a/x.png", kind: .images, isUnclear: true)], with: useCase)
        #expect(enriched[0].kind == .screenshots)
        #expect(enriched[0].source == .metadata)
    }

    @Test func documentsGetTheirTextAndThenACategory() async {
        let cache = MemoryCache()
        let useCase = EnrichLibrary(enrichers: [
            TextContentEnricher(extractor: StubExtractor()),
            DocumentUnderstandingEnricher(model: StubLanguageModel()),
        ], cache: cache)
        let enriched = await enrich([makeItem("/a/scan0042.pdf", kind: .pdfs, subkind: "PDF")], with: useCase)
        #expect(enriched[0].subkind == "Invoices & receipts")
        #expect(enriched[0].source == .languageModel)
    }

    @Test func settingsAndAvailabilityDecideWhichStepsRun() async {
        let cache = MemoryCache()
        let useCase = EnrichLibrary(enrichers: [
            TextContentEnricher(extractor: StubExtractor()),
            DocumentUnderstandingEnricher(model: StubLanguageModel()),
        ], cache: cache)
        var withoutModels = settings
        withoutModels.usesOnDeviceModels = false
        let item = makeItem("/a/scan0042.pdf", kind: .pdfs, subkind: "PDF")
        let enriched = await enrich([item], with: useCase, settings: withoutModels)
        #expect(enriched[0].subkind == "PDF")
        // Done for those settings, but pending again once models are allowed.
        let cached = cache.loadAll()["/a/scan0042.pdf"]
        #expect(!useCase.needsEnrichment(item, cached: cached, settings: withoutModels))
        #expect(useCase.needsEnrichment(item, cached: cached, settings: settings))

        let unavailable = EnrichLibrary(enrichers: [DocumentUnderstandingEnricher(model: StubLanguageModel(isAvailable: false))],
                                        cache: cache)
        #expect(!unavailable.needsEnrichment(item, cached: nil, settings: settings))
    }

    @Test func nothingToDoForFilesNoStepIsAbout() {
        let useCase = EnrichLibrary(enrichers: [TextContentEnricher(extractor: StubExtractor())], cache: MemoryCache())
        #expect(!useCase.needsEnrichment(makeItem("/a/a.zip", kind: .archives), cached: nil, settings: settings))
    }

    @Test func scanAppliesWhatWasLearnedWhileTheFileIsUnchanged() async {
        let cache = MemoryCache()
        let enrichLibrary = EnrichLibrary(enrichers: [
            ImageMetadataEnricher(inspector: StubImageInspector(facts: ImageFacts(width: 1179, height: 2556))),
        ], cache: cache)
        let modified = Date(timeIntervalSince1970: 1_000)
        func scan(size: Int64) -> LibraryScan {
            let files = [
                FileFacts(path: "/a/x.png", size: size, modified: modified),
                FileFacts(path: "/a/app/main.swift", size: 1, inProject: true),
                FileFacts(path: "/a/app/logo.png", size: 1, inProject: true),
            ]
            return ScanLibrary(scanner: StubScanner(files: files), classifier: RuleBasedClassifier.standard(musicFolder: "/m"),
                               cache: cache, planner: enrichLibrary, home: "/Users/me").execute(settings)
        }
        let first = scan(size: 10)
        // Source files inside a project aren't items; its pictures are.
        #expect(first.items.map(\.name) == ["x.png", "logo.png"])
        #expect(first.pending.map(\.item.name).sorted() == ["logo.png", "x.png"])
        _ = await enrich(first.pending.map(\.item), with: enrichLibrary)

        let second = scan(size: 10)
        #expect(second.items[0].kind == .screenshots)
        #expect(second.items[0].detail == "1179 × 2556")
        #expect(second.pending.isEmpty)

        // A changed file starts over from the rules.
        let third = scan(size: 11)
        #expect(third.items[0].kind == .images)
        #expect(third.pending.map(\.item.name) == ["x.png"])
    }
}

// MARK: - Project artwork

private struct StubArtworkFinder: ProjectArtworkFinding {
    func artworkPath(forProjectAt path: String) -> String? { path + "/App/Assets.xcassets/AppIcon.appiconset/icon.png" }
}

@Suite struct ProjectArtworkTests {
    @Test func placesThatSayThisIsTheIcon() {
        // An Xcode app icon beats an Android launcher icon, which beats what web projects ship.
        let appIcon = ProjectArtworkRules.score(fileName: "icon_512x512@2x.png", folderName: "AppIcon.appiconset")
        let otherIconSet = ProjectArtworkRules.score(fileName: "icon.png", folderName: "Widget.appiconset")
        let launcher = ProjectArtworkRules.score(fileName: "ic_launcher.webp", folderName: "mipmap-xxxhdpi")
        let lowDensity = ProjectArtworkRules.score(fileName: "ic_launcher.png", folderName: "mipmap-mdpi")
        let touchIcon = ProjectArtworkRules.score(fileName: "apple-touch-icon.png", folderName: "public")
        let favicon = ProjectArtworkRules.score(fileName: "favicon.ico", folderName: "public")
        let scores = [appIcon, otherIconSet, launcher, lowDensity, touchIcon, favicon].compactMap { $0 }
        #expect(scores.count == 6)
        #expect(scores == scores.sorted(by: >))
        #expect(Set(scores).count == 6)
    }

    @Test func placesThatSayNothing() {
        #expect(ProjectArtworkRules.score(fileName: "Contents.json", folderName: "AppIcon.appiconset") == nil)
        // Adaptive icons are XML: nothing to show.
        #expect(ProjectArtworkRules.score(fileName: "ic_launcher.xml", folderName: "mipmap-anydpi-v26") == nil)
        #expect(ProjectArtworkRules.score(fileName: "ic_launcher_background.png", folderName: "mipmap-xxxhdpi") == nil)
        // A generic name only counts where a project's own assets live, or at its root.
        #expect(ProjectArtworkRules.score(fileName: "icon.png", folderName: "screenshots") == nil)
        #expect(ProjectArtworkRules.score(fileName: "icon.png", folderName: "") != nil)
        #expect(ProjectArtworkRules.score(fileName: "logo.svg", folderName: "assets") != nil)
        #expect(ProjectArtworkRules.score(fileName: "photo.png", folderName: "public") == nil)
    }

    @Test func androidIconsFromBestToLast() {
        // The store's 512-pixel icon, then the flat launcher icon, then an adaptive icon's foreground alone.
        let store = ProjectArtworkRules.score(fileName: "ic_launcher-playstore.png", folderName: "main")
        let launcher = ProjectArtworkRules.score(fileName: "ic_launcher.png", folderName: "mipmap-xxxhdpi")
        let foreground = ProjectArtworkRules.score(fileName: "ic_launcher_foreground.webp", folderName: "mipmap-xxxhdpi")
        let scores = [store, launcher, foreground].compactMap { $0 }
        #expect(scores.count == 3)
        #expect(scores == scores.sorted(by: >))
        #expect(ProjectArtworkRules.score(fileName: "AppIcon.svg", folderName: "AppIcon.appiconset") != nil)
    }

    @Test func theBestCandidateNeverDependsOnTheOrderFound() {
        let small = ArtworkCandidate(path: "/p/App/Assets.xcassets/AppIcon.appiconset/16.png", score: 110, depth: 3, weight: 900)
        let large = ArtworkCandidate(path: "/p/App/Assets.xcassets/AppIcon.appiconset/1024.png", score: 110, depth: 3, weight: 400_000)
        let deeper = ArtworkCandidate(path: "/p/Extras/Watch/Assets.xcassets/AppIcon.appiconset/1024.png", score: 110, depth: 4, weight: 900_000)
        let favicon = ArtworkCandidate(path: "/p/public/favicon.ico", score: 63, depth: 1, weight: 5_000_000)
        for candidates in [[small, large, deeper, favicon], [favicon, deeper, large, small]] {
            #expect(ProjectArtworkRules.best(candidates) == large)
        }
        #expect(ProjectArtworkRules.best([]) == nil)
        #expect(ProjectArtworkRules.isArtworkContainer("Assets.xcassets"))
        #expect(!ProjectArtworkRules.isArtworkContainer("Vendor.framework"))
    }

    @Test func projectsGetTheirArtworkAndKeepItAcrossScans() async {
        let cache = MemoryCache()
        let enrichLibrary = EnrichLibrary(enrichers: [ProjectArtworkEnricher(finder: StubArtworkFinder())], cache: cache)
        let settings = LibrarySettings(folders: ["/code"])
        func scan() -> LibraryScan {
            let files = [
                FileFacts(path: "/code/app", size: 10, role: .project(type: "Xcode", fileCount: 3)),
                FileFacts(path: "/code/notes.txt", size: 1),
            ]
            return ScanLibrary(scanner: StubScanner(files: files), classifier: RuleBasedClassifier.standard(musicFolder: "/m"),
                               cache: cache, planner: enrichLibrary, home: "/Users/me").execute(settings)
        }
        let first = scan()
        #expect(first.pending.map(\.item.name) == ["app"])
        for await _ in enrichLibrary.run(first.pending, settings: settings) {}
        let second = scan()
        #expect(second.pending.isEmpty)
        #expect(second.items.first { $0.kind == .projects }?.artworkPath == "/code/app/App/Assets.xcassets/AppIcon.appiconset/icon.png")
        #expect(second.items.first { $0.kind == .notes }?.artworkPath == nil)
    }
}

// MARK: - Trash

private final class StubTrash: ItemTrashing {
    /// Paths it refuses to move.
    let locked: Set<String>
    let asked = Mutex<[String]>([])

    init(locked: Set<String> = []) {
        self.locked = locked
    }

    func moveToTrash(_ paths: [String]) async -> [TrashFailure] {
        asked.withLock { $0 += paths }
        return paths.filter { locked.contains($0) }.map { TrashFailure(path: $0, reason: "locked") }
    }
}

@Suite struct TrashItemsTests {
    @Test func trashedItemsLeaveTheLibraryAndFailuresStay() async {
        let items = [makeItem("/a/1.png", kind: .images), makeItem("/a/2.png", kind: .images), makeItem("/a/3.png", kind: .images)]
        let useCase = TrashItems(trash: StubTrash(locked: ["/a/2.png"]))
        let outcome = await useCase.execute(Array(items.prefix(2)))
        #expect(outcome.trashed == ["/a/1.png"])
        #expect(outcome.failures == [TrashFailure(path: "/a/2.png", reason: "locked")])
        #expect(useCase.remaining(of: items, after: outcome).map(\.name) == ["2.png", "3.png"])
    }

    @Test func aFolderTakesItsContentsAlong() async {
        let trash = StubTrash()
        let useCase = TrashItems(trash: trash)
        let project = makeItem("/code/app", kind: .projects)
        let inside = makeItem("/code/app/docs/logo.png", kind: .images, inProject: true)
        let sibling = makeItem("/code/app-notes.md", kind: .notes)
        // The picture is inside the project: asking for both moves the folder once.
        let outcome = await useCase.execute([inside, project])
        #expect(trash.asked.withLock { $0 } == ["/code/app"])
        #expect(useCase.remaining(of: [project, inside, sibling], after: outcome).map(\.name) == ["app-notes.md"])
    }

    @Test func nothingTrashedLeavesTheLibraryAlone() async {
        let items = [makeItem("/a/1.png", kind: .images)]
        let useCase = TrashItems(trash: StubTrash(locked: ["/a/1.png"]))
        let outcome = await useCase.execute(items)
        #expect(outcome.trashed.isEmpty)
        #expect(useCase.remaining(of: items, after: outcome) == items)
    }
}

// MARK: - Inspecting

@Suite struct InspectItemTests {
    private struct Listing: FolderListing {
        let folders: [String: [FolderEntry]]
        func entries(ofFolderAtPath path: String) -> [FolderEntry] { folders[path] ?? [] }
    }

    private struct Texts: IndexedTextReading {
        func indexedText(forPath path: String) -> String? { path.hasSuffix(".png") ? "  Sign in to Acme\nEmail address  " : nil }
    }

    @Test func aProjectIsOutlinedACoupleOfLevelsDeep() {
        let listing = Listing(folders: [
            "/code/app": [FolderEntry(name: "README.md", isFolder: false), FolderEntry(name: "src", isFolder: true),
                          FolderEntry(name: ".git", isFolder: true), FolderEntry(name: "node_modules", isFolder: true),
                          FolderEntry(name: "App.xcodeproj", isFolder: true), FolderEntry(name: "a.txt", isFolder: false)],
            "/code/app/src": [FolderEntry(name: "main.swift", isFolder: false), FolderEntry(name: "views", isFolder: true)],
            "/code/app/src/views": [FolderEntry(name: "deep.swift", isFolder: false)],
            "/code/app/node_modules": [FolderEntry(name: "left-pad", isFolder: true)],
        ])
        let inspection = InspectItem(listing: listing, texts: Texts(), entriesPerFolder: 4)
            .execute(makeItem("/code/app", kind: .projects))
        // Folders first, then files by name; hidden ones gone; one entry over the limit.
        #expect(inspection.outline.map(\.name) == ["App.xcodeproj", "node_modules", "src", "a.txt"])
        #expect(inspection.omitted == 1)
        // Two levels: src is opened, what's under its folders isn't, and neither are dependencies or packages.
        let source = inspection.outline[2]
        #expect(source.children.map(\.name) == ["views", "main.swift"])
        #expect(source.children[0].children.isEmpty)
        #expect(inspection.outline[0].children.isEmpty)
        #expect(inspection.outline[1].children.isEmpty)
        #expect(inspection.text == nil)
    }

    @Test func aFileShowsTheStartOfItsText() {
        let inspect = InspectItem(listing: Listing(folders: [:]), texts: Texts(), excerptLength: 10)
        #expect(inspect.execute(makeItem("/a/login.png", kind: .screenshots)) == ItemInspection(text: "Sign in to"))
        #expect(inspect.execute(makeItem("/a/song.mp3", kind: .music)) == ItemInspection())
    }
}

// MARK: - Folder sizes

@Suite struct FolderSizeTests {
    private struct Sizer: FolderSizing {
        func sizeOfFolder(atPath path: String) -> Int64? { path.hasSuffix(".txt") ? nil : 5_000_000 }
    }

    @Test func foldersAreMeasuredAndTheSizeIsKept() async {
        let cache = MemoryCache()
        let enrichLibrary = EnrichLibrary(enrichers: [FolderSizeEnricher(sizer: Sizer())], cache: cache)
        let settings = LibrarySettings(folders: ["/code"])
        let files = [
            FileFacts(path: "/code/app", size: 1_000, role: .project(type: "Node", fileCount: 3)),
            FileFacts(path: "/Applications/Notes.app", role: .application(version: "1.0")),
            FileFacts(path: "/code/report.pages", role: .package),
            FileFacts(path: "/code/empty.txt", size: 0),
            FileFacts(path: "/code/photo.jpg", size: 2_000_000),
        ]
        let scanLibrary = ScanLibrary(scanner: StubScanner(files: files), classifier: RuleBasedClassifier.standard(musicFolder: "/m"),
                                      cache: cache, planner: enrichLibrary, home: "/Users/me")
        let first = scanLibrary.execute(settings)
        // A file with a size of its own has nothing to measure.
        #expect(Set(first.pending.map(\.item.name)) == ["app", "Notes.app", "report.pages", "empty.txt"])
        for await _ in enrichLibrary.run(first.pending, settings: settings) {}

        let items = scanLibrary.execute(settings).items
        func item(_ name: String) -> FileItem? { items.first { $0.name == name } }
        // A project's own files are the least it weighs; measured, it counts everything in its folder.
        #expect(item("app")?.size == 1_000)
        #expect(item("app")?.sizeOnDisk == 5_000_000)
        #expect(item("Notes.app")?.sizeOnDisk == 5_000_000)
        #expect(item("empty.txt")?.sizeOnDisk == 0)
        #expect(item("photo.jpg")?.sizeOnDisk == 2_000_000)

        // Sorting by size and the summary go by what things weigh on disk.
        let bySize = ArrangeItems().execute(items, request: BrowseRequest(kind: nil, terms: ["p"], arrangement: .size))
        #expect(bySize.sections.flatMap(\.items).first?.sizeOnDisk == 5_000_000)
        #expect(SummarizeLibrary().execute(items).kinds[.projects]?.size == 5_000_000)
    }
}

// MARK: - Project platform

@Suite struct ProjectPlatformTests {
    private func profile(root: Set<String> = [], manifests: [String: String] = [:], existing: Set<String> = [],
                         xcode: String? = nil) -> ProjectProfile {
        ProjectPlatformRules.profile(for: ProjectFacts(rootEntries: root, manifests: manifests, existing: existing, xcodeProject: xcode))
    }

    private func platform(root: Set<String> = [], manifests: [String: String] = [:], existing: Set<String> = [],
                          xcode: String? = nil) -> ProjectPlatform {
        profile(root: root, manifests: manifests, existing: existing, xcode: xcode).platform
    }

    private func package(_ dependencies: String, dev: String = "") -> [String: String] {
        ["package.json": "{ \"dependencies\": { \(dependencies) }, \"devDependencies\": { \(dev) } }"]
    }

    @Test func xcodeProjectsAreForDevicesOrForTheMac() {
        #expect(platform(xcode: "SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 18.0;") == .iOS)
        #expect(platform(xcode: "SDKROOT = macosx; MACOSX_DEPLOYMENT_TARGET = 26.0;") == .desktop)
        // An app for both is a phone app first.
        #expect(platform(xcode: "IPHONEOS_DEPLOYMENT_TARGET = 18.0; MACOSX_DEPLOYMENT_TARGET = 15.0;") == .iOS)
        #expect(platform(xcode: "WATCHOS_DEPLOYMENT_TARGET = 11.0;") == .iOS)
        #expect(platform(root: ["App.xcworkspace"]) == .iOS)
    }

    @Test func gradleProjectsAreAndroidAppsServersOrLibraries() {
        #expect(platform(manifests: ["build.gradle": "plugins { id 'com.android.application' version '8.5' apply false }"]) == .android)
        #expect(platform(manifests: ["build.gradle.kts": "plugins { alias(libs.plugins.android.application) apply false }"]) == .android)
        #expect(platform(manifests: ["build.gradle.kts": "plugins { java }"], existing: ["app/src/main/AndroidManifest.xml"]) == .android)
        #expect(platform(manifests: ["build.gradle": "implementation 'org.springframework.boot:spring-boot-starter-web'"]) == .server)
        #expect(platform(manifests: ["build.gradle.kts": "plugins { `java-library` }"]) == .library)
    }

    @Test func nodeProjectsGoByWhatTheyDependOn() {
        #expect(platform(manifests: package("\"react\": \"19\", \"react-dom\": \"19\"")) == .web)
        #expect(platform(manifests: package("", dev: "\"vite\": \"7\"")) == .web)
        #expect(platform(manifests: package("\"express\": \"5\"")) == .server)
        // A site that brings its server along is still a site.
        #expect(platform(manifests: package("\"express\": \"5\", \"react\": \"19\"")) == .web)
        #expect(platform(manifests: package("\"react-native\": \"0.80\", \"react\": \"19\"")) == .mobile)
        #expect(platform(manifests: package("\"electron\": \"38\", \"react\": \"19\"")) == .desktop)
        #expect(platform(manifests: package("\"left-pad\": \"1\"")) == .library)
        #expect(platform(manifests: package("\"left-pad\": \"1\""), existing: ["index.html"]) == .web)
        #expect(platform(manifests: ["package.json": "not json"]) == .library)
    }

    @Test func flutterProjects() {
        let flutter = ["pubspec.yaml": "dependencies:\n  flutter:\n    sdk: flutter\n"]
        #expect(platform(manifests: flutter, existing: ["android", "ios"]) == .mobile)
        #expect(platform(manifests: flutter, existing: ["macos"]) == .desktop)
        #expect(platform(manifests: ["pubspec.yaml": "name: parser\n"]) == .library)
    }

    @Test func theOtherTools() {
        #expect(platform(manifests: ["requirements.txt": "Django==5.1\n"]) == .server)
        #expect(platform(root: ["manage.py"], existing: ["manage.py"]) == .server)
        #expect(platform(manifests: ["pyproject.toml": "dependencies = [\"pandas\"]"]) == .library)
        #expect(platform(manifests: ["pyproject.toml": "dependencies = [\"pygame\"]"]) == .game)
        #expect(platform(manifests: ["Gemfile": "gem \"rails\""]) == .server)
        #expect(platform(manifests: ["Gemfile": "gem \"jekyll\""]) == .web)
        #expect(platform(manifests: ["Cargo.toml": "axum = \"0.8\""]) == .server)
        #expect(platform(manifests: ["Cargo.toml": "tauri = \"2\""]) == .desktop)
        #expect(platform(manifests: ["go.mod": "require github.com/gin-gonic/gin v1.10"]) == .server)
        #expect(platform(manifests: ["go.mod": "module example.com/tool"]) == .library)
        #expect(platform(manifests: ["composer.json": "{}"]) == .server)
        #expect(platform(manifests: ["Package.swift": ".package(url: \"https://github.com/vapor/vapor.git\", from: \"4.0.0\")"]) == .server)
        #expect(platform(manifests: ["Package.swift": "let package = Package(name: \"Core\")"]) == .library)
        #expect(platform(manifests: ["pom.xml": "<artifactId>spring-boot-starter-web</artifactId>"]) == .server)
    }

    @Test func appsAndLibrariesAreToldApart() {
        // Android: which plugin the build applies.
        let androidLibrary = profile(manifests: ["build.gradle.kts": "plugins { id(\"com.android.library\") }"])
        #expect(androidLibrary == ProjectProfile(platform: .android, role: .library))
        #expect(androidLibrary.subkind == "Android libraries")
        #expect(profile(manifests: ["build.gradle": "id 'com.android.application' apply false\nid 'com.android.library' apply false"]).role == .app)
        // The module can be a folder of any name; an app module anywhere makes it an app.
        #expect(profile(manifests: ["build.gradle.kts": "plugins {}", "sdk/build.gradle.kts": "id(\"com.android.library\")"]).subkind == "Android libraries")
        #expect(profile(manifests: ["sdk/build.gradle": "id 'com.android.library'", "sample/build.gradle": "id 'com.android.application'"]).subkind == "Android")
        // Xcode: what the targets build.
        let framework = "SDKROOT = iphoneos; productType = \"com.apple.product-type.framework\";"
        #expect(profile(xcode: framework).subkind == "iOS libraries")
        #expect(profile(xcode: framework + " productType = \"com.apple.product-type.application\";").subkind == "iOS")
        // Swift packages: the platforms they declare, and whether they build a program.
        #expect(profile(manifests: ["Package.swift": "platforms: [.iOS(.v17)], targets: [.target(name: \"Kit\")]"]).subkind == "iOS libraries")
        #expect(profile(manifests: ["Package.swift": "platforms: [.macOS(.v26)], targets: [.target(name: \"Core\")]"]).subkind == "Desktop libraries")
        #expect(profile(manifests: ["Package.swift": "platforms: [.macOS(.v14)], targets: [.executableTarget(name: \"tool\")]"]).subkind == "Desktop")
        // npm: a package others install says what it exports; an app is private.
        let component = "{ \"name\": \"buttons\", \"exports\": \"./dist/index.js\", \"peerDependencies\": { \"react\": \"19\" } }"
        #expect(profile(manifests: ["package.json": component]).subkind == "Web libraries")
        let site = "{ \"private\": true, \"main\": \"index.js\", \"dependencies\": { \"react\": \"19\" } }"
        #expect(profile(manifests: ["package.json": site]).subkind == "Web")
        let middleware = "{ \"name\": \"auth\", \"types\": \"index.d.ts\", \"peerDependencies\": { \"express\": \"5\" } }"
        #expect(profile(manifests: ["package.json": middleware]).subkind == "Server libraries")
        // Flutter plugins, Rust crates and Go modules without a program.
        #expect(profile(manifests: ["pubspec.yaml": "flutter:\n  plugin:\n    platforms:\n"], existing: ["android", "ios"]).subkind == "Mobile libraries")
        #expect(profile(manifests: ["Cargo.toml": "axum = \"0.8\""], existing: ["src/lib.rs"]).subkind == "Server libraries")
        #expect(profile(manifests: ["Cargo.toml": "axum = \"0.8\""], existing: ["src/lib.rs", "src/main.rs"]).subkind == "Server")
        #expect(profile(manifests: ["go.mod": "require google.golang.org/grpc v1.70"]).subkind == "Server libraries")
        #expect(profile(manifests: ["go.mod": "require google.golang.org/grpc v1.70"], existing: ["cmd"]).subkind == "Server")
    }

    @Test func aSubkindReadsBackAsItsProfile() {
        for platform in ProjectPlatform.allCases {
            for role in [ProjectRole.app, .library] {
                let profile = ProjectProfile(platform: platform, role: role)
                #expect(ProjectProfile(subkind: profile.subkind) == profile)
            }
        }
        // Where libraries have no place of their own, there's only the platform.
        #expect(ProjectProfile(platform: .game, role: .library).subkind == "Games")
        #expect(ProjectProfile(subkind: "PNG") == nil)
    }

    @Test func gamesPlainSitesAndTheRest() {
        #expect(platform(root: ["project.godot", "package.json"], manifests: package("\"react\": \"19\"")) == .game)
        #expect(platform(existing: ["ProjectSettings/ProjectVersion.txt"]) == .game)
        #expect(platform(root: [".git", "index.html"], existing: ["index.html"]) == .web)
        #expect(platform(root: [".git", "CMakeLists.txt"]) == .library)
        #expect(platform(root: [".git", "notes.txt"]) == .other)
        // Apps kept one folder down, each in its platform's folder.
        #expect(platform(root: [".git", "ios", "README.md"], existing: ["ios"]) == .iOS)
        #expect(platform(root: [".git", "ios", "android"], existing: ["ios", "android"]) == .mobile)
        // Writing and nothing but writing.
        #expect(platform(root: [".git", "README.md", "specs", "research"]) == .docs)
        #expect(platform(root: [".git", "README.md", "deploy.sh"]) == .other)
    }

    @Test func readingAProjectSettlesWhereItGoes() async {
        struct Inspector: ProjectInspecting {
            func facts(forProjectAt path: String) -> ProjectFacts { ProjectFacts(xcodeProject: "SDKROOT = macosx;") }
            func readme(forProjectAt path: String) -> String? { nil }
        }
        let cache = MemoryCache()
        let enrichLibrary = EnrichLibrary(enrichers: [ProjectPlatformEnricher(inspector: Inspector())], cache: cache)
        let settings = LibrarySettings(folders: ["/code"])
        let files = [FileFacts(path: "/code/notes.txt", size: 1, modified: Date()),
                     FileFacts(path: "/code/clock", size: 10, role: .project(type: "Xcode", fileCount: 12))]
        let scanLibrary = ScanLibrary(scanner: StubScanner(files: files), classifier: RuleBasedClassifier.standard(musicFolder: "/m"),
                                      cache: cache, planner: enrichLibrary, home: "/Users/me")
        let first = scanLibrary.execute(settings)
        let project = first.items.first { $0.kind == .projects }
        #expect(project?.subkind == "iOS")
        #expect(project?.detail == "Xcode · 12 files")
        for await _ in enrichLibrary.run(first.pending, settings: settings) {}
        #expect(scanLibrary.execute(settings).items.first { $0.kind == .projects }?.subkind == "Desktop")
    }
}

@Suite struct DeclaredIconTests {
    @Test func aPageNamesItsIcons() {
        let html = """
            <html><head>
            <link rel="stylesheet" href="/style.css">
            <link rel="icon" type="image/png" href="/favicon-32.png?v=2">
            <LINK REL='apple-touch-icon' HREF='icons/touch.png'>
            <link rel="icon" href="https://example.com/remote.png">
            </head></html>
            """
        let icons = ProjectArtworkRules.declaredIcons(fileName: "index.html", text: html)
        #expect(icons.map(\.reference) == [.link("/favicon-32.png"), .link("icons/touch.png")])
        // The touch icon is the bigger of the two.
        #expect(icons[1].score > icons[0].score)
        #expect(ProjectArtworkRules.declaresIcons(fileName: "Index.html"))
        #expect(!ProjectArtworkRules.declaresIcons(fileName: "about.html"))
    }

    @Test func aPageMayCarryItsIconInside() {
        let html = #"<link rel="icon" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg'%3E%3Ccircle r='7'/%3E%3C/svg%3E" />"#
        let icons = ProjectArtworkRules.declaredIcons(fileName: "index.html", text: html)
        #expect(icons.map(\.reference) == [.inline(data: Data("<svg xmlns='http://www.w3.org/2000/svg'><circle r='7'/></svg>".utf8), fileExtension: "svg")])
        #expect(ProjectArtworkRules.reference(for: "data:image/png;base64,aGVsbG8=") == .inline(data: Data("hello".utf8), fileExtension: "png"))
        #expect(ProjectArtworkRules.reference(for: "data:text/html,<b>no</b>") == nil)
    }

    @Test func aWebAppManifestNamesItsBiggestIcon() {
        let manifest = """
            { "name": "Shop", "icons": [
                { "src": "/icon-192.png", "sizes": "192x192", "type": "image/png" },
                { "src": "/icon-512.png", "sizes": "512x512", "type": "image/png" } ] }
            """
        let icons = ProjectArtworkRules.declaredIcons(fileName: "manifest.webmanifest", text: manifest)
        #expect(icons.map(\.reference) == [.link("/icon-512.png")])
        // Named by a manifest counts for more than named by a page, less than a native app's own icon.
        let page = ProjectArtworkRules.declaredIcons(fileName: "index.html", text: #"<link rel="icon" href="a.png">"#)
        let native = ProjectArtworkRules.score(fileName: "ic_launcher.png", folderName: "mipmap-mdpi")
        #expect(icons[0].score > page[0].score)
        #expect(native.map { $0 > icons[0].score } == true)
        #expect(ProjectArtworkRules.declaredIcons(fileName: "manifest.json", text: "{}").isEmpty)
    }
}

// MARK: - Descriptions

private final class StubDescriber: ItemDescribing {
    let isAvailable: Bool
    let asked = Mutex<[DescriptionSource]>([])
    /// The system is holding the model back.
    let isLimited = Mutex(false)

    init(isAvailable: Bool = true) {
        self.isAvailable = isAvailable
    }

    func describe(_ source: DescriptionSource, kind: Kind) async throws -> String? {
        if isLimited.withLock({ $0 }) { throw ModelUnavailable() }
        asked.withLock { $0.append(source) }
        switch source {
        case .image: return "\"Boarding pass for a flight from Berlin to Lisbon.\""
        case .text(let text): return text.contains("Total due") ? "Invoice from Acme Bicycles, 1,240 EUR" : nil
        }
    }
}

private struct StoredTexts: IndexedTextReading {
    var texts: [String: String] = [:]
    func indexedText(forPath path: String) -> String? { texts[path] }
}

private final class CountingRecognizer: TextRecognizing {
    let calls = Mutex(0)
    func recognizeText(inImageAt path: String) -> String? {
        calls.withLock { $0 += 1 }
        return "Gate B12"
    }
}

@Suite struct DescriptionTests {
    private let settings = LibrarySettings(folders: ["/a"])

    private func run(_ useCase: EnrichLibrary, _ pending: [PendingItem], settings: LibrarySettings? = nil) async -> [FileItem] {
        var result: [FileItem] = []
        for await batch in useCase.run(pending, settings: settings ?? self.settings) { result += batch.items }
        return result
    }

    @Test func picturesAreDescribedFromThePictureAndDocumentsFromTheirText() async {
        let describer = StubDescriber()
        let useCase = EnrichLibrary(enrichers: [
            TextContentEnricher(extractor: StubExtractor()),
            DescriptionEnricher(describer: describer, texts: StoredTexts()),
        ], cache: MemoryCache())
        let items = await run(useCase, [
            PendingItem(item: makeItem("/a/12-34-56.png", kind: .screenshots)),
            PendingItem(item: makeItem("/a/scan0042.pdf", kind: .pdfs)),
        ])
        func summary(_ name: String) -> String? { items.first { $0.name == name }?.summary }
        // Cleaned up: one line, no quotes, no final period.
        #expect(summary("12-34-56.png") == "Boarding pass for a flight from Berlin to Lisbon")
        #expect(summary("scan0042.pdf") == "Invoice from Acme Bicycles, 1,240 EUR")
        #expect(describer.asked.withLock { $0 }.contains(.image(path: "/a/12-34-56.png")))
    }

    @Test func whatIsNotWorthAskingAbout() {
        let enricher = DescriptionEnricher(describer: StubDescriber(), texts: StoredTexts())
        #expect(enricher.applies(to: makeItem("/a/x.png", kind: .images, subkind: "PNG")))
        #expect(!enricher.applies(to: makeItem("/a/star.png", kind: .images, subkind: "Icons")))
        #expect(!enricher.applies(to: makeItem("/a/logo.svg", kind: .images, subkind: "Vector")))
        #expect(!enricher.applies(to: makeItem("/p/docs/logo.png", kind: .images, subkind: "PNG", inProject: true)))
        #expect(!enricher.applies(to: makeItem("/a/song.mp3", kind: .music)))
        #expect(!enricher.applies(to: makeItem("/a/main.swift", kind: .code)))
    }

    @Test func aStepAddedLaterDoesNotRepeatTheOnesAlreadyDone() async {
        let cache = MemoryCache()
        let recognizer = CountingRecognizer()
        let describer = StubDescriber()
        let item = makeItem("/a/12-34-56.png", kind: .screenshots)
        // First the app only read text in pictures…
        let before = EnrichLibrary(enrichers: [ImageTextEnricher(recognizer: recognizer)], cache: cache)
        _ = await run(before, [PendingItem(item: item)])
        #expect(recognizer.calls.withLock { $0 } == 1)
        #expect(cache.records.withLock { $0[item.path]?.text } == .replace("Gate B12"))

        // …then it learned to describe them: only that runs, and the text read before is kept.
        let after = EnrichLibrary(enrichers: [
            ImageTextEnricher(recognizer: recognizer),
            DescriptionEnricher(describer: describer, texts: StoredTexts()),
        ], cache: cache)
        let cached = cache.loadAll()[item.path]
        #expect(after.needsEnrichment(item, cached: cached, settings: settings))
        let described = await run(after, [PendingItem(item: item, done: cached?.stages ?? [])])
        #expect(recognizer.calls.withLock { $0 } == 1)
        #expect(described.first?.summary != nil)
        let record = cache.records.withLock { $0[item.path] }
        #expect(record?.text == .keep)
        #expect(record?.stages == [.imageText, .description])
        #expect(!after.needsEnrichment(item, cached: cache.loadAll()[item.path], settings: settings))
    }

    @Test func aDocumentReadInAnEarlierRoundIsDescribedFromItsStoredText() async {
        let describer = StubDescriber()
        let texts = StoredTexts(texts: ["/a/scan0042.pdf": "Invoice 42\nTotal due: 10"])
        let useCase = EnrichLibrary(enrichers: [
            TextContentEnricher(extractor: StubExtractor()),
            DescriptionEnricher(describer: describer, texts: texts),
        ], cache: MemoryCache())
        let items = await run(useCase, [PendingItem(item: makeItem("/a/scan0042.pdf", kind: .pdfs), done: .text)])
        #expect(items.first?.summary == "Invoice from Acme Bicycles, 1,240 EUR")
        // Nothing to read, nothing to ask: the model isn't given a name to guess from.
        let empty = await run(useCase, [PendingItem(item: makeItem("/a/empty.docx", kind: .documents), done: .text)])
        #expect(empty.first?.summary == nil)
    }

    @Test func turnedOffInSettingsOrWithoutAModel() {
        let item = makeItem("/a/12-34-56.png", kind: .screenshots)
        let useCase = EnrichLibrary(enrichers: [DescriptionEnricher(describer: StubDescriber(), texts: StoredTexts())], cache: MemoryCache())
        #expect(useCase.needsEnrichment(item, cached: nil, settings: settings))
        var off = settings
        off.describesItems = false
        #expect(!useCase.needsEnrichment(item, cached: nil, settings: off))
        var noModels = settings
        noModels.usesOnDeviceModels = false
        #expect(!useCase.needsEnrichment(item, cached: nil, settings: noModels))
        let unavailable = EnrichLibrary(enrichers: [DescriptionEnricher(describer: StubDescriber(isAvailable: false), texts: StoredTexts())],
                                        cache: MemoryCache())
        #expect(!unavailable.needsEnrichment(item, cached: nil, settings: settings))
    }

    @Test func aModelThatCouldNotBeAskedIsAskedAgainLater() async {
        let cache = MemoryCache()
        let describer = StubDescriber()
        let recognizer = CountingRecognizer()
        let useCase = EnrichLibrary(enrichers: [
            ImageTextEnricher(recognizer: recognizer),
            DescriptionEnricher(describer: describer, texts: StoredTexts()),
        ], cache: cache)
        let item = makeItem("/a/12-34-56.png", kind: .screenshots)

        // The system holds the model back (the app is in the background): the rest still gets done.
        describer.isLimited.withLock { $0 = true }
        var postponed = 0
        for await batch in useCase.run([PendingItem(item: item)], settings: settings) { postponed = batch.postponed }
        #expect(postponed == 1)
        let stored = cache.loadAll()[item.path]
        #expect(stored?.stages == [.imageText])
        #expect(stored?.summary == nil)
        #expect(useCase.needsEnrichment(item, cached: stored, settings: settings))

        // Later it answers: only the description is done, and it's done for good.
        describer.isLimited.withLock { $0 = false }
        let items = await run(useCase, [PendingItem(item: item, done: stored?.stages ?? [])])
        #expect(items.first?.summary == "Boarding pass for a flight from Berlin to Lisbon")
        #expect(recognizer.calls.withLock { $0 } == 1)
        #expect(!useCase.needsEnrichment(item, cached: cache.loadAll()[item.path], settings: settings))
    }

    @Test func whatIsKeptOfAModelsLine() {
        #expect(DescriptionPolicy.cleaned("  “Login page for Acme.”  ") == "Login page for Acme")
        #expect(DescriptionPolicy.cleaned("First line\nSecond line") == "First line")
        #expect(DescriptionPolicy.cleaned("I'm sorry, I can't help with that.") == nil)
        #expect(DescriptionPolicy.cleaned("   ") == nil)
        #expect(DescriptionPolicy.cleaned(String(repeating: "word ", count: 60))?.count == 140)
    }

    @Test func aProjectIsDescribedByItsOwnReadme() async {
        let readme = """
            # Pocket Notes

            [![CI](https://example.com/badge.svg)](https://example.com/ci)
            <img src="docs/screenshot.png">

            A **small** notes app for [iPhone](https://example.com) that syncs
            with `iCloud`. It also does other things.

            ## Install
            """
        #expect(ProjectReadmeRules.summary(fromReadme: readme) == "A small notes app for iPhone that syncs with iCloud")
        #expect(ProjectReadmeRules.summary(fromReadme: "# Only a title\n\n```\nnpm install\n```\n") == nil)
        #expect(ProjectReadmeRules.summary(fromReadme: "Tools for the team") == "Tools for the team")

        struct Inspector: ProjectInspecting {
            func facts(forProjectAt path: String) -> ProjectFacts { ProjectFacts() }
            func readme(forProjectAt path: String) -> String? { "# App\n\nTracks orders for the shop.\n" }
        }
        let useCase = EnrichLibrary(enrichers: [ProjectSummaryEnricher(inspector: Inspector())], cache: MemoryCache())
        // Not a model's doing: it's there with models turned off.
        var noModels = settings
        noModels.usesOnDeviceModels = false
        let items = await run(useCase, [PendingItem(item: makeItem("/code/shop", kind: .projects))], settings: noModels)
        #expect(items.first?.summary == "Tracks orders for the shop")
    }

    @Test func settingsSavedBeforeDescriptionsExistedStillLoad() throws {
        let saved = #"{"folders":["/Users/me/Work"],"includesApplications":false,"includesProjectFiles":true,"readsTextInImages":false,"usesOnDeviceModels":true}"#
        let settings = try JSONDecoder().decode(LibrarySettings.self, from: Data(saved.utf8))
        #expect(settings.folders == ["/Users/me/Work"])
        #expect(!settings.includesApplications)
        #expect(settings.includesProjectFiles)
        #expect(!settings.readsTextInImages)
        #expect(settings.describesItems)
        #expect(try JSONDecoder().decode(LibrarySettings.self, from: JSONEncoder().encode(settings)) == settings)
    }
}
