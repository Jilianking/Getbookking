/*
 * Resources demo player — runs inside each demo frame (/resources/demos/*.html).
 *
 * A demo calls GBDemo.scene({ reset, steps, hold }) where steps is a list of
 * [delayMs, fn(instant)]. The parent page sends {gbDemo:"play"} / {gbDemo:"pause"}
 * when the demo scrolls in or out of view. Opened on its own, a demo just plays.
 * With Reduce Motion on, it jumps straight to the finished screen and stays there.
 */
(function () {
  var reduce = false;
  try { reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches; } catch (e) {}
  var embedded = window.parent !== window;
  var timers = [];
  var scene = null;
  var playing = false;
  var pointer = null;
  var isWeb = document.body.classList.contains("gbw");

  /* ---------- Icons (SF Symbol look-alikes for the iPhone demos) ---------- */
  var ICONS = {
    menu: '<path d="M4 7h16M4 12h16M4 17h16" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>',
    ellipsis: '<circle cx="5.5" cy="12" r="1.9" fill="currentColor"/><circle cx="12" cy="12" r="1.9" fill="currentColor"/><circle cx="18.5" cy="12" r="1.9" fill="currentColor"/>',
    search: '<circle cx="10.5" cy="10.5" r="6.2" stroke="currentColor" stroke-width="2" fill="none"/><path d="M15.2 15.2 20 20" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>',
    compose: '<path d="M11 4.5H6.5a2 2 0 0 0-2 2v11a2 2 0 0 0 2 2h11a2 2 0 0 0 2-2V13" stroke="currentColor" stroke-width="1.9" fill="none" stroke-linecap="round"/><path d="M17.6 3.9a1.6 1.6 0 0 1 2.3 2.3l-7.7 7.7-3.1.8.8-3.1z" stroke="currentColor" stroke-width="1.9" fill="none" stroke-linejoin="round"/>',
    "chev-left": '<path d="M15 4.5 7.5 12 15 19.5" stroke="currentColor" stroke-width="2.4" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
    "chev-right": '<path d="M9 5l7 7-7 7" stroke="currentColor" stroke-width="2.4" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
    "chev-down": '<path d="M5 9l7 7 7-7" stroke="currentColor" stroke-width="2.4" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
    "chev-up": '<path d="M5 15l7-7 7 7" stroke="currentColor" stroke-width="2.4" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
    info: '<circle cx="12" cy="12" r="9" stroke="currentColor" stroke-width="1.8" fill="none"/><path d="M12 11v6" stroke="currentColor" stroke-width="2" stroke-linecap="round"/><circle cx="12" cy="7.6" r="1.25" fill="currentColor"/>',
    plus: '<path d="M12 5v14M5 12h14" stroke="currentColor" stroke-width="2.3" stroke-linecap="round"/>',
    xmark: '<path d="M6.5 6.5l11 11M17.5 6.5l-11 11" stroke="currentColor" stroke-width="2.3" stroke-linecap="round"/>',
    paperplane: '<path d="M21 3 3.6 10.2c-.8.3-.8 1.5.1 1.8l6.3 2 2 6.3c.3.9 1.5.9 1.8.1z" fill="currentColor"/><path d="M10 14l5-5" stroke="#fff" stroke-width="1.4" stroke-linecap="round" opacity=".55"/>',
    card: '<rect x="2.5" y="5" width="19" height="14" rx="2.6" fill="currentColor"/><rect x="2.5" y="8.4" width="19" height="2.6" fill="#000" opacity=".28"/><rect x="5" y="14.2" width="5" height="1.8" rx=".9" fill="#fff" opacity=".7"/>',
    deposit: '<circle cx="12" cy="12" r="10" fill="currentColor"/><path d="M12 6.8v9M8.3 12.6 12 16.3l3.7-3.7" stroke="#fff" stroke-width="2.1" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
    photo: '<rect x="2.5" y="4.5" width="19" height="15" rx="3" fill="currentColor"/><circle cx="8.3" cy="9.6" r="1.8" fill="#fff"/><path d="M4 18l5-5.2 3.2 3.2 2.6-2.6L20 18.5" fill="#fff" opacity=".9"/>',
    calendar: '<rect x="3.5" y="5" width="17" height="15" rx="2.6" stroke="currentColor" stroke-width="1.9" fill="none"/><path d="M3.5 9.6h17M8 3v4M16 3v4" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"/>',
    link: '<path d="M10 14a4 4 0 0 0 5.7 0l2.6-2.6a4 4 0 0 0-5.7-5.7L11.5 6.8" stroke="currentColor" stroke-width="2.1" fill="none" stroke-linecap="round"/><path d="M14 10a4 4 0 0 0-5.7 0l-2.6 2.6a4 4 0 0 0 5.7 5.7l1.1-1.1" stroke="currentColor" stroke-width="2.1" fill="none" stroke-linecap="round"/>',
    bolt: '<path d="M13.5 2.5 4.8 13.6h6.1l-1.4 7.9 8.7-11.1h-6.1z" fill="currentColor"/>',
    wave: '<path d="M7 8.2a5.3 5.3 0 0 1 0 7.6M10.6 5.6a9 9 0 0 1 0 12.8M14.2 3a12.7 12.7 0 0 1 0 18" stroke="currentColor" stroke-width="2" fill="none" stroke-linecap="round"/>',
    contactless: '<circle cx="12" cy="12" r="10.5" fill="currentColor"/><path d="M8.6 9.2a4 4 0 0 1 0 5.6M11.2 7.4a6.6 6.6 0 0 1 0 9.2M13.8 5.6a9.2 9.2 0 0 1 0 12.8" stroke="#000" stroke-width="1.6" fill="none" stroke-linecap="round"/>',
    gear: '<path d="M12 8.6a3.4 3.4 0 1 0 0 6.8 3.4 3.4 0 0 0 0-6.8z" stroke="currentColor" stroke-width="1.8" fill="none"/><path d="M19.4 13.5a7.6 7.6 0 0 0 0-3l2-1.5-2-3.4-2.3.9a7.6 7.6 0 0 0-2.6-1.5L14 2.5h-4l-.5 2.5a7.6 7.6 0 0 0-2.6 1.5l-2.3-.9-2 3.4 2 1.5a7.6 7.6 0 0 0 0 3l-2 1.5 2 3.4 2.3-.9a7.6 7.6 0 0 0 2.6 1.5l.5 2.5h4l.5-2.5a7.6 7.6 0 0 0 2.6-1.5l2.3.9 2-3.4z" stroke="currentColor" stroke-width="1.6" fill="none" stroke-linejoin="round"/>',
    bank: '<path d="M12 2.6 2.8 7.4v1.8h18.4V7.4z" fill="currentColor"/><path d="M5 10.6h2.4v6.6H5zM10.8 10.6h2.4v6.6h-2.4zM16.6 10.6H19v6.6h-2.4z" fill="currentColor"/><rect x="2.6" y="18.4" width="18.8" height="2.6" rx=".6" fill="currentColor"/>',
    "check-circle": '<circle cx="12" cy="12" r="10" fill="currentColor"/><path d="M7.4 12.3l3.1 3.1 6.1-6.4" stroke="#fff" stroke-width="2.2" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
    refresh: '<path d="M19.5 12a7.5 7.5 0 1 1-2.2-5.3" stroke="currentColor" stroke-width="2.1" fill="none" stroke-linecap="round"/><path d="M19.6 3.8v4.6H15" stroke="currentColor" stroke-width="2.1" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
    signal: '<rect x="1" y="14" width="3.6" height="6" rx="1" fill="currentColor"/><rect x="6.6" y="10.5" width="3.6" height="9.5" rx="1" fill="currentColor"/><rect x="12.2" y="7" width="3.6" height="13" rx="1" fill="currentColor"/><rect x="17.8" y="3.5" width="3.6" height="16.5" rx="1" fill="currentColor"/>',
    wifi: '<path d="M12 19.6 9.3 16.6a3.8 3.8 0 0 1 5.4 0z" fill="currentColor"/><path d="M5.6 12.6a9 9 0 0 1 12.8 0l-2 2.2a6.1 6.1 0 0 0-8.8 0z" fill="currentColor"/><path d="M1.8 8.6a14.4 14.4 0 0 1 20.4 0l-2 2.1a11.5 11.5 0 0 0-16.4 0z" fill="currentColor"/>',
    person: '<circle cx="12" cy="8" r="4" fill="currentColor"/><path d="M4 20a8 8 0 0 1 16 0z" fill="currentColor"/>',
    lock: '<rect x="5" y="10.5" width="14" height="10" rx="2.4" fill="currentColor"/><path d="M8.2 10.5V8a3.8 3.8 0 0 1 7.6 0v2.5" stroke="currentColor" stroke-width="2" fill="none"/>'
  };

  function injectSprite() {
    var defs = Object.keys(ICONS).map(function (k) {
      return '<symbol id="i-' + k + '" viewBox="0 0 24 24">' + ICONS[k] + "</symbol>";
    }).join("");
    var holder = document.createElement("div");
    holder.setAttribute("aria-hidden", "true");
    holder.style.cssText = "position:absolute;width:0;height:0;overflow:hidden";
    holder.innerHTML = '<svg xmlns="http://www.w3.org/2000/svg">' + defs + "</svg>";
    document.body.insertBefore(holder, document.body.firstChild);
  }

  /* ---------- Timeline ---------- */
  function later(ms, fn) {
    var t = setTimeout(fn, ms);
    timers.push(t);
    return t;
  }

  function clearTimers() {
    timers.forEach(clearTimeout);
    timers = [];
  }

  function hidePointer() {
    if (pointer) pointer.className = "gbd-pointer";
  }

  function play() {
    if (!scene) return;
    clearTimers();
    playing = true;
    hidePointer();
    scene.reset();
    var t = 0;
    scene.steps.forEach(function (s) {
      t += s[0];
      later(t, function () { s[1](false); });
    });
    later(t + (scene.hold || 2800), play);
  }

  function pause() {
    playing = false;
    clearTimers();
  }

  function still() {
    if (!scene) return;
    clearTimers();
    playing = false;
    scene.reset();
    scene.steps.forEach(function (s) { s[1](true); });
    hidePointer();
  }

  /* ---------- Helpers a demo can use ---------- */
  function $(sel) { return typeof sel === "string" ? document.querySelector(sel) : sel; }

  /** Types text into an element (value for inputs, text for others). */
  function type(sel, text, instant, speed) {
    var el = $(sel);
    if (!el) return 0;
    var isField = "value" in el && el.tagName !== "BUTTON";
    var setText = function (v) {
      if (isField) el.value = v; else el.textContent = v;
      el.classList.toggle("is-filled", v.length > 0);
    };
    if (instant || reduce) { setText(text); return 0; }
    var ms = speed || 55;
    for (var i = 1; i <= text.length; i++) {
      (function (n) { later(n * ms, function () { setText(text.slice(0, n)); }); })(i);
    }
    return text.length * ms;
  }

  function ensurePointer() {
    if (pointer) return pointer;
    pointer = document.createElement("div");
    pointer.className = "gbd-pointer";
    pointer.setAttribute("aria-hidden", "true");
    if (isWeb) {
      pointer.innerHTML = '<svg width="22" height="26" viewBox="0 0 22 26"><path d="M2 2v19.5l5.2-4.8 3.4 7.6 3.4-1.5-3.3-7.4H18z" fill="#111" stroke="#fff" stroke-width="1.6" stroke-linejoin="round"/></svg>';
    }
    document.body.appendChild(pointer);
    return pointer;
  }

  /** Shows a tap (iPhone) or moves the cursor and clicks (web) on an element. */
  function tap(sel, instant) {
    var el = $(sel);
    if (!el || instant || reduce) return;
    var p = ensurePointer();
    var r = el.getBoundingClientRect();
    var x = r.left + r.width / 2;
    var y = r.top + r.height / 2;
    if (isWeb) {
      p.style.transform = "translate(" + x + "px," + y + "px)";
      p.className = "gbd-pointer is-on";
      later(620, function () {
        p.className = "gbd-pointer is-on is-click";
        el.classList.add("gbd-pressed");
      });
      later(860, function () {
        p.className = "gbd-pointer is-on";
        el.classList.remove("gbd-pressed");
      });
    } else {
      p.style.transform = "translate(" + x + "px," + y + "px)";
      p.className = "gbd-pointer";
      void p.offsetWidth;
      p.className = "gbd-pointer is-tap";
      el.classList.add("gbd-pressed");
      later(260, function () { el.classList.remove("gbd-pressed"); });
      later(520, function () { p.className = "gbd-pointer"; });
    }
  }

  /** Toggles a class, adding an entrance animation class unless instant. */
  function show(sel, instant) {
    var el = $(sel);
    if (!el) return;
    el.classList.remove("gbd-hidden");
    if (!instant && !reduce) {
      el.classList.remove("gbd-in");
      void el.offsetWidth;
      el.classList.add("gbd-in");
    }
  }

  function hide(sel) {
    var el = $(sel);
    if (el) { el.classList.add("gbd-hidden"); el.classList.remove("gbd-in"); }
  }

  /** Counts a money figure up from one value to another. */
  function countMoney(sel, from, to, instant) {
    var el = $(sel);
    if (!el) return;
    var fmt = function (v) {
      return "$" + v.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    };
    if (instant || reduce) { el.textContent = fmt(to); return; }
    var steps = 18;
    for (var i = 1; i <= steps; i++) {
      (function (n) {
        later(n * 32, function () { el.textContent = fmt(from + (to - from) * (n / steps)); });
      })(i);
    }
  }

  /** Scrolls a container to the bottom (instantly when asked). */
  function toBottom(sel, instant) {
    var el = $(sel);
    if (!el) return;
    if (instant || reduce || !el.scrollTo) { el.scrollTop = el.scrollHeight; return; }
    el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
  }

  window.GBDemo = {
    reduce: reduce,
    later: later,
    type: type,
    tap: tap,
    show: show,
    hide: hide,
    countMoney: countMoney,
    toBottom: toBottom,
    scene: function (def) {
      scene = def;
      if (reduce) { still(); return; }
      if (!embedded) { play(); return; }
      scene.reset();
    }
  };

  window.addEventListener("message", function (e) {
    if (e.origin !== window.location.origin) return;
    var cmd = e.data && e.data.gbDemo;
    if (!cmd) return;
    if (reduce) { still(); return; }
    if (cmd === "play" && !playing) play();
    else if (cmd === "pause") pause();
  });

  injectSprite();
})();
