import SwiftUI
import UIKit
import Foundation

@MainActor
final class TitleModel: ObservableObject {
    var ref = MediaRef(id: 0, kind: .anime)
    @Published var detail: MediaDetail?
    @Published var error: String?
    @Published var busy = false
    @Published var roles: [Role] = []
    @Published var similar: [Media] = []
    @Published var extras: MediaExtras?
    @Published var related: [RelatedItem] = []
    @Published var videos: [VideoItem] = []
    @Published var screenshots: [Screenshot] = []
    @Published var franchise: [FranchiseNode] = []
    @Published var nodePosters: [Int: PosterURLs] = [:]

    func load(_ ref: MediaRef) async {
        self.ref = ref
        error = nil
        let base = "\(ref.kind.rawValue)-\(ref.id)"
        let detailKey = DiskCache.userKey("detail-\(base)")
        if detail == nil {
            detail = DiskCache.load(MediaDetail.self, key: detailKey)
            roles = DiskCache.load([Role].self, key: "roles-\(base)") ?? []
            similar = DiskCache.load([Media].self, key: "similar-\(base)") ?? []
            extras = DiskCache.load(MediaExtras.self, key: "extras-\(base)")
            related = DiskCache.load([RelatedItem].self, key: "related-\(base)") ?? []
            videos = DiskCache.load([VideoItem].self, key: "videos-\(base)") ?? []
            screenshots = DiskCache.load([Screenshot].self, key: "shots-\(base)") ?? []
            franchise = DiskCache.load([FranchiseNode].self, key: "franchise-\(base)") ?? []
            nodePosters = DiskCache.load([Int: PosterURLs].self, key: "franchise-posters-\(base)") ?? [:]
        }
        // Все блоки грузятся одновременно и появляются по мере готовности.
        // Сначала самые заметные, потом остальные. Свежие данные из кэша не перезапрашиваем.
        let fresh: TimeInterval = 3600
        func stale(_ key: String) -> Bool { DiskCache.age(key: key).map { $0 > fresh } ?? true }
        let ref = ref
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                do {
                    let d = try await AuthManager.shared.detail(ref)
                    self.detail = d
                    DiskCache.save(d, key: detailKey)
                } catch is CancellationError {
                } catch {
                    self.error = self.detail == nil ? error.localizedDescription : offlineMessage
                }
            }
            if stale("extras-\(base)") || extras == nil {
                group.addTask { @MainActor in
                    if let e = await AuthManager.shared.extras(ref) { self.extras = e; DiskCache.save(e, key: "extras-\(base)") }
                }
            }
            if stale("shots-\(base)") || screenshots.isEmpty {
                group.addTask { @MainActor in
                    let v = await AuthManager.shared.screenshots(ref)
                    if !v.isEmpty { self.screenshots = v; DiskCache.save(v, key: "shots-\(base)") }
                }
            }
            if stale("videos-\(base)") || videos.isEmpty {
                group.addTask { @MainActor in
                    let v = await AuthManager.shared.videos(ref)
                    if !v.isEmpty { self.videos = v; DiskCache.save(v, key: "videos-\(base)") }
                }
            }
            if stale("roles-\(base)") || roles.isEmpty {
                group.addTask { @MainActor in
                    let v = await AuthManager.shared.roles(ref)
                    if !v.isEmpty { self.roles = v; DiskCache.save(v, key: "roles-\(base)") }
                    // Настоящие картинки с сайта (как на страницах персонажей и людей): догружаются следом
                    if !v.isEmpty {
                        let rich = await AuthManager.shared.enrichRoles(v)
                        self.roles = rich
                        DiskCache.save(rich, key: "roles-\(base)")
                    }
                }
            }
            if stale("related-\(base)") || related.isEmpty {
                group.addTask { @MainActor in
                    let v = await AuthManager.shared.related(ref)
                    if !v.isEmpty { self.related = v; DiskCache.save(v, key: "related-\(base)") }
                }
            }
            if stale("franchise-\(base)") || franchise.isEmpty {
                group.addTask { @MainActor in
                    let fr = await AuthManager.shared.franchise(ref)
                    guard !fr.isEmpty else { return }
                    self.franchise = fr
                    DiskCache.save(fr, key: "franchise-\(base)")
                    let posters = await AuthManager.shared.posters(kind: ref.kind, ids: fr.map(\.id))
                    if !posters.isEmpty {
                        self.nodePosters = posters
                        DiskCache.save(posters, key: "franchise-posters-\(base)")
                    }
                }
            }
            if stale("similar-\(base)") || similar.isEmpty {
                group.addTask { @MainActor in
                    let v = await AuthManager.shared.similar(ref)
                    if !v.isEmpty { self.similar = v; DiskCache.save(v, key: "similar-\(base)") }
                }
            }
        }
    }

    private func run(_ block: () async throws -> Void) async {
        busy = true
        error = nil
        do { try await block() } catch is CancellationError {} catch { self.error = error.localizedDescription }
        busy = false
    }

    func setStatus(_ status: RateStatus) async {
        guard let d = detail else { return }
        await run {
            if let rate = d.userRate {
                detail?.userRate = try await AuthManager.shared.updateRate(id: rate.id, status: status.rawValue)
            } else {
                detail?.userRate = try await AuthManager.shared.createRate(
                    animeID: d.id, status: status.rawValue,
                    targetType: ref.kind == .anime ? "Anime" : "Manga")
            }
            RateStore.shared.set(RateStore.key(ref.kind, d.id), status: detail?.userRate?.status ?? status.rawValue)
        }
    }

    func changeEpisodes(by delta: Int) async {
        guard let rate = detail?.userRate else { return }
        if ref.kind == .anime {
            var next = max(0, (rate.episodes ?? 0) + delta)
            if let total = detail?.episodes, total > 0 { next = min(next, total) }
            await run {
                detail?.userRate = try await AuthManager.shared.updateRate(id: rate.id, episodes: next)
                RateStore.shared.set(RateStore.key(ref.kind, ref.id), status: detail?.userRate?.status)
            }
        } else {
            var next = max(0, (rate.chapters ?? 0) + delta)
            if let total = detail?.chapters, total > 0 { next = min(next, total) }
            await run {
                detail?.userRate = try await AuthManager.shared.updateRate(id: rate.id, chapters: next)
                RateStore.shared.set(RateStore.key(ref.kind, ref.id), status: detail?.userRate?.status)
            }
        }
    }

    func changeRewatches(by delta: Int) async {
        guard let rate = detail?.userRate else { return }
        let next = max(0, (rate.rewatches ?? 0) + delta)
        await run { detail?.userRate = try await AuthManager.shared.updateRate(id: rate.id, rewatches: next) }
    }

    func setNote(_ text: String) async {
        guard let rate = detail?.userRate else { return }
        await run { detail?.userRate = try await AuthManager.shared.updateRate(id: rate.id, text: text) }
    }

    func setScore(_ score: Int) async {
        guard let rate = detail?.userRate else { return }
        await run { detail?.userRate = try await AuthManager.shared.updateRate(id: rate.id, score: score) }
    }

    func remove() async {
        guard let rate = detail?.userRate else { return }
        await run {
            try await AuthManager.shared.deleteRate(id: rate.id)
            detail?.userRate = nil
            RateStore.shared.set(RateStore.key(ref.kind, ref.id), status: nil)
        }
    }
}

enum TitleTab: CaseIterable, Hashable, Identifiable {
    var id: TitleTab { self }
    case info, people, links, ratings
    var title: String {
        switch self {
        case .info: return "Инфо"
        case .people: return "Люди"
        case .links: return "Связанное"
        case .ratings: return "Оценки"
        }
    }
    var icon: String {
        switch self {
        case .info: return "info.circle"
        case .people: return "person.2"
        case .links: return "link"
        case .ratings: return "chart.bar"
        }
    }
}
