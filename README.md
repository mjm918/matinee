<p align="center">
  <img src="docs/logo.png" width="128" alt="The Matinee app icon: a white play mark between two red curtains">
</p>

<h1 align="center">Matinee</h1>

<p align="center">
  <b>Launch films that make themselves.</b><br>
  Give it a website or a Mac app. It uses it, films it and cuts the launch video, with music.
</p>

<p align="center">
  <a href="https://github.com/mjm918/matinee/releases/latest"><img src="https://img.shields.io/github/v/release/mjm918/matinee?label=download&color=c8322b" alt="Download the latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-111111?logo=apple&logoColor=white" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Apple_silicon-native-111111" alt="Native on Apple silicon">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white" alt="Swift and SwiftUI">
  <img src="https://img.shields.io/badge/MCP-server-555" alt="Works as an MCP server">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2f6fde" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/mjm918/matinee/releases/latest"><b>Download for Mac</b></a>
</p>

<p align="center">
  <img src="docs/film.webp" width="800" alt="A few seconds of a film Matinee made of the Kea browser: big words, then a blue parrot as the pointer draws a loop around a picture">
</p>

<p align="center"><sub>A few seconds of a film Matinee made of <a href="https://github.com/mjm918/kea">Kea</a>. The parrot is a pointer drawn just for that film.</sub></p>

You made something, and now it needs a video. Paste its link or pick the app, and press **Make a Film**.
Matinee looks around in it, finds what is good about it, and films itself using it. Then it adds words
and music, and plays you the finished film.

## What it does

<p align="center">
  <img src="docs/screenshots/film.webp" width="900" alt="Matinee with a finished film of Kea. The look, the music and the film's length are on the right, the shots are at the bottom">
</p>

**Films the real thing.** Matinee clicks, types, scrolls and drags in your website or app, and you watch
it work. Sites on `localhost` work too, and one film can show both a website and an app.

**Asks you one question.** What should people remember? Pick one of three ideas. Say nothing for a few
seconds, and it takes the first.

**Gives every film its own look.** An AI can draw a pointer, clicks and marks that suit what you made.
Or pick one that comes with Matinee: Glass, Sun, Viewfinder or Paper.

**Cuts to the music.** It picks from over 1,400 free songs by Kevin MacLeod and cuts on the beat. Use your
own song if you like, or none.

**Changes what you ask for.** Type "shorter", "use Glass" or "open with: Hello there". The film is cut
again, and nothing has to be filmed twice.

**Saves three shapes at once.** Wide for X and YouTube, square for LinkedIn, tall for TikTok and Reels.
They are MP4 files in Full HD or 4K, and the words to post with them are written too.

<p align="center">
  <img src="docs/screenshots/share.webp" width="900" alt="The Share pane: the film in wide, square and tall, and the words to post with it">
</p>

## Install

Download the **Matinee dmg** from the [latest release](https://github.com/mjm918/matinee/releases/latest),
open it, and drag Matinee onto the Applications folder next to it. Apple has checked it, so it opens with
no warning.

You need a Mac with Apple silicon and macOS 26 or later.

- **To film websites,** you are ready.
- **To film Mac apps or your own browser,** macOS asks you to allow Screen Recording and Accessibility.
  Matinee shows you where.

Matinee updates itself, but never while a film is being made. You can turn this off in Settings › Updates.

## Pick who makes the film

Open Settings › AI. Matinee uses the best one you have.

| | What you need | What you get |
| --- | --- | --- |
| **Claude, OpenAI, Gemini or OpenRouter** | A key from them | The best films, with pointers drawn for them |
| **A local model** | Ollama or LM Studio, or your own server | Depends on the model |
| **Apple's model** | Apple Intelligence turned on | Simpler films, and everything stays on your Mac |
| **None** | Nothing | A simple film, made by fixed rules |

## Let Claude Code use it

Matinee is an MCP server, so an agent can film what it just built. Open Settings › Agents and press
**Set Up**. It knows Claude Code, Codex, Cursor, VS Code, Gemini CLI, Zed and more.

Then ask your agent:

> Make a launch film of http://localhost:3000 with Matinee.

Matinee asks you before an agent connects, and you see everything it does in the window.

<p align="center">
  <img src="docs/screenshots/agents.webp" width="900" alt="Matinee asks whether Claude Code may use it, with the buttons Don't Allow and Allow">
</p>

<details>
<summary><b>Set it up by hand</b></summary>

For Claude Code:

```sh
claude mcp add matinee -- /Applications/Matinee.app/Contents/Helpers/matinee mcp
```

For other agents, put this in their MCP settings:

```json
{
  "mcpServers": {
    "matinee": {
      "command": "/Applications/Matinee.app/Contents/Helpers/matinee",
      "args": ["mcp"]
    }
  }
}
```

The same tools work from a shell:

```sh
/Applications/Matinee.app/Contents/Helpers/matinee tools
/Applications/Matinee.app/Contents/Helpers/matinee call film_make '{"what":"https://example.com"}'
```

</details>

## What it will not do

- **Pay, send, post or delete.** Buttons that do this are refused while it films.
- **Type passwords, codes or card numbers.** When a sign-in is needed, you do it yourself.
- **Film your passwords.** Password managers and System Settings are never filmed.
- **Open your chats, mail or terminal because an agent said so.** Only you can pick those.

## Where your data goes

- Films are kept on your Mac. The files you save go to Movies › Matinee.
- If you use an AI online, pictures and text of what is filmed go to that service. With Apple's model
  nothing leaves your Mac.
- An agent such as Claude Code sees pictures of what it films with Matinee.
- Your AI keys stay in the macOS Keychain.
- Websites are opened fresh for each film. If you sign in to one for a film, Matinee remembers that until
  you remove it in Settings › Privacy.
- Songs come from [incompetech.com](https://incompetech.com), and updates from GitHub.

## Build it yourself

You need macOS 26 and Xcode 26 or later.

```sh
git clone https://github.com/mjm918/matinee.git
cd matinee
scripts/run.sh
```

This builds Matinee and opens it. A copy you build yourself does not update itself.

<details>
<summary><b>For developers</b></summary>

| Folder | What is in it |
| --- | --- |
| `Sources/MatineeCore` | The film engine, the looks, the music, the safety rules and the MCP server. No windows, so it can be tested. |
| `Sources/Matinee` | The Mac app: filming, drawing, the window and the settings. |
| `Sources/matinee-cli` | The `matinee` helper that agents talk to. |

**Tests:** `scripts/check.sh test`

**Look at things without a window:** `build/Matinee.app/Contents/MacOS/Matinee --lab …` makes films and
pictures from a shell. The commands are described in `Sources/Matinee/App/Lab.swift` and `LabUI.swift`.
Set `MATINEE_HOME` to an empty folder to keep it away from your own films and settings.

**Releases:** put the version in `Resources/Info.plist` and what is new in
`.github/releases/v<version>.md`, push that, then push a tag like `v0.2.0`. GitHub runs the tests, builds
and signs Matinee, lets Apple check it and publishes the release. `scripts/release.sh` says more.

</details>

## Built with

Swift · SwiftUI · Metal · ScreenCaptureKit · WebKit · music by [Kevin MacLeod](https://incompetech.com)
(CC BY 4.0)

## Licence

MIT. See [LICENSE](LICENSE).
