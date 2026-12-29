---
name: scmd
description: Control this Mac directly from the shell. Use for opening or switching apps ("open my browser"), switching to an open browser tab, searching the web, opening saved links, running any app's menu commands, moving or tiling windows ("put this top left and that top right"), volume, media, dark mode, System Settings, Apple Shortcuts, notes, snippets, finding files and screenshots. Prefer it to Command-Tab, clicking or keyboard shortcuts.
---

# scmd

One `scmd` command replaces a sequence of clicks and keystrokes. No hotkeys need to be set up. Add `--json` to get one JSON object with `ok` and `message`.

## Apps

```sh
scmd open browser          # the default browser
scmd open "Visual Studio Code"
scmd apps chrome           # find an exact name
```

`scmd context` shows what this Mac has: the default browser, apps by kind, saved links and shortcuts. Run it once before assuming an app exists. `scmd open` also finds open tabs, saved links and web addresses when no app matches.

## Browser, web and links

```sh
scmd tab github pulls      # switch to an open tab
scmd tabs --json           # list them all
scmd search best pizza near me
scmd link youtube swift concurrency
scmd links                 # saved links; <text> means it takes words
scmd url github.com
```

If the user asks for a site, try `tab` first. If it exits 3, the site isn't open yet: use `link` or `url`.

## Menus

Any app's menu bar commands, by name. Use `menus` to see what an unfamiliar app can do.

```sh
scmd menus --app Dia
scmd menu New Window --app Dia
scmd menu "File > Export"  # the full path, when a name repeats
```

## Windows

```sh
scmd window left           # the window the user is looking at
scmd window right --app Safari
scmd window top-left --id 123
```

Common actions: `left` `right` `top` `bottom` `top-left` `top-right` `bottom-left` `bottom-right` `center` `maximize` `minimize` `fullscreen` `restore` `next-display` `next-desktop` `focus`. Run `scmd actions` for all of them.

When a request names more than one window, or two windows of one app, get ids first and pass them. Windows are listed front to back, so "this window" is normally the first.

```sh
scmd windows --json
scmd window top-left --id 123
scmd window top-right --id 456
```

If you can't tell which window the user means, ask. `restore` undoes the last move of that window. In the JSON, `"exact": false` means the app limited the size, so the window isn't exactly where you asked.

## System

```sh
scmd volume down           # also: up, mute, unmute, 40
scmd system toggle-appearance
scmd system play-pause
scmd system lock
```

Also: `scmd settings bluetooth`, `scmd shortcut <name>`, `scmd desktop next`, `scmd quit <app>`.

`empty-trash`, `quit-all`, `quit-others`, `log-out`, `restart` and `shut-down` need `--yes`. Add it only when the user asked for that exact action. Quitting all apps can also quit you.

## Notes, snippets, files and screen

```sh
scmd note Call the bank on Friday
scmd notes bank            # find by name or content
scmd note-append "Call the bank | Ask about fees"
scmd snippet signature     # copies it
scmd file budget           # opens the best match
scmd files budget
scmd screenshot full save
scmd define ephemeral
```

`copy` works only when typed into the bar.

## When it fails

| Exit | Meaning | Do |
|---|---|---|
| 1 | The app or macOS refused | Tell the user what the message says |
| 2 | Wrong command | Check `scmd help` or `scmd actions` |
| 3 | Not found or ambiguous | Use a name from `candidates`, or run `scmd windows` again |
| 4 | Permission missing | Tell the user which permission to allow. Don't retry |
