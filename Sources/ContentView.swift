import SwiftUI
import AVKit
import UIKit
import Security

@main
struct NOIRPanelApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = PanelStore()

    var body: some Scene {
        WindowGroup {
            ContentView(store: store)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .inactive || newPhase == .background {
                store.forceSaveNow()
            }
        }
    }

}

// MARK: - Models
enum MediaType: String, Codable, CaseIterable {
    case live = "بث مباشر"
    case vod = "أفلام"
    case series = "مسلسلات"

    var serverCode: String {
        switch self {
        case .live: return "live"
        case .vod: return "movie"
        case .series: return "series"
        }
    }

    static func fromServer(_ code: String) -> MediaType {
        switch code {
        case "movie": return .vod
        case "series": return .series
        default: return .live
        }
    }
}

enum StreamHealth: String, Codable {
    case unknown = "غير مفحوص"
    case checking = "جاري الفحص..."
    case online = "شغال"
    case offline = "طافي"
}

struct StreamServerOption: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String      // اسم السيرفر أو المعلق (مثلاً: 4K TorBox أو فهد العتيبي)
    var url: String
    var quality: String = ""
    var language: String = ""
}

struct SubtitleTrack: Codable, Equatable, Identifiable {
    var id = UUID()
    var lang: String
    var url: String
}

struct SeriesEpisode: Codable, Equatable, Identifiable {
    var id = UUID()
    var season: Int
    var episode: Int
    var title: String
    var overview: String = ""
    var thumbnail: String = ""
    var url: String
    var servers: [StreamServerOption] = []
    var subtitles: [SubtitleTrack] = []
}

struct ChannelItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var group: String
    var logo: String
    var backdrop: String = ""
    var url: String
    var type: MediaType = .live
    var health: StreamHealth = .unknown
    var pingMs: Int? = nil
    var plot: String = ""
    var cast: String = ""
    var rating: String = ""
    var year: String = ""
    var extraStreams: [StreamServerOption] = [] // للمعلقين الإضافيين في البث أو السيرفرات الإضافية للأفلام
    var subtitles: [SubtitleTrack] = []
    var episodes: [SeriesEpisode] = []
    var audioTrackNames: [String] = []
    var audioOnly: Bool = false

    private enum CodingKeys: String, CodingKey {
        case id, name, group, logo, backdrop, url, type, health, pingMs, plot, cast, rating, year
        case extraStreams, subtitles, episodes, audioTrackNames, audioOnly
    }

    init(
        id: UUID = UUID(), name: String, group: String, logo: String, backdrop: String = "",
        url: String, type: MediaType = .live, health: StreamHealth = .unknown, pingMs: Int? = nil,
        plot: String = "", cast: String = "", rating: String = "", year: String = "",
        extraStreams: [StreamServerOption] = [], subtitles: [SubtitleTrack] = [],
        episodes: [SeriesEpisode] = [], audioTrackNames: [String] = [], audioOnly: Bool = false
    ) {
        self.id = id; self.name = name; self.group = group; self.logo = logo; self.backdrop = backdrop
        self.url = url; self.type = type; self.health = health; self.pingMs = pingMs
        self.plot = plot; self.cast = cast; self.rating = rating; self.year = year
        self.extraStreams = extraStreams; self.subtitles = subtitles; self.episodes = episodes
        self.audioTrackNames = audioTrackNames; self.audioOnly = audioOnly
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? "عام"
        logo = try c.decodeIfPresent(String.self, forKey: .logo) ?? ""
        backdrop = try c.decodeIfPresent(String.self, forKey: .backdrop) ?? ""
        url = try c.decode(String.self, forKey: .url)
        type = try c.decodeIfPresent(MediaType.self, forKey: .type) ?? .live
        health = try c.decodeIfPresent(StreamHealth.self, forKey: .health) ?? .unknown
        pingMs = try c.decodeIfPresent(Int.self, forKey: .pingMs)
        plot = try c.decodeIfPresent(String.self, forKey: .plot) ?? ""
        cast = try c.decodeIfPresent(String.self, forKey: .cast) ?? ""
        rating = try c.decodeIfPresent(String.self, forKey: .rating) ?? ""
        year = try c.decodeIfPresent(String.self, forKey: .year) ?? ""
        extraStreams = try c.decodeIfPresent([StreamServerOption].self, forKey: .extraStreams) ?? []
        subtitles = try c.decodeIfPresent([SubtitleTrack].self, forKey: .subtitles) ?? []
        episodes = try c.decodeIfPresent([SeriesEpisode].self, forKey: .episodes) ?? []
        audioTrackNames = try c.decodeIfPresent([String].self, forKey: .audioTrackNames) ?? []
        audioOnly = try c.decodeIfPresent(Bool.self, forKey: .audioOnly) ?? false
    }
}

struct SubUser: Identifiable, Codable, Equatable {
    var id = UUID()
    var username: String
    var password: String
    var daysValid: Int = 30
    var isActive: Bool = true
    var createdAt: Date = Date()
}

struct IPTVPanel: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var createdAt: String = ISO8601DateFormatter().string(from: Date())
}

struct PanelSource: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var type: String
    var url: String
    var host: String = ""
    var username: String = ""
    var password: String = ""
    var isEnabled: Bool = true
    var createdAt: Date = Date()
    var lastSyncedAt: Date? = nil
}

// MARK: - Store & Cloud Sync
@MainActor
class PanelStore: ObservableObject {
    @Published var channels: [ChannelItem] = [] { didSet { if !isLoadingLocal { save() } } }
    @Published var users: [SubUser] = [] { didSet { if !isLoadingLocal { save() } } }
    @Published var savedCategories: [String] = [] { didSet { if !isLoadingLocal { save() } } }
    @Published var sources: [PanelSource] = [] { didSet { if !isLoadingLocal { save() } } }
    @Published var panels: [IPTVPanel] = [IPTVPanel(id: "default", name: "الرئيسية")] { didSet { savePanelsList() } }
    @Published var currentPanelID = "default"
    @Published var isSyncing = false
    @Published var syncStatus = "جاهز للمزامنة"
    @Published var panelStatus = ""
    @Published var cloudStatsSummary = ""

    private var isLoadingLocal = false
    let serverURL = "https://noir-server.mkdos101.workers.dev"
    @Published var adminKey: String = KeychainStore.load(service: "com.noir.iptvpanel", account: "cloud-admin-key") ?? "" {
        didSet {
            KeychainStore.save(adminKey, service: "com.noir.iptvpanel", account: "cloud-admin-key")
        }
    }

    init() {
        loadPanelsList()
        load()
        fetchPanels()
    }

    var currentPanel: IPTVPanel {
        panels.first(where: { $0.id == currentPanelID }) ?? IPTVPanel(id: "default", name: "الرئيسية")
    }

    private var isAdminConfigured: Bool {
        let key = adminKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return !key.isEmpty && key != "ADD_YOUR_ROTATED_ADMIN_KEY_HERE"
    }

    private func authorizedRequest(path: String, method: String = "GET", body: [String: Any]? = nil) -> URLRequest? {
        guard isAdminConfigured,
              let url = URL(string: "\(serverURL)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(adminKey)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    // MARK: - إحصائيات اللوحة من السيرفر
    func fetchCloudStats() {
        guard let encodedID = currentPanelID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let request = authorizedRequest(path: "/api/stats?panelId=\(encodedID)") else {
            cloudStatsSummary = "الإحصائيات السحابية غير مهيأة"
            return
        }
        URLSession.shared.dataTask(with: request) { data, response, error in
            Task { @MainActor in
                guard let data,
                      let http = response as? HTTPURLResponse,
                      http.statusCode == 200,
                      error == nil,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let content = json["content"] as? [String: Any],
                      let subscribers = json["subscribers"] as? [String: Any] else {
                    self.cloudStatsSummary = "تعذر تحديث إحصائيات السيرفر"
                    return
                }
                let episodes = content["episodes"] as? Int ?? 0
                let activeUsers = subscribers["active"] as? Int ?? 0
                let totalUsers = subscribers["total"] as? Int ?? 0
                self.cloudStatsSummary = "السيرفر: \(episodes) حلقة · \(activeUsers)/\(totalUsers) مشترك نشط"
            }
        }.resume()
    }

    // MARK: - إدارة اللوحات المستقلة (محلي + سحابي)
    func fetchPanels() {
        guard let request = authorizedRequest(path: "/api/panels") else {
            panelStatus = "\(panels.count) لوحة (حفظ محلي)"
            return
        }
        URLSession.shared.dataTask(with: request) { data, response, error in
            Task { @MainActor in
                guard let data,
                      let http = response as? HTTPURLResponse,
                      http.statusCode == 200,
                      error == nil,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rows = json["panels"] as? [[String: Any]] else {
                    self.panelStatus = "\(self.panels.count) لوحة (محلي)"
                    return
                }
                let loaded = rows.compactMap { row -> IPTVPanel? in
                    guard let id = row["id"] as? String,
                          let name = row["name"] as? String else { return nil }
                    return IPTVPanel(id: id, name: name, createdAt: row["createdAt"] as? String ?? "")
                }
                if !loaded.isEmpty {
                    // دمج اللوحات السحابية مع المحلية حتى لا تضيع أي لوحة محلية
                    for p in loaded where !self.panels.contains(where: { $0.id == p.id }) {
                        self.panels.append(p)
                    }
                }
                self.panelStatus = "\(self.panels.count) لوحة"
            }
        }.resume()
    }

    func createPanel(name: String, completion: @escaping (String) -> Void) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { completion("اكتب اسم اللوحة أولاً"); return }

        // إنشاء فوري محلياً حتى لو لم يكن السيرفر متصلاً
        let localID = "panel_\(Int(Date().timeIntervalSince1970))"
        let newPanel = IPTVPanel(id: localID, name: clean)
        self.panels.append(newPanel)
        self.switchPanel(to: localID, pull: false)

        guard let request = authorizedRequest(path: "/api/panels", method: "POST", body: ["id": localID, "name": clean]) else {
            completion("تم إنشاء اللوحة المستقلة محلياً")
            return
        }
        URLSession.shared.dataTask(with: request) { _, _, _ in
            Task { @MainActor in
                self.syncToCloud()
            }
        }.resume()
        completion("تم إنشاء اللوحة وفتحها")
    }

    func renamePanel(id: String, name: String, completion: @escaping (String) -> Void) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { completion("اسم اللوحة مطلوب"); return }
        if let index = self.panels.firstIndex(where: { $0.id == id }) {
            self.panels[index].name = clean
        }
        if let request = authorizedRequest(path: "/api/panels/\(id)", method: "PUT", body: ["name": clean]) {
            URLSession.shared.dataTask(with: request).resume()
        }
        completion("تم تعديل اسم اللوحة")
    }

    func deletePanel(id: String, completion: @escaping (String) -> Void) {
        guard id != "default" else { completion("لا يمكن حذف اللوحة الرئيسية"); return }
        self.panels.removeAll { $0.id == id }
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "noir_v5_channels_\(id)")
        defaults.removeObject(forKey: "noir_v5_users_\(id)")
        defaults.removeObject(forKey: "noir_v5_sources_\(id)")
        defaults.removeObject(forKey: "noir_v5_cats_\(id)")
        if self.currentPanelID == id { self.switchPanel(to: "default", pull: false) }

