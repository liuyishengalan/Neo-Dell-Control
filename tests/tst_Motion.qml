import QtQuick
import QtTest
import "../gui"

TestCase {
    name: "Motion"
    when: windowShown
    Window {
        id: win
        visible: true
        width: 800
        height: 580
        property bool motion: true
        ViewMotion {
            id: transition
            enabled: win.visible && win.motion
            selection: 0
        }
        Rotor {
            id: fan
            width: 64
            height: 64
            maximum: 3900
        }
        Trend {
            id: chart
            y: 70
            width: 780
            height: 150
            axes: true
        }
        TargetSlider {
            id: slider
            y: 550
            width: 400
            track: "gray"
            accent: "blue"
            surface: "white"
            to: 5600
            value: selectedTarget < 0 ? to : Math.min(to, selectedTarget)
            property int selectedTarget: -1
            onAdjusted: target => selectedTarget = target
        }
        Plot {
            id: plot
            y: 240
            width: 720
            height: 300
            levels: [0, 1500, 2300, 3900]
            maximum: 3900
            points: [[25, 1], [40, 1], [50, 2], [60, 2], [70, 3], [78, 3], [85, 3]]
            stepped: true
            onEdited: nodes => points = nodes
        }
    }
    function test_transitions() {
        win.motion = true;
        compare(transition.progress, 1);
        transition.selection = 1;
        tryCompare(transition, "running", true);
        compare(transition.direction, 1);
        wait(45);
        verify(transition.progress > 0 && transition.progress < 1);
        transition.selection = 0;
        compare(transition.direction, -1);
        tryCompare(transition, "running", false);
        compare(transition.offset, 0);
        transition.selection = 2;
        win.motion = false;
        verify(!transition.running);
        compare(transition.progress, 1);
        transition.selection = 0;
        verify(!transition.running);
        win.motion = true;
        transition.selection = 1;
        win.hide();
        tryCompare(transition, "running", false);
        compare(transition.progress, 1);
        win.show();
    }
    function test_target() {
        compare(slider.value, 5600);
        mouseClick(slider, slider.width - 10, slider.height / 2);
        compare(slider.selectedTarget, 5600);
        mouseClick(slider, slider.width / 2, slider.height / 2);
        compare(slider.selectedTarget, 2800);
        mouseClick(slider, slider.width - 1, slider.height / 2);
        compare(slider.selectedTarget, 5600);
        mouseDrag(slider, slider.width / 2, slider.height / 2, slider.width / 2 - 1, 0);
        compare(slider.selectedTarget, 5600);
    }
    function test_rotor() {
        win.motion = false;
        fan.rpm = 2800;
        compare(fan.shown, 2800);
        win.motion = true;
        tryCompare(fan, "animate", true);
        fan.rpm = 3900;
        wait(140);
        verify(fan.shown > 2800 && fan.shown < 3900);
        tryCompare(fan, "shown", 3900);
        win.motion = false;
        fan.rpm = 1700;
        compare(fan.shown, 1700);
        win.motion = true;
        fan.rpm = 0;
        compare(fan.shown, 0);
        win.hide();
        verify(!fan.animate);
        win.show();
    }
    function test_chart() {
        win.motion = true;
        tryCompare(chart, "animate", true);
        let a = [];
        for (let i = 0; i < 60; i++)
            a.push(50 + i % 10);
        chart.values = a;
        chart.values = a.concat([53]);
        compare(chart.phase, 0);
        wait(165);
        verify(chart.progress > 0 && chart.progress < 1);
        verify(chart.phase < chart.progress);
        tryCompare(chart, "progress", 1);
        chart.values = a.concat([undefined, 64]);
        compare(chart.tangent(60), 0);
        win.motion = false;
        compare(chart.phase, 1);
        compare(chart.low, 47);
        compare(chart.high, 67);
        win.motion = true;
    }
    function test_curve() {
        compare(plot.at(49), 1500);
        compare(plot.at(50), 2300);
        plot.point = 3;
        plot.move(85, 1);
        compare(plot.points[3], [67, 2]);
        plot.point = 6;
        plot.move(90, 1);
        compare(plot.points[6], [90, 3]);
        plot.stepped = false;
        plot.points = [[25, 1000], [40, 1500], [50, 2000], [60, 2500], [70, 3000], [78, 3500], [85, 3900]];
        compare(plot.at(45), 1750);
        plot.peak = 56;
        plot.actual = 2350;
        wait(80);
    }
}
