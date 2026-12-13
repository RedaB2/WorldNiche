import Foundation

struct TravelQuestion: Sendable {
    let title: String
    let choices: [TravelChoice]

    static let all: [Self] = [
        .init(title: "A week away. How many keys?", choices: [.linger, .roam]),
        .init(title: "Tomorrow is wide open.", choices: [.plan, .wander]),
        .init(title: "Dinner for one?", choices: [.quiet, .social]),
        .init(title: "One last free morning.", choices: [.streets, .wild])
    ]
}

enum TravelChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case linger, roam, plan, wander, quiet, social, streets, wild

    var id: String { rawValue }
    var title: String { copy.title }
    var detail: String { copy.detail }
    var symbol: String { copy.symbol }

    private var copy: (title: String, detail: String, symbol: String) {
        switch self {
        case .linger: ("One home base", "Be a regular by Friday.", "key")
        case .roam: ("A string of stops", "Wake up somewhere new.", "suitcase")
        case .plan: ("Book the first ticket", "Build the day around it.", "ticket")
        case .wander: ("Follow a side street", "See where it leads.", "point.topleft.down.to.point.bottomright.curvepath")
        case .quiet: ("A quiet corner", "Just me and my book.", "book")
        case .social: ("A shared table", "Trade stories over dessert.", "person.2")
        case .streets: ("Walk the old quarter", "Look up at every balcony.", "building.2")
        case .wild: ("Chase the horizon", "Get out beyond the city.", "mountain.2")
        }
    }
}

/// Ideas for spending time, grounded in the bundled country readings.
struct TravelPersona: Sendable, Equatable {
    let answers: [TravelChoice]
    let title: String
    let symbol: String
    let detail: String
    let outings: [String: Outing]

    struct Outing: Sendable, Equatable {
        let topic: TravelTopic
        let invitation: String
        var subject: String { topic.phrase }

        init(_ source: String, _ kind: TravelTopic.Kind, _ subject: String, _ invitation: String) {
            topic = TravelTopic(source, kind, subject)
            self.invitation = invitation
        }
    }

