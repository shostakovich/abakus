/// The headings that group the Kasse's expenses and activities, counted from today as `Abakus.Kasse.Periods` counts
/// them.
public enum KasseHeading: Hashable, Sendable {
    case upcoming, today, yesterday, thisWeek, earlierThisWeek, lastWeek, earlierThisMonth, lastMonth, earlierThisYear
    case lastYear, older

    /// Expenses can lie ahead; this week, from Monday, comes before the month's rules.
    public init(expenseOn date: DateWithoutTime, today: DateWithoutTime) {
        if date > today {
            self = .upcoming
        } else if date >= today.mondayOfWeek {
            self = .thisWeek
        } else {
            self.init(monthOf: date, today: today)
        }
    }

    /// An activity's day: today, yesterday, earlier this week from Monday and last week come before the month's rules.
    public init(activityOn date: DateWithoutTime, today: DateWithoutTime) {
        let week = today.mondayOfWeek
        if date >= today {
            self = .today
        } else if date == today.addingDays(-1) {
            self = .yesterday
        } else if date >= week {
            self = .earlierThisWeek
        } else if date >= week.addingDays(-7) {
            self = .lastWeek
        } else {
            self.init(monthOf: date, today: today)
        }
    }

    private init(monthOf date: DateWithoutTime, today: DateWithoutTime) {
        let lastMonth = today.firstOfMonth.addingMonths(-1)
        if (date.year, date.month) == (today.year, today.month) {
            self = .earlierThisMonth
        } else if (date.year, date.month) == (lastMonth.year, lastMonth.month) {
            self = .lastMonth
        } else if date.year == today.year {
            self = .earlierThisYear
        } else if date.year == today.year - 1 {
            self = .lastYear
        } else {
            self = .older
        }
    }

    public var title: String {
        switch self {
        case .upcoming: "Bevorstehend"
        case .today: "Heute"
        case .yesterday: "Gestern"
        case .thisWeek: "Diese Woche"
        case .earlierThisWeek: "Früher in dieser Woche"
        case .lastWeek: "Letzte Woche"
        case .earlierThisMonth: "Früher in diesem Monat"
        case .lastMonth: "Letzter Monat"
        case .earlierThisYear: "Früher in diesem Jahr"
        case .lastYear: "Letztes Jahr"
        case .older: "Älter"
        }
    }
}
