// The service keeps the same two-integer request on both platforms.
.pragma library

function custom(limits) {
    return !!limits.mode && limits.custom !== false &&
           ["minStart", "maxStart", "minStop", "maxStop", "start", "stop"]
               .every(k => Number.isInteger(limits[k]));
}

function allowed(limits, start, stop) {
    return custom(limits) && start >= limits.minStart && start <= limits.maxStart &&
           stop >= limits.minStop && stop <= limits.maxStop && stop - start >= 5;
}

function options(limits) {
    const result = [];
    if (allowed(limits, 60, 80)) result.push("daily");
    if (allowed(limits, 50, 60)) result.push("desk");
    if (limits.standard || allowed(limits, 90, 100)) result.push("travel");
    if (custom(limits)) result.push("custom");
    if (limits.express) result.push("express");
    return result;
}

function pair(id, limits, low, high) {
    if (id === "daily") return [60, 80];
    if (id === "desk") return [50, 60];
    if (id === "travel") return limits.standard ? [0, 0] : [90, 100];
    if (id === "express") return [-2, -2];
    return [low, high];
}

function active(limits) {
    if (limits.mode === "Standard") return "travel";
    if (limits.mode === "Express" || limits.mode === "Fast") return "express";
    if (limits.mode !== "Custom") return "";
    for (const id of ["daily", "desk", "travel"]) {
        const target = pair(id, limits);
        if (target[0] === limits.start && target[1] === limits.stop) return id;
    }
    return "custom";
}

function changed(limits, target) {
    if (target[0] === -2 && target[1] === -2)
        return !!limits.express && active(limits) !== "express";
    if (target[0] === 0 && target[1] === 0)
        return !!limits.standard && limits.mode !== "Standard";
    return allowed(limits, target[0], target[1]) &&
           (limits.mode !== "Custom" || target[0] !== limits.start || target[1] !== limits.stop);
}
