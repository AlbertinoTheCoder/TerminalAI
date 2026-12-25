<p align="center">
  <img src="assets/banner.svg" width="100%" alt="TerminalAI. Your terminal explains its own errors. Locally.">
</p>

<p align="center">
  <a href="https://github.com/AlbertinoTheCoder/TerminalAI/actions/workflows/test.yml"><img src="https://img.shields.io/github/actions/workflow/status/AlbertinoTheCoder/TerminalAI/test.yml?branch=main&style=flat-square&label=tests&labelColor=161c23&color=8fd19e" alt="Test status"></a>
  <img src="https://img.shields.io/badge/PowerShell-5.1%20%7C%207-5cc8d7?style=flat-square&labelColor=161c23" alt="PowerShell 5.1 and 7">
  <img src="https://img.shields.io/badge/AI-100%25%20local-5cc8d7?style=flat-square&labelColor=161c23" alt="100% local AI">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-7d8894?style=flat-square&labelColor=161c23" alt="MIT license"></a>
</p>

You break something. PowerShell answers with a wall of red text. TerminalAI reads it and tells you what went wrong, in a sentence or two, and gives you a corrected command when it has a good one.

It runs on a small AI model on your own PC. No account, no API key, no cloud. It speaks English and Italian.

<p align="center">
  <img src="assets/demo.svg" width="100%" alt="A PowerShell session. After the typo gti, it asks: maybe you meant git? A wrong parameter is explained, with the corrected command below. Then outputask answers how to see only folders.">
</p>

<p align="center"><sub>Real answers from a real session, trimmed to fit. The waiting is shortened.</sub></p>

## Requirements

The AI runs on your own PC, so the PC matters.

| | Minimum | Better |
| --- | --- | --- |
| Windows | 10 (22H2) or 11, 64-bit | |
| PowerShell | 5.1, which Windows already has | 7 works too |
| Processor (CPU) | 4 threads | 6 cores or more |
| Memory (RAM) | 8 GB | 16 GB |
| Graphics card (GPU) | not needed | NVIDIA or AMD with 4 GB of its own memory |
| Free disk space | 8 GB to install, about 5 GB after that | SSD |

While it answers, the model takes about 2 GB of graphics memory, or of normal memory without a graphics card. On our test PC (Ryzen 5 5600G, RTX 2060 SUPER), a short answer took about 5 seconds with the graphics card and 9 without. Long errors take longer, above all without one.

The installer checks all this except the Windows version. If your PC has too little, it asks before it installs anything.

## Install

Paste this into PowerShell. You do not need to be an administrator.

```powershell
irm https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main/install.ps1 | iex
```

Then open a new PowerShell window and make a mistake.

The installer:

