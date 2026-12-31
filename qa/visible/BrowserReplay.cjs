// Exercise the page's listeners on a synthetic DOM. No browser or network.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const page = fs.readFileSync(__dirname + "/browser/index.html", "utf8");
assert.match(page, /<form role="search" id="form" hidden>/);
assert.match(page, /<input id="query" type="search"/);
const script = new vm.Script(fs.readFileSync(__dirname + "/browser/store.js", "utf8"));

class Control {
  value = "";
  hidden = false;
  style = {};
  classList = { toggle() {} };
  listeners = {};
  setAttribute(name, value) { this[name] = value; }
  getClientRects() { return this.hidden ? [] : [1]; }
  addEventListener(name, listener) { this.listeners[name] = listener; }
  emit(name, payload) { this.listeners[name]({ isTrusted: true, preventDefault() {}, ...payload }); }
}

function open(seed, move = false, search = "") {
  const controls = {};
  const get = id => {
    assert(page.includes('id="' + id + '"'));
    return controls[id] ??= new Control();
  };
  const form = get("form"), field = get("query");
  form.hidden = true;
  const frames = [], timers = [], window = {};
  const document = { getElementById: get, body: new Control() };
  let now = 0;
  script.runInNewContext({
    window, document, location: { search },
    sessionStorage: { getItem: key => key === "fixtureSeed" ? String(seed) : Number(move).toString() },
    performance: { now: () => now },
    setTimeout(fn, delay) { timers.push(() => { now += delay; fn(); }); },
    requestAnimationFrame(fn) { frames.push(fn); }
  });
  const events = () => window.fixtureEvents();
  const last = () => events().at(-1).event;
  const wait = () => timers.shift()();
  const paint = () => frames.shift()();
  assert(form.hidden);
  wait();
  function click() {
    field.emit("pointermove");
    field.emit("pointerdown", { button: 0 });
    field.emit("focus");
    field.emit("click");
  }
  function type(data) {
    field.selectionStart = 0;
    field.selectionEnd = field.value.length;
    field.emit("keydown", { key: "Unidentified" });
    field.emit("beforeinput", { inputType: "insertText", data });
    field.value = data;
    field.emit("input");
  }
  function submit() {
    field.emit("keydown", { key: "Enter" });
    form.emit("submit");
  }
  return { click, type, submit, wait, paint, last, events, document, get, field };
}

const latest = "running shoes under $100";
for (const seed of [7, 8]) {
  let t = open(seed);
  assert.equal(t.last(), "ready");
  t.click();
  t.type("shoes");
  t.type(latest);
  t.submit();
  t.wait();
  t.paint();
  assert.equal(t.last(), "submit");
  t.paint();
  assert.equal(t.last(), "render");
  assert.equal(t.document.title, "Results for " + latest);
  assert.equal(t.get("heading").textContent, t.document.title);
  assert.equal(t.events().filter(e => e.event === "submit").length, 1);
  assert(!JSON.stringify(t.events()).includes("shoes"));
  t.events().pop();
  assert.equal(t.last(), "render");

  t = open(seed);
  t.click();
  t.type("shoes");
  t.submit();
  t.type(latest);
  t.submit();
  t.wait(); // late response to the first submission
  t.wait();
  t.paint();
  t.paint();
  assert.equal(t.events().filter(e => e.event === "render").length, 1);
  assert.equal(t.events().at(-1).ordinal, 2);

  assert.equal(open(seed, false, "?q=shoes").last(), "invalid");
  t = open(seed, true);
  t.click();
  assert.equal(t.last(), "invalid");
  for (const attempt of [
    t => t.field.emit("paste"),
    t => t.field.emit("keydown", { key: "a", isTrusted: false }),
    t => { t.field.value = latest; t.submit(); },
    t => { t.type(latest); t.submit(); t.submit(); },
    t => { t.type(latest); t.submit(); t.wait(); t.get("card").hidden = true; t.paint(); t.paint(); }
  ]) {
    t = open(seed);
    t.click();
    attempt(t);
    assert.equal(t.last(), "invalid");
  }
}
console.log("Static store listeners passed on a synthetic DOM, seeds 7 and 8");
