# How Fastdive works

```
you speak ─► Voice ─► engine ─► a model (one warm session, Claude Code unless you choose another)
                        ▲  │            │
             Eyes ──────┘  └─► Hands ◄──┘ steps, while they are still being written
```

| Part | Where | What it does |
| --- | --- | --- |
| Engine | `core/src/*.rt` | Decides everything: reads the screen, talks to the model, weighs each step, asks, stops. Written in [Rattle](https://github.com/anthropics/rattle). |
| Promises | `core/src/kernel.rt` | Four functions with contracts that the Rattle compiler proves. |
| Mac parts | `Sources/FastdiveKit` | Eyes (accessibility tree and picture), Hands (pointer, keys, menus), Own (keeps those hands out of Fastdive's own windows and menu), Watch (your takeover), the voices, and the session: Claude Code, Codex, or an API. See [What it thinks with](#what-it-thinks-with). |
| App | `Sources/Fastdive` | Menu bar, mascot, voice, ears, drawings, setup, and the control panel with one file for each section. `Dive.swift` runs a request. The other abilities are parts of their own, listed in `AppDelegate.swift`: background jobs, routines, dictation, coding agents, buttons by voice, history, kept drawings, the tour, and texts when you're away. |
| Hook | `Sources/fastdive-hook` | A small program that Claude Code or Codex runs when it needs your okay. It brings the question to Fastdive and the answer back. |
| Probe | `Sources/fastdive-probe` | Tries the parts from the command line. |

## Why it's fast

Nothing waits for its turn. The times here are from Claude Code with Sonnet 5.6. Others can be slower or faster.

- Claude Code is already running when you speak.
- The voice runs on the Neural Engine, and makes a whole sentence at once. In our tests, the sound was there 50 to 140 ms after the words, in every language, and about a fifth of a second later when the voice had to be loaded into memory first. It speaks while Claude still writes.
- Claude writes Hindi in Devanagari, because the voice reads it right only like that. `core/src/latin.rt` shows it in the letters that people type.
- The list and the picture of the screen go with your words, so Claude's first answer is a step and not a look around.
- Each step runs as soon as it is complete, while Claude still writes the next one.
- The screen is read while you fall silent, so it's ready when your words are.
- Claude starts at your first short silence. If you go on talking, what it had is thrown away unseen.
- "Open Notes and write milk" opens Notes as soon as you're done, while Claude still thinks about the rest.
- When the window itself shows that the steps worked, Fastdive says so at once and Claude doesn't look again. That is so for typing, a choice, a tick, a new line such as "Saved" after Save, a message that stands in the talk after Send, or a mail that left its list after Archive. `core/src/proof.rt` has the rules. In doubt they prove nothing, for example when a new line complains, when "Saved" was there before, or when a dialog comes up. Then Claude looks. The words of a proof are English, so in a window in another language it looks more often.
- When the app needs longer to say so, as a web page does, Fastdive goes on reading the list while Claude looks. The first of the two who is sure ends the request. While a window says "Exporting…", it waits for up to three seconds, and Claude is not asked in between.
- While it waits, it reads only the list. Only the last look brings a picture.
- Plain requests need no model at all, also several in one sentence: "open Safari", "scroll down", "new tab", "volume up", "google the weather in Delhi", or "click Save" when exactly one control in front has that name. In our tests with a recorded voice, the click came 0.25 to 0.4 seconds after the last word, and 1.3 to 1.4 seconds when Claude chose it. These steps are weighed like all others, so "click Send" still asks first. When the name is not clear, Claude takes over.

`fastdive-probe bench` measures this with short tasks on windows that are only played, and checks whether each comes out right. In three rounds each on 26 December 2026, the 14 tasks took 2.7 seconds instead of 3.9 (medians of 42 real requests, from the request to the last spoken word), and all came out right both before and after. "Change the city and save it" took 2.0 seconds instead of 3.4, and a reply that was sent 2.2 instead of 3.9, without the time that a person takes to say yes. A real Mac and real apps need more time than played ones, so take these numbers as a comparison.

After ten quiet minutes the session ends, and the next request starts a new one.

## What it thinks with

The engine speaks the lines of Claude Code and no other language. Every session takes those lines and answers with them, so the engine doesn't notice which one it is. The rules about asking, drawing and stopping are in the engine, so they're the same for all.

- **Claude Code** runs on your Mac, with Fastdive's tools and none of its own.
- **Codex** runs as `codex app-server`, in the same way. Its settings turn off all that it can do by itself, such as commands and files. macOS holds it to that: it can start no other program, and write nothing but its own sign-in and a folder that goes when it ends. It could still read files, but it has no tool for that, and Fastdive refuses any other than its own. The talk is kept nowhere. Codex hands over a step only when all of it is written, so its first one comes a little later.
- **Anthropic, OpenAI and Google** each have an API of their own, and a file of their own.
- **All others** take the Chat Completions of OpenAI, more or less. `Chat.swift` is the one client for them. `Company.swift` is the table of what differs: where requests go, how a model is told to think little, how many pictures it takes, and whether a tool may answer with one.

The models in the short lists are told to think little or not at all, because an answer has to feel instant. One that you pick from the long list of a company may think more. A picture goes only to a model that can see. Any other gets the numbered list of the controls, takes each control by its number, never guesses a place, and says so when it can't see something.

A key is checked with a free question to its own company before it's kept. Many keys tell by their first letters whose they are, and Fastdive sends such a key to nobody else. An address of your own needs https outside your own network. A new address drops the key of the old one.

## Settings by voice

"Use a female voice", "think with Codex" and "open the control panel" need no model. `SpokenSettings.swift` takes them only when they are all that was said, so "the female voice in this song is great" changes nothing. It knows them in English, in Hindi and in a mix of both. What it thinks with changes only after its name, and not during a call or a film. Nobody on the phone line can do it, and no page and no model can get there.

Fastdive's own hand can't press anything in its own windows (`Own.swift`). Otherwise a page could tell a model to turn the questions off, or to send the screen somewhere else.

## Background jobs

A job is a Claude Code or a Codex of its own. It doesn't matter what Fastdive thinks with. Pages can hold words that try to give it orders, so a fence keeps the Mac safe, and not its good sense.

- **Claude Code** can search the web, read pages, and write Markdown in the one folder of the job.
- **Codex** has only the web search, which runs at OpenAI. macOS shuts it in as well (`Box.swift`): it can start no other program, read nothing of yours but its own sign-in, and write only its own files. So it says its document, and Fastdive writes it down. If it tries a command, the job ends.

If the job would go to another company than the one that Fastdive thinks with, Fastdive asks you first, once.

## Who it listens to

Words without its name have to sound like a request, from the first word to the last. `core/src/name.rt` has the rules, in English and Hinglish. For ten seconds after you had time to read or hear an answer the two of you are talking, so anything may be a request. Those that do go to the model with a note that nobody said the name. If they were for somebody else, it answers with one word that nobody sees or hears, the ear closes, and nothing goes into the history. The first time, the talk stays open for what is left of it. The second time in a row, it's over.

After that it needs its name again, or a clear request. If you go on without either, it shows "If that was for me, say “Fastdive” first", once after each answer and never during a call or a film.

While it works, words without its name change nothing. Two things get through: a plain "stop", and the rest of your own sentence if it comes right after the request. If you do call it by name, it keeps the unfinished request, does the new one, and goes on.

A question that comes up is answered by a click or by voice. `core/src/talk.rt` decides what counts: the whole utterance has to be the answer, so "yes, that was a good film" is none. For a step that sends, pays or deletes, "okay" and "right" are too weak. An utterance that began before the question came up never counts, and silence never does either. When one question takes the place of another, the new one takes no yes for about a second, because that yes can still be meant for the first. The question says what the step itself says, such as the command or the button, and only then what the model thinks it does.

## Coding agents

Claude Code and Codex run a hook before they ask for permission. Fastdive's hook passes the request through a socket that only your own account can open. `core/src/shell.rt` reads the command as a shell would, and `core/src/helper.rt` says what it does: "push to main", "delete the folder build". It names a command only if it understands every word of it. Any other is called what it is, a command with several parts, with what it could do and the advice to look at it first.

A yes counts for one call. If there's no clear answer, or Fastdive isn't running, the hook says nothing and the agent asks you itself, as it always did. In a script, where the agent would ask nobody, Fastdive doesn't ask either.

## Private things in the picture

Before a picture of the screen goes anywhere, `Cover.swift` blacks out the password fields that macOS tells it about. Password managers and notifications are left out from the start. The history masks what looks like a password, a card number, a code or a key before it's written.

## The proof

Rattle's compiler proves that the engine is memory safe, and that these always hold:

- nothing runs after Stop, and nothing left over from an earlier request runs
- a step above the allowed risk runs only after a yes
- the pointer never leaves the screen
- a glide of the pointer never takes longer than 180 ms

Rattle is a research preview and builds only for x86-64 Linux. The Mac app compiles the same files with Rust, and `core/portable/build.rs` takes the contracts out for it. The proof does not cover that build, the C interface, the Swift parts, or whether the risk rules in `core/src/guard.rt` name every risky button.
