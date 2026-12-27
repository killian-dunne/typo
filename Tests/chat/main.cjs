// A disposable chat box. No browser profile or external page is involved.
const {app, BrowserWindow, ipcMain} = require("electron")
const path = require("node:path"), fs = require("node:fs")
const build = path.resolve(".build/electron-test")
app.setPath("userData", path.join(build, "user-chat"))
const option = name => { const i = process.argv.indexOf(name); return i < 0 ? null : process.argv[i + 1] }
const background = process.argv.includes("--background")
if (background) app.dock.hide()
app.whenReady().then(async () => {
    if (process.argv.includes("--accessible")) app.setAccessibilitySupportEnabled(true)
    const win = new BrowserWindow({show: false, width: 620, height: 330, title: "Typing test",
        webPreferences: {spellcheck: false, backgroundThrottling: false, preload: path.resolve("Tests/chat/preload.cjs")}})
    const script = fs.readFileSync(path.join(build, "editor-bundle.js"), "utf8").replaceAll("</script", "<\\/script")
    const html = `<!doctype html><meta charset="utf-8"><title>Typing test</title>
    <style>body{padding:18px;font:16px system-ui}.ProseMirror{border:1px solid #ccc;border-radius:12px;padding:12px;min-height:150px;outline:none;white-space:pre-wrap}
    [contenteditable=false] button{border:1px solid #aaa;border-radius:6px;background:#eee}</style>
    <small>Typing test corrections. The window closes by itself.</small><div id="editor"></div>
    <script>window.startingContent=${JSON.stringify(option("--content") || "")}</script><script>${script}</script>`
    const page = path.join(build, "chat.html")
    fs.writeFileSync(page, html)
    ipcMain.on("log", (_, line) => process.stdout.write(line + "\n"))
    await win.loadFile(page)
    if (background) win.showInactive()
    else { win.show(); app.focus({steal: true}); win.focus() }
    setTimeout(() => app.quit(), Number(option("--life") || 45000))
})
