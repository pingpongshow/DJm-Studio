import Foundation
import MarqueeAPI
import MarqueeKit
import Observation

/// A copy of a Marquee server's track list kept on this Mac (DJ-3), one per server and person:
/// the browser shows it at once instead of loading the whole library from the server each
/// time, and searches and sorts it here. It's kept up to date by asking the server for every
/// track's fingerprint and fetching only the tracks that are new or changed; once a day (and
/// from a server too old to give fingerprints, every time) the whole list is fetched again in
/// the background, which also brings each track's energy level among the library up to date.
@MainActor @Observable
final class ServerLibrary {
    /// Every track, in no particular order.
    private(set) var tracks: [DJTrack] = [] { didSet { index = Dictionary(tracks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }) } }
    /// There's a list to show: from this Mac, or fetched.
    private(set) var ready = false
    private(set) var syncing = false
    private(set) var lastSync: Date?
    /// The server can give fingerprints (Marquee 1.17 or later).
    private(set) var incremental = true

    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored private var index: [Int64: Int] = [:]
    @ObservationIgnored private var versions: [Int64: Int64] = [:]
    @ObservationIgnored private var lastFull: Date?
    @ObservationIgnored private var key: String?
    @ObservationIgnored private var syncTask: Task<Void, Never>?

    /// How often the list is checked against the server, and fetched whole.
    static let checkEvery: TimeInterval = 10 * 60
    static let fullEvery: TimeInterval = 24 * 60 * 60
    /// More changes than this and the whole list is fetched instead, a few pages at a time.
    static let fetchByIDUpTo = 3000

    private struct Saved: Codable {
        var format = 1
        var savedAt: Date
        var lastFull: Date?
        var tracks: [DJTrack]
        var ids: [Int64]
        var versions: [Int64]
    }

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "app.marquee.DJ/Server library", directoryHint: .isDirectory)
    }

    private func file(_ key: String) -> URL { Self.folder.appending(path: "\(key).json") }

    func track(_ id: Int64) -> DJTrack? { index[id].map { tracks[$0] } }

    /// Opens the copy for this server and person (from this Mac, if there is one), then
    /// brings it up to date.
    func open(server: String, user: Int64) async {
        let key = "\(server)-\(user)"
        guard key != self.key else { return }
        close()
        self.key = key
        let url = file(key)
        let saved: Saved? = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder.marquee.decode(Saved.self, from: data)
        }.value
        guard self.key == key else { return }
        if let saved, saved.format == 1 {
            tracks = saved.tracks
            versions = Dictionary(zip(saved.ids, saved.versions), uniquingKeysWith: { a, _ in a })
            lastFull = saved.lastFull
            lastSync = saved.savedAt
            ready = true
        }
        sync()
    }

    /// Forgets the list shown (signed out, or another server or person); what's on this Mac stays.
    func close() {
        syncTask?.cancel()
        syncTask = nil
        key = nil
        tracks = []
        versions = [:]
        lastFull = nil
        lastSync = nil
        ready = false
        syncing = false
        incremental = true
    }

    /// Checks the list against the server now and then (called every 30 seconds).
    func syncIfDue() {
        guard key != nil, !syncing else { return }
        // Until there's a list, a failed first fetch is tried again a minute later.
        let every = !ready ? 60 : incremental ? Self.checkEvery : 60 * 60
        if lastSync.map({ Date().timeIntervalSince($0) > every }) ?? true { sync() }
    }

    /// Brings the list up to date with the server, in the background.
    func sync() {
        guard let key, syncTask == nil else { return }
        syncing = true
        syncTask = Task { [weak self] in
            await self?.run(key)
            guard let self, self.key == key else { return }
            self.syncTask = nil
            self.syncing = false
        }
    }

    private func run(_ key: String) async {
        guard let app, app.serverReady else { return }
        let session = app.session
        do {
            let fullDue = !ready || lastFull.map { Date().timeIntervalSince($0) > Self.fullEvery } ?? true
            // Anything unexpected (an older server): the whole list instead.
            let fresh = (try? await session.djTrackVersions()) ?? nil
            guard self.key == key, !Task.isCancelled else { return }
            incremental = fresh != nil
            var changed = false
            let before = versions, fullBefore = lastFull
            if let v = fresh, !fullDue {
                let wanted = v.filter { versions[$0.key] != $0.value }.map(\.key)
                let gone = tracks.filter { v[$0.id] == nil }.map(\.id)
                if wanted.count > Self.fetchByIDUpTo {
                    changed = try await fetchAll(key, session)
                    lastFull = Date()
                } else if !wanted.isEmpty || !gone.isEmpty {
                    var got: [DJTrack] = []
                    for chunk in stride(from: 0, to: wanted.count, by: 400).map({ Array(wanted[$0..<min($0 + 400, wanted.count)]) }) {
                        var q = TrackQuery(limit: 500)
                        q.ids = chunk.map(String.init).joined(separator: ",")
                        got += try await session.djTracks(q).items
                        guard self.key == key, !Task.isCancelled else { return }
                    }
                    var all = tracks.filter { v[$0.id] != nil }
                    var at = Dictionary(all.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
                    for t in got {
                        if let i = at[t.id] { all[i] = t } else { at[t.id] = all.count; all.append(t) }
                    }
                    tracks = all
                    changed = true
                }
                // A track that didn't come (gone in between) is asked for again next time.
                versions = v.filter { track($0.key) != nil }
            } else {
                changed = try await fetchAll(key, session)
                guard self.key == key, !Task.isCancelled else { return }
                // Fingerprints taken before the list: a track changed in between comes again next
                // time, never missed.
                versions = (fresh ?? [:]).filter { track($0.key) != nil }
                lastFull = Date()
            }
            guard self.key == key, !Task.isCancelled else { return }
            ready = true
            lastSync = Date()
            if changed || versions != before || lastFull != fullBefore { save(key) }
            if changed { app.serverLibraryChanged() }
        } catch {
            // Tried again at the next check; the list on this Mac stays meanwhile.
            lastSync = Date()
        }
    }

    /// Fetches the whole list, a few large pages at a time (each costs the server a pass over
    /// the library). Whether anything differs from the list shown.
    private func fetchAll(_ key: String, _ session: AppSession) async throws -> Bool {
        var all: [DJTrack] = [], seen = Set<Int64>(), total = Int.max, page = 5000
        while all.count < total {
            let r = try await session.djTracks(TrackQuery(sort: .added, desc: false, limit: page, offset: all.count))
            guard self.key == key, !Task.isCancelled else { throw CancellationError() }
            if r.items.isEmpty { break }
            all += r.items.filter { seen.insert($0.id).inserted }
            total = r.total
            // A server before 1.16.1 sends at most 500 a page.
            if page > 500 && r.items.count < 500 && all.count < total { page = 500 }
        }
        let changed = all.count != tracks.count || all.contains { track($0.id) != $0 }
        tracks = all
        return changed
    }

    private func save(_ key: String) {
        let saved = Saved(savedAt: Date(), lastFull: lastFull, tracks: tracks, ids: Array(versions.keys), versions: Array(versions.values))
        let url = file(key), folder = Self.folder
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let data = try? JSONEncoder.marquee.encode(saved) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: Lists

    /// Tracks matching a query, as the server's /dj/tracks answers it.
    func list(_ q: TrackQuery) -> (items: [DJTrack], total: Int) {
        var pool: [DJTrack]
        if let ids = q.ids, !ids.isEmpty {
            pool = ids.split(separator: ",").compactMap { Int64($0).flatMap(track) }
        } else {
            pool = tracks
        }
        let text = q.q?.trimmingCharacters(in: .whitespaces) ?? ""
        let keys = Set((q.camelot ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() })
        let genre = q.genre?.trimmingCharacters(in: .whitespaces) ?? ""
        pool = pool.filter { t in
            if !text.isEmpty && ![t.title, t.artist, t.album].contains(where: { $0.localizedCaseInsensitiveContains(text) }) { return false }
            if let v = q.bpmMin, v > 0, (t.bpm ?? 0) < v { return false }
            if let v = q.bpmMax, v > 0, (t.bpm ?? .infinity) > v { return false }
            if !keys.isEmpty && !keys.contains(t.camelot ?? "") { return false }
            if let v = q.energyMin, v > 0, (t.energy ?? -1) < v { return false }
            if let v = q.energyMax, v > 0, (t.energy ?? 2) > v { return false }
            if !genre.isEmpty && !(t.genres ?? []).contains(where: { $0.caseInsensitiveCompare(genre) == .orderedSame }) { return false }
            if let a = q.analysed, a != (t.analysis == .ready) { return false }
            if let p = q.playable, p != t.playable { return false }
            return true
        }
        if q.ids == nil || q.sort != nil {
            let desc = q.desc ?? false
            func cmp<T: Comparable>(_ a: T?, _ b: T?) -> Bool? {
                switch (a, b) {
                case let (x?, y?): x == y ? nil : (desc ? x > y : x < y)
                case (_?, nil): true // unknown values last either way
                case (nil, _?): false
                default: nil
                }
            }
            func camelotOrder(_ c: String?) -> Int? {
                guard let c, let n = Int(c.dropLast()) else { return nil }
                return n * 2 + (c.hasSuffix("B") ? 1 : 0)
            }
            // Titles, artists and albums sort as the server sorts them: "The" and "A" aside.
            func sortable(_ s: String) -> String {
                let l = s.lowercased()
                for p in ["the ", "a ", "an "] where l.hasPrefix(p) { return String(l.dropFirst(p.count)) }
                return l
            }
            pool.sort { a, b in
                let r: Bool?
                switch q.sort ?? .title {
                case .title: r = cmp(sortable(a.title), sortable(b.title))
                case .artist: r = cmp(sortable(a.artist), sortable(b.artist))
                case .album: r = cmp(sortable(a.album), sortable(b.album))
                case .bpm: r = cmp(a.bpm, b.bpm)
                case .key: r = cmp(camelotOrder(a.camelot), camelotOrder(b.camelot))
                case .energy: r = cmp(a.energy, b.energy)
                case .duration: r = cmp(a.durationMs, b.durationMs)
                case .added: r = cmp(a.addedAt, b.addedAt) ?? cmp(a.id, b.id)
                }
                return r ?? (a.id < b.id)
            }
        }
        let total = pool.count
        let from = min(total, max(0, q.offset ?? 0))
        let to = q.limit.map { min(total, from + max(0, $0)) } ?? total
        return (Array(pool[from..<to]), total)
    }
}

extension JSONEncoder {
    /// Dates as the server writes them.
    static var marquee: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var marquee: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
