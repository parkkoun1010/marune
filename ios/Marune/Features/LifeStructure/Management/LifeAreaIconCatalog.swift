/// The icons the 카테고리 editor offers (2026-11-21): six groups of eight SF Symbols, so nobody has to
/// know a symbol name. A 카테고리 may still store any symbol name, such as the outline icons of the six
/// default 카테고리 or a name typed before the picker existed, and it keeps drawing as it does; the
/// catalog only decides what the picker lists.
enum LifeAreaIconCatalog {
    struct Icon: Hashable, Sendable {
        /// The SF Symbol name, which is what a 카테고리 stores in `LifeArea.symbolName`.
        let symbolName: String
        /// What VoiceOver says for the icon. Symbol names are never read out.
        let label: String

        init(_ symbolName: String, _ label: String) {
            self.symbolName = symbolName
            self.label = label
        }
    }

    struct Group: Hashable, Sendable {
        let title: String
        let icons: [Icon]
    }

    static let groups: [Group] = [
        Group(title: "공부·일", icons: [
            Icon("book.closed.fill", "책"),
            Icon("graduationcap.fill", "학사모"),
            Icon("pencil", "연필"),
            Icon("doc.text.fill", "문서"),
            Icon("briefcase.fill", "서류 가방"),
            Icon("laptopcomputer", "노트북"),
            Icon("lightbulb.fill", "전구"),
            Icon("target", "과녁"),
        ]),
        Group(title: "몸·건강", icons: [
            Icon("figure.run", "달리기"),
            Icon("dumbbell.fill", "덤벨"),
            Icon("heart.fill", "하트"),
            Icon("bed.double.fill", "침대"),
            Icon("fork.knife", "식사"),
            Icon("cross.case.fill", "구급상자"),
            Icon("leaf.fill", "나뭇잎"),
            Icon("drop.fill", "물방울"),
        ]),
        Group(title: "음악·창작", icons: [
            Icon("music.note", "음표"),
            Icon("guitars.fill", "기타"),
            Icon("pianokeys", "피아노"),
            Icon("mic.fill", "마이크"),
            Icon("headphones", "헤드폰"),
            Icon("paintpalette.fill", "팔레트"),
            Icon("camera.fill", "카메라"),
            Icon("film.fill", "영화"),
        ]),
        Group(title: "생활·관계", icons: [
            Icon("house.fill", "집"),
            Icon("person.2.fill", "사람들"),
            Icon("cart.fill", "장바구니"),
            Icon("banknote.fill", "돈"),
            Icon("gift.fill", "선물"),
            Icon("pawprint.fill", "동물 발자국"),
            Icon("phone.fill", "전화"),
            Icon("bubble.left.and.bubble.right.fill", "말풍선"),
        ]),
        Group(title: "이동·여가", icons: [
            Icon("car.fill", "자동차"),
            Icon("tram.fill", "전철"),
            Icon("airplane", "비행기"),
            Icon("gamecontroller.fill", "게임 컨트롤러"),
            Icon("sportscourt.fill", "경기장"),
            Icon("cup.and.saucer.fill", "찻잔"),
            Icon("beach.umbrella.fill", "파라솔"),
            Icon("sparkles", "반짝임"),
        ]),
        Group(title: "기타", icons: [
            Icon("star.fill", "별"),
            Icon("flag.fill", "깃발"),
            Icon("calendar", "달력"),
            Icon("clock.fill", "시계"),
            Icon("globe.asia.australia.fill", "지구본"),
            Icon("tag.fill", "태그"),
            Icon("folder.fill", "폴더"),
            Icon("square.grid.2x2.fill", "격자"),
        ]),
    ]

    static var all: [Icon] {
        groups.flatMap(\.icons)
    }

    /// The entry for a stored symbol name, or nil for a name outside the catalog. An outline icon and
    /// its filled form are one icon to the user, so a name and the same name with a trailing ".fill"
    /// find the same entry: the six default 카테고리 store `paintpalette` and the catalog lists
    /// `paintpalette.fill`. The stored name is never rewritten by a lookup.
    static func icon(for symbolName: String) -> Icon? {
        let wanted = base(of: symbolName)
        return all.first { base(of: $0.symbolName) == wanted }
    }

    /// The name without a trailing ".fill".
    static func base(of symbolName: String) -> String {
        symbolName.hasSuffix(".fill") ? String(symbolName.dropLast(".fill".count)) : symbolName
    }
}
