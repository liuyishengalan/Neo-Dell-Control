import QtQuick
import QtQuick.Controls

Rectangle {
    id: caption
    required property var host
    implicitWidth: 127
    implicitHeight: 38
    color: host.surface
    border.color: host.edge
    radius: 20
    Row {
        anchors.centerIn: parent
        Repeater {
            model: ["minimize", caption.host.maximized ? "restore" : "maximize", "close"]
            delegate: Button {
                id: action
                required property int index
                required property string modelData
                width: 39
                height: 32
                padding: 0
                text: [caption.host.words.Minimize, caption.host.maximized ? caption.host.words.Restore : caption.host.words.Maximize, caption.host.backend.trayAvailable ? caption.host.words.MinimizeToTray : caption.host.words.Close][index]
                ToolTip.visible: hovered
                ToolTip.text: text
                opacity: down ? .65 : 1
                background: Rectangle {
                    radius: 16
                    color: action.hovered ? (action.index === 2 ? "firebrick" : caption.host.soft) : "transparent"
                    border.color: action.visualFocus ? caption.host.accent : "transparent"
                }
                contentItem: Glyph {
                    kind: action.modelData
                    size: 16
                    tint: action.hovered ? (action.index === 2 ? "white" : caption.host.accent) : caption.host.muted
                }
                onClicked: {
                    if (index === 0)
                        caption.host.showMinimized();
                    else if (index === 1)
                        caption.host.toggleZoom();
                    else
                        caption.host.close();
                }
            }
        }
    }
}
