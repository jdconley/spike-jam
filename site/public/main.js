'use strict';
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
document.documentElement.classList.add('js');
const calm = matchMedia('(prefers-reduced-motion: reduce)');
let paused = calm.matches;
const play = v => v.play().catch(() => {});

// Videos that run themselves: only while on screen, and never once someone asks them to stop.
const visible = new Set();
const ambient = $$('[data-ambient]');
const cards = $$('.play-card').map(el => ({ el, v: $('video', el), word: $('.shout', el), hit: +el.dataset.hit, timer: 0 }));
const isCard = v => cards.find(c => c.v === v);

function runCard(c) {
  clearTimeout(c.timer);
  if (paused || !visible.has(c.v)) return;
  if (c.v.ended) c.v.currentTime = 0;
  play(c.v);
}
for (const c of cards) {
  // The word lands on the frame the ball does.
  const frame = () => {
    if (c.v.paused && !c.v.ended) return;
    const on = c.v.ended || c.v.currentTime >= c.hit;
    c.word.classList.toggle('wait', !on);
    c.word.classList.toggle('on', on);
    if (!c.v.ended) requestAnimationFrame(frame);
  };
  c.v.addEventListener('playing', frame);
  c.v.addEventListener('ended', () => { c.timer = setTimeout(() => runCard(c), 1500); });
}
const watch = new IntersectionObserver(es => {
  for (const { target: v, isIntersecting } of es) {
    isIntersecting ? visible.add(v) : visible.delete(v);
    const c = isCard(v);
    if (!isIntersecting) { v.pause(); if (c) clearTimeout(c.timer); }
    else if (c) runCard(c);
    else if (!paused) play(v);
  }
}, { threshold: 0.35 });
[...ambient, ...cards.map(c => c.v)].forEach(v => watch.observe(v));

const motion = $('.motion');
function setPaused(p) {
  paused = p;
  motion.textContent = p ? 'Play video' : 'Pause video';
  motion.setAttribute('aria-pressed', p);
  for (const v of [...ambient, ...cards.map(c => c.v)]) {
    if (p) { v.pause(); const c = isCard(v); if (c) { clearTimeout(c.timer); c.word.classList.remove('wait'); } }
    else if (visible.has(v)) isCard(v) ? runCard(isCard(v)) : play(v);
  }
}
motion.addEventListener('click', () => setPaused(!paused));
calm.addEventListener('change', e => setPaused(e.matches));
setPaused(paused);

// The long match starts itself on big screens; phones get its play button, and their data back.
const match = $('#match-video');
let matchSeen = false, matchStopped = false;
match.addEventListener('pause', () => { if (matchSeen) matchStopped = true; });
match.addEventListener('play', () => { matchStopped = false; });
new IntersectionObserver(([e]) => {
  matchSeen = e.isIntersecting;
  if (!matchSeen) match.pause();
  else if (!paused && !matchStopped && innerWidth > 820 && !navigator.connection?.saveData) play(match);
}, { threshold: 0.35 }).observe(match);

// The reel.
const reel = $('#reel-video'), reelPlay = $('.reel .play');
function startReel() { reelPlay.hidden = true; reel.controls = true; play(reel); reel.focus({ preventScroll: true }); }
reelPlay.addEventListener('click', startReel);
$('[data-play-reel]').addEventListener('click', startReel);
reel.addEventListener('ended', () => { reel.controls = false; reelPlay.hidden = false; reel.load(); });
// One soundtrack at a time.
const loud = [reel, $('#ref-video')];
loud.forEach(v => v.addEventListener('play', () => loud.forEach(o => o !== v && o.pause())));

