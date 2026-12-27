# Build Typo yourself

You need the macOS 26 command line tools (`xcode-select --install`) and [uv](https://docs.astral.sh/uv/). The first build downloads the model (3.35 GB), llama.cpp and CMake into `.build` and checks the model and llama.cpp by SHA-256.

| Command | What it does |
|---|---|
| `./build.sh` | Builds `.build/Typo.app`. |
| `./build.sh install` | Copies the app and the model into place. Refuses to overwrite an installed app. |
| `./build.sh update` | Quits the installed app, replaces it and opens the new one. |
| `./build.sh test` | Tests the rules, the model and a hidden window. The window tests need Accessibility for your terminal and an unlocked Mac. |
| `./build.sh samples` | Prints the accuracy numbers from the README. Add `-v` to see every miss. |
| `./build.sh download` | Tests the model download against a server that drops connections and sends damaged files. |
| `./build.sh chat` | Types into a hidden chat box made with a common web editor. Needs Node. |
| `./build.sh live native` | Sends real key events to a small window while the app runs. Also `chat`, `touch` and `chrome`. Leave the keyboard alone. |
| `./build.sh keys` | Tests that held keys arrive once and in order. |
| `./build.sh read` | Shows how each open app exposes its text box. Prints lengths, never text. |
| `./build.sh panel` | Draws the menu and the setup window to PNG files. |

Without the developer's certificate, the app gets a local signature. macOS then asks for Accessibility again after every update. A local signature never uses the Keychain.

The name and the bundle ID live in `Info.plist`. `NAME=Test ID=com.example.test ./build.sh` makes a second copy that doesn't touch an installed app.

`Tools/release.sh` builds, signs and notarizes a disk image. It needs the developer's certificate.
