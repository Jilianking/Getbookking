/**
 * Shop portal Clients: tenants/{id}/customers (same docs as the iPhone app).
 */
(function (global) {
  "use strict";

  var state = {
    session: null,
    clients: [],
    wired: false,
    query: "",
    openId: "",
    media: { forId: "", items: [], loading: false, filter: "" },
  };

  function $(id) {
    return document.getElementById(id);
  }

  function esc(s) {
    return String(s || "").replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  function digits(s) {
    return String(s || "").replace(/\D/g, "");
  }

  function customerId(email, phone) {
    var d = digits(phone);
    if (d.length >= 10) return d.slice(-10);
    var e = String(email || "")
      .trim()
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, "_");
    if (e) return e.slice(0, 120);
    return "c_" + Date.now();
  }

  function letter(name) {
    var ch = String(name || "?").trim().charAt(0).toUpperCase();
    return /[A-Z]/.test(ch) ? ch : "#";
  }

  function displayName(c) {
    var name = String(c.name || "").trim();
    if (name) return name;
    return c.email || c.phone || "Client";
  }

  function subtitle(c) {
    var parts = [];
    if (c.email) parts.push(c.email);
    if (c.phone) parts.push(c.phone);
    var n = Number(c.totalAppointments) || 0;
    if (n === 1) parts.push("1 visit");
    else if (n > 1) parts.push(n + " visits");
    return parts.join(" · ") || "No contact yet";
  }

  function filtered() {
    var q = state.query.trim().toLowerCase();
    var list = state.clients.slice().sort(function (a, b) {
      return displayName(a).localeCompare(displayName(b), undefined, { sensitivity: "base" });
    });
    if (!q) return list;
    return list.filter(function (c) {
      return (
        displayName(c).toLowerCase().indexOf(q) !== -1 ||
        String(c.email || "").toLowerCase().indexOf(q) !== -1 ||
        digits(c.phone).indexOf(digits(q)) !== -1
      );
    });
  }

  function render() {
    var list = $("clientList");
    var empty = $("clientEmpty");
    if (!list || !empty) return;
    var rows = filtered();
    if (!rows.length) {
      list.innerHTML = "";
      empty.classList.remove("hidden");
      empty.textContent = state.clients.length
        ? "No clients match that search."
        : "No clients yet. Add a customer to start a record.";
      return;
    }
    empty.classList.add("hidden");
    var html = "";
    var last = "";
    rows.forEach(function (c) {
      var L = letter(displayName(c));
      if (L !== last) {
        html += '<div class="app-dir-letter">' + esc(L) + "</div>";
        last = L;
      }
      html +=
        '<button type="button" class="app-req-row' + (c.id === state.openId ? " is-active" : "") + '" data-client-open="' + esc(c.id) + '">' +
        '<span class="app-req-avatar" aria-hidden="true">' + esc(initialsOf(displayName(c))) + "</span>" +
        '<span class="app-req-copy"><strong>' + esc(displayName(c)) + "</strong><span>" + esc(subtitle(c)) + "</span></span>" +
        (c.vip ? '<span class="app-req-side"><span class="app-req-chip is-wait">VIP</span></span>' : "") +
        "</button>";
    });
    list.innerHTML = html;
  }

  function mapDoc(doc) {
    var d = doc.data() || {};
    return {
      id: doc.id,
      name: d.name || "",
      email: d.email || "",
      phone: d.phone || "",
      totalAppointments: d.totalAppointments || 0,
      vip: !!d.vip,
      notes: d.notes || "",
      noteEntries: Array.isArray(d.noteEntries) ? d.noteEntries : [],
      createdAt: d.createdAt && d.createdAt.toDate ? d.createdAt.toDate() : null,
      birthday: d.birthday || "",
      smsOptedOutAt: d.smsOptedOutAt || null,
    };
  }

  function initialsOf(name) {
    var parts = String(name || "?").trim().split(/\s+/);
    return ((parts[0] || "?").charAt(0) + (parts.length > 1 ? parts[parts.length - 1].charAt(0) : "")).toUpperCase();
  }

  /* ── Client profile ── */

  var BOOKED = ["confirmed", "pending_deposit", "pending_payment", "pending_consultation", "completed"];
  var STATUS_LABEL = {
    new: "Requested", pending: "Requested", pending_deposit: "Awaiting deposit", pending_payment: "Awaiting payment",
    pending_consultation: "Consult", confirmed: "Confirmed", completed: "Completed", declined: "Declined", cancelled: "Cancelled",
  };

  function byId(id) {
    return state.clients.filter(function (c) { return c.id === id; })[0] || null;
  }

  /** Their bookings, matched the way the app does: by phone (last 10 digits) or email. */
  function bookingsFor(c) {
    var all = (global.ShopAppRequests && global.ShopAppRequests.all && global.ShopAppRequests.all()) || [];
    var phone = digits(c.phone).slice(-10);
    var email = String(c.email || "").trim().toLowerCase();
    return all.filter(function (r) {
      var rp = digits(r.phone).slice(-10);
      return (phone && rp === phone) || (email && String(r.email || "").toLowerCase() === email);
    });
  }

  function whenLabel(d) {
    return d ? d.toLocaleString("en-US", { weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) : "No time set";
  }

  function noteDate(n) {
    var v = n.updatedAt || n.createdAt;
    var d = v && v.toDate ? v.toDate() : v ? new Date(v) : null;
    return d && !isNaN(d.getTime()) ? d.toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric" }) : "";
  }

  function notesOf(c) {
    var list = c.noteEntries.slice();
    if (!list.length && String(c.notes || "").trim()) list = [{ id: "legacy", body: c.notes, createdAt: c.createdAt }];
    return list.sort(function (a, b) {
      var da = a.updatedAt || a.createdAt, db = b.updatedAt || b.createdAt;
      return (db && db.toDate ? db.toDate() : new Date(db || 0)) - (da && da.toDate ? da.toDate() : new Date(da || 0));
    });
  }

  function paintProfile() {
    var c = byId(state.openId);
    var body = $("clientDetailBody");
    if (!c || !body) return;
    $("clientDetailTitle").textContent = displayName(c);
    var vip = $("clientDetailVip");
    if (vip) {
      vip.textContent = c.vip ? "VIP" : "Mark VIP";
      vip.classList.toggle("is-on", c.vip);
    }
    var now = new Date();
    var bookings = bookingsFor(c);
    var upcoming = bookings.filter(function (b) { return b.start && b.start >= now && BOOKED.indexOf(b.status) !== -1; })
      .sort(function (a, b) { return a.start - b.start; });
    var past = bookings.filter(function (b) { return !(b.start && b.start >= now && BOOKED.indexOf(b.status) !== -1); })
      .sort(function (a, b) { return (b.start || b.createdAt || 0) - (a.start || a.createdAt || 0); });
    var visits = bookings.filter(function (b) { return b.start && b.start < now && BOOKED.indexOf(b.status) !== -1; }).length;
    var paid = bookings.reduce(function (t, b) { return t + (b.paidCents || 0); }, 0);

    var links = [];
    var d = digits(c.phone);
    if (d.length >= 10) {
      links.push('<a class="app-btn app-btn--ghost app-btn--small" href="sms:' + esc(c.phone) + '">Text</a>');
    }
    if (c.email) links.push('<a class="app-btn app-btn--ghost app-btn--small" href="mailto:' + esc(c.email) + '">Email</a>');

    var row = function (b) {
      return '<div class="app-client-booking"><span><strong>' + esc(b.service || "Appointment") + "</strong><em>" +
        esc(whenLabel(b.start || b.createdAt) + (b.assignedName ? " · " + b.assignedName : "")) + "</em></span>" +
        '<span class="app-req-chip' + (b.status === "confirmed" || b.status === "completed" ? " is-ok" : b.status === "declined" || b.status === "cancelled" ? " is-off" : "") + '">' +
        esc(STATUS_LABEL[b.status] || b.status) + "</span></div>";
    };
    var notes = notesOf(c);
    var contactHtml = state.editingContact
      ? '<form class="app-client-edit" id="clientEditForm">' +
        '<label>Name<input type="text" name="name" value="' + esc(c.name || "") + '" required autocomplete="off"></label>' +
        '<label>Phone<input type="tel" name="phone" value="' + esc(c.phone || "") + '" autocomplete="off"></label>' +
        '<label>Email<input type="email" name="email" value="' + esc(c.email || "") + '" autocomplete="off"></label>' +
        '<p class="app-hint">Their bookings update too, so the calendar and reminder texts use the new details.</p>' +
        '<div class="app-client-note-acts"><button type="button" class="app-btn app-btn--ghost app-btn--small" data-contact-act="cancel">Cancel</button>' +
        '<button type="submit" class="app-btn app-btn--primary app-btn--small">Save</button></div></form>'
      : '<p class="app-req-contact">' + esc([c.phone, c.email].filter(Boolean).join(" · ") || "No contact info") +
        ' <button type="button" class="app-client-note-btn" data-contact-act="edit">Edit</button></p>' +
        (links.length ? '<div class="app-req-links">' + links.join("") + "</div>" : "");
    body.innerHTML =
      contactHtml +
      (c.smsOptedOutAt ? '<p class="app-hint">This client replied STOP, so texts to them are off.</p>' : "") +
      '<div class="app-req-facts">' +
      '<div class="app-req-fact"><span>Visits</span><strong>' + visits + "</strong></div>" +
      '<div class="app-req-fact"><span>Upcoming</span><strong>' + upcoming.length + "</strong></div>" +
      '<div class="app-req-fact"><span>Paid online</span><strong>$' + (paid / 100).toFixed(2) + "</strong></div>" +
      '<div class="app-req-fact"><span>Client since</span><strong>' + esc(c.createdAt ? c.createdAt.toLocaleDateString("en-US", { month: "short", year: "numeric" }) : "—") + "</strong></div>" +
      "</div>" +
      '<h3 class="app-req-h">Upcoming</h3>' + (upcoming.length ? upcoming.slice(0, 5).map(row).join("") : '<p class="app-hint">Nothing booked.</p>') +
      '<h3 class="app-req-h">History</h3>' + (past.length ? past.slice(0, 8).map(row).join("") : '<p class="app-hint">No past bookings yet.</p>') +
      mediaHtml(c) +
      '<h3 class="app-req-h">Notes</h3>' +
      '<div class="app-client-note-new"><textarea id="clientNoteInput" rows="2" placeholder="Prefers a low fade, allergic to…"></textarea>' +
      '<button type="button" class="app-btn app-btn--ghost app-btn--small" id="clientNoteAdd">Add note</button></div>' +
      (notes.length ? notes.map(function (n) {
        var id = esc(n.id || "");
        if (state.editingNoteId && state.editingNoteId === n.id) {
          return '<div class="app-client-note is-editing" data-note-id="' + id + '">' +
            '<textarea id="clientNoteEdit" rows="3" aria-label="Edit note">' + esc(n.body) + "</textarea>" +
            '<div class="app-client-note-acts">' +
            '<button type="button" class="app-btn app-btn--ghost app-btn--small" data-note-act="cancel">Cancel</button>' +
            '<button type="button" class="app-btn app-btn--primary app-btn--small" data-note-act="save">Save</button></div></div>';
        }
        var edited = n.updatedAt && n.createdAt ? " · edited" : "";
        return '<div class="app-client-note" data-note-id="' + id + '"><p>' + esc(n.body).replace(/\n/g, "<br>") + "</p>" +
          '<div class="app-client-note-foot"><span>' + esc([noteDate(n), n.authorName].filter(Boolean).join(" · ") + edited) + "</span>" +
          '<span class="app-client-note-tools">' +
          '<button type="button" class="app-client-note-btn" data-note-act="edit">Edit</button>' +
          '<button type="button" class="app-client-note-btn is-danger" data-note-act="delete">Delete</button></span></div></div>';
      }).join("") : '<p class="app-hint">No notes yet.</p>') +
      '<p class="app-sheet-error hidden" id="clientDetailError"></p>';
  }

  /* ── Photos: everything from their texts, Instagram DMs and booking requests ── */

  var SOURCE_LABEL = { text: "Text", instagram: "Instagram", booking: "Booking request" };
  var SOURCE_FILTER = { text: "Texts", instagram: "Instagram", booking: "Booking" };

  function guessKind(u) {
    var path = String(u || "").split("?")[0];
    try { path = decodeURIComponent(path); } catch (e) {}
    path = path.toLowerCase();
    if (/\.(mp4|mov|m4v|3gp|3g2|webm)$/.test(path)) return "video";
    if (/\.(m4a|mp3)$/.test(path)) return "audio";
    if (/\.pdf$/.test(path)) return "file";
    return "image";
  }

  function toDateVal(v) {
    return v && v.toDate ? v.toDate() : v ? new Date(v) : null;
  }

  function threadMedia(tenant, threadId) {
    var source = threadId.indexOf("ig:") === 0 ? "instagram" : "text";
    return tenant.collection("smsThreads").doc(threadId).get().then(function (t) {
      var d = t.exists ? t.data() || {} : {};
      var hiddenAt = toDateVal(d.hiddenAt);
      var last = toDateVal(d.lastMessageAt);
      // A conversation deleted from Get Bookking stays out until the client writes again.
      if (hiddenAt && (!last || last <= hiddenAt)) return [];
      return tenant.collection("smsLog").where("threadId", "==", threadId).get().then(function (snap) {
        var out = [];
        snap.docs.forEach(function (doc) {
          var m = doc.data() || {};
          if (m.hiddenAt || m.igUnsent) return;
          var files = ShopReel.sort(
            Array.isArray(m.mediaUrls) ? m.mediaUrls.map(String) : [],
            Array.isArray(m.mediaKinds) ? m.mediaKinds : [],
            m.igShare && typeof m.igShare === "object" ? m.igShare : null
          );
          var urls = files.urls;
          var kinds = files.kinds;
          // A shared reel/post we only have a link for: plays in Instagram's player.
          var post = ShopReel.playable(urls, kinds, files.share);
          if (post) {
            out.push({
              id: doc.id + "_post", url: post, kind: "post", source: source,
              at: toDateVal(m.createdAt) || new Date(), fromClient: String(m.direction || "").toLowerCase() !== "outbound",
              threadId: threadId, bookingId: "",
            });
            return;
          }
          urls.forEach(function (u, i) {
            u = String(u || "").trim();
            if (!/^https:\/\//i.test(u)) return;
            var kind = kinds[i] || guessKind(u);
            if (kind === "missing" || kind === "audio") return;
            out.push({
              id: doc.id + "_" + i, url: u, kind: kind === "video" ? "video" : "image", source: source,
              at: toDateVal(m.createdAt) || new Date(), fromClient: String(m.direction || "").toLowerCase() !== "outbound",
              threadId: threadId, bookingId: "",
            });
          });
        });
        return out;
      });
    }).catch(function () { return []; });
  }

  function bookingMedia(c) {
    var out = [];
    bookingsFor(c).forEach(function (b) {
      var answers = b.answers || {};
      var n = 0;
      Object.keys(answers).forEach(function (k) {
        var lk = k.toLowerCase();
        if (lk !== "referenceimages" && lk !== "attachments") return;
        var v = answers[k];
        var list = Array.isArray(v) ? v : String(v || "").split(",");
        list.forEach(function (u) {
          u = String((u && u.url) || u || "").trim();
          if (!/^https:\/\//i.test(u)) return;
          out.push({
            id: "booking_" + b.id + "_" + (n++), url: u, kind: guessKind(u) === "file" ? "file" : "image", source: "booking",
            at: b.createdAt || new Date(0), fromClient: true, threadId: "", bookingId: b.id,
          });
        });
      });
    });
    return out;
  }

  function loadMedia(c) {
    var s = state.session;
    if (!c || !s || !s.tenantId) return;
    state.media = { forId: c.id, items: [], loading: true, filter: "" };
    var tenant = firebase.firestore().collection("tenants").doc(s.tenantId);
    var ids = {};
    var lookups = [];
    var phone = digits(c.phone);
    if (phone.length >= 10) {
      var e164 = "+1" + phone.slice(-10);
      ids[e164] = true;
      // Team member lines use their own thread ids for the same client.
      lookups.push(tenant.collection("smsThreads").where("counterpartPhone", "==", e164).get()
        .then(function (snap) { snap.docs.forEach(function (d) { ids[d.id] = true; }); }).catch(function () {}));
    }
    var name = String(c.name || "").trim();
    if (name.charAt(0) === "@" && name.indexOf(" ") === -1) {
      lookups.push(tenant.collection("smsThreads").where("igUsername", "==", name.slice(1)).get()
        .then(function (snap) { snap.docs.forEach(function (d) { ids[d.id] = true; }); }).catch(function () {}));
    }
    Promise.all(lookups).then(function () {
      return Promise.all(Object.keys(ids).map(function (id) { return threadMedia(tenant, id); }));
    }).then(function (chunks) {
      if (state.media.forId !== c.id) return;
      var seen = {};
      var all = [].concat.apply([], chunks).concat(bookingMedia(c))
        .sort(function (a, b) { return b.at - a.at; })
        .filter(function (x) { if (seen[x.url]) return false; seen[x.url] = true; return true; });
      state.media.items = all;
      state.media.loading = false;
      if (state.openId === c.id) paintProfile();
    });
  }

  function visibleMedia() {
    var f = state.media.filter;
    return state.media.items.filter(function (x) { return !f || x.source === f; });
  }

  function mediaHtml(c) {
    var m = state.media;
    var head = '<h3 class="app-req-h">Media</h3>';
    if (m.forId !== c.id || (m.loading && !m.items.length)) return head + '<p class="app-hint">Loading…</p>';
    if (!m.items.length) return head + '<p class="app-hint">Photos and videos from texts, Instagram, and booking requests show up here.</p>';
    var sources = ["text", "instagram", "booking"].filter(function (s) { return m.items.some(function (x) { return x.source === s; }); });
    var chips = sources.length > 1
      ? '<div class="app-client-media-filters">' +
        '<button type="button" class="app-req-chip' + (!m.filter ? " is-on" : "") + '" data-media-filter="">All ' + m.items.length + "</button>" +
        sources.map(function (s) {
          return '<button type="button" class="app-req-chip' + (m.filter === s ? " is-on" : "") + '" data-media-filter="' + s + '">' + SOURCE_FILTER[s] + "</button>";
        }).join("") + "</div>"
      : "";
    var groups = [];
    var thisYear = new Date().getFullYear();
    visibleMedia().forEach(function (x, i) {
      var title = x.at.toLocaleDateString("en-US", x.at.getFullYear() === thisYear ? { month: "long" } : { month: "long", year: "numeric" });
      var g = groups[groups.length - 1];
      if (!g || g.title !== title) { g = { title: title, html: "" }; groups.push(g); }
      var inner = x.kind === "video"
        ? '<video src="' + esc(x.url) + '#t=0.1" preload="metadata" muted playsinline></video><span class="app-client-media-play" aria-hidden="true">▶</span>'
        : x.kind === "file"
          ? '<span class="app-client-media-file">PDF</span>'
          : x.kind === "post"
          ? '<span class="app-client-media-post" aria-hidden="true">' + (ShopReel.isPost(x.url) ? "Post" : "\u25b6") + "</span>"
          : '<img src="' + esc(x.url) + '" alt="" loading="lazy">';
      g.html += '<button type="button" class="app-client-media-tile" data-media-index="' + i + '" aria-label="' +
        esc((x.kind === "video" ? "Video" : x.kind === "file" ? "File" : x.kind === "post" ? (ShopReel.isPost(x.url) ? "Post" : "Reel") : "Photo") + " from " + SOURCE_LABEL[x.source] + ", " + x.at.toLocaleDateString("en-US", { month: "short", day: "numeric" })) + '">' +
        inner + '<span class="app-client-media-src">' + esc(SOURCE_FILTER[x.source].charAt(0)) + "</span></button>";
    });
    return head + chips + groups.map(function (g) {
      return '<p class="app-client-media-month">' + esc(g.title) + '</p><div class="app-client-media-grid">' + g.html + "</div>";
    }).join("");
  }

  /* Full-screen viewer */

  var viewer = { list: [], index: 0 };

  function viewerEl() {
    var el = $("clientMediaViewer");
    if (el) return el;
    el = document.createElement("div");
    el.id = "clientMediaViewer";
    el.className = "app-media-viewer hidden";
    el.setAttribute("role", "dialog");
    el.setAttribute("aria-modal", "true");
    el.setAttribute("aria-label", "Photo");
    el.innerHTML =
      '<div class="app-media-viewer-top"><button type="button" class="app-media-viewer-btn" data-mv="close">Done</button>' +
      '<div class="app-media-viewer-title"><strong id="mvTitle"></strong><span id="mvSub"></span></div>' +
      '<button type="button" class="app-media-viewer-btn" data-mv="download">Download</button></div>' +
      '<div class="app-media-viewer-stage"><button type="button" class="app-media-viewer-nav" data-mv="prev" aria-label="Previous">‹</button>' +
      '<div id="mvStage" class="app-media-viewer-media"></div>' +
      '<button type="button" class="app-media-viewer-nav" data-mv="next" aria-label="Next">›</button></div>' +
      '<div class="app-media-viewer-foot"><button type="button" class="app-media-viewer-pill" data-mv="goto" id="mvGoto"></button></div>';
    document.body.appendChild(el);
    el.addEventListener("click", function (ev) {
      var b = ev.target.closest("[data-mv]");
      if (!b) return;
      var act = b.getAttribute("data-mv");
      if (act === "close") closeViewer();
      else if (act === "prev") stepViewer(-1);
      else if (act === "next") stepViewer(1);
      else if (act === "download") downloadCurrent();
      else if (act === "goto") gotoSource();
    });
    document.addEventListener("keydown", function (ev) {
      if (el.classList.contains("hidden")) return;
      if (ev.key === "Escape") closeViewer();
      else if (ev.key === "ArrowLeft") stepViewer(-1);
      else if (ev.key === "ArrowRight") stepViewer(1);
    });
    var startX = null;
    el.addEventListener("touchstart", function (ev) { startX = ev.touches[0].clientX; }, { passive: true });
    el.addEventListener("touchend", function (ev) {
      if (startX === null) return;
      var dx = ev.changedTouches[0].clientX - startX;
      startX = null;
      if (Math.abs(dx) > 50) stepViewer(dx < 0 ? 1 : -1);
    });
    return el;
  }

  function paintViewer() {
    var x = viewer.list[viewer.index];
    if (!x) return closeViewer();
    $("mvTitle").textContent = SOURCE_LABEL[x.source] + " · " + x.at.toLocaleDateString("en-US", { month: "short", day: "numeric" });
    $("mvSub").textContent = (viewer.index + 1) + " of " + viewer.list.length + " · " + (x.fromClient ? "From client" : "You sent");
    $("mvStage").innerHTML = x.kind === "video"
      ? '<video src="' + esc(x.url) + '" controls autoplay playsinline></video>'
      : x.kind === "file"
        ? '<a class="app-media-viewer-pill" href="' + esc(x.url) + '" target="_blank" rel="noopener">Open file ↗</a>'
        : '<img src="' + esc(x.url) + '" alt="">';
    var go = $("mvGoto");
    go.textContent = x.threadId ? "Show in conversation" : "Open booking request";
    go.classList.toggle("hidden", !x.threadId && !x.bookingId);
    var el = viewerEl();
    el.querySelector('[data-mv="prev"]').disabled = viewer.index === 0;
    el.querySelector('[data-mv="next"]').disabled = viewer.index >= viewer.list.length - 1;
  }

  function openViewer(index) {
    var list = visibleMedia();
    var picked = list[index];
    if (picked && picked.kind === "post") return ShopReel.open(picked.url);
    viewer.list = list.filter(function (x) { return x.kind !== "post"; });
    viewer.index = Math.max(0, viewer.list.indexOf(picked));
    viewerEl().classList.remove("hidden");
    paintViewer();
  }

  function closeViewer() {
    var el = $("clientMediaViewer");
    if (!el) return;
    el.classList.add("hidden");
    $("mvStage").innerHTML = "";
  }

  function stepViewer(d) {
    var next = viewer.index + d;
    if (next < 0 || next >= viewer.list.length) return;
    viewer.index = next;
    paintViewer();
  }

  function downloadCurrent() {
    var x = viewer.list[viewer.index];
    if (!x) return;
    fetch(x.url).then(function (r) { if (!r.ok) throw new Error("fetch"); return r.blob(); }).then(function (b) {
      var ext = (b.type.split("/")[1] || (x.kind === "video" ? "mp4" : "jpg")).replace("quicktime", "mov").replace("jpeg", "jpg");
      var a = document.createElement("a");
      a.href = URL.createObjectURL(b);
      a.download = "get-bookking-" + x.at.toISOString().slice(0, 10) + "-" + (viewer.index + 1) + "." + ext;
      document.body.appendChild(a);
      a.click();
      setTimeout(function () { URL.revokeObjectURL(a.href); a.remove(); }, 1000);
    }).catch(function () {
      window.open(x.url, "_blank", "noopener");
    });
  }

  function goRoute(path) {
    try { history.pushState({}, "", path); } catch (e) { location.href = path; return; }
    window.dispatchEvent(new PopStateEvent("popstate"));
  }

  function gotoSource() {
    var x = viewer.list[viewer.index];
    if (!x) return;
    closeViewer();
    setProfileOpen("");
    if (x.threadId) {
      goRoute("/app/messages?thread=" + encodeURIComponent(x.threadId));
    } else if (x.bookingId) {
      goRoute("/app/requests");
      setTimeout(function () { if (global.ShopAppRequests && ShopAppRequests.open) ShopAppRequests.open(x.bookingId); }, 50);
    }
  }

  /** Saves name / phone / email. The server copies them onto the client's bookings (functions/syncCopies.js). */
  function saveContact(form) {
    var c = byId(state.openId);
    if (!c) return;
    var name = String(form.name.value || "").trim();
    var phone = String(form.phone.value || "").trim();
    var email = String(form.email.value || "").trim().toLowerCase();
    var err = $("clientDetailError");
    var fail = function (msg) { if (err) { err.textContent = msg; err.classList.remove("hidden"); } };
    if (!name) return fail("Enter the client's name.");
    var d = digits(phone);
    if (phone && d.length < 10) return fail("Enter a 10-digit phone number, or leave it empty.");
    if (!email && d.length < 10) return fail("Enter a phone number or an email.");
    if (email && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return fail("That email doesn't look right.");
    var ten = d.length >= 10 ? d.slice(-10) : "";
    var formatted = ten ? "(" + ten.slice(0, 3) + ") " + ten.slice(3, 6) + "-" + ten.slice(6) : "";
    var btn = form.querySelector('button[type="submit"]');
    if (btn) btn.disabled = true;
    customerRef(c).set({
      name: name,
      phone: formatted,
      email: email,
      // Marks a shop edit: the server copies it onto this client's bookings (functions/syncCopies.js).
      contactEditedAt: firebase.firestore.FieldValue.serverTimestamp(),
      updatedAt: firebase.firestore.FieldValue.serverTimestamp(),
    }, { merge: true }).then(function () {
      c.name = name;
      c.phone = formatted;
      c.email = email;
      state.editingContact = false;
      render();
      paintProfile();
    }).catch(function (e) {
      if (btn) btn.disabled = false;
      fail((e && e.message) || "Couldn't save. Try again.");
    });
  }

  function setProfileOpen(id) {
    state.openId = id || "";
    state.editingNoteId = "";
    state.editingContact = false;
    ["clientDetailSheet", "clientDetailScrim"].forEach(function (x) {
      var el = $(x);
      if (el) el.classList.toggle("hidden", !id);
    });
    var ph = $("clientPlaceholder");
    if (ph) ph.classList.toggle("hidden", !!id);
    render();
    if (id) {
      loadMedia(byId(id));
      paintProfile();
    }
  }

  function customerRef(c) {
    return firebase.firestore().collection("tenants").doc(state.session.tenantId).collection("customers").doc(c.id);
  }

  function profileError(msg) {
    var e = $("clientDetailError");
    if (e) {
      e.textContent = msg;
      e.classList.remove("hidden");
    }
  }

  function addNote() {
    var c = byId(state.openId);
    var input = $("clientNoteInput");
    if (!c || !input) return;
    var text = String(input.value || "").trim();
    if (!text) return profileError("Write a note first.");
    var s = state.session;
    var entry = {
      id: (global.crypto && crypto.randomUUID) ? crypto.randomUUID() : "n_" + Date.now(),
      body: text,
      createdAt: firebase.firestore.Timestamp.now(),
      authorName: (s.user && (s.user.displayName || s.user.email)) || "",
    };
    // Keep an older single note by turning it into the first entry, like the app does.
    var existing = c.noteEntries.slice();
    if (!existing.length && String(c.notes || "").trim()) {
      existing.push({ id: "legacy", body: c.notes, createdAt: firebase.firestore.Timestamp.now() });
    }
    var next = [entry].concat(existing);
    customerRef(c).set({ noteEntries: next, updatedAt: firebase.firestore.FieldValue.serverTimestamp() }, { merge: true })
      .then(function () {
        c.noteEntries = next;
        paintProfile();
      }).catch(function (e) {
        profileError((e && e.message) || "Couldn't save the note.");
      });
  }

  /** Saves the full note list; an older single `notes` field is folded in and cleared so it can't come back. */
  function saveNoteList(c, next) {
    if (state.noteBusy) return Promise.resolve();
    state.noteBusy = true;
    var patch = { noteEntries: next, updatedAt: firebase.firestore.FieldValue.serverTimestamp() };
    if (String(c.notes || "").trim()) patch.notes = "";
    return customerRef(c).set(patch, { merge: true })
      .then(function () {
        c.noteEntries = next;
        if (patch.notes === "") c.notes = "";
        state.editingNoteId = "";
        paintProfile();
      })
      .catch(function (e) {
        profileError((e && e.message) || "Couldn't save the note.");
      })
      .then(function () { state.noteBusy = false; });
  }

  function currentNoteEntries(c) {
    var list = c.noteEntries.slice();
    if (!list.length && String(c.notes || "").trim()) {
      list = [{ id: "legacy", body: c.notes, createdAt: firebase.firestore.Timestamp.now() }];
    }
    return list;
  }

  function onNoteAction(btn) {
    var c = byId(state.openId);
    if (!c) return;
    var wrap = btn.closest("[data-note-id]");
    var id = wrap ? wrap.getAttribute("data-note-id") : "";
    var act = btn.getAttribute("data-note-act");
    if (act === "edit") {
      state.editingNoteId = id;
      paintProfile();
      var box = $("clientNoteEdit");
      if (box) { box.focus(); box.setSelectionRange(box.value.length, box.value.length); }
      return;
    }
    if (act === "cancel") {
      state.editingNoteId = "";
      paintProfile();
      return;
    }
    var list = currentNoteEntries(c);
    if (act === "save") {
      var text = String(($("clientNoteEdit") || {}).value || "").trim();
      if (!text) return profileError("A note can't be empty. Use Delete to remove it.");
      saveNoteList(c, list.map(function (n) {
        return n.id === id ? Object.assign({}, n, { body: text, updatedAt: firebase.firestore.Timestamp.now() }) : n;
      }));
      return;
    }
    if (act === "delete") {
      if (!global.confirm("Delete this note? This can't be undone.")) return;
      saveNoteList(c, list.filter(function (n) { return n.id !== id; }));
    }
  }

  function toggleVip() {
    var c = byId(state.openId);
    if (!c) return;
    var next = !c.vip;
    customerRef(c).set({ vip: next }, { merge: true }).then(function () {
      c.vip = next;
      render();
      paintProfile();
    }).catch(function (e) {
      profileError((e && e.message) || "Couldn't update this client.");
    });
  }

  function bookAgain() {
    var c = byId(state.openId);
    if (!c || !global.ShopAppDashboard || !ShopAppDashboard.openNew) return;
    ShopAppDashboard.openNew({ client: { id: c.id, name: displayName(c), email: c.email, phone: c.phone } });
  }

  function load(session) {
    state.session = session;
    if (!session || !session.tenantId) return;
    var db = firebase.firestore();
    return db
      .collection("tenants")
      .doc(session.tenantId)
      .collection("customers")
      .get()
      .then(function (snap) {
        state.clients = snap.docs.map(mapDoc);
        render();
      })
      .catch(function (err) {
        state.clients = [];
        render();
        if ($("clientEmpty")) {
          $("clientEmpty").classList.remove("hidden");
          $("clientEmpty").textContent =
            (err && err.message) || "Could not load clients.";
        }
      });
  }

  function setSheetOpen(open) {
    $("clientSheet").classList.toggle("hidden", !open);
    $("clientSheetScrim").classList.toggle("hidden", !open);
    if (open) {
      $("clientNewError").classList.add("hidden");
      $("clientNewForm").reset();
      $("clientNewName").focus();
    }
  }

  function saveClient(ev) {
    ev.preventDefault();
    var session = state.session;
    if (!session || !session.tenantId) return;
    var name = ($("clientNewName").value || "").trim();
    var email = ($("clientNewEmail").value || "").trim();
    var phone = ($("clientNewPhone").value || "").trim();
    var err = $("clientNewError");
    err.classList.add("hidden");
    if (!name) {
      err.textContent = "Enter the customer’s name.";
      err.classList.remove("hidden");
      return;
    }
    if (!email && !digits(phone)) {
      err.textContent = "Enter an email or phone number.";
      err.classList.remove("hidden");
      return;
    }
    var id = customerId(email, phone);
    var payload = {
      name: name,
      email: email,
      phone: phone,
      updatedAt: firebase.firestore.FieldValue.serverTimestamp(),
    };
    var ref = firebase
      .firestore()
      .collection("tenants")
      .doc(session.tenantId)
      .collection("customers")
      .doc(id);
    ref
      .get()
      .then(function (snap) {
        if (!snap.exists) {
          payload.createdAt = firebase.firestore.FieldValue.serverTimestamp();
          payload.totalAppointments = 0;
          payload.vip = false;
        }
        return ref.set(payload, { merge: true });
      })
      .then(function () {
        setSheetOpen(false);
        return load(session);
      })
      .catch(function (e) {
        err.textContent = (e && e.message) || "Could not save this customer.";
        err.classList.remove("hidden");
      });
  }

  function attach(session) {
    state.session = session;
    $("clientList").addEventListener("click", function (ev) {
      var b = ev.target.closest("[data-client-open]");
      if (b) setProfileOpen(b.getAttribute("data-client-open"));
    });
    ["clientDetailClose", "clientDetailScrim"].forEach(function (x) {
      $(x).addEventListener("click", function () { setProfileOpen(""); });
    });
    $("clientDetailVip").addEventListener("click", toggleVip);
    $("clientDetailBook").addEventListener("click", bookAgain);
    var detailBody = $("clientDetailBody");
    if (!detailBody.dataset.wired) {
      // Wire once: this runs on every load, and a second listener would add each note twice.
      detailBody.dataset.wired = "1";
      detailBody.addEventListener("submit", function (ev) {
        if (ev.target && ev.target.id === "clientEditForm") { ev.preventDefault(); saveContact(ev.target); }
      });
      detailBody.addEventListener("click", function (ev) {
        var ca = ev.target.closest("[data-contact-act]");
        if (ca) {
          state.editingContact = ca.getAttribute("data-contact-act") === "edit";
          paintProfile();
          if (state.editingContact) { var f = $("clientEditForm"); if (f) f.name.focus(); }
          return;
        }
        if (ev.target.closest("#clientNoteAdd")) { addNote(); return; }
        var mf = ev.target.closest("[data-media-filter]");
        if (mf) { state.media.filter = mf.getAttribute("data-media-filter"); paintProfile(); return; }
        var mt = ev.target.closest("[data-media-index]");
        if (mt) { openViewer(Number(mt.getAttribute("data-media-index"))); return; }
        var act = ev.target.closest("[data-note-act]");
        if (act) onNoteAction(act);
      });
    }
    if (state.wired) return;
    state.wired = true;
    $("clientAddBtn").addEventListener("click", function () {
      setSheetOpen(true);
    });
    $("clientSheetClose").addEventListener("click", function () {
      setSheetOpen(false);
    });
    $("clientSheetCancel").addEventListener("click", function () {
      setSheetOpen(false);
    });
    $("clientSheetScrim").addEventListener("click", function () {
      setSheetOpen(false);
    });
    $("clientNewForm").addEventListener("submit", saveClient);
    $("clientSearch").addEventListener("input", function () {
      state.query = $("clientSearch").value || "";
      render();
    });
  }

  global.ShopAppClients = {
    attach: attach,
    load: load,
    openAdd: function () {
      setSheetOpen(true);
    },
  };
})(window);
