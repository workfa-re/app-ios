import Foundation

nonisolated enum JobCategory: String, CaseIterable {
    case garden, household, babysitting, tutoring, itHelp = "it_help", moving, pets, shopping, other

    var name: String {
        switch self {
        case .garden: "Gartenarbeit"
        case .household: "Haushaltshilfe"
        case .babysitting: "Babysitting"
        case .tutoring: "Nachhilfe"
        case .itHelp: "IT-Hilfe"
        case .moving: "Umzug & Tragen"
        case .pets: "Haustierbetreuung"
        case .shopping: "Einkaufshilfe"
        case .other: "Sonstiges"
        }
    }

    var asset: String { "JobCategory-" + rawValue }
}

nonisolated struct JobFilters: Hashable {
    enum Frequency: String, CaseIterable {
        case once = "one_time", recurring
        var name: String { self == .once ? "Einmalig" : "Regelmäßig" }
    }
    enum Pricing: String, CaseIterable {
        case hourly, fixed
        var name: String { self == .hourly ? "Pro Stunde" : "Pauschal" }
    }

    var category: JobCategory?
    var frequency: Frequency?
    var pricing: Pricing?

    var labels: [String] {
        [category?.name, frequency?.name, pricing?.name].compactMap { $0 }
    }
}

nonisolated struct JobDiscovery: Hashable {
    var text = ""
    var filters = JobFilters()

    // Only the app supplies wildcards. Never pass raw input into PostgREST expressions.
    var titlePattern: String? {
        let terms = text.prefix(72).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(8)
        return terms.isEmpty ? nil : "*" + terms.joined(separator: "*") + "*"
    }

    var hasSearch: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var isFiltered: Bool { hasSearch || filters != JobFilters() }
}
