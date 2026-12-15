import Foundation

@main struct PassportSnapshotChecks {
    static func main() {
        let token = String(repeating: "9a", count: 32)
        let base = "https://worldniche.app/p/"
        let url = base + token
        let event = "worldniche://event/passport"
        guard case .passportEvent = AppLink(URL(string: event)!),
              case .sharedPassport(let shared) = AppLink(URL(string: url)!), shared.token == token,
              case .invitation = AppLink(URL(string: "worldniche://invite/" + token)!),
              case .invitation = AppLink(URL(string: "https://worldniche.app/invite/" + token)!)
        else { preconditionFailure("Passport event, shared Passport and invitation routes must stay distinct") }
        for bad in [event + "/", event + "?", event + "#", event + "?invite=" + token, event + "#details",
                    event + "/" + token, event + ";x", "worldniche://event", "worldniche://event/Passport",
                    "worldniche://Event/passport", "WORLDNICHE://event/passport", "worldniche://event//passport",
                    "worldniche://event/%70assport", "worldniche://%65vent/passport", "worldniche://event:80/passport",
                    "worldniche://user@event/passport", "worldniche://event/../passport", "worldniche:///event/passport",
                    "https://worldniche.app/event/passport", "https://event/passport", "worldniche://passport"] {
            precondition(AppLink(URL(string: bad)!) == nil, "Unexpected route for \(bad)")
        }
        precondition(PassportRoute(URL(string: url)!)?.token == token)
        for bad in [base + token.uppercased(), url + "/", url + "?", url + "#x", url + "?invite=x",
                    String(url.dropLast()), url + "b", base + "%39" + token.dropFirst(), base + "other/" + token,
                    "worldniche://p/" + token, "https://www.worldniche.app/p/" + token,
                    "http://worldniche.app/p/" + token, "https://worldniche.app:443/p/" + token,
                    "https://user@worldniche.app/p/" + token, "https://worldniche.app.evil.example/p/" + token] {
            precondition(PassportRoute(URL(string: String(bad))!)?.token == nil)
        }
        precondition(PassportRoute(URL(string: "https://worldniche.app/invite/" + token)!) == nil)
        func check(_ ids: [String]) -> [String]? {
            PassportSnapshot(countries: ids, design: .stamps, palette: .clay, format: .story).selection?.map(\.id)
        }
        let first = CountryRepository.countries.prefix(12).map(\.id).sorted()
        precondition(check(first) == first && check(["JP"]) == ["JP"])
        for bad in [[], first + ["US"], ["JP", "JP"], ["JP", "jp"], ["NZ", "JP"], ["ZZ"], ["Kyoto"]] {
            precondition(check(bad) == nil)
        }
        print("PASS: canonical Passport URLs, invitation separation and selected country bounds")
    }
}
