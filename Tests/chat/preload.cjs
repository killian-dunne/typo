// Report caret jumps and selections so the test can count what a person sees.
const {ipcRenderer} = require("electron")
window.addEventListener("DOMContentLoaded", () => {
    let last = ""
    document.addEventListener("selectionchange", () => {
        const s = getSelection()
        const state = s.isCollapsed ? "caret" : "selected"
        if (state !== last && state === "selected") ipcRenderer.send("log", "SELECTED " + Math.round(performance.now()))
        if (state !== last && last === "selected") ipcRenderer.send("log", "RELEASED " + Math.round(performance.now()))
        last = state
    })
})
