import QtQuick

Item {
    id: plot
    property int point: 3
    property real peak: 0
    property real actual: -1
    property var levels: []
    property var points: []
    property bool stepped: false
    property real maximum: 100
    property color ink: "#52647b"
    property color grid: "#dee5ee"
    property color accent: "#0762c5"
    property color gold: Window.window?.dark ? "#ffc849" : "#e38a08"
    readonly property bool moving: visible && Window.window?.motion === true && Window.window?.visible === true && Window.window?.visibility !== Window.Minimized
    signal edited(var nodes)
    function speed(i) {
        let n = points[i];
        return n ? (stepped ? (levels[n[1]] ?? 0) : n[1]) : 0;
    }
    function px(t) {
        return graph.width * Math.max(0, Math.min(1, (t - 20) / 70));
    }
    function py(v) {
        return graph.height * (1 - Math.max(0, Math.min(1, v / maximum)));
    }
    function roundEven(value) {
        let n = Math.floor(value);
        return Math.abs(value - n - .5) < 1e-8 ? n + n % 2 : Math.round(value);
    }
    function at(t) {
        if (!points.length)
            return 0;
        if (t <= points[0][0])
            return speed(0);
        for (let i = 1; i < points.length; i++) {
            if (t >= points[i][0])
                continue;
            let dx = points[i][0] - points[i - 1][0];
            return speed(i - 1) + (stepped ? 0 : roundEven((t - points[i - 1][0]) * (speed(i) - speed(i - 1)) / dx));
        }
        return speed(6);
    }
    function move(t, v) {
        let a = points.slice(), i = point;
        if (!a[i])
            return;
        let top = stepped ? levels.length - 1 : maximum;
        a[i] = [Math.max(i ? a[i - 1][0] + 3 : 20, Math.min(i < 6 ? a[i + 1][0] - 3 : 90, t)), i === 6 ? top : Math.max(i ? a[i - 1][1] : stepped ? 1 : 0, Math.min(a[i + 1][1], v))];
        edited(a);
    }
    activeFocusOnTab: true
    Keys.onPressed: event => {
        let dx = event.key === Qt.Key_Left ? -1 : event.key === Qt.Key_Right ? 1 : 0;
        let dy = event.key === Qt.Key_Down ? -1 : event.key === Qt.Key_Up ? 1 : 0;
        if ((!dx && !dy) || !points[point])
            return;
        move(points[point][0] + dx, points[point][1] + dy * (stepped ? 1 : 10));
        event.accepted = true;
    }
    onPointsChanged: graph.requestPaint()
    onLevelsChanged: graph.requestPaint()
    onSteppedChanged: graph.requestPaint()
    onMaximumChanged: graph.requestPaint()
    onGridChanged: graph.requestPaint()
    Repeater {
        model: 5
        Text {
            required property int index
            text: Math.round(plot.maximum * (1 - index / 4))
            color: plot.ink
            font.pixelSize: 12
            x: graph.x - width - 9
            y: graph.y + graph.height * index / 4 - height / 2
        }
    }
    Repeater {
        model: 8
        Text {
            required property int index
            text: (20 + 10 * index) + (index === 7 ? "°C" : "")
            color: plot.ink
            font.pixelSize: 12
            x: graph.x + graph.width * index / 7 - width / 2
            y: graph.y + graph.height + 8
        }
    }
    Canvas {
        id: graph
        anchors.fill: parent
        anchors.leftMargin: 47
        anchors.rightMargin: 18
        anchors.topMargin: 15
        anchors.bottomMargin: 30
        onPaint: {
            let c = getContext("2d");
            c.reset();
            c.strokeStyle = plot.grid;
            for (let i = 0; i <= 4; i++) {
                c.beginPath();
                c.moveTo(0, height * i / 4);
                c.lineTo(width, height * i / 4);
                c.stroke();
            }
            for (let i = 0; i <= 7; i++) {
                c.beginPath();
                c.moveTo(width * i / 7, 0);
                c.lineTo(width * i / 7, height);
                c.stroke();
            }
            if (!plot.points.length)
                return;
            c.strokeStyle = plot.accent;
            c.lineWidth = 2.6;
            c.lineJoin = "round";
            c.beginPath();
            c.moveTo(0, plot.py(plot.speed(0)));
            for (let i = 0; i < plot.points.length; i++) {
                let x = plot.px(plot.points[i][0]);
                if (plot.stepped && i)
                    c.lineTo(x, plot.py(plot.speed(i - 1)));
                c.lineTo(x, plot.py(plot.speed(i)));
            }
            c.lineTo(width, 0);
            c.stroke();
            c.lineTo(width, height);
            c.lineTo(0, height);
            c.closePath();
            let fade = c.createLinearGradient(0, 0, 0, height);
            fade.addColorStop(0, Qt.alpha(plot.accent, .17));
            fade.addColorStop(1, Qt.alpha(plot.accent, .016));
            c.fillStyle = fade;
            c.fill();
        }
        Repeater {
            model: plot.points.length
            delegate: Rectangle {
                required property int index
                property bool selected: index === plot.point
                width: selected ? 16 : 12
                height: width
                radius: width / 2
                x: plot.px(plot.points[index]?.[0] ?? 20) - radius
                y: plot.py(plot.speed(index)) - radius
                color: selected ? plot.accent : "white"
                border.color: selected ? "white" : plot.accent
                border.width: selected ? 2 : 2.6
                Rectangle {
                    anchors.centerIn: parent
                    visible: parent.selected
                    width: 26
                    height: 26
                    radius: 13
                    color: Qt.alpha(plot.accent, .2)
                }
            }
        }
        Item {
            id: marker
            visible: plot.peak > 0 && plot.actual >= 0
            property real temp: plot.peak
            property real rpm: plot.actual
            Behavior on temp {
                enabled: plot.moving && marker.temp > 0
                NumberAnimation {
                    duration: 380
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on rpm {
                enabled: plot.moving && marker.rpm >= 0
                NumberAnimation {
                    duration: 380
                    easing.type: Easing.OutCubic
                }
            }
            x: plot.px(temp)
            y: plot.py(rpm)
            Canvas {
                id: guide
                x: -marker.x
                y: -marker.y
                width: graph.width
                height: graph.height
                onXChanged: requestPaint()
                onYChanged: requestPaint()
                onPaint: {
                    let c = getContext("2d");
                    c.reset();
                    c.strokeStyle = plot.gold;
                    c.lineWidth = 1.3;
                    c.setLineDash([4, 3]);
                    c.beginPath();
                    c.moveTo(-x, 0);
                    c.lineTo(-x, height);
                    c.moveTo(0, -y);
                    c.lineTo(-x, -y);
                    c.stroke();
                }
            }
            Rectangle {
                x: -6.4
                y: -6.4
                width: 12.8
                height: 12.8
                radius: 6.4
                border.width: 2
                border.color: "white"
                color: plot.gold
            }
        }
        MouseArea {
            anchors.fill: parent
            anchors.margins: -14
            hoverEnabled: true
            cursorShape: hit(mouseX - 14, mouseY - 14) >= 0 || pressed ? Qt.PointingHandCursor : Qt.ArrowCursor
            function hit(x, y) {
                let best = 21, selected = -1;
                for (let i = 0; i < plot.points.length; i++) {
                    let d = Math.hypot(x - plot.px(plot.points[i][0]), y - plot.py(plot.speed(i)));
                    if (d < best) {
                        selected = i;
                        best = d;
                    }
                }
                return selected;
            }
            onPressed: mouse => {
                let i = hit(mouse.x - 14, mouse.y - 14);
                if (i < 0) {
                    mouse.accepted = false;
                    return;
                }
                plot.point = i;
                plot.forceActiveFocus();
            }
            onPositionChanged: mouse => {
                if (!pressed)
                    return;
                let t = plot.roundEven(20 + 70 * (mouse.x - 14) / graph.width);
                let v = plot.roundEven(plot.maximum * (1 - (mouse.y - 14) / graph.height) / 10) * 10;
                if (plot.stepped) {
                    let best = 1;
                    for (let j = 2; j < plot.levels.length; j++)
                        if (Math.abs(plot.levels[j] - v) <= Math.abs(plot.levels[best] - v))
                            best = j;
                    v = best;
                }
                plot.move(t, v);
            }
        }
    }
}
