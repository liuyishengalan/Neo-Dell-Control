import QtQuick

// Animate a view change once. Measurement updates never restart the transition.
NumberAnimation {
    id: motion
    required property bool enabled
    required property int selection
    property real progress: 1
    property int previous: -1
    property int direction: 1
    readonly property real offset: direction * (1 - progress)
    target: motion
    property: "progress"
    from: 0
    to: 1
    duration: 175
    easing.type: Easing.OutCubic
    Component.onCompleted: previous = selection
    onSelectionChanged: {
        if (previous < 0 || previous === selection)
            return;
        direction = selection > previous ? 1 : -1;
        previous = selection;
        if (enabled)
            restart();
    }
    onEnabledChanged: if (!enabled && running)
        complete()
}
