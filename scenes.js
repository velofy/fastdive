/* What happens further down the page, when it comes into view. */
import { $, all, fly, lend, loud, middle, move, over, pause, say, scribble, still, stop, take, trace, underline, wait } from './app.js?v=60d1d6cf'

/** Calls `back` once, when `el` is well inside the window. */
const enter = (el, back, threshold = .9) => {
  const watch = new IntersectionObserver(([e]) => { if (e.isIntersecting) { watch.disconnect(); back() } }, { threshold, rootMargin: '-8% 0px -14%' })
  watch.observe(el)
}
const shape = (name, more = {}) => {
  const el = document.createElementNS('http://www.w3.org/2000/svg', name)
  for (const [k, v] of Object.entries(more)) el.setAttribute(k, v)
  return el
}

// The mascot comes by and underlines a word. When it is busy, the line draws itself.

const line = () => {
  const sheet = shape('svg', { class: 'line off', 'aria-hidden': 'true', focusable: 'false', preserveAspectRatio: 'none' })
  sheet.append(shape('path', { class: 'edge' }), shape('path'))
  return sheet
}
/** Lays the line under all of `sheet`, and says how. */
const under = sheet => {
  const { width: w, height: h } = sheet.getBoundingClientRect()
  sheet.setAttribute('viewBox', `0 0 ${w} ${h}`)
  return underline(w, h)
}
/** Without the mascot, the line draws itself. */
const alone = (sheet, points) => { for (const line of trace(sheet, points)) { line.classList.add('alone'); line.getBoundingClientRect(); line.style.strokeDashoffset = 0 } }

for (const word of all('.mark')) {
  const sheet = line()
  word.append(sheet)
  enter(word, async () => {
    const points = under(sheet), there = word.getBoundingClientRect()
    const drawn = await lend([innerWidth, there.top + 180], async mine => {
      await fly(mine, word, [0, 1], 560)
      await scribble(mine, sheet, points, 520)
      await fly(mine, word, [1.25, 1.5], 420)
      await pause(mine, 200)
    })
    if (!drawn) alone(sheet, points)
  })
}

// What it thinks with: the mascot underlines the name that somebody presses, and the facts follow.

const names = all('.names button'), chosen = line()
const choose = name => {
  for (const other of names) other.setAttribute('aria-pressed', other === name)
  const who = name.textContent
  for (const [fact, text] of [['need', `A key from ${who}`], ['to', who], ['with', '']]) $(`[data-fact="${fact}"]`).textContent = name.dataset[fact] ?? text
  chosen.classList.add('off')
  for (const path of all('path', chosen)) path.classList.remove('alone')
  name.append(chosen)
  return under(chosen)
}
for (const name of names) name.addEventListener('click', async () => {
  const points = choose(name), r = name.getBoundingClientRect()
  if (still.matches || !await take([r.left - 40, r.bottom + 90], async mine => {
    await fly(mine, name, [0, 1], 260)
    await scribble(mine, chosen, points, 420)
    await pause(mine, 900)
  }) && name.contains(chosen)) alone(chosen, points)
})
enter(names[0], async () => {
  if (chosen.isConnected) return
  const points = choose(names[0])
  if (!await lend([innerWidth, names[0].getBoundingClientRect().top + 180], async mine => {
    await fly(mine, names[0], [0, 1], 560)
    await scribble(mine, chosen, points, 420)
    await pause(mine, 500)
  }) && names[0].contains(chosen)) alone(chosen, points)
})
// Lines are drawn for one width of the window.
addEventListener('resize', () => { const name = chosen.parentElement; if (name) alone(chosen, choose(name)) })

// The two voices are the app's own, made on a Mac. Escape stops them, as it stops the mascot.

