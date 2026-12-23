<p align="center">
  <img src="assets/banner.svg" width="100%" alt="TerminalAI. Your terminal explains its own errors. Locally.">
</p>

<p align="center">
  <a href="https://github.com/AlbertinoTheCoder/TerminalAI/actions/workflows/test.yml"><img src="https://img.shields.io/github/actions/workflow/status/AlbertinoTheCoder/TerminalAI/test.yml?branch=main&style=flat-square&label=tests&labelColor=161c23&color=8fd19e" alt="Test status"></a>
  <img src="https://img.shields.io/badge/PowerShell-5.1%20%7C%207-5cc8d7?style=flat-square&labelColor=161c23" alt="PowerShell 5.1 and 7">
  <img src="https://img.shields.io/badge/AI-100%25%20local-5cc8d7?style=flat-square&labelColor=161c23" alt="100% local AI">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-7d8894?style=flat-square&labelColor=161c23" alt="MIT license"></a>
</p>

You break something. PowerShell answers with a wall of red text. TerminalAI reads it and tells you what went wrong, in a sentence or two.

It runs on a small AI model on your own PC. No account, no API key, no cloud.

<p align="center">
  <img src="assets/demo.svg" width="100%" alt="A PowerShell session. A typo, gti, gets the answer: did you mean git? A wrong folder name is explained in two sentences. Then outputask answers a question about listing folders.">
</p>

<p align="center"><sub>Real answers from a real session, trimmed to fit. The waiting is shortened.</sub></p>

## Install

Paste this into PowerShell. You do not need to be an administrator.

```powershell
irm https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main/install.ps1 | iex
```

Then open a new PowerShell window and make a mistake.

The installer:

1. installs [Ollama](https://ollama.com) if you do not have it (about a 2 GB download)
2. downloads the `qwen2.5-coder:3b` model (1.9 GB)
3. copies TerminalAI to `%LOCALAPPDATA%\TerminalAI`
4. backs up your PowerShell profile, then adds one small block at the end of it

Everything already in your profile stays. If Windows is blocking profile scripts for your user, which is its default, the installer sets your execution policy to `RemoteSigned` and tells you. Run the same command again to update.

Prefer to read a script before running it? Good habit: [install.ps1](install.ps1).

## Use

Errors explain themselves. For everything else:

| Command | What it does |
| --- | --- |
| `outputask` | Opens a chat that already knows your last command and its output |
| `outputask why did that fail` | Same, starting with your question |
| `resumeterminal` | Leaves the chat and returns to PowerShell |
| `ai-off` / `ai-on` | Turns TerminalAI off or on in this window |
| `ai-explain` | Explains the last error again, or any error text you give it |
| `ai-run { some-tool }` | Runs a command and remembers its output, even what scrolls away |

Ask as many follow-up questions as you like. Even if other commands worked in the meantime, the chat still remembers your last failure.

### Automatic capture

Simple `git`, `npm`, `pip`, `dotnet`, `cargo` and `winget` commands go through `ai-run` for you, so `outputask` also knows the output that scrolled off the screen. Very long output is cut down to its start and end.

Commands that need the real console are left alone: installs, logins, editors, pagers and dev servers, such as `git commit`, `git log` or `npm run dev`. If one of those fails, TerminalAI still explains it from what is on the screen.

## It will not make things worse

- **It never runs what the AI suggests.** Answers are printed as text. You decide what to type.
- **It tries not to guess.** If a program fails without saying why, TerminalAI says the cause is unknown instead of asking the model to invent one.
- **It checks what it can.** For a mistyped command, it looks at the commands that exist on your PC. No AI needed. The same goes for running `git` in the wrong folder.
- **It filters "just install something" advice** unless the error is about a missing package.
- **It ignores errors your scripts already handled,** and exit codes that are normal, like `robocopy` returning 1.

## Privacy

- Your commands, output and questions go to Ollama at `127.0.0.1`, which is your own PC. The address is fixed in the code.
- TerminalAI has no telemetry and writes no logs. What it remembers disappears when you close the window.
- It does read what your last command printed, so any secrets in there are passed to the local model. If the command has scrolled out of view, it reads what is visible instead, up to 120 lines.
- Use `ai-off` before printing something private. Text from that time is not read, even after `ai-on`.
- The internet is used by the installer, and by Ollama for its own updates. Ollama is a separate program with [its own privacy policy](https://ollama.com/privacy).

## Limitations

- **It can be wrong.** A 3B model is small and quick, not wise. Treat an answer as a hint, and think before running a command it mentions.
- **Your prompt waits for the answer.** The model loads for each error and is unloaded right after to free your memory, so expect about 5 seconds with a graphics card and longer without one. Press `Ctrl+C` to skip; you get a plain `PS>` once, then your normal prompt.
- **Captured commands lose their colours and progress bars.** Use `ai-off` if you miss them.
- **PowerShell reads `outputask` questions first.** An apostrophe or a symbol like `;` or `|` in the question confuses it. Type `outputask` alone, press Enter, then ask anything.
- **Prompt themes must load first.** If you add Oh My Posh or Starship later, keep the TerminalAI block at the end of your profile.
- **Windows only.** Made for Windows Terminal, the classic console and the VS Code terminal. PowerShell ISE is not supported.

## Uninstall

```powershell
irm https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main/uninstall.ps1 | iex
```

This removes TerminalAI and its profile block, and backs up the profile first. Ollama and the model stay, because other apps may use them. The uninstaller prints the two commands that remove those too. Your execution policy is not changed back.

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

It is one PowerShell module, [src/TerminalAI.psm1](src/TerminalAI.psm1), with no dependencies besides Ollama. It wraps two functions, your `prompt` and PSReadLine's line reader, and puts both back when it is removed. Your key bindings are not touched.

To run the tests, which need neither Ollama nor a network:

```powershell
Install-Module Pester -MinimumVersion 5.5 -Scope CurrentUser -Force -SkipPublisherCheck
Invoke-Pester ./tests
```

## License

[MIT](LICENSE)
