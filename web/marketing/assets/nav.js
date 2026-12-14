/**
 * Top bar menus that open on hover: Features and Templates. The phone side menu
 * lists the features too. The page's own links stay as they are if this doesn't run.
 */
(function () {
  var ICONS = {
    website: '<rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="M3 9h18M8 13h8M8 16.5h5"/>',
    messaging: '<path d="M20 11.5a7.5 7.5 0 0 1-11 6.6L4 19.5l1.4-4.6A7.5 7.5 0 1 1 20 11.5Z"/><path d="M9 10.5h7M9 13.5h4"/>',
    pay: '<path d="M8.5 9.5a5 5 0 0 1 0 5M12 7.2a9 9 0 0 1 0 9.6M15.5 5a13 13 0 0 1 0 14M5 11.4a2 2 0 0 1 0 1.2"/>',
    team: '<circle cx="9" cy="8.5" r="3.2"/><path d="M3 19c.4-3.4 2.8-5.2 6-5.2s5.6 1.8 6 5.2M15.8 5.6a3.2 3.2 0 0 1 0 5.8M17.6 14.2c2 .7 3.2 2.4 3.4 4.8"/>',
    ai: '<path d="M12 4l1.7 4.8 4.8 1.7-4.8 1.7L12 17l-1.7-4.8-4.8-1.7 4.8-1.7ZM18.5 16.5v4M16.5 18.5h4"/>',
  };
  var FEATURES = [
    { href: "/templates", icon: "website", title: "Website builder", line: "Templates made for your business" },
    { href: "/messaging", icon: "messaging", title: "Client messaging", line: "Texts and Instagram DMs in one inbox" },
    { href: "/tap-to-pay", icon: "pay", title: "Point of sale", line: "Tap to Pay on iPhone and online payments" },
    { href: "/teams", icon: "team", title: "Teams", line: "One calendar, roles and split pay" },
    { href: "/ai", icon: "ai", title: "ChatGPT and Claude", line: "Run your shop from your AI assistant" },
  ];
  var TEMPLATES = [
    { id: "stonecut", title: "Stonecut", line: "Barbershops" },
    { id: "luxe", title: "Luxe", line: "Hair salons" },
    { id: "studio12", title: "Studio 12", line: "Nail salons" },
    { id: "classic", title: "Classic", line: "Tattoo studios" },
    { id: "blade", title: "Blade", line: "Personal trainers" },
    { id: "charter", title: "Charter", line: "Fishing charters" },
  ];
  var CHEVRON = '<svg viewBox="0 0 10 10" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M1.5 3.2 5 6.7l3.5-3.5"/></svg>';

  function here(href) {
    return location.pathname.replace(/\.html$/, "") === href ? ' aria-current="page"' : "";
  }

  function findLink(root, pattern) {
    return Array.prototype.filter.call(document.querySelectorAll(root + " > li > a"), function (a) {
      return pattern.test(a.getAttribute("href") || "");
    })[0];
  }

  function featuresHtml() {
    return FEATURES.map(function (f) {
      return '<a class="nav-feature" href="' + f.href + '"' + here(f.href) + '>' +
        '<span class="nav-feature-icon"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + ICONS[f.icon] + "</svg></span>" +
        '<span class="nav-feature-text"><span class="nav-feature-title">' + f.title + '</span><span class="nav-feature-line">' + f.line + "</span></span></a>";
    }).join("");
  }

  // Pictures load the first time the menu opens, so pages don't download them up front.
  function templatesHtml() {
    return TEMPLATES.map(function (t) {
      return '<a class="nav-template" href="/templates#' + t.id + '">' +
        '<img data-src="/assets/template-previews/menu/' + t.id + '.jpg?v=1" alt="" width="160" height="100" />' +
        '<span class="nav-feature-title">' + t.title + '</span><span class="nav-feature-line">' + t.line + "</span></a>";
    }).join("");
  }

  var closeCurrent = null;

  function addMenu(link, id, cls, html) {
    if (!link) return;
    var li = link.parentNode;
    li.classList.add("nav-has-menu");
    li.insertAdjacentHTML("beforeend", '<div class="nav-panel ' + cls + '" id="' + id + '">' + html + "</div>");
    link.setAttribute("aria-controls", id);
    link.setAttribute("aria-expanded", "false");
    var panel = li.querySelector(".nav-panel");
    var closing = 0;

    function isOpen() { return li.classList.contains("is-open"); }

    function open() {
      clearTimeout(closing);
      if (isOpen()) return;
      if (closeCurrent) closeCurrent();
      closeCurrent = close;
      panel.querySelectorAll("img[data-src]").forEach(function (img) {
        img.src = img.getAttribute("data-src");
        img.removeAttribute("data-src");
      });
      // Centered under its link, but never past the edge of the window.
      panel.style.marginLeft = "0px";
      var box = panel.getBoundingClientRect();
      var max = document.documentElement.clientWidth - 16;
      var shift = box.left < 16 ? 16 - box.left : box.right > max ? max - box.right : 0;
      panel.style.marginLeft = shift + "px";
      li.classList.add("is-open");
      link.setAttribute("aria-expanded", "true");
    }

    function close() {
      clearTimeout(closing);
      li.classList.remove("is-open");
      link.setAttribute("aria-expanded", "false");
      if (closeCurrent === close) closeCurrent = null;
    }

    li.addEventListener("pointerenter", function (e) {
      if (e.pointerType === "mouse") open();
    });
    li.addEventListener("pointerleave", function (e) {
      if (e.pointerType !== "mouse") return;
      clearTimeout(closing);
      closing = setTimeout(close, 160);
    });

    // A tablet can't hover, so the first tap on the link opens the menu.
    var touch = false;
    link.addEventListener("pointerdown", function (e) { touch = e.pointerType !== "mouse"; });
    link.addEventListener("click", function (e) {
      if (touch && !isOpen()) {
        e.preventDefault();
        open();
      } else {
        close();
      }
      touch = false;
    });

    // Tabbing to the link with the keyboard opens the menu too.
    var skipFocus = false;
    link.addEventListener("focus", function () {
      if (!skipFocus && link.matches(":focus-visible")) open();
    });

    panel.addEventListener("click", function (e) {
      if (e.target.closest("a")) close();
    });

    li.addEventListener("focusout", function (e) {
      if (e.relatedTarget && !li.contains(e.relatedTarget)) close();
    });
    document.addEventListener("pointerdown", function (e) {
      if (isOpen() && !li.contains(e.target)) close();
    });
    document.addEventListener("keydown", function (e) {
      if (e.key !== "Escape" || !isOpen()) return;
      if (panel.contains(document.activeElement)) {
        skipFocus = true;
        link.focus();
        skipFocus = false;
      }
      close();
    });
  }

  function buildDrawerMenu() {
    var link = findLink(".nav-drawer-links", /#features$/);
    if (!link) return;
    var li = link.parentNode;
    li.classList.add("nav-drawer-group");
    li.innerHTML =
      '<button type="button" class="nav-drawer-toggle" aria-expanded="false" aria-controls="nav-drawer-features">Features' + CHEVRON + "</button>" +
      '<div class="nav-drawer-sub" id="nav-drawer-features" hidden>' +
        FEATURES.map(function (f) {
          return '<a class="nav-drawer-sublink" href="' + f.href + '"' + here(f.href) + ">" + f.title + "</a>";
        }).join("") +
      "</div>";
    var toggle = li.querySelector(".nav-drawer-toggle");
    var sub = li.querySelector(".nav-drawer-sub");
    toggle.addEventListener("click", function () {
      var show = sub.hidden;
      sub.hidden = !show;
      toggle.setAttribute("aria-expanded", show ? "true" : "false");
    });
  }

  var top = "body > nav .nav-links";
  addMenu(findLink(top, /#features$/), "nav-features-menu", "nav-panel--features", featuresHtml());
  addMenu(findLink(top, /templates(\.html)?$/), "nav-templates-menu", "nav-panel--templates", templatesHtml());
  buildDrawerMenu();
})();

(function () {
  var drawer = document.getElementById("nav-drawer");
  var backdrop = document.querySelector(".nav-backdrop");
  var openBtn = document.querySelector(".nav-menu-btn");
  var closeBtn = document.querySelector(".nav-drawer-close");
  if (!drawer || !backdrop || !openBtn) return;

  function openMenu() {
    drawer.classList.add("is-open");
    drawer.setAttribute("aria-hidden", "false");
    backdrop.hidden = false;
    backdrop.setAttribute("aria-hidden", "false");
    openBtn.setAttribute("aria-expanded", "true");
    document.body.classList.add("nav-open");
  }

  function closeMenu() {
    drawer.classList.remove("is-open");
    drawer.setAttribute("aria-hidden", "true");
    backdrop.hidden = true;
    backdrop.setAttribute("aria-hidden", "true");
    openBtn.setAttribute("aria-expanded", "false");
    document.body.classList.remove("nav-open");
  }

  openBtn.addEventListener("click", openMenu);
  if (closeBtn) closeBtn.addEventListener("click", closeMenu);
  backdrop.addEventListener("click", closeMenu);
  drawer.querySelectorAll("a").forEach(function (link) {
    link.addEventListener("click", closeMenu);
  });
  document.addEventListener("keydown", function (e) {
    if (e.key === "Escape" && drawer.classList.contains("is-open")) closeMenu();
  });
})();

(function () {
  var link = document.getElementById("footer-app-store");
  if (!link) return;
  var url = (window.appStoreUrl || "").trim();
  if (!url) return;
  link.href = url;
  link.target = "_blank";
  link.rel = "noopener noreferrer";
})();
