# Typo

**Typo fixes your typos while you type, in almost any Mac app.** You keep typing, and Typo corrects the mistakes behind your cursor.

<img src="docs/demo.webp" width="560" alt="Video: messages full of typos are typed in Slack and in Gmail, in English and Spanish, and each typo is fixed a moment later.">

- **It reads the whole sentence.** `I was talkinga bout teh new design` becomes `I was talking about the new design`.
- **It keeps your words.** Typo fixes slips of the fingers and doesn't rewrite your sentences.
- **Your text never leaves your Mac.** A small AI model runs on the Mac itself, even without Wi-Fi.
- **It's free and open source.**

Feel free to star it if you like it!

## Install

Paste this into Claude Code, Codex or another coding agent:

```
Install https://github.com/killian-dunne/typo for me. Follow AGENTS.md.
```

Your agent builds the app and downloads the AI model (3.35 GB). Then you turn on one switch in System Settings and start typing.

**You need:** a Mac with Apple silicon, macOS 26 and 10 GB of free space. Typo uses about 3.3 GB of memory, so 16 GB or more works best.

<details><summary>Install it without an agent</summary>

1. Run `xcode-select --install` and install [uv](https://docs.astral.sh/uv/).
2. Run these commands. The first build takes a few minutes.

   ```
   git clone https://github.com/killian-dunne/typo
   cd typo
   ./build.sh install
   open ~/Applications/Typo.app
   ```
3. Turn on Typo under System Settings > Privacy & Security > Accessibility. If Typo isn't in the list, click + and choose it in `Applications` inside your home folder.

</details>

## FAQ

### How do I undo a fix or turn Typo off?

| Keys | What happens |
|---|---|
| ⌥Z | Undo the last fix |
| ⌥A | Turn Typo on or off |
| ⌥S | Check all the text in the box |

After you press ⌥Z, Typo waits five seconds before making the same correction in the same spot. Other corrections continue as usual.

### How is it different from the Mac's autocorrect?

Autocorrect mostly looks at one word at a time. Typo reads the whole sentence, so it also fixes earlier words, misplaced spaces and real words in the wrong place.

| Test on invented sentences | Typo | The Mac's own correction |
|---|---|---|
| 100 sentences with typos: came out exactly right | 91 | 42 |
| 100 correct sentences: wrongly changed | 0 | 2 |

A script added the typos ([samples.tsv](Tests/samples.tsv)), so your own typing will differ. Run `./build.sh samples` to repeat the test.

### Is it private?

Yes. Typo never saves, logs or sends what you type, and it skips password fields. Typo downloads the model from Hugging Face ([Model.swift](Sources/Model.swift)). Spelling works offline.

New installations have [anonymous counts](Sources/Analytics.swift) checked during setup. Uncheck the box before clicking Done to keep sharing off. Existing users start with sharing off. You can change your choice in the menu bar anytime. When spelling runs, Typo sends an empty request to Cloudflare once per week (Monday UTC). The first request also counts your installation. Typo remembers the week on your Mac. The [counter](Tools/counts/worker.mjs) stores weekly totals only. Cloudflare sees your IP address when connecting. The counter never saves IP addresses, device IDs, app names, text or corrections.

### Why does it need Accessibility?

macOS uses this permission for apps that read and change text in other apps. Typo uses it to read the text box you are typing in ([Field.swift](Sources/Field.swift)).

### Which languages work?

English and Spanish work best. Typo also handles French, German, Portuguese, Italian, Dutch, Polish, Swedish, Danish, Norwegian, Russian, Ukrainian, Turkish, Czech, Romanian, Hungarian, Finnish, Greek, Indonesian, Vietnamese, Croatian and Catalan. You can mix languages, because Typo checks the language of each sentence.

Chinese, Japanese, Korean and Thai don't work yet.

### Where doesn't it work?

Google Docs and most games hide their text from macOS, so Typo can't help there. It also leaves code, commands, email addresses and pasted text alone on purpose.

### Can I change it?

Yes. Ask your agent for another language, different shortcuts or a new rule. [AGENTS.md](AGENTS.md) shows the agent where everything is.

### How do I update it?

Ask your agent to update Typo, or run `git pull` and `./build.sh update`. macOS treats each new build as a new app, so you turn on the Accessibility switch again.

### How do I uninstall it?

Click the menu bar icon, then **Uninstall…**. This removes the app, the model, the settings and the permission. Then delete the folder you cloned.

<details><summary>Uninstall by hand</summary>

1. Quit Typo from the menu bar and drag it from `Applications` in your home folder to the Trash.
2. Delete `~/Library/Application Support/Typo` and `~/Library/LaunchAgents/com.itstelepathic.Typo.local.plist`.
3. Remove Typo under System Settings > Privacy & Security > Accessibility.

</details>

### Can I contribute?

Yes, please. [Open an issue](https://github.com/killian-dunne/typo/issues/new/choose) for a problem or an idea, or send a pull request. [CONTRIBUTING.md](CONTRIBUTING.md) explains both.

### Where can I read more?

See [how Typo works](docs/how-it-works.md) and [how to build and test it](docs/building.md).
