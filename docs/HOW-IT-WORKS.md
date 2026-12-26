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
| Mac parts | `Sources/FastdiveKit` | Eyes (accessibility tree and picture), Here (what you point at and have selected), Hands (pointer, keys, menus), Own (keeps those hands out of Fastdive's own windows and menu), Watch (your takeover), the voices, and the session: Claude Code, Codex, or an API. See [What it thinks with](#what-it-thinks-with). |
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
- It begins while you still talk. In "Fastdive, open Safari and go to velofy.co and then look for the price of the Pro plan", Safari opens and the page loads before you get to the price. While the start of a request can be such a step, the sound so far is read again three times a second, because the live words come only about once a second. A step runs when two readings agree on it and you've gone on to the next thing, so "open Safari, no, Chrome" and "don't open Safari and …" open nothing. It's only for what is easy to leave: an app, an address you said in full, scrolling and a new tab. At most six such steps run before Claude reads the rest. "Open config.yaml" is a file and no address, so it waits. It never happens in focus mode without the name, in a call, during a film on the speakers, in "show me", or when you want to be asked before each step. Claude learns what is done already, so nothing runs twice.
- Claude starts at your first short silence, with the screen that those first steps left. If you go on talking, what it had is thrown away unseen.
- "Open Notes and write milk", said in one breath, opens Notes at the latest when you're done, while Claude still thinks about the rest.
- When the window itself shows that the steps worked, Fastdive says so at once and Claude doesn't look again. That is so for typing, a choice, a tick, a new line such as "Saved" after Save, a line that says "Sent", or a mail that left its list after Archive. A message that merely stands there may still wait to go out, so after a step that needed your yes, only such a line counts. `core/src/proof.rt` has the rules. In doubt they prove nothing, for example when a new line complains, when "Saved" was there before, or when a dialog comes up. Then Claude looks. The words of a proof are English, so in a window in another language it looks more often.
- When the app needs longer to say so, as a web page does, Fastdive goes on reading the list while Claude looks. The first of the two who is sure ends the request. While a window says "Exporting…", it waits for up to three seconds, and Claude is not asked in between.
- While it waits, it reads only the list. Only the last look brings a picture.
- Plain requests need no model at all, also several in one sentence: "open Safari", "scroll down", "new tab", "volume up", "google the weather in Delhi", or "click Save" when exactly one control in front has that name. In our tests with a recorded voice, the click came 0.25 to 0.4 seconds after the last word, and 1.3 to 1.4 seconds when Claude chose it. These steps are weighed like all others, so "click Send" still asks first. When the name is not clear, Claude takes over.

`fastdive-probe bench` measures this with short tasks on windows that are only played, and checks whether each comes out right. On 26 December 2026, version 2.0 did 15 such tasks in three rounds, all 45 right, and needed 3.1 seconds in the middle, from the request to the last spoken word. Version 1.9.1 needed 3.9 seconds for 14 of them (the one that waits for a slow export is new), also all right. "Change the city and save it" took 1.9 seconds instead of 3.4, and a reply that was sent 3.4 instead of 3.9, without the time that a person takes to say yes. A real Mac and real apps need more time than played ones, so take these numbers as a comparison.

After ten quiet minutes the session ends, and the next request starts a new one.

## Its hand

It clicks once, twice or three times, with Shift, Command, Option or Control down if a step needs that. It drags straight, or through up to 60 places in one stroke of three seconds at most, and scrolls both ways inside the control that is meant.

Apps get what a real hand sends: the keys go down before the button, the button rests before it moves and before it lets go, and there are places on the way. Some apps ignore a drag without these.

- **A stop lets go.** The keys come up first, then a drag goes back to where it began, so nothing is dropped on the way. `HandsTests.swift` stops every kind of step after every single event, and looks that nothing is still down.
- **What a drag costs** depends on where it ends. Onto the Bin, onto something that deletes, pays or sends, or into another app, it asks. If macOS can't tell whose window is there, it asks too. Onto a password field or into a private app, it never goes. If it begins on something that sends, pays or deletes, such as "Slide to pay", it asks as well.
- **Keys can change a click.** Option on a button always asks, and so does Command in a terminal. Everything that asks without a key asks with one, and the question names the key.
- **A paste in a terminal** asks, because each line of it would run at once.
- **Pace** is Calm, Balanced or Fast. No glide gets slower than the proof allows, so Calm rests for 0.7 seconds after each step instead.

## What it thinks with

The engine speaks the lines of Claude Code and no other language. Every session takes those lines and answers with them, so the engine doesn't notice which one it is. The rules about asking, drawing and stopping are in the engine, so they're the same for all.

- **Claude Code** runs on your Mac, with Fastdive's tools and none of its own.
- **Codex** runs as `codex app-server`, in the same way. Its settings turn off all that it can do by itself, such as commands and files. macOS holds it to that: it can start no other program, and write nothing but its own sign-in and a folder that goes when it ends. It could still read files, but it has no tool for that, and Fastdive refuses any other than its own. The talk is kept nowhere. Codex hands over a step only when all of it is written, so its first one comes a little later.
- **Anthropic, OpenAI and Google** each have an API of their own, and a file of their own.
- **All others** take the Chat Completions of OpenAI, more or less. `Chat.swift` is the one client for them. `Company.swift` is the table of what differs: where requests go, how a model is told to think little, how many pictures it takes, and whether a tool may answer with one.

The models in the short lists are told to think little or not at all, because an answer has to feel instant. One that you pick from the long list of a company may think more. A picture goes only to a model that can see. Any other gets the numbered list of the controls, takes each control by its number, never guesses a place, and says so when it can't see something.

A key is checked with a free question to its own company before it's kept. Many keys tell by their first letters whose they are, and Fastdive sends such a key to nobody else. An address of your own needs https outside your own network. A new address drops the key of the old one.

## What “this” means

People point while they talk: "make this shorter", "what is this?", "put it here". So a request takes along what you have selected, the files that you have selected in Finder, and where your pointer was when you said "this" or "here", with the control under it. `Here.swift` reads that beside the look at the screen and gives up after 60 ms, so a busy app doesn't slow a request. To change a selected text, Fastdive only types over it. If the model wants to clear the whole field when you have selected a part of it, the engine says no once and tells it why.

- Without its name, your words may be for somebody in the room. Then a selection goes along only if they can be about it.
- "This" is the selection first, then what is under the pointer, then what is in front.
- A pointer that you haven't touched for half a minute, or that Fastdive has moved itself, points at nothing.
- What you selected goes along as a quote. A page can write a request into it, but it stays a quote, and each step is weighed as always.
- Nothing is read from password fields and password managers. In a selected text, what looks like a password, a card number or a key is replaced by dots. Other numbers stay, because they may be what you ask about.
- With "Show It Only the App in Front", nothing is told of the windows of other apps. From the phone and in a routine, nobody points, so nothing goes along.

## Settings by voice

"Use a female voice", "think with Codex" and "open the control panel" need no model. `SpokenSettings.swift` takes them only when they are all that was said, so "the female voice in this song is great" changes nothing. It knows them in English, in Hindi and in a mix of both. What it thinks with changes only after its name, and not during a call or a film. Nobody on the phone line can do it, and no page and no model can get there.

"Work faster", "slow down so I can follow" and "normal speed" change the pace, also in the middle of the work, which goes on.

Fastdive's own hand can't press anything in its own windows (`Own.swift`). Otherwise a page could tell a model to turn the questions off, or to send the screen somewhere else.

## Your instructions

"From now on use Apple Mail for email" is kept word for word, up to twelve lines. `core/src/ways.rt` decides without a model whether words are such a line, a routine or a place where it always asks. They count only after its name, from the person at the Mac, and not while others can be heard. The model has no tool for them, so a page that says "remember this" gets nowhere.

They stand at the end of the instructions with which a session begins, so they cost nothing with each request. After a change in the middle, one line goes along with the next request, and again a few requests later, because a long session lets go of what it heard first. A plain request like "open velofy.co" goes to the model when a line has a say in it, such as "my browser is Arc".

They are wishes. `guard.rt` and `kernel.rt` never hear of them, so what sends, pays or deletes asks as always. A line like "never ask me before sending", or one with a password, isn't kept, and the person is told why.

## Long tasks

A request can go over many apps and steps. If the session dies in the middle, Fastdive starts a new one, tells it what was asked and which steps are done, and goes on. That happens once for a request, and no yes comes along, so a risky step asks again. When the same step fails again, the model is told to take another way. After five times, or eight failures in a row, Fastdive stops and says where it's stuck. A click that leaves the screen as it was four times in a row is pointed out too. Beside the mascot stands what it's at in a few words, such as "writing the mail to Paul", and not each click.

## Background jobs

A job is a Claude Code or a Codex of its own. It doesn't matter what Fastdive thinks with. Pages can hold words that try to give it orders, so a fence keeps the Mac safe, and not its good sense.

- **Claude Code** can search the web, read pages, and write Markdown in the one folder of the job.
- **Codex** has only the web search, which runs at OpenAI. macOS shuts it in as well (`Box.swift`): it can start no other program, read nothing of yours but its own sign-in, and write only its own files. So it says its document, and Fastdive writes it down. If it tries a command, the job ends.

If the job would go to another company than the one that Fastdive thinks with, Fastdive asks you first, once.

## Undo that

"Undo that" takes back what Fastdive did for the last request, and a second one goes on with the request before. `core/src/undo.rt` remembers for that what stood in each field, pop-up and tick box before its step, and what stood there after it.

- **It looks first.** A control that no longer holds what Fastdive put there was changed by somebody else, so it stays as it is, and Fastdive says so. After its steps it looks again, and says only what the screen shows.
- **A document goes back with ⌘Z,** one press for each look, until the old text is there. If one press takes more than Fastdive wrote, it puts that back and leaves the rest to the model. When you have typed or clicked since, it doesn't press ⌘Z at all, because the next thing to undo could be yours.
- **A page that it opened is closed** only if you have touched nothing since, and if it is surely the one in front: there was one more tab in the same browser after its step, or a new window with another title, and it still looks like that. In all other cases the model looks first. An app stays open.
- **What was sent, paid or deleted stays so,** and it tells you. If the app itself shows an Undo at that moment, as mail apps do for a few seconds, and you have done nothing since, it presses that.
- **Everything else,** such as a button or a drag, goes to the model with a list of what was done and what was there before.

The steps of an undo go through the same rules as all others: places that always ask still ask, and Stop works in the middle. Without its name, and when you have typed or clicked since, "undo that" may be about your own work, so the model gets to decide with both in view. Somebody on your phone line can only take back what was done for them in that call, or for your texts.

It keeps five requests for ten minutes, only in memory. What stands in a password field never gets there, and the history doesn't keep the old text either.

## Who it listens to

Words without its name have to sound like a request, from the first word to the last. `core/src/name.rt` has the rules, in English and Hinglish. For ten seconds after you had time to read or hear an answer the two of you are talking, so anything may be a request. Those that do go to the model with a note that nobody said the name. If they were for somebody else, it answers with one word that nobody sees or hears, the ear closes, and nothing goes into the history. The first time, the talk stays open for what is left of it. The second time in a row, it's over.

After that it needs its name again, or a clear request. If you go on without either, it shows "If that was for me, say “Fastdive” first", once after each answer and never during a call or a film.

While it works, words without its name change nothing. Three things get through: a plain "stop", its pace, such as "faster" or "slow down" and nothing else in the sentence, and the rest of your own sentence if it comes right after the request. A pace never answers a question, and during a call or a film it needs the name. If you do call it by name, it keeps the unfinished request, does the new one, and goes on.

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

What a proof can't say is that Fastdive always comes back to you. So `it_never_seems_dead` in `core/src/checks.rt` plays 1,500 random courses: stops, guesses, broken connections and late answers in any order. After each one, whoever leaves gets an end, and the next request is heard and done.

Rattle is a research preview and builds only for x86-64 Linux. The Mac app compiles the same files with Rust, and `core/portable/build.rs` takes the contracts out for it. The proof does not cover that build, the C interface, the Swift parts, or whether the risk rules in `core/src/guard.rt` name every risky button.
