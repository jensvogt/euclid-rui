pragma Singleton
import QtQuick

QtObject {
    id: root
    property string pattern: "dd-MM-yyyy HH:mm:ss"

    // The zone everything is shown in, e.g. "Europe/Zurich", or empty for the computer's own - see
    // AppSettings::timeZone(). Read by every function below, so a binding that formats a date is
    // evaluated again when the zone changes.
    readonly property string timeZone: (typeof appSettings !== "undefined" && appSettings && appSettings.timeZone)
                                       ? appSettings.timeZone : ""
    // How to name that zone beside a time.
    readonly property string timeZoneLabel: root.timeZone.length > 0 ? root.timeZone : "local time"

    function format(isoString) {
        if (!isoString || isoString.length === 0)
            return "—"
        const date = new Date(isoString)
        if (isNaN(date.getTime()))
            return isoString
        return root.formatDate(date, root.pattern)
    }

    // A Date, in a Qt.formatDateTime() format. JavaScript only knows the computer's zone and UTC,
    // so any other one is formatted by AppSettings.
    function formatDate(date, format) {
        return root.timeZone.length > 0
            ? appSettings.formatInTimeZone(date.getTime(), format)
            : Qt.formatDateTime(date, format)
    }

    // The time of day right now, for a "Last updated" note.
    function now() {
        return root.formatDate(new Date(), "hh:mm:ss")
    }

    // Midnight at the start of today, and of this week's Monday, as Dates.
    function startOfToday() {
        if (root.timeZone.length > 0)
            return new Date(appSettings.startOfDayInTimeZone(false))
        const now = new Date()
        return new Date(now.getFullYear(), now.getMonth(), now.getDate())
    }
    function startOfWeek() {
        if (root.timeZone.length > 0)
            return new Date(appSettings.startOfDayInTimeZone(true))
        const start = root.startOfToday()
        // getDay() counts Sunday as 0.
        start.setDate(start.getDate() - (start.getDay() + 6) % 7)
        return start
    }
}