// One tap. Same windows as the game: Perfect within 80 ms, Good within 145.
const CLIPS = [['kill', 1.2, 'Kill!'], ['bouncetown', 0.85, 'Bouncetown!'], ['ace', 0.95, 'Ace!'], ['roof', 1.2, 'Roof!'], ['bang', 0.85, 'Bang!']];
const PERFECT = 80, GOOD = 145, LEAD = 0.5, CLOSE = 1500, REST = 420;
const stage = $('#stage'), box = $('.stage-clips'), ring = $('.ring'), closing = $('.ring-close');
const grade = $('.grade'), word = $('.shout', stage), combo = $('#combo'), msg = $('#tap-msg'), sound = $('#sound');
const clips = CLIPS.map(([name, hit, text]) => {
  const v = document.createElement('video');
  Object.assign(v, { src: `/video/${name}.mp4`, poster: `/img/windup-${name}.webp`, muted: true, playsInline: true, preload: 'none' });
  // Wait on the wind-up, half a second before the hit.
  v.addEventListener('loadedmetadata', () => { v.currentTime = hit - LEAD; });
  box.append(v);
  return { v, hit, text };
});
let now = 0, start = 0, streak = 0, best = 0, busy = false, live = false, swung = false, muted = true;
const show = i => clips.forEach((c, k) => c.v.classList.toggle('on', k === i));
const label = t => {
  combo.textContent = `×${streak} combo`;
  msg.textContent = t;
};
function say(text, color) {
  grade.textContent = text; grade.style.color = color;
  grade.classList.remove('show'); void grade.offsetWidth; grade.classList.add('show');
}
function tick(t) {
  if (!live) return;
  if (!busy) {
    const age = t - start, off = age - CLOSE;
    const k = Math.min(age / CLOSE, 1.12);
    closing.style.transform = `scale(${Math.max(1 + 1.9 * (1 - k), 0.8)})`;
    closing.style.opacity = age < 0 ? 0 : 1;
    ring.classList.toggle('hot', Math.abs(off) <= GOOD);
    if (off > GOOD + 60) {
      if (swung && streak) { say('Late', '#fff'); streak = 0; label('It got past you. Again.'); }
      start = t + REST;
    }
  }
  requestAnimationFrame(tick);
}
function reset() {
  busy = false; now = (now + 1) % clips.length; show(now);
  clips[now].v.currentTime = clips[now].hit - LEAD; clips[(now + 1) % clips.length].v.preload = 'auto';
  stage.classList.remove('hit'); word.classList.remove('on'); start = performance.now() + REST;
}
function swing() {
  if (busy || !live) return;
  swung = true;
  const off = performance.now() - start - CLOSE;
  if (Math.abs(off) > GOOD) {
    streak = 0;
    const early = off < 0;
    say(early ? 'Early' : 'Late', '#fff');
    label(early ? 'Too soon. Wait for green.' : 'Too late. Tap as it turns green.');
    start = performance.now() + REST + 250;
    return;
  }
  const perfect = Math.abs(off) <= PERFECT, c = clips[now];
  busy = true; streak++; best = Math.max(best, streak);
  stage.classList.add('hit');
  say(perfect ? 'Perfect' : 'Good', perfect ? '#3bff61' : '#7afae6');
  label(streak >= 5 ? 'Okay, you belong on a real court.' : streak >= 3 ? 'You are wasted on a website. Get the beta.' : perfect ? 'Right on the green.' : 'Good. Perfect is tighter.');
  word.textContent = c.text;
  c.v.muted = muted;
  c.v.currentTime = c.hit - LEAD;
  let done = false;
  const finish = () => { if (!done) { done = true; reset(); } };
  const land = () => {
    if (done) return;
    if (c.v.currentTime >= c.hit) {
      word.classList.add('on');
      stage.classList.remove('shake'); void stage.offsetWidth; stage.classList.add('shake');
      if (navigator.vibrate) navigator.vibrate(30);
    } else requestAnimationFrame(land);
  };
  c.v.onended = () => setTimeout(finish, 450);
  setTimeout(finish, 6000); // a stalled download can't end the game
  // Safari can refuse sound on a finger-down. The hit still has to land.
  c.v.play().catch(() => { c.v.muted = true; play(c.v); });
  requestAnimationFrame(land);
}
stage.addEventListener('pointerdown', e => { if (e.button === 0) swing(); });
stage.addEventListener('keydown', e => {
  if (e.key === ' ' || e.key === 'Enter') { e.preventDefault(); if (!e.repeat) swing(); }
});
sound.addEventListener('click', () => {
  muted = !muted;
  sound.textContent = muted ? 'Turn sound on' : 'Turn sound off';
  sound.setAttribute('aria-pressed', !muted);
  // Loading inside this tap is what lets iOS play them aloud later.
  clips.forEach((c, i) => { c.v.muted = muted; if (!muted && !(busy && i === now)) c.v.load(); });
});
show(0);
new IntersectionObserver(([e]) => {
  if (e.isIntersecting && !live) {
    live = true; clips[now].v.preload = 'auto'; clips[(now + 1) % clips.length].v.preload = 'auto';
    start = performance.now() + REST; requestAnimationFrame(tick);
  } else if (!e.isIntersecting) live = false;
}, { threshold: 0.3 }).observe(stage);
