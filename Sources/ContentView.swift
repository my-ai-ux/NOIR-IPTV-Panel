import SwiftUI
import AVKit
import UIKit

@main
struct NOIRPanelApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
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

struct SeriesEpisode: Codable, Equatable, Identifiable {
    var id = UUID()
    var season: Int
    var episode: Int
    var title: String
    var url: String
}

struct ChannelItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var group: String
    var logo: String
    var url: String
    var type: MediaType = .live
    var health: StreamHealth = .unknown
    var pingMs: Int? = nil
    var plot: String = ""
    var cast: String = ""
    var rating: String = ""
    var year: String = ""
    var episodes: [SeriesEpisode] = []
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
    @Published var savedCategories: [String] = ["الرياضية", "قنوات عامة", "أفلام", "مسلسلات"] { didSet { if !isLoadingLocal { save() } } }
    @Published var sources: [PanelSource] = [] { didSet { if !isLoadingLocal { save() } } }
    @Published var panels: [IPTVPanel] = [IPTVPanel(id: "default", name: "الرئيسية")]
    @Published var currentPanelID = "default"
    @Published var isSyncing = false
    @Published var syncStatus = "جاهز للمزامنة"
    @Published var panelStatus = ""

    private var isLoadingLocal = false
    let serverURL = "https://noir-server.mkdos101.workers.dev"

    // لا تضع مفتاح Cloudflare الحقيقي داخل تطبيق منشور؛ هذا مكان الإعداد الحالي فقط.
    let adminKey = "ADD_YOUR_ROTATED_ADMIN_KEY_HERE"

    init() {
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

    func fetchPanels() {
        guard let request = authorizedRequest(path: "/api/panels") else {
            panelStatus = "مفتاح الإدارة غير مضبوط داخل التطبيق"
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
                    self.panelStatus = "تعذر تحميل اللوحات من السيرفر"
                    return
                }
                let loaded = rows.compactMap { row -> IPTVPanel? in
                    guard let id = row["id"] as? String,
                          let name = row["name"] as? String else { return nil }
                    return IPTVPanel(id: id, name: name, createdAt: row["createdAt"] as? String ?? "")
                }
                if !loaded.isEmpty { self.panels = loaded }
                if !self.panels.contains(where: { $0.id == self.currentPanelID }) {
                    self.switchPanel(to: "default", pull: false)
                }
                self.panelStatus = "\(self.panels.count) لوحة"
            }
        }.resume()
    }

    func createPanel(name: String, completion: @escaping (String) -> Void) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { completion("اكتب اسم اللوحة أولاً"); return }
        guard let request = authorizedRequest(path: "/api/panels", method: "POST", body: ["name": clean]) else {
            completion("مفتاح الإدارة غير مضبوط داخل التطبيق"); return
        }
        URLSession.shared.dataTask(with: request) { data, response, error in
            Task { @MainActor in
                guard let data, let http = response as? HTTPURLResponse, http.statusCode == 200,
                      error == nil,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let row = json["panel"] as? [String: Any],
                      let id = row["id"] as? String,
                      let name = row["name"] as? String else {
                    completion("فشل إنشاء اللوحة. تحقق من الاتصال أو اسم اللوحة."); return
                }
                let panel = IPTVPanel(id: id, name: name, createdAt: row["createdAt"] as? String ?? "")
                self.panels.append(panel)
                self.switchPanel(to: id, pull: false)
                completion("تم إنشاء اللوحة وفتحها")
            }
        }.resume()
    }

    func renamePanel(id: String, name: String, completion: @escaping (String) -> Void) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { completion("اسم اللوحة مطلوب"); return }
        guard let request = authorizedRequest(path: "/api/panels/\(id)", method: "PUT", body: ["name": clean]) else {
            completion("مفتاح الإدارة غير مضبوط داخل التطبيق"); return
        }
        URLSession.shared.dataTask(with: request) { data, response, error in
            Task { @MainActor in
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, error == nil else {
                    completion("تعذر تعديل اسم اللوحة"); return
                }
                if let index = self.panels.firstIndex(where: { $0.id == id }) { self.panels[index].name = clean }
                completion("تم تعديل اسم اللوحة")
            }
        }.resume()
    }

    func deletePanel(id: String, completion: @escaping (String) -> Void) {
        guard id != "default" else { completion("لا يمكن حذف اللوحة الرئيسية"); return }
        guard let request = authorizedRequest(path: "/api/panels/\(id)", method: "DELETE") else {
            completion("مفتاح الإدارة غير مضبوط داخل التطبيق"); return
        }
        URLSession.shared.dataTask(with: request) { _, response, error in
            Task { @MainActor in
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, error == nil else {
                    completion("تعذر حذف اللوحة"); return
                }
                self.panels.removeAll { $0.id == id }
                if self.currentPanelID == id { self.switchPanel(to: "default", pull: false) }
                completion("تم حذف اللوحة")
            }
        }.resume()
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
        if pull { pullFromCloud() }
    }

    var allAvailableGroups: [String] {
        let fromChannels = channels.map { $0.group }
        return Array(Set(savedCategories + fromChannels)).filter { !$0.isEmpty }.sorted()
    }

    func registerCategory(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty && !savedCategories.contains(clean) {
            savedCategories.append(clean)
        }
    }

    func renameCategory(oldName: String, newName: String) {
        let cleanNew = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanNew.isEmpty, cleanNew != oldName else { return }

        if let idx = savedCategories.firstIndex(of: oldName) {
            savedCategories[idx] = cleanNew
        } else if !savedCategories.contains(cleanNew) {
            savedCategories.append(cleanNew)
        }

        for i in channels.indices {
            if channels[i].group == oldName {
                channels[i].group = cleanNew
            }
        }
        syncToCloud()
    }

    func deleteCategory(_ categoryName: String, deleteChannelsInside: Bool) {
        savedCategories.removeAll { $0 == categoryName }
        if deleteChannelsInside {
            channels.removeAll { $0.group == categoryName }
        } else {
            for i in channels.indices {
                if channels[i].group == categoryName {
                    channels[i].group = "عام"
                }
            }
            if !channels.filter({ $0.group == "عام" }).isEmpty {
                registerCategory("عام")
            }
        }
        syncToCloud()
    }

    func addChannel(name: String, group: String, logo: String, url: String, type: MediaType, plot: String = "", cast: String = "") {
        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty else { return }
        let finalGroup = group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "عام" : group.trimmingCharacters(in: .whitespacesAndNewlines)
        registerCategory(finalGroup)

        let item = ChannelItem(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "عنصر جديد" : name,
            group: finalGroup,
            logo: logo.trimmingCharacters(in: .whitespacesAndNewlines),
            url: cleanURL,
            type: type,
            plot: plot,
            cast: cast
        )
        channels.insert(item, at: 0)
        checkStreamHealth(id: item.id)
        syncToCloud()
    }

    func updateChannel(_ updated: ChannelItem) {
        if let idx = channels.firstIndex(where: { $0.id == updated.id }) {
            registerCategory(updated.group)
            channels[idx] = updated
            checkStreamHealth(id: updated.id)
            syncToCloud()
        }
    }

    // سحب الأفلام والمسلسلات من إضافة Stremio مع فاصل زمني آمن لحماية حساب TorBox / Debrid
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
                        try? await Task.sleep(nanoseconds: 600_000_000)

                        guard let itemId = meta["id"] as? String,
                              let itemName = meta["name"] as? String else { continue }

                        var poster = meta["poster"] as? String ?? ""
                        var plot = meta["description"] as? String ?? ""
                        var castList = (meta["cast"] as? [String])?.joined(separator: "، ") ?? ""
                        var rating = meta["imdbRating"] as? String ?? ""
                        var year = meta["releaseInfo"] as? String ?? ""

                        var fetchedEpisodes: [SeriesEpisode] = []
                        if let metaURL = URL(string: "\(baseURL)/meta/\(type)/\(itemId).json"),
                           let (metaData, _) = try? await URLSession.shared.data(from: metaURL),
                           let metaWrapper = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any],
                           let fullMeta = metaWrapper["meta"] as? [String: Any] {

                            if let p = fullMeta["poster"] as? String, !p.isEmpty { poster = p }
                            if let d = fullMeta["description"] as? String, !d.isEmpty { plot = d }
                            if let c = fullMeta["cast"] as? [String], !c.isEmpty { castList = c.joined(separator: "، ") }
                            if let r = fullMeta["imdbRating"] as? String, !r.isEmpty { rating = r }
                            if let y = fullMeta["releaseInfo"] as? String, !y.isEmpty { year = y }

                            if type == "series", let videos = fullMeta["videos"] as? [[String: Any]] {
                                for vid in videos.prefix(25) {
                                    try? await Task.sleep(nanoseconds: 400_000_000)
                                    guard let vidId = vid["id"] as? String else { continue }
                                    let seasonNum = vid["season"] as? Int ?? 1
                                    let epNum = vid["episode"] as? Int ?? 1
                                    let epTitle = vid["title"] as? String ?? "الحلقة \(epNum)"

                                    if let epStreamURL = URL(string: "\(baseURL)/stream/series/\(vidId).json"),
                                       let (sData, _) = try? await URLSession.shared.data(from: epStreamURL),
                                       let sJson = try? JSONSerialization.jsonObject(with: sData) as? [String: Any],
                                       let streams = sJson["streams"] as? [[String: Any]],
                                       let direct = streams.first(where: {
                                           ($0["infoHash"] == nil) && (($0["url"] as? String)?.hasPrefix("http") == true)
                                       })?["url"] as? String {
                                        fetchedEpisodes.append(SeriesEpisode(season: seasonNum, episode: epNum, title: epTitle, url: direct))
                                    }
                                }
                            }
                        }

                        if type == "movie" {
                            if let streamURL = URL(string: "\(baseURL)/stream/movie/\(itemId).json"),
                               let (streamData, _) = try? await URLSession.shared.data(from: streamURL),
                               let streamJson = try? JSONSerialization.jsonObject(with: streamData) as? [String: Any],
                               let streams = streamJson["streams"] as? [[String: Any]],
                               let directLink = streams.first(where: {
                                   ($0["infoHash"] == nil) && (($0["url"] as? String)?.hasPrefix("http") == true)
                               })?["url"] as? String {

                                let groupTitle = "\(addonName) - \(catName)"
                                self.registerCategory(groupTitle)
                                let newMovie = ChannelItem(
                                    name: itemName,
                                    group: groupTitle,
                                    logo: poster,
                                    url: directLink,
                                    type: .vod,
                                    plot: plot,
                                    cast: castList,
                                    rating: rating,
                                    year: year
                                )
                                self.channels.insert(newMovie, at: 0)
                                addedCount += 1
                            }
                        } else if type == "series" && !fetchedEpisodes.isEmpty {
                            let groupTitle = "\(addonName) - \(catName)"
                            self.registerCategory(groupTitle)
                            let newSeries = ChannelItem(
                                name: itemName,
                                group: groupTitle,
                                logo: poster,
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

                self.isSyncing = false
                if addedCount > 0 {
                    self.saveSource(PanelSource(name: addonName, type: "Stremio", url: clean))
                    self.syncToCloud()
                    completion("تم سحب \(addedCount) فيلم/مسلسل بأمان تام ورفعها للسيرفر!")
                } else {
                    completion("لم يتم العثور على روابط مباشرة (تأكد من تفعيل خيار منع التورنت / Debrid في إعدادات الإضافة).")
                }
            } catch {
                self.isSyncing = false
                completion("حدث خطأ أثناء الاتصال بالإضافة.")
            }
        }
    }

    // تحليل M3U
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
                registerCategory(currentGroup)
                let detectedType: MediaType
                if trimmed.contains("/movie/") || trimmed.hasSuffix(".mp4") || trimmed.hasSuffix(".mkv") {
                    detectedType = .vod
                } else if trimmed.contains("/series/") {
                    detectedType = .series
                } else {
                    detectedType = defaultType
                }

                let item = ChannelItem(
                    name: currentName.isEmpty ? "قناة \(importedCount + 1)" : currentName,
                    group: currentGroup,
                    logo: currentLogo,
                    url: trimmed,
                    type: detectedType
                )
                channels.append(item)
                importedCount += 1
                currentName = ""
                currentLogo = ""
            }
        }
        if importedCount > 0 { syncToCloud() }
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

        let m3uLink = "\(cleanHost)/get.php?username=\(u)&password=\(p)&type=m3u_plus&output=ts"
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
              let url = URL(string: channels[index].url) else { return }

        channels[index].health = .checking
        let startTime = Date()

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { _, response, error in
            let elapsed = Int(Date().timeIntervalSince(startTime) * 1000)
            Task { @MainActor in
                guard let idx = self.channels.firstIndex(where: { $0.id == id }) else { return }
                if let http = response as? HTTPURLResponse, (200...399).contains(http.statusCode), error == nil {
                    self.channels[idx].health = .online
                    self.channels[idx].pingMs = elapsed
                } else {
                    self.channels[idx].health = .offline
                    self.channels[idx].pingMs = nil
                }
            }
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

    func addUser(username: String, password: String, days: Int) {
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, !p.isEmpty else { return }
        users.insert(SubUser(username: u, password: p, daysValid: days), at: 0)
        syncToCloud()
    }

    func toggleUserStatus(id: UUID) {
        if let idx = users.firstIndex(where: { $0.id == id }) {
            users[idx].isActive.toggle()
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
        syncToCloud()
    }

    func deleteSource(id: UUID) {
        sources.removeAll { $0.id == id }
        syncToCloud()
    }

    func syncToCloud() {
        guard let request = authorizedRequest(path: "/api/sync", method: "POST", body: [
            "panelId": currentPanelID,
            "channels": channels.map { ch in
                [
                    "name": ch.name, "group": ch.group, "logo": ch.logo,
                    "url": ch.url, "type": ch.type.serverCode,
                    "plot": ch.plot, "cast": ch.cast, "rating": ch.rating,
                    "year": ch.year,
                    "episodes": ch.episodes.map { [
                        "season": $0.season, "episode": $0.episode,
                        "title": $0.title, "url": $0.url
                    ] }
                ] as [String: Any]
            },
            // نرسل الموقوفين أيضاً حتى لا تختفي حساباتهم من السيرفر.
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
            syncStatus = "مفتاح الإدارة غير مضبوط داخل التطبيق"
            return
        }
        isSyncing = true
        syncStatus = "جاري رفع لوحة \(currentPanel.name)..."
        URLSession.shared.dataTask(with: request) { data, response, error in
            Task { @MainActor in
                self.isSyncing = false
                if let http = response as? HTTPURLResponse, http.statusCode == 200, error == nil {
                    self.syncStatus = "تم تحديث \(self.currentPanel.name) ✓"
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
            syncStatus = "مفتاح الإدارة غير مضبوط داخل التطبيق"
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
                        let typeStr = dict["type"] as? String ?? "live"
                        let plot = dict["plot"] as? String ?? ""
                        let cast = dict["cast"] as? String ?? ""
                        let rating = dict["rating"] as? String ?? ""
                        let year = dict["year"] as? String ?? ""
                        let episodes = (dict["episodes"] as? [[String: Any]] ?? []).compactMap { item -> SeriesEpisode? in
                            guard let episodeURL = item["url"] as? String else { return nil }
                            return SeriesEpisode(
                                season: item["season"] as? Int ?? 1,
                                episode: item["episode"] as? Int ?? 1,
                                title: item["title"] as? String ?? "حلقة",
                                url: episodeURL
                            )
                        }
                        return ChannelItem(
                            name: name, group: group, logo: logo, url: streamUrl,
                            type: MediaType.fromServer(typeStr), plot: plot,
                            cast: cast, rating: rating, year: year, episodes: episodes
                        )
                    }
                }

                if let rawUsers = json["users"] as? [[String: Any]] {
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

                self.savedCategories = Array(Set(self.channels.map { $0.group } + ["الرياضية", "قنوات عامة", "أفلام", "مسلسلات"])).sorted()
                self.isLoadingLocal = false
                self.save()
                self.syncStatus = "تم استرجاع لوحة \(self.currentPanel.name) ✓"
            }
        }.resume()
    }

    func generateFullM3U() -> String {
        var text = "#EXTM3U\n"
        for ch in channels {
            text += "#EXTINF:-1 tvg-logo=\"\(ch.logo)\" group-title=\"\(ch.group)\",\(ch.name)\n\(ch.url)\n"
        }
        return text
    }

    private func save() {
        let defaults = UserDefaults.standard
        let suffix = currentPanelID
        if let data = try? JSONEncoder().encode(channels) {
            defaults.set(data, forKey: "noir_v5_channels_\(suffix)")
            if suffix == "default" { defaults.set(data, forKey: "noir_v4_channels") }
        }
        if let data = try? JSONEncoder().encode(users) {
            defaults.set(data, forKey: "noir_v5_users_\(suffix)")
            if suffix == "default" { defaults.set(data, forKey: "noir_v4_users") }
        }
        if let data = try? JSONEncoder().encode(sources) {
            defaults.set(data, forKey: "noir_v5_sources_\(suffix)")
        }
        defaults.set(savedCategories, forKey: "noir_v5_cats_\(suffix)")
        if suffix == "default" { defaults.set(savedCategories, forKey: "noir_v4_cats") }
    }

    private func load() {
        currentPanelID = UserDefaults.standard.string(forKey: "noir_v5_current_panel") ?? "default"
        loadPanelData(id: currentPanelID)
    }

    private func loadPanelData(id: String) {
        isLoadingLocal = true
        let defaults = UserDefaults.standard
        let channelKey = "noir_v5_channels_\(id)"
        let userKey = "noir_v5_users_\(id)"
        let sourceKey = "noir_v5_sources_\(id)"
        let categoryKey = "noir_v5_cats_\(id)"

        let channelData = defaults.data(forKey: channelKey) ?? (id == "default" ? defaults.data(forKey: "noir_v4_channels") : nil)
        let userData = defaults.data(forKey: userKey) ?? (id == "default" ? defaults.data(forKey: "noir_v4_users") : nil)
        let categoryData = defaults.stringArray(forKey: categoryKey) ?? (id == "default" ? defaults.stringArray(forKey: "noir_v4_cats") : nil)

        channels = channelData.flatMap { try? JSONDecoder().decode([ChannelItem].self, from: $0) } ?? []
        users = userData.flatMap { try? JSONDecoder().decode([SubUser].self, from: $0) } ?? []
        sources = defaults.data(forKey: sourceKey).flatMap { try? JSONDecoder().decode([PanelSource].self, from: $0) } ?? []
        savedCategories = categoryData ?? ["الرياضية", "قنوات عامة", "أفلام", "مسلسلات"]
        isLoadingLocal = false
        save()
    }
}

// MARK: - Main Tab View
struct ContentView: View {
    @StateObject private var store = PanelStore()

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
        }
        .accentColor(Color(red: 0.65, green: 0.35, blue: 0.98))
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
    @State private var playingURL: URL?
    @State private var showPanelManager = false

    var typeFilters: [String] {
        ["الكل", MediaType.live.rawValue, MediaType.vod.rawValue, MediaType.series.rawValue]
    }

    var groups: [String] {
        ["الكل"] + store.allAvailableGroups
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
                        Text("لا يوجد محتوى في هذا القسم")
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
                                // صورة البوستر أو شعار القناة داخل قائمة الإدارة
                                MediaArtworkView(url: ch.logo, type: ch.type, width: 68)

                                VStack {
                                    Circle()
                                        .fill(healthColor(ch.health))
                                        .frame(width: 10, height: 10)
                                    if let ms = ch.pingMs {
                                        Text("\(ms)ms")
                                            .font(.system(size: 9))
                                            .foregroundColor(.secondary)
                                    }
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(ch.name)
                                        .font(.headline)
                                    if !ch.plot.isEmpty {
                                        Text(ch.plot)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    HStack(spacing: 6) {
                                        Text(ch.group)
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.purple.opacity(0.25))
                                            .cornerRadius(4)
                                        Text(ch.type.rawValue)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                        if !ch.episodes.isEmpty {
                                            Text("(\(ch.episodes.count) حلقة)")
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

                                if let streamURL = URL(string: ch.url) {
                                    Button(action: { playingURL = streamURL }) {
                                        Image(systemName: "play.circle.fill")
                                            .font(.title2)
                                            .foregroundColor(.green)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { editingChannel = ch }
                        }
                        .onDelete { offsets in
                            let idsToDelete = offsets.map { filteredChannels[$0].id }
                            store.channels.removeAll { idsToDelete.contains($0.id) }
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
            .sheet(item: $playingURL) { url in
                StreamPlayerView(url: url)
            }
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
    @State private var categoryToRename: String?
    @State private var renameText = ""
    @State private var categoryToDelete: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("إنشاء قسم جديد")) {
                    HStack {
                        TextField("اسم القسم (مثال: الرياضية، وثائقي)", text: $newCatName)
                        Button("إضافة") {
                            store.registerCategory(newCatName)
                            newCatName = ""
                        }
                        .disabled(newCatName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                Section(header: Text("الأقسام الحالية (اضغط لتغيير الاسم أو اسحب للحذف)")) {
                    ForEach(store.allAvailableGroups, id: \.self) { cat in
                        HStack {
                            Text(cat)
                            Spacer()
                            Text("\(store.channels.filter { $0.group == cat }.count) عنصر")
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
                        let items = store.allAvailableGroups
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
                        store.renameCategory(oldName: old, newName: cleanNew)
                        if selectedGroup == old && !cleanNew.isEmpty {
                            selectedGroup = cleanNew
                        }
                    }
                    categoryToRename = nil
                }
                Button("إلغاء", role: .cancel) { categoryToRename = nil }
            } message: {
                Text("سيتم تحديث اسم القسم في جميع العناصر المرتبطة به وعلى السيرفر تلقائياً.")
            }
            .confirmationDialog("حذف القسم", isPresented: Binding(
                get: { categoryToDelete != nil },
                set: { if !$0 { categoryToDelete = nil } }
            ), titleVisibility: .visible) {
                Button("حذف القسم مع جميع المحتوى بداخله", role: .destructive) {
                    if let target = categoryToDelete {
                        store.deleteCategory(target, deleteChannelsInside: true)
                        if selectedGroup == target { selectedGroup = "الكل" }
                    }
                    categoryToDelete = nil
                }
                Button("حذف القسم فقط ونقل المحتوى إلى (عام)") {
                    if let target = categoryToDelete {
                        store.deleteCategory(target, deleteChannelsInside: false)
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

// MARK: - Add/Edit Channel Sheet
struct AddEditChannelSheet: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var store: PanelStore
    var existingChannel: ChannelItem?
    var initialGroup: String

    @State private var name = ""
    @State private var group = ""
    @State private var logo = ""
    @State private var url = ""
    @State private var plot = ""
    @State private var cast = ""
    @State private var type: MediaType = .live
    @State private var previewURL: URL?

    var body: some View {
        NavigationView {
            Form {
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
                            ForEach(store.allAvailableGroups, id: \.self) { existingGrp in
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

                Section(header: Text("3. البيانات الأساسية")) {
                    TextField("الاسم", text: $name)
                    TextField("رابط البث (.m3u8 أو .mp4)", text: $url)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                    TextField("رابط البوستر / الشعار (اختياري)", text: $logo)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)

                    // معاينة مباشرة تتغير تلقائياً مع تعديل رابط الصورة
                    if !logo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        HStack {
                            Spacer()
                            VStack(spacing: 8) {
                                MediaArtworkView(url: logo, type: type, width: 120)
                                Text("معاينة الصورة")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    }
                }

                if type != .live {
                    Section(header: Text("4. تفاصيل الفيلم أو المسلسل (تظهر في المشغل)")) {
                        TextField("الممثلين (مثال: Tom Cruise, ...)", text: $cast)
                        TextField("قصة الفيلم / الوصف", text: $plot)
                    }
                }

                if let validURL = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)), !url.isEmpty {
                    Section(header: Text("اختبار البث")) {
                        Button(action: { previewURL = validURL }) {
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
                            edited.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
                            edited.type = type
                            edited.plot = plot
                            edited.cast = cast
                            store.updateChannel(edited)
                        } else {
                            store.addChannel(name: name, group: group, logo: logo, url: url, type: type, plot: plot, cast: cast)
                        }
                        dismiss()
                    }
                    .disabled(url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let ch = existingChannel {
                    name = ch.name
                    group = ch.group
                    logo = ch.logo
                    url = ch.url
                    type = ch.type
                    plot = ch.plot
                    cast = ch.cast
                } else if !initialGroup.isEmpty {
                    group = initialGroup
                }
            }
            .sheet(item: $previewURL) { u in
                StreamPlayerView(url: u)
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
                        Label("إنشاء وتوليد الاشتراك", systemImage: "key.fill")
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
                    Text("لا يوجد مشتركين بعد. أنشئ أول اشتراك من الأعلى ليظهر لك رابط M3U وبيانات Xtream.")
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
                                        Host: \(store.serverURL)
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
                                        UIPasteboard.general.string = "\(store.serverURL)/get.php?username=\(u.username)&password=\(u.password)"
                                        alertText = "تم نسخ رابط M3U المباشر!"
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
                            store.syncToCloud()
                        }
                    }
                }
            }
            .navigationTitle("توليد الاشتراكات")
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
    @State private var stremioLimit = 15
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

                        Stepper("عدد العناصر لكل قسم: \(stremioLimit)", value: $stremioLimit, in: 5...50, step: 5)

                        Text("يجلب الأفلام والمسلسلات فقط مع البوستر، الوصف، الممثلين، والحلقات بفاصل زمني آمن لحماية حساب TorBox.")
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

                Section(header: Text("المصادر المحفوظة في هذه اللوحة")) {
                    if store.sources.isEmpty {
                        Text("لا توجد مصادر محفوظة في هذه اللوحة بعد.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(store.sources) { source in
                            HStack(spacing: 10) {
                                Image(systemName: source.type == "Stremio" ? "sparkles.tv" : "link")
                                    .foregroundColor(.purple)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(source.name).font(.subheadline.bold())
                                    Text(source.type + " · " + (source.host.isEmpty ? source.url : source.host))
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    store.deleteSource(id: source.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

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
                        TextField("اسم اللوحة الجديدة", text: $newPanelName)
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

                Section(header: Text("لوحاتك"), footer: Text("كل لوحة لها محتواها وأقسامها ومشتركوها ومصادرها بشكل مستقل.")) {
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

                Section {
                    HStack {
                        Text("حالة اللوحات")
                        Spacer()
                        Text(store.panelStatus.isEmpty ? "—" : store.panelStatus)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Button {
                        store.fetchPanels()
                    } label: {
                        Label("تحديث قائمة اللوحات", systemImage: "arrow.clockwise")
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
                Text("سيتم حذف محتوى ومشتركي ومصادر هذه اللوحة من السيرفر نهائياً.")
            }
            .alert("النتيجة", isPresented: $showMessage) {
                Button("حسناً", role: .cancel) { }
            } message: {
                Text(message)
            }
        }
    }
}

// MARK: - Helper Views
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
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Color.black.edgesIgnoringSafeArea(.all)
            if let player = player {
                VideoPlayer(player: player)
                    .edgesIgnoringSafeArea(.all)
            }
        }
        .onAppear {
            let p = AVPlayer(url: url)
            self.player = p
            p.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}

extension URL: Identifiable {
    public var id: String { absoluteString }
}
