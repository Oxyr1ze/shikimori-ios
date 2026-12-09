import Foundation

struct CharacterDetail: Codable {
    var id: Int
    var name: String?
    var russian: String?
    var altname: String?
    var japanese: String?
    var image: ImageSet?
    var gqlPoster: PosterURLs?
    var descriptionHtml: String?
    var seyu: [CastPerson]?
    var animes: [Media]?
    var mangas: [Media]?
    var topicId: Int?
    var favoured: LooseBool?

    var title: String {
        return AppPrefs.pickTitle(russian: russian, name: name, english: nil, japanese: japanese)
    }
    var posterURLs: [URL] {
        if let g = gqlPoster, g.original != nil || g.main != nil { return urlList([g.original, g.main, g.preview]) + (ExternalImages.url("characters", id).map { [$0] } ?? []) }
        return (ExternalImages.sitePoster("characters", id).map { [$0] } ?? []) + urlList([image?.original, image?.preview, image?.x96]) + (ExternalImages.url("characters", id).map { [$0] } ?? [])
    }
}

struct PersonRoleGroup: Codable {
    var characters: [CastPerson]?
    var animes: [Media]?
}

struct PersonWork: Codable {
    var anime: Media?
    var manga: Media?
    var role: String?
}

struct PersonDetail: Codable {
    var id: Int
    var name: String?
    var russian: String?
    var japanese: String?
    var jobTitle: String?
    var image: ImageSet?
    /// Картинка из GraphQL (poster): у части людей в обычных данных картинки нет, а здесь есть.
    var gqlPoster: PosterURLs?
    var roles: [PersonRoleGroup]?
    var works: [PersonWork]?
    var topicId: Int?
    var birthOn: LooseDate?
    var deceasedOn: LooseDate?
    var website: String?
    var groupedRoles: LossyArray<RoleCount>?
    var personFavoured: LooseBool?
    var producer: LooseBool?
    var producerFavoured: LooseBool?
    var mangaka: LooseBool?
    var mangakaFavoured: LooseBool?
    var seyu: LooseBool?
    var seyuFavoured: LooseBool?

    var title: String {
        return AppPrefs.pickTitle(russian: russian, name: name, english: nil, japanese: japanese)
    }
    var posterURLs: [URL] {
        if let g = gqlPoster, g.original != nil || g.main != nil { return urlList([g.original, g.main, g.preview]) + (ExternalImages.url("people", id).map { [$0] } ?? []) }
        return (ExternalImages.sitePoster("people", id).map { [$0] } ?? []) + urlList([image?.original, image?.preview, image?.x96]) + (ExternalImages.url("people", id).map { [$0] } ?? [])
    }
}
