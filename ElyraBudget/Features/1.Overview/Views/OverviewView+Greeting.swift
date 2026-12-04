import Charts
import SwiftData
import SwiftUI

// Begrüßung mit Tageszeit und Namen.
extension OverviewView {
    var greetingSection: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(greetingText)
                    .font(
                        displayName.isEmpty
                            ? .title2.bold()
                            : .subheadline
                    )
                    .foregroundStyle(
                        displayName.isEmpty
                            ? .primary
                            : .secondary
                    )

                if !displayName.isEmpty {
                    Text(displayName)
                        .font(.title2.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 2) {
                Text(
                    Date.now,
                    format: .dateTime
                        .weekday(.wide)
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)

                Text(
                    Date.now,
                    format: .dateTime
                        .day(.twoDigits)
                        .month(.wide)
                )
                .font(.headline)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    var cleanedFullName: String {
        profiles.first?.name
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            ) ?? ""
    }

    var displayName: String {
        guard !cleanedFullName.isEmpty else {
            return ""
        }

        return cleanedFullName
            .split(separator: " ")
            .first
            .map(String.init)
            ?? cleanedFullName
    }

    var greetingText: LocalizedStringResource {
        displayName.isEmpty
            ? currentDayPeriod.greetingWithoutComma
            : currentDayPeriod.greeting
    }

    var currentDayPeriod: DayPeriod {
        let hour = Calendar.current.component(
            .hour,
            from: Date()
        )

        switch hour {
        case 5 ..< 11:
            return .morning

        case 11 ..< 14:
            return .noon

        case 14 ..< 18:
            return .afternoon

        case 18 ..< 23:
            return .evening

        default:
            return .night
        }
    }

    enum DayPeriod {
        case morning
        case noon
        case afternoon
        case evening
        case night

        var greeting: LocalizedStringResource {
            switch self {
            case .morning:
                return "Guten Morgen,"

            case .noon:
                return "Guten Mittag,"

            case .afternoon:
                return "Guten Nachmittag,"

            case .evening:
                return "Guten Abend,"

            case .night:
                // "Gute Nacht" says goodbye; opening the app is a hello.
                return "Hallo,"
            }
        }

        var greetingWithoutComma: LocalizedStringResource {
            switch self {
            case .morning:
                return "Guten Morgen"

            case .noon:
                return "Guten Mittag"

            case .afternoon:
                return "Guten Nachmittag"

            case .evening:
                return "Guten Abend"

            case .night:
                return "Hallo"
            }
        }
    }
}