    static let all: [Self] = [
        .init(answers: [.linger, .plan, .quiet, .streets], title: "The Curator", symbol: "building.columns",
              detail: "One city, a short list and time to look twice.", outings: [
                "FR": .init("fr-ich-2105", .landmark, "the zinc rooftops of Paris",
                            "Save a slow morning in Paris for sketching its zinc rooftops."),
                "EE": .init("ee-whc-822", .landmark, "Tallinn’s merchant houses",
                            "Map a solo walk between the old merchants’ houses of Tallinn."),
                "MA": .init("ma-al-qarawiyyin", .place, "the old streets of Fez",
                            "Give the old streets of Fez a whole morning of their own.")
              ]),
        .init(answers: [.linger, .plan, .quiet, .wild], title: "The Naturalist", symbol: "binoculars",
              detail: "You’d rather learn one landscape by heart.", outings: [
                "NZ": .init("nz-tongariro", .place, "the peaks of Tongariro",
                            "Set aside two mornings to see Tongariro’s peaks in different light."),
                "NO": .init("no-whc-1143", .place, "the Vega islands",
                            "Pick a base in the Vega islands and keep a field diary of eider ducks."),
                "PH": .init("ph-whc-722", .place, "the Cordillera rice terraces",
                            "Study the curves of the Cordillera rice terraces, one morning at a time.")
              ]),
        .init(answers: [.linger, .plan, .social, .streets], title: "The Host", symbol: "fork.knife",
              detail: "You put people on the calendar first.", outings: [
                "AR": .init("ar-ich-258", .music, "the tango of Buenos Aires",
                            "Plan a week in Buenos Aires around learning tango with a partner."),
                "MX": .init("mx-whc-412", .place, "the canals of Xochimilco",
                            "Make Mexico City home for the week and plan a group day on the Xochimilco canals."),
                "SN": .init("sn-ich-1748", .place, "the island of Saint-Louis",
                            "Bring everyone to the table for ceebu jën in Saint-Louis.")
              ]),
        .init(answers: [.linger, .plan, .social, .wild], title: "The Outing Planner", symbol: "map",
              detail: "One base camp, a few friends and a plan for sunrise.", outings: [
                "CO": .init("co-whc-1121", .place, "the coffee towns of the Andes",
                            "Pick one Andean coffee town and plan a group walk above the fields."),
                "GR": .init("gr-whc-455", .place, "the cliffs of Meteora",
                            "Gather a few friends for a morning among the sandstone peaks of Meteora."),
                "PE": .init("pe-whc-274", .landmark, "the terraces of Machu Picchu",
                            "Give your group a day to trace the terraces of Machu Picchu.")
              ]),
        .init(answers: [.linger, .wander, .quiet, .streets], title: "The Regular", symbol: "cup.and.saucer",
              detail: "The same café each morning, a new way back.", outings: [
                "PT": .init("pt-whc-361", .landmark, "Évora’s tiled houses",
                            "Let the patterns on Évora’s tiled houses choose your route each morning."),
                "VN": .init("vn-whc-948", .place, "the old port of Hội An",
                            "Take a different turn every day through Hội An’s old port streets."),
                "IT": .init("it-whc-394", .place, "the islands of Venice",
                            "Keep one address in Venice and get to know a different island each day.")
              ]),
        .init(answers: [.linger, .wander, .quiet, .wild], title: "The Daydreamer", symbol: "cloud.sun",
              detail: "You keep afternoons open for whatever the light brings.", outings: [
                "CU": .init("cu-whc-840", .place, "the Viñales Valley",
                            "Unpack once and watch the shadows move across the Viñales Valley."),
                "WS": .init("ws-village-carvers", .place, "Fagaloa Bay",
                            "Take a slow day by Fagaloa Bay, between the reefs and the forest."),
                "CH": .init("ch-ich-1966", .place, "the high alpine pastures",
                            "Let the weather set the pace for a day among alpine pastures.")
              ]),
        .init(answers: [.linger, .wander, .social, .streets], title: "The Local", symbol: "bubble.left.and.bubble.right",
              detail: "A favorite table and a new face every evening.", outings: [
                "SG": .init("sg-ich-1568", .place, "Singapore’s hawker centers",
                            "Return to one hawker center and ask a tablemate what to try next."),
                "UY": .init("uy-ich-182", .music, "the drums of Montevideo",
                            "Let a conversation about candombe drums start your evening in Montevideo."),
                "IE": .init("ie-ich-1461", .music, "Irish harp music",
                            "Settle into Dublin and trade favorite tunes with someone new.")
              ]),
        .init(answers: [.linger, .wander, .social, .wild], title: "The Picnic Club", symbol: "basket",
              detail: "You pack lunch for two and leave the route open.", outings: [
                "FJ": .init("fj-whc-1399", .place, "the Levuka waterfront",
                            "Share an afternoon by the water in Levuka with nothing else planned."),
                "CA": .init("ca-whc-1221", .place, "the Rideau Canal",
                            "Make Ottawa home base and let a friend pick a picnic spot along the Rideau Canal."),
                "SE": .init("se-whc-555", .place, "Lake Mälar",
                            "Spend a lazy afternoon with friends by Lake Mälar.")
              ]),
        .init(answers: [.roam, .plan, .quiet, .streets], title: "The Cartographer", symbol: "map",
              detail: "You chart your own course from one old town to the next.", outings: [
                "NP": .init("np-whc-121", .place, "the Durbar Squares",
                            "Map out three mornings for the squares of Kathmandu, Patan and Bhaktapur."),
                "DK": .init("dk-whc-697", .landmark, "the carved stones of Jelling",
                            "Draw a route from the carved stones of Jelling to the brickwork of Roskilde."),
                "PL": .init("pl-whc-30", .place, "Warsaw’s rebuilt square",
                            "Pair Warsaw’s rebuilt square with the chapels carved in salt at Wieliczka.")
              ]),
        .init(answers: [.roam, .plan, .quiet, .wild], title: "The Pathfinder", symbol: "location.north.line",
              detail: "You collect long routes and quiet views.", outings: [
                "AT": .init("at-whc-785", .landmark, "the Semmering Railway",
                            "Chart a solo route through the tunnels and valleys of the Semmering Railway."),
                "OM": .init("om-whc-1010", .place, "the trees of Wadi Dawkah",
                            "Trace the old frankincense route from the trees of Wadi Dawkah to the coast."),
                "AD": .init("ad-whc-1160", .place, "the Madriu Valley",
                            "Plot a quiet journey along the stone paths of the Madriu Valley.")
              ]),
        .init(answers: [.roam, .plan, .social, .streets], title: "The Ringleader", symbol: "person.3",
              detail: "You bring the group and give every stop a theme.", outings: [
                "JP": .init("jp-whc-734", .landmark, "the thatched roofs of Shirakawa-go",
                            "Plan a group trip from the thatched roofs of Shirakawa-go to Gokayama."),
                "TN": .init("tn-whc-38", .landmark, "the arches of El Jem",
                            "Plan a shared lunch in Tunis and make the great arches of El Jem your next stop."),
                "EG": .init("eg-whc-88", .landmark, "the temples of Abu Simbel",
                            "Get friends together for a route from old Cairo to the temples of Abu Simbel.")
              ]),
        .init(answers: [.roam, .plan, .social, .wild], title: "The Expedition Leader", symbol: "figure.hiking",
              detail: "You make a route worth sharing before the bags are packed.", outings: [
                "GE": .init("ge-whc-709", .landmark, "the towers of Upper Svaneti",
                            "Plan a group journey from Gelati to the tower houses of Upper Svaneti."),
                "JO": .init("jo-whc-326", .place, "the cliffs of Petra",
                            "Trace the old caravan routes into Petra with friends, then share a dish of mansaf."),
                "ZA": .init("za-whc-1099", .place, "the rivers of Mapungubwe",
                            "Make the meeting of the Limpopo and Shashe rivers a stop on your group trip.")
              ]),
        .init(answers: [.roam, .wander, .quiet, .streets], title: "The Flâneur", symbol: "figure.walk",
              detail: "You like to arrive alone with no fixed route.", outings: [
                "UZ": .init("uz-whc-602", .place, "the Silk Road streets of Bukhara",
                            "Pause in Bukhara and let the old Silk Road streets lead you on."),
                "KE": .init("ke-whc-1055", .landmark, "the carved doors of Lamu",
                            "Give yourself a day between stops to wander past the carved doors of Lamu."),
                "HR": .init("hr-whc-963", .landmark, "the stone faces of Šibenik",
                            "Break up your journey by counting the carved faces on Šibenik’s cathedral.")
              ]),
        .init(answers: [.roam, .wander, .quiet, .wild], title: "The Wanderer", symbol: "wind",
              detail: "A new view every morning and room to change course.", outings: [
                "CL": .init("cl-whc-971", .place, "the islands of Chiloé",
                            "Wander between the islands of Chiloé, looking for wooden churches."),
                "IS": .init("is-whc-1152", .place, "the old assembly grounds at Þingvellir",
                            "Leave a day open for a quiet detour to the old assembly grounds at Þingvellir."),
                "AM": .init("am-whc-960", .landmark, "the rock churches of Geghard",
                            "Make a slow detour into the Azat Valley for the rock churches of Geghard.")
              ]),
        .init(answers: [.roam, .wander, .social, .streets], title: "The Story Collector", symbol: "text.bubble",
              detail: "A good conversation decides your next stop.", outings: [
                "CV": .init("cv-ich-1469", .music, "the morna songs of Cape Verde",
                            "Ask for a favorite morna song between stops on Santiago island."),
                "GH": .init("gh-ich-2130", .craft, "the patterns in kente cloth",
                            "Start in Accra and ask about the proverbs behind kente cloth as you go."),
                "BD": .init("bd-ich-1589", .craft, "Dhaka’s painted rickshaws",
                            "Swap stories about the art on Dhaka’s rickshaws before your next stop.")
              ]),
        .init(answers: [.roam, .wander, .social, .wild], title: "The Trail Crew", symbol: "sunrise",
              detail: "You let the group pick the next view along the way.", outings: [
                "LK": .init("lk-whc-202", .landmark, "the lion stairs of Sigiriya",
                            "Let friends pick the next stop after a morning beneath Sigiriya’s lion stairs."),
                "NL": .init("nl-whc-818", .landmark, "the windmills of Kinderdijk",
                            "Make room for a group detour among the windmills of Kinderdijk."),
                "TR": .init("tr-whc-357", .place, "the valleys around Göreme",
                            "Take turns picking the next valley to explore around Göreme.")
              ])
    ]
}

