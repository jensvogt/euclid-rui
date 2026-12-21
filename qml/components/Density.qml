pragma Singleton
import QtQuick

// How much vertical room the interface takes - the settings page's "UI density".
//
// Every row height and every vertical gap that should follow the setting goes through here, as
// Density.row(26) or Density.space(12): the number is the layout as designed, at 100%, and the
// factor stretches or packs it from there. At 100% both return exactly what they are given, so
// nothing moves for anybody who leaves the slider alone.
//
// Vertical only, deliberately. Widths are worked out against horizontal gaps all over the
// application - two fields at (width - 20) / 2 beside a Row of spacing 20 - and scaling those
// gaps would push the second field off the edge. Text is not scaled either: this is about how
// much air there is between things, not how big they are.
QtObject {
    // AppSettings keeps it in [0.75, 1.25]; 1.0 if it is not there at all, e.g. in a test harness.
    readonly property real factor: (typeof appSettings !== "undefined" && appSettings)
                                   ? appSettings.uiDensity : 1.0

    // A gap, margin or padding between stacked things.
    function space(n) { return Math.round(n * factor) }

    // The height of one row of a list or table.
    function row(n) { return Math.round(n * factor) }
}
