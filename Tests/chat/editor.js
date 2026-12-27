// The same editor library as many web chat boxes, with an inline image chip.
import {Editor, Node} from "@tiptap/core"
import StarterKit from "@tiptap/starter-kit"
const Chip = Node.create({
    name: "chip", group: "inline", inline: true, atom: true, selectable: true,
    addAttributes() { return {label: {default: ""}} },
    parseHTML() { return [{tag: "span[data-chip]"}] },
    renderHTML({HTMLAttributes}) { return ["span", {"data-chip": "", ...HTMLAttributes}] },
    addNodeView() {
        return ({node}) => {
            const dom = document.createElement("span")
            dom.contentEditable = "false"
            const button = document.createElement("button")
            button.type = "button"
            button.textContent = node.attrs.label
            dom.append(button)
            return {dom}
        }
    },
})
document.addEventListener("paste", event => event.preventDefault(), true)
window.editor = new Editor({
    element: document.querySelector("#editor"), extensions: [StarterKit, Chip],
    editorProps: {
        // Return sends, Shift+Return starts a new line.
        handleKeyDown(view, event) {
            // F5 pastes one sentence. F6 fills the box with an old draft.
            const paste = {F5: "He siad teh recieved copy stays exactly as pasted here. ",
                F6: "an old draft wiht typos. it was wrtiten yesterday adn never checked. "}[event.key]
            // F7 switches Return between send and a new paragraph. F8 adds an image.
            if (event.key === "F7") { window.keepReturn = !window.keepReturn; return true }
            if (event.key === "F8") {
                window.editor.commands.insertContent([{type: "chip", attrs: {label: "shot.png"}}, {type: "text", text: " "}])
                return true
            }
            if (paste) { window.editor.commands.insertContent(paste); return true }
            if (event.key !== "Enter" || event.shiftKey || window.keepReturn) return false
            window.editor.commands.clearContent()
            return true
        },
        attributes: {role: "textbox", "aria-multiline": "true", spellcheck: "false"}
    },
    content: window.startingContent || "",
})
window.editor.commands.focus("end")
