import QtQuick

// A dated series. Missing days take real horizontal space and never become zeroes.
Item {
    id: graph
    required property var entries
    required property color line
    required property color muted
    required property color grid
    required property color surface
    property int selected: -1
    readonly property int count: entries.length
    readonly property int cursor: Math.max(0, Math.min(count - 1, selected < 0 ? count - 1 : selected))
    readonly property var point: entries[cursor] || ({})
    readonly property var values: entries.map(v => v.wh)
    readonly property var dates: entries.map(v => Date.parse(v.date + "T00:00:00Z"))
    readonly property real high: count ? Math.ceil(Math.max(...values) + .35) : 1
    readonly property real low: count ? Math.max(0, Math.floor(Math.min(...values) - .35)) : 0
    readonly property real plotLeft: 56
    readonly property real plotRight: width - 12
    readonly property real plotTop: 12
    readonly property real plotBottom: height - 32
    activeFocusOnTab: true
    Accessible.role: Accessible.Chart
    Accessible.name: count ? point.date + "   " + point.wh + " Wh" : ""
    Keys.onLeftPressed: selected = Math.max(0, cursor - 1)
    Keys.onRightPressed: selected = Math.min(count - 1, cursor + 1)
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Home || event.key === Qt.Key_End) {
            selected = event.key === Qt.Key_Home ? 0 : -1;
            event.accepted = true;
        }
    }
    onEntriesChanged: selected = -1

    function xAt(i) {
        if (count < 2) return (plotLeft + plotRight) / 2;
        return plotLeft + (plotRight - plotLeft) * (dates[i] - dates[0]) / (dates[count - 1] - dates[0]);
    }
    function yAt(i) {
        return plotTop + (plotBottom - plotTop) * (high - values[i]) / (high - low);
    }
    function inspect(px) {
        let best = 0;
        for (let i = 1; i < count; ++i)
            if (Math.abs(px - xAt(i)) < Math.abs(px - xAt(best))) best = i;
        selected = best;
    }
    Rectangle {
        anchors.fill: parent
        anchors.margins: -5
        color: "transparent"
        radius: 9
        border.width: graph.activeFocus ? 1 : 0
        border.color: graph.line
    }
    Repeater {
        model: 3
        delegate: Item {
            required property int index
            x: graph.plotLeft
            y: graph.plotTop + (graph.plotBottom - graph.plotTop) * index / 2
            width: graph.plotRight - graph.plotLeft
            Rectangle { width: parent.width; height: 1; color: graph.grid }
            Text {
                anchors.right: parent.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                font.pixelSize: 12
                color: graph.muted
                text: (graph.high + (graph.low - graph.high) * index / 2) + " Wh"
            }
        }
    }
    Canvas {
        id: plot
        anchors.fill: parent
        property var points: graph.entries
        property color tint: graph.line
        onPointsChanged: requestPaint()
        onTintChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()
        onPaint: {
            let c = getContext("2d");
            c.clearRect(0, 0, width, height);
            if (graph.count < 2) return;
            let shade = c.createLinearGradient(0, graph.plotTop, 0, graph.plotBottom);
            shade.addColorStop(0, Qt.rgba(tint.r, tint.g, tint.b, .20));
            shade.addColorStop(1, Qt.rgba(tint.r, tint.g, tint.b, .01));
            c.beginPath();
            c.moveTo(graph.xAt(0), graph.yAt(0));
            for (let i = 1; i < graph.count; ++i) c.lineTo(graph.xAt(i), graph.yAt(i));
            c.strokeStyle = tint;
            c.lineJoin = "round";
            c.lineWidth = 2.4;
            c.stroke();
            c.lineTo(graph.plotRight, graph.plotBottom);
            c.lineTo(graph.plotLeft, graph.plotBottom);
            c.closePath();
            c.fillStyle = shade;
            c.fill();
        }
    }
    Rectangle {
        visible: graph.count > 0
        x: graph.xAt(graph.cursor)
        y: graph.plotTop
        width: 1
        height: graph.plotBottom - graph.plotTop
        color: graph.line
        opacity: .38
    }
    Rectangle {
        visible: graph.count > 0
        x: graph.xAt(graph.cursor) - width / 2
        y: (graph.count ? graph.yAt(graph.cursor) : 0) - height / 2
        width: 12
        height: width
        radius: width / 2
        color: graph.line
        border.width: 2
        border.color: graph.surface
    }
    Repeater {
        model: graph.count > 1 ? 2 : 0
        delegate: Text {
            required property int index
            x: index ? graph.plotRight - width : graph.plotLeft
            y: graph.plotBottom + 10
            font.pixelSize: 12
            color: graph.muted
            text: graph.entries[index ? graph.count - 1 : 0]?.date || ""
        }
    }
    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        onPositionChanged: m => graph.inspect(m.x)
        onPressed: m => { graph.forceActiveFocus(); graph.inspect(m.x); }
        onExited: graph.selected = -1
    }
}