        if let request = authorizedRequest(path: "/api/panels/\(id)", method: "DELETE") {
            URLSession.shared.dataTask(with: request).resume()
        }
        completion("تم حذف اللوحة نهائياً")
    }

    func switchPanel(to id: String, pull: Bool = false) {
        guard panels.contains(where: { $0.id == id }) else { return }
        if id == currentPanelID {
            if pull { pullFromCloud() }
            return
        }
        save()
        currentPanelID = id
        UserDefaults.standard.set(id, forKey: "noir_v5_current_panel")
        loadPanelData(id: id)
        fetchCloudStats()
        if pull { pullFromCloud() }
    }

    // MARK: - أقسام مستقلة لكل نوع محتوى
    private func typedCategoryKey(_ name: String, type: MediaType) -> String {
        "\(type.rawValue)::\(name)"
    }

    private func decodedCategory(_ stored: String) -> (type: MediaType?, name: String) {
        guard let separator = stored.range(of: "::"),
              let type = MediaType.allCases.first(where: { $0.rawValue == String(stored[..<separator.lowerBound]) }) else {
            return (nil, stored)
        }
        return (type, String(stored[separator.upperBound...]))
    }

    var allAvailableGroups: [String] {
        let stored = savedCategories.map { decodedCategory($0).name }
        return Array(Set(stored + channels.map { $0.group })).filter { !$0.isEmpty }.sorted()
    }

    func groups(for type: MediaType) -> [String] {
        let stored = savedCategories.compactMap { value -> String? in
            let decoded = decodedCategory(value)
            return decoded.type == nil || decoded.type == type ? decoded.name : nil
        }
        let used = channels.filter { $0.type == type }.map { $0.group }
        return Array(Set(stored + used)).filter { !$0.isEmpty }.sorted()
    }

    func registerCategory(_ name: String, for type: MediaType? = nil) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let stored = type.map { typedCategoryKey(clean, type: $0) } ?? clean
        if !savedCategories.contains(stored) {
            savedCategories.append(stored)
        }
    }

    func renameCategory(oldName: String, newName: String, for type: MediaType? = nil) {
        let cleanNew = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanNew.isEmpty, cleanNew != oldName else { return }
        let oldKey = type.map { typedCategoryKey(oldName, type: $0) } ?? oldName
        let newKey = type.map { typedCategoryKey(cleanNew, type: $0) } ?? cleanNew

        if let index = savedCategories.firstIndex(of: oldKey) {
            savedCategories[index] = newKey
        } else if !savedCategories.contains(newKey) {
            savedCategories.append(newKey)
        }

        for index in channels.indices where channels[index].group == oldName && (type == nil || channels[index].type == type) {
            channels[index].group = cleanNew
        }
        save()
        syncToCloud()
    }

    func deleteCategory(_ categoryName: String, deleteChannelsInside: Bool, for type: MediaType? = nil) {
        let key = type.map { typedCategoryKey(categoryName, type: $0) } ?? categoryName
        savedCategories.removeAll { $0 == key }
        if deleteChannelsInside {
            channels.removeAll { $0.group == categoryName && (type == nil || $0.type == type) }
        } else {
            for index in channels.indices where channels[index].group == categoryName && (type == nil || channels[index].type == type) {
                channels[index].group = "عام"
            }
            if channels.contains(where: { $0.group == "عام" && (type == nil || $0.type == type) }) {
                registerCategory("عام", for: type)
            }
        }
        save()
        syncToCloud()
    }

    // MARK: - إدارة القنوات والأفلام والمسلسلات
    func addChannel(
        name: String,
        group: String,
        logo: String,
        backdrop: String = "",
        url: String,
        type: MediaType,
        plot: String = "",
        cast: String = "",
        extraStreams: [StreamServerOption] = [],
        audioTrackNames: [String] = [],
        audioOnly: Bool = false
    ) {
        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty else { return }
        let finalGroup = group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "عام" : group.trimmingCharacters(in: .whitespacesAndNewlines)
        registerCategory(finalGroup, for: type)

        let item = ChannelItem(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "عنصر جديد" : name,
            group: finalGroup,
            logo: logo.trimmingCharacters(in: .whitespacesAndNewlines),
            backdrop: backdrop.trimmingCharacters(in: .whitespacesAndNewlines),
            url: cleanURL,
            type: type,
            plot: plot,
            cast: cast,
            extraStreams: extraStreams,
            audioTrackNames: audioTrackNames,
            audioOnly: audioOnly
        )
        channels.insert(item, at: 0)
        save()
        checkStreamHealth(id: item.id)
        syncToCloud()
    }

    func updateChannel(_ updated: ChannelItem) {
        if let idx = channels.firstIndex(where: { $0.id == updated.id }) {
            registerCategory(updated.group, for: updated.type)
            channels[idx] = updated
            save()
            checkStreamHealth(id: updated.id)
            syncToCloud()
        }
    }

    // MARK: - سحب Stremio للأفلام والمسلسلات (حتى 10 روابط لكل عمل)
    func importFromStremioAddon(manifestURL: String, maxItemsPerCatalog: Int = 20, completion: @escaping (String) -> Void) {
        var clean = manifestURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("stremio://") {
            clean = clean.replacingOccurrences(of: "stremio://", with: "https://")
        }
        guard let url = URL(string: clean), clean.hasSuffix("manifest.json") else {
            completion("الرجاء لصق رابط إضافة ستريمو المنتهي بـ manifest.json")
            return
        }

        let baseURL = clean.replacingOccurrences(of: "/manifest.json", with: "")
        isSyncing = true

        Task {
            do {
                let (manifestData, _) = try await URLSession.shared.data(from: url)
                guard let manifestJson = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
                      let catalogs = manifestJson["catalogs"] as? [[String: Any]] else {
                    self.isSyncing = false
                    completion("تعذر قراءة ملف الإضافة (Manifest).")
                    return
                }

                let addonName = manifestJson["name"] as? String ?? "Stremio"
                var addedCount = 0

                for cat in catalogs {
                    guard let type = cat["type"] as? String,
                          let catId = cat["id"] as? String,
                          (type == "movie" || type == "series") else { continue }

                    let catName = (cat["name"] as? String) ?? (type == "movie" ? "أفلام \(addonName)" : "مسلسلات \(addonName)")
                    let catalogEndpoint = "\(baseURL)/catalog/\(type)/\(catId).json"
                    guard let catURL = URL(string: catalogEndpoint),
                          let (catData, _) = try? await URLSession.shared.data(from: catURL),
                          let catJson = try? JSONSerialization.jsonObject(with: catData) as? [String: Any],
                          let metas = catJson["metas"] as? [[String: Any]] else { continue }

                    for meta in metas.prefix(maxItemsPerCatalog) {
                        guard let itemId = meta["id"] as? String else { continue }
                        var itemName = meta["name"] as? String ?? "بدون عنوان"
                        var poster = meta["poster"] as? String ?? ""
                        var backdrop = meta["background"] as? String ?? poster
                        var plot = meta["description"] as? String ?? ""
                        var castList = (meta["cast"] as? [String])?.joined(separator: "، ") ?? ""
                        var rating = meta["imdbRating"] as? String ?? ""
                        var year = meta["releaseInfo"] as? String ?? ""

                        // 1. محاولة جلب التعريب والوصف من Cinemeta / Meta
                        var rawVideos: [[String: Any]] = []
                        let metaSources = [
                            "\(baseURL)/meta/\(type)/\(itemId).json",
                            "https://v3-cinemeta.strem.io/meta/\(type)/\(itemId).json"
                        ]

                        let needsMetadataFallback = poster.isEmpty || plot.isEmpty || (type == "series" && rawVideos.isEmpty)
                        if needsMetadataFallback {
                            for mSrc in metaSources {
                                if let metaURL = URL(string: mSrc),
                                   let (metaData, _) = try? await URLSession.shared.data(from: metaURL),
                                   let metaWrapper = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any],
                                   let fullMeta = metaWrapper["meta"] as? [String: Any] {

                                    if let n = fullMeta["name"] as? String, !n.isEmpty { itemName = n }
                                    if let p = fullMeta["poster"] as? String, !p.isEmpty { poster = p }
                                    if let bg = fullMeta["background"] as? String, !bg.isEmpty { backdrop = bg }
                                    if let d = fullMeta["description"] as? String, !d.isEmpty { plot = d }
                                    if let c = fullMeta["cast"] as? [String], !c.isEmpty { castList = c.joined(separator: "، ") }
                                    if let r = fullMeta["imdbRating"] as? String, !r.isEmpty { rating = r }
                                    if let y = fullMeta["releaseInfo"] as? String, !y.isEmpty { year = y }
                                    if rawVideos.isEmpty, let vids = fullMeta["videos"] as? [[String: Any]] {
                                        rawVideos = vids
                                    }
                                    if !rawVideos.isEmpty { break }
                                }
                            }
                        }

                        // جلب حتى 10 روابط مباشرة والترجمات التي ترجعها الإضافة
                        func fetchServersAndSubs(streamPath: String) async -> ([StreamServerOption], [SubtitleTrack]) {
                            var foundServers: [StreamServerOption] = []
                            var foundSubs: [SubtitleTrack] = []

                            func appendSubtitles(_ rows: [[String: Any]]) {
                                for row in rows {
                                    guard let subtitleURL = row["url"] as? String,
                                          subtitleURL.hasPrefix("http") else { continue }
                                    let rawLanguage = (row["lang"] as? String) ?? (row["language"] as? String) ?? "غير محدد"
                                    let language: String
                                    switch rawLanguage.lowercased() {
                                    case "ara", "ar": language = "العربية"
                                    case "eng", "en": language = "الإنجليزية"
                                    default: language = rawLanguage
                                    }
                                    foundSubs.append(SubtitleTrack(lang: language, url: subtitleURL))
                                }
                            }

                            if let sURL = URL(string: "\(baseURL)/stream/\(streamPath).json"),
                               let (sData, _) = try? await URLSession.shared.data(from: sURL),
                               let sJson = try? JSONSerialization.jsonObject(with: sData) as? [String: Any],
                               let streams = sJson["streams"] as? [[String: Any]] {

                                let validStreams = streams.filter {
                                    (($0["url"] as? String)?.hasPrefix("http") == true)
                                }

                                for (index, st) in validStreams.prefix(10).enumerated() {
                                    if let link = st["url"] as? String {
                                        let rawTitle = (st["title"] as? String) ?? (st["name"] as? String) ?? "سيرفر \(index + 1)"
                                        let cleanTitle = rawTitle.components(separatedBy: .newlines).first ?? "سيرفر \(index + 1)"
                                        let hints = st["behaviorHints"] as? [String: Any] ?? [:]
                                        let quality = (st["quality"] as? String) ?? (hints["filename"] as? String) ?? ""
                                        let language = (st["language"] as? String) ?? (st["lang"] as? String) ?? ""
                                        foundServers.append(StreamServerOption(
                                            name: "سيرفر \(index + 1) · \(cleanTitle)",
                                            url: link,
                                            quality: quality,
                                            language: language
                                        ))
                                    }
                                    appendSubtitles(st["subtitles"] as? [[String: Any]] ?? [])
                                }
                                appendSubtitles(sJson["subtitles"] as? [[String: Any]] ?? [])
                            }

                            // جلب الترجمات من OpenSubtitles Stremio Addon
                            if let subURL = URL(string: "https://opensubtitles-v3.strem.io/subtitles/\(streamPath).json"),
                               let (subData, _) = try? await URLSession.shared.data(from: subURL),
                               let subJson = try? JSONSerialization.jsonObject(with: subData) as? [String: Any],
                               let subs = subJson["subtitles"] as? [[String: Any]] {
                                appendSubtitles(subs)
                            }

                            var seenSubtitleURLs = Set<String>()
                            foundSubs = foundSubs.filter { seenSubtitleURLs.insert($0.url).inserted }
                            return (foundServers, foundSubs)
                        }

                        if type == "movie" {
                            let (servers, subs) = await fetchServersAndSubs(streamPath: "movie/\(itemId)")
                            if let firstServer = servers.first {
                                let groupTitle = "\(addonName) - \(catName)"
                                self.registerCategory(groupTitle, for: type == "movie" ? .vod : .series)
                                let newMovie = ChannelItem(
                                    name: itemName,
                                    group: groupTitle,
                                    logo: poster,
                                    backdrop: backdrop,
                                    url: firstServer.url,
                                    type: .vod,
                                    plot: plot,
                                    cast: castList,
                                    rating: rating,
                                    year: year,
                                    extraStreams: Array(servers.dropFirst()),
                                    subtitles: subs
                                )
                                self.channels.insert(newMovie, at: 0)
                                addedCount += 1
                            }
                        } else if type == "series" && !rawVideos.isEmpty {
                            var fetchedEpisodes: [SeriesEpisode] = []
                            for vid in rawVideos.prefix(25) {
                                guard let vidId = vid["id"] as? String else { continue }
                                let seasonNum = vid["season"] as? Int ?? 1
                                let epNum = vid["episode"] as? Int ?? 1
                                let epTitle = (vid["name"] as? String) ?? (vid["title"] as? String) ?? "الحلقة \(epNum)"
                                let epOverview = (vid["overview"] as? String) ?? (vid["description"] as? String) ?? ""
                                let epThumb = (vid["thumbnail"] as? String) ?? poster

                                let (epServers, epSubs) = await fetchServersAndSubs(streamPath: "series/\(vidId)")
                                if let mainEpLink = epServers.first?.url {
                                    fetchedEpisodes.append(SeriesEpisode(
                                        season: seasonNum,
                                        episode: epNum,
                                        title: epTitle,
                                        overview: epOverview,
                                        thumbnail: epThumb,
                                        url: mainEpLink,
                                        servers: epServers,
                                        subtitles: epSubs
                                    ))
                                }
                            }

                            if !fetchedEpisodes.isEmpty {
                                let groupTitle = "\(addonName) - \(catName)"
                                self.registerCategory(groupTitle, for: .series)
                                let newSeries = ChannelItem(
                                    name: itemName,
                                    group: groupTitle,
                                    logo: poster,
                                    backdrop: backdrop,
                                    url: fetchedEpisodes.first?.url ?? "",
                                    type: .series,
                                    plot: plot,
                                    cast: castList,
                                    rating: rating,
                                    year: year,
                                    episodes: fetchedEpisodes
                                )
                                self.channels.insert(newSeries, at: 0)
                                addedCount += 1
                            }
                        }
                    }
                }

                self.isSyncing = false
                self.save()
                if addedCount > 0 {
                    self.saveSource(PanelSource(name: addonName, type: "Stremio", url: clean))
                    self.syncToCloud()
                    completion("تم سحب \(addedCount) فيلم/مسلسل مع السيرفرات المتعددة والحلقات!")
                } else {
                    completion("لم يتم العثور على روابط مباشرة (تأكد من تفعيل Debrid / منع التورنت في الإضافة).")
                }
            } catch {
                self.isSyncing = false
                completion("حدث خطأ أثناء الاتصال بالإضافة.")
            }
        }
    }

    // MARK: - تحليل M3U و Xtream
    func importM3U(rawText: String, defaultType: MediaType = .live) -> Int {
        let lines = rawText.components(separatedBy: .newlines)
        var currentName = ""
        var currentGroup = "مستورد"
        var currentLogo = ""
        var importedCount = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#EXTINF:") {
                if let commaRange = trimmed.range(of: ",", options: .backwards) {
                    currentName = String(trimmed[commaRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                }
                if let grp = extractAttribute(from: trimmed, key: "group-title") {
                    currentGroup = grp.isEmpty ? "مستورد" : grp
                }
                if let lg = extractAttribute(from: trimmed, key: "tvg-logo") {
                    currentLogo = lg
                }
            } else if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
                let parsedURL = URLComponents(string: trimmed)
                let urlPath = (parsedURL?.path ?? trimmed).lowercased()
                var cleanGroup = currentGroup.trimmingCharacters(in: .whitespacesAndNewlines)
                let detectedType: MediaType

                if cleanGroup.hasPrefix("[مباشر] ") {
                    detectedType = .live
                    cleanGroup = String(cleanGroup.dropFirst("[مباشر] ".count))
                } else if cleanGroup.hasPrefix("[أفلام] ") {
                    detectedType = .vod
                    cleanGroup = String(cleanGroup.dropFirst("[أفلام] ".count))
                } else if cleanGroup.hasPrefix("[مسلسلات] ") {
                    detectedType = .series
                    cleanGroup = String(cleanGroup.dropFirst("[مسلسلات] ".count))
                } else if urlPath.contains("/movie/") || [".mp4", ".mkv", ".avi", ".mov"].contains(where: { urlPath.hasSuffix($0) }) {
                    detectedType = .vod
                } else if urlPath.contains("/series/") {
                    detectedType = .series
                } else {
                    detectedType = defaultType
                }

                let finalGroup = cleanGroup.isEmpty ? "مستورد" : cleanGroup
                registerCategory(finalGroup, for: detectedType)
                let displayName = currentName.isEmpty ? "عنصر \(importedCount + 1)" : currentName
                let episodePattern = #"^(.*?)\s+-\s+S(\d+)E(\d+)(?:\s*\((.*)\))?$"#
                let episodeRegex = try? NSRegularExpression(pattern: episodePattern, options: [.caseInsensitive])
                let episodeRange = NSRange(displayName.startIndex..., in: displayName)

                if detectedType == .series,
                   let match = episodeRegex?.firstMatch(in: displayName, range: episodeRange),
                   let seriesNameRange = Range(match.range(at: 1), in: displayName),
                   let seasonRange = Range(match.range(at: 2), in: displayName),
                   let episodeNumberRange = Range(match.range(at: 3), in: displayName),
                   let seasonNumber = Int(displayName[seasonRange]),
                   let episodeNumber = Int(displayName[episodeNumberRange]) {
                    let episodeTitle: String
                    if match.range(at: 4).location != NSNotFound,
                       let titleRange = Range(match.range(at: 4), in: displayName) {
                        episodeTitle = String(displayName[titleRange])
                    } else {
                        episodeTitle = "الحلقة \(episodeNumber)"
                    }
                    let seriesName = String(displayName[seriesNameRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let episode = SeriesEpisode(
                        season: seasonNumber,
                        episode: episodeNumber,
                        title: episodeTitle,
                        thumbnail: currentLogo,
                        url: trimmed
                    )
                    if let existingIndex = channels.firstIndex(where: {
                        $0.type == .series && $0.group == finalGroup && $0.name == seriesName
                    }) {
                        channels[existingIndex].episodes.append(episode)
                        channels[existingIndex].episodes.sort {
                            $0.season == $1.season ? $0.episode < $1.episode : $0.season < $1.season
                        }
                    } else {
                        channels.append(ChannelItem(
                            name: seriesName.isEmpty ? displayName : seriesName,
                            group: finalGroup,
                            logo: currentLogo,
                            url: trimmed,
                            type: .series,
                            episodes: [episode]
                        ))
                    }
                } else {
                    channels.append(ChannelItem(
                        name: displayName,
                        group: finalGroup,
                        logo: currentLogo,
                        url: trimmed,
                        type: detectedType
                    ))
                }
                importedCount += 1
                currentName = ""
                currentLogo = ""
                currentGroup = "مستورد"
            }
        }
        if importedCount > 0 {
            save()
            syncToCloud()
        }
        return importedCount
    }

    func importFromM3UURL(
        _ urlString: String,
        sourceType: String = "M3U",
        sourceName: String = "قائمة M3U",
        sourceHost: String = "",
        sourceUsername: String = "",
        sourcePassword: String = "",
        completion: @escaping (String) -> Void
    ) {
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: clean) else {
            completion("الرابط غير صحيح")
            return
        }
        isSyncing = true
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { data, _, error in
            Task { @MainActor in
                self.isSyncing = false
                guard let data = data, error == nil, let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
                    completion("تعذر تحميل القائمة من الرابط")
                    return
                }
                let count = self.importM3U(rawText: content, defaultType: .live)
                if count > 0 {
                    self.saveSource(PanelSource(
                        name: sourceName,
                        type: sourceType,
                        url: clean,
                        host: sourceHost,
                        username: sourceUsername,
                        password: sourcePassword
                    ))
                }
                completion(count > 0 ? "تم نسخ واستيراد \(count) عنصر بنجاح!" : "الملف فارغ أو لا يحتوي روابط صالحة")
            }
        }.resume()
    }

    func importFromXtream(host: String, username: String, password: String, completion: @escaping (String) -> Void) {
        var cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanHost.hasSuffix("/") { cleanHost.removeLast() }
        if !cleanHost.hasPrefix("http") { cleanHost = "http://\(cleanHost)" }

        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = password.trimmingCharacters(in: .whitespacesAndNewlines)

        var components = URLComponents(string: "\(cleanHost)/get.php")
        components?.queryItems = [
            URLQueryItem(name: "username", value: u),
            URLQueryItem(name: "password", value: p),
            URLQueryItem(name: "type", value: "m3u_plus"),
            URLQueryItem(name: "output", value: "ts")
        ]
        guard let m3uLink = components?.url?.absoluteString else {
            completion("تعذر تكوين رابط Xtream")
            return
        }
        importFromM3UURL(
            m3uLink,
            sourceType: "Xtream",
            sourceName: "Xtream · \(u)",
            sourceHost: cleanHost,
            sourceUsername: u,
            sourcePassword: p,
            completion: completion
        )
    }

    private func extractAttribute(from line: String, key: String) -> String? {
        let pattern = "\(key)=\"([^\"]*)\""
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let range = Range(match.range(at: 1), in: line) {
            return String(line[range])
        }
        return nil
    }

    func checkStreamHealth(id: UUID) {
        guard let index = channels.firstIndex(where: { $0.id == id }),
              let url = URL(string: channels[index].url),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }

        channels[index].health = .checking
        let startTime = Date()
        var headRequest = URLRequest(url: url)
        headRequest.httpMethod = "HEAD"
        headRequest.timeoutInterval = 8
        headRequest.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")

        let session = URLSession.shared
        session.dataTask(with: headRequest) { _, response, error in
            let headStatus = (response as? HTTPURLResponse)?.statusCode
            let headSucceeded = error == nil && headStatus.map { (200...399).contains($0) } == true

            let finish: (Bool) -> Void = { isOnline in
                let elapsed = Int(Date().timeIntervalSince(startTime) * 1000)
                Task { @MainActor in
                    guard let idx = self.channels.firstIndex(where: { $0.id == id }) else { return }
                    self.channels[idx].health = isOnline ? .online : .offline
                    self.channels[idx].pingMs = isOnline ? elapsed : nil
                }
            }

            if headSucceeded {
                finish(true)
                return
            }

            // كثير من خوادم IPTV تمنع HEAD رغم أن رابط GET يعمل.
            var getRequest = URLRequest(url: url)
            getRequest.httpMethod = "GET"
            getRequest.timeoutInterval = 8
            getRequest.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
            getRequest.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            session.dataTask(with: getRequest) { _, getResponse, getError in
                let status = (getResponse as? HTTPURLResponse)?.statusCode
                finish(getError == nil && status.map { (200...399).contains($0) || $0 == 416 } == true)
            }.resume()
        }.resume()
    }

    func checkAllStreams() {
        Task {
            for ch in channels {
                let lower = ch.url.lowercased()
                if lower.contains("torbox") || lower.contains("real-debrid") || lower.contains("debrid") {
                    continue
                }
                checkStreamHealth(id: ch.id)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    // MARK: - إدارة المشتركين والمصادر (مع الحفظ الفوري المضمون)
    func addUser(username: String, password: String, days: Int) {
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, !p.isEmpty else { return }
        users.insert(SubUser(username: u, password: p, daysValid: days), at: 0)
        forceSaveNow()
        syncToCloud()
    }

    func toggleUserStatus(id: UUID) {
        if let idx = users.firstIndex(where: { $0.id == id }) {
            users[idx].isActive.toggle()
            forceSaveNow()
            syncToCloud()
        }
    }

    func saveSource(_ source: PanelSource) {
        if let index = sources.firstIndex(where: { $0.type == source.type && $0.url == source.url && $0.username == source.username }) {
            var updated = source
            updated.id = sources[index].id
            updated.createdAt = sources[index].createdAt
            sources[index] = updated
        } else {
            sources.insert(source, at: 0)
        }
        forceSaveNow()
        syncToCloud()
    }

    func updateSource(_ updated: PanelSource) {
        if let index = sources.firstIndex(where: { $0.id == updated.id }) {
            sources[index] = updated
            forceSaveNow()
            syncToCloud()
        }
    }

    func toggleSource(id: UUID) {
        if let index = sources.firstIndex(where: { $0.id == id }) {
            sources[index].isEnabled.toggle()
            forceSaveNow()
            syncToCloud()
        }
    }

    func markSourceSynced(id: UUID) {
        if let index = sources.firstIndex(where: { $0.id == id }) {
            sources[index].lastSyncedAt = Date()
            forceSaveNow()
            syncToCloud()
        }
    }

    func deleteSource(id: UUID) {
        sources.removeAll { $0.id == id }
        forceSaveNow()
        syncToCloud()
    }

    // MARK: - المزامنة السحابية
    func syncToCloud() {
        guard let request = authorizedRequest(path: "/api/sync", method: "POST", body: [
            "panelId": currentPanelID,
            "categories": savedCategories,
            "channels": channels.map { ch in
                [
                    "name": ch.name, "group": ch.group, "logo": ch.logo, "backdrop": ch.backdrop,
                    "url": ch.url, "type": ch.type.serverCode,
                    "plot": ch.plot, "cast": ch.cast, "rating": ch.rating,
                    "year": ch.year,
                    "audioTrackNames": ch.audioTrackNames,
                    "audioOnly": ch.audioOnly,
                    "extraStreams": ch.extraStreams.map { ["name": $0.name, "url": $0.url, "quality": $0.quality, "language": $0.language] },
                    "subtitles": ch.subtitles.map { ["lang": $0.lang, "url": $0.url] },
                    "episodes": ch.episodes.map { [
                        "season": $0.season, "episode": $0.episode,
                        "title": $0.title, "overview": $0.overview,
                        "thumbnail": $0.thumbnail, "url": $0.url,
                        "servers": $0.servers.map { ["name": $0.name, "url": $0.url, "quality": $0.quality, "language": $0.language] },
                        "subtitles": $0.subtitles.map { ["lang": $0.lang, "url": $0.url] }
                    ] }
                ] as [String: Any]
            },
            "users": users.map { user in
                [
                    "username": user.username,
                    "password": user.password,
                    "daysValid": user.daysValid,
                    "isActive": user.isActive,
                    "createdAt": ISO8601DateFormatter().string(from: user.createdAt)
                ] as [String: Any]
            },
            "sources": sources.map { source in
                [
                    "id": source.id.uuidString,
                    "name": source.name,
                    "type": source.type,
                    "url": source.url,
                    "host": source.host,
                    "username": source.username,
                    "password": source.password,
                    "isEnabled": source.isEnabled,
                    "createdAt": ISO8601DateFormatter().string(from: source.createdAt),
                    "lastSyncedAt": source.lastSyncedAt.map { ISO8601DateFormatter().string(from: $0) } ?? ""
                ] as [String: Any]
            }
        ]) else {
            syncStatus = "تم الحفظ محلياً (مفتاح السيرفر غير مضاف)"
            return
        }
        isSyncing = true
        syncStatus = "جاري رفع لوحة \(currentPanel.name)..."
        URLSession.shared.dataTask(with: request) { data, response, error in
            Task { @MainActor in
                self.isSyncing = false
                if let http = response as? HTTPURLResponse, http.statusCode == 200, error == nil {
                    self.syncStatus = "تم تحديث \(self.currentPanel.name) ✓"
                    self.fetchCloudStats()
                } else {
                    let serverMessage = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    self.syncStatus = serverMessage.isEmpty ? "فشل رفع اللوحة" : "فشل الرفع: \(serverMessage)"
                }
            }
        }.resume()
    }

    func pullFromCloud() {
        guard let encodedID = currentPanelID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let request = authorizedRequest(path: "/api/data?panelId=\(encodedID)") else {
            syncStatus = "يعمل بالوضع المحلي"
            return
        }
        isSyncing = true
        syncStatus = "جاري استرجاع لوحة \(currentPanel.name)..."
        URLSession.shared.dataTask(with: request) { data, response, error in
            Task { @MainActor in
                self.isSyncing = false
                guard let data,
                      let http = response as? HTTPURLResponse,
                      http.statusCode == 200,
                      error == nil,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.syncStatus = "فشل استرجاع اللوحة"
                    return
                }

                self.isLoadingLocal = true
                if let rawChannels = json["channels"] as? [[String: Any]] {
                    self.channels = rawChannels.compactMap { dict in
                        guard let name = dict["name"] as? String,
                              let streamUrl = dict["url"] as? String else { return nil }
                        let group = dict["group"] as? String ?? "عام"
                        let logo = dict["logo"] as? String ?? ""
                        let backdrop = dict["backdrop"] as? String ?? ""
                        let typeStr = dict["type"] as? String ?? "live"
                        let plot = dict["plot"] as? String ?? ""
                        let cast = dict["cast"] as? String ?? ""
                        let rating = dict["rating"] as? String ?? ""
                        let year = dict["year"] as? String ?? ""
                        let audioTrackNames = dict["audioTrackNames"] as? [String] ?? []
                        let audioOnly = dict["audioOnly"] as? Bool ?? false

                        let extras = (dict["extraStreams"] as? [[String: Any]] ?? []).compactMap { s -> StreamServerOption? in
                            guard let u = s["url"] as? String else { return nil }
                            return StreamServerOption(name: s["name"] as? String ?? "سيرفر", url: u, quality: s["quality"] as? String ?? "", language: s["language"] as? String ?? "")
                        }

                        let subs = (dict["subtitles"] as? [[String: Any]] ?? []).compactMap { s -> SubtitleTrack? in
                            guard let u = s["url"] as? String else { return nil }
                            return SubtitleTrack(lang: s["lang"] as? String ?? "ترجمة", url: u)
                        }

                        let episodes = (dict["episodes"] as? [[String: Any]] ?? []).compactMap { item -> SeriesEpisode? in
                            guard let episodeURL = item["url"] as? String else { return nil }
                            let epServers = (item["servers"] as? [[String: Any]] ?? []).compactMap { s -> StreamServerOption? in
                                guard let u = s["url"] as? String else { return nil }
                                return StreamServerOption(name: s["name"] as? String ?? "سيرفر", url: u, quality: s["quality"] as? String ?? "", language: s["language"] as? String ?? "")
                            }
                            return SeriesEpisode(
                                season: item["season"] as? Int ?? 1,
                                episode: item["episode"] as? Int ?? 1,
                                title: item["title"] as? String ?? "حلقة",
                                overview: item["overview"] as? String ?? "",
                                thumbnail: item["thumbnail"] as? String ?? "",
                                url: episodeURL,
                                servers: epServers
                            )
                        }
                        return ChannelItem(
                            name: name, group: group, logo: logo, backdrop: backdrop, url: streamUrl,
                            type: MediaType.fromServer(typeStr), plot: plot,
                            cast: cast, rating: rating, year: year,
                            extraStreams: extras, subtitles: subs, episodes: episodes,
                            audioTrackNames: audioTrackNames, audioOnly: audioOnly
                        )
                    }
                }

                if let rawUsers = json["users"] as? [[String: Any]], !rawUsers.isEmpty {
                    self.users = rawUsers.compactMap { dict in
                        guard let username = dict["username"] as? String,
                              let password = dict["password"] as? String else { return nil }
                        let createdString = dict["createdAt"] as? String ?? ""
                        let createdDate = ISO8601DateFormatter().date(from: createdString) ?? Date()
                        return SubUser(
                            username: username,
                            password: password,
                            daysValid: dict["daysValid"] as? Int ?? 30,
                            isActive: dict["isActive"] as? Bool ?? true,
                            createdAt: createdDate
                        )
                    }
                }

                if let rawSources = json["sources"] as? [[String: Any]] {
                    self.sources = rawSources.compactMap { dict in
                        guard let name = dict["name"] as? String,
                              let type = dict["type"] as? String else { return nil }
                        let created = ISO8601DateFormatter().date(from: dict["createdAt"] as? String ?? "") ?? Date()
                        let last = (dict["lastSyncedAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
                        return PanelSource(
                            id: UUID(uuidString: dict["id"] as? String ?? "") ?? UUID(),
                            name: name,
                            type: type,
                            url: dict["url"] as? String ?? "",
                            host: dict["host"] as? String ?? "",
                            username: dict["username"] as? String ?? "",
                            password: dict["password"] as? String ?? "",
                            isEnabled: dict["isEnabled"] as? Bool ?? true,
                            createdAt: created,
                            lastSyncedAt: last
                        )
                    }
                }

                // نحافظ على الأقسام الحالية فقط بدون فرض أقسام افتراضية محذوفة
                if let cloudCats = json["categories"] as? [String] {
                    self.savedCategories = cloudCats
                } else {
                    self.savedCategories = Array(Set(self.channels.map { $0.group })).sorted()
                }
                self.isLoadingLocal = false
                self.forceSaveNow()
                self.syncStatus = "تم استرجاع لوحة \(self.currentPanel.name) ✓"
            }
        }.resume()
    }

    func generateFullM3U() -> String {
        var text = "#EXTM3U\n"
        for ch in channels {
            text += "#EXTINF:-1 tvg-logo=\"\(ch.logo)\" group-title=\"\(ch.group)\",\(ch.name)\n\(ch.url)\n"
            for extra in ch.extraStreams where extra.url != ch.url {
                text += "#EXTINF:-1 tvg-logo=\"\(ch.logo)\" group-title=\"\(ch.group)\",\(ch.name) [\(extra.name)]\n\(extra.url)\n"
            }
        }
        return text
    }

    // MARK: - نظام التخزين الدائم (ملفات + UserDefaults) لمنع ضياع الاشتراكات والأقسام
    private func panelFileURL(for id: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("noir_panel_data_\(id).json")
    }

    private func panelsListFileURL() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("noir_panels_list.json")
    }

    private func savePanelsList() {
        if let data = try? JSONEncoder().encode(panels) {
            try? data.write(to: panelsListFileURL(), options: [.atomic])
            UserDefaults.standard.set(data, forKey: "noir_v5_panels_list")
        }
    }

    private func loadPanelsList() {
        if let data = (try? Data(contentsOf: panelsListFileURL())) ?? UserDefaults.standard.data(forKey: "noir_v5_panels_list"),
           let decoded = try? JSONDecoder().decode([IPTVPanel].self, from: data), !decoded.isEmpty {
            self.panels = decoded
        }
    }

    func forceSaveNow() {
        save()
        savePanelsList()
    }

    private struct SavedPanelPayload: Codable {
        var channels: [ChannelItem]
        var users: [SubUser]
        var sources: [PanelSource]
        var categories: [String]
    }

    private func save() {
        let payload = SavedPanelPayload(
            channels: channels,
            users: users,
            sources: sources,
            categories: savedCategories
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(payload) {
            try? data.write(to: panelFileURL(for: currentPanelID), options: [.atomic])
            UserDefaults.standard.set(data, forKey: "noir_v6_payload_\(currentPanelID)")
        }
    }

    private func load() {
        currentPanelID = UserDefaults.standard.string(forKey: "noir_v5_current_panel") ?? "default"
        loadPanelData(id: currentPanelID)
    }

    private func loadPanelData(id: String) {
        isLoadingLocal = true
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let data = (try? Data(contentsOf: panelFileURL(for: id))) ?? UserDefaults.standard.data(forKey: "noir_v6_payload_\(id)"),
           let payload = try? decoder.decode(SavedPanelPayload.self, from: data) {
            channels = payload.channels
            users = payload.users
            sources = payload.sources
            savedCategories = payload.categories
            isLoadingLocal = false
            return
        }

        // دعم الترحيل من الإصدار القديم مرة واحدة فقط
        let defaults = UserDefaults.standard
        let channelData = defaults.data(forKey: "noir_v5_channels_\(id)") ?? (id == "default" ? defaults.data(forKey: "noir_v4_channels") : nil)
        let userData = defaults.data(forKey: "noir_v5_users_\(id)") ?? (id == "default" ? defaults.data(forKey: "noir_v4_users") : nil)
        let categoryData = defaults.stringArray(forKey: "noir_v5_cats_\(id)") ?? (id == "default" ? defaults.stringArray(forKey: "noir_v4_cats") : nil)

        channels = channelData.flatMap { try? JSONDecoder().decode([ChannelItem].self, from: $0) } ?? []
        users = userData.flatMap { try? JSONDecoder().decode([SubUser].self, from: $0) } ?? []
        sources = defaults.data(forKey: "noir_v5_sources_\(id)").flatMap { try? JSONDecoder().decode([PanelSource].self, from: $0) } ?? []
        savedCategories = categoryData ?? []
        isLoadingLocal = false
        save()
    }
}

// MARK: - Secure Keychain Storage
enum KeychainStore {
    static func load(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ value: String, service: String, account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

// MARK: - Main Tab View
struct ContentView: View {
    @ObservedObject var store: PanelStore

    var body: some View {
        TabView {
            ContentManagerView(store: store)
                .tabItem {
                    Label("المحتوى والفحص", systemImage: "play.tv.fill")
                }

            SubscribersView(store: store)
                .tabItem {
                    Label("الاشتراكات", systemImage: "person.badge.key.fill")
                }

            ToolsView(store: store)
                .tabItem {
                    Label("سحب اشتراك وستريمو", systemImage: "sparkles.tv.fill")
                }

            AudioLibraryView()
                .tabItem {
                    Label("الصوتيات", systemImage: "waveform")
                }

            AdminConnectionSettingsView(store: store)
                .tabItem {
                    Label("الإعدادات", systemImage: "gearshape.fill")
                }
        }
        .accentColor(Color(red: 0.65, green: 0.35, blue: 0.98))
    }
}

// MARK: - Cloud Admin Connection Settings
struct AdminConnectionSettingsView: View {
    @ObservedObject var store: PanelStore
    @State private var draftKey = ""
    @State private var savedMessage = ""

    var body: some View {
        NavigationView {
            Form {
                Section("اتصال سيرفر NOIR") {
                    Text("أدخل مفتاح الإدارة الذي ضبطته في Cloudflare Worker. يُحفظ على الجهاز داخل Keychain ولا يُضمّن في ملفات التطبيق.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    SecureField("مفتاح الإدارة", text: $draftKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("حفظ المفتاح") {
                        store.adminKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.fetchPanels()
                        savedMessage = store.adminKey.isEmpty ? "تم مسح المفتاح؛ المزامنة السحابية متوقفة." : "تم حفظ المفتاح على هذا الجهاز."
                    }
                    .disabled(draftKey == store.adminKey)
                    if !savedMessage.isEmpty {
                        Text(savedMessage).font(.caption).foregroundColor(.secondary)
                    }
                    Text(store.adminKey.isEmpty ? "غير متصل — الحفظ محلي فقط" : "تم إعداد مفتاح الاتصال")
                        .font(.caption)
                        .foregroundColor(store.adminKey.isEmpty ? .orange : .green)
                }
                Section("معلومات الأمان") {
                    Text("إذا كان مفتاح سابق قد نُشر داخل مستودع عام، غيّره في إعدادات Cloudflare Worker قبل استخدام المفتاح الجديد هنا.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("الإعدادات")
            .onAppear { draftKey = store.adminKey }
        }
    }
}

// MARK: - Tab 1: Content & Stream Checker
struct ContentManagerView: View {
    @ObservedObject var store: PanelStore
    @State private var searchText = ""
    @State private var selectedTypeFilter: String = "الكل"
    @State private var selectedGroup = "الكل"
    @State private var showAddSheet = false
    @State private var showCategorySheet = false
    @State private var editingChannel: ChannelItem?
    @State private var playingItem: ChannelItem?
    @State private var showPanelManager = false

    var typeFilters: [String] {
        ["الكل", MediaType.live.rawValue, MediaType.vod.rawValue, MediaType.series.rawValue]
    }

    var groups: [String] {
        let scoped = selectedTypeFilter == "الكل"
            ? store.channels.map { $0.group }
            : store.channels.filter { $0.type.rawValue == selectedTypeFilter }.map { $0.group }
        return ["الكل"] + Array(Set(scoped)).sorted()
    }

    var filteredChannels: [ChannelItem] {
        store.channels.filter { ch in
            let matchesType = (selectedTypeFilter == "الكل" || ch.type.rawValue == selectedTypeFilter)
            let matchesGroup = (selectedGroup == "الكل" || ch.group == selectedGroup)
            let matchesSearch = searchText.isEmpty || ch.name.localizedCaseInsensitiveContains(searchText)
            return matchesType && matchesGroup && matchesSearch
        }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    StatBox(title: "بث مباشر", value: "\(store.channels.filter { $0.type == .live }.count)", color: .purple)
                    StatBox(title: "أفلام", value: "\(store.channels.filter { $0.type == .vod }.count)", color: .orange)
                    StatBox(title: "مسلسلات", value: "\(store.channels.filter { $0.type == .series }.count)", color: .pink)
                    StatBox(title: "شغال", value: "\(store.channels.filter { $0.health == .online }.count)", color: .green)
                }
                .padding(.horizontal)

                if !store.cloudStatsSummary.isEmpty {
                    Text(store.cloudStatsSummary)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }

                Picker("النوع", selection: $selectedTypeFilter) {
                    ForEach(typeFilters, id: \.self) { t in
                        Text(t).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button(action: { showCategorySheet = true }) {
                            Label("الأقسام", systemImage: "folder.badge.gearshape")
                                .font(.caption.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.purple.opacity(0.25))
                                .foregroundColor(.purple)
                                .cornerRadius(20)
                        }

                        ForEach(groups, id: \.self) { grp in
                            Button(action: { selectedGroup = grp }) {
                                Text(grp)
                                    .font(.caption.bold())
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(selectedGroup == grp ? Color.purple : Color(.systemGray6))
                                    .foregroundColor(.white)
                                    .cornerRadius(20)
                            }
                        }
                    }
                    .padding(.horizontal)
                }

                if filteredChannels.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "tv.slash")
                            .font(.system(size: 46))
                            .foregroundColor(.gray)
                        Text("لا يوجد محتوى في لوحة (\(store.currentPanel.name))")
                            .font(.headline)
                        Text("اضغط + لإضافة رابط أو اسحب مكتبة أفلام ومسلسلات من تبويب (سحب اشتراك وستريمو).")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 35)
                        Button("إضافة رابط جديد") { showAddSheet = true }
                            .buttonStyle(.borderedProminent)
                            .tint(.purple)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(filteredChannels) { ch in
                            HStack(spacing: 12) {
                                // صورة البوستر أو شعار القناة من برا
                                MediaArtworkView(url: ch.logo, type: ch.type, width: 64)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(healthColor(ch.health))
                                            .frame(width: 8, height: 8)
                                        Text(ch.name)
                                            .font(.headline)
                                            .lineLimit(1)
                                    }

                                    if !ch.plot.isEmpty {
                                        Text(ch.plot)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(2)
                                    }

                                    HStack(spacing: 6) {
                                        Text(ch.group)
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.purple.opacity(0.25))
                                            .cornerRadius(4)

                                        if ch.extraStreams.count > 1 {
                                            Text(ch.type == .live ? "\(ch.extraStreams.count) معلقين" : "\(ch.extraStreams.count) سيرفر")
                                                .font(.caption2)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.blue.opacity(0.25))
                                                .foregroundColor(.cyan)
                                                .cornerRadius(4)
                                        }

                                        if !ch.episodes.isEmpty {
                                            Text("\(ch.episodes.count) حلقة")
                                                .font(.caption2)
                                                .foregroundColor(.pink)
                                        }
                                    }
                                }

                                Spacer()

                                Button(action: { store.checkStreamHealth(id: ch.id) }) {
                                    Image(systemName: "waveform.path.ecg")
                                        .foregroundColor(.orange)
                                }
                                .buttonStyle(.borderless)

                                Button(action: { playingItem = ch }) {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title2)
                                        .foregroundColor(.green)
                                }
                                .buttonStyle(.borderless)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { editingChannel = ch }
                        }
                        .onDelete { offsets in
                            let idsToDelete = offsets.map { filteredChannels[$0].id }
                            store.channels.removeAll { idsToDelete.contains($0.id) }
                            store.forceSaveNow()
                            store.syncToCloud()
                        }
                    }
                    .searchable(text: $searchText, prompt: "ابحث عن قناة، فيلم، أو مسلسل...")
                }
            }
            .navigationTitle("NOIR · \(store.currentPanel.name)")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button {
                        showPanelManager = true
                    } label: {
                        Label("لوحاتي", systemImage: "square.grid.2x2")
                            .font(.caption.bold())
                    }
                    if !store.channels.isEmpty {
                        Button("فحص الكل") { store.checkAllStreams() }
                            .font(.caption.bold())
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 14) {
                        Button(action: { store.syncToCloud() }) {
                            Image(systemName: "icloud.and.arrow.up")
                        }
                        Button(action: { showAddSheet = true }) {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                        }
                    }
                }
            }
            .sheet(isPresented: $showPanelManager) {
                PanelManagerSheet(store: store)
            }
            .sheet(isPresented: $showAddSheet) {
                AddEditChannelSheet(store: store, existingChannel: nil, initialGroup: selectedGroup == "الكل" ? "" : selectedGroup)
            }
            .sheet(item: $editingChannel) { ch in
                AddEditChannelSheet(store: store, existingChannel: ch, initialGroup: ch.group)
            }
            .sheet(isPresented: $showCategorySheet) {
                ManageCategoriesSheet(store: store, selectedGroup: $selectedGroup)
            }
            .sheet(item: $playingItem) { item in
                StreamPlayerView(item: item)
            }
            .onAppear { store.fetchCloudStats() }
        }
    }

    func healthColor(_ h: StreamHealth) -> Color {
        switch h {
        case .online: return .green
        case .offline: return .red
        case .checking: return .yellow
        case .unknown: return .gray
        }
    }
}