for (const b of all('[data-voice]')) b.addEventListener('click', async () => {
  const sound = new Audio(`assets/voice-${b.dataset.voice}.m4a`), [x, y] = middle(b)
  if (b.getAttribute('aria-pressed') === 'true') return stop()
  await take([x, y + 34], async mine => {
    b.setAttribute('aria-pressed', 'true')
    try {
      await sound.play()
      for (const text of ['This is how I sound now.', 'What shall we do first?']) {
        say(text)
        for (let n = 0; n < 11; n++) { loud(.3 + Math.random() * .7); await pause(mine, 150) }
      }
      while (!sound.ended) await pause(mine, 60)
    } catch (e) { if (e.name === 'NotAllowedError' || e.name === 'NotSupportedError') say('No sound here.'); else throw e }
    finally { sound.pause(); loud(0); b.removeAttribute('aria-pressed') }
  })
})

// The recording plays while it is on the screen. The sentence follows it: what is heard lights up, what is done gets a line.

const video = $('.run'), button = $('.replay'), quote = $('.quote'), parts = all('span', quote)
let held = still.matches
const label = () => {
  button.classList.toggle('held', video.paused)
  button.setAttribute('aria-label', video.paused ? 'Play the film' : 'Pause the film')
}
new IntersectionObserver(([e]) => { if (e.isIntersecting && !held) video.play().catch(() => {}); else video.pause() }, { threshold: .4 }).observe(video)
button.addEventListener('click', () => { held = !video.paused; held ? video.pause() : video.play().catch(() => {}) })
for (const event of ['play', 'pause']) video.addEventListener(event, label)
label()
video.addEventListener('play', function follow() {
  if (video.paused) return
  quote.classList.add('live')
  for (const part of parts) {
    part.classList.toggle('spoken', video.currentTime >= part.dataset.said)
    part.classList.toggle('did', video.currentTime >= part.dataset.did)
  }
  requestAnimationFrame(follow)
})

// The drawing draws itself once.

const film = $('.drawing')
if (!still.matches) enter(film, () => film.play().catch(() => {}), .7)

// Stop means stop: it runs around the key until somebody presses it.

const key = $('.key')
const press = async () => { key.classList.add('down'); await wait(170); key.classList.remove('down') }
addEventListener('keydown', e => { if (e.key === 'Escape') press() })
key.addEventListener('click', () => { press(); stop() })
enter(key, () => {
  const r = key.getBoundingClientRect()
  lend([innerWidth, r.top], async mine => {
    // A phone has no Escape, and no room for the words.
    if (innerWidth > 640) say('Press Escape to stop me')
    await fly(mine, key, [1.5, .5], 600)
    await over(mine, 14000, t => {
      const r = key.getBoundingClientRect(), a = t * 2 * Math.PI * 9
      move([r.left + r.width / 2 + Math.cos(a) * r.width, r.top + r.height / 2 + Math.sin(a) * r.height * .85])
    })
  })
}, 1)

// A voice becomes text: each letter starts as a bar of sound.

const sound = $('.sound'), phrases = ['Scroll down a bit', 'What’s this error?', sound.textContent]
let speaking = false
async function speak(text) {
  sound.textContent = ''
  const letters = text.split(' ').flatMap((word, i, words) => {
    const box = document.createElement('span'), signs = [...word].map(sign => { const el = document.createElement('i'), glyph = document.createElement('b'); glyph.textContent = sign; el.append(glyph); return el })
    box.append(...signs)
    sound.append(box, i < words.length - 1 ? ' ' : '')
    return signs
  })
  for (let n = -9; n <= letters.length; n++) {
    letters.forEach((el, i) => {
      // The voice runs through the line, and the text comes right behind it.
      const near = Math.max(0, 1 - Math.abs(i - n - 4.5) / 5.5)
      el.style.setProperty('--loud', Math.max(.2, near * (.55 + Math.random() * .75)))
      el.classList.toggle('text', i < n)
    })
    await wait(62)
  }
}
if (!still.matches) new IntersectionObserver(async ([e]) => {
  if (!e.isIntersecting || speaking) return
  speaking = true
  for (const text of phrases) { await speak(text); await wait(1300) }
  speaking = false
}, { threshold: 1 }).observe(sound)

// The chat comes in, one message after the other.

const thread = $('.thread')
if (!still.matches) {
  thread.classList.add('live')
  enter(thread, async () => { for (const text of all('li', thread)) { text.classList.add('in'); await wait(text.classList.contains('me') ? 900 : 1300) } }, .5)
}
