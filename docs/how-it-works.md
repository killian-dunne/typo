# How Typo works

## From a key press to a fix

1. After every word, Typo reads the text and the cursor from the app through Accessibility. Browsers and Electron apps give text markers instead of plain character numbers.
2. The model gets the typed sentence as a draft and shows where it disagrees. The code in `Spelling.swift` accepts a change only if the change looks like a slip of the fingers: a swapped, missing, extra or neighbouring letter, or a space in the wrong place. Up to 600 letters of text above the sentence go along, so names and terms used earlier keep their spelling.
3. Where a word is broken and the answer is not clear, `Phrases.swift` lists every believable reading of the phrase, such as "talkinga bout" and "talking about". The model scores the whole readings side by side. The code adds how likely each slip is and keeps the best one.
4. A real word can be wrong too: "dot his" for "do this". The model reads the plain sentence once. Where a word surprises the model and a word one slip away would not, both get compared in the whole sentence. The change needs strong evidence.
5. Typo holds new keys while an edit runs, then passes the keys on in order. The hold usually lasts under 60 ms. A watchdog releases the keys after 0.45 seconds in every case.
6. A mistake in the last 24 letters is fixed with Backspace. For an earlier mistake, Typo selects the wrong letters, types the right ones and puts the cursor back.
7. A failed read or edit leads to another try within seconds.

## When a fix happens

- A clear typo such as "tpying" changes when you press Space. A word with a spare last letter, such as "outf or", waits for the next word, because the letter may belong there. A real word in the wrong place waits for two more words.
- After a one-second pause, Typo checks the last word too. In web chat boxes, Return waits up to 0.4 seconds for a last check and then sends. In other apps, Return never waits.
- **Apply fixes** in the menu changes this: wait for a longer pause, or only fix with ⌥S.
- After you press ⌥Z, Typo waits five seconds before making the same correction in the same spot. Other corrections continue as usual.

## Languages

- Typo picks the language for each sentence from Apple's language recognizer and from how many words each Mac dictionary knows. For short texts such as "no", the text above decides.
- English and Spanish have their own instructions for the model. 21 more languages have examples, accents and keyboard layouts in `Languages.swift`. Any other language with spaces between words uses mixed examples.
- Missing accents are added where the sentence is clear: "manana" to "mañana", "fur" to "für". Vietnamese typed without any marks stays as typed.
- In Spanish, many words are real with and without the accent ("que", "qué"). The model scores the sentence with each spelling.
- Slang, short forms, grammar and word choice stay as typed.
- macOS has no dictionary for Croatian and Catalan, so Typo fixes fewer mistakes there.

## What stays as typed

- Password fields, selected text, pasted text, email addresses, file names, code and commands.
- In a web address you type yourself, only swapped letters change.
- In terminals, only text typed since the last click, on a line with a known prompt and at least three words.
- With **Use nearby text (OCR)** on, a name that appears twice in the window stays as typed.

## Staying open

macOS starts the app at login and again after a crash, through a launch agent (`Background.swift`). A copy you built yourself keeps the agent in `~/Library/LaunchAgents`, and **Uninstall…** deletes it. **Quit** stops the app until you open it. Clear **Open at login** to start it yourself.

## Logs

The app logs counts, timings, app names and the reasons for skipped fixes to the macOS log. It never logs text. To read the log:

```
log show --last 10m --info --predicate 'subsystem == "com.itstelepathic.Typo"'
```
