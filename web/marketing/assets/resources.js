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

/* ---------- Docs sidebar: expand guides, search, current section, phone drawer ---------- */
(function () {
  var side = document.getElementById("rsSide");
  if (!side) return;
  var root = side.closest(".rs");
  var scrim = root.querySelector(".rs-side-scrim");
  var openBtns = Array.prototype.slice.call(root.querySelectorAll(".rs-side-open"));
  var reduce = false;
  try { reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches; } catch (e) {}

  function setOpen(guide, open) {
    guide.classList.toggle("is-open", open);
    var t = guide.querySelector(".rs-side-tog");
    if (t) t.setAttribute("aria-expanded", open ? "true" : "false");
  }
  side.addEventListener("click", function (e) {
    var tog = e.target.closest(".rs-side-tog");
    if (tog) { var g = tog.closest(".rs-side-guide"); setOpen(g, !g.classList.contains("is-open")); return; }
    if (e.target.closest(".rs-side-close")) { drawer(false); return; }
    if (e.target.closest("a")) drawer(false);
  });

  /* Search: show guides and sections whose names match. */
  var search = document.getElementById("rsSideSearch");
  var guides = Array.prototype.slice.call(side.querySelectorAll(".rs-side-guide"));
  var empty = side.querySelector(".rs-side-empty");
  var wasOpen = guides.map(function (g) { return g.classList.contains("is-open"); });
  if (search) search.addEventListener("input", function () {
    var q = search.value.trim().toLowerCase();
    side.classList.toggle("is-searching", !!q);
    var shown = 0;
    guides.forEach(function (g, i) {
      var name = (g.querySelector(".rs-side-link").textContent || "").toLowerCase();
      var nameHit = !q || name.indexOf(q) !== -1;
      var anySec = false;
      g.querySelectorAll(".rs-side-secs li").forEach(function (li) {
        var hit = !q || nameHit || li.textContent.toLowerCase().indexOf(q) !== -1;
        li.hidden = !hit;
        if (hit && q && !nameHit) anySec = true;
      });
      var show = nameHit || anySec;
      g.hidden = !show;
      if (show) shown++;
      setOpen(g, q ? anySec || (nameHit && wasOpen[i]) : wasOpen[i]);
    });
    if (empty) empty.classList.toggle("is-on", shown === 0);
  });

  /* Current section: highlight it in the sidebar and in the phone menu button. */
  var cur = side.querySelector(".rs-side-guide.is-cur");
  var guideName = cur ? cur.querySelector(".rs-side-link span").textContent : "All guides";
  var links = {};
  side.querySelectorAll("a[data-sec]").forEach(function (a) { links[a.getAttribute("data-sec")] = a; });
  var sections = Array.prototype.slice.call(root.querySelectorAll(".rs-step[id]")).filter(function (s) { return links[s.id]; });
  var onId = null;
  function label(text) { openBtns.forEach(function (b) { var t = b.querySelector(".rs-side-open-t"); if (t) t.textContent = text; }); }
  function spy() {
    var y = window.innerHeight * 0.35, current = null;
    sections.forEach(function (s) { if (s.getBoundingClientRect().top <= y) current = s; });
    var id = current ? current.id : null;
    if (id === onId) return;
    onId = id;
    Object.keys(links).forEach(function (k) { links[k].classList.toggle("is-on", k === id); });
    label(id ? guideName + " › " + links[id].textContent : guideName);
    var a = id && links[id];
    if (a && side.scrollHeight > side.clientHeight && !side.classList.contains("is-searching")) {
      var r = a.getBoundingClientRect(), sr = side.getBoundingClientRect();
      if (r.top < sr.top + 60 || r.bottom > sr.bottom - 40) side.scrollTo({ top: side.scrollTop + r.top - sr.top - sr.height / 3, behavior: reduce ? "auto" : "smooth" });
    }
  }
  if (sections.length) { window.addEventListener("scroll", spy, { passive: true }); spy(); } else { label(guideName); }

  /* Phone: the sidebar opens as a drawer. */
  function drawer(open) {
    if (!side.classList.contains("is-open") && !open) return;
    side.classList.toggle("is-open", open);
    if (scrim) scrim.hidden = !open;
    openBtns.forEach(function (b) { b.setAttribute("aria-expanded", open ? "true" : "false"); });
    document.documentElement.style.overflow = open ? "hidden" : "";
    if (open) { var f = side.querySelector("a[aria-current], .rs-side-link"); if (f) f.focus({ preventScroll: true }); }
  }
  openBtns.forEach(function (b) { b.addEventListener("click", function () { drawer(true); }); });
  if (scrim) scrim.addEventListener("click", function () { drawer(false); });
  document.addEventListener("keydown", function (e) { if (e.key === "Escape") drawer(false); });
  window.addEventListener("resize", function () { if (window.innerWidth >= 1100) drawer(false); });
})();