/// The server selects IDs. Every invitation uses an editorial subject tied to
/// a bundled source. Kinds guide the wording only and never affect the order.
struct TravelTopic: Equatable, Sendable {
    enum Kind: Sendable { case place, landmark, craft, music, food, story }

    let source: String
    let kind: Kind
    let phrase: String

    init(_ source: String, _ kind: Kind, _ phrase: String) {
        self.source = source
        self.kind = kind
        self.phrase = phrase
    }

    static let byCountry: [String: Self] = {
        let outings = TravelPersona.all.flatMap { $0.outings.values.map(\.topic) }
        return Dictionary(uniqueKeysWithValues: (outings + otherTopics).map { ($0.source.prefix(2).uppercased(), $0) })
    }()

    private var opener: String {
        switch kind {
        case .place: "Get to know \(phrase)"
        case .landmark: "Look closer at \(phrase)"
        case .craft: "Study the details of \(phrase)"
        case .music: "Listen to \(phrase)"
        case .food: "Make room for \(phrase)"
        case .story: "Read about \(phrase)"
        }
    }

    func invitation(answers: Set<TravelChoice>, interests: [TravelStyle],
                    inspiration: String?, variation: UInt64) -> String {
        if answers.isEmpty {
            if let inspiration { return "\(opener), inspired by \(inspiration)." }
            if interests.contains(.history) { return "Trace the history of \(phrase)." }
            if interests.contains(.art), [.landmark, .craft, .place].contains(kind) {
                return "Fill a sketchbook page with the details of \(phrase)."
            }
            if interests.contains(.music), kind == .music { return "Start a playlist with \(phrase)." }
            if interests.contains(.food), kind == .food { return "Save a spot at the table for \(phrase)." }
            return "\(opener)."
        }

        let solo = answers.contains(.quiet)
        let plan = answers.contains(.plan)
        let lingering = answers.contains(.linger)
        let pace = lingering ? (plan ? "Save one morning" : "Leave a morning open")
                             : (plan ? "Set aside an hour between stops" : "Pause along the way")
        let alternate = variation.isMultiple(of: 2)
        switch (kind, solo) {
        case (.place, true):
            if answers.contains(.wild) { return "Find a quiet spot to take in \(phrase)." }
            return alternate ? "\(pace) to explore \(phrase) on your own." : "Take your time getting to know \(phrase)."
        case (.place, false):
            if !plan { return "Let a friend pick the first stop as you explore \(phrase)." }
            return alternate ? "Plan a day with friends around \(phrase)." : "Put \(phrase) on the group’s map."
        case (.landmark, true):
            return alternate ? "\(pace) to sketch \(phrase)." : "Give yourself a quiet hour to study \(phrase)."
        case (.landmark, false):
            return alternate ? "Bring a friend and compare what you notice about \(phrase)." : "\(pace) to explore \(phrase) together."
        case (.craft, true):
            return lingering ? "Spend a slow morning studying \(phrase)." : "Save a page in your travel journal for \(phrase)."
        case (.craft, false):
            return plan ? "Gather friends for a closer look at \(phrase)." : "Ask a friend what catches their eye in \(phrase)."
        case (.music, true):
            return lingering ? "Settle in for an evening with \(phrase)." : "Make \(phrase) the soundtrack to your next stop."
        case (.music, false):
            return plan ? "Plan a listening night with friends around \(phrase)." : "Trade favorite recordings of \(phrase) over dinner."
        case (.food, true):
            return plan ? "Plan a long, quiet lunch around \(phrase)." : "Take a break to savor \(phrase) at your own pace."
        case (.food, false):
            return lingering ? "Linger at a shared table over \(phrase)." : "Invite a new friend to try \(phrase)."
        case (.story, true):
            return "\(pace) to read about \(phrase)."
        case (.story, false):
            return "Start a dinner conversation about \(phrase)."
        }
    }