// MARK: - Manage Categories
struct ManageCategoriesSheet: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var store: PanelStore
    @Binding var selectedGroup: String
    @State private var newCatName = ""
    @State private var selectedType: MediaType = .live
    @State private var categoryToRename: String?
    @State private var renameText = ""
    @State private var categoryToDelete: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("نوع المحتوى")) {
                    Picker("الأقسام تخص", selection: $selectedType) {
                        ForEach(MediaType.allCases, id: \.self) { type in
                            Text(type.rawValue).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section(header: Text("إنشاء قسم جديد")) {
                    HStack {
                        TextField("اسم القسم (مثال: الرياضية، وثائقي)", text: $newCatName)
                        Button("إضافة") {
                            store.registerCategory(newCatName, for: selectedType)
                            store.forceSaveNow()
                            newCatName = ""
                        }
                        .disabled(newCatName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                Section(header: Text("الأقسام الحالية (اضغط لتغيير الاسم أو اسحب للحذف)")) {
                    ForEach(store.groups(for: selectedType), id: \.self) { cat in
                        HStack {
                            Text(cat)
                            Spacer()
                            Text("\(store.channels.filter { $0.group == cat && $0.type == selectedType }.count) عنصر")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Image(systemName: "pencil")
                                .font(.caption)
                                .foregroundColor(.purple)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            categoryToRename = cat
                            renameText = cat
                        }
                    }
                    .onDelete { idx in
                        let items = store.groups(for: selectedType)
                        if let first = idx.first {
                            categoryToDelete = items[first]
                        }
                    }
                }
            }
            .navigationTitle("إدارة الأقسام")
            .toolbar {
                Button("تم") { dismiss() }
            }
            .alert("تغيير اسم القسم", isPresented: Binding(
                get: { categoryToRename != nil },
                set: { if !$0 { categoryToRename = nil } }
            )) {
                TextField("الاسم الجديد للقسم", text: $renameText)
                Button("حفظ التعديل") {
                    if let old = categoryToRename {
                        let cleanNew = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.renameCategory(oldName: old, newName: cleanNew, for: selectedType)
                        if selectedGroup == old && !cleanNew.isEmpty {
                            selectedGroup = cleanNew
                        }
                    }
                    categoryToRename = nil
                }
                Button("إلغاء", role: .cancel) { categoryToRename = nil }
            }
            .confirmationDialog("حذف القسم", isPresented: Binding(
                get: { categoryToDelete != nil },
                set: { if !$0 { categoryToDelete = nil } }
            ), titleVisibility: .visible) {
                Button("حذف القسم مع جميع المحتوى بداخله", role: .destructive) {
                    if let target = categoryToDelete {
                        store.deleteCategory(target, deleteChannelsInside: true, for: selectedType)
                        if selectedGroup == target { selectedGroup = "الكل" }
                    }
                    categoryToDelete = nil
                }
                Button("حذف القسم فقط ونقل المحتوى إلى (عام)") {
                    if let target = categoryToDelete {
                        store.deleteCategory(target, deleteChannelsInside: false, for: selectedType)
                        if selectedGroup == target { selectedGroup = "الكل" }
                    }
                    categoryToDelete = nil
                }
                Button("إلغاء", role: .cancel) { categoryToDelete = nil }
            } message: {
                Text("اختر طريقة حذف قسم \"\(categoryToDelete ?? "")\":")
            }
        }
    }
}

// MARK: - Add/Edit Channel Sheet (مع صورة داخلية + تعدد المعلقين/السيرفرات + الحلقات)
struct AddEditChannelSheet: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var store: PanelStore
    var existingChannel: ChannelItem?
    var initialGroup: String

    @State private var name = ""
    @State private var group = ""
    @State private var logo = ""
    @State private var backdrop = ""
    @State private var url = ""
    @State private var plot = ""
    @State private var cast = ""
    @State private var type: MediaType = .live
    @State private var extraStreams: [StreamServerOption] = []
    @State private var newStreamName = ""
    @State private var newStreamURL = ""
    @State private var episodes: [SeriesEpisode] = []
    @State private var audioTrackNames: [String] = Array(repeating: "", count: 8)
    @State private var audioOnly = false
    @State private var episodeSeason = "1"
    @State private var episodeNumber = "1"
    @State private var episodeTitle = ""
    @State private var episodeURL = ""
    @State private var episodeThumbnail = ""
    @State private var previewItem: ChannelItem?

    var body: some View {
        NavigationView {
            Form {
                // صورة الغلاف/البوستر الكبيرة من الداخل
                if !logo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !backdrop.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section {
                        HStack {
                            Spacer()
                            VStack(spacing: 8) {
                                MediaArtworkView(url: !backdrop.isEmpty ? backdrop : logo, type: type, width: 150)
                                Text(name.isEmpty ? "معاينة الغلاف" : name)
                                    .font(.subheadline.bold())
                            }
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section(header: Text("1. اختر التصنيف")) {
                    Picker("النوع", selection: $type) {
                        ForEach(MediaType.allCases, id: \.self) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section(header: Text("2. القسم")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(store.groups(for: type), id: \.self) { existingGrp in
                                Button(action: { group = existingGrp }) {
                                    Text(existingGrp)
                                        .font(.caption.bold())
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(group == existingGrp ? Color.purple : Color(.systemGray5))
                                        .foregroundColor(.white)
                                        .cornerRadius(16)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    TextField("اسم القسم (مثال: الرياضية)", text: $group)
                }

                Section(header: Text("3. البيانات الأساسية والصور")) {
                    TextField("الاسم", text: $name)
                    TextField("الرابط الأساسي (.m3u8 أو .mp4)", text: $url)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                    TextField("رابط البوستر / الشعار", text: $logo)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                    TextField("رابط صورة الخلفية الداخلية (اختياري)", text: $backdrop)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                }

                // قسم تعدد الصوت/المعلقين للبث المباشر أو السيرفرات الإضافية للأفلام
                Section(header: Text("4. مصادر بث بديلة (\(extraStreams.count))")) {
                    ForEach(extraStreams) { st in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(st.name).font(.subheadline.bold())
                                Text(st.url).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer()
                        }
                    }
                    .onDelete { idx in
                        extraStreams.remove(atOffsets: idx)
                    }

                    VStack(spacing: 8) {
                        TextField("اسم المصدر البديل (مثال: سيرفر احتياطي)", text: $newStreamName)
                        TextField("رابط البث البديل", text: $newStreamURL)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                        Button {
                            let cleanU = newStreamURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !cleanU.isEmpty else { return }
                            let label = newStreamName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "مصدر بديل \(extraStreams.count + 1)"
                                : newStreamName
                            extraStreams.append(StreamServerOption(name: label, url: cleanU))
                            newStreamName = ""
                            newStreamURL = ""
                        } label: {
                            Label("إضافة مصدر بديل", systemImage: "plus.circle.fill")
                                .foregroundColor(.purple)
                        }
                    }
                }

                if type == .live {
                    Section(header: Text("أسماء مسارات الصوت التي تحددها أنت")) {
                        Text("اكتب أسماء المسارات كما تريد أن تظهر للمشاهد. الاختيار الفعلي يتم داخل مشغل كل مستخدم ولا يغيّر صوت بقية المشتركين.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        ForEach(audioTrackNames.indices, id: \.self) { index in
                            HStack {
                                TextField("اسم مسار الصوت \(index + 1)", text: $audioTrackNames[index])
                                Button(role: .destructive) {
                                    audioTrackNames.remove(at: index)
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        Button {
                            audioTrackNames.append("")
                        } label: {
                            Label("إضافة اسم مسار صوت", systemImage: "plus.circle")
                        }
                        Toggle("تشغيل القناة بوضع الصوت فقط افتراضياً", isOn: $audioOnly)
                    }
                }

                if type != .live {
                    Section(header: Text("5. تفاصيل القصة والممثلين")) {
                        TextField("الممثلين", text: $cast)
                        TextField("قصة الفيلم / المسلسل", text: $plot, axis: .vertical)
                            .lineLimit(3...6)
                    }
                }

                if type == .series {
                    Section(header: Text("6. إضافة موسم وحلقة")) {
                        HStack {
                            TextField("رقم الموسم", text: $episodeSeason)
                                .keyboardType(.numberPad)
                            TextField("رقم الحلقة", text: $episodeNumber)
                                .keyboardType(.numberPad)
                        }
                        TextField("اسم الحلقة", text: $episodeTitle)
                        TextField("رابط الحلقة المباشر", text: $episodeURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField("صورة الحلقة (اختياري)", text: $episodeThumbnail)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            let cleanEpisodeURL = episodeURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard let seasonValue = Int(episodeSeason), seasonValue > 0,
                                  let episodeValue = Int(episodeNumber), episodeValue > 0,
                                  let parsedURL = URL(string: cleanEpisodeURL),
                                  ["http", "https"].contains(parsedURL.scheme?.lowercased() ?? "") else { return }
                            let cleanTitle = episodeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            episodes.append(SeriesEpisode(
                                season: seasonValue,
                                episode: episodeValue,
                                title: cleanTitle.isEmpty ? "الحلقة \(episodeValue)" : cleanTitle,
                                thumbnail: episodeThumbnail.trimmingCharacters(in: .whitespacesAndNewlines),
                                url: cleanEpisodeURL
                            ))
                            episodes.sort {
                                $0.season == $1.season ? $0.episode < $1.episode : $0.season < $1.season
                            }
                            if url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                url = cleanEpisodeURL
                            }
                            episodeTitle = ""
                            episodeURL = ""
                            episodeThumbnail = ""
                            episodeNumber = String(episodeValue + 1)
                        } label: {
                            Label("إضافة الحلقة", systemImage: "plus.circle.fill")
                                .foregroundColor(.purple)
                        }
                        .disabled(episodeURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Section(header: Text("الحلقات والمواسم (\(episodes.count))")) {
                        if episodes.isEmpty {
                            Text("لم تتم إضافة حلقات بعد.")
                                .foregroundColor(.secondary)
                        }
                        ForEach(episodes) { ep in
                            HStack(spacing: 10) {
                                MediaArtworkView(url: ep.thumbnail.isEmpty ? logo : ep.thumbnail, type: .vod, width: 54)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("م\(ep.season) ح\(ep.episode) · \(ep.title)")
                                        .font(.subheadline.bold())
                                    if !ep.overview.isEmpty {
                                        Text(ep.overview)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(2)
                                    }
                                    Text("\(ep.servers.count) سيرفر متاح")
                                        .font(.caption2)
                                        .foregroundColor(.cyan)
                                }
                            }
                        }
                        .onDelete { offsets in
                            episodes.remove(atOffsets: offsets)
                        }
                    }
                }

                if !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section(header: Text("اختبار البث")) {
                        Button(action: {
                            previewItem = ChannelItem(
                                name: name.isEmpty ? "معاينة" : name,
                                group: group,
                                logo: logo,
                                backdrop: backdrop,
                                url: url.trimmingCharacters(in: .whitespacesAndNewlines),
                                type: type,
                                plot: plot,
                                cast: cast,
                                extraStreams: extraStreams,
                                episodes: episodes,
                                audioTrackNames: audioTrackNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
                                audioOnly: audioOnly
                            )
                        }) {
                            Label("تشغيل ومشاهدة البث الآن", systemImage: "play.rectangle.fill")
                                .foregroundColor(.green)
                        }
                    }
                }
            }
            .navigationTitle(existingChannel == nil ? "إضافة رابط جديد" : "تعديل البيانات")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("إلغاء") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("حفظ") {
                        if var edited = existingChannel {
                            edited.name = name
                            edited.group = group.isEmpty ? "عام" : group
                            edited.logo = logo
                            edited.backdrop = backdrop
                            edited.url = type == .series ? (episodes.first?.url ?? url) : url.trimmingCharacters(in: .whitespacesAndNewlines)
                            edited.type = type
                            edited.plot = plot
                            edited.cast = cast
                            edited.extraStreams = extraStreams
                            edited.episodes = episodes
                            edited.audioTrackNames = audioTrackNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                            edited.audioOnly = audioOnly
                            store.updateChannel(edited)
                        } else {
                            store.addChannel(
                                name: name,
                                group: group,
                                logo: logo,
                                backdrop: backdrop,
                                url: type == .series ? (episodes.first?.url ?? url) : url,
                                type: type,
                                plot: plot,
                                cast: cast,
                                extraStreams: extraStreams,
                                audioTrackNames: audioTrackNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
                                audioOnly: audioOnly
                            )
                        }
                        dismiss()
                    }
                    .disabled((type == .series ? episodes.first?.url ?? url : url).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let ch = existingChannel {
                    name = ch.name
                    group = ch.group
                    logo = ch.logo
                    backdrop = ch.backdrop
                    url = ch.url
                    type = ch.type
                    plot = ch.plot
                    cast = ch.cast
                    extraStreams = ch.extraStreams
                    episodes = ch.episodes
                    audioTrackNames = ch.audioTrackNames
                    audioOnly = ch.audioOnly
                } else if !initialGroup.isEmpty {
                    group = initialGroup
                }
            }
            .sheet(item: $previewItem) { item in
                StreamPlayerView(item: item)
            }
        }
    }
}

// MARK: - Tab 2: Subscriptions
struct SubscribersView: View {
    @ObservedObject var store: PanelStore
    @State private var username = ""
    @State private var password = ""
    @State private var days = 30
    @State private var alertText = ""
    @State private var showAlert = false

    var body: some View {
        NavigationView {
            VStack(spacing: 12) {
                VStack(spacing: 10) {
                    HStack {
                        TextField("اسم المستخدم", text: $username)
                            .textInputAutocapitalization(.never)
                            .padding(10).background(Color(.systemGray6)).cornerRadius(8)

                        TextField("كلمة المرور", text: $password)
                            .textInputAutocapitalization(.never)
                            .padding(10).background(Color(.systemGray6)).cornerRadius(8)

                        Button(action: generateRandomCreds) {
                            Image(systemName: "dice.fill")
                                .padding(10)
                                .background(Color(.systemGray5))
                                .cornerRadius(8)
                        }
                    }

                    HStack {
                        Text("المدة:")
                            .font(.subheadline)
                        Picker("المدة", selection: $days) {
                            Text("يوم").tag(1)
                            Text("أسبوع").tag(7)
                            Text("شهر").tag(30)
                            Text("سنة").tag(365)
                        }
                        .pickerStyle(.segmented)
                    }

                    Button(action: {
                        store.addUser(username: username, password: password, days: days)
                        username = ""; password = ""
                    }) {
                        Label("إنشاء وتوليد الاشتراك في (\(store.currentPanel.name))", systemImage: "key.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                }
                .padding()
                .background(Color(.systemGray6).opacity(0.35))
                .cornerRadius(12)
                .padding(.horizontal)

                if store.users.isEmpty {
                    Spacer()
                    Text("لا يوجد مشتركين في لوحة (\(store.currentPanel.name)) بعد.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 35)
                    Spacer()
                } else {
                    List {
                        ForEach(store.users) { u in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(u.username)
                                            .font(.headline)
                                        Text("Pass: \(u.password) • \(u.daysValid) يوم")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Button(u.isActive ? "مفعّل" : "موقوف") {
                                        store.toggleUserStatus(id: u.id)
                                    }
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(u.isActive ? Color.green.opacity(0.2) : Color.red.opacity(0.2))
                                    .foregroundColor(u.isActive ? .green : .red)
                                    .cornerRadius(8)
                                }

                                HStack(spacing: 8) {
                                    Button("نسخ Xtream") {
                                        UIPasteboard.general.string = """
                                        Host: \(store.serverURL)?panelId=\(store.currentPanelID)
                                        Username: \(u.username)
                                        Password: \(u.password)
                                        """
                                        alertText = "تم نسخ بيانات Xtream Codes!"
                                        showAlert = true
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.purple)
                                    .font(.caption)

                                    Button("نسخ رابط M3U") {
                                        UIPasteboard.general.string = "\(store.serverURL)/get.php?username=\(u.username)&password=\(u.password)&panelId=\(store.currentPanelID)"
                                        alertText = "تم نسخ رابط M3U الخاص بهذه اللوحة!"
                                        showAlert = true
                                    }
                                    .buttonStyle(.bordered)
                                    .font(.caption)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { idx in
                            store.users.remove(atOffsets: idx)
                            store.forceSaveNow()
                            store.syncToCloud()
                        }
                    }
                }
            }
            .navigationTitle("اشتراكات · \(store.currentPanel.name)")
            .alert("تم النسخ", isPresented: $showAlert) {
                Button("حسناً", role: .cancel) {}
            } message: {
                Text(alertText)
            }
        }
    }

    func generateRandomCreds() {
        let num = Int.random(in: 1000...9999)
        username = "noir\(num)"
        password = "\(Int.random(in: 100000...999999))"
    }
}

// MARK: - Tab 3: Stremio Addon Importer & IPTV Cloner
struct ToolsView: View {
    @ObservedObject var store: PanelStore
    @State private var importMode = 0
    @State private var stremioManifest = ""
    @State private var stremioLimit = 10
    @State private var xtreamHost = ""
    @State private var xtreamUser = ""
    @State private var xtreamPass = ""
    @State private var m3uLink = ""
    @State private var statusAlert = ""
    @State private var showAlert = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("سحب الأفلام والمسلسلات أو الاشتراكات")) {
                    Picker("المصدر", selection: $importMode) {
                        Text("إضافة Stremio").tag(0)
                        Text("Xtream").tag(1)
                        Text("رابط M3U").tag(2)
                    }
                    .pickerStyle(.segmented)

                    if importMode == 0 {
                        TextField("رابط الإضافة (https://.../manifest.json)", text: $stremioManifest)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)

                        Stepper("عدد العناصر لكل قسم: \(stremioLimit)", value: $stremioLimit, in: 1...50, step: 1)

                        Text("يجلب الأفلام والمسلسلات مع البوستر والوصف والحلقات والترجمات، وحتى 10 سيرفرات لكل عمل.")
                            .font(.caption2)
                            .foregroundColor(.secondary)

                        Button(action: {
                            store.importFromStremioAddon(manifestURL: stremioManifest, maxItemsPerCatalog: stremioLimit) { msg in
                                statusAlert = msg
                                showAlert = true
                            }
                        }) {
                            HStack {
                                Label("سحب الأفلام والمسلسلات الآن", systemImage: "sparkles.tv.fill")
                                if store.isSyncing { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(stremioManifest.isEmpty || store.isSyncing)

                    } else if importMode == 1 {
                        TextField("الهوست (مثال: http://line.tv:8080)", text: $xtreamHost)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                        TextField("اسم المستخدم", text: $xtreamUser)
                            .textInputAutocapitalization(.never)
                        TextField("كلمة المرور", text: $xtreamPass)
                            .textInputAutocapitalization(.never)

                        Button(action: {
                            store.importFromXtream(host: xtreamHost, username: xtreamUser, password: xtreamPass) { msg in
                                statusAlert = msg
                                showAlert = true
                            }
                        }) {
                            HStack {
                                Label("سحب اشتراك Xtream كامل", systemImage: "arrow.down.circle.fill")
                                if store.isSyncing { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(xtreamHost.isEmpty || xtreamUser.isEmpty || xtreamPass.isEmpty || store.isSyncing)

                    } else {
                        TextField("رابط اشتراك M3U المباشر (http://...)", text: $m3uLink)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)

                        Button(action: {
                            store.importFromM3UURL(m3uLink) { msg in
                                statusAlert = msg
                                showAlert = true
                            }
                        }) {
                            HStack {
                                Label("تحميل القائمة من الرابط", systemImage: "link.badge.plus")
                                if store.isSyncing { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(m3uLink.isEmpty || store.isSyncing)
                    }
                }

                // استخدام ملفك SourceManagementView الموجود لديك مباشرة
                SourceManagementView(store: store)

                Section(header: Text("المزامنة السحابية والتصدير")) {
                    Button(action: {
                        UIPasteboard.general.string = store.generateFullM3U()
                        statusAlert = "تم نسخ قائمتك كاملة بصيغة M3U."
                        showAlert = true
                    }) {
                        Label("نسخ قائمتي بصيغة M3U", systemImage: "doc.on.doc.fill")
                    }

                    Button(action: { store.syncToCloud() }) {
                        HStack {
                            Label("رفع التحديثات للسيرفر", systemImage: "icloud.and.arrow.up.fill")
                            Spacer()
                            Text(store.syncStatus).font(.caption).foregroundColor(.secondary)
                        }
                    }

                    Button(action: {
                        store.pullFromCloud()
                        statusAlert = "جاري سحب البيانات من السيرفر..."
                        showAlert = true
                    }) {
                        Label("استرجاع البيانات من السيرفر", systemImage: "icloud.and.arrow.down.fill")
                            .foregroundColor(.green)
                    }
                }
            }
            .navigationTitle("سحب اشتراك وستريمو")
            .alert("النتيجة", isPresented: $showAlert) {
                Button("حسناً", role: .cancel) {}
            } message: {
                Text(statusAlert)
            }
        }
    }
}

// MARK: - Panel Management
struct PanelManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: PanelStore
    @State private var newPanelName = ""
    @State private var renamePanelTarget: IPTVPanel?
    @State private var renameText = ""
    @State private var deletePanelTarget: IPTVPanel?
    @State private var message = ""
    @State private var showMessage = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("إنشاء لوحة مستقلة")) {
                    HStack {
                        TextField("اسم اللوحة الجديدة (مثلاً: لوحة خاصة)", text: $newPanelName)
                        Button("إنشاء") {
                            store.createPanel(name: newPanelName) { result in
                                message = result
                                showMessage = true
                                if result.hasPrefix("تم إنشاء") { newPanelName = "" }
                            }
                        }
                        .disabled(newPanelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section(header: Text("لوحاتك"), footer: Text("كل لوحة لها محتواها وأقسامها ومشتركوها ومصادرها بشكل مستقل تماماً.")) {
                    ForEach(store.panels) { panel in
                        HStack(spacing: 10) {
                            Button {
                                store.switchPanel(to: panel.id)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(panel.name)
                                            .foregroundColor(.primary)
                                        Text(panel.id == "default" ? "اللوحة الأساسية" : "لوحة مستقلة")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if store.currentPanelID == panel.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(.green)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                renamePanelTarget = panel
                                renameText = panel.name
                            } label: {
                                Image(systemName: "pencil")
                                    .foregroundColor(.purple)
                            }
                            .buttonStyle(.borderless)

                            if panel.id != "default" {
                                Button(role: .destructive) {
                                    deletePanelTarget = panel
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .navigationTitle("إدارة اللوحات")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("تم") { dismiss() }
                }
            }
            .alert("تعديل اسم اللوحة", isPresented: Binding(
                get: { renamePanelTarget != nil },
                set: { if !$0 { renamePanelTarget = nil } }
            )) {
                TextField("اسم اللوحة", text: $renameText)
                Button("حفظ") {
                    guard let target = renamePanelTarget else { return }
                    store.renamePanel(id: target.id, name: renameText) { result in
                        message = result
                        showMessage = true
                    }
                    renamePanelTarget = nil
                }
                Button("إلغاء", role: .cancel) { renamePanelTarget = nil }
            }
            .confirmationDialog("حذف اللوحة؟", isPresented: Binding(
                get: { deletePanelTarget != nil },
                set: { if !$0 { deletePanelTarget = nil } }
            ), titleVisibility: .visible) {
                Button("حذف اللوحة ومحتوياتها", role: .destructive) {
                    guard let target = deletePanelTarget else { return }
                    store.deletePanel(id: target.id) { result in
                        message = result
                        showMessage = true
                    }
                    deletePanelTarget = nil
                }
                Button("إلغاء", role: .cancel) { deletePanelTarget = nil }
            } message: {
                Text("سيتم حذف محتوى ومشتركي ومصادر هذه اللوحة نهائياً.")
            }
            .alert("النتيجة", isPresented: $showMessage) {
                Button("حسناً", role: .cancel) { }
            } message: {
                Text(message)
            }
        }
    }
}


struct AudioLibraryView: View {
    @State private var urlText = ""
    @State private var title = ""
    @State private var player: AVPlayer?
    @State private var currentURL = ""
    @State private var errorText = ""

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("تشغيل رابط صوتي")) {
                    TextField("اسم المقطع (اختياري)", text: $title)
                    TextField("رابط MP3 / M4A / AAC / WAV / FLAC / OGG أو بث صوتي", text: $urlText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button {
                        playAudio()
                    } label: {
                        Label("تشغيل الصوت فقط", systemImage: "play.fill")
                    }
                    .disabled(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !errorText.isEmpty {
                        Text(errorText).font(.caption).foregroundColor(.red)
                    }
                }
                if !currentURL.isEmpty {
                    Section(header: Text("المشغل")) {
                        HStack(spacing: 12) {
                            Image(systemName: "waveform")
                                .font(.largeTitle)
                                .foregroundColor(.purple)
                            VStack(alignment: .leading) {
                                Text(title.isEmpty ? "مقطع صوتي" : title).font(.headline)
                                Text("وضع صوت فقط — لا يتم عرض الفيديو")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                        HStack {
                            Button { player?.play() } label: { Label("تشغيل", systemImage: "play.fill") }
                            Button { player?.pause() } label: { Label("إيقاف مؤقت", systemImage: "pause.fill") }
                            Button {
                                player?.pause()
                                player = nil
                                currentURL = ""
                            } label: { Label("إيقاف", systemImage: "stop.fill") }
                        }
                    }
                }
            }
            .navigationTitle("الصوتيات")
            .onDisappear { player?.pause() }
        }
    }

    private func playAudio() {
        let clean = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: clean), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            errorText = "أدخل رابط HTTP أو HTTPS صالحاً."
            return
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.pause()
        player = AVPlayer(url: url)
        currentURL = clean
        errorText = ""
        player?.play()
    }
}

// MARK: - Helper Views & Enhanced Stream Player
struct StatBox: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline.bold())
                .foregroundColor(color)
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.systemGray6).opacity(0.4))
        .cornerRadius(10)
    }
}

struct StreamPlayerView: View {
    let item: ChannelItem
    @State private var player: AVPlayer?
    @State private var currentStreamURL: String = ""
    @State private var selectedEpisodeIndex: Int = 0
    @State private var playerError: String?
    @State private var isAudioOnly = false
    @State private var audioTrackOptions: [AVMediaSelectionOption] = []
    @State private var selectedAudioIndex = 0

    var availableStreams: [StreamServerOption] {
        if item.type == .series, !item.episodes.isEmpty, item.episodes.indices.contains(selectedEpisodeIndex) {
            let ep = item.episodes[selectedEpisodeIndex]
            return ep.servers.isEmpty ? [StreamServerOption(name: "الرابط الأساسي", url: ep.url)] : ep.servers
        }
        var list = [StreamServerOption(name: "المصدر الأساسي", url: item.url)]
        for extra in item.extraStreams where extra.url != item.url {
            list.append(extra)
        }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let player {
                    if isAudioOnly {
                        VStack(spacing: 12) {
                            MediaArtworkView(url: item.logo, type: item.type, width: 112)
                            Text("تشغيل صوت فقط").font(.headline).foregroundColor(.white)
                            Text(item.name).font(.caption).foregroundColor(.white.opacity(0.75))
                        }
                    } else {
                        VideoPlayer(player: player)
                    }
                }
                if let playerError {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.yellow)
                            .font(.title)
                        Text(playerError)
                            .font(.caption)
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                    .padding()
                    .background(Color.black.opacity(0.8))
                    .cornerRadius(12)
                }
            }
            .frame(height: 260)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        MediaArtworkView(url: item.logo, type: item.type, width: 60)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                                .font(.headline)
                            if !item.plot.isEmpty {
                                Text(item.plot)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    Toggle("صوت فقط لهذا التشغيل", isOn: $isAudioOnly)
                        .tint(.purple)
                    if !audioTrackOptions.isEmpty {
                        Text("مسار الصوت")
                            .font(.subheadline.bold())
                        Picker("مسار الصوت", selection: $selectedAudioIndex) {
                            ForEach(audioTrackOptions.indices, id: \.self) { index in
                                Text(index < item.audioTrackNames.count && !item.audioTrackNames[index].isEmpty
                                     ? item.audioTrackNames[index]
                                     : (audioTrackOptions[index].displayName.isEmpty ? "مسار الصوت \(index + 1)" : audioTrackOptions[index].displayName))
                                    .tag(index)
                            }
                        }
                        .onChange(of: selectedAudioIndex) { _, newValue in
                            selectAudioTrack(at: newValue)
                        }
                    }

                    // أزرار تبديل المعلقين أو السيرفرات
                    if availableStreams.count > 1 {
                        Text(item.type == .live ? "اختر المعلق / الصوت:" : "اختر السيرفر (\(availableStreams.count)):")
                            .font(.subheadline.bold())

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(availableStreams) { st in
                                    Button {
                                        playStream(urlString: st.url)
                                    } label: {
                                        Text([st.name, st.quality, st.language].filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.caption.bold())
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(currentStreamURL == st.url ? Color.purple : Color(.systemGray5))
                                            .foregroundColor(.white)
                                            .cornerRadius(10)
                                    }
                                }
                            }
                        }
                    }

                    // قائمة الحلقات للمسلسلات
                    if item.type == .series && !item.episodes.isEmpty {
                        Text("الحلقات (\(item.episodes.count)):")
                            .font(.subheadline.bold())

                        ForEach(Array(item.episodes.enumerated()), id: \.element.id) { idx, ep in
                            Button {
                                selectedEpisodeIndex = idx
                                playStream(urlString: ep.url)
                            } label: {
                                HStack(spacing: 10) {
                                    MediaArtworkView(url: ep.thumbnail.isEmpty ? item.logo : ep.thumbnail, type: .vod, width: 52)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("الموسم \(ep.season) - الحلقة \(ep.episode): \(ep.title)")
                                            .font(.caption.bold())
                                            .foregroundColor(.primary)
                                        if !ep.overview.isEmpty {
                                            Text(ep.overview)
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    Spacer()
                                    if selectedEpisodeIndex == idx {
                                        Image(systemName: "play.circle.fill")
                                            .foregroundColor(.green)
                                    }
                                }
                                .padding(8)
                                .background(selectedEpisodeIndex == idx ? Color.purple.opacity(0.2) : Color(.systemGray6).opacity(0.4))
                                .cornerRadius(10)
                            }
                        }
                    }
                }
                .padding()
            }
        }
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            isAudioOnly = item.audioOnly
            let initialURL = (item.type == .series ? item.episodes.first?.url : nil) ?? item.url
            playStream(urlString: initialURL)
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private func playStream(urlString: String) {
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: clean) else {
            playerError = "رابط البث غير صالح"
            return
        }
        playerError = nil
        currentStreamURL = clean

        // تمرير User-Agent مناسب لـ IPTV لأن سيرفرات البث ترفض مشغل أبل الافتراضي بدونه
        let headers = [
            "User-Agent": "VLC/3.0.18 LibVLC/3.0.18"
        ]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let playerItem = AVPlayerItem(asset: asset)
        Task {
            do {
                let group = try await asset.loadMediaSelectionGroup(for: .audible)
                await MainActor.run {
                    self.audioTrackOptions = group?.options ?? []
                    self.selectedAudioIndex = 0
                    if let group, let first = group.options.first {
                        playerItem.select(first, in: group)
                    }
                }
            } catch {
                await MainActor.run { self.audioTrackOptions = [] }
            }
        }

        if player == nil {
            let p = AVPlayer(playerItem: playerItem)
            self.player = p
            p.play()
        } else {
            player?.replaceCurrentItem(with: playerItem)
            player?.play()
        }
    }
    private func selectAudioTrack(at index: Int) {
        guard let currentItem = player?.currentItem,
              let group = currentItem.asset.mediaSelectionGroup(forMediaCharacteristic: .audible),
              audioTrackOptions.indices.contains(index) else { return }
        currentItem.select(audioTrackOptions[index], in: group)
    }

}
