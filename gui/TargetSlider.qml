import QtQuick
import QtQuick.Controls

Slider {
    id: slider
    required property color track
    required property color accent
    required property color surface
    signal adjusted(int target)
    from: 0
    stepSize: 1
    onMoved: adjusted(Math.round(value))
    // Preserve the pointer offset on the thumb, including a click at full speed.
    MouseArea {
        anchors.fill: parent
        z: 1
        preventStealing: true
        property real grabOffset: 0
        function adjust(x) {
            let span = slider.availableWidth - slider.handle.width;
            if (span <= 0)
                return;
            let fraction = (x - grabOffset - slider.leftPadding - slider.handle.width / 2) / span;
            fraction = Math.max(0, Math.min(1, fraction));
            slider.adjusted(slider.valueAt(slider.mirrored ? 1 - fraction : fraction));
        }
        onPressed: mouse => {
            slider.forceActiveFocus(Qt.MouseFocusReason);
            let delta = mouse.x - slider.handle.x - slider.handle.width / 2;
            grabOffset = Math.abs(delta) <= slider.handle.width / 2 ? delta : 0;
            adjust(mouse.x);
        }
        onPositionChanged: mouse => {
            if (pressed)
                adjust(mouse.x);
        }
        onReleased: mouse => adjust(mouse.x)
    }
    background: Rectangle {
        x: slider.leftPadding
        y: slider.height / 2 - 3
        width: slider.availableWidth
        height: 6
        radius: 3
        color: slider.track
        Rectangle {
            width: parent.width * slider.visualPosition
            height: 6
            radius: 3
            color: slider.accent
        }
    }
    handle: Rectangle {
        implicitWidth: 18
        implicitHeight: 18
        radius: 9
        border.width: 3
        border.color: slider.accent
        color: slider.surface
        x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
        y: (slider.height - height) / 2
    }
}