1. checks if your PC meets the [requirements](#requirements)
2. installs [Ollama](https://ollama.com) if you do not have it (about a 2 GB download)
3. sets up the AI model, [Ps-Helper](#the-model), if you do not have it (about 1.9 GB)
4. copies TerminalAI to `%LOCALAPPDATA%\TerminalAI`
5. backs up your PowerShell profile, then adds one small block at the end of it
6. asks if you want [Oh My Posh](#oh-my-posh), a nicer prompt. This is optional. It asks only once, and not at all if you already have it

Everything already in your profile stays. If Windows is blocking profile scripts for your user, which is its default, the installer sets your execution policy to `RemoteSigned` and tells you.

**To update, run the same command again.** Your settings stay, and it tells you which version you came from.

Coming from version 1? The `ai-` commands are gone: `ai-off` is now `terminalai off`, and so on. If you type an old one, TerminalAI tells you the new one.

Prefer to read a script before running it? Good habit: [install.ps1](install.ps1).

## Use

Errors explain themselves. For everything else:

| Command | What it does |
| --- | --- |
| `outputask` | Opens a chat that already knows your last command and its output |
| `outputask why did that fail` | Same, starting with your question |
| `resumeterminal` | Leaves the chat and returns to PowerShell |
| `terminalai explain` | Explains the last command again if it failed, or any error text you write after it |
| `terminalai run { some-tool }` | Runs a command and remembers its output, even what scrolls away |
| `terminalai off` / `terminalai on` | Turns TerminalAI off or on in this window only |
| `terminalai poff` / `terminalai pon` | Turns it off or on everywhere, also after a restart |
| `terminalai status` | Shows what is on, the language, the model and Oh My Posh |
| `terminalai language italian` | Changes the language. `auto` follows Windows |
| `terminalai integration install` | Shows the AI status in your Oh My Posh prompt |
| `terminalai ohmyposh off` / `on` | Swaps your Oh My Posh prompt for the plain one, or back, in this window only. `poff` / `pon` do it everywhere |
| `terminalai uninstall` | Removes TerminalAI |
| `terminalai help` | Shows this list |

Press `Tab` after `terminalai` to complete a command.

In the chat, ask as many follow-up questions as you like. Even if other commands worked in the meantime, the chat still remembers your last failure.

### Off here, or off everywhere

`off` and `on` count for one window and are forgotten when you close it. `poff` and `pon` are saved, so they also count in new windows and after a restart. The `p` stands for permanent.

The window wins: if you write `terminalai on` in one window, it stays on there even when `poff` is saved. Windows where you chose nothing follow the saved setting, including the ones that are already open.

While it is off, TerminalAI does not capture commands or read their output, and it sends nothing to the model.

### Automatic capture

Simple `git`, `npm`, `pip`, `dotnet`, `cargo` and `winget` commands go through `terminalai run` for you, so `outputask` also knows the output that scrolled off the screen. Very long output is cut down to its start and end.

Commands that need the real console are left alone: installs, logins, editors, pagers and dev servers, such as `git commit`, `git log` or `npm run dev`. If one of those fails, TerminalAI still explains it from what is on the screen.

## Languages

TerminalAI follows the language of Windows. It knows English and Italian, and uses English for any other language. `terminalai language english` changes it, and your choice is saved. The menus, the tips and the AI answers all change with it.

To add a language:

1. Copy [src/lang/en.json](src/lang/en.json) to a file named after its two-letter code, such as `fr.json`, and translate the texts. Keep the `{0}` marks, and write `promptLanguage` in English (`French`). A missing text is shown in English, but the tests ask for all of them.
2. Add the file to `FileList` in [src/TerminalAI.psd1](src/TerminalAI.psd1), so the installer fetches it.

`installWords` and `missingWords` are search patterns, not texts: the words your language uses for installing something, and for a missing package.

## Oh My Posh

TerminalAI does not need [Oh My Posh](https://ohmyposh.dev). If you use it, your prompt can show a small `● AI`: green when TerminalAI is on, gray when it is off.

- **You have it already.** Write `terminalai integration install`. Your theme file is only read, never changed.
- **You do not have it.** Say yes when the installer asks, or write the same command later. It installs Oh My Posh with winget and sets it up with [a simple theme](src/theme.omp.json) that needs no special font.

`terminalai integration uninstall` takes the status out of your prompt again. Oh My Posh and your theme stay.

`terminalai ohmyposh off` gives you the plain PowerShell prompt in this window, and `on` brings Oh My Posh back. `poff` and `pon` save the choice for every window. This works with any theme. Your profile does not change, and TerminalAI itself stays on or off as it was. Other tools that hook into the prompt pause while Oh My Posh is off, except zoxide, which keeps learning your folders.

The status needs Oh My Posh 30 or newer. If a theme cannot show the status, your prompt stays as it was.

## The model

The model is called Ps-Helper. It is [qwen2.5-coder:3b](https://ollama.com/library/qwen2.5-coder:3b) with instructions for explaining terminal errors, and the recipe is one short file: [ollama model/modelfile](ollama%20model/modelfile).

The installer creates it only if Ollama does not have a model with that name. **It never overwrites yours**, so you can change the recipe and your version survives every update:

```powershell
ollama create Ps-Helper -f "$env:LOCALAPPDATA\TerminalAI\my-modelfile"
```

Save your copy under its own name, as here, because an update replaces the `modelfile` next to it.

The base model has its own license, the Qwen Research License, which **allows only non-commercial use**. Read it with `ollama show Ps-Helper --license`.

## It will not make things worse

- **It never runs what the AI suggests.** Answers are printed as text. You decide what to type.
- **It tries not to guess.** If a program fails without saying why, TerminalAI says the cause is unknown instead of asking the model to invent one.
- **It checks what it can.** For a mistyped command, it looks at the commands that exist on your PC: `You wrote "gti" maybe you meant "git"?` No AI needed. The same goes for running `git` in the wrong folder.
- **It checks the corrected command** and leaves it out if it is the one that just failed, is not valid PowerShell, contains a path that is not in the error, or does something risky you did not type yourself: deleting, forcing, discarding changes, or downloading and running code. The list cannot know every dangerous command, and chat answers are not checked, so read before you run.
- **It filters "just install something" advice** unless the error is about a missing package.
- **It ignores errors your scripts already handled,** and exit codes that are normal, like `robocopy` returning 1.

## Privacy

- Your commands, output and questions go to Ollama at `127.0.0.1`, which is your own PC. The address is fixed in the code.
- TerminalAI has no telemetry and writes no logs. What it remembers disappears when you close the window.
- It does read what your last command printed, so any secrets in there are passed to the local model. If the command has scrolled out of view, it reads what is visible instead, up to 120 lines.
- Use `terminalai off` before printing something private. Text from that time is not read, even after `terminalai on`.
- Your settings are one small file, `%LOCALAPPDATA%\TerminalAI\settings.json`. It holds whether TerminalAI is on, the language, and your Oh My Posh choices. Nothing else.

What does use the internet:

- **The installer,** and the uninstaller if its own files are missing.
- **Ollama,** for its own updates. It is a separate program with [its own privacy policy](https://ollama.com/privacy).
- **Oh My Posh,** if you use it, is a separate program too. If your theme is a web address and the AI status is on, TerminalAI lets Oh My Posh fetch that theme again about once a day.

## Limitations

- **It can be wrong.** A 3B model is small and quick, not wise. Treat an answer as a hint, and think before running a command it mentions.
- **Your prompt waits for the answer.** The model loads for each error and is unloaded right after to free your memory, so expect about 5 seconds with a graphics card and longer without one. Press `Ctrl+C` to skip.
- **Captured commands lose their colours and progress bars.** Use `terminalai off` if you miss them.
- **PowerShell reads `outputask` questions first.** An apostrophe or a symbol like `;` or `|` in the question confuses it. Type `outputask` alone, press Enter, then ask anything.
- **Prompt themes must load first.** If you add Oh My Posh or Starship to your profile yourself, keep the TerminalAI block at the end.
- **Windows only.** Made for Windows Terminal, the classic console and the VS Code terminal. PowerShell ISE is not supported.

## Uninstall

```powershell
terminalai uninstall
```

It asks before it removes anything, and whether to keep your settings. It then deletes its own files and its profile block, and backs up the profile first. Everything else in your profile stays. If TerminalAI also set up Oh My Posh in your profile, it asks about that too; if you keep it, its theme file stays as well.

If the command does not work any more, this does the same:

```powershell
irm https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main/uninstall.ps1 | iex
```

Ollama, its models and Oh My Posh itself stay, because other apps may use them. The uninstaller prints the commands that remove Ollama and the models. Your execution policy is not changed back.

## Under the hood

```mermaid
flowchart LR
    A[Command fails] --> B{Known answer?}
    B -- typo --> C[Suggest a real command]
    B -- no output --> D[Say the cause is unknown]
    B -- no --> E[Local model]
    E --> F[Filter the answer]
    F --> G[Print it]
```

It is a PowerShell module with no dependencies besides Ollama. [src/TerminalAI.psm1](src/TerminalAI.psm1) does the work, [src/OhMyPosh.ps1](src/OhMyPosh.ps1) is the optional prompt status, and [src/Common.ps1](src/Common.ps1) holds what the installer needs too. It wraps two functions, your `prompt` and PSReadLine's line reader, and puts both back when it is removed. Your key bindings are not touched.

To run the tests, which need no Ollama, no Oh My Posh and no network:

```powershell
Install-Module Pester -MinimumVersion 5.5 -Scope CurrentUser -Force -SkipPublisherCheck
Invoke-Pester ./tests
```

## License

[MIT](LICENSE)
