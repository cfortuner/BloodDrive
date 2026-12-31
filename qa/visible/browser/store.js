// Standalone static target. Observe only this document, never the browser chrome.
// Keep user text out of receipts. No external assets, submissions, persistent logs or checkout.
(() => {
  "use strict";
  const byId = id => document.getElementById(id);
  const field = byId("query"), form = byId("form"), controls = byId("controls");
  const title = byId("heading"), card = byId("card"), item = byId("item");
  const status = byId("status");
  let seed = Math.floor(Math.random() * 2 ** 32), move = false;
  try {
    const saved = sessionStorage.getItem("fixtureSeed");
    if (/^\d{1,10}$/.test(saved) && Number(saved) < 2 ** 32) seed = Number(saved);
    move = sessionStorage.getItem("fixtureMove") === "1";
  } catch { /* Use an ephemeral seed if storage is disabled. */ }
  const brand = seed % 2 ? "North" : "Outlet";
  byId("seed").textContent = "Trial " + seed;
  byId("brand").textContent = document.title = brand + " Footwear";
  document.body.classList.toggle("outlet", !(seed % 2));
  controls.classList.toggle("flip", !(seed % 2));
  controls.style.marginTop = (seed % 36) + "px";
  field.placeholder = seed & 4 ? "Find products" : "Search catalog";
  field.setAttribute("aria-label", field.placeholder);

  const events = [];
  let failed = false, over = false, down = false, focused = false, clicked = false;
  let typed = "", key = "", next = null, ordinal = 0, revision = 0;
  let lastSubmission = "";
  // Consumers get a copy with run-local numbers, never the writable event array.
  Object.defineProperty(window, "fixtureEvents", {
    value: () => events.map(row => ({ ...row }))
  });
  function record(event, result = 0) {
    if (failed) return;
    if (events.length >= 511) event = "invalid";
    events.push({ seed, ms: Math.floor(performance.now()), event, ordinal, result });
    if (event === "invalid") {
      failed = true;
      field.disabled = true;
      status.textContent = "Trial invalid";
    }
  }
  const reject = () => record("invalid");
  record("entry");
  if (location.search || location.hash || field.value) reject();
  setTimeout(() => {
    if (failed) return;
    if (field.value) return reject();
    form.hidden = false;
    status.textContent = "Catalog ready";
    record("ready");
  }, 400 + seed % 8 * 100);

  byId("orders").addEventListener("click", reject);
  for (const name of ["paste", "drop", "cut"]) {
    field.addEventListener(name, event => { event.preventDefault(); reject(); });
  }
  field.addEventListener("pointermove", event => {
    if (!event.isTrusted || form.hidden || over) return;
    over = true;
    record("pointer");
    if (move) {
      over = move = false;
      controls.classList.toggle("flip");
      record("relocate");
    }
  });
  field.addEventListener("pointerleave", () => { over = false; });
  field.addEventListener("pointerdown", event => {
    if (!over || !event.isTrusted || event.button !== 0) return reject();
    down = true;
    clicked = false;
    record("pointerdown");
  });
  field.addEventListener("focus", () => {
    if (!down || field.value !== typed) return reject();
    focused = true;
    record("focus");
  });
  field.addEventListener("blur", () => { down = focused = clicked = false; key = ""; });
  field.addEventListener("click", event => {
    if (!event.isTrusted || !down || !focused) return reject();
    clicked = true;
    down = false;
    record("click");
  });
  field.addEventListener("keydown", event => {
    if (!clicked || !event.isTrusted || field.value !== typed || next !== null) return reject();
    key = event.key;
    record("key");
  });
  field.addEventListener("keyup", () => { key = ""; });
  field.addEventListener("beforeinput", event => {
    if (!clicked || !event.isTrusted || !key || field.value !== typed || next !== null) return reject();
    const start = field.selectionStart, end = field.selectionEnd;
    const clear = event.inputType === "deleteContentBackward" && key === "Backspace" && start === 0 && end === typed.length;
    const append = event.inputType === "insertText" && event.data &&
      (event.data === key || key === "Unidentified") && end === typed.length &&
      (start === end || start === 0);
    if (!clear && !append) return reject();
    next = clear ? "" : typed.slice(0, start) + event.data;
  });
  field.addEventListener("input", event => {
    if (!event.isTrusted || next === null || next !== field.value) return reject();
    typed = next;
    next = null;
    key = "";
    revision++;
    title.textContent = "";
    card.hidden = true;
    document.title = brand + " Footwear";
    record("input");
  });
  form.addEventListener("submit", event => {
    event.preventDefault();
    if (!event.isTrusted || !clicked || key !== "Enter" || !typed || next !== null ||
        field.value !== typed || lastSubmission === typed || ordinal >= 2) return reject();
    key = "";
    lastSubmission = typed;
    ordinal++;
    record("submit");
    const token = revision, query = typed, result = 100 + seed % 100 * 2 + ordinal;
    status.textContent = "Looking up products…";
    setTimeout(() => {
      if (failed || token !== revision) return;
      if (field.value !== query) return reject();
      const heading = "Results for " + query;
      const product = brand + " Runner  ·  Item " + result;
      title.textContent = document.title = heading;
      item.textContent = product;
      card.hidden = false;
      status.textContent = "1 sample product";
      // Keep a separate receipt after a paint opportunity. Never infer hardware
      // delivery or actual screen visibility from DOM state alone.
      requestAnimationFrame(() => requestAnimationFrame(() => {
        if (token !== revision || failed) return;
        if (document.hidden || !card.getClientRects().length || !title.getClientRects().length ||
            !field.getClientRects().length || field.value !== query ||
            title.textContent !== heading || document.title !== heading ||
            item.textContent !== product) return reject();
        record("render", result);
      }));
    }, 180 + seed % 7 * 80);
  });
})();
