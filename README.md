<p align="center">
  <a href="https://fastdive.velofy.co/"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-dark.svg">
    <img alt="Fastdive" src="docs/images/logo-light.svg" width="380">
  </picture></a>
</p>

<p align="center"><strong>Talk to your Mac and watch it work.</strong></p>

<p align="center">
  <a href="https://www.producthunt.com/products/fastdive?launch=fastdive"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.producthunt.com/widgets/embed-image/v1/top-post-badge.svg?post_id=1379516&amp;theme=dark&amp;period=daily">
    <img alt="#5 Product of the Day on Product Hunt, December 24, 2026" src="https://api.producthunt.com/widgets/embed-image/v1/top-post-badge.svg?post_id=1379516&amp;theme=light&amp;period=daily" width="250" height="54">
  </picture></a>
</p>

<p align="center">
  <a href="https://github.com/velofy/fastdive/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/velofy/fastdive?color=F55C33&label=release"></a>
  <img alt="Runs on macOS 26 or later" src="https://img.shields.io/badge/macOS-26_or_later-18181A?logo=apple&logoColor=white">
  <img alt="Written in Swift" src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white">
  <a href="docs/HOW-IT-WORKS.md#the-proof"><img alt="Engine proved with Rattle" src="https://img.shields.io/badge/engine-proved_with_Rattle-18181A"></a>
  <a href="#choose-what-it-thinks-with"><img alt="Thinks with your plan, your key or your own model" src="https://img.shields.io/badge/thinks_with-your_plan%2C_key_or_model-18181A"></a>
  <a href="#imessage-and-facetime-with-chert"><img alt="iMessage and FaceTime line with Chert" src="https://img.shields.io/badge/iMessage_%26_FaceTime-with_Chert-34C759?logo=imessage&logoColor=white"></a>
  <a href="LICENSE"><img alt="License: Apache 2.0" src="https://img.shields.io/badge/license-Apache_2.0-18181A"></a>
</p>

<p align="center">
  <a href="https://github.com/velofy/fastdive/releases/latest/download/Fastdive-mac.dmg"><strong>Download for Mac</strong></a> ·
  <a href="https://fastdive.velofy.co/">Website</a> ·
  <a href="#install">Install</a> ·
  <a href="#imessage-and-facetime-with-chert">iMessage and FaceTime</a> ·
  <a href="#free-pro-and-max">Pricing</a> ·
  <a href="#if-something-doesnt-work">Help</a> ·
  <a href="docs/HOW-IT-WORKS.md">How it works</a>
</p>

<p align="center">
  <img alt="Fastdive fills in a form after one spoken sentence: it types a name and a city, picks a plan, ticks a box and saves" src="docs/images/run.webp" width="760">
</p>

Fastdive is a small companion for the Mac: a pointer with a face. It's always listening, looks at your screen when you ask, does what you said, talks back and draws on the screen. It thinks with the Claude Code or Codex you already have, with a key of your own, or with a model on your Mac.

