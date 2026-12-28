/**
 * Shared Instagram reels and posts we only have a link for: plays them in Instagram's own player,
 * in a pop-up, so nobody has to leave Get Bookking. Used by Messages and the client page's Media.
 * (Reels that arrive as a video file don't come through here.)
 */
(function (global) {
  "use strict";

  var ORIGIN = "https://www.instagram.com";
  var close = null;

  /** The clean page link (instagram.com/reel/…/), or "" when this is a file or anything else. */
  function page(raw) {
    var m = /^https:\/\/(?:www\.)?instagram\.com\/(?:[A-Za-z0-9._]+\/)?(reels?|p|tv)\/([A-Za-z0-9_-]{8,60})(?:[\/?#]|$)/i.exec(String(raw || "").trim());
    if (!m) return "";
    var kind = m[1].toLowerCase() === "reels" ? "reel" : m[1].toLowerCase();
    return ORIGIN + "/" + kind + "/" + m[2] + "/";
  }

  /** A /p/ link can be a photo; everything else is a video. */
  function isPost(link) { return link.indexOf("/p/") !== -1; }

  /** Older messages saved the page where a file should be: move it to the share's link. */
  function sort(urls, kinds, share) {
    var link = urls.map(page).filter(Boolean)[0] || "";
    if (!link) return { urls: urls, kinds: kinds, share: share };
    var keep = urls.map(function (u, i) { return i; }).filter(function (i) { return !page(urls[i]); });
    var out = Object.assign({ kind: isPost(link) ? "post" : "reel", context: "shared", url: "", title: "" }, share || {});
    if (!page(out.url)) out.url = link;
    if (out.kind === "post" && !isPost(link)) out.kind = "reel";
    return {
      urls: keep.map(function (i) { return urls[i]; }),
      kinds: keep.map(function (i) { return kinds[i] || ""; }),
      share: out,
    };
  }

  /** The page to play, when a message has no file we can show; else "". */
  function playable(urls, kinds, share) {
    if (!share || urls.some(function (u, i) { return kinds[i] !== "missing"; })) return "";
    return page(share.url);
  }

  function open(raw) {
    var link = page(raw);
    if (!link) return;
    if (close) close();
    var post = isPost(link);
    var back = document.activeElement;
    var mounted = false;
    var timers = [];
    var scrim = document.createElement("div");
    scrim.className = "app-reel-scrim";
    scrim.innerHTML =
      '<div class="app-reel" role="dialog" aria-modal="true" aria-label="' + (post ? "Instagram post" : "Instagram reel") + '">' +
      '<div class="app-reel-top"><strong>' + (post ? "Post" : "Reel") + '</strong>' +
      '<button type="button" class="app-reel-close" aria-label="Close">×</button></div>' +
      '<div class="app-reel-stage"><p class="app-reel-note" role="status">Loading…</p>' +
      '<iframe title="' + (post ? "Instagram post" : "Instagram reel") + '" scrolling="no" allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen></iframe></div>' +
      '<a class="app-reel-open" href="' + link + '" target="_blank" rel="noopener">Open in Instagram ↗</a></div>';
    document.body.appendChild(scrim);
    var box = scrim.querySelector(".app-reel");
    var frame = scrim.querySelector("iframe");
    var note = scrim.querySelector(".app-reel-note");

    function fail() {
      if (mounted) return;
      frame.remove();
      box.classList.add("is-failed");
      note.textContent = post
        ? "This post can’t open here. It may be private or deleted."
        : "This reel can’t play here. It may be private or deleted.";
    }
    // Instagram's player reports its height once it has something to show. A private or deleted post
    // says it's loading and then nothing more.
    function onMessage(ev) {
      if (ev.origin !== ORIGIN || ev.source !== frame.contentWindow) return;
      var d = ev.data;
      try { if (typeof d === "string") d = JSON.parse(d); } catch (e) { return; }
      if (!d || !d.type) return;
      if (d.type === "MEASURE" && d.details && d.details.height > 0) frame.style.height = Math.ceil(d.details.height) + "px";
      if (d.type === "MOUNTED") { mounted = true; box.classList.add("is-ready"); }
      if (d.type === "LOADING") timers.push(setTimeout(fail, 6000));
    }
    function onKey(ev) {
      if (ev.key !== "Escape") return;
      ev.stopPropagation();
      shut();
    }
    function shut() {
      close = null;
      timers.forEach(clearTimeout);
      window.removeEventListener("message", onMessage);
      document.removeEventListener("keydown", onKey, true);
      scrim.remove();
      if (back && back.focus && document.contains(back)) back.focus();
    }
    close = shut;
    window.addEventListener("message", onMessage);
    document.addEventListener("keydown", onKey, true);
    scrim.addEventListener("click", function (ev) {
      if (ev.target === scrim || ev.target.closest(".app-reel-close")) shut();
    });
    timers.push(setTimeout(fail, 15000));
    frame.src = link + "embed/?cr=1&v=14&wp=" + Math.round(frame.clientWidth || 400) +
      "&rd=" + encodeURIComponent(location.origin) + "&rp=%2F#" + encodeURIComponent(JSON.stringify({ ci: 0, os: 100 }));
    scrim.querySelector(".app-reel-close").focus();
  }

  var GLYPH = '<svg class="app-msg-igglyph" viewBox="0 0 16 16" width="16" height="16" aria-hidden="true"><rect x=".8" y=".8" width="14.4" height="14.4" rx="4.2" fill="none" stroke="currentColor" stroke-width="1.6"/><circle cx="8" cy="8" r="3.3" fill="none" stroke="currentColor" stroke-width="1.6"/><circle cx="11.9" cy="4.1" r="1" fill="currentColor"/></svg>';

  /** Chat tile for a link-only reel or post (no cover picture). Clicks on [data-ig-post] open the player. */
  function tileHtml(link, tag) {
    var post = isPost(link);
    return '<button type="button" class="app-msg-igtile app-msg-igpost" data-ig-post="' + link + '" aria-label="' + (post ? "View post" : "Play reel") + '">' +
      '<span class="app-msg-igtag">' + tag + "</span>" + GLYPH +
      '<span class="app-msg-igplay" aria-hidden="true">' + (post
        ? '<svg viewBox="0 0 24 24" width="22" height="22"><rect x="3" y="5" width="18" height="14" rx="2" fill="none" stroke="currentColor" stroke-width="2"/><path d="M4 17l5-5 4 4 3-3 4 4" fill="none" stroke="currentColor" stroke-width="2"/></svg>'
        : '<svg viewBox="0 0 24 24" width="22" height="22"><path d="M8 5v14l11-7z" fill="currentColor"/></svg>') + "</span>" +
      "<span>" + (post ? "Tap to view" : "Tap to play") + "</span></button>";
  }

  global.ShopReel = { page: page, isPost: isPost, sort: sort, playable: playable, open: open, tileHtml: tileHtml };
})(window);
