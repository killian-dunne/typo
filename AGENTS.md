# For coding agents

Typo is a Mac menu bar app in Swift that fixes typos in any text box with a local language model. There is no Xcode project and no package manager. `build.sh` compiles everything.

## You need

- A Mac with Apple silicon and macOS 26, with its command line tools: `xcode-select --install`.
- [uv](https://docs.astral.sh/uv/), which fetches CMake for the first build.
- 10 GB of free disk space. The first build downloads the model (3.35 GB) and llama.cpp into `.build`.

## Commands

| Command | Use |
|---|---|
| `./build.sh` | Builds `.build/Typo.app`. |
| `./build.sh install` | Copies the app to `~/Applications` and the model to `~/Library/Application Support/Typo`. Stops if an installed copy exists. |
| `./build.sh update` | Replaces the installed app and opens the new one. |
| `./build.sh test` | Run after every change. Needs Accessibility for the terminal and an unlocked Mac. |
| `./build.sh samples -v` | Prints accuracy and every miss. Run before and after a change to the rules or the prompts. |

[docs/building.md](docs/building.md) lists the other tests. `./build.sh live` sends real key presses to the front window, so ask the person first.

## Installing for a person

Do every step except the switch in step 4.

1. Check the needs above. Install uv if it is missing. `xcode-select --install` opens a macOS window that the person has to accept.
2. Run `./build.sh install`. The first run takes a few minutes, mostly for the download.
3. Run `open ~/Applications/Typo.app`. A setup window opens, and macOS shows a message about Accessibility. Then open the right page:
   `open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"`
4. Tell the person: "Turn on Typo in this list. macOS may ask for your Mac password or Touch ID once." You cannot do this step for them.
   - Typo is not in the list: click +, press Shift+Command+G, enter `~/Applications` and choose Typo.
   - The switch is on but the setup window still waits: select Typo, click the minus button and add the app again.
5. The setup window shows a practice box once the switch is on. Ask the person to press Option+S there, then to type.

The build never uses the Keychain. If a Keychain prompt appears, something else is wrong, so stop and look. Do not create a certificate to sign the app.

## Updating

Run `git pull`, then `./build.sh update`. The command quits the app, swaps the copy, removes the old Accessibility entry and opens the new app. Then repeat steps 3 and 4 above.

macOS ties the permission to the exact build unless a developer certificate signs the app, so every update needs the switch again. The old copy stays in `.build/previous`.

## Where things are

| File in `Sources/` | What it does |
|---|---|
| `App.swift` | Starts the app and connects the menu, the shortcuts and the engine. |
| `Engine.swift` | Listens for typing, decides when to check and applies the fixes. Start here. |
| `Gemma.swift` | Runs the model. The English and Spanish prompts are at the bottom. |
| `GemmaBridge.cpp`, `.h` | The C++ layer over llama.cpp. |
| `Spelling.swift` | Decides which changes look like a slip of the fingers. |
| `Phrases.swift` | Lists the possible readings of a broken phrase. |
| `Language.swift` | Finds the language of a sentence. |
| `Languages.swift` | Examples, accents and keyboard for 21 more languages. |
| `Field.swift`, `Element.swift`, `Draft.swift` | Read and edit text boxes in other apps through Accessibility. |
| `KeyHold.swift` | Keeps key presses in order during an edit. |
| `KeyMap.swift`, `InputRun.swift` | Keyboard layout, and recent keys for terminals. |
| `PageContext.swift` | Optional: reads names from the window. |
| `Model.swift`, `Welcome.swift`, `Uninstall.swift` | Model download, setup window, uninstaller. |
| `Panel.swift`, `Shortcuts.swift`, `Timing.swift` | The menu, the ⌥ shortcuts and the pause settings. |
| `Background.swift` | Opens the app at login and after a crash. |
| `Product.swift` | Reads the name and the bundle ID from `Info.plist`. |

## Common changes

- **Add a language:** add an entry to `all` in `Languages.swift` with the Mac dictionary code, accents, keyboard rows and seven `typed => meant` examples. Include examples that stay unchanged. Then add a typo sentence and a clean sentence to `languages()` in `Tests/Tests.swift`.
- **Fix a missed typo:** add the sentence to `Tests/Tests.swift` first. Then change the rules in `Spelling.swift` or `Phrases.swift`. A prompt change moves every result, so try the rules first.
- **Change the shortcuts:** edit `Shortcuts.swift`, then `handle` in `Engine.swift`, which skips the same keys.

## Rules

- Never log, save or send the text a person types. The app logs counts and timings only.
- A wrong change is worse than a missed typo. Check that the clean sentences in `samples` stay unchanged.
- Write made-up sentences in tests, never someone's real messages.
