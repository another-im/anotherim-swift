import Foundation

enum MessageRetraction: String, CaseIterable, Identifiable, Codable {
    case _30sec
    case _1min
    case _5min
    case _15min
    case _30min
    case _1hour
    case _12hours
    case _1day
    case _3days
    case _1week
    case _2weeks
    case _1month
    case _2months

    var id: String { rawValue }

    var title: String {
        switch self {
        case ._30sec:
            L10n.Security.MessageRetraction.Options._30sec

        case ._1min:
            L10n.Security.MessageRetraction.Options._1min

        case ._5min:
            L10n.Security.MessageRetraction.Options._5min

        case ._15min:
            L10n.Security.MessageRetraction.Options._15min

        case ._30min:
            L10n.Security.MessageRetraction.Options._30min

        case ._1hour:
            L10n.Security.MessageRetraction.Options._1hour

        case ._12hours:
            L10n.Security.MessageRetraction.Options._12hours

        case ._1day:
            L10n.Security.MessageRetraction.Options._1day

        case ._3days:
            L10n.Security.MessageRetraction.Options._3days

        case ._1week:
            L10n.Security.MessageRetraction.Options._1week

        case ._2weeks:
            L10n.Security.MessageRetraction.Options._2weeks

        case ._1month:
            L10n.Security.MessageRetraction.Options._1month

        case ._2months:
            L10n.Security.MessageRetraction.Options._2months
        }
    }
}
