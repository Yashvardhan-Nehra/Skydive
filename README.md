# Skydive

Control your Mac with your voice. Hold a key, say what you want, and it does it. It can run fully on your Mac with a local AI model, or use Claude.

> "Scroll down"
> "Open Chrome, go to Instagram, and copy the caption of my last post"
> "Accept the invitation from Rahul"
> "When does this cafe close on Saturday?"

This is an independent project, inspired by the idea of OpenAI's Skydive. It is not made by, connected to or endorsed by OpenAI, and it shares no code with their product. The app itself is called **VoicePilot** in the code and on your Mac.

**Status:** an early version. It works, but most testing so far was on a make-believe Mac with practice pages, so watch what it does.

## What it can do

- **Listen** while you hold a key, and turn speech into text on the Mac.
- **Act at once** on easy requests such as "scroll down", "open Chrome" or "next tab", with no AI.
- **Work through longer requests** step by step: open apps and pages, click, type, scroll and copy.
- **Answer questions** about what is on screen, out loud.
- **Reply in a word or two** when a task is done: "Opened", "Accepted", "Sent".
- **Stop** the moment you press Esc.

## How it works

1. Your speech becomes text on the Mac.
2. Easy requests run at once.
3. For anything else, an AI model picks one action at a time from a fixed list. The app checks that action, does it, reads the screen again, and repeats until the task is done.
4. The result is shown and read aloud. You can turn the voice off in Settings.

The app reads the names of buttons, links and text that macOS offers to screen readers. If an app does not offer them and you gave the extra permission, it takes a picture of that window and turns it into text on the Mac. The picture is never saved or sent.

## Privacy and safety

| Mode | What leaves the Mac |
|---|---|
| Claude (a new installation starts with this) | Your request, the steps so far and the text on screen go to Anthropic |
| Local only | Nothing goes to an AI provider |
| Hybrid | Nothing, unless the local model gets stuck and you say yes |

- It asks before it sends, deletes, buys or posts. When you say "accept the invitation" yourself, it accepts without asking again, unless several are waiting and you did not say which.
- It asks before pressing a button that does the opposite of what you said.
- It never reads password managers or banking pages, and it never types passwords.
- Text on screen is treated as information, never as instructions.
- It saves no recordings and no history of your requests.

## Get started

You need macOS 26 or later and Swift 6.2 or later. Apple's Command Line Tools are enough, so Xcode is not needed. It has been tried on one Mac with Apple silicon.

```bash
git clone https://github.com/Yashvardhan-Nehra/Skydive.git
cd Skydive
scripts/create-signing-certificate.sh   # once for each Mac
scripts/build-app.sh
open build/VoicePilot.app
```

Settings opens by itself and lists what still needs setting up. Then hold the right Option key (⌥) and speak.

The certificate stays in your login Keychain. It shows macOS that each build is the same app, so the permissions stay. The first build asks for your Mac password: choose Always Allow. Without the certificate the app works too, but macOS asks for the permissions again after each build. `SIGN_AS` picks another signing identity.

### Use a local model

Gemma 4 12B is the most capable local model tried so far. The app starts it when you speak and stops it after two minutes without use, because it takes about 10 GB of memory. It needs `brew install llama.cpp` and two files in `~/Library/Application Support/VoicePilot/Models`, both from `ggml-org/gemma-4-12B-it-GGUF` on Hugging Face:

- `gemma-4-12B-it-Q4_0.gguf` (7.2 GB)
- `mtp-gemma-4-12B-it-Q4_0.gguf` (0.3 GB)

The model built into macOS works without a download, but gets more wrong. The app can also use another model server on your Mac, such as LM Studio.

### Use Claude

The app uses the first of these that it finds:

1. An API key, entered in Settings or set as `ANTHROPIC_API_KEY`. The fastest way.
2. `ant auth login`, for people with a Claude Console account. ant CLI: https://platform.claude.com/docs/en/cli-sdks-libraries/cli/quickstart
3. `claude auth login`, for people with a Claude plan. The app then asks the official `claude` program, without giving it any tools. This is for your own requests only: [Anthropic's rules](https://code.claude.com/docs/en/legal-and-compliance) don't allow an app to send other people's requests through a plan, so an app you share needs keys.

## How the models compare

The same 12 tasks on the make-believe Mac, one or two runs each, on a Mac with 24 GB of memory:

| Model | Tasks done | Typical time to the first action |
|---|---|---|
| Gemma 4 12B, on the Mac | 12 of 12 | 1.1 s |
| Claude Opus 5.6, through a Claude plan | 12 of 12 | 1.7 s |
| Claude Haiku 5.5, through a Claude plan | 12 of 12 | 2.0 to 2.3 s |
| Apple's built-in model, on the Mac | 9 of 12 | 1.1 s |
| Gemma 4 E4B, on the Mac | 8 of 12 | 0.5 s |

The app was tuned on these tasks, so expect lower scores on new ones. On 14 requests it had not seen, Gemma 4 12B got 12 right and E4B about 7.

## What has been built so far

- A native menu bar app in Swift, with no outside packages.
- Hold-to-talk speech recognition that favours command words and the names of your apps.
- Instant commands that need no AI.
- Reading the screen and controlling the Mac through macOS's accessibility features.
- Three kinds of AI behind one interface: Claude, Gemma and Apple's built-in model.
- A strict reply format, reminders and checks for local models. They took Gemma 4 12B from 8 to 12 of the 12 tasks, without any training.
- Safety checks for risky buttons, private apps and planted instructions on web pages.
- A panel under the menu bar whose light shows what the app is doing, and a voice that reads replies.
- A make-believe Mac to try models on without touching the real one, and almost 400 tests.

## Known limits

- You can't answer the app's questions by voice yet, only by clicking or typing.
- If several invitations are waiting, "decline the invitation" may decline more than one. Say the name.
- There is no ready-made download, so you build it yourself.

## Test

```bash
swift test
swift run vp compare                      # 12 tasks on a make-believe Mac
swift run vp try "look up Ada Lovelace"   # one request, step by step
```

`vp` never touches the real Mac. `--model apple,gemma,opus,haiku` compares models. The Claude ones use up some of your plan, or cost money with a key.

## Where things are

| Folder in `Sources` | What it does |
|---|---|
| `Core` | The list of actions, and what the parts expect from each other |
| `Commands` | Easy requests that need no AI |
| `Safety` | What may be read, and what needs a yes |
| `MacControl` | Reads the screen and carries out actions |
| `LocalModels`, `ClaudeConnection` | The AI models |
| `Voice` | Speech to text, reading aloud, the hold-to-talk key and Esc |
| `Engine` | The loop that carries out one request |
| `MenuBar` | Everything you see |
| `VoicePilot` | The app that joins the parts |
| `PretendMac`, `vp` | The make-believe Mac, and the tool that uses it |

## Licence

[MIT](LICENSE). The AI models have their own licences.
