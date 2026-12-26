import QtQuick
import QtQuick.Shapes

// The native symbol fonts are optional on Linux. Paths use Windows view boxes.
Item {
    id: icon
    required property string kind
    property color tint
    property string symbolFont: Window.window?.symbolFont || ""
    property int size: 18
    implicitWidth: size
    implicitHeight: size
    readonly property var codes: ({
            lock: 0xE72E,
            warning: 0xE7BA,
            keyboard: 0xE765,
            home: 0xE80F,
            temperature: 0xE9CA,
            power: 0xE945,
            info: 0xE946,
            optimized: 0xE9D9,
            quiet: 0xE74F,
            performance: 0xEC4A,
            battery: 0xE83F,
            copy: 0xE8C8,
            shield: 0xEA18,
            next: 0xE76C,
            previous: 0xE76B,
            reset: 0xE777,
            external: 0xE8A7,
            language: 0xE774,
            check: 0xE73E
        })
    readonly property var paths: ({
            lock: "M4 9H16V18H4Z M6 9V6A4 4 0 0 1 14 6V9 M10 12V15",
            warning: "M9 3Q10 1 11 3L19 17H1Z M10 7V11 M10 14V14.2",
            keyboard: "M1 4H19V16H1Z M4 7H4.1 M7 7H7.1 M10 7H10.1 M13 7H13.1 M16 7H16.1 M4 10H4.1 M7 10H7.1 M10 10H10.1 M13 10H13.1 M16 10H16.1 M6 13H14",
            home: "M2 9L9 2.5Q10 1.5 11 2.5L18 9V17Q18 18 17 18H13V12H7V18H3Q2 18 2 17Z",
            temperature: "M7.5 11V4 A2.5 2.5 0 0 1 12.5 4V11 A4.25 4.25 0 1 1 7.5 11Z M10 7V14 M10 13A1 1 0 1 0 10.1 13 M15 4H17 M15 7H16.5 M15 10H17",
            power: "M11 1L4.5 11H9L8 19L15.5 8.5H11Z",
            info: "M10 1.5A8.5 8.5 0 1 1 9.99 1.5 M10 9V14 M10 5.6V6.1",
            optimized: "M3 3H17Q18 3 18 4V14Q18 15 17 15H3Q2 15 2 14V4Q2 3 3 3Z M7 18H13 M10 15V18 M5 10H7L9 6L11 12L13 9H15",
            quiet: "M2 8H5L9 4V16L5 12H2Z M13 8L18 13 M18 8L13 13",
            performance: "M1 13A9 9 0 0 1 19 13 M3.5 7L5 8.5 M10 4V6 M10 13L16 7 M10 11.5A1.5 1.5 0 1 0 10.01 11.5",
            battery: "M2 5H15Q16 5 16 6V14Q16 15 15 15H2Q1 15 1 14V6Q1 5 2 5Z M18.5 8V12 M4 8V12 M7 8V12 M10 8V12",
            copy: "M7 2H16Q18 2 18 4V13H7Z M4 6H2V16Q2 18 4 18H13V16",
            shield: "M10 2Q13 4 17 4V9Q17 15 10 18.5Q3 15 3 9V4Q7 4 10 2Z",
            previous: "M13.5 2L5.5 10L13.5 18",
            next: "M6.5 2L14.5 10L6.5 18",
            reset: "M2 3V9H8 M2.5 8A7.5 7.5 0 1 1 4 15",
            external: "M9 4H3V17H16V11 M10 10L18 2 M12 2H18V8",
            language: "M10 1.5A8.5 8.5 0 1 1 9.99 1.5 M1.5 10H18.5 M10 1.5C4 5 4 15 10 18.5C16 15 16 5 10 1.5",
            check: "M2 10L7 15L18 4",
            levels: "M2 13V10H5V13Z M7 13V6H10V13Z M12 13V2H15V13Z",
            tune: "M1 5H4 M8 5H15 M1 11H9 M13 11H15 M4 5A2 2 0 1 0 8 5A2 2 0 1 0 4 5 M9 11A2 2 0 1 0 13 11A2 2 0 1 0 9 11",
            menu: "M1,2 H17 M1,8 H17 M1,14 H17",
            minimize: "M2.5,8 H13.5",
            maximize: "M4,2.5 H12 Q13.5,2.5 13.5,4 V12 Q13.5,13.5 12,13.5 H4 Q2.5,13.5 2.5,12 V4 Q2.5,2.5 4,2.5 Z",
            restore: "M5.5,4.5 V3 Q5.5,1.5 7,1.5 H13 Q14.5,1.5 14.5,3 V9 Q14.5,10.5 13,10.5 H11.5 M3,5 H9.5 Q11,5 11,6.5 V13 Q11,14.5 9.5,14.5 H3 Q1.5,14.5 1.5,13 V6.5 Q1.5,5 3,5 Z",
            close: "M3,3 L13,13 M13,3 L3,13",
            gpu: "M1,4 H17 V14 H1 Z M4,14 V16 H11 V14 M11,9 A3,3 0 1 1 5,9 A3,3 0 1 1 11,9 M13,7 H15 M13,10 H15 M1,2 V16",
            cpu: "M3,3 H15 V15 H3 Z M6,6 H12 V12 H6 Z M6,0 V3 M9,0 V3 M12,0 V3 M6,15 V18 M9,15 V18 M12,15 V18 M0,6 H3 M0,9 H3 M0,12 H3 M15,6 H18 M15,9 H18 M15,12 H18"
        })
    readonly property bool nativeSymbol: !!symbolFont && !!codes[kind]
    Text {
        anchors.centerIn: parent
        visible: icon.nativeSymbol
        color: icon.tint
        font.family: icon.symbolFont
        font.pixelSize: icon.size
        text: visible ? String.fromCharCode(icon.codes[icon.kind]) : ""
    }
    Shape {
        visible: !icon.nativeSymbol
        anchors.centerIn: parent
        width: icon.kind === "menu" ? 18 : icon.codes[icon.kind] ? 20 : icon.kind === "cpu" || icon.kind === "gpu" ? 19 : 16
        height: icon.kind === "menu" ? 16 : width
        scale: icon.size / width
        ShapePath {
            strokeColor: icon.tint
            fillColor: "transparent"
            strokeWidth: icon.kind === "menu" ? 1.65 : icon.kind === "cpu" || icon.kind === "gpu" ? 1.35 : 1.4
            joinStyle: ShapePath.RoundJoin
            capStyle: ShapePath.RoundCap
            PathSvg {
                path: icon.paths[icon.kind] || ""
            }
        }
    }
}
