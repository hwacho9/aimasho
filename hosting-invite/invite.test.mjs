import { strict as assert } from "node:assert";
import { createHash, webcrypto } from "node:crypto";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { runInNewContext } from "node:vm";

const script = readFileSync(new URL("./invite.js", import.meta.url), "utf8");
const html = readFileSync(new URL("./index.html", import.meta.url), "utf8");
const token = "A_-".repeat(14) + "a";
const group = "Example1";
const link = "/join#" + token + "." + group;
const safari = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";
const fixture = script.replace(/[a-f0-9]{64}/, createHash("sha256").update(group).digest("hex"));

function page(path, { language = "ja", clipboard = true, userAgent = safari, storage = new Map(), crypto = webcrypto } = {}) {
  const elements = Object.fromEntries([...html.matchAll(/ id="([^"]+)"/g)].map(([, id]) => [
    id, { addEventListener(event, handler) { this[event] = handler; }, removeAttribute(name) { delete this[name]; }, select() {} },
  ]));
  const opened = [], copied = [], events = {}, timers = new Set();
  const location = new URL(path, "https://example.com");
  location.assign = url => opened.push(url);
  const addEventListener = (event, handler) => { events[event] = handler; };
  const window = {
    location, addEventListener,
    sessionStorage: storage && { getItem: key => storage.get(key), setItem: (key, value) => storage.set(key, value) },
    setTimeout(handler, delay) { timers.add(handler); assert.ok(delay >= 3000); return handler; },
    clearTimeout(handler) { timers.delete(handler); },
  };
  const document = { documentElement: {}, getElementById: id => elements[id], addEventListener, hidden: false };
  const ready = runInNewContext(fixture, {
    window, document, crypto, TextEncoder,
    navigator: { language, userAgent, clipboard: clipboard ? { writeText: value => copied.push(value) } : null },
  });
  return { elements, location, events, opened, copied, document, storage, ready, tick() { timers.forEach(fn => fn()); } };
}

test("No automatic launch or clipboard write. The user can open the invitation or copy only the code.", async () => {
  const { elements, opened, copied } = page("/join#" + token);
  assert.equal(elements.actions.hidden, false);
  assert.deepEqual(opened, []);
  assert.deepEqual(copied, []);
  elements.open.click();
  assert.deepEqual(opened, ["aimasho://join?token=" + token]);
  await elements.copy.click();
  assert.deepEqual(copied, [token]);
  assert.match(elements.status.textContent, /コピー/);
});

test("Incomplete and ambiguous invitations cannot launch or copy", async () => {
  for (const path of ["/join", "/join#", "/join#bad", "/join#" + token + "a", "/join#" + token.slice(1),
    "/join#" + token.slice(1) + "/", "/join#" + token + "&other", "/join?token=" + token,
    "/join?x=1#" + token, "/join/#" + token, "/#" + token, link + "z", link + ".extra",
    link.slice(0, -1), link.slice(0, -1) + "/"]) {
    const { elements, opened, copied } = page(path);
    assert.equal(elements.actions.hidden, true);
    elements.open.click();
    await elements.copy.click();
    assert.deepEqual(opened, []);
    assert.deepEqual(copied, []);
  }
});

test("DiaryRoll appears in the static invitation and all three localized views", () => {
  assert.match(html, /<title>DiaryRoll ·/);
  assert.match(html, /class="brand".*DiaryRoll/);
  assert.match(html, /<noscript>\s*<p>.*DiaryRoll.*\s*<p lang="ko">.*DiaryRoll/);
  const { elements, document } = page("/join#" + token);
  assert.match(html, /<p lang="en">.*DiaryRoll/);
  for (const [code, label] of [["ja", "DiaryRollで開く"], ["ko", "DiaryRoll에서 열기"], ["en", "Open in DiaryRoll"]]) {
    elements.language.value = code;
    elements.language.change();
    assert.equal(document.documentElement.lang, code);
    assert.equal(document.title, "DiaryRoll · " + elements.title.textContent);
    assert.equal(elements.open.textContent, label);
    assert.match(elements.install.textContent, /DiaryRoll/);
  }
});

