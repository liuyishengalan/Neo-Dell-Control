import QtQuick

Item {
    id: chart
    property var values: []
    property color line: "#0762c5"
    property color muted: "#52647b"
    property string unit: "°C"
    property bool axes: false
    property int cadence: 2000
    property string seriesName: ""
    property string previousName: ""
    property string samplesLabel: "Last 60 samples"
    property string nowLabel: "Now"
    property real low: 0
    property real high: 1
    property real oldLow: 0
    property real oldHigh: 1
    property real shift: 1
    property real elapsed: 2000
    property bool valid: false
    readonly property bool animate: visible && Window.window?.visible === true && Window.window?.visibility !== Window.Minimized && Window.window?.motion === true
    readonly property real phase: Math.min(1, elapsed / cadence)
    readonly property real progress: {
        let t = Math.min(1, elapsed / 410);
        return t * t * (3 - 2 * t);
    }
    readonly property real bottomValue: oldLow + (low - oldLow) * progress
    readonly property real topValue: oldHigh + (high - oldHigh) * progress
    function numeric(x) {
        return typeof x === "number" && isFinite(x);
    }
    function tangent(i) {
        if (!numeric(values[i - 1]) || !numeric(values[i]) || !numeric(values[i + 1]))
            return 0;
        let a = values[i] - values[i - 1], b = values[i + 1] - values[i];
        return a * b > 0 ? 2 * a * b / (a + b) : 0;
    }
    onValuesChanged: {
        let a = values.slice(-60).filter(v => numeric(v));
        let smooth = animate && valid && values.length > 1 && previousName === seriesName;
        previousName = seriesName;
        valid = !!a.length;
        if (valid) {
            let min = Math.min(...a), max = Math.max(...a);
            let pad = Math.max((max - min) * .18, unit === "RPM" ? 150 : unit === "W" ? .5 : 1);
            let l = bottomValue, h = topValue;
            shift = 1 + Math.min(.35, (1 - phase) * shift);
            low = Math.floor(min - pad);
            high = Math.ceil(max + pad);
            oldLow = smooth ? l : low;
            oldHigh = smooth ? h : high;
            elapsed = smooth ? 0 : cadence;
        }
        started = Date.now();
        refresh();
    }
    property double started: 0
    readonly property real plotLeft: axes ? 63 : 4
    readonly property real plotRight: width - (axes ? 12 : 6)
    readonly property real plotTop: axes ? 10 : 5
    readonly property real span: height - (axes ? 39 : 11)
    readonly property real step: Math.max(0, (plotRight - plotLeft) / 59)
    readonly property real offset: (1 - phase) * shift * step
    readonly property real factor: span / (topValue - bottomValue)
    function refresh() {
        if (!visible)
            return;
        grid.requestPaint();
        trail.requestPaint();
        tip.requestPaint();
    }
    onAnimateChanged: {
        if (!animate)
            elapsed = cadence;
        refresh();
    }
    onVisibleChanged: if (visible)
        Qt.callLater(chart.refresh)
    onLineChanged: refresh()
    onMutedChanged: refresh()
    onSamplesLabelChanged: refresh()
    onNowLabelChanged: refresh()
    Timer {
        interval: 40
        repeat: true
        running: chart.animate && chart.valid && chart.phase < 1
        onTriggered: {
            chart.elapsed = Math.min(chart.cadence, Math.max(chart.elapsed + 1, Date.now() - chart.started));
            tip.requestPaint();
        }
    }
    // A newly visible layout can finish sizing after the first paint request.
    component ChartCanvas: Canvas {
        id: layerCanvas
        contextType: "2d"
        onAvailableChanged: if (available)
            Qt.callLater(layerCanvas.requestPaint)
        onWidthChanged: Qt.callLater(layerCanvas.requestPaint)
        onHeightChanged: Qt.callLater(layerCanvas.requestPaint)
    }
    ChartCanvas {
        id: grid
        visible: chart.axes
        anchors.fill: parent
        onPaint: {
            let c = getContext("2d");
            c.reset();
            c.clearRect(0, 0, width, height);
            c.fillStyle = chart.muted;
            c.font = "12px sans-serif";
            c.fillText(chart.samplesLabel, chart.plotLeft, height - 5);
            c.fillText(chart.nowLabel, chart.plotRight - 40, height - 5);
            if (!chart.valid) {
                c.fillText("—", width / 2, height / 2);
                return;
            }
            c.strokeStyle = Qt.alpha(chart.muted, .18);
            for (let k = 0; k < 3; k++) {
                let y = chart.plotTop + chart.span * k / 2;
                c.fillText((chart.high - (chart.high - chart.low) * k / 2) + " " + chart.unit, 0, y + 4);
                c.beginPath();
                c.moveTo(chart.plotLeft, y);
                c.lineTo(chart.plotRight, y);
                c.stroke();
            }
        }
    }
    function style(c) {
        let g = c.createLinearGradient(0, 4, 0, span + 8);
        g.addColorStop(0, Qt.alpha(line, 58 / 255));
        g.addColorStop(1, Qt.alpha(line, 0));
        c.fillStyle = g;
        c.strokeStyle = line;
        c.lineWidth = axes ? 2.2 : 1.85;
        c.lineJoin = "round";
        c.lineCap = "round";
    }
    function fillUnder(c, start, end) {
        c.stroke();
        c.lineTo(end, span + 8);
        c.lineTo(start, span + 8);
        c.closePath();
        c.fill();
    }
    Item {
        visible: chart.valid && chart.step > 0 && chart.span > 0
        x: chart.plotLeft - 1
        y: chart.plotTop - 4
        width: chart.plotRight - chart.plotLeft + 4
        height: chart.span + 8
        clip: true
        // Retain the history between readings. Only its position and scale animate.
        ChartCanvas {
            id: trail
            width: Math.ceil(chart.step * 60) + 4
            height: parent.height
            readonly property real end: width - 2 - chart.step
            x: 1 + chart.plotRight - chart.plotLeft - (width - 2) + chart.offset
            y: (chart.topValue - chart.high) * chart.factor
            transform: Scale {
                origin.y: 4
                yScale: (chart.high - chart.low) / (chart.topValue - chart.bottomValue)
            }
            onPaint: {
                let c = getContext("2d");
                c.reset();
                c.clearRect(0, 0, width, height);
                if (!chart.valid || chart.span <= 0)
                    return;
                chart.style(c);
                const a = chart.values, n = a.length - 1, u = chart.span / (chart.high - chart.low);
                let start = null, x = 0, y = 0;
                for (let i = 0; i < n; i++) {
                    if (!chart.numeric(a[i]))
                        continue;
                    let xx = end - (n - 1 - i) * chart.step, yy = 4 + (chart.high - a[i]) * u;
                    if (start === null) {
                        start = xx;
                        c.beginPath();
                        c.moveTo(xx, yy);
                    } else {
                        let bend = chart.step / 3;
                        c.bezierCurveTo(x + bend, y - u * chart.tangent(i - 1) / 3, xx - bend, yy + u * chart.tangent(i) / 3, xx, yy);
                    }
                    x = xx;
                    y = yy;
                    if (i === n - 1 || !chart.numeric(a[i + 1])) {
                        chart.fillUnder(c, start, x);
                        start = null;
                    }
                }
            }
        }
        // A small texture covers the interpolated end segment and pulse.
        ChartCanvas {
            id: tip
            width: Math.ceil(chart.step) + 20
            height: parent.height
            x: 1 + chart.plotRight - chart.plotLeft - (width - 10)
            onPaint: {
                let c = getContext("2d");
                c.reset();
                c.clearRect(0, 0, width, height);
                const a = chart.values, i = a.length - 1;
                if (!chart.numeric(a[i]) || chart.span <= 0)
                    return;
                const t = chart.progress, x = width - 10, u = chart.factor;
                let y = 4 + (chart.topValue - a[i]) * u;
                if (chart.numeric(a[i - 1])) {
                    chart.style(c);
                    const x0 = x - chart.step + chart.offset, y0 = 4 + (chart.topValue - a[i - 1]) * u;
                    y = y0 + (y - y0) * t;
                    const bend = (x - x0) / 3;
                    c.beginPath();
                    c.moveTo(x0, y0);
                    c.bezierCurveTo(x0 + bend, y0 - u * chart.tangent(i - 1) * t / 3, x - bend, y, x, y);
                    chart.fillUnder(c, x0, x);
                }
                c.fillStyle = Qt.alpha(chart.line, .18 * (1 - t));
                c.beginPath();
                c.arc(x, y, 4 + 5 * t, 0, 2 * Math.PI);
                c.fill();
                c.fillStyle = chart.line;
                c.strokeStyle = Window.window?.surface || "white";
                c.lineWidth = 1.25;
                c.beginPath();
                c.arc(x, y, 3.5, 0, 2 * Math.PI);
                c.fill();
                c.stroke();
            }
        }
    }
}
