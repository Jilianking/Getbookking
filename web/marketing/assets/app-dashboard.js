/**
 * Dashboard lists: new requests, today's appointments, upcoming.
 * Reads tenants/{id}/bookingRequests (same docs as the iPhone app).
 */
(function (global) {
  "use strict";

  var NEW_STATUSES = { new: true };
  var HOLD_STATUSES = {
    confirmed: true,
    pending_deposit: true,
    pending_payment: true,
  };
  var CHARTER_HOLD = {
    new: true,
    pending: true,
    pending_consultation: true,
  };
  var STATUS_LABEL = {
    new: "New",
    pending: "Pending",
    pending_deposit: "Awaiting deposit",
    pending_payment: "Awaiting payment",
    pending_consultation: "Consult scheduled",
    confirmed: "Confirmed",
    declined: "Declined",
    cancelled: "Cancelled",
  };

  var HOUR_START = 8;
  var HOUR_COUNT = 11;
  var HOUR_PX = 56;
  var DASH_HOUR_START = 9;
  var DASH_HOUR_COUNT = 9;
  var DASH_HOUR_PX = 48;
  var DUE_STATUSES = {
    pending_deposit: true,
    pending_payment: true,
  };
  var REGION = "us-central1";
  var dashView = "day";
  /** One color per person, in team order (color-blind-safe set). Names always show beside the color. */
  var TEAM_COLORS = ["#2a78d6", "#eb6834", "#1baf7a", "#eda100", "#e87ba4", "#008300", "#6250d6", "#e34948"];
  var UNASSIGNED_COLOR = "#9A8A7A";

  var calState = {
    team: { hidden: {}, weekMode: "people", loadedFor: "" },
    session: null,
    bookings: [],
    day: null,
    view: "day",
    serviceFilter: "",
    services: [],
    wired: false,
    dashWired: false,
    col: null,
    applySnap: null,
    refreshing: false,
    walkIn: false,
  };

  function $(id) {
    return document.getElementById(id);
  }

  function esc(s) {
    return String(s || "").replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  function toDate(v) {
    if (!v) return null;
    if (typeof v.toDate === "function") return v.toDate();
    if (typeof v.seconds === "number") return new Date(v.seconds * 1000);
    if (v instanceof Date) return v;
    return null;
  }

  function normStatus(raw) {
    return String(raw || "")
      .trim()
      .toLowerCase();
  }

  function isCharter(tenant) {
    var plan = String((tenant && tenant.subscriptionPlan) || "").toLowerCase();
    var industry = String((tenant && tenant.industry) || "").toLowerCase();
    return plan.indexOf("charter") !== -1 || industry === "fishing" || industry === "charter";
  }

  function occupies(status, charter) {
    if (HOLD_STATUSES[status]) return true;
    if (charter && CHARTER_HOLD[status]) return true;
    return false;
  }

  function parsePreferredTime(slot, referenceDay) {
    var raw = String(slot || "").trim().replace(/\s+/g, " ");
    if (!raw) return null;
    var m = raw.match(/^(\d{1,2}):(\d{2})\s*(am|pm)$/i);
    if (!m) return null;
    var hour = parseInt(m[1], 10);
    var minute = parseInt(m[2], 10);
    var ap = m[3].toLowerCase();
    if (ap === "pm" && hour < 12) hour += 12;
    if (ap === "am" && hour === 12) hour = 0;
    var d = new Date(referenceDay);
    d.setHours(hour, minute, 0, 0);
    return d;
  }

  function appointmentStart(doc) {
    var requested = toDate(doc.requestedStartTime);
    if (requested) return requested;
    var iso = String(doc.scheduledDate || "").trim();
    var startMin = doc.scheduledStartMin;
    if (typeof startMin === "string") startMin = parseInt(startMin, 10);
    if (iso.length >= 10 && typeof startMin === "number" && !isNaN(startMin)) {
      var parts = iso.split("-");
      if (parts.length >= 3) {
        var d = new Date(
          parseInt(parts[0], 10),
          parseInt(parts[1], 10) - 1,
          parseInt(parts[2], 10),
          Math.floor(startMin / 60),
          startMin % 60,
          0,
          0
        );
        if (!isNaN(d.getTime())) return d;
      }
    }
    var created = toDate(doc.createdAt) || new Date();
    return parsePreferredTime(doc.preferredTime, created);
  }

  function sameDay(a, b) {
    return (
      a.getFullYear() === b.getFullYear() &&
      a.getMonth() === b.getMonth() &&
      a.getDate() === b.getDate()
    );
  }

  function startOfDay(d) {
    var x = new Date(d);
    x.setHours(0, 0, 0, 0);
    return x;
  }

  function formatTime(d) {
    return d.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
  }

  function formatWhen(d) {
    return (
      d.toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric" }) +
      " · " +
      formatTime(d)
    );
  }

  function relative(d) {
    if (!d) return "";
    var mins = Math.round((Date.now() - d.getTime()) / 60000);
    if (mins < 1) return "Just now";
    if (mins < 60) return mins + "m ago";
    var hours = Math.round(mins / 60);
    if (hours < 24) return hours + "h ago";
    var days = Math.round(hours / 24);
    if (days < 7) return days + "d ago";
    return d.toLocaleDateString("en-US", { month: "short", day: "numeric" });
  }

  function mapDoc(doc) {
    var data = doc.data() || {};
    var start = appointmentStart(data);
    return {
      id: doc.id,
      status: normStatus(data.status),
      customerName: String(data.customerName || "").trim() || "Client",
      customerEmail: String(data.customerEmail || "").trim(),
      customerPhone: String(data.customerPhone || "").trim(),
      notes: String(data.notes || "").trim(),
      serviceName: String(data.serviceName || "").trim(),
      serviceId: String(data.serviceId || "").trim(),
      boatId: String(data.boatId || "").trim(),
      // Any money taken (deposit or full payment): such bookings are cancelled, never deleted.
      paid: !!(data.stripePaymentIntentId || data.paymentIntentId || data.paidAt || data.depositPaidAt),
      // Reply to a reminder text: "confirmed" (C) or "reschedule" (R).
      reminderReply: data.rescheduleRequestedAt ? "reschedule" : data.clientConfirmedAt ? "confirmed" : "",
      // The shop marked that the client didn't show up (Insights counts these).
      noShow: !!data.noShowAt,
      // Price and payments for the Payment section and the "$ due" tag (see app-balance.js).
      raw: data,
      assignedName: String(data.assignedMemberName || "").trim(),
      assignedUid: String(data.assignedMemberUid || "").trim(),
      readAt: toDate(data.readAt),
      createdAt: toDate(data.createdAt),
      start: start,
      durationMinutes: (function () {
        var n = data.durationMinutes;
        if (typeof n === "string") n = parseInt(n, 10);
        return typeof n === "number" && n > 0 ? n : 60;
      })(),
    };
  }

  function scoped(list, session) {
    if (session.isOwner || (global.ShopAppAccess && ShopAppAccess.can(session, "viewAllBookings"))) return list;
    var uid = session.user && session.user.uid;
    if (!uid) return [];
    return list.filter(function (b) {
      return b.assignedUid === uid;
    });
  }

  function rowHtml(item, opts) {
    var unread = opts.unread;
    var meta = opts.meta || "";
    var sub = opts.sub || "";
    var startAttr = opts.start
      ? ' data-cal-ms="' + opts.start.getTime() + '"'
      : "";
    if (opts.reqId) startAttr += ' data-req-id="' + esc(opts.reqId) + '"';
    if (opts.bookingId) startAttr += ' data-booking-id-open="' + esc(opts.bookingId) + '"';
    return (
      '<button type="button" class="app-row' +
      (unread ? "" : " is-read") +
      '" data-open-calendar="1"' +
      startAttr +
      ">" +
      '<span class="app-row-dot" aria-hidden="true"></span>' +
      '<span class="app-row-copy"><strong>' +
      esc(item.customerName) +
      "</strong><span>" +
      esc(sub) +
      "</span></span>" +
      '<span class="app-row-meta">' +
      esc(meta) +
      "</span></button>"
    );
  }

  function paintList(wrapId, emptyId, html, emptyText) {
    var wrap = $(wrapId);
    var empty = $(emptyId);
    if (wrap) wrap.innerHTML = html || "";
    if (empty) {
      empty.textContent = emptyText;
      empty.classList.toggle("hidden", !!html);
    }
  }

  function goCalendar(date) {
    closeInbox();
    if (date) {
      calState.day = startOfDay(date);
      calState.view = "day";
    }
    paintCalendar();
    var link = document.querySelector('a.app-nav[data-route="calendar"]');
    if (link) link.click();
  }

  function bindRows(rootId) {
    var root = $(rootId);
    if (!root || root.dataset.bound) return;
    root.dataset.bound = "1";
    root.addEventListener("click", function (ev) {
      var btn = ev.target.closest("[data-open-calendar]");
      if (!btn) return;
      var reqId = btn.getAttribute("data-req-id");
      if (reqId && global.ShopAppRequests) {
        // New requests open on the Requests page, where they can be confirmed or declined.
        closeInbox();
        var link = document.querySelector('a.app-nav[data-route="requests"]');
        if (link) link.click();
        global.ShopAppRequests.open(reqId);
        return;
      }
      var ms = parseInt(btn.getAttribute("data-cal-ms") || "", 10);
      goCalendar(ms ? new Date(ms) : null);
      // Balances due: open the booking's details (Payment section) on the calendar.
      var openId = btn.getAttribute("data-booking-id-open");
      if (openId) {
        setTimeout(function () {
          var booking = bookingById(openId);
          if (booking) setDetailOpen(true, booking);
        }, 60);
      }
    });
  }

  function paint(session, bookings) {
    var charter = isCharter(session.tenant);
    var scopedList = scoped(bookings, session);
    if (global.ShopAppDashCharts) global.ShopAppDashCharts.paintBookings(scopedList);
    var now = new Date();
    var todayStart = startOfDay(now);
    var tomorrow = new Date(todayStart);
    tomorrow.setDate(tomorrow.getDate() + 1);

    var news = scopedList
      .filter(function (b) {
        return NEW_STATUSES[b.status];
      })
      .sort(function (a, b) {
        return (b.createdAt || 0) - (a.createdAt || 0);
      });

    var badge = $("dashInboxBadge");
    if (badge) {
      badge.textContent = String(news.length);
      badge.classList.toggle("hidden", news.length === 0);
    }

    var notifHtml = news
      .slice(0, 8)
      .map(function (b) {
        var bits = [];
        if (b.serviceName) bits.push(b.serviceName);
        bits.push(STATUS_LABEL[b.status] || "New");
        return rowHtml(b, {
          unread: !b.readAt,
          sub: bits.join(" · "),
          meta: relative(b.createdAt),
          start: b.start,
          reqId: b.id,
        });
      })
      .join("");
    paintList(
      "notifList",
      "notifEmpty",
      notifHtml,
      "You’re caught up."
    );

    var occupying = scopedList.filter(function (b) {
      return occupies(b.status, charter) && b.start;
    });

    var today = occupying
      .filter(function (b) {
        return sameDay(b.start, now);
      })
      .sort(function (a, b) {
        return a.start - b.start;
      });

    var todayLabel = $("todayLabel");
    if (todayLabel) {
      var booked = today.length === 1 ? "1 booked" : today.length + " booked";
      todayLabel.textContent =
        now.toLocaleDateString("en-US", {
          weekday: "long",
          month: "short",
          day: "numeric",
        }) +
        " · " +
        booked;
    }

    // Balances due: deposits waiting and money still owed — today first (collect before they leave),
    // then the next 7 days, then past visits that were never paid off (last 30 days).
    var dueUntil = new Date(todayStart);
    dueUntil.setDate(dueUntil.getDate() + 8);
    var dueFrom = new Date(todayStart);
    dueFrom.setDate(dueFrom.getDate() - 30);
    // Newest bookings plus the date-window query (older-created bookings), without duplicates.
    var dueSeen = {};
    var duePool = scopedList.concat(scoped(calState.windowBookings || [], session)).filter(function (b) {
      if (dueSeen[b.id]) return false;
      dueSeen[b.id] = true;
      return true;
    });
    var due = duePool
      .filter(function (b) { return b.start && b.start >= dueFrom && b.start < dueUntil && !b.noShow; })
      .map(function (b) {
        var waiting = !!DUE_STATUSES[b.status];
        var cents = waiting
          ? Number(b.raw && b.raw.depositRequestCents) || 0
          : (global.ShopAppBalance && b.raw ? ShopAppBalance.dueCents(b.raw, b.status, servicePriceFor(b)) : 0);
        return { b: b, waiting: waiting, cents: cents };
      })
      .filter(function (x) { return x.waiting || x.cents > 0; })
      .sort(function (x, y) {
        var rank = function (r) { return sameDay(r.b.start, now) ? 0 : r.b.start > now ? 1 : 2; };
        var dr = rank(x) - rank(y);
        if (dr) return dr;
        return rank(x) === 2 ? y.b.start - x.b.start : x.b.start - y.b.start;
      });
    var dueTotal = due.reduce(function (a, x) { return a + (x.waiting ? 0 : x.cents); }, 0);
    var dueMoney = function (c) { return global.ShopAppBalance ? ShopAppBalance.money(c) : "$" + Math.round(c / 100); };
    var dueHtml = due
      .slice(0, 8)
      .map(function (x) {
        var b = x.b;
        var bits = [];
        if (b.serviceName) bits.push(b.serviceName);
        bits.push(x.waiting ? "Awaiting deposit" + (x.cents ? " " + dueMoney(x.cents) : "") : dueMoney(x.cents) + " due");
        var past = !sameDay(b.start, now) && b.start < now;
        var meta = sameDay(b.start, now)
          ? "Today " + formatTime(b.start)
          : past ? b.start.toLocaleDateString("en-US", { month: "short", day: "numeric" }) + " · unpaid" : formatWhen(b.start);
        return rowHtml(b, { unread: !past, sub: bits.join(" · "), meta: meta, start: b.start, bookingId: b.id });
      })
      .join("");
    var dueHead = $("dueTitle");
    if (dueHead) {
      dueHead.textContent = "Balances due" + (due.length ? " · " + due.length + (dueTotal ? " · " + dueMoney(dueTotal) : "") : "");
    }
    paintList(
      "dueList",
      "dueEmpty",
      dueHtml,
      charter
        ? "Nothing owed. Trips with a balance or a deposit waiting show up here, today's departures first."
        : "Nothing owed. Appointments with a balance or a deposit waiting show up here, today's first."
    );

    var upcoming = occupying
      .filter(function (b) {
        return b.start >= tomorrow;
      })
      .sort(function (a, b) {
        return a.start - b.start;
      });

    var upcomingHtml = upcoming
      .slice(0, 8)
      .map(function (b) {
        var bits = [];
        if (b.serviceName) bits.push(b.serviceName);
        if (session.teamMode && b.assignedName) bits.push(b.assignedName);
        bits.push(STATUS_LABEL[b.status] || b.status);
        return rowHtml(b, {
          unread: false,
          sub: bits.join(" · "),
          meta: formatWhen(b.start),
          start: b.start,
        });
      })
      .join("");
    paintList(
      "upcomingList",
      "upcomingEmpty",
      upcomingHtml,
      "Nothing on the books after today. Next 7 days are open."
    );

    var setup = $("dashSetup");
    if (setup) {
      setup.classList.toggle("hidden", (calState.services || []).length > 0);
    }

    paintClock();
    paintDashCalendar();
  }

  /* ── Team: who's shown, each person's color, and the saved choice ── */

  function teamKey(b) {
    return b.assignedUid || "unassigned";
  }

  function teamRoster(session) {
    var list = (session.members || []).map(function (m, i) {
      return {
        key: m.uid || "m" + i,
        uid: m.uid || "",
        name: (m.displayName || m.firstName || "").trim() || "Staff",
        color: TEAM_COLORS[i % TEAM_COLORS.length],
      };
    });
    list.push({ key: "unassigned", uid: "", name: "Unassigned", color: UNASSIGNED_COLOR });
    return list;
  }

  function teamColor(session, key) {
    var hit = teamRoster(session).filter(function (r) { return r.key === key; })[0];
    return hit ? hit.color : UNASSIGNED_COLOR;
  }

  function teamStoreKey(session) {
    return "bkCalTeam:" + (session.tenantId || "");
  }

  function loadTeamChoice(session) {
    if (calState.team.loadedFor === session.tenantId) return;
    calState.team.loadedFor = session.tenantId;
    try {
      var saved = JSON.parse(localStorage.getItem(teamStoreKey(session)) || "{}");
      calState.team.hidden = saved.hidden || {};
      calState.team.weekMode = saved.weekMode === "time" ? "time" : "people";
    } catch (e) { /* private window: keep defaults */ }
  }

  function saveTeamChoice(session) {
    try {
      localStorage.setItem(teamStoreKey(session), JSON.stringify({ hidden: calState.team.hidden, weekMode: calState.team.weekMode }));
    } catch (e) { /* ignore */ }
  }

  function teamShown(key) {
    return !calState.team.hidden[key];
  }

  function paintTeamControls(session) {
    var wrap = $("calTeamWrap");
    var seg = $("calWeekMode");
    var legend = $("calLegend");
    var team = teamView(session);
    if (wrap) wrap.classList.toggle("hidden", !team);
    if (seg) {
      seg.classList.toggle("hidden", !team || calState.view !== "week");
      seg.querySelectorAll("[data-week-mode]").forEach(function (b) {
        b.classList.toggle("is-on", b.getAttribute("data-week-mode") === calState.team.weekMode);
      });
    }
    var roster = teamRoster(session).filter(function (r) { return r.key !== "unassigned"; });
    var hiddenCount = roster.filter(function (r) { return !teamShown(r.key); }).length;
    var btn = $("calTeam");
    if (btn) btn.textContent = (hiddenCount ? "Team · " + (roster.length - hiddenCount) + " of " + roster.length : "Team: everyone") + " ▾";
    var menu = $("calTeamMenu");
    if (menu) {
      menu.innerHTML =
        '<button type="button" class="app-pop-item" data-team-all="1">' + (hiddenCount ? "Show everyone" : "Everyone is shown") + "</button>" +
        teamRoster(session).map(function (r) {
          return '<label class="app-cal-team-opt"><input type="checkbox" data-team-key="' + esc(r.key) + '"' + (teamShown(r.key) ? " checked" : "") + ">" +
            '<i style="background:' + r.color + '"></i>' + esc(r.name) + "</label>";
        }).join("");
    }
    // A color key wherever people aren't already labeled as columns or rows.
    var showLegend = team && (calState.view === "month" || (calState.view === "week" && calState.team.weekMode === "time"));
    if (legend) {
      legend.classList.toggle("hidden", !showLegend);
      legend.innerHTML = showLegend ? teamRoster(session).filter(function (r) { return teamShown(r.key); }).map(function (r) {
        return '<span><i style="background:' + r.color + '"></i>' + esc(r.name) + "</span>";
      }).join("") : "";
    }
  }

  /** Team columns, colors, and the Team filter are for people who may see everyone's bookings (like the app). */
  function teamView(session) {
    if (!session || !session.teamMode) return false;
    return !!(session.isOwner || (global.ShopAppAccess && ShopAppAccess.can(session, "viewAllBookings")));
  }

  function staffColumns(session, dayBookings) {
    if (session.teamMode && !teamView(session)) {
      // Staff see their own calendar only.
      var me = session.user || {};
      return [{ key: me.uid || "me", name: me.displayName || session.firstName || "You", uid: me.uid || "" }];
    }
    if (!session.teamMode) {
      return [
        {
          key: "shop",
          name: session.firstName || session.shopName || "Shop",
          uid: session.ownerUid || "",
        },
      ];
    }
    var cols = (session.members || []).map(function (m) {
      var name = (m.displayName || m.firstName || "").trim() || "Staff";
      return { key: m.uid || name, name: name, uid: m.uid || "" };
    });
    if (!cols.length) {
      cols.push({
        key: "shop",
        name: session.firstName || session.shopName || "Shop",
        uid: session.ownerUid || "",
      });
    }
    var hasUnassigned = dayBookings.some(function (b) {
      return !b.assignedUid;
    });
    if (hasUnassigned) {
      cols.push({ key: "unassigned", name: "Unassigned", uid: "" });
    }
    var shown = cols.filter(function (c) { return teamShown(c.key); });
    return shown.length ? shown : cols.slice(0, 1);
  }

  function columnFor(booking, cols, teamMode) {
    if (!teamMode) return cols[0];
    if (booking.assignedUid) {
      var hit = cols.filter(function (c) {
        return c.uid && c.uid === booking.assignedUid;
      })[0];
      if (hit) return hit;
    }
    var unassigned = cols.filter(function (c) {
      return c.key === "unassigned";
    })[0];
    return unassigned || cols[0];
  }

  function hourLabel(h) {
    var d = new Date();
    d.setHours(h, 0, 0, 0);
    return d.toLocaleTimeString("en-US", { hour: "numeric" });
  }

  function startOfWeek(d) {
    var x = startOfDay(d);
    x.setDate(x.getDate() - x.getDay());
    return x;
  }

  function startOfMonth(d) {
    return new Date(d.getFullYear(), d.getMonth(), 1);
  }

  function isoDate(d) {
    var m = String(d.getMonth() + 1).padStart(2, "0");
    var day = String(d.getDate()).padStart(2, "0");
    return d.getFullYear() + "-" + m + "-" + day;
  }

  function formatSlotLabel(d) {
    return d.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
  }

  function phoneDigits(raw) {
    return String(raw || "").replace(/\D/g, "");
  }

  function formatPhone(raw) {
    var d = phoneDigits(raw);
    if (d.length === 11 && d.charAt(0) === "1") d = d.slice(1);
    if (d.length === 10) {
      return "(" + d.slice(0, 3) + ") " + d.slice(3, 6) + "-" + d.slice(6);
    }
    return String(raw || "").trim();
  }

  function last10Digits(raw) {
    var d = phoneDigits(raw);
    if (d.length === 11 && d.charAt(0) === "1") d = d.slice(1);
    return d.length >= 10 ? d.slice(-10) : d;
  }

  function e164US(raw) {
    var d = last10Digits(raw);
    return d.length === 10 ? "+1" + d : "";
  }

  function parseDepositAmount(raw) {
    var cleaned = String(raw || "")
      .replace(/[$,]/g, "")
      .trim();
    if (!cleaned) return null;
    var n = parseFloat(cleaned);
    if (!isFinite(n) || n <= 0) return null;
    return n;
  }

  function accessOf(session) {
    return (session && session.access) || {};
  }

  function shopRequiresDeposit(session) {
    var t = String(accessOf(session).confirmationType || "").toLowerCase();
    return t === "deposit_to_confirm" || t === "approve_and_deposit";
  }

  function shopCanSms(session) {
    return !!accessOf(session).canSendClientSms;
  }

  function customerDocId(email, phone) {
    var ten = last10Digits(phone);
    if (ten.length >= 10) return ten;
    var normalized = String(email || "")
      .trim()
      .toLowerCase();
    if (normalized) {
      return normalized.replace(/[^a-z0-9]+/g, "_").slice(0, 120);
    }
    return "c" + Date.now();
  }

  // Adds someone to Clients, only when asked. A client already filed under that phone or email is
  // left as they are, so a booking never renames them. Resolves to the client's id.
  function saveClientIfNew(session, name, email, phone) {
    var id = customerDocId(email, phone);
    var ref = firebase
      .firestore()
      .collection("tenants")
      .doc(session.tenantId)
      .collection("customers")
      .doc(id);
    return ref.get().then(function (snap) {
      if (snap.exists) return id;
      var data = {
        name: name,
        email: email,
        createdAt: firebase.firestore.FieldValue.serverTimestamp(),
        updatedAt: firebase.firestore.FieldValue.serverTimestamp(),
        totalAppointments: 0,
        vip: false,
      };
      if (phone) data.phone = phone;
      return ref.set(data).then(function () {
        return id;
      });
    });
  }

  // Saved clients offered while typing a new booking.
  function loadBookingClients(session) {
    if (!session || !session.tenantId) return;
    firebase
      .firestore()
      .collection("tenants")
      .doc(session.tenantId)
      .collection("customers")
      .get()
      .then(function (snap) {
        calState.clients = snap.docs.map(function (d) {
          var c = d.data() || {};
          return { id: d.id, name: String(c.name || ""), email: String(c.email || ""), phone: String(c.phone || "") };
        });
        // Opened from a chat: a number that's already saved counts as that client.
        var ten = last10Digits($("calNewPhone").value);
        if (!calState.pickedClientId && ten.length === 10) {
          var hit = calState.clients.filter(function (c) {
            return last10Digits(c.phone) === ten;
          })[0];
          if (hit) calState.pickedClientId = hit.id;
        }
        paintClientPicker();
      })
      .catch(function () {
        calState.clients = [];
      });
  }

  function paintClientPicker() {
    var box = $("calNewSuggest");
    if (!box) return;
    var picked = calState.pickedClientId;
    $("calNewSaved").classList.toggle("hidden", !picked);
    $("calNewSaveRow").classList.toggle("hidden", !!picked);
    var name = $("calNewName").value.trim().toLowerCase();
    var digits = $("calNewPhone").value.replace(/\D/g, "");
    var hits = picked
      ? []
      : (calState.clients || [])
          .filter(function (c) {
            return (
              (name && c.name.toLowerCase().indexOf(name) !== -1) ||
              (digits.length >= 4 && c.phone.replace(/\D/g, "").indexOf(digits) !== -1)
            );
          })
          .slice(0, 3);
    box.textContent = "";
    hits.forEach(function (c) {
      var btn = document.createElement("button");
      btn.type = "button";
      var title = document.createElement("span");
      title.textContent = c.name || formatPhone(c.phone) || c.email;
      var detail = document.createElement("em");
      detail.textContent = formatPhone(c.phone) || c.email;
      btn.appendChild(title);
      btn.appendChild(detail);
      btn.addEventListener("click", function () {
        calState.pickedClientId = c.id;
        $("calNewName").value = c.name;
        $("calNewEmail").value = c.email;
        $("calNewPhone").value = c.phone ? formatPhone(c.phone) : "";
        paintClientPicker();
        paintDepositUi();
        paintNewTextRow();
      });
      box.appendChild(btn);
    });
    box.classList.toggle("hidden", !hits.length);
  }

  function depositUiState(session) {
    var requires = shopRequiresDeposit(session);
    var studioSms = shopCanSms(session);
    var phoneEl = $("calNewPhone");
    var digits = last10Digits(phoneEl && phoneEl.value);
    var hasPhone = digits.length >= 10;
    var canSend = studioSms && hasPhone;
    var amount = parseDepositAmount($("calNewDepositAmt") && $("calNewDepositAmt").value);
    var amountOk = amount != null && amount >= 0.5;
    return {
      requires: requires,
      studioSms: studioSms,
      hasPhone: hasPhone,
      canSend: canSend,
      amount: amount,
      amountOk: amountOk,
      willSend: requires && canSend && amountOk,
      blocks: requires && studioSms && !amountOk,
    };
  }

  function paintDepositUi() {
    var session = calState.session;
    var wrap = $("calNewDeposit");
    if (!wrap) return;
    var requires = shopRequiresDeposit(session);
    wrap.classList.toggle("hidden", !requires);
    if (!requires) return;
    var state = depositUiState(session);
    var hint = $("calNewDepositHint");
    var amtEl = $("calNewDepositAmt");
    var amtRaw = amtEl ? String(amtEl.value || "").trim() : "";
    if (hint) {
      if (amtRaw && !state.amountOk) {
        hint.textContent = "Enter at least $0.50 to send a payment link.";
        hint.classList.add("is-bad");
      } else {
        hint.textContent =
          "Set the deposit for this appointment — it can differ from your default in Settings.";
        hint.classList.remove("is-bad");
      }
    }
    var cap = $("calNewDepositCaption");
    if (cap) {
      if (!state.studioSms) {
        cap.textContent =
          "Shop texting isn’t set up — confirm without sending a link.";
      } else if (!state.hasPhone) {
        cap.textContent =
          "Add a phone number. The deposit link will be texted on confirm.";
      } else if (!state.amountOk) {
        cap.textContent = "Enter a deposit amount to text the payment link.";
      } else {
        cap.textContent = "The client will be texted a payment link on confirm.";
      }
    }
    var will = $("calNewDepositWillSend");
    if (will) will.classList.toggle("hidden", !state.willSend);
  }

  /**
   * Makes a deposit link for a booking and texts it to the client.
   * Resolves { url, texted, error }: when the text can't go out (no phone, no texting, client unsubscribed),
   * the link still comes back so the shop can send it another way. Rejects only if the link can't be made.
   * opts: { serviceName, start, shopName }.
   */
  function sendDepositLink(requestId, name, phone, amount, opts) {
    opts = opts || {};
    var cents = Math.round(amount * 100);
    if (cents < 50) {
      return Promise.reject(new Error("Deposit must be at least $0.50 to send a payment link."));
    }
    var fns = firebase.app().functions(REGION);
    var dollars = cents % 100 ? (cents / 100).toFixed(2) : String(cents / 100);
    // Remember the amount so "Resend deposit link" asks for the same deposit.
    var session = opts.session || calState.session;
    if (session && session.tenantId) {
      firebase.firestore().collection("tenants").doc(session.tenantId).collection("bookingRequests").doc(requestId)
        .update({ depositRequestCents: cents }).catch(function () {});
    }
    return fns
      .httpsCallable("createDepositLink")({
        serviceAmountCents: cents,
        bookingRequestId: requestId,
        source: "web-booking-request",
        appVersion: "web",
      })
      .then(function (res) {
        var url = res && res.data && res.data.url;
        if (!url) throw new Error("Could not create the deposit link.");
        var to = e164US(phone);
        if (!to) return { url: url, texted: false, error: "This client has no phone number." };
        if (!shopCanSms(opts.session || calState.session)) return { url: url, texted: false, error: "Texting isn't set up for your shop." };
        var first = firstName(name);
        var what = opts.serviceName || "appointment";
        var whenText = opts.start ? " on " + formatWhen(opts.start).replace(" · ", " at ") : "";
        var shop = opts.shopName || shopLabel(opts.session || calState.session);
        var body = "Hi" + (first ? " " + first : "") + ", to hold your " + what + whenText + " with " + shop +
          ", pay the $" + dollars + " deposit here: " + url;
        return fns.httpsCallable("sendClientSms")({
          to: to,
          body: body,
          clientName: name,
          threadId: to,
          paymentKind: "deposit",
          amountCents: cents,
          paymentUrl: url,
          threadPreview: "Deposit · $" + dollars,
        }).then(function () {
          return { url: url, texted: true };
        }).catch(function (e) {
          var msg = String((e && e.message) || "");
          if (/opt|unsubscrib|stop/i.test(msg)) msg = "This client unsubscribed from texts (replied STOP).";
          return { url: url, texted: false, error: msg || "The text didn't send." };
        });
      });
  }

  /** Default deposit (dollars) for a booking: the service's own deposit when the shop sets one per service. */
  function defaultDepositFor(session, serviceId, serviceName) {
    var wf = (session && session.tenant && session.tenant.workflow) || {};
    if (wf.depositPerService === true) {
      var svc = (calState.services || []).filter(function (x) { return (serviceId && x.id === serviceId) || (!serviceId && x.name === serviceName); })[0];
      if (svc && svc.depositAmount > 0) return svc.depositAmount;
    }
    var amt = accessOf(session).depositAmount;
    return amt && amt > 0 ? amt : null;
  }

  function occupyingAll(session) {
    var charter = isCharter(session.tenant);
    return scoped(calState.bookings, session).filter(function (b) {
      return occupies(b.status, charter) && b.start;
    });
  }

  function clockLabel(h) {
    return String(h) + ":00";
  }

  /** Next clean 15-minute mark (6:33 → 6:45; 6:45:00 stays), same as the iPhone app. */
  function nowTimeValue() {
    var d = new Date();
    var exact = d.getSeconds() === 0 && d.getMilliseconds() === 0 && d.getMinutes() % 15 === 0;
    d.setSeconds(0, 0);
    if (!exact) d.setMinutes(Math.floor(d.getMinutes() / 15) * 15 + 15);
    return (
      String(d.getHours()).padStart(2, "0") +
      ":" +
      String(d.getMinutes()).padStart(2, "0")
    );
  }

  function paintClock() {
    var el = $("dashSub");
    if (!el) return;
    var now = new Date();
    el.textContent =
      now
        .toLocaleDateString("en-US", {
          weekday: "long",
          month: "short",
          day: "numeric",
        })
        .toUpperCase() +
      " · " +
      now.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
  }

  /* One color per service — same palette and pick as the iPhone app (ServiceColors.swift). */
  var SERVICE_COLORS = ["#C0644A", "#6F8F5E", "#5B7DA6", "#8A5A8C", "#C49A2C", "#3F8C88", "#C2607A", "#8B6F47", "#5E5BA6", "#8C8A3E"];

  function serviceColor(b) {
    var id = String((b && b.serviceId) || "").trim();
    var key = id || String((b && b.serviceName) || "").trim().toLowerCase();
    if (!key) return "";
    var hash = 0x811c9dc5;
    for (var i = 0; i < key.length; i++) {
      var cp = key.codePointAt(i);
      if (cp > 0xffff) i++;
      hash ^= cp;
      hash = Math.imul(hash, 0x01000193) >>> 0;
    }
    return SERVICE_COLORS[(hash >>> 0) % SERVICE_COLORS.length];
  }

  function svcStyle(b) {
    var c = serviceColor(b);
    return c ? "--svc:" + c + ";" : "";
  }

  function dashBlockHtml(b, extra) {
    var hold = b.status !== "confirmed";
    var startMin = b.start.getHours() * 60 + b.start.getMinutes();
    var windowStart = DASH_HOUR_START * 60;
    var windowEnd = (DASH_HOUR_START + DASH_HOUR_COUNT) * 60;
    var endMin = startMin + b.durationMinutes;
    if (endMin <= windowStart || startMin >= windowEnd) return "";
    var topMin = Math.max(startMin, windowStart) - windowStart;
    var visEnd = Math.min(endMin, windowEnd) - windowStart;
    var top = (topMin / 60) * DASH_HOUR_PX;
    var height = Math.max(28, ((visEnd - topMin) / 60) * DASH_HOUR_PX - 4);
    var sub = extra || b.serviceName || formatTime(b.start);
    return (
      '<button type="button" class="app-dash-block' +
      (hold ? " is-hold" : "") +
      (serviceColor(b) ? " has-svc" : "") +
      '" data-booking-id="' +
      esc(b.id) +
      '" style="' + svcStyle(b) + 'top:' +
      top +
      "px;height:" +
      height +
      'px">' +
      "<strong>" +
      esc(b.customerName) +
      "</strong><span>" +
      esc(sub) +
      "</span></button>"
    );
  }

  function nowLineHtml(day) {
    var now = new Date();
    if (!sameDay(day, now)) return "";
    var startMin = DASH_HOUR_START * 60;
    var endMin = (DASH_HOUR_START + DASH_HOUR_COUNT) * 60;
    var nowMin = now.getHours() * 60 + now.getMinutes();
    if (nowMin < startMin || nowMin > endMin) return "";
    var top = ((nowMin - startMin) / 60) * DASH_HOUR_PX;
    return (
      '<div class="app-dash-now" style="top:' +
      top +
      'px"><span class="app-dash-now-time">' +
      esc(
        now.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" })
      ) +
      '</span><span class="app-dash-now-dot"></span><span class="app-dash-now-line"></span><span class="app-dash-now-tag">now</span></div>'
    );
  }

  function paintDashDay(session, occupying, board) {
    var day = calState.day || startOfDay(new Date());
    occupying = occupying.filter(function (b) {
      return sameDay(b.start, day);
    });
    var hours = "";
    for (var h = 0; h < DASH_HOUR_COUNT; h++) {
      hours +=
        '<div class="app-dash-hour"><span>' +
        esc(clockLabel(DASH_HOUR_START + h)) +
        "</span><i></i></div>";
    }
    var blocks = occupying
      .map(function (b) {
        var extra = b.serviceName || formatTime(b.start);
        if (teamView(session) && b.assignedName) extra += " · " + b.assignedName;
        return dashBlockHtml(b, extra);
      })
      .join("");
    board.innerHTML =
      '<div class="app-dash-timeline" style="--cal-hour:' +
      DASH_HOUR_PX +
      "px;--hour-count:" +
      DASH_HOUR_COUNT +
      '"><div class="app-dash-hours">' +
      hours +
      '</div><div class="app-dash-lane">' +
      blocks +
      nowLineHtml(day) +
      "</div></div>";
  }

  function ensureDashScaffold(board) {
    if (board.querySelector("#dashCalHead") && board.querySelector("#dashCalGrid")) {
      return;
    }
    board.innerHTML =
      '<div class="app-cal-head" id="dashCalHead"></div>' +
      '<div class="app-cal-grid" id="dashCalGrid"></div>';
  }

  function paintDashEmpty(occupying) {
    var empty = $("dashCalEmpty");
    if (!empty) return;
    var day = calState.day || startOfDay(new Date());
    var todayCount = occupying.filter(function (b) {
      return sameDay(b.start, day);
    }).length;
    var show = dashView === "day" && todayCount === 0;
    empty.classList.toggle("hidden", !show);
  }

  function paintDashCalendar() {
    var session = calState.session;
    var board = $("dashCalBoard");
    if (!session || !board) return;
    if (!calState.day) calState.day = startOfDay(new Date());
    document.querySelectorAll("[data-dash-view]").forEach(function (btn) {
      btn.classList.toggle(
        "is-on",
        btn.getAttribute("data-dash-view") === dashView
      );
    });
    var occupying = occupyingAll(session);
    if (dashView === "day") {
      board.className = "app-dash-cal is-day";
      paintDashDay(session, occupying, board);
    } else {
      board.className =
        "app-dash-cal app-cal-board " +
        (dashView === "week" ? "is-week" : "is-month");
      ensureDashScaffold(board);
      board.style.setProperty("--cal-hour", (dashView === "week" ? 40 : HOUR_PX) + "px");
      board.style.setProperty("--hour-count", String(HOUR_COUNT));
      var head = $("dashCalHead");
      var grid = $("dashCalGrid");
      if (dashView === "week") paintWeek(session, occupying, board, head, grid);
      else paintMonth(session, occupying, board, head, grid);
    }
    paintDashEmpty(occupying);
  }

  function openNewSheet(opts) {
    calState.walkIn = !!(opts && opts.walkIn);
    loadServices(calState.session).finally(function () {
      setSheetOpen(true);
      var c = opts && opts.client;
      if (c) {
        // "Book appointment" from a client profile fills in who it's for.
        if ($("calNewName")) $("calNewName").value = c.name || "";
        if ($("calNewEmail")) $("calNewEmail").value = c.email || "";
        if ($("calNewPhone")) $("calNewPhone").value = c.phone || "";
        calState.pickedClientId = c.id || "";
        paintClientPicker();
        paintNewTextRow();
      }
    });
  }

  function occupyingFiltered(session) {
    var charter = isCharter(session.tenant);
    return scoped(calState.bookings, session).filter(function (b) {
      if (!occupies(b.status, charter) || !b.start) return false;
      if (calState.serviceFilter && b.serviceName !== calState.serviceFilter) return false;
      if (teamView(session) && !teamShown(teamKey(b))) return false;
      return true;
    });
  }

  function serviceNames(session) {
    var names = {};
    scoped(calState.bookings, session).forEach(function (b) {
      if (b.serviceName) names[b.serviceName] = true;
    });
    (calState.services || []).forEach(function (s) {
      if (s.name) names[s.name] = true;
    });
    return Object.keys(names).sort(function (a, b) {
      return a.localeCompare(b);
    });
  }

  function blockHtml(b, extra) {
    var hold = b.status !== "confirmed";
    var startMin = b.start.getHours() * 60 + b.start.getMinutes();
    var windowStart = HOUR_START * 60;
    var windowEnd = (HOUR_START + HOUR_COUNT) * 60;
    var endMin = startMin + b.durationMinutes;
    if (endMin <= windowStart || startMin >= windowEnd) return "";
    var topMin = Math.max(startMin, windowStart) - windowStart;
    var visEnd = Math.min(endMin, windowEnd) - windowStart;
    var top = (topMin / 60) * HOUR_PX;
    var height = Math.max(28, ((visEnd - topMin) / 60) * HOUR_PX - 4);
    var sub = extra || b.serviceName || formatTime(b.start);
    var session = calState.session;
    var member = session && teamView(session) ? "--member:" + teamColor(session, teamKey(b)) + ";" : "";
    return (
      '<button type="button" class="app-cal-block' +
      (member ? " has-member" : "") +
      (hold ? " is-hold" : "") +
      (serviceColor(b) ? " has-svc" : "") +
      '" data-booking-id="' +
      esc(b.id) +
      '" style="' + member + svcStyle(b) + "top:" +
      top +
      "px;height:" +
      height +
      'px">' +
      "<strong>" +
      esc(b.customerName) + replyMark(b) + dueMark(b) +
      "</strong><span>" +
      esc(sub) +
      "</span></button>"
    );
  }

  function servicePriceFor(b) {
    var list = calState.services || [];
    var svc = list.filter(function (x) { return (b.serviceId && x.id === b.serviceId) || (!b.serviceId && x.name === b.serviceName); })[0];
    return svc ? svc.priceCents : 0;
  }

  function dueMark(b) {
    if (!global.ShopAppBalance || !b.raw) return "";
    var t = ShopAppBalance.tags(b.raw, b.status, servicePriceFor(b));
    var html = t.deposit ? ' <i class="app-cal-due is-paid" title="Deposit taken">' + esc(ShopAppBalance.money(t.deposit)) + " deposit</i>" : "";
    if (t.due) html += ' <i class="app-cal-due" title="Balance still to pay">' + esc(ShopAppBalance.money(t.due)) + " due</i>";
    else if (t.paidInFull) html += ' <i class="app-cal-due is-paid">Paid in full</i>';
    return html;
  }

  function paintPay(booking, fromSnapshot) {
    var host = $("calDetailPay");
    if (!host || !global.ShopAppBalance || !booking) return;
    if (fromSnapshot && ShopAppBalance.isEditing(booking.id)) return;
    var session = calState.session;
    var uid = session && session.user && session.user.uid;
    ShopAppBalance.render({
      host: host,
      id: booking.id,
      raw: booking.raw || {},
      status: booking.status,
      booking: booking,
      session: session,
      servicePriceCents: servicePriceFor(booking),
      may: mayManageBookings(session) || (!!uid && booking.assignedUid === uid),
      canText: shopCanSms(session),
      shopName: shopLabel(session),
      whenText: booking.start ? formatWhen(booking.start).replace(" · ", " at ") : "",
      defaultDepositCents: Math.round((defaultDepositFor(session, booking.serviceId, booking.serviceName) || 0) * 100),
      resendDeposit: function (cents) {
        return sendDepositLink(booking.id, booking.customerName, booking.customerPhone, cents / 100, { serviceName: booking.serviceName, start: booking.start });
      },
    });
  }

  function replyMark(b) {
    if (b.noShow) return ' <i class="app-cal-reply is-noshow" title="No-show">✕</i>';
    if (b.reminderReply === "confirmed") return ' <i class="app-cal-reply is-ok" title="Client confirmed">✓</i>';
    if (b.reminderReply === "reschedule") return ' <i class="app-cal-reply is-resched" title="Wants to reschedule">↻</i>';
    return "";
  }

  function timesHtml() {
    var times = '<div class="app-cal-times">';
    for (var h = 0; h < HOUR_COUNT; h++) {
      times += "<span>" + esc(hourLabel(HOUR_START + h)) + "</span>";
    }
    return times + "</div>";
  }

  function paintDay(session, occupying, board, head, grid) {
    var day = calState.day;
    occupying = occupying.filter(function (b) {
      return sameDay(b.start, day);
    });
    var cols = staffColumns(session, occupying);
    board.style.setProperty("--staff-count", String(cols.length));
    var headHtml = "<span></span>";
    cols.forEach(function (c) {
      headHtml += "<span>" + esc(c.name) + "</span>";
    });
    head.innerHTML = headHtml;
    var colHtml = cols
      .map(function (c) {
        var blocks = occupying
          .filter(function (b) {
            return columnFor(b, cols, teamView(session)) === c;
          })
          .map(function (b) {
            return blockHtml(b);
          })
          .join("");
        return '<div class="app-cal-col" data-col-day="' + isoDate(day) + '" data-col-uid="' + esc(c.uid || "") +
          '" data-col-key="' + esc(c.key) + '">' + blockedHtmlFor(day) + blocks + "</div>";
      })
      .join("");
    grid.innerHTML = timesHtml() + colHtml;
  }

  /** Team week: a row per person, a column per day, appointments as chips. */
  function paintTeamWeek(session, occupying, board, head, grid) {
    var start = startOfWeek(calState.day);
    var days = [];
    for (var i = 0; i < 7; i++) {
      var d = new Date(start);
      d.setDate(start.getDate() + i);
      days.push(d);
    }
    var today = startOfDay(new Date());
    head.innerHTML = "<span>Team</span>" + days.map(function (d) {
      return '<span class="' + (sameDay(d, today) ? "is-today" : "") + '">' +
        esc(d.toLocaleDateString("en-US", { weekday: "short" }) + " " + d.getDate()) + "</span>";
    }).join("");
    var weekEnd = new Date(days[6]);
    weekEnd.setDate(weekEnd.getDate() + 1);
    var inWeek = occupying.filter(function (b) {
      return b.start >= days[0] && b.start < weekEnd;
    });
    var roster = teamRoster(session).filter(function (r) {
      if (!teamShown(r.key)) return false;
      if (r.key !== "unassigned") return true;
      return inWeek.some(function (b) { return !b.assignedUid; });
    });
    grid.innerHTML = roster.map(function (r) {
      var mine = inWeek.filter(function (b) { return teamKey(b) === r.key; });
      var row = '<div class="app-cal-tw-name"><i style="background:' + r.color + '"></i><span><strong>' + esc(r.name) +
        "</strong><em>" + (mine.length === 1 ? "1 appointment" : mine.length + " appointments") + "</em></span></div>";
      days.forEach(function (d) {
        var chips = mine.filter(function (b) { return sameDay(b.start, d); })
          .sort(function (a, b) { return a.start - b.start; })
          .map(function (b) {
            return '<button type="button" class="app-cal-tw-chip' + (b.status !== "confirmed" ? " is-hold" : "") +
              (serviceColor(b) ? " has-svc" : "") +
              '" style="--member:' + r.color + ";" + svcStyle(b) + '" data-booking-id="' + esc(b.id) + '"><time>' + esc(formatTime(b.start)) +
              "</time><span>" + esc(b.customerName) + replyMark(b) + dueMark(b) + (b.serviceName ? " · " + esc(b.serviceName) : "") + "</span></button>";
          }).join("");
        row += '<div class="app-cal-tw-cell' + (sameDay(d, today) ? " is-today" : "") + '" data-cal-day="' + isoDate(d) +
          '" data-col-day="' + isoDate(d) + '" data-col-uid="' + esc(r.key === "unassigned" ? "" : r.key) + '" data-col-key="' + esc(r.key) + '">' +
          blockedChipsFor(d) + chips + "</div>";
      });
      return row;
    }).join("") || '<p class="app-empty">Pick at least one person in the Team menu.</p>';
  }

  function paintWeek(session, occupying, board, head, grid) {
    if (teamView(session) && calState.team.weekMode === "people") {
      paintTeamWeek(session, occupying, board, head, grid);
      return;
    }
    var start = startOfWeek(calState.day);
    board.style.setProperty("--staff-count", "7");
    var headHtml = "<span></span>";
    var days = [];
    for (var i = 0; i < 7; i++) {
      var d = new Date(start);
      d.setDate(start.getDate() + i);
      days.push(d);
      headHtml +=
        "<span>" +
        esc(
          d.toLocaleDateString("en-US", { weekday: "short" }) +
            " " +
            d.getDate()
        ) +
        "</span>";
    }
    head.innerHTML = headHtml;
    var colHtml = days
      .map(function (d) {
        var blocks = occupying
          .filter(function (b) {
            return sameDay(b.start, d);
          })
          .map(function (b) {
            var extra = b.serviceName || formatTime(b.start);
            if (teamView(session) && b.assignedName) extra += " · " + b.assignedName;
            return blockHtml(b, extra);
          })
          .join("");
        return '<div class="app-cal-col" data-col-day="' + isoDate(d) + '">' + blockedHtmlFor(d) + blocks + "</div>";
      })
      .join("");
    grid.innerHTML = timesHtml() + colHtml;
  }

  function paintMonth(session, occupying, board, head, grid) {
    var month = startOfMonth(calState.day);
    var firstWeekday = month.getDay();
    var lastDate = new Date(month.getFullYear(), month.getMonth() + 1, 0).getDate();
    var byDay = {};
    occupying.forEach(function (b) {
      if (b.start.getMonth() !== month.getMonth() || b.start.getFullYear() !== month.getFullYear()) {
        return;
      }
      var key = isoDate(b.start);
      if (!byDay[key]) byDay[key] = [];
      byDay[key].push(b);
    });
    loadMyDaysOff(session);
    var symbols = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
    head.innerHTML = symbols
      .map(function (s) {
        return "<span>" + s + "</span>";
      })
      .join("");
    var cells = "";
    var leading = firstWeekday;
    var startPad = new Date(month);
    startPad.setDate(1 - leading);
    var total = leading + lastDate;
    var rows = Math.ceil(total / 7) * 7;
    var today = startOfDay(new Date());
    for (var i = 0; i < rows; i++) {
      var d = new Date(startPad);
      d.setDate(startPad.getDate() + i);
      var inMonth = d.getMonth() === month.getMonth();
      var key = isoDate(d);
      var events = byDay[key] || [];
      var cls = "app-cal-mday";
      if (!inMonth) cls += " is-out";
      if (sameDay(d, today)) cls += " is-today";
      if (sameDay(d, calState.day)) cls += " is-on";
      var closed = isDayClosed(d);
      if (closed) cls += " is-closed";
      var bars = events
        .slice(0, 3)
        .map(function (b) {
          var memberColor = teamView(session) ? "--member:" + teamColor(session, teamKey(b)) + ";" : "";
          var member = memberColor || svcStyle(b) ? ' style="' + memberColor + svcStyle(b) + '"' : "";
          return (
            '<span class="app-cal-pill' +
            (memberColor ? " has-member" : "") +
            (serviceColor(b) ? " has-svc" : "") +
            (b.status !== "confirmed" ? " is-hold" : "") +
            '"' + member + ' data-booking-id="' +
            esc(b.id) +
            '">' +
            esc(b.customerName) + replyMark(b) + dueMark(b) +
            "</span>"
          );
        })
        .join("");
      if (events.length > 3) {
        bars += '<span class="app-cal-more">+' + (events.length - 3) + " more</span>";
      }
      cells +=
        '<button type="button" class="' +
        cls +
        '" data-cal-day="' +
        key +
        '" data-col-day="' +
        key +
        '"' + (closed ? ' title="Closed"' : "") + '><span class="app-cal-mnum">' +
        d.getDate() +
        '</span><span class="app-cal-mbars">' +
        bars +
        "</span></button>";
    }
    grid.innerHTML = cells;
  }

  function paintDateLabel() {
    var dateEl = $("calDate");
    var prev = $("calPrev");
    var next = $("calNext");
    if (!dateEl || !calState.day) return;
    var day = calState.day;
    if (calState.view === "week") {
      var start = startOfWeek(day);
      var end = new Date(start);
      end.setDate(start.getDate() + 6);
      dateEl.textContent =
        start.toLocaleDateString("en-US", { month: "short", day: "numeric" }) +
        " – " +
        end.toLocaleDateString("en-US", {
          month: "short",
          day: "numeric",
          year: "numeric",
        });
      if (prev) prev.setAttribute("aria-label", "Previous week");
      if (next) next.setAttribute("aria-label", "Next week");
    } else if (calState.view === "month") {
      dateEl.textContent = day.toLocaleDateString("en-US", {
        month: "long",
        year: "numeric",
      });
      if (prev) prev.setAttribute("aria-label", "Previous month");
      if (next) next.setAttribute("aria-label", "Next month");
    } else {
      dateEl.textContent = day.toLocaleDateString("en-US", {
        weekday: "long",
        month: "long",
        day: "numeric",
        year: "numeric",
      });
      if (prev) prev.setAttribute("aria-label", "Previous day");
      if (next) next.setAttribute("aria-label", "Next day");
    }
    document.querySelectorAll("[data-cal-view]").forEach(function (btn) {
      btn.classList.toggle("is-on", btn.getAttribute("data-cal-view") === calState.view);
    });
    var serviceBtn = $("calService");
    if (serviceBtn) {
      serviceBtn.textContent = calState.serviceFilter
        ? calState.serviceFilter + " ▾"
        : "Service ▾";
      serviceBtn.classList.toggle("is-filtered", !!calState.serviceFilter);
    }
  }

  function paintServiceMenu(session) {
    var menu = $("calServiceMenu");
    if (!menu) return;
    var names = serviceNames(session);
    var html =
      '<button type="button" data-service=""' +
      (calState.serviceFilter ? "" : ' class="is-on"') +
      ">All services</button>";
    names.forEach(function (name) {
      html +=
        '<button type="button" data-service="' +
        esc(name) +
        '"' +
        (calState.serviceFilter === name ? ' class="is-on"' : "") +
        ">" +
        esc(name) +
        "</button>";
    });
    menu.innerHTML = html;
  }

  function paintCalendar() {
    var session = calState.session;
    var board = $("calBoard");
    var head = $("calHead");
    var grid = $("calGrid");
    if (!session || !board || !head || !grid) return;
    if (!calState.day) calState.day = startOfDay(new Date());
    loadTeamChoice(session);
    var teamWeek = teamView(session) && calState.view === "week" && calState.team.weekMode === "people";
    board.classList.toggle("is-week", calState.view === "week" && !teamWeek);
    board.classList.toggle("is-teamweek", teamWeek);
    board.classList.toggle("is-month", calState.view === "month");
    paintTeamControls(session);
    board.style.setProperty("--cal-hour", HOUR_PX + "px");
    board.style.setProperty("--hour-count", String(HOUR_COUNT));
    paintDateLabel();
    paintServiceMenu(session);
    var occupying = occupyingFiltered(session);
    if (calState.view === "week") paintWeek(session, occupying, board, head, grid);
    else if (calState.view === "month") paintMonth(session, occupying, board, head, grid);
    else paintDay(session, occupying, board, head, grid);
    paintDashCalendar();
  }

  function shiftRange(dir) {
    if (!calState.day) calState.day = startOfDay(new Date());
    var next = new Date(calState.day);
    if (calState.view === "week") {
      next.setDate(next.getDate() + dir * 7);
    } else if (calState.view === "month") {
      var keep = next.getDate();
      next.setDate(1);
      next.setMonth(next.getMonth() + dir);
      var last = new Date(next.getFullYear(), next.getMonth() + 1, 0).getDate();
      next.setDate(Math.min(keep, last));
    } else {
      next.setDate(next.getDate() + dir);
    }
    calState.day = startOfDay(next);
    paintCalendar();
  }

  function closePops() {
    var menu = $("calServiceMenu");
    var btn = $("calService");
    if (menu) menu.classList.add("hidden");
    if (btn) btn.setAttribute("aria-expanded", "false");
    var tmenu = $("calTeamMenu");
    var tbtn = $("calTeam");
    if (tmenu) tmenu.classList.add("hidden");
    if (tbtn) tbtn.setAttribute("aria-expanded", "false");
    var nmenu = $("calNewMenu");
    var nbtn = $("calNew");
    if (nmenu) nmenu.classList.add("hidden");
    if (nbtn) nbtn.setAttribute("aria-expanded", "false");
  }

  function togglePop(btnId, menuId) {
    var menu = $(menuId);
    var btn = $(btnId);
    if (!menu || !btn) return;
    var open = menu.classList.contains("hidden");
    closePops();
    if (open) {
      menu.classList.remove("hidden");
      btn.setAttribute("aria-expanded", "true");
    }
  }

  function setSheetOpen(open) {
    if (open) setDetailOpen(false);
    var sheet = $("calSheet");
    var scrim = $("calSheetScrim");
    if (sheet) sheet.classList.toggle("hidden", !open);
    if (scrim) scrim.classList.toggle("hidden", !open);
    if (open) {
      fillNewForm();
      if ($("calNewText")) $("calNewText").checked = true;
      if ($("calNewTextRow")) delete $("calNewTextRow").dataset.touched;
      paintNewTextRow();
      var name = $("calNewName");
      if (name) name.focus();
    }
  }

  function durationLabel(mins) {
    var n = Number(mins) || 0;
    if (n <= 0) return "";
    if (n % 60 === 0) {
      var h = n / 60;
      return h === 1 ? "1 hr" : h + " hrs";
    }
    return n + " min";
  }

  function detailRow(label, value) {
    if (!value) return "";
    return (
      '<div class="app-detail-row"><dt>' +
      esc(label) +
      "</dt><dd>" +
      esc(value) +
      "</dd></div>"
    );
  }

  function bookingById(id) {
    var list = calState.bookings || [];
    return list.filter(function (b) {
      return b.id === id;
    })[0];
  }

  function setDetailOpen(open, booking) {
    calState.detailId = open && booking ? booking.id : null;
    calState.detailBusy = false;
    showDetailMode("view");
    var sheet = $("calDetailSheet");
    var scrim = $("calDetailScrim");
    if (sheet) sheet.classList.toggle("hidden", !open);
    if (scrim) scrim.classList.toggle("hidden", !open);
    if (!open || !booking) return;
    var title = $("calDetailTitle");
    if (title) title.textContent = booking.customerName || "Appointment";
    var status = $("calDetailStatus");
    if (status) {
      status.textContent = booking.noShow ? "No-show" : (STATUS_LABEL[booking.status] || booking.status || "");
      status.classList.toggle("hidden", !status.textContent);
    }
    var when = "";
    if (booking.start) {
      when = formatWhen(booking.start);
      var dur = durationLabel(booking.durationMinutes);
      if (dur) when += " · " + dur;
    }
    var list = $("calDetailList");
    if (list) {
      list.innerHTML =
        detailRow("Service", booking.serviceName) +
        detailRow("When", when) +
        detailRow("Staff", booking.assignedName) +
        detailRow("Email", booking.customerEmail) +
        detailRow("Phone", booking.customerPhone) +
        detailRow("Notes", booking.notes) +
        detailRow("Client reply", booking.reminderReply === "confirmed" ? "Confirmed ✓ (replied C)" :
          booking.reminderReply === "reschedule" ? "Wants to reschedule (replied R)" : "");
    }
    paintDetailActions(booking);
    paintPay(booking);
  }

  /* ---------- Edit / cancel / delete an appointment ---------- */

  var LIVE_STATUSES = ["new", "pending", "pending_consultation", "pending_deposit", "pending_payment", "confirmed"];

  function mayManageBookings(session) {
    return !!(session && (session.isOwner || (global.ShopAppAccess && ShopAppAccess.can(session, "approveRequests"))));
  }

  function detailBooking() {
    return calState.detailId ? bookingById(calState.detailId) : null;
  }

  function firstName(name) {
    var n = String(name || "").trim().split(/\s+/)[0];
    return n && n !== "Client" ? n : "";
  }

  function shopLabel(session) {
    return (session && (session.shopName || (session.tenant && session.tenant.businessName))) || "us";
  }

  function canTextClient(session, booking) {
    return !!(session && booking && shopCanSms(session) && e164US(booking.customerPhone));
  }

  function showDetailMode(mode) {
    var view = $("calDetailView");
    var form = $("calEditForm");
    if (view) view.classList.toggle("hidden", mode === "edit");
    if (form) form.classList.toggle("hidden", mode !== "edit");
    var box = $("calConfirmBox");
    var confirmActions = $("calConfirmActions");
    var actions = $("calDetailActions");
    var confirming = mode === "cancel" || mode === "delete";
    if (box) box.classList.toggle("hidden", !confirming);
    if (confirmActions) confirmActions.classList.toggle("hidden", !confirming);
    if (actions) actions.classList.toggle("hidden", confirming);
    calState.detailMode = mode;
    ["calDetailError", "calEditError"].forEach(function (id) {
      var el = $(id);
      if (el) el.classList.add("hidden");
    });
  }

  function paintDetailActions(booking) {
    var session = calState.session;
    var may = mayManageBookings(session);
    var charter = session ? isCharter(session.tenant) : false;
    var live = booking && LIVE_STATUSES.indexOf(booking.status) !== -1;
    var edit = $("calDetailEdit");
    var cancel = $("calDetailCancelAppt");
    var del = $("calDetailDelete");
    if (edit) edit.classList.toggle("hidden", !(may && live));
    if (cancel) cancel.classList.toggle("hidden", !(may && live));
    // Charter trips hold boat slots on the server, and paid bookings keep their payment record: cancel those instead.
    if (del) del.classList.toggle("hidden", !(may && booking && !booking.paid && !charter));
    // No-show: only for appointments that have already started.
    var noShow = $("calDetailNoShow");
    if (noShow) {
      var started = booking && booking.start && booking.start <= new Date();
      var showable = booking && NO_SHOW_STATUSES.indexOf(booking.status) !== -1;
      noShow.classList.toggle("hidden", !(may && started && showable));
      noShow.textContent = booking && booking.noShow ? "Undo no-show" : "Mark no-show";
    }
  }

  var NO_SHOW_STATUSES = ["confirmed", "completed", "pending_deposit", "pending_payment"];

  function toggleNoShow() {
    var booking = detailBooking();
    if (!booking || calState.detailBusy || !calState.col) return;
    calState.detailBusy = true;
    setDetailButtonsDisabled(true);
    var next = !booking.noShow;
    calState.col.doc(booking.id).update({
      noShowAt: next ? firebase.firestore.FieldValue.serverTimestamp() : firebase.firestore.FieldValue.delete(),
      updatedAt: firebase.firestore.FieldValue.serverTimestamp(),
    }).then(function () {
      calState.detailBusy = false;
      setDetailButtonsDisabled(false);
      booking.noShow = next;
      setDetailOpen(true, booking);
      paintCalendar();
    }).catch(function () {
      detailFail("calDetailError", "Couldn't save that. Check your connection and try again.");
    });
  }

  function detailFail(id, msg) {
    calState.detailBusy = false;
    setDetailButtonsDisabled(false);
    var el = $(id);
    if (el) {
      el.textContent = msg;
      el.classList.remove("hidden");
    }
  }

  function setDetailButtonsDisabled(on) {
    ["calDetailEdit", "calDetailCancelAppt", "calDetailDelete", "calDetailNoShow", "calDetailDone", "calDetailClose",
      "calConfirmBack", "calConfirmGo", "calEditBack", "calEditSave"].forEach(function (id) {
      var el = $(id);
      if (el) el.disabled = !!on;
    });
  }

  function sendBookingText(booking, body, preview) {
    var to = e164US(booking.customerPhone);
    if (!to) return Promise.resolve();
    return firebase.app().functions(REGION).httpsCallable("sendClientSms")({
      to: to,
      body: body,
      clientName: booking.customerName,
      threadId: to,
      threadPreview: preview,
    });
  }

  function finishDetailAction() {
    calState.detailBusy = false;
    setDetailButtonsDisabled(false);
    setDetailOpen(false);
    refreshBookings();
  }

  function openEditForm() {
    var booking = detailBooking();
    var session = calState.session;
    if (!booking || !session) return;
    var charter = isCharter(session.tenant);
    $("calEditServiceLabel").textContent = charter ? "Trip" : "Service";
    var svc = $("calEditService");
    var services = calState.services || [];
    var known = services.some(function (s) { return s.id === booking.serviceId; });
    var opts = services.map(function (s) {
      return '<option value="' + esc(s.id) + '"' + (s.id === booking.serviceId ? " selected" : "") + ">" + esc(s.name) + "</option>";
    });
    if (!known) {
      // Keep a service that was removed or renamed since this was booked.
      opts.unshift('<option value="" selected>' + esc(booking.serviceName || "Current service") + "</option>");
    }
    svc.innerHTML = opts.join("");
    svc.disabled = charter;
    var start = booking.start || new Date();
    $("calEditDate").value = isoDate(start);
    $("calEditTime").value = String(start.getHours()).padStart(2, "0") + ":" + String(start.getMinutes()).padStart(2, "0");
    var staffRow = $("calEditStaffRow");
    var staff = $("calEditStaff");
    if (teamView(session)) {
      staffRow.classList.remove("hidden");
      staff.innerHTML = (session.members || []).map(function (m) {
        var uid = m.uid || "";
        var label = (m.displayName || m.firstName || "").trim() || "Staff";
        return '<option value="' + esc(uid) + '"' + (uid === booking.assignedUid ? " selected" : "") + ">" + esc(label) + "</option>";
      }).join("");
    } else {
      staffRow.classList.add("hidden");
      staff.innerHTML = "";
    }
    $("calEditNotes").value = booking.notes || "";
    var first = firstName(booking.customerName);
    $("calEditNotifyLabel").textContent = "Text " + (first || "the client") + " the new time";
    $("calEditNotify").checked = true;
    syncEditNotify();
    showDetailMode("edit");
  }

  function editedStart() {
    var dateVal = $("calEditDate").value;
    var timeVal = $("calEditTime").value;
    if (!dateVal || !timeVal) return null;
    var parts = timeVal.split(":");
    var d = new Date(dateVal + "T00:00:00");
    d.setHours(parseInt(parts[0], 10), parseInt(parts[1], 10), 0, 0);
    return isNaN(d.getTime()) ? null : d;
  }

  /** The "text the new time" option only shows when the time actually changes and texting is set up. */
  function syncEditNotify() {
    var booking = detailBooking();
    var row = $("calEditNotifyRow");
    if (!row || !booking) return;
    var start = editedStart();
    var moved = !!(start && booking.start && start.getTime() !== booking.start.getTime());
    var charter = calState.session ? isCharter(calState.session.tenant) : false;
    row.classList.toggle("hidden", !(moved && !charter && booking.status === "confirmed" && canTextClient(calState.session, booking)));
  }

  function saveEdit(ev) {
    ev.preventDefault();
    if (calState.detailBusy) return;
    var booking = detailBooking();
    var session = calState.session;
    if (!booking || !session || !calState.col) return;
    var charter = isCharter(session.tenant);
    var start = editedStart();
    if (!start) return detailFail("calEditError", "Pick a date and time.");
    var serviceId = $("calEditService").value;
    var service = (calState.services || []).filter(function (s) { return s.id === serviceId; })[0] || null;
    var staffUid = teamView(session) ? $("calEditStaff").value : booking.assignedUid || session.ownerUid || session.user.uid;
    var member = memberForUid(session, staffUid);
    if (!member.uid) return detailFail("calEditError", "Choose a staff member.");
    var notes = $("calEditNotes").value.trim();
    var moved = !booking.start || start.getTime() !== booking.start.getTime();
    var notifyRow = $("calEditNotifyRow");
    var notify = moved && notifyRow && !notifyRow.classList.contains("hidden") && $("calEditNotify").checked;
    calState.detailBusy = true;
    setDetailButtonsDisabled(true);
    var saveBtn = $("calEditSave");
    saveBtn.textContent = "Saving…";

    applyBookingChange(booking, { start: start, member: member, service: service, notes: notes }, notify)
      .then(function (result) {
        saveBtn.textContent = "Save changes";
        if (result === "text-failed") {
          calState.detailBusy = false;
          setDetailButtonsDisabled(false);
          showDetailMode("view");
          detailFail("calDetailError", "Saved, but the text to the client didn't send. You can message them from Messages.");
          refreshBookings();
          return;
        }
        calState.day = startOfDay(start);
        finishDetailAction();
      })
      .catch(function (e) {
        saveBtn.textContent = "Save changes";
        detailFail("calEditError", (e && e.message) || "Could not save the changes.");
      });
  }

  /**
   * Saves a moved / edited appointment (same writes as the iPhone app's reschedule), then optionally
   * texts the client. Resolves "text-failed" when the change saved but the text didn't send.
   */
  function applyBookingChange(booking, change, notify) {
    var session = calState.session;
    var charter = isCharter(session.tenant);
    var start = change.start;
    var member = change.member;
    var service = change.service || null;
    var notes = change.notes != null ? change.notes : booking.notes || "";
    var duration = service ? service.durationMinutes : booking.durationMinutes;
    var preferred = formatSlotLabel(start);

    var saved;
    if (charter) {
      saved = firebase.app().functions(REGION).httpsCallable("syncCharterBookingSlot")({
        requestId: booking.id,
        scheduledDate: isoDate(start),
        scheduledStartMin: start.getHours() * 60 + start.getMinutes(),
        preferredTime: preferred,
        durationMinutes: duration,
        assignedMemberUid: member.uid,
        assignedMemberName: member.displayName,
        assignedMemberEmail: member.email,
        notes: notes || null,
        boatId: booking.boatId || null,
      }).then(function () {
        return calState.col.doc(booking.id).update({ notes: notes || "" });
      });
    } else {
      var patch = {
        requestedStartTime: firebase.firestore.Timestamp.fromDate(start),
        preferredTime: preferred,
        durationMinutes: duration,
        assignedMemberUid: member.uid,
        assignedMemberName: member.displayName,
        assignedMemberEmail: member.email,
        notes: notes || "",
        updatedAt: firebase.firestore.FieldValue.serverTimestamp(),
      };
      if (!booking.start || start.getTime() !== booking.start.getTime()) {
        // New time: the old C / R answer no longer applies, and the next reminder is for the new time.
        patch.clientConfirmedAt = firebase.firestore.FieldValue.delete();
        patch.rescheduleRequestedAt = firebase.firestore.FieldValue.delete();
      }
      if (service) {
        patch.serviceId = service.id;
        patch.serviceSlug = service.slug || "";
        patch.serviceName = service.name;
      }
      saved = calState.col.doc(booking.id).update(patch);
    }

    return saved.then(function () {
      if (!notify) return null;
      var first = firstName(booking.customerName);
      var svcName = (service && service.name) || booking.serviceName || "appointment";
      var body = "Hi" + (first ? " " + first : "") + ", your " + svcName + " with " + shopLabel(session) +
        " has moved to " + formatWhen(start).replace(" · ", " at ") + ". Reply here if that time doesn't work.";
      return sendBookingText(booking, body, "Rescheduled · " + formatWhen(start)).catch(function () {
        // The change is saved; only the text failed.
        return "text-failed";
      });
    });
  }

  /* ---------- Blocked time (shop-wide; online booking skips these) ---------- */

  function minLabel(min) {
    var d = new Date();
    d.setHours(Math.floor(min / 60), min % 60, 0, 0);
    return formatTime(d);
  }

  function hhmm(min) {
    return String(Math.floor(min / 60)).padStart(2, "0") + ":" + String(min % 60).padStart(2, "0");
  }

  function blockedRangesOn(day) {
    var tenant = (calState.session && calState.session.tenant) || {};
    var ymd = isoDate(day);
    var list = Array.isArray(tenant.blockedTimeRanges) ? tenant.blockedTimeRanges : [];
    return list.filter(function (r) {
      return r && String(r.date || r.dateYmd || "") === ymd;
    }).map(function (r) {
      var a = Number(r.startMin != null ? r.startMin : r.startMinutes) || 0;
      var b = Number(r.endMin != null ? r.endMin : r.endMinutes) || a + 60;
      return { id: String(r.id || ""), date: ymd, startMin: a, endMin: b, label: String(r.label || "").trim() };
    });
  }

  function isDayBlocked(day) {
    var tenant = (calState.session && calState.session.tenant) || {};
    var list = Array.isArray(tenant.blockedDates) ? tenant.blockedDates : [];
    return list.indexOf(isoDate(day)) !== -1;
  }

  function dayOffLabel(day) {
    var tenant = (calState.session && calState.session.tenant) || {};
    var labels = tenant.blockedDateLabels || {};
    return String(labels[isoDate(day)] || "").trim();
  }

  /** A team member's own days off (the owner's are the shop's). Loaded once per sign-in. */
  function loadMyDaysOff(session) {
    var uid = session && session.user && session.user.uid;
    if (!uid || session.isOwner || calState.myDaysOffFor === uid) return;
    calState.myDaysOffFor = uid;
    calState.myDaysOff = [];
    firebase.firestore().collection("users").doc(uid).get().then(function (snap) {
      var a = (snap.data() || {}).availability || {};
      calState.myDaysOff = Array.isArray(a.blockedDates) ? a.blockedDates : [];
      if (calState.myDaysOff.length) paintCalendar();
    }).catch(function () {});
  }

  /** Closed all day: a full day off, a special date set to closed, or a weekly closed day. */
  function isDayClosed(day) {
    var ymd = isoDate(day);
    if (isDayBlocked(day) || (calState.myDaysOff || []).indexOf(ymd) !== -1) return true;
    var tenant = (calState.session && calState.session.tenant) || {};
    var special = (Array.isArray(tenant.businessHoursExceptions) ? tenant.businessHoursExceptions : [])
      .filter(function (x) { return x && x.date === ymd; })[0];
    var noRanges = function (x) { return !Array.isArray(x.ranges) || !x.ranges.length; };
    // A special date with hours opens a day that is normally closed.
    if (special) return special.closedAllDay !== false || noRanges(special);
    var weekly = tenant.businessHoursWeekly;
    if (!weekly || !Object.keys(weekly).length) return false;
    var d = weekly[["sun", "mon", "tue", "wed", "thu", "fri", "sat"][day.getDay()]];
    return !d || d.closed === true || noRanges(d);
  }

  function blockedHtmlFor(day) {
    var windowStart = HOUR_START * 60;
    var windowEnd = (HOUR_START + HOUR_COUNT) * 60;
    var html = "";
    if (isDayBlocked(day)) {
      var lbl = dayOffLabel(day);
      html += '<button type="button" class="app-cal-blocked is-allday" data-block-day="' + isoDate(day) +
        '" style="top:0;height:' + HOUR_COUNT * HOUR_PX + 'px"><span>' + esc(lbl || "Closed all day") + "</span></button>";
    }
    blockedRangesOn(day).forEach(function (r) {
      if (r.endMin <= windowStart || r.startMin >= windowEnd) return;
      var top = ((Math.max(r.startMin, windowStart) - windowStart) / 60) * HOUR_PX;
      var height = Math.max(18, ((Math.min(r.endMin, windowEnd) - Math.max(r.startMin, windowStart)) / 60) * HOUR_PX - 2);
      html += '<button type="button" class="app-cal-blocked" data-block-id="' + esc(r.id) + '" data-block-date="' + r.date +
        '" style="top:' + top + "px;height:" + height + 'px"><span>' + esc(r.label || "Blocked") + " · " +
        esc(minLabel(r.startMin) + "–" + minLabel(r.endMin)) + "</span></button>";
    });
    return html;
  }

  function blockedChipsFor(day) {
    var html = "";
    if (isDayBlocked(day)) {
      html += '<button type="button" class="app-cal-tw-blocked" data-block-day="' + isoDate(day) + '">' +
        esc(dayOffLabel(day) || "Closed") + "</button>";
    }
    blockedRangesOn(day).forEach(function (r) {
      html += '<button type="button" class="app-cal-tw-blocked" data-block-id="' + esc(r.id) + '" data-block-date="' + r.date + '">' +
        esc((r.label || "Blocked") + " " + minLabel(r.startMin)) + "</button>";
    });
    return html;
  }

  function setBlockSheetOpen(open) {
    var sheet = $("calBlockSheet");
    var scrim = $("calBlockScrim");
    if (sheet) sheet.classList.toggle("hidden", !open);
    if (scrim) scrim.classList.toggle("hidden", !open);
    if (!open) calState.blockEdit = null;
  }

  function syncBlockAllDay() {
    var all = $("calBlockAllDay").checked;
    $("calBlockTimes").classList.toggle("hidden", all);
    paintBlockOverlap();
  }

  /** Opens the editor: `edit` is null for a new block, or { kind: "range"|"day", ... } for an existing one. */
  function openBlockSheet(edit, day) {
    var session = calState.session;
    if (!session || !mayManageBookings(session)) return;
    setDetailOpen(false);
    setSheetOpen(false);
    calState.blockEdit = edit || null;
    var d = day || (edit && edit.date ? new Date(edit.date + "T00:00:00") : calState.day || startOfDay(new Date()));
    $("calBlockTitle").textContent = edit ? "Blocked time" : "Block time";
    $("calBlockDate").value = isoDate(d);
    $("calBlockEndDate").value = isoDate(d);
    calState.blockStartWas = isoDate(d);
    setUpBlockScope(calState.blockEdit);
    var allDay = !!(edit && edit.kind === "day");
    $("calBlockAllDay").checked = allDay;
    var startMin = edit && edit.kind === "range" ? edit.startMin : 12 * 60;
    var endMin = edit && edit.kind === "range" ? edit.endMin : 13 * 60;
    $("calBlockStart").value = hhmm(startMin);
    $("calBlockEnd").value = hhmm(endMin);
    $("calBlockLabel").value = (edit && edit.label) || "";
    $("calBlockDelete").classList.toggle("hidden", !edit);
    $("calBlockError").classList.add("hidden");
    $("calBlockSave").disabled = false;
    $("calBlockDelete").disabled = false;
    syncBlockAllDay();
    setBlockSheetOpen(true);
  }

  var BLOCK_MAX_DAYS = 180;

  function shiftYmd(ymd, days) {
    var d = new Date(ymd + "T12:00:00");
    d.setDate(d.getDate() + days);
    return isoDate(d);
  }

  /** The saved entry on a date that matches the one being edited (same kind, hours and label). */
  function blockTwinOn(edit, ymd) {
    var day = new Date(ymd + "T00:00:00");
    if (edit.kind === "day") {
      return isDayBlocked(day) && dayOffLabel(day) === (edit.label || "") ? { kind: "day", date: ymd } : null;
    }
    var hit = blockedRangesOn(day).filter(function (r) {
      return r.startMin === edit.startMin && r.endMin === edit.endMin && r.label === (edit.label || "");
    })[0];
    return hit ? { kind: "range", date: ymd, id: hit.id } : null;
  }

  /** Back-to-back days that match are one run, such as a week of vacation. */
  function blockRun(edit) {
    var run = [{ kind: edit.kind, date: edit.date, id: edit.id }];
    [-1, 1].forEach(function (step) {
      for (var i = 1; i < BLOCK_MAX_DAYS; i++) {
        var twin = blockTwinOn(edit, shiftYmd(edit.date, step * i));
        if (!twin) break;
        if (step < 0) run.unshift(twin);
        else run.push(twin);
      }
    });
    return run;
  }

  function setUpBlockScope(edit) {
    calState.blockRun = edit ? blockRun(edit) : [];
    var many = calState.blockRun.length > 1;
    $("calBlockScope").classList.toggle("hidden", !many);
    document.querySelector('input[name="calBlockScope"][value="day"]').checked = true;
    if (many) $("calBlockScopeAll").textContent = "All " + calState.blockRun.length + " days";
  }

  function blockScopeAll() {
    var all = document.querySelector('input[name="calBlockScope"][value="all"]');
    return !!(all && all.checked && (calState.blockRun || []).length > 1);
  }

  /** The saved entries that Save replaces and Delete removes. */
  function blockTargets() {
    var edit = calState.blockEdit;
    if (!edit) return [];
    return blockScopeAll() ? calState.blockRun : [edit];
  }

  function syncBlockScope() {
    var edit = calState.blockEdit;
    if (!edit) return;
    var run = calState.blockRun;
    var start = blockScopeAll() ? run[0].date : edit.date;
    $("calBlockDate").value = start;
    $("calBlockEndDate").value = blockScopeAll() ? run[run.length - 1].date : edit.date;
    calState.blockStartWas = start;
    paintBlockOverlap();
  }

  /** Moving the start date keeps the same number of days. */
  function syncBlockDates(ev) {
    var start = $("calBlockDate").value;
    var end = $("calBlockEndDate");
    if (ev && ev.target === $("calBlockDate") && start && end.value && calState.blockStartWas) {
      var span = Math.round((new Date(end.value + "T12:00:00") - new Date(calState.blockStartWas + "T12:00:00")) / 86400000);
      end.value = shiftYmd(start, Math.max(0, span));
    }
    calState.blockStartWas = start;
  }

  function blockDays(f) {
    var days = [];
    for (var d = f.date; d <= f.endDate && days.length < BLOCK_MAX_DAYS; d = shiftYmd(d, 1)) days.push(d);
    return days;
  }

  /** The shop's lists without the given entries. */
  function withoutBlocks(targets) {
    var tenant = (calState.session && calState.session.tenant) || {};
    var ids = {};
    var offDays = {};
    targets.forEach(function (t) {
      if (t.kind === "range") ids[t.id] = true;
      else offDays[t.date] = true;
    });
    var labels = Object.assign({}, tenant.blockedDateLabels || {});
    Object.keys(offDays).forEach(function (d) { delete labels[d]; });
    return {
      ranges: (Array.isArray(tenant.blockedTimeRanges) ? tenant.blockedTimeRanges : [])
        .filter(function (r) { return !ids[String(r.id || "")]; }),
      days: (Array.isArray(tenant.blockedDates) ? tenant.blockedDates : [])
        .filter(function (d) { return !offDays[d]; }),
      labels: labels
    };
  }

  function readBlockForm() {
    var dateVal = $("calBlockDate").value;
    if (!dateVal) return { error: "Pick a date." };
    var endDate = $("calBlockEndDate").value || dateVal;
    if (endDate < dateVal) return { error: "The end date can't be before the start date." };
    if (endDate >= shiftYmd(dateVal, BLOCK_MAX_DAYS)) return { error: "Block up to " + BLOCK_MAX_DAYS + " days at a time." };
    var allDay = $("calBlockAllDay").checked;
    var label = $("calBlockLabel").value.trim().slice(0, 40);
    if (allDay) return { date: dateVal, endDate: endDate, allDay: true, label: label };
    var a = $("calBlockStart").value;
    var b = $("calBlockEnd").value;
    if (!a || !b) return { error: "Pick a start and end time." };
    var startMin = parseInt(a.split(":")[0], 10) * 60 + parseInt(a.split(":")[1], 10);
    var endMin = parseInt(b.split(":")[0], 10) * 60 + parseInt(b.split(":")[1], 10);
    if (endMin <= startMin) return { error: "The end time has to be after the start time." };
    return { date: dateVal, endDate: endDate, allDay: false, startMin: startMin, endMin: endMin, label: label };
  }

  function paintBlockOverlap() {
    var el = $("calBlockOverlap");
    if (!el) return;
    var f = readBlockForm();
    var session = calState.session;
    if (f.error || !session) { el.classList.add("hidden"); return; }
    var hits = occupyingAll(session).filter(function (b) {
      var on = isoDate(b.start);
      if (on < f.date || on > f.endDate) return false;
      if (f.allDay) return true;
      var s0 = b.start.getHours() * 60 + b.start.getMinutes();
      return s0 < f.endMin && s0 + b.durationMinutes > f.startMin;
    });
    el.textContent = hits.length
      ? (hits.length === 1 ? "1 appointment is" : hits.length + " appointments are") + " already booked in this time. They stay booked — move or cancel them if needed."
      : "";
    el.classList.toggle("hidden", !hits.length);
  }

  /** Writes the shop's blocked days / ranges (tenant), mirrored to the owner's availability like the iPhone app. */
  function saveBlockedLists(ranges, days, dayLabels) {
    var session = calState.session;
    var db = firebase.firestore();
    var patch = { blockedTimeRanges: ranges, blockedDates: days, blockedDateLabels: dayLabels };
    return db.collection("tenants").doc(session.tenantId).update(patch).then(function () {
      session.tenant = Object.assign({}, session.tenant || {}, patch);
      var ownerUid = session.ownerUid;
      if (session.isOwner && session.user && ownerUid && session.user.uid === ownerUid) {
        return db.collection("users").doc(ownerUid)
          .set({ availability: { blockedTimeRanges: ranges, blockedDates: days } }, { merge: true })
          .catch(function () { /* the tenant copy is what booking reads */ });
      }
      return null;
    });
  }

  function newBlockId() {
    return "blk_" + Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  }

  function saveBlock(ev) {
    ev.preventDefault();
    if (calState.blockBusy) return;
    var session = calState.session;
    if (!session) return;
    var f = readBlockForm();
    var err = $("calBlockError");
    if (f.error) {
      err.textContent = f.error;
      err.classList.remove("hidden");
      return;
    }
    var edit = calState.blockEdit;
    var targets = blockTargets();
    // Remove the version being edited, then add the new one.
    var next = withoutBlocks(targets);
    var ranges = next.ranges;
    var days = next.days;
    var labels = next.labels;
    blockDays(f).forEach(function (date, index) {
      if (f.allDay) {
        if (days.indexOf(date) === -1) days.push(date);
        if (f.label) labels[date] = f.label;
        return;
      }
      // Keep the id when the same entry is only being changed.
      var keep = edit && edit.kind === "range" && targets.length === 1 && index === 0;
      var entry = { id: keep ? edit.id : newBlockId(), date: date, startMin: f.startMin, endMin: f.endMin };
      if (f.label) entry.label = f.label;
      ranges.push(entry);
    });
    days.sort();
    calState.blockBusy = true;
    $("calBlockSave").disabled = true;
    $("calBlockDelete").disabled = true;
    $("calBlockSave").textContent = "Saving…";
    saveBlockedLists(ranges, days, labels)
      .then(function () {
        calState.day = startOfDay(new Date(f.date + "T00:00:00"));
        setBlockSheetOpen(false);
        paintCalendar();
      })
      .catch(function (e) {
        err.textContent = (e && e.message) || "Could not save the blocked time.";
        err.classList.remove("hidden");
        $("calBlockSave").disabled = false;
        $("calBlockDelete").disabled = false;
      })
      .then(function () {
        calState.blockBusy = false;
        $("calBlockSave").textContent = "Save";
      });
  }

  function deleteBlock() {
    var edit = calState.blockEdit;
    var session = calState.session;
    if (!edit || !session || calState.blockBusy) return;
    var next = withoutBlocks(blockTargets());
    var ranges = next.ranges;
    var days = next.days;
    var labels = next.labels;
    calState.blockBusy = true;
    $("calBlockSave").disabled = true;
    $("calBlockDelete").disabled = true;
    saveBlockedLists(ranges, days, labels)
      .then(function () {
        setBlockSheetOpen(false);
        paintCalendar();
      })
      .catch(function (e) {
        var err = $("calBlockError");
        err.textContent = (e && e.message) || "Could not delete the blocked time.";
        err.classList.remove("hidden");
        $("calBlockSave").disabled = false;
        $("calBlockDelete").disabled = false;
      })
      .then(function () { calState.blockBusy = false; });
  }

  function openBlockFromEl(el) {
    var day = el.getAttribute("data-block-day");
    if (day) {
      openBlockSheet({ kind: "day", date: day, label: dayOffLabel(new Date(day + "T00:00:00")) });
      return;
    }
    var id = el.getAttribute("data-block-id");
    var date = el.getAttribute("data-block-date");
    var hit = blockedRangesOn(new Date(date + "T00:00:00")).filter(function (r) { return r.id === id; })[0];
    if (hit) openBlockSheet({ kind: "range", id: hit.id, date: hit.date, startMin: hit.startMin, endMin: hit.endMin, label: hit.label });
  }

  /* ---------- Drag an appointment to move it (mouse / trackpad) ---------- */

  var drag = null;

  function dragTargetAt(x, y) {
    var el = document.elementFromPoint(x, y);
    return el ? el.closest("[data-col-day]") : null;
  }

  function onDragDown(ev) {
    if (ev.pointerType && ev.pointerType !== "mouse") return;
    if (ev.button !== 0) return;
    var el = ev.target.closest(".app-cal-block[data-booking-id], .app-cal-tw-chip[data-booking-id], .app-cal-pill[data-booking-id]");
    if (!el || !mayManageBookings(calState.session)) return;
    var booking = bookingById(el.getAttribute("data-booking-id"));
    if (!booking || !booking.start || LIVE_STATUSES.indexOf(booking.status) === -1) return;
    var rect = el.getBoundingClientRect();
    drag = { el: el, booking: booking, x0: ev.clientX, y0: ev.clientY, grabY: ev.clientY - rect.top, active: false, ghost: null, target: null };
  }

  function onDragMove(ev) {
    if (!drag) return;
    if (!drag.active) {
      if (Math.abs(ev.clientX - drag.x0) + Math.abs(ev.clientY - drag.y0) < 6) return;
      drag.active = true;
      drag.el.classList.add("is-dragging");
      var ghost = drag.el.cloneNode(true);
      ghost.classList.add("app-cal-ghost");
      ghost.removeAttribute("data-booking-id");
      drag.ghost = ghost;
      var tip = document.createElement("div");
      tip.className = "app-cal-dragtip";
      document.body.appendChild(tip);
      drag.tip = tip;
      document.body.classList.add("is-cal-dragging");
    }
    ev.preventDefault();
    var col = dragTargetAt(ev.clientX, ev.clientY);
    drag.target = null;
    if (drag.hl && drag.hl !== col) drag.hl.classList.remove("is-drop");
    drag.hl = col && !col.classList.contains("app-cal-col") ? col : null;
    if (drag.hl) drag.hl.classList.add("is-drop");
    if (!col) {
      if (drag.ghost.parentNode) drag.ghost.parentNode.removeChild(drag.ghost);
      if (drag.tip) drag.tip.style.display = "none";
      return;
    }
    var day = new Date(col.getAttribute("data-col-day") + "T00:00:00");
    var timed = col.classList.contains("app-cal-col");
    var startMin;
    if (timed) {
      var top = ev.clientY - drag.grabY - col.getBoundingClientRect().top;
      startMin = HOUR_START * 60 + Math.round(((top / HOUR_PX) * 60) / 15) * 15;
      var maxStart = (HOUR_START + HOUR_COUNT) * 60 - 15;
      startMin = Math.max(HOUR_START * 60, Math.min(maxStart, startMin));
      drag.ghost.style.top = ((startMin - HOUR_START * 60) / 60) * HOUR_PX + "px";
    } else {
      // Team week cell: keep the time, change the day / person.
      startMin = drag.booking.start.getHours() * 60 + drag.booking.start.getMinutes();
    }
    var holder = col.querySelector(".app-cal-mbars") || col;
    if (drag.ghost.parentNode !== holder) holder.appendChild(drag.ghost);
    var start = new Date(day);
    start.setHours(Math.floor(startMin / 60), startMin % 60, 0, 0);
    var hasUid = col.hasAttribute("data-col-uid");
    drag.target = { start: start, uid: hasUid ? col.getAttribute("data-col-uid") : null, key: col.getAttribute("data-col-key") };
    if (drag.tip) {
      // Live label next to the cursor: the exact new time (and day when it changes).
      var endMin = startMin + (drag.booking.durationMinutes || 60);
      var end = new Date(day);
      end.setHours(Math.floor(endMin / 60), endMin % 60, 0, 0);
      var label = formatTime(start) + " – " + formatTime(end);
      if (!sameDay(start, drag.booking.start)) {
        label = start.toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric" }) + " · " + label;
      }
      drag.tip.textContent = label;
      drag.tip.style.display = "block";
      var tipW = drag.tip.offsetWidth || 140;
      var x = ev.clientX + 16;
      if (x + tipW > window.innerWidth - 8) x = ev.clientX - tipW - 16;
      drag.tip.style.left = Math.max(8, x) + "px";
      drag.tip.style.top = Math.max(8, ev.clientY - 14) + "px";
    }
  }

  function endDrag() {
    if (!drag) return;
    if (drag.ghost && drag.ghost.parentNode) drag.ghost.parentNode.removeChild(drag.ghost);
    if (drag.tip && drag.tip.parentNode) drag.tip.parentNode.removeChild(drag.tip);
    if (drag.el) drag.el.classList.remove("is-dragging");
    if (drag.hl) drag.hl.classList.remove("is-drop");
    document.body.classList.remove("is-cal-dragging");
  }

  function onDragUp() {
    if (!drag) return;
    var d = drag;
    endDrag();
    drag = null;
    if (!d.active) return;
    calState.suppressClickUntil = Date.now() + 400;
    if (!d.target) return;
    var b = d.booking;
    var session = calState.session;
    var newUid = d.target.uid === null ? b.assignedUid : d.target.key === "unassigned" ? "" : d.target.uid;
    var sameTime = d.target.start.getTime() === b.start.getTime();
    var samePerson = (newUid || "") === (b.assignedUid || "");
    if (sameTime && samePerson) return;
    if (d.target.key === "unassigned" && !samePerson) return; // can't un-assign by dragging
    openMovePrompt(b, d.target.start, newUid);
  }

  function openMovePrompt(booking, start, uid) {
    var session = calState.session;
    var member = memberForUid(session, uid || booking.assignedUid || session.ownerUid);
    var moved = start.getTime() !== booking.start.getTime();
    var personChanged = (uid || "") !== (booking.assignedUid || "");
    var first = firstName(booking.customerName);
    var parts = [];
    if (moved) parts.push("to " + formatWhen(start).replace(" · ", " at "));
    if (personChanged && teamView(session)) parts.push("with " + member.displayName);
    $("calMoveText").textContent = "Move " + (first || booking.customerName || "this appointment") + " " + parts.join(" ") + "?";
    var charter = isCharter(session.tenant);
    var canNotify = moved && !charter && booking.status === "confirmed" && canTextClient(session, booking);
    $("calMoveNotifyRow").classList.toggle("hidden", !canNotify);
    $("calMoveNotifyLabel").textContent = "Text " + (first || "the client") + " the new time";
    $("calMoveNotify").checked = true;
    $("calMoveError").classList.add("hidden");
    $("calMoveGo").disabled = false;
    $("calMoveUndo").disabled = false;
    $("calMoveGo").textContent = "Move";
    calState.move = { booking: booking, start: start, member: member, notify: canNotify };
    $("calMove").classList.remove("hidden");
  }

  function closeMovePrompt() {
    if (calState.moveBusy) return;
    calState.move = null;
    $("calMove").classList.add("hidden");
  }

  function confirmMove() {
    var m = calState.move;
    if (!m || calState.moveBusy) return;
    calState.moveBusy = true;
    $("calMoveGo").disabled = true;
    $("calMoveUndo").disabled = true;
    $("calMoveGo").textContent = "Moving…";
    var notify = m.notify && $("calMoveNotify").checked;
    applyBookingChange(m.booking, { start: m.start, member: m.member }, notify)
      .then(function (result) {
        calState.moveBusy = false;
        if (result === "text-failed") {
          var err = $("calMoveError");
          err.textContent = "Moved, but the text to the client didn't send. You can message them from Messages.";
          err.classList.remove("hidden");
          $("calMoveUndo").disabled = false;
          $("calMoveUndo").textContent = "Close";
          $("calMoveGo").classList.add("hidden");
          refreshBookings();
          return;
        }
        closeMovePrompt();
        refreshBookings();
      })
      .catch(function (e) {
        calState.moveBusy = false;
        var err = $("calMoveError");
        err.textContent = (e && e.message) || "Could not move the appointment.";
        err.classList.remove("hidden");
        $("calMoveGo").disabled = false;
        $("calMoveUndo").disabled = false;
        $("calMoveGo").textContent = "Move";
      });
  }

  function askConfirm(kind) {
    var booking = detailBooking();
    var session = calState.session;
    if (!booking || !session) return;
    var charter = isCharter(session.tenant);
    var when = booking.start ? formatWhen(booking.start).replace(" · ", " at ") : "";
    var what = (booking.serviceName || "appointment") + (when ? " on " + when : "");
    var text = $("calConfirmText");
    var row = $("calConfirmNotifyRow");
    var go = $("calConfirmGo");
    var first = firstName(booking.customerName) || "the client";
    if (kind === "cancel") {
      text.textContent = "Cancel " + (booking.customerName || "this client") + "'s " + what + "? It stays in their history as Cancelled." +
        (booking.paid ? " Any deposit or payment is refunded under your cancellation settings." : "") +
        (charter ? " The client gets your usual cancellation text." : "");
      var showNotify = !charter && canTextClient(session, booking);
      row.classList.toggle("hidden", !showNotify);
      $("calConfirmNotifyLabel").textContent = "Text " + first + " that it's cancelled";
      $("calConfirmNotifyHint").textContent = "Sent from your shop's texting number.";
      $("calConfirmNotify").checked = booking.status === "confirmed";
      go.textContent = "Cancel appointment";
    } else {
      text.textContent = "Delete " + (booking.customerName || "this client") + "'s " + what + " for good? This can't be undone, and the client isn't notified. Use this for mistakes and test bookings.";
      row.classList.add("hidden");
      go.textContent = "Delete";
    }
    showDetailMode(kind);
  }

  function runConfirm() {
    if (calState.detailBusy) return;
    var booking = detailBooking();
    var session = calState.session;
    if (!booking || !session || !calState.col) return;
    var kind = calState.detailMode;
    var go = $("calConfirmGo");
    calState.detailBusy = true;
    setDetailButtonsDisabled(true);
    if (kind === "delete") {
      go.textContent = "Deleting…";
      calState.col.doc(booking.id).delete()
        .then(finishDetailAction)
        .catch(function (e) {
          go.textContent = "Delete";
          detailFail("calDetailError", (e && e.message) || "Could not delete the appointment.");
        });
      return;
    }
    var row = $("calConfirmNotifyRow");
    var notify = row && !row.classList.contains("hidden") && $("calConfirmNotify").checked;
    go.textContent = "Cancelling…";
    firebase.app().functions(REGION).httpsCallable("updateBookingRequestStatus")({
      requestId: booking.id,
      status: "cancelled",
    })
      .then(function () {
        if (!notify) return null;
        var first = firstName(booking.customerName);
        var when = booking.start ? " on " + formatWhen(booking.start).replace(" · ", " at ") : "";
        var body = "Hi" + (first ? " " + first : "") + ", your " + (booking.serviceName || "appointment") + " with " +
          shopLabel(session) + when + " has been cancelled. Reply here if you'd like to rebook.";
        return sendBookingText(booking, body, "Cancelled" + when).catch(function () {
          return "text-failed";
        });
      })
      .then(function (result) {
        go.textContent = "Cancel appointment";
        if (result === "text-failed") {
          calState.detailBusy = false;
          setDetailButtonsDisabled(false);
          showDetailMode("view");
          detailFail("calDetailError", "Cancelled, but the text to the client didn't send. You can message them from Messages.");
          refreshBookings();
          return;
        }
        finishDetailAction();
      })
      .catch(function (e) {
        go.textContent = "Cancel appointment";
        detailFail("calDetailError", (e && e.message) || "Could not cancel the appointment.");
      });
  }

  function openBookingDetail(id) {
    var booking = bookingById(id);
    if (!booking) return;
    setSheetOpen(false);
    closeInbox();
    setDetailOpen(true, booking);
  }

  function onCalendarClick(ev) {
    if (calState.suppressClickUntil && Date.now() < calState.suppressClickUntil) {
      ev.preventDefault();
      ev.stopPropagation();
      return true;
    }
    var blockEl = ev.target.closest("[data-block-id], [data-block-day]");
    if (blockEl && blockEl.closest("#calGrid")) {
      ev.preventDefault();
      ev.stopPropagation();
      if (mayManageBookings(calState.session)) openBlockFromEl(blockEl);
      return true;
    }
    var hit = ev.target.closest("[data-booking-id]");
    if (hit) {
      ev.preventDefault();
      ev.stopPropagation();
      openBookingDetail(hit.getAttribute("data-booking-id"));
      return true;
    }
    return false;
  }

  /** Shows "Text … a confirmation" only when the shop can text and the phone number is complete. */
  function paintNewTextRow() {
    var row = $("calNewTextRow");
    if (!row) return;
    var session = calState.session;
    var digits = last10Digits(($("calNewPhone") || {}).value || "");
    var canSms = !!(session && shopCanSms(session));
    var ready = canSms && digits.length >= 10;
    // Always shown so owners know it exists; it only turns on once a text can actually go out.
    row.classList.remove("hidden");
    var box = $("calNewText");
    box.disabled = !ready;
    if (!ready) box.checked = false;
    else if (!row.dataset.touched) box.checked = true;
    row.classList.toggle("is-disabled", !ready);
    var first = String(($("calNewName") || {}).value || "").trim().split(/\s+/)[0];
    $("calNewTextLabel").textContent = "Text " + (first || "the client") + " a confirmation";
    var hint = row.querySelector("em");
    if (hint) {
      hint.textContent = !canSms
        ? "Set up your texting number in Settings → Messaging to text clients."
        : digits.length < 10 ? "Add the client's phone number to text them." : "Sent from your shop's texting number.";
    }
  }

  function fillNewForm() {
    var session = calState.session;
    if (!session) return;
    var charter = isCharter(session.tenant);
    $("calNewServiceLabel").textContent = charter ? "Trip" : "Service";
    var svc = $("calNewService");
    var options = (calState.services || [])
      .map(function (s) {
        return (
          '<option value="' +
          esc(s.id) +
          '">' +
          esc(s.name) +
          "</option>"
        );
      })
      .join("");
    svc.innerHTML = options || '<option value="">No services yet</option>';
    var staffRow = $("calNewStaffRow");
    var staff = $("calNewStaff");
    if (teamView(session)) {
      staffRow.classList.remove("hidden");
      staff.innerHTML = (session.members || [])
        .map(function (m) {
          var uid = m.uid || "";
          var label = (m.displayName || m.firstName || "").trim() || "Staff";
          var selected = uid === session.user.uid ? " selected" : "";
          return (
            '<option value="' +
            esc(uid) +
            '"' +
            selected +
            ">" +
            esc(label) +
            "</option>"
          );
        })
        .join("");
    } else {
      staffRow.classList.add("hidden");
      staff.innerHTML = "";
    }
    var boats = (session.tenant && session.tenant.charterBoats) || [];
    var boatRow = $("calNewBoatRow");
    var boat = $("calNewBoat");
    if (charter) {
      boatRow.classList.remove("hidden");
      boat.innerHTML = boats
        .map(function (b) {
          var id = b.id || "";
          var label = (b.displayName || b.name || "Boat").trim();
          return '<option value="' + esc(id) + '">' + esc(label) + "</option>";
        })
        .join("");
    } else {
      boatRow.classList.add("hidden");
    }
    var day = calState.day || startOfDay(new Date());
    $("calSheetTitle").textContent = calState.walkIn
      ? "Walk-in"
      : charter
        ? "New charter"
        : "New booking";
    $("calNewDate").value = isoDate(calState.walkIn ? new Date() : day);
    // Today (or a walk-in): the next 15-minute mark. Another day: 10:00.
    var isToday = sameDay(calState.day || new Date(), new Date());
    $("calNewTime").value = calState.walkIn || isToday ? nowTimeValue() : "10:00";
    $("calNewName").value = "";
    $("calNewEmail").value = "";
    $("calNewPhone").value = "";
    calState.pickedClientId = "";
    $("calNewSaveClient").checked = false;
    paintClientPicker();
    loadBookingClients(session);
    $("calNewNotes").value = calState.walkIn ? "Walk-in" : "";
    $("calNewError").classList.add("hidden");
    $("calNewError").textContent = "";
    var depositAmt = $("calNewDepositAmt");
    var defaultDeposit = accessOf(session).depositAmount;
    if (depositAmt) {
      depositAmt.value =
        defaultDeposit && defaultDeposit > 0 ? defaultDeposit.toFixed(2) : "";
    }
    var saveBtn = $("calNewSave");
    saveBtn.disabled = false;
    saveBtn.textContent = charter ? "Confirm charter" : "Confirm";
    paintDepositUi();
  }

  function loadServices(session) {
    if (!session || !session.tenantId) return Promise.resolve();
    return firebase
      .firestore()
      .collection("tenants")
      .doc(session.tenantId)
      .collection("services")
      .get()
      .then(function (snap) {
        var list = [];
        snap.forEach(function (doc) {
          var d = doc.data() || {};
          if (d.isActive === false) return;
          var name = String(d.name || "").trim();
          if (!name) return;
          var dur = d.durationMinutes;
          if (typeof dur === "string") dur = parseInt(dur, 10);
          list.push({
            id: doc.id,
            name: name,
            slug: String(d.slug || "").trim(),
            durationMinutes: typeof dur === "number" && dur > 0 ? dur : 60,
            sortOrder: typeof d.sortOrder === "number" ? d.sortOrder : 999,
            priceCents: isFinite(Number(d.price)) && Number(d.price) > 0 ? Math.round(Number(d.price) * 100) : 0,
            depositAmount: isFinite(Number(d.depositAmount)) && Number(d.depositAmount) > 0 ? Number(d.depositAmount) : 0,
          });
        });
        list.sort(function (a, b) {
          if (a.sortOrder !== b.sortOrder) return a.sortOrder - b.sortOrder;
          return a.name.localeCompare(b.name);
        });
        calState.services = list;
        var setup = $("dashSetup");
        if (setup) setup.classList.toggle("hidden", list.length > 0);
        paintCalendar();
        // Balances due use service prices for bookings without their own price.
        if (calState.session && calState.bookings) paint(calState.session, calState.bookings);
      })
      .catch(function () {
        calState.services = [];
      });
  }

  function memberForUid(session, uid) {
    var list = session.members || [];
    var hit = list.filter(function (m) {
      return m.uid === uid;
    })[0];
    if (hit) {
      return {
        uid: hit.uid,
        displayName: (hit.displayName || hit.firstName || "").trim() || "Staff",
        email: hit.email || "",
      };
    }
    return {
      uid: session.ownerUid || (session.user && session.user.uid) || "",
      displayName:
        session.user.displayName || session.firstName || session.shopName || "Owner",
      email: (session.user && session.user.email) || "",
    };
  }

  function saveAppointment(ev) {
    ev.preventDefault();
    var session = calState.session;
    var err = $("calNewError");
    var saveBtn = $("calNewSave");
    var charter = session ? isCharter(session.tenant) : false;
    var confirmLabel = charter ? "Confirm charter" : "Confirm";
    function fail(msg) {
      err.textContent = msg;
      err.classList.remove("hidden");
      saveBtn.disabled = false;
      saveBtn.textContent = confirmLabel;
    }
    if (!session) return;
    var name = $("calNewName").value.trim();
    var email = $("calNewEmail").value.trim();
    var phone = formatPhone($("calNewPhone").value);
    var digits = last10Digits(phone);
    var serviceId = $("calNewService").value;
    var dateVal = $("calNewDate").value;
    var timeVal = $("calNewTime").value;
    var notes = $("calNewNotes").value.trim();
    if (!name) return fail("Enter the client name.");
    // Email and phone are optional, but a half-typed one is a mistake.
    if (email && email.indexOf("@") === -1) return fail("Enter a valid email, or leave it empty.");
    if (digits.length && digits.length < 10) return fail("Enter a 10-digit phone number, or leave it empty.");
    var service = (calState.services || []).filter(function (s) {
      return s.id === serviceId;
    })[0];
    if (!service) return fail("Add a service in the iPhone app before scheduling.");
    if (!dateVal || !timeVal) return fail("Pick a date and time.");
    var parts = timeVal.split(":");
    var start = new Date(dateVal + "T00:00:00");
    start.setHours(parseInt(parts[0], 10), parseInt(parts[1], 10), 0, 0);
    var staffUid = teamView(session)
      ? $("calNewStaff").value
      : session.teamMode
        ? session.user.uid
        : session.ownerUid || session.user.uid;
    var member = memberForUid(session, staffUid);
    if (!member.uid) return fail("Choose a staff member.");
    var boatId = charter ? $("calNewBoat").value : "";
    if (charter && !boatId) return fail("Add a boat in Business settings before scheduling.");
    var textRow = $("calNewTextRow");
    var skipConfirmationSms = !!(textRow && !$("calNewText").disabled && !$("calNewText").checked);
    var deposit = depositUiState(session);
    if (deposit.blocks) {
      return fail("Enter at least $0.50 to send a payment link.");
    }
    saveBtn.disabled = true;
    saveBtn.textContent = "Confirming…";
    err.classList.add("hidden");
    var fns = firebase.app().functions(REGION);
    var col = firebase
      .firestore()
      .collection("tenants")
      .doc(session.tenantId)
      .collection("bookingRequests");
    var preferred = formatSlotLabel(start);
    var done = function () {
      setSheetOpen(false);
      calState.day = startOfDay(start);
      calState.view = "day";
      paintCalendar();
    };
    var afterConfirm = function (requestId) {
      var next = Promise.resolve();
      if (deposit.willSend && requestId) {
        next = sendDepositLink(requestId, name, phone, deposit.amount, { serviceName: service.name, start: start }).then(function (res) {
          if (res && !res.texted) {
            global.alert("The booking is saved and waiting for the deposit, but the text didn't send: " + res.error +
              "\n\nOpen the booking and use Resend deposit link to copy the link.");
          }
        });
      }
      return next.then(done);
    };

    var saveToClients = !calState.pickedClientId && $("calNewSaveClient").checked;
    var linkedClient = saveToClients
      ? saveClientIfNew(session, name, email, phone)
      : Promise.resolve(calState.pickedClientId || "");
    var createBooking = function (clientId) {
    var created;
    if (charter) {
      created = fns
        .httpsCallable("syncCharterBookingSlot")({
          scheduledDate: isoDate(start),
          scheduledStartMin: start.getHours() * 60 + start.getMinutes(),
          preferredTime: preferred,
          durationMinutes: service.durationMinutes,
          status: "confirmed",
          assignedMemberUid: member.uid,
          assignedMemberName: member.displayName,
          assignedMemberEmail: member.email,
          customerName: name,
          customerEmail: email,
          customerPhone: phone,
          serviceId: service.id,
          serviceSlug: service.slug,
          serviceName: service.name,
          notes: notes || null,
          boatId: boatId,
          skipConfirmationSms: skipConfirmationSms || undefined,
        })
        .then(function (res) {
          var requestId = res && res.data && res.data.requestId;
          if (!clientId || !requestId) return requestId;
          return col
            .doc(requestId)
            .update({ customerId: clientId })
            .catch(function () {})
            .then(function () {
              return requestId;
            });
        });
    } else {
      created = col
        .add({
          status: "NEW",
          source: calState.walkIn ? "walk_in" : "admin_web",
          tenantId: session.tenantId,
          customerName: name,
          customerEmail: email,
          customerPhone: phone,
          // Links the booking to a saved client, even one with no phone or email.
          customerId: clientId || "",
          serviceId: service.id,
          serviceSlug: service.slug,
          serviceName: service.name,
          preferredTime: preferred,
          requestedStartTime: firebase.firestore.Timestamp.fromDate(start),
          durationMinutes: service.durationMinutes,
          createdAt: firebase.firestore.FieldValue.serverTimestamp(),
          notes: notes || "",
          // "Text the client a confirmation" unchecked: the server skips the confirmation text.
          skipConfirmationSms: skipConfirmationSms,
          // Booked by the shop: no "new booking" alert for whoever made it, and it isn't unread.
          createdByUid: (session.user && session.user.uid) || "",
          readAt: firebase.firestore.FieldValue.serverTimestamp(),
        })
        .then(function (ref) {
          return ref
            .update({
              assignedMemberUid: member.uid,
              assignedMemberName: member.displayName,
              assignedMemberEmail: member.email,
              requestedStartTime: firebase.firestore.Timestamp.fromDate(start),
              preferredTime: preferred,
              durationMinutes: service.durationMinutes,
            })
            .then(function () {
              return fns.httpsCallable("updateBookingRequestStatus")({
                requestId: ref.id,
                status: "confirmed",
                notes: notes || "",
              });
            })
            .then(function () {
              return ref.id;
            });
        });
    }

    return created;
    };

    linkedClient
      .then(createBooking)
      .then(afterConfirm)
      .catch(function (e) {
        fail((e && e.message) || "Could not save the appointment.");
      });
  }

  function refreshBookings() {
    if (!calState.col || !calState.applySnap || calState.refreshing) {
      paintCalendar();
      return;
    }
    calState.refreshing = true;
    var btn = $("calRefresh");
    if (btn) {
      btn.disabled = true;
      btn.classList.add("is-busy");
    }
    var col = calState.col;
    col
      .orderBy("createdAt", "desc")
      .limit(250)
      .get({ source: "server" })
      .catch(function () {
        return col.limit(250).get({ source: "server" });
      })
      .then(function (snap) {
        calState.applySnap(snap);
      })
      .catch(function () {
        paintCalendar();
      })
      .then(function () {
        calState.refreshing = false;
        if (btn) {
          btn.disabled = false;
          btn.classList.remove("is-busy");
        }
      });
  }

  function wireCalendar() {
    if (calState.wired) return;
    calState.wired = true;
    var prev = $("calPrev");
    var next = $("calNext");
    var today = $("calToday");
    var refresh = $("calRefresh");
    if (prev) prev.addEventListener("click", function () { shiftRange(-1); });
    if (next) next.addEventListener("click", function () { shiftRange(1); });
    if (today) {
      today.addEventListener("click", function () {
        calState.day = startOfDay(new Date());
        paintCalendar();
      });
    }
    if (refresh) {
      refresh.addEventListener("click", function () {
        refreshBookings();
      });
    }
    document.querySelectorAll("[data-cal-view]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        calState.view = btn.getAttribute("data-cal-view") || "day";
        closePops();
        paintCalendar();
      });
    });
    var teamBtn = $("calTeam");
    if (teamBtn) {
      teamBtn.addEventListener("click", function (ev) {
        ev.stopPropagation();
        togglePop("calTeam", "calTeamMenu");
      });
    }
    var teamMenu = $("calTeamMenu");
    if (teamMenu) {
      teamMenu.addEventListener("change", function (ev) {
        var key = ev.target.getAttribute("data-team-key");
        if (!key) return;
        if (ev.target.checked) delete calState.team.hidden[key];
        else calState.team.hidden[key] = true;
        saveTeamChoice(calState.session);
        paintCalendar();
      });
      teamMenu.addEventListener("click", function (ev) {
        if (!ev.target.closest("[data-team-all]")) return;
        calState.team.hidden = {};
        saveTeamChoice(calState.session);
        paintCalendar();
      });
    }
    var weekMode = $("calWeekMode");
    if (weekMode) {
      weekMode.addEventListener("click", function (ev) {
        var b = ev.target.closest("[data-week-mode]");
        if (!b) return;
        calState.team.weekMode = b.getAttribute("data-week-mode");
        saveTeamChoice(calState.session);
        paintCalendar();
      });
    }
    var serviceBtn = $("calService");
    if (serviceBtn) {
      serviceBtn.addEventListener("click", function (ev) {
        ev.stopPropagation();
        togglePop("calService", "calServiceMenu");
      });
    }
    var serviceMenu = $("calServiceMenu");
    if (serviceMenu) {
      serviceMenu.addEventListener("click", function (ev) {
        var btn = ev.target.closest("[data-service]");
        if (!btn) return;
        calState.serviceFilter = btn.getAttribute("data-service") || "";
        closePops();
        paintCalendar();
      });
    }
    var grid = $("calGrid");
    if (grid) {
      grid.addEventListener("click", function (ev) {
        if (onCalendarClick(ev)) return;
        var cell = ev.target.closest("[data-cal-day]");
        if (!cell) return;
        calState.day = startOfDay(new Date(cell.getAttribute("data-cal-day") + "T00:00:00"));
        calState.view = "day";
        paintCalendar();
      });
    }
    document.addEventListener("click", function (ev) {
      if (!ev.target.closest(".app-pop-wrap")) closePops();
    });
    document.addEventListener("keydown", function (ev) {
      if (ev.key === "Escape") {
        closePops();
        if (calState.detailBusy || calState.blockBusy || calState.moveBusy) return;
        setSheetOpen(false);
        setDetailOpen(false);
        setBlockSheetOpen(false);
        if (drag) { endDrag(); drag = null; }
        closeMovePrompt();
      }
    });
    var neu = $("calNew");
    var newMenu = $("calNewMenu");
    if (neu) {
      neu.addEventListener("click", function (ev) {
        ev.stopPropagation();
        // Only people who can manage bookings get "Block time".
        if (!mayManageBookings(calState.session)) {
          openNewSheet();
          return;
        }
        togglePop("calNew", "calNewMenu");
      });
    }
    if (newMenu) {
      newMenu.addEventListener("click", function (ev) {
        var item = ev.target.closest("[data-new-kind]");
        if (!item) return;
        closePops();
        if (item.getAttribute("data-new-kind") === "block") openBlockSheet(null, calState.day);
        else openNewSheet();
      });
    }
    var blockForm = $("calBlockForm");
    if (blockForm) blockForm.addEventListener("submit", saveBlock);
    ["calBlockClose", "calBlockCancel", "calBlockScrim"].forEach(function (id) {
      var el = $(id);
      if (el) el.addEventListener("click", function () { if (!calState.blockBusy) setBlockSheetOpen(false); });
    });
    var blockDel = $("calBlockDelete");
    if (blockDel) blockDel.addEventListener("click", deleteBlock);
    var blockAll = $("calBlockAllDay");
    if (blockAll) blockAll.addEventListener("change", syncBlockAllDay);
    // Registered first, so the overlap note is worked out from the adjusted dates.
    ["calBlockDate", "calBlockEndDate"].forEach(function (id) {
      var el = $(id);
      if (el) el.addEventListener("change", syncBlockDates);
    });
    [].forEach.call(document.querySelectorAll('input[name="calBlockScope"]'), function (el) {
      el.addEventListener("change", syncBlockScope);
    });
    ["calBlockDate", "calBlockEndDate", "calBlockStart", "calBlockEnd"].forEach(function (id) {
      var el = $(id);
      if (el) el.addEventListener("change", paintBlockOverlap);
    });
    var moveGo = $("calMoveGo");
    if (moveGo) moveGo.addEventListener("click", confirmMove);
    var moveUndo = $("calMoveUndo");
    if (moveUndo) moveUndo.addEventListener("click", function () {
      $("calMoveUndo").textContent = "Undo";
      $("calMoveGo").classList.remove("hidden");
      closeMovePrompt();
    });
    var dragGrid = $("calGrid");
    if (dragGrid) dragGrid.addEventListener("pointerdown", onDragDown);
    document.addEventListener("pointermove", onDragMove);
    document.addEventListener("pointerup", onDragUp);
    document.addEventListener("pointercancel", function () { endDrag(); drag = null; });
    ["calSheetClose", "calSheetCancel", "calSheetScrim"].forEach(function (id) {
      var el = $(id);
      if (el) el.addEventListener("click", function () { setSheetOpen(false); });
    });
    ["calDetailClose", "calDetailDone", "calDetailScrim"].forEach(function (id) {
      var el = $(id);
      if (el) el.addEventListener("click", function () {
        if (calState.detailBusy) return;
        setDetailOpen(false);
      });
    });
    var editBtn = $("calDetailEdit");
    if (editBtn) editBtn.addEventListener("click", openEditForm);
    var cancelBtn = $("calDetailCancelAppt");
    if (cancelBtn) cancelBtn.addEventListener("click", function () { askConfirm("cancel"); });
    var delBtn = $("calDetailDelete");
    if (delBtn) delBtn.addEventListener("click", function () { askConfirm("delete"); });
    var noShowBtn = $("calDetailNoShow");
    if (noShowBtn) noShowBtn.addEventListener("click", toggleNoShow);
    var confirmBack = $("calConfirmBack");
    if (confirmBack) confirmBack.addEventListener("click", function () { showDetailMode("view"); });
    var confirmGo = $("calConfirmGo");
    if (confirmGo) confirmGo.addEventListener("click", runConfirm);
    var editBack = $("calEditBack");
    if (editBack) editBack.addEventListener("click", function () { if (!calState.detailBusy) showDetailMode("view"); });
    var editForm = $("calEditForm");
    if (editForm) editForm.addEventListener("submit", saveEdit);
    ["calEditDate", "calEditTime"].forEach(function (id) {
      var el = $(id);
      if (el) {
        el.addEventListener("change", syncEditNotify);
        el.addEventListener("input", syncEditNotify);
      }
    });
    var form = $("calNewForm");
    if (form) form.addEventListener("submit", saveAppointment);
    var phoneEl = $("calNewPhone");
    if (phoneEl) {
      phoneEl.addEventListener("input", function () {
        var formatted = formatPhone(phoneEl.value);
        if (formatted && formatted !== phoneEl.value && last10Digits(phoneEl.value).length === 10) {
          phoneEl.value = formatted;
        }
        paintClientPicker();
        paintDepositUi();
        paintNewTextRow();
      });
    }
    var nameEl = $("calNewName");
    if (nameEl) {
      nameEl.addEventListener("input", function () {
        // A changed name means it's no longer the client that was picked.
        calState.pickedClientId = "";
        paintClientPicker();
        paintNewTextRow();
      });
    }
    var textBox = $("calNewText");
    if (textBox) textBox.addEventListener("change", function () { $("calNewTextRow").dataset.touched = "1"; });
    var depositAmtEl = $("calNewDepositAmt");
    if (depositAmtEl) {
      depositAmtEl.addEventListener("input", paintDepositUi);
      depositAmtEl.addEventListener("change", paintDepositUi);
    }
  }

  function setInboxOpen(open) {
    var pop = $("dashInboxPop");
    var btn = $("dashInboxBtn");
    if (pop) pop.classList.toggle("hidden", !open);
    if (btn) btn.setAttribute("aria-expanded", open ? "true" : "false");
  }

  function closeInbox() {
    setInboxOpen(false);
  }

  function wireDashboard() {
    if (calState.dashWired) return;
    calState.dashWired = true;
    function bind(id, fn) {
      var el = $(id);
      if (el) el.addEventListener("click", fn);
    }
    bind("dashNewAppt", function () {
      openNewSheet();
    });
    bind("dashWalkIn", function () {
      openNewSheet({ walkIn: true });
    });
    bind("dashEmptyWalkIn", function () {
      openNewSheet({ walkIn: true });
    });
    bind("dashEmptyAdd", function () {
      openNewSheet();
    });
    bind("dashNewClient", function () {
      if (window.ShopAppClients && ShopAppClients.openAdd) ShopAppClients.openAdd();
    });
    bind("dashRecordPay", function () {
      var link = document.querySelector('a.app-nav[data-route="payments"]');
      if (link) link.click();
    });
    bind("dashInboxBtn", function (ev) {
      ev.stopPropagation();
      var pop = $("dashInboxPop");
      setInboxOpen(pop && pop.classList.contains("hidden"));
    });
    document.addEventListener("click", function (ev) {
      if (!ev.target.closest(".app-dash-inbox-wrap")) closeInbox();
    });
    document.addEventListener("keydown", function (ev) {
      if (ev.key === "Escape") closeInbox();
    });
    document.querySelectorAll("[data-dash-view]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        dashView = btn.getAttribute("data-dash-view") || "day";
        paintDashCalendar();
      });
    });
    var board = $("dashCalBoard");
    if (board) {
      board.addEventListener("click", function (ev) {
        if (onCalendarClick(ev)) return;
        var cell = ev.target.closest("[data-cal-day]");
        if (cell) {
          calState.day = startOfDay(
            new Date(cell.getAttribute("data-cal-day") + "T00:00:00")
          );
          dashView = "day";
          paintDashCalendar();
        }
      });
    }
    setInterval(function () {
      paintClock();
      if (dashView === "day") paintDashCalendar();
    }, 30000);
  }

  function load(session) {
    bindRows("notifList");
    bindRows("dueList");
    bindRows("upcomingList");
    wireCalendar();
    wireDashboard();
    if (!session || !session.tenantId) return;
    loadServices(session);
    var col = firebase
      .firestore()
      .collection("tenants")
      .doc(session.tenantId)
      .collection("bookingRequests");

    function applySnap(snap) {
      var list = [];
      snap.forEach(function (doc) {
        list.push(mapDoc(doc));
      });
      calState.session = session;
      calState.bookings = list;
      if (!calState.day) calState.day = startOfDay(new Date());
      paint(session, list);
      paintCalendar();
      // Keep an open appointment's Payment section current (cash saved, card paid, price changed).
      if (calState.detailId && calState.detailMode === "view") paintPay(bookingById(calState.detailId), true);
    }

    calState.col = col;
    calState.applySnap = applySnap;

    // Balances due needs every booking in its date window, including ones created long ago.
    var dueFrom = startOfDay(new Date());
    dueFrom.setDate(dueFrom.getDate() - 30);
    var dueTo = startOfDay(new Date());
    dueTo.setDate(dueTo.getDate() + 9);
    col
      .where("requestedStartTime", ">=", firebase.firestore.Timestamp.fromDate(dueFrom))
      .where("requestedStartTime", "<", firebase.firestore.Timestamp.fromDate(dueTo))
      .onSnapshot(function (snap) {
        var list = [];
        snap.forEach(function (doc) { list.push(mapDoc(doc)); });
        calState.windowBookings = list;
        if (calState.bookings) paint(session, calState.bookings);
      }, function () { calState.windowBookings = []; });

    col
      .orderBy("createdAt", "desc")
      .limit(250)
      .onSnapshot(applySnap, function () {
        col.limit(250).get().then(applySnap).catch(function () {
          calState.session = session;
          calState.bookings = [];
          paint(session, []);
          paintCalendar();
        });
      });
  }

  global.ShopAppDashboard = {
    load: load,
    sendDepositLink: sendDepositLink,
    requiresDeposit: shopRequiresDeposit,
    defaultDepositFor: defaultDepositFor,
    openNew: openNewSheet,
    goTo: function (date) {
      calState.day = startOfDay(date instanceof Date ? date : new Date(date));
      calState.view = "day";
      dashView = "day";
      paintCalendar();
      paintDashCalendar();
    },
  };
})(window);
