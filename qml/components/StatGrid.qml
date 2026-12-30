import QtQuick

// Lays stat cards out in equal widths across the page. Every row is full: where the page is too
// narrow for all of them side by side, four cards become two by two rather than three and one.
//
// Each card takes its width from here: StatCard { width: stats.cellWidth }
Grid {
    id: root

    // The narrowest a card may get before there are fewer of them to a row.
    property real minimumCellWidth: 220

    readonly property real cellWidth: Math.floor((root.width - root.spacing * (root.columns - 1)) / root.columns)

    spacing: 18
    columns: {
        const count = Math.max(1, root.children.length)
        for (let c = count; c > 1; c--) {
            if (count % c === 0 && (root.width - root.spacing * (c - 1)) / c >= root.minimumCellWidth) return c
        }
        return 1
    }
}