    // Outings above carry their own source IDs. The rest are grouped by kind
    // and ordered by country code for comparison with historical-facts.json.
    private static let otherTopics: [Self] = [
        // Towns and landscapes
        .init("bb-whc-1376", .place, "the winding streets of Bridgetown"),
        .init("bn-history", .place, "the wooden walkways of Kampong Ayer"),
        .init("dz-whc-194", .place, "the Roman street grid of Timgad"),
        .init("fm-whc-1503", .place, "the handmade islands of Nan Madol"),
        .init("gb-whc-373", .place, "the stone circles of Wiltshire"),
        .init("gy-botanical-gardens", .place, "Georgetown’s water lily pond"),
        .init("hn-whc-129", .place, "the Maya squares of Copán"),
        .init("hu-whc-1063", .place, "the cellars beneath Tokaj’s wine towns"),
        .init("kg-whc-1230", .place, "the peaks of Sulaiman-Too"),
        .init("kh-whc-668", .place, "the old Khmer capitals of Angkor"),
        .init("km-whc-1768", .place, "the six old towns of Comoros"),
        .init("la-whc-1587", .place, "the Plain of Jars"),
        .init("lb-whc-295", .place, "the Phoenician city of Byblos"),
        .init("ly-whc-362", .place, "the covered passages of Ghadamès"),
        .init("me-whc-125", .place, "Kotor’s Adriatic harbor"),
        .init("mr-whc-750", .place, "the caravan streets of Chinguetti"),
        .init("my-whc-1014", .place, "the Niah caves of Borneo"),
        .init("ne-whc-1268", .place, "the old street plan of Agadez"),
        .init("ng-whc-938", .place, "the terraces below Sukur’s palace"),
        .init("pk-whc-138", .place, "the ancient city plan of Moenjodaro"),
        .init("pw-whc-1386", .place, "the old villages of the Rock Islands"),
        .init("sm-whc-1245", .place, "San Marino’s medieval old town"),
        .init("sr-whc-940", .place, "Paramaribo’s historic center"),
        .init("tm-whc-886", .place, "the Silk Road oasis of Merv"),
        .init("tz-whc-173", .place, "Zanzibar’s Stone Town"),
        .init("zw-whc-364", .place, "the trading city of Great Zimbabwe"),

        // Architecture and landmarks
        .init("af-whc-211", .landmark, "the blue tiles of the Minaret of Jam"),
        .init("al-whc-569", .landmark, "Berat’s hilltop castle"),
        .init("au-whc-166", .landmark, "the roof shells of Sydney’s Opera House"),
        .init("ba-whc-946", .landmark, "Mostar’s rebuilt Old Bridge"),
        .init("be-whc-856", .landmark, "the boat lifts on the Canal du Centre"),
        .init("bf-whc-1713", .landmark, "the painted walls of Tiébélé"),
        .init("bg-whc-43", .landmark, "the horseman carved into Madara’s cliffs"),
        .init("bj-whc-323", .landmark, "the royal palaces of Abomey"),
        .init("bo-whc-883", .landmark, "the carved rock above Samaipata"),
        .init("bs-elbow-reef", .landmark, "the hand-wound Elbow Reef lighthouse"),
        .init("bt-paro-watchtower", .landmark, "the watchtower museum in Paro"),
        .init("bw-whc-1021", .landmark, "the rock paintings of Tsodilo"),
        .init("cm-whc-1745", .landmark, "the stone buildings of the Mandara Mountains"),
        .init("cn-whc-441", .landmark, "the Qin emperor’s terracotta army"),
        .init("cr-whc-1453", .landmark, "the stone spheres of the Diquís Delta"),
        .init("de-whc-3", .landmark, "Charlemagne’s palace chapel in Aachen"),
        .init("er-whc-1550", .landmark, "Asmara’s 1930s cinemas"),
        .init("es-whc-311", .landmark, "Segovia’s two-tiered Roman aqueduct"),
        .init("et-whc-18", .landmark, "the rock churches of Lalibela"),
        .init("gm-whc-1226", .landmark, "the stone circles by the River Gambia"),
        .init("id-whc-592", .landmark, "the circular terraces of Borobudur"),
        .init("il-whc-1370", .landmark, "the chalk chambers of Maresha"),
        .init("in-whc-922", .landmark, "Gujarat’s carved Rani-ki-Vav stepwell"),
        .init("kn-history", .landmark, "the sugar cane railway of Saint Kitts"),
        .init("mc-history", .landmark, "the ship names on Monaco’s Oceanographic Museum"),
        .init("mm-whc-1588", .landmark, "Bagan’s riverside temples"),
        .init("mn-whc-1621", .landmark, "Mongolia’s carved deer stones"),
        .init("mt-whc-132", .landmark, "the stone temples of Ġgantija"),
        .init("mv-history", .landmark, "the coral stonework of Maldivian mosques"),
        .init("na-whc-1255", .landmark, "the animal tracks carved at Twyfelfontein"),
        .init("ni-whc-1236", .landmark, "the architecture of León Cathedral"),
        .init("ru-whc-544", .landmark, "the wooden churches of Kizhi"),
        .init("sd-whc-1336", .landmark, "the pyramids of Meroe"),
        .init("td-whc-1475", .landmark, "the rock art of the Ennedi canyons"),
        .init("tg-whc-1140", .landmark, "the earthen tower houses of Koutammakou"),
        .init("to-coral-gateway", .landmark, "the coral limestone gateway at Heketā"),
        .init("us-whc-27", .landmark, "the cliff dwellings of Mesa Verde"),
        .init("vc-history", .landmark, "the rock spirals of Buccament"),
        .init("ye-whc-192", .landmark, "the tower houses of Shibam"),

        // Art and craft
        .init("ae-ich-2223", .craft, "Emirati Al Sadu weaving"),
        .init("ao-ich-1994", .craft, "the sona sand drawings of eastern Angola"),
        .init("az-ich-675", .craft, "the engraved copper of Lahij"),
        .init("by-ich-1954", .craft, "Belarusian cut-paper art"),
        .init("cz-ich-1559", .craft, "Bohemia’s hand-blown glass beads"),
        .init("dm-history", .craft, "Kalinago canoe building"),
        .init("ec-ich-729", .craft, "Ecuador’s woven toquilla hats"),
        .init("gd-ich-1893", .craft, "Carriacou’s wooden boats"),
        .init("gt-ich-1991", .craft, "the giant kites of Sumpango"),
        .init("ir-ich-383", .craft, "the woven scenes of Kashan’s carpets"),
        .init("kr-whc-737", .craft, "the wooden printing blocks of Haeinsa"),
        .init("kw-ich-1905", .craft, "the weaving traditions of Sadu House"),
        .init("li-history", .craft, "Liechtenstein’s embroidered stamp"),
        .init("lr-coffee-quilt", .craft, "Martha Ann Ricks’s coffee tree quilt"),
        .init("ls-mokorotlo", .craft, "the mountain-shaped mokorotlo hat"),
        .init("lt-ich-1987", .craft, "Lithuania’s woven straw gardens"),
        .init("mh-history", .craft, "Marshallese stick charts of ocean swells"),
        .init("pa-ich-2300", .craft, "the clay walls of quincha houses"),
        .init("ps-ich-2112", .craft, "the family stamps on Nabulsi soap"),
        .init("ro-ich-610", .craft, "the red clay pottery of Horezu"),
        .init("rs-ich-2104", .craft, "the village paintings of Kovačica"),
        .init("rw-woven-grass", .craft, "Rwanda’s patterned grass baskets"),
        .init("sb-shell-shawl", .craft, "the shell money shawl from Malaita"),
        .init("si-ich-1378", .craft, "Slovenia’s bobbin lace"),
        .init("sk-ich-1478", .craft, "Slovakia’s sculpted wirework"),
        .init("sl-history", .craft, "the joined patterns of kpokpo cloth"),
        .init("ss-history", .craft, "the Dinka Tuich stool that doubles as a headrest"),
        .init("sy-ich-1956", .craft, "the recycled glasswork of Damascus"),
        .init("sz-history", .craft, "Ngwenya’s tiny glass animals"),
        .init("tj-ich-1484", .craft, "Tajik atlas and adras fabrics"),
        .init("tl-ich-1688", .craft, "Timor-Leste’s handwoven tais"),
        .init("va-painted-maps", .craft, "the Vatican’s forty painted maps"),
        .init("vu-ich-73", .craft, "Vanuatu’s single-line sand drawings"),

        // Music
        .init("bh-ich-1747", .music, "the pearl divers’ songs of Muharraq"),
        .init("bi-ich-989", .music, "Burundi’s royal drumming"),
        .init("br-ich-101", .music, "Bahia’s samba de roda"),
        .init("bz-ich-1", .music, "the Garifuna songs of Belize"),
        .init("cd-ich-1711", .music, "Congolese rumba"),
        .init("cf-ich-82", .music, "the four interwoven voices of Aka songs"),
        .init("cy-ich-536", .music, "the improvised rhymes of Cypriot singers"),
        .init("do-ich-1514", .music, "the Caribbean rhythms of bachata"),
        .init("fi-ich-1683", .music, "the fiddle tunes of Kaustinen"),
        .init("iq-ich-76", .music, "the improvised melodies of Iraqi maqam"),
        .init("jm-ich-1398", .music, "the sounds of ska and reggae in Kingston"),
        .init("kz-ich-1878", .music, "the music behind the orteke puppet"),
        .init("lc-history", .music, "the songs of Saint Lucia’s flower societies"),
        .init("lv-ich-87", .music, "the massed choirs of Latvia"),
        .init("md-ich-2262", .music, "the strings of the Moldovan cobza"),
        .init("mg-ich-1740", .music, "the highland songs of hiragasy"),
        .init("mk-ich-1104", .music, "the layered voices of Dolni Polog"),
        .init("mu-ich-1257", .music, "the drums of sega tambour"),
        .init("mz-ich-133", .music, "the Chopi xylophone orchestras"),
        .init("py-ich-2128", .music, "the lilting rhythms of guarania"),
        .init("tt-history", .music, "the melodies of the steelpan"),
        .init("tv-history", .music, "the box percussion of fatele"),
        .init("ug-ich-1187", .music, "the bowl lyre songs of the Ma’di"),
        .init("ve-ich-2092", .music, "the harp rhythms of joropo"),
        .init("zm-ich-1855", .music, "the clay pot rhythms of Mangwengwe"),

        // Food and drink
        .init("ci-ich-2086", .food, "the cassava dish attiéké"),
        .init("ht-ich-1853", .food, "Haiti’s joumou soup"),
        .init("kp-ich-1695", .food, "Pyongyang’s cold buckwheat noodles"),
        .init("mw-ich-1292", .food, "Malawi’s maize porridge called nsima"),
        .init("qa-ich-2111", .food, "a cup of Arabic coffee"),
        .init("ua-ich-1852", .food, "Ukrainian borscht"),

        // Stories
        .init("ag-warri", .story, "a turtle-shaped warri board"),
        .init("cg-ich-2253", .story, "the sung epics of Mvet Oyeng"),
        .init("dj-ich-2001", .story, "the wedding gift puzzle of xeedho"),
        .init("ga-estuary-name", .story, "the river mouth that gave Gabon its name"),
        .init("gn-ich-9", .story, "the Sosso-Bala and its epic songs"),
        .init("gq-history", .story, "the shell necklaces once used as money on Bioko"),
        .init("gw-bijago-ox-mask", .story, "the ox mask of the Bijagós Islands"),
        .init("ki-history", .story, "the eight stones on Arorae"),
        .init("lu-whc-699", .story, "the old walls of Luxembourg City"),
        .init("ml-whc-119", .story, "the scholars of Timbuktu"),
        .init("nr-history", .story, "the twelve points on Nauru’s flag"),
        .init("pg-schoolgirl-flag", .story, "the student who designed Papua New Guinea’s flag"),
        .init("sa-ich-2089", .story, "Taif’s early morning rose harvest"),
        .init("sc-whc-261", .story, "the giant seed of the coco de mer"),
        .init("so-guba-chain", .story, "the Somali poets of the Guba chain"),
        .init("st-eclipse-1919", .story, "the 1919 eclipse expedition to Príncipe"),
        .init("sv-whc-675", .story, "the buried village of Joya de Cerén"),
        .init("th-ich-1719", .story, "the water rituals of Songkran")
    ]
}
