# How Fastdive works

```
you speak ─► Voice ─► engine ─► Claude (one warm session, Sonnet 5.6)
                        ▲  │            │
             Eyes ──────┘  └─► Hands ◄──┘ steps, while they are still being written
```

| Part | Where | What it does |
| --- | --- | --- |
| Engine | `core/src/*.rt` | Decides everything: reads the screen, talks to Claude Code, weighs each step, asks, stops. Written in [Rattle](https://github.com/anthropics/rattle). |
| Promises | `core/src/kernel.rt` | Four functions with contracts that the Rattle compiler proves. |
| Mac parts | `Sources/FastdiveKit` | Eyes (accessibility tree and picture), Hands (pointer, keys, menus), Own (keeps those hands out of Fastdive's own windows and menu), Watch (your takeover), and the session: Claude Code, or the API of Claude, Gemini or OpenAI. |
| App | `Sources/Fastdive` | Menu bar, mascot, voice, ears, drawings, setup. `Dive.swift` runs a request. The other abilities are parts of their own, listed in `AppDelegate.swift`: background jobs, routines, dictation, coding agents, buttons by voice, history, kept drawings, the tour, and texts when you're away. |
| Hook | `Sources/fastdive-hook` | A small program that Claude Code or Codex runs when it needs your okay. It brings the question to Fastdive and the answer back. |
| Probe | `Sources/fastdive-probe` | Tries the parts from the command line. |

## Why it's fast

Nothing waits for its turn.

- Claude Code is already running when you speak.
- The voice runs on the Neural Engine, and makes a whole sentence at once. In our tests, the sound was there 50 to 140 ms after the words, in every language, and about a fifth of a second later when the voice had to be loaded into memory first. It speaks while Claude still writes.
- Claude writes Hindi in Devanagari, because the voice reads it right only like that. `core/src/latin.rt` shows it in the letters that people type.
- The list and the picture of the screen go with your words, so Claude's first answer is a step and not a look around.
- Each step runs as soon as it is complete, while Claude still writes the next one.
- The screen is read while you fall silent, so it's ready when your words are.
- Claude starts at your first short silence. If you go on talking, what it had is thrown away unseen.
- "Open Notes and write milk" opens Notes as soon as you're done, while Claude still thinks about the rest.
- When the new screen itself shows that typing, a choice or a tick worked, Fastdive says so at once and Claude doesn't look again. On a played form, "set the plan to large" took 1.8 seconds from request to spoken answer instead of 3.0 (medians of 4 and 5 real requests). A click on a button like Save still gets the second look.
- Plain requests need no model at all, also several in one sentence: "open Safari", "scroll down", "new tab", "volume up", "google the weather in Delhi", or "click Save" when exactly one control in front has that name. In our tests with a recorded voice, the click came 0.25 to 0.4 seconds after the last word, and 1.3 to 1.4 seconds when Claude chose it. These steps are weighed like all others, so "click Send" still asks first. When the name is not clear, Claude takes over.

After ten quiet minutes the session ends, and the next request starts a new one.

## Who it listens to

Words without its name have to sound like a request, from the first word to the last. For about ten seconds after an answer the two of you are talking, so anything may be a request. Those that do go to Claude with a note that nobody said the name. If they were for somebody else, Claude answers with one word that nobody sees or hears, the ear closes, and nothing goes into the history.

While it works, words without its name change nothing. Two things get through: a plain "stop", and the rest of your own sentence if it comes right after the request. If you do call it by name, it keeps the unfinished request, does the new one, and goes on.

A question that comes up is answered by a click or by voice. `core/src/talk.rt` decides what counts: the whole utterance has to be the answer, so "yes, that was a good film" is none. For a step that sends, pays or deletes, "okay" and "right" are too weak. An utterance that began before the question came up never counts, and silence never does either. When one question takes the place of another, the new one takes no yes for about a second, because that yes can still be meant for the first. The question says what the step itself says, such as the command or the button, and only then what Claude thinks it does.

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
