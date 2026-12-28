/*
 * Web demo shell for /resources demos. Builds the same left rail as /app (app.html)
 * so each demo only has to hold its own view. Loads before resources-demo.js.
 * <body class="gbw" data-route="messages" data-badge-messages="1">
 */
(function () {
  var route = document.body.getAttribute("data-route") || "dashboard";
  var msgBadge = document.body.getAttribute("data-badge-messages");
  var reqBadge = document.body.getAttribute("data-badge-requests");

  function nav(r, label, extra) {
    return '<a class="app-nav' + (r === route ? " is-active" : "") + '" data-route="' + r + '">' + label + (extra || "") + "</a>";
  }
  function badge(id, n) {
    return ' <span class="app-badge app-nav-badge' + (n ? "" : " hidden") + '" id="' + id + '">' + (n || 0) + "</span>";
  }

  var rail =
    '<button type="button" class="app-rail-toggle" aria-hidden="true" tabindex="-1">‹</button>' +
    '<aside class="app-rail">' +
    '<a class="app-rail-brand"><img class="app-rail-mark" src="/assets/brand/gb-crown.png" alt="" width="36" height="30" />' +
    '<span><span class="app-rail-name">Maison Lumière</span> <span class="app-rail-kind">Salon</span></span></a>' +
    '<nav class="app-rail-nav" aria-hidden="true">' +
    '<div class="app-rail-group"><div class="app-rail-label">Main</div><div class="app-rail-tree">' +
    nav("dashboard", "Dashboard") +
    nav("requests", "Requests", badge("navRequestsBadge", reqBadge)) +
    nav("messages", "Messages", badge("navMessagesBadge", msgBadge)) +
    nav("calendar", "Calendar") +
    nav("clients", "Clients") +
    "</div></div>" +
    '<div class="app-rail-group"><div class="app-rail-label">Business</div><div class="app-rail-tree">' +
    nav("website", "Website builder") +
    nav("shop", "Shop") +
    nav("team", "Team") +
    nav("insights", "Insights") +
    nav("payments", "Payments") +
    "</div></div>" +
    '<div class="app-rail-group"><div class="app-rail-label">Account</div><div class="app-rail-tree">' +
    nav("billing", "Plan &amp; billing") +
    nav("account", "Your account") +
    nav("settings", "Settings") +
    '<button type="button" class="app-nav" tabindex="-1">Sign out</button>' +
    "</div></div></nav>" +
    '<div class="app-rail-foot"><span class="app-rail-avatar">L</span>' +
    '<span><span class="app-rail-user">Lina Vasquez</span> <span class="app-rail-role">Owner</span></span></div>' +
    "</aside>";

  var shell = document.querySelector(".app-shell");
  if (shell) shell.insertAdjacentHTML("afterbegin", rail);

  window.GBWeb = {
    setBadge: function (id, n) {
      var b = document.getElementById(id);
      if (!b) return;
      b.textContent = n;
      b.classList.toggle("hidden", !n);
    }
  };
})();
