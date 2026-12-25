.pragma library

function targetForMode(levels, rpm, previous, remembered, custom) {
    if (levels.length < (custom ? 3 : 2) || (previous.mode === 2) === custom)
        return null;
    if (remembered)
        return remembered;
    if (custom) {
        // Level zero follows firmware policy. Never convert it to a stop request.
        let initial = previous.mode === 1 && previous.value > 0 ? levels[previous.value] : rpm;
        return { mode: 2, value: Math.min(levels[levels.length - 1], initial > 0 ? initial : levels[1]) };
    }
    let index = levels.findIndex((speed, i) => i > 0 && speed >= previous.value);
    return { mode: 1, value: index < 0 ? levels.length - 1 : index };
}

function maxRpmPlan(fans, tables) {
    // An omitted fan would be held at its initial level by the service.
    if (!fans.length || fans.length !== Object.keys(tables).length)
        return null;
    let rpm = [];
    for (let fan of fans) {
        let id = fan.slice(3);
        let levels = tables[id];
        if (!levels || levels.length < 3)
            return null;
        let maximum = levels[levels.length - 1];
        if (!Number.isInteger(maximum) || maximum <= 0)
            return null;
        rpm.push(id + "=" + maximum);
    }
    return {level: [], rpm: rpm, level_curve: [], curve: [], seconds: 30};
}

// A failed restore takes priority over advice to try a different target.
function rejectedLevelThree(session, fans, stageHint) {
    if (!session.error || session.restore_failed)
        return 0;
    let message = session.message || "";
    let match = /^(?:\[Errno 5\] )?level fan=(\d+) value=3\b/.exec(message)
             || /^Fan (\d+) requested level 3, reported level \d+ at \d+ RPM$/.exec(message);
    if (match)
        return Number(match[1]);
    // The Windows guard returns the translated stage refusal notice.
    for (let fan of fans) {
        let id = fan.slice(3);
        if (message === stageHint.replace("{0}", id).replace("{1}", "3"))
            return Number(id);
    }
    return 0;
}
