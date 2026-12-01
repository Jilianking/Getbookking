/* Resources hub + guides: pill bar, search, iPhone/Web switch, demo playback. */
(function () {
  var root = document.querySelector(".rs");
  if (!root) return;
  var reduce = false;
  try { reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches; } catch (e) {}
  var KEY = "gb-resources-platform";

  /* ---------- Pill glow ---------- */
  var pills = root.querySelector(".rs-pills");
  var glow = pills && pills.querySelector(".rs-pill-glow");
  function moveGlow() {
    if (!pills || !glow) return;
    var on = pills.querySelector(".rs-pill.is-on");
    if (!on) { glow.style.opacity = "0"; return; }
    glow.style.opacity = "1";
    glow.style.width = on.offsetWidth + "px";
    glow.style.transform = "translateX(" + on.offsetLeft + "px)";
    var l = on.offsetLeft - pills.scrollLeft;
    if (l < 0 || l + on.offsetWidth > pills.clientWidth) {
      pills.scrollTo({ left: on.offsetLeft - 24, behavior: reduce ? "auto" : "smooth" });
    }
  }
  function setPill(el) {
    if (!pills) return;
    pills.querySelectorAll(".rs-pill").forEach(function (p) {
      p.classList.toggle("is-on", p === el);
      if (p.tagName === "BUTTON") p.setAttribute("aria-pressed", p === el ? "true" : "false");
    });
    moveGlow();
  }
  window.addEventListener("resize", moveGlow);
  // Place the highlight without animating on first load; animate only on later changes.
  if (glow) {
    glow.style.transition = "none";
    requestAnimationFrame(function () { requestAnimationFrame(function () { glow.style.transition = ""; }); });
  }

  /* ---------- Hub: filter + search ---------- */
  var cards = Array.prototype.slice.call(root.querySelectorAll("[data-card]"));
  var search = root.querySelector("#rsSearch");
  var empty = root.querySelector(".rs-empty");
  var cat = "all";
  function filterCards() {
    var q = search ? search.value.trim().toLowerCase() : "";
    var shown = 0;
    cards.forEach(function (c) {
      var okCat = cat === "all" || (c.getAttribute("data-card") || "").split(" ").indexOf(cat) !== -1;
      var okText = !q || c.textContent.toLowerCase().indexOf(q) !== -1 || (c.getAttribute("data-keywords") || "").indexOf(q) !== -1;
      var ok = okCat && okText;
      c.hidden = !ok;
      if (ok) shown++;
    });
    if (empty) empty.classList.toggle("is-on", shown === 0);
  }
  if (cards.length && pills) {
    pills.addEventListener("click", function (e) {
      var b = e.target.closest(".rs-pill[data-cat]");
      if (!b) return;
      cat = b.getAttribute("data-cat");
      setPill(b);
      filterCards();
    });
  }
  if (search) search.addEventListener("input", filterCards);

  /* ---------- Guide: scrollspy ---------- */
  var sections = Array.prototype.slice.call(root.querySelectorAll(".rs-step[id]"));
  if (sections.length && pills) {
    var links = {};
    pills.querySelectorAll('a.rs-pill[href^="#"]').forEach(function (a) { links[a.getAttribute("href").slice(1)] = a; });
    var spy = function () {
      var y = window.innerHeight * 0.35;
      var current = null;
      sections.forEach(function (s) { if (s.getBoundingClientRect().top <= y) current = s; });
      var a = current && links[current.id];
      if (a && !a.classList.contains("is-on")) setPill(a);
      if (!current) setPill(null);
    };
    window.addEventListener("scroll", spy, { passive: true });
    spy();
  }
  moveGlow();

  /* ---------- Platform switch ---------- */
  var platform = root.getAttribute("data-platform") || "ios";
  try { platform = localStorage.getItem(KEY) || platform; } catch (e) {}
  if (/[?&]platform=web/.test(location.search)) platform = "web";
  if (/[?&]platform=ios/.test(location.search)) platform = "ios";

  function applyPlatform(p, remember) {
    platform = p === "web" ? "web" : "ios";
    root.setAttribute("data-platform", platform);
    root.querySelectorAll(".rs-switch button").forEach(function (b) {
      b.setAttribute("aria-pressed", b.getAttribute("data-platform") === platform ? "true" : "false");
    });
    root.querySelectorAll(".rs-step-body").forEach(function (b) { b.classList.toggle("is-web", platform === "web"); });
    if (remember) { try { localStorage.setItem(KEY, platform); } catch (e) {} }
    refreshDemos();
  }
  root.querySelectorAll(".rs-switch").forEach(function (sw) {
    sw.addEventListener("click", function (e) {
      var b = e.target.closest("button[data-platform]");
      if (b) applyPlatform(b.getAttribute("data-platform"), true);
    });
  });

  /* ---------- Demos (video clips + live mock frames) ---------- */
  var demos = Array.prototype.slice.call(root.querySelectorAll("[data-demo]"));
  var visible = new Set();

  function isActive(el) {
    var only = el.closest("[data-only]");
    return !only || only.getAttribute("data-only") === platform;
  }

  function fitFrame(frame) {
    var box = frame.parentElement;
    var w = parseFloat(frame.getAttribute("width")) || frame.offsetWidth;
    if (box && w) frame.style.transform = "scale(" + box.clientWidth / w + ")";
  }

  function zoomFor(video) {
    var phone = video.closest(".rs-phone");
    var spec = video.getAttribute("data-zoom");
    if (!phone || !spec || reduce) return;
    var list;
    try { list = JSON.parse(spec); } catch (e) { return; }
    var t = video.currentTime, s = 1, ox = 50, oy = 50;
    list.forEach(function (z) { if (t >= z[0] && t < z[1]) { s = z[2]; ox = z[3]; oy = z[4]; } });
    var key = s + "|" + ox + "|" + oy;
    if (phone.dataset.zoomKey === key) return;
    phone.dataset.zoomKey = key;
    if (s !== 1) phone.style.transformOrigin = ox + "% " + oy + "%";
    phone.style.transform = s === 1 ? "" : "scale(" + s + ")";
  }

  function tick() {
    demos.forEach(function (d) {
      var v = d.querySelector("video");
      if (v && !v.paused) zoomFor(v);
    });
    requestAnimationFrame(tick);
  }
  requestAnimationFrame(tick);

  function play(d) {
    var v = d.querySelector("video");
    var f = d.querySelector("iframe");
    if (v) {
      if (!v.src && v.dataset.src) { v.src = v.dataset.src; }
      if (reduce) { v.controls = true; return; }
      var pr = v.play();
      if (pr && pr.catch) pr.catch(function () { v.controls = true; });
    }
    if (f) {
      if (!f.src && f.dataset.src) {
        f.addEventListener("load", function () { post(f, "play"); }, { once: true });
        f.src = f.dataset.src;
      } else {
        post(f, "play");
      }
      fitFrame(f);
    }
  }
  function pause(d) {
    var v = d.querySelector("video");
    var f = d.querySelector("iframe");
    if (v && !v.paused) v.pause();
    if (f && f.src) post(f, "pause");
  }
  function post(f, cmd) {
    try { f.contentWindow.postMessage({ gbDemo: cmd }, location.origin); } catch (e) {}
  }
  function refreshDemos() {
    demos.forEach(function (d) {
      if (visible.has(d) && isActive(d)) play(d); else pause(d);
    });
  }

  if ("IntersectionObserver" in window) {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (en) {
        if (en.isIntersecting) visible.add(en.target); else visible.delete(en.target);
      });
      refreshDemos();
    }, { threshold: 0.35 });
    demos.forEach(function (d) { io.observe(d); });
  } else {
    demos.forEach(function (d) { visible.add(d); });
  }

  root.addEventListener("click", function (e) {
    var b = e.target.closest(".rs-replay");
    if (!b) return;
    var d = b.closest("[data-demo]");
    var v = d && d.querySelector("video");
    var f = d && d.querySelector("iframe");
    if (v) { v.currentTime = 0; v.play().catch(function () {}); }
    if (f) { post(f, "pause"); post(f, "play"); }
  });

  if ("ResizeObserver" in window) {
    var ro = new ResizeObserver(function () { root.querySelectorAll("[data-demo] iframe").forEach(fitFrame); });
    demos.forEach(function (d) { ro.observe(d); });
  }

  /* ---------- More how-tos: one open at a time; open from a #link ---------- */
  root.querySelectorAll(".rs-ht-list").forEach(function (list) {
    list.addEventListener("toggle", function (e) {
      var d = e.target;
      if (!d.open) return;
      list.querySelectorAll(".rs-ht-item[open]").forEach(function (o) { if (o !== d) o.open = false; });
    }, true);
  });
  function openFromHash(smooth) {
    var id = decodeURIComponent(location.hash.slice(1));
    var d = id && document.getElementById(id);
    if (d && d.classList.contains("rs-ht-item")) {
      d.open = true;
      var r = d.closest(".rs-reveal");
      if (r) r.classList.add("is-in");
      setTimeout(function () { d.scrollIntoView({ block: "start", behavior: smooth && !reduce ? "smooth" : "auto" }); }, smooth ? 0 : 120);
    }
  }
  window.addEventListener("hashchange", function () { openFromHash(true); });
  openFromHash(false);

  /* ---------- Reveal on scroll ---------- */
  var reveals = root.querySelectorAll(".rs-reveal");
  if ("IntersectionObserver" in window && !reduce) {
    var rio = new IntersectionObserver(function (entries) {
      entries.forEach(function (en) { if (en.isIntersecting) { en.target.classList.add("is-in"); rio.unobserve(en.target); } });
    }, { threshold: 0.12 });
    reveals.forEach(function (r) { rio.observe(r); });
  } else {
    reveals.forEach(function (r) { r.classList.add("is-in"); });
  }

  applyPlatform(platform, false);
})();