test("English invite, copy feedback, cancellation and invalid links", async () => {
  const p = page(link, { language: "en-GB" });
  await p.ready;
  const { elements } = p;
  assert.equal(elements.language.value, "en");
  assert.equal(elements.language.ariaLabel, "Language");
  assert.match(elements.limit.textContent, /24 hours.*8 people/);
  assert.match(elements.download.textContent, /Install with TestFlight/);
  elements.language.focus();
  p.tick();
  assert.deepEqual(p.opened, []);
  await elements.copy.click();
  assert.equal(elements.status.textContent, "Invite code copied.");
  p.location.hash = "#bad";
  await p.events.hashchange();
  assert.match(elements.title.textContent, /Can’t open/);
  assert.equal(elements.actions.hidden, true);
});

test("Manual copy, language switch, and clearing an invalidated code", async () => {
  const { elements, events, location } = page("/join#" + token, { language: "ko-KR", clipboard: false });
  assert.match(elements.title.textContent, /초대/);
  assert.match(elements.limit.textContent, /24시간.*8명/);
  await elements.copy.click();
  assert.equal(elements.code.value, token);
  assert.equal(elements.code.hidden, false);
  elements.language.value = "ja";
  elements.language.change();
  assert.match(elements.title.textContent, /招待/);
  assert.match(elements.limit.textContent, /24時間.*8人/);
  location.hash = "#bad";
  events.hashchange();
  assert.equal(elements.actions.hidden, true);
  assert.equal(elements.code.value, "");
});

test("Only the approved TestFlight group can appear or redirect, without a diary token", async () => {
  const p = page(link);
  await p.ready;
  const url = "https://testflight.apple.com/join/" + group;
  assert.equal(p.elements.download.href, url);
  assert.equal(p.elements.forward.hidden, false);
  assert.deepEqual(p.opened, []);
  p.tick();
  assert.deepEqual(p.opened, [url]);
  assert.equal(JSON.stringify([...p.storage]).includes(token), false);
  const next = page(link, { storage: p.storage });
  await next.ready;
  next.tick();
  assert.deepEqual(next.opened, []);
  assert.equal(next.elements.download.href, url);
});

test("No download link for plain invitations, foreign group IDs, or failed verification", async () => {
  for (const p of [page("/join#" + token), page(link.slice(0, -1) + "2"), page(link, { crypto: null })]) {
    await p.ready;
    assert.ok(!p.elements.download.href);
    p.tick();
    assert.deepEqual(p.opened, []);
  }
});

test("No automatic navigation outside iPhone Safari or when storage is blocked", async () => {
  for (const config of [{ storage: null }, { userAgent: safari + " Line/14" },
    { userAgent: safari.replace("Version", "CriOS") }, { userAgent: safari.replace("iPhone", "Macintosh") }]) {
    const p = page(link, config);
    await p.ready;
    p.tick();
    assert.deepEqual(p.opened, []);
    assert.ok(p.elements.download.href);
  }
});

test("Taps, returning from the background, and changed fragments cancel navigation", async () => {
  for (const action of ["cancel", "copy", "open", "download", "hide", "change"]) {
    const p = page(link);
    await p.ready;
    if (action === "change") {
      p.location.hash = "#bad";
      await p.events.hashchange();
      assert.ok(!p.elements.download.href);
    } else if (action === "hide") {
      p.document.hidden = true;
      p.events.visibilitychange();
      p.document.hidden = false;
    } else {
      await p.elements[action].click();
    }
    p.tick();
    assert.equal(p.elements.forward.hidden, true);
    assert.deepEqual(p.opened, action === "open" ? ["aimasho://join?token=" + token] : []);
    assert.deepEqual(p.copied, action === "copy" ? [token] : []);
  }
});

test("A late verification cannot override a newer fragment or manual choice", async () => {
  const p = page(link);
  p.location.hash = "#bad";
  await p.events.hashchange();
  await p.ready;
  assert.ok(!p.elements.download.href);
  const manual = page(link);
  manual.elements.open.click();
  await manual.ready;
  manual.tick();
  assert.deepEqual(manual.opened, ["aimasho://join?token=" + token]);
});
