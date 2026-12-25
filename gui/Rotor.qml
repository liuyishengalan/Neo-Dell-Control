import QtQuick

Item {
    id: rotor
    property color tint: "#0762c5"
    property real rpm: 0
    property bool spin: true
    property real maximum: 0
    property real shown: -1
    property real initial: 0
    property real elapsed: 0
    readonly property bool animate: spin && visible && Window.window?.visible === true && Window.window?.visibility !== Window.Minimized && Window.window?.motion === true
    readonly property real ratio: Math.max(0, Math.min(1, shown / Math.max(1, maximum)))
    onRpmChanged: {
        if (!animate || rpm <= 0 || shown < 0)
            shown = rpm;
        initial = shown;
        elapsed = 0;
    }
    onAnimateChanged: {
        shown = rpm;
        initial = rpm;
        elapsed = .38;
    }
    onRatioChanged: dial.requestPaint()
    onTintChanged: {
        dial.requestPaint();
        blades.requestPaint();
    }
    Timer {
        interval: 33
        repeat: true
        property double previous: 0
        onRunningChanged: previous = Date.now()
        running: rotor.animate && rotor.rpm > 0
        onTriggered: {
            let now = Date.now(), frameTime = Math.max(0, Math.min(.075, (now - previous) / 1000));
            previous = now;
            if (rotor.elapsed < .38) {
                rotor.elapsed += frameTime;
                let t = Math.min(1, rotor.elapsed / .38);
                rotor.shown = rotor.initial + (rotor.rpm - rotor.initial) * t * t * (3 - 2 * t);
            }
            blades.rotation = (blades.rotation + 150 * frameTime * rotor.ratio) % 360;
        }
    }
    Canvas {
        id: dial
        anchors.fill: parent
        onPaint: {
            let c = getContext("2d");
            c.reset();
            c.scale(width / 100, height / 100);
            c.lineWidth = 4.8;
            c.strokeStyle = Qt.alpha(rotor.tint, .15);
            c.beginPath();
            c.arc(50, 50, 46, 0, 2 * Math.PI);
            c.stroke();
            if (rotor.ratio > 0) {
                c.strokeStyle = rotor.tint;
                c.lineCap = "round";
                c.beginPath();
                c.arc(50, 50, 46, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * rotor.ratio * .9999);
                c.stroke();
            }
        }
    }
    Canvas {
        id: blades
        anchors.fill: parent
        onPaint: {
            let c = getContext("2d");
            c.reset();
            c.scale(width / 100, height / 100);
            c.translate(50, 50);
            let g = c.createLinearGradient(-4, -33, 4, -10);
            g.addColorStop(0, Qt.alpha(rotor.tint, .52));
            g.addColorStop(1, rotor.tint);
            c.fillStyle = g;
            for (let n = 0; n < 7; n++) {
                c.beginPath();
                c.moveTo(-3, -10);
                c.bezierCurveTo(-11, -17, -11, -31, 3, -33);
                c.quadraticCurveTo(10, -34, 16, -29);
                c.bezierCurveTo(5, -27, 8, -15, 3, -10);
                c.closePath();
                c.fill();
                c.rotate(2 * Math.PI / 7);
            }
            c.fillStyle = rotor.tint;
            c.beginPath();
            c.arc(0, 0, 7.7, 0, Math.PI * 2);
            c.fill();
        }
    }
}