/* ---------- Insights guide: animated sample numbers and chart ---------- */
(function () {
  var demo = document.querySelector("[data-ins-demo]");
  if (!demo) return;
  var reduce = false;
  try { reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches; } catch (e) {}
  // Sample data only (labeled "Sample numbers" on the page).
  var D = {
    d30: { t: [["Revenue", 7920, "$", 9], ["Visits", 99, "", 6], ["Avg ticket", 80, "$", 2], ["No-shows", 5, "%", 1, 1], ["Booked time", 64, "%", -2, 1], ["Returning", 58, "%", 2, 1], ["Upcoming \u00b7 7 days", 1520, "$", 0]],
      x: ["Week 1", "Week 2", "Week 3", "Week 4"], v: [1840, 2010, 1950, 2120], c: [1700, 1880, 1990, 1690] },
    d90: { t: [["Revenue", 22860, "$", 7], ["Visits", 286, "", 5], ["Avg ticket", 80, "$", 1], ["No-shows", 4, "%", -1, 1], ["Booked time", 65, "%", 3, 1], ["Returning", 59, "%", 4, 1], ["Upcoming \u00b7 7 days", 1520, "$", 0]],
      x: ["Month 1", "Month 2", "Month 3"], v: [7400, 7540, 7920], c: [6900, 7100, 7300] },
    d365: { t: [["Revenue", 88400, "$", 14], ["Visits", 1104, "", 11], ["Avg ticket", 80, "$", 3], ["No-shows", 5, "%", -1, 1], ["Booked time", 66, "%", 4, 1], ["Returning", 60, "%", 5, 1], ["Upcoming \u00b7 7 days", 1520, "$", 0]],
      x: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], v: [6200, 6500, 7100, 7300, 7600, 7200, 7800, 7900, 7400, 7700, 8100, 7900], c: [5400, 5600, 6300, 6400, 6900, 6600, 6900, 7100, 6800, 7000, 7300, 6900] }
  };
  var tiles = demo.querySelector(".rs-ins-tiles"), chart = demo.querySelector(".rs-ins-chart");
  function fmt(n, u) { var s = Math.round(n).toLocaleString("en-US"); return u === "$" ? "$" + s : u === "%" ? s + "%" : s; }
  function count(el, to, u) {
    if (reduce) { el.textContent = fmt(to, u); return; }
    var t0 = null;
    function f(t) { if (!t0) t0 = t; var p = Math.min(1, (t - t0) / 750); p = 1 - Math.pow(1 - p, 3); el.textContent = fmt(to * p, u); if (p < 1) requestAnimationFrame(f); }
    requestAnimationFrame(f);
  }
  function render(k) {
    var d = D[k];
    tiles.innerHTML = "";
    d.t.forEach(function (r) {
      var ch = r[3], pts = !!r[4], good = r[0] === "No-shows" ? ch < 0 : ch > 0;
      var el = document.createElement("div");
      el.className = "rs-ins-tile";
      el.innerHTML = '<div class="rs-ins-tl">' + r[0] + '</div><div class="rs-ins-tv">' + fmt(0, r[2]) + '</div><div class="rs-ins-tc' +
        (ch === 0 ? "" : good ? " is-up" : " is-down") + '">' + (ch === 0 ? "Same" : (ch > 0 ? "▲ " : "▼ ") + Math.abs(ch) + (pts ? (Math.abs(ch) === 1 ? " pt" : " pts") : "%")) + "</div>";
      tiles.appendChild(el);
      count(el.querySelector(".rs-ins-tv"), r[1], r[2]);
    });
    var max = Math.max.apply(null, d.v.concat(d.c));
    chart.innerHTML = "";
    d.x.forEach(function (lbl, i) {
      var col = document.createElement("div");
      col.className = "rs-ins-col";
      col.innerHTML = '<div class="rs-ins-bars"><div class="rs-ins-bar"></div><div class="rs-ins-bar is-now"></div></div><div class="rs-ins-x">' + lbl + "</div>";
      chart.appendChild(col);
      var b = col.querySelectorAll(".rs-ins-bar");
      var go = function () { b[0].style.height = (d.c[i] / max * 100) + "%"; b[1].style.height = (d.v[i] / max * 100) + "%"; };
      if (reduce) go(); else setTimeout(go, 60 + i * 50);
    });
  }
  demo.querySelector(".rs-ins-seg").addEventListener("click", function (e) {
    var b = e.target.closest("button[data-r]");
    if (!b) return;
    this.querySelectorAll("button").forEach(function (x) { x.setAttribute("aria-pressed", x === b ? "true" : "false"); });
    render(b.getAttribute("data-r"));
  });
  // Start when it scrolls into view so the count-up is seen.
  var started = false;
  function start() { if (!started) { started = true; render("d30"); } }
  if ("IntersectionObserver" in window && !reduce) {
    var io = new IntersectionObserver(function (es) { if (es[0].isIntersecting) { start(); io.disconnect(); } }, { threshold: 0.3 });
    io.observe(demo);
  } else { start(); }
})();

// Messages: plan switch on "Get your texting number".
document.querySelectorAll(".rs-num").forEach(function (card) {
  var seg = card.querySelector(".rs-num-seg");
  if (!seg) return;
  seg.addEventListener("click", function (e) {
    var b = e.target.closest("button[data-plan]");
    if (!b) return;
    this.querySelectorAll("button").forEach(function (x) { x.setAttribute("aria-pressed", x === b ? "true" : "false"); });
    card.setAttribute("data-num-plan", b.getAttribute("data-plan"));
  });
});
