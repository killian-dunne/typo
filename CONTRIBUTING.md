# Contributing

Issues and pull requests are welcome.

## Report a problem or share an idea

[Open an issue](https://github.com/killian-dunne/typo/issues/new/choose). For a missed typo or a wrong fix, include the text you typed, what Typo changed it to and what you expected. Replace private text with made-up words first, because issues are public.

## Send a pull request

1. Fork the repo and make your change. [AGENTS.md](AGENTS.md) lists what each file does and how to add a language or fix a missed typo.
2. Run `./build.sh test`. For a change to the rules or the prompts, also run `./build.sh samples` before and after.
3. Open the pull request, say what changed and paste the test results.

A wrong fix is worse than a missed typo, so check that correct sentences stay unchanged. Use made-up sentences in tests, never someone's real messages.

By contributing, you agree to share your change under the [MIT licence](LICENSE).