**Away from your Mac?** Host Fastdive on a line from [Chert](https://chert.dev/), then text it on iMessage or call it on FaceTime. [How that works](#imessage-and-facetime-with-chert)

## Install

You need a Mac with Apple silicon and macOS 26 or later.

Paste this into Terminal:

```sh
curl -fsSL https://fastdive.velofy.co/install.sh | sh
```

[The script](https://fastdive.velofy.co/install.sh) downloads the newest release, checks its checksum and signature, puts Fastdive in Applications and opens it. Run it again to update.

Or use Homebrew:

```sh
brew install --cask velofy/tap/fastdive
```

Then:

1. **Connect it.** Fastdive finds your Claude Code by itself. In the setup window you can also take Codex, paste a key or give an address. If a program isn't there yet, one button installs it and one signs you in.
2. **Allow three things** in the setup window. After Screen Recording, reopen Fastdive.

| Permission | What for |
| --- | --- |
| Microphone | To hear you. The sound stays on your Mac. |
| Accessibility | To read the controls, move the pointer and type. |
| Screen Recording | To see what's on the screen when you ask. |

Now say **"Fastdive, what is this?"**

### Or let Claude Code do it

Paste this into [Claude Code](https://code.claude.com/docs):

```text
Install Fastdive on this Mac and get it running. It's a free, open source voice companion that works through my Claude Code: https://github.com/velofy/fastdive

1. Check that this Mac has Apple silicon and macOS 26 or later. If not, stop and tell me.
2. Read https://fastdive.velofy.co/install.sh. It downloads the newest release from GitHub, checks its checksum and signature, and puts Fastdive in Applications. Tell me that Apple hasn't notarised Fastdive, and ask me before you go on.
3. Run it without opening the app yet: curl -fsSL https://fastdive.velofy.co/install.sh | FASTDIVE_QUIET=1 sh
4. Run "claude auth status" without showing my account details. If I'm not signed in, ask me to run "claude auth login" myself.
5. Open Fastdive. Its setup window asks for the microphone, Accessibility and Screen Recording. Ask me to allow all three myself, and to reopen Fastdive after Screen Recording. Don't change privacy settings for me.
6. When it runs, tell me to say: "Fastdive, what is this?"
```

### Why does macOS warn me about the disk image?

Apple hasn't notarised Fastdive, which means that Apple hasn't checked it. Browsers mark what they download, and macOS stops a marked app that Apple hasn't checked. It says so about any such app, whatever is in it.

`curl` doesn't mark its files, and Velofy's Homebrew tap takes the mark off. You then trust Velofy instead of Apple's check, so both make sure that you get the released file, and [the source](https://github.com/velofy/fastdive) is open.

If you still prefer the [disk image](https://github.com/velofy/fastdive/releases/latest/download/Fastdive-mac.dmg): drag Fastdive to Applications, open it and click **Done** in the warning, not Move to Trash. Then open System Settings, go to Privacy & Security, scroll down and choose **Open Anyway**.

## Things to say

| Say | And it |
| --- | --- |
| "Fastdive, open my calendar" | does it. You can leave the name out when it's clear that you ask for something. |
| "Click Save", "scroll down", "new tab" | does it at once, without a model. |
| "Open Safari and go to velofy.co and find the price of Pro" | begins while you're still talking, so the page can be there before you get to the price. |
| "Make this shorter", with a few words selected | works on what you have selected or point at. "This", "here" and "these files" are enough. |
| "And the second one?" | goes on with the conversation. |
| "Fastdive, the small one" | changes course while it works. |
| "Focus mode" | listens only for its name until you say "Fastdive, focus mode off". |
| "Yes" or "no" | answers its question. No click needed. |
| "Show me how to add a folder" | points at the next thing to press, and leaves the pressing to you. |
| "Circle what I still have to fill" | draws on the screen by hand. "Clear it" wipes the ink. |
| "Highlight the dates and number the steps" | marks the words themselves, with a highlighter, numbers, ticks, stars or brackets. Drawings stay on what they point at when you scroll or move the window. |
| "Stop" | lets go. Escape, a click, a key or a grab of the mouse do the same. |
| "Undo that", "put it back" | takes back what it did last, leaves alone what you have changed since, and says what is back and what isn't. |

**Change it by saying so**

| Say | And it |
| --- | --- |
| "Use a female voice", "use a male voice", "another voice" | changes its voice, and answers with the new one. |
| "Fastdive, think with Codex" | switches to that one, and says where your words go from now on. Names of companies work too. |
| "Work faster", "slow down so I can follow", "normal speed" | changes its pace, also while it works. |
| "Fastdive, from now on use Apple Mail for email" | says it back and always does it so. "What are my instructions?" reads them, and "forget the one about mail" removes that one. |
| "Open the control panel" | shows everything there is to set. |

This works in English, Hindi and a mix of both, for example "female voice lagao", "apni awaaz badlo" or "Fastdive, Codex se socho". What it thinks with and your instructions change only after the name "Fastdive". Somebody on your phone line can't change any of it.

**Approve without a click**

| Say | And it |
| --- | --- |
| "Approve it", "deny it", "press cancel" | presses the button that fits. It asks first if that pays, sends, deletes or runs something. |
| "Yes" or "no", when Claude Code or Codex needs your okay | lets your coding agent go on, or not. It tells you in a few words what the agent wants, such as "push to main". Switch it on in the menu, under **Coding Agents**. |
| "What are my agents doing?" | tells you what they work on, which are done and which wait for you. |
| "Always ask in this app" | asks before every step there, or on that site. "Stop asking in this app" ends it. |

**Let it work while you do something else**

| Say | And it |
| --- | --- |
| "In the background, compare the three cheapest flights to Goa in March" | researches it, tells you when it's done and hands you a page with its sources. Needs Claude Code or Codex on the Mac. |
| "How is the research going?", "stop it", "read it to me" | tells you how far it is, ends it, or tells you what it found. |
| "Fastdive, every weekday at nine, open my calendar and tell me what's first" | reads that back, and does it by itself after your yes. |
| "Remind me in twenty minutes to call Paul" | tells you then. |
| "Fastdive, what are my routines?" | lists them. "Stop the inbox routine" and "run it now" work too. |

**Write, draw and look back**

| Say | And it |
| --- | --- |
| "Fastdive, take dictation" | writes what you say where the cursor is. "New line", "new paragraph" and "scratch that" work. "Stop dictation" or Escape ends it. You can type in between. |
| "Keep the drawing" | saves the screen with the drawing on it in Pictures/Fastdive. "Copy the drawing" puts it on the clipboard. |
| "What did you do?" | tells you, and opens the history. |
| "What's on my other monitor?" | looks at that display too. |
| "Show me what you can do" | gives you a tour on your own screen, in about a minute. "Next" skips ahead. |

Talk to somebody else in the room, and it stays quiet. If a sentence sounded like a request and turns out to be none, Fastdive says nothing and forgets it. In a room full of people, use focus mode. While it works, it keeps working. Only its name or a plain "stop" gets through. English, Hindi and both in one sentence work. If you ask in Hinglish, you read Hinglish. It also understands the other languages of macOS dictation, one at a time.

Its colour tells what it does: blue listens, violet thinks, orange works, amber asks you something, pink is done.

<p align="center">
  <img alt="A letter with a highlighted sentence, numbered steps, a bracket, a star, a tick and notes in blue, green and pink handwriting. A sample from our tests" src="docs/images/marks.webp" width="640"><br>
  <img alt="A savings chart with a ring, an arrow and handwriting drawn on top of it" src="docs/images/show.webp" width="430">
  <img alt="Fastdive asks before it deletes a customer" src="docs/images/question.webp" width="430">
</p>

<a id="call-your-mac"></a>
## iMessage and FaceTime, with Chert

[Chert](https://chert.dev/) gives Fastdive a line of its own. Text it on iMessage or call it on FaceTime from anywhere: it does the work on your Mac and answers the same way.

> **You:** Send Paul the San Francisco quotes.<br>
> **Fastdive:** Send this? 6 files to Paul. Reply yes or no.<br>
> **You:** yes

Chert is a separate paid service with a free 24-hour trial. To set it up:

1. Get a shared line in the [Chert app](https://app.chert.dev) and verify your phone.
2. Make a project key on its Developer page.
3. In Fastdive's control panel, open **Phone Line**, click **Set Up…** and paste the project ID, the key and your number. Now you can text it.
4. For FaceTime, press **Set Up** next to **FaceTime calls**. It opens Terminal once, to sign in with Chert's own command line tool and to connect LiveKit, which carries the sound. This needs Node 22 or 24. If it should also call you, make the key with facetime:write and facetime:read.

- **Only your number can text it.** Everybody you verify on the line can call it, so verify only yourself.
- **It asks where you are.** When you're away from the Mac, its questions and those of Claude Code come as a text. Your yes counts for that question only. No answer means no.
- **Ask it how things are.** "Status", by text or in a call, says at once what goes on and what waits for you.
- **A yes comes by text.** Before it sends, pays or deletes, it texts your number and waits, also during a call. A voice isn't enough. "Stop" always works.
- **The Mac has to be on and unlocked.** Fastdive keeps its screen awake while the line is on.
- **Whoever sits at the Mac goes first.** A key or a grab of the mouse stops it, and it tells you so.
- **It answers with words.** To get a file, ask it to email the file to you.
- On a shared line, a call lasts up to five minutes. What isn't done by then arrives as a text.

## Free, Pro and Max

This app is Free, and all of it is here. Two paid plans are planned, where Velofy pays for the AI. They aren't out yet, and what's in them can still change.

| | Free | Pro, planned | Max, planned |
| --- | --- | --- | --- |
| **Price** | $0 | $20 a month, or $16 a month billed yearly | $100 a month, or $80 a month billed yearly |
| **The AI** | Your own plan, key or model | Included, no key | Included, with five times as much use |
| **Faster answers**, from faster servers | | Yes | Yes |
| **A memory** of the people and files you tell it about | | Yes | Yes |
| **Work in the cloud**, also while your Mac sleeps | | | Yes |
| **A FaceTime number**, to call your Fastdive and get work done | [With your own Chert line](#imessage-and-facetime-with-chert) | | Included |

[**Book a call**](https://cal.com/anishfyi) to be among the first. The rest of this page is about Free, also [where things go](#where-things-go).

## Choose what it thinks with

| Thinks with | What you need | Your words and the screen go to |
| --- | --- | --- |
| **Claude Code** | Claude Pro or higher | Anthropic |
| **Codex** | ChatGPT Plus or higher | OpenAI |
| **The API of a company** | A key from one of the [companies below](#keys) | That company |
| **A model on your Mac** | [Ollama](https://docs.ollama.com/) or [LM Studio](https://lmstudio.ai/docs/) with a model in it | Nowhere. They stay on your Mac. |
| **Any other address** that takes OpenAI's Chat Completions | The address, and a key if it wants one | That address |

Choose under **Thinks With** in the control panel, or say "Fastdive, think with Codex". It switches only when you say so. To look at a company there changes nothing.

**The model.** Pick another one in the same place. The short list has some that suit Fastdive, stronger, faster or cheaper. **More Models…** shows all that the company offers you. Claude Code has no such list. A new one counts from your next request. A stronger one costs more, or uses up your plan sooner. With Claude Code, Fable can cost extra on top of your plan, and nobody asks you first.

**Without pictures.** Some models can't see. They get the names of the controls in words. That's enough to press and type in most apps, but not to tell you what is in a photo or a chart, and not to draw on it.

**On your Mac.** Fastdive finds Ollama and LM Studio when they run. Set the context length of Ollama to 32k or more in its settings, or it reads only a part of what Fastdive tells it. A model with "cloud" in its name runs at Ollama, not on your Mac.

**How well it's tested.** Claude Code has done by far the most. Codex is new, and has done only a few real requests. All that need a key, and addresses of your own, were tested with played answers in the form that each company describes, and not with a real key or a real model. The same goes for the voices of OpenAI, Google and ElevenLabs. The phrases that change a setting were tested as text, and not yet through a microphone. So something may be odd there. If it is, please [open an issue](https://github.com/velofy/fastdive/issues).

### Keys

Paste a key, and Fastdive asks its company whether it works, for free. Then it's kept in your login keychain and goes only to that company. **Remove Key** deletes it. You pay the company for what you use.

| Company | Starts with | What it does with your words |
| --- | --- | --- |
| [Anthropic](https://platform.claude.com/keys/api-keys) | Sonnet 5.6 | [Deletes them within 30 days](https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data). Trains on them [only if you allow it](https://privacy.claude.com/en/articles/7996868-is-my-data-used-for-model-training). |
| [OpenAI](https://platform.openai.com/settings/organization/api-keys) | GPT-6.1 Terra | [Keeps them for up to 30 days](https://developers.openai.com/api/docs/guides/your-data). Trains on them only if you allow it. |
| [Google](https://aistudio.google.com/apikey) | Gemini Helium | With a free key, it [may use them](https://aistudio.google.com/docs/terms), and people there may read them. Not if you live in the European Economic Area, Switzerland or the UK. [Keeps them for 55 days](https://aistudio.google.com/docs/usage-policies) to look for misuse. |
| [DeepSeek](https://platform.deepseek.com/api_keys) | DeepSeek Flash | [Keeps them in China](https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html), and may train on them unless you object. |
| [Together AI](https://api.together.ai/settings/projects/~current/api-keys) | Kimi K3 | [Doesn't keep them](https://docs.together.ai/docs/administration/zero-data-retention) for new accounts. Trains on them only if you allow it. |
| [Groq](https://console.groq.com/keys) | Qwen3.8 27B | [Doesn't keep them](https://console.groq.com/docs/your-data), except for up to 30 days to look into a fault or misuse. A free key is too small for this work. |
| [Mistral](https://console.mistral.ai/api-keys) | Mistral Small 4 | [Keeps them for 30 days](https://legal.mistral.ai/terms/privacy-policy), and [may train on them](https://help.mistral.ai/en/articles/347617) unless you turn that off. |
| [xAI](https://console.x.ai/team/default/api-keys), now called SpaceXSI | Grok 4.3 | [Keeps them for 30 days](https://docs.grok.com/developers/faq/security). Trains on them only if you allow it. |
| [OpenRouter](https://openrouter.ai/keys) | GPT-6.1 Terra | [Passes them on](https://openrouter.ai/docs/guides/privacy/data-collection) to a company that runs the model. Fastdive asks for one that doesn't collect them. |
| [Fireworks](https://app.fireworks.ai/settings/users/api-keys) | DeepSeek V4.1 Flash | [Doesn't keep them](https://docs.fireworks.ai/guides/security_compliance/data_handling) unless you allow it. |
| [Cerebras](https://cloud.cerebras.ai) | Qwen3.8 27B | [Doesn't keep them](https://www.cerebras.ai/privacy-policy). |

That's what their own pages said in December 2026. Some keep words longer if the law or a case of misuse asks for it. A name leads to where you make a key. In the app, Anthropic is called Claude API, and Google is Google Gemini.

With Claude Code or Codex, the settings of your own account count. On a personal plan, both may train on your words while that is on: look at [Claude](https://claude.ai/settings/data-privacy-controls) and [ChatGPT](https://help.openai.com/en/articles/7730893-data-controls-in-chatgpt). At ChatGPT, it's on until you turn it off.

## Choose its voice

Female or male comes first, under **Voice** in the control panel or **Speaks with** in the setup window. Then pick one of the five voices of that kind. A button beside each lets you hear it. Or say "use a female voice" or "another voice". Each side remembers the voice you had last. An update never changes your voice. There is no setting for its speed.

This voice is natural, runs on your Mac, for free and without a key, and is the same speaker in every language. It can say Hindi and English in one sentence. Fastdive gets it by itself after setup: once, 122 MB from Hugging Face, and never over a phone's hotspot or a network with a data limit. Until it's there, you can read the answers. You can stop or remove the download in the same place.

The model is [Supertonic 3](https://huggingface.co/FluidInference/supertonic-3-coreml) by Supertone. It learned 31 languages: Arabic, Bulgarian, Croatian, Czech, Danish, Dutch, English, Estonian, Finnish, French, German, Greek, Hindi, Hungarian, Indonesian, Italian, Japanese, Korean, Latvian, Lithuanian, Polish, Portuguese, Romanian, Russian, Slovak, Slovenian, Spanish, Swedish, Turkish, Ukrainian and Vietnamese. With the sounds of Hindi, it also says Marathi, Bengali, Gujarati, Punjabi, Tamil, Telugu, Kannada and Malayalam, with an accent. It can't speak Chinese, Thai, Hebrew or Urdu yet, so you read those answers. Its [licence](https://huggingface.co/FluidInference/supertonic-3-coreml/blob/main/LICENSE) has rules for its use. For example, you may not use it to pretend to be somebody else.

You can also take a voice from Google, ElevenLabs or OpenAI there and paste a key. To look at a company there changes nothing: until its key works, Fastdive keeps the voice that it has. Google and ElevenLabs say which of their voices are female and which are male. OpenAI doesn't, so there you get only the list: listen, and pick one. If Fastdive already thinks with your OpenAI or Google key, it uses that one. You pay the company for what you use. No other voice ever steps in: if yours fails, you can read the answer.

## The menu

What you need while you work is in the menu bar. What you set once is in the [control panel](#the-control-panel).

| Item | What it does |
| --- | --- |
| Always Listen | Keeps the ear open. When it's off, press or hold **Control-Option-D** and talk. |
| Focus Mode | For rooms with other people. Then everything needs its name, also "stop" and "yes". |
| Speak Its Answers | Turns the voice off or on. It's silent by itself during calls and while the sound is muted. |
| Thinks With | Switches to another one. |
| Answer My Phone Line | Turns your line on or off, once you have one. |
| Show Me Around | Plays the tour. While it runs, you can skip a part or end it here. |
| What's New | Is there after an update, until you have seen it. |
| Take Dictation | Writes what you say where the cursor is. |
| Read Dialogs to Me | Reads each dialog that asks something, and presses what you answer. When it's off, it does so only around its own work. |
| Always Ask in Mail | Asks before every step in the app or on the site in front. |
| Kept Drawings | Opens the folder, once there is one. |
| Routines | Shows each one and its next time, with Run Now, Pause and Remove. |
| Background Jobs | Shows each job and how far it is, with Open and Stop. |
| Coding Agents | Lets Claude Code and Codex ask you through Fastdive, and can say when they're done. |
| When I'm Away | Texts you a question that nobody answers at the Mac, after 1, 2 or 5 minutes, or never. Not at night, unless you want that. It can also call you if you miss the text. |
| What It Did… | Shows every request with its steps, its questions and your answers. |
| Keep a History | When it's off, nothing new is kept. **Clear**, in the window, deletes what is there. |

## The control panel

One window with everything there is to set. Open it from the menu, or say "open the control panel". In the menu and in Fastdive's own windows, **Command-comma** opens it too.

| Section | What's in it |
| --- | --- |
| Thinks With | The programs, companies and addresses, your keys, and the model. |
| Voice | Female or male, each voice to hear, and whether it speaks its answers. |
| Listening | Always Listen, Focus Mode, and which microphone it uses. **Automatic** prefers the one in your Mac. |
| Your Instructions | How you want things done, in your own words, such as "My browser is Arc" or "Prices in rupees". They can't turn off a question before it sends, pays or deletes. |
| Safety | **Ask Before Every Action**, not only the risky ones. **Only Show Me How**: it points, and you press. **Take a Spoken Yes**: when it's off, only a click says yes. **Pace**: Calm rests after each step so you can follow, Fast is as quick as apps can take. **Show It Only the App in Front**: everything else in the picture that it gets is grey. The apps and sites where it always asks. |
| Features | What's in the menu too: dictation, routines, background jobs, coding agents, the history and the tour. |
| Phone Line | Your line from Chert. |
| Permissions | What macOS lets it do. |
| General | Opens it at login, starts over, or puts all settings back to how they came. Your keys, history, routines, phone line and coding agents stay. |

It works with VoiceOver and with the keyboard: Command-1 to Command-9 change the section, **Command-[** or the button at the top goes back, Tab goes on to the next control, and Escape closes the window.

Only your own hand works in it. Fastdive can't click or type in its own windows, so no page and no model can turn off a question or change where the picture of your screen goes.

## If something doesn't work

The first line of the menu says what state Fastdive is in.

| What you see | What to do |
| --- | --- |
| It doesn't hear you | Look for the orange dot in the menu bar. If it's missing, turn on **Always Listen**. If it's there, choose another microphone in the control panel, under **Listening**. Some headsets send no sound. |
| It hears you but doesn't answer | Say "Fastdive" first. It ignores what doesn't sound like a request, and wants its name while a film or a call is on. |
| "Needs your permission" | Open the control panel, go to **Permissions** and allow what's missing. After Screen Recording, reopen Fastdive. |
| A permission is on, but it still asks | Remove Fastdive from that list in System Settings with the minus button, then allow it again. |
| "Claude Code is signed out", or Codex | Open **Thinks With** in the control panel and click **Sign In**. In Terminal, `claude auth login` or `codex login` does the same. |
| It "needs a key" or "does not accept the key" | Paste a new one under **Thinks With**. Look there too whether the key has credit left. |
| A company doesn't offer the model | Pick another one under **Thinks With**. Companies end old models now and then. |
| It works, but doesn't see what's in a picture | Your model can't. Pick one without "No pictures" next to its name. |
| A model on your Mac doesn't answer | Look whether Ollama or LM Studio runs and has the model. Small ones often can't do what Fastdive asks. Try a larger one. |
| A background job doesn't start | It needs Claude Code or Codex on the Mac, signed in, whatever Fastdive thinks with. |
| It answers, but you hear nothing | Turn up the sound, and check **Speak Its Answers**. |
| It doesn't answer your line | Open **Phone Line** in the control panel. It says what's wrong. Check that the Mac is unlocked. |
| Its voice sounds flat | [Choose another one](#choose-its-voice). |
| It doesn't speak with the voice you chose | Open **Voice** in the control panel. It says what's wrong. |

Still stuck? [Open an issue](https://github.com/velofy/fastdive/issues) and say what the first line of the menu shows.

## What it won't do without you

- It asks before it sends, posts, pays, orders, deletes or discards, and before Return in a chat or a terminal. It tells you what the step does, such as what you pay and to whom, and waits for a click or a spoken yes.
- A spoken yes has to be the whole answer, and has to begin after the question came up. "Okay" isn't enough for these steps. In focus mode, and during a call or a film, it has to be "Fastdive, yes". It can't tell voices apart, so somebody next to you can say it too. Turn off **Take a Spoken Yes** if that worries you.
- On your phone line, only a text from your number says yes.
- No answer approves nothing.
- It keeps a routine only after your yes. When one runs, risky steps still ask, and without an answer they don't happen.
- It never types into a password field and never answers a permission question of macOS. Dictation also stays out of password managers and the terminal, and never presses Return by itself.
- It leaves password managers and notifications out of the picture, and blacks out the password fields that it finds. It can miss one in a window behind the others.

No list of rules is complete. Watch it work, as you would watch a new colleague.

## Where things go

- **Your voice** becomes text on the Mac itself. The sound goes nowhere and isn't kept. Words that aren't for Fastdive are forgotten on the spot. A sentence that sounds like a request goes to what you think with first, together with the screen, and is dropped there if it was meant for somebody else. **Focus Mode** stops that: then only its name counts.
- **Your screen** goes to what you chose to think with, when you ask and after each step: a picture of the display with the front window, at most 1280 pixels on its longer side, and the names of the controls in that window. If it looks at another display, that picture and the names of its windows go too. It never looks while you ask for nothing. That can begin in the short silence before Fastdive is sure that you're done. With a free Google key, Google may use it to improve its products, and people there may read it. With a model on your Mac, it stays there.
- **What you have selected** goes along with a request, and so does the control that you point at. If you leave the name out, that is only so when your words can be about it. It's up to 4,000 letters, or the names of up to 20 files. What looks like a password, a card number or a key becomes dots.
- **What it says** becomes sound on the Mac itself. Its voice is one download from Hugging Face, which sees your IP address like any website, and nothing that you or Fastdive say. If you choose a voice from OpenAI, Google or ElevenLabs, the words that Fastdive says aloud go to that company, with your own key. With a free Google key, Google may use them, and people there may read them.
- **Your phone line**, if you set one up, takes your texts and calls through Chert, and the sound of a call through LiveKit. When you're away, that includes its questions, with the exact command or button. Your words are still recognized on the Mac.
- **The ear closes** while the screen is locked or asleep. macOS shows its orange dot for as long as it's open.
- **Its history** stays in one file on this Mac, for up to 30 days: what you asked, what it did and what you answered. What looks like a password, a card number, a code or a key is masked. You can clear it or turn it off.
- **Pictures** of your screen are never written to disk, unless you ask it to keep a drawing.
- **A key** is in your login keychain, and goes only to its own company. An address of your own has to begin with https, unless it's on your Mac or in your local network.
- **Background jobs** are done by Claude Code or Codex, with your own plan there. If Fastdive thinks with another company, it asks you once before the first task goes to Anthropic or OpenAI. A job can only search the web, read pages and hand in its document, which goes to its own folder in Documents/Fastdive. The websites that Claude Code opens see your IP address. Codex searches at OpenAI. Jobs end when you quit Fastdive, and their documents stay.
- **Coding agents** ask through a socket on your Mac that only your own account can open. To switch this on, Fastdive adds its hooks to the settings of Claude Code or Codex, and keeps a copy of the file. To switch it off, it takes them out again. What they ask is put into words on your Mac, without a model. What you think with hears of your agents only when you ask about them. A question that comes while you're away is in the text to you.
- **Your routines and reminders** are in a file on your Mac that other accounts can't read. Remove one and it's gone from there. The apps and sites where it always asks are kept in its settings.
- **Your instructions** are kept in its settings. They go to what you chose to think with, at the start of a session or with your next request. A background job gets only those about language, prices and units.
- **Velofy gets nothing.** With a phone line, Fastdive also keeps the IDs of the texts it has read. Claude Code runs with its session files off. Codex keeps nothing of these talks on your Mac either.

## Build it

You need macOS 26, the Command Line Tools and Rust.

```sh
scripts/build-app.sh          # dist/Fastdive.app and dist/Fastdive-mac.dmg
cd core && cargo test         # the engine's checks: whole requests, played from both sides
swift test                    # the sessions and voices with a key, against a provider that is only played
tools/rattle.sh prove         # the engine, compiled and proved by Rattle in a container
```

[How it works](docs/HOW-IT-WORKS.md) explains the parts, the speed and what the proof covers.

<p align="center">
  <a href="https://velofy.co/"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/velofy-dark.svg">
    <img alt="Velofy" src="docs/images/velofy-light.svg" width="44">
  </picture></a>
</p>

<p align="center">Made by <a href="https://velofy.co/">Velofy</a>. Co-founder: <a href="https://anishfyi.com/">Anish Kr Singh</a>. Apache License 2.0.<br>Not affiliated with Apple, Anthropic, OpenAI, Google, ElevenLabs or any other company named here. Their names and logos belong to them.</p>
