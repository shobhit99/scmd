# scmd

**Supercharge your AI agent's computer use.** By [SuperCmd](https://supercmd.sh).

<p align="center">
  <img src="docs/setup.png" width="480" alt="The scmd setup window">
</p>

<p align="center">
  <a href="https://github.com/shobhit99/scmd/releases/latest/download/scmd.dmg"><img src="docs/download.png" width="213" alt="Download scmd for Mac"></a>
  &nbsp;
  <a href="https://supercmd.sh/scmd-harness/docs"><img src="docs/docs.png" width="100" alt="Read the scmd docs"></a>
</p>

Or with Homebrew:

```sh
brew install --cask shobhit99/tap/scmd
```

scmd gives AI agents native Mac actions. Instead of hunting for things with the mouse, an agent types one short command and it happens at once: open an app, switch to a browser tab, tile a window, run a menu item, change the volume.

It works with agents that can only use the keyboard and mouse, and with agents that have a shell. SuperCmd doesn't need to be installed.

## Install

Needs macOS 15 or later. Open the download, drag scmd to Applications and open it. The setup window asks for the permissions, then gives you the prompt to paste into your agent.

scmd stays in the menu bar and updates itself. Homebrew also adds the `scmd` command to your terminal.

### From source

Needs Xcode 16 or later.

```sh
./build.sh install   # /Applications/scmd.app, and scmd on your PATH
./build.sh dmg       # dist/scmd.dmg, to share
swift test
```

Builds are signed with your developer certificate if you have one, so macOS keeps scmd's permissions when you update. Without one, macOS asks again after each update.

## Use

```sh
scmd open browser
scmd tab github
scmd search best pizza near me
scmd link youtube swift concurrency
scmd menu New Window
scmd window left
scmd volume down
scmd help            # everything else
```

Links, snippets and notes are plain files in `~/.config/scmd`. If you use SuperCmd, `scmd import-supercmd` copies yours in. It only reads SuperCmd's data.

## Give it to an agent

**If the agent can run shell commands** (Codex, Claude Code), copy or link `skills/scmd` into its skills folder, and make sure `scmd` is on the `PATH` it uses.

**If it can only use the keyboard and mouse** (Skydive), keep scmd open, press **Copy prompt** in its window and paste the result into the agent's custom instructions. The prompt is the same on every Mac, so you can share it. `scmd` works out which apps, tabs and links each Mac has.

Control+Shift+Space opens an invisible field that takes any scmd command. Nothing shows on screen unless a command fails. Then a small scmd error appears at the top right for 8 seconds, for the agent and you to read.

In a terminal, `scmd bar` does the same without the app, `scmd bar --visible` shows the field for troubleshooting, and `scmd instructions` prints the prompt. Only one bar can run at a time.

## Permissions

Allow `scmd` itself, not the terminal or agent that runs it. You only do it once, wherever you run it from. `scmd doctor` shows what is missing.

- **Accessibility**: windows, menus, desktops, media keys and `show-desktop`.
- **Automation**: browser tabs, and some system actions such as `toggle-appearance`, `sleep` and `empty-trash`. macOS asks once per app.
- **Screen Recording**: optional, only needed for screenshots.

`scmd doctor` shows what's missing. `scmd doctor --prompt` asks for it.

## Limits

- Tabs work in Safari, Dia, and Chrome and most browsers built on it. Firefox and Arc aren't supported.
- Clipboard history is text only, starts when the bar starts, and is never written to disk. Copies that password managers mark as private are skipped.
- `scmd` doesn't cover calendar, contacts, the camera, the color picker, saved window layouts or window gaps.

## Releasing

Raise both version numbers in `Info.plist`, commit, push, then run `./release.sh notes.txt`. It tests, signs, notarizes and publishes a GitHub release, and installed copies update from it. Then put the new version and the SHA-256 of `scmd.dmg` in `Casks/scmd.rb` in [the Homebrew tap](https://github.com/shobhit99/homebrew-tap).

## License

[MIT](LICENSE)
