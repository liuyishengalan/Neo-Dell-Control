.pragma library

// Use the keys reported by the service. Never derive available controls from a model name.
var keyboard = ["lightExt", "light", "timeoutAc", "timeoutBattery", "fnLock", "fnMode", "fnBehavior"]
var hardware = ["lid", "open", "usb", "graphics", "switchable", "direct", "optimus", "dock", "pl1", "pl2"]

function title(key, words) {
    if (key === "optimus") return "NVIDIA Optimus"
    const names = {dock: "DockIntegrated", light: "KeyLight", lightExt: "KeyLight", timeoutAc: "KeyAc",
                   timeoutBattery: "KeyBattery", fnLock: "FnLock", fnMode: "FnKeys",
                   fnBehavior: "FnKeys", lid: "LidDetection", open: "BootOnOpen", usb: "PowerShare",
                   graphics: "GraphicsMode", switchable: "GraphicsMode", direct: "ExternalDirect", pl1: "PowerLong", pl2: "PowerShort"}
    return names[key] ? words[names[key]] : ""
}

function isMB16250(model) {
    // Only the display routing explanation is model-specific.
    return /\bMB16250\b/i.test(model || "")
}

function available(key, fields) {
    if (!fields[key]) return false
    const main = fields.graphics || fields.switchable
    return !main || (key !== "direct" && key !== "dock") ||
           /^(enabled|hybrid)$/i.test(main.current || "")
}

function canReview(key, consent, fields) {
    return (keyboard.includes(key) || (hardware.includes(key) && consent)) && available(key, fields)
}

function displayChange(key, value, fields, words, model) {
    if (!isMB16250(model) || !available(key, fields) || !/^(enabled|disabled)$/i.test(value)) return ""
    const enabled = value.toLowerCase() === "enabled"
    if (key === "direct" && (fields.graphics || fields.switchable))
        return enabled ? words.EnableDirectPro : words.DisableDirectPro
    if (key === "graphics" || key === "switchable")
        return enabled ? words.RestoreHybridPro : words.DisableHybridPro
    return ""
}

function routing(fields, words, model) {
    const main = fields.graphics || fields.switchable
    const route = fields.direct
    if (!main && !route) return ""
    const hybrid = /^(enabled|hybrid)$/i.test(main?.current || "")
    if (hybrid && /^enabled$/i.test(route?.current || "")) return words.HybridDirect
    if (main) return display("graphics", main.current, words, model)
    return words.ExternalDirect + " · " + display("direct", route.current, words, model)
}

function display(key, token, words, model) {
    if (token === undefined || token === "") return "—"
    const s = String(token)
    const light = /^Levelis(25|50|75|100)$/i.exec(s)
    if (light) return light[1] + "%"
    if (key === "timeoutAc" || key === "timeoutBattery") {
        const t = /^([0-9]+)([sm])$/i.exec(s)
        if (t) return t[1] + " " + (t[2].toLowerCase() === "m" ? words.DellMinute : words.SecondsShort)
    }
    const v = s.toLowerCase()
    if (key === "graphics" || key === "switchable") {
        if (v === "enabled" || v === "hybrid") return words.HybridVideo
        if (v === "disabled") return isMB16250(model) ? words.MultiVideo : words.HybridOff
        if (["discrete", "discreteonly", "dgpuonly"].includes(v)) return words.DiscreteVideo
        if (["integrated", "integratedonly", "igpuonly", "umaonly"].includes(v)) return words.IntegratedVideo
    }
    if (v === "disablestandard" || v === "functionkey" || v === "functionkeys") return "F1–F12"
    if (v === "enablesecondary" || v === "multimediakey" || v === "multimediakeys") return words.MediaKeys
    const ids = {auto: "DellAuto", enabled: "DellOn", disabled: "DellOff",
                 bright: "KeyBright", dim: "KeyDim", never: "KeyNever"}
    return Object.prototype.hasOwnProperty.call(ids, v) ? words[ids[v]] : s
}

function watts(value, item) {
    return item?.scale && value !== "" ? String(Number(value) / item.scale) : ""
}

function range(items, key) {
    const one = items[key]
    if (!one?.scale) return []
    const lower = key === "pl2" ? Math.max(one.min, Number(items.pl1?.current)) : one.min
    const upper = key === "pl1" ? Math.min(one.max, Number(items.pl2?.current)) : one.max
    const low = one.min + one.step * Math.ceil((lower - one.min) / one.step)
    const high = one.min + one.step * Math.floor((upper - one.min) / one.step)
    return low <= high ? [low, high] : []
}

function rawWatts(text, items, key) {
    const s = String(text).trim().replace(",", ".")
    const one = items[key]
    if (!one || one.locked || !/^[0-9]{1,4}(\.[0-9]{1,6})?$/.test(s)) return ""
    const raw = Number(s) * one.scale
    const rounded = Math.round(raw)
    const bounds = range(items, key)
    if (!bounds.length || Math.abs(rounded - raw) > 0.000001 || rounded < bounds[0] || rounded > bounds[1]
        || (rounded - one.min) % one.step !== 0) return ""
    return String(rounded)
}

function driverLink(id) {
    return /^[A-Za-z0-9]{5}$/.test(String(id || ""))
        ? "https://www.dell.com/support/home/en-us/drivers/driversdetails?driverid=" + id : ""
}
