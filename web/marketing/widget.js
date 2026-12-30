/**
 * Get Bookking booking button for a shop's own website. Design → "Add to site" gives:
 *
 *   <a href="https://shop-name.getbookking.com/appointments" data-bookking="shop-name" data-bookking-style="auto">Book now</a>
 *   <script src="https://getbookking.com/widget.js" async></script>
 *
 * Clicking opens booking in a popup. Without this script the link goes to the shop's booking page.
 * data-bookking-style="auto" lets the button follow the color, shape and words saved in Design.
 */
(function () {
  'use strict';
  if (window.__bookkingWidget) return;
  window.__bookkingWidget = true;

  var script = document.currentScript;
  var overlay = null;

  function embedUrl(slug) {
    // data-base is for testing against a local copy of the booking site.
    var base = script && script.getAttribute('data-base');
    if (base) return base.replace(/\/$/, '') + '/' + slug + '/appointments';
    return 'https://' + slug + '.getbookking.com/appointments';
  }

  function cleanSlug(value) {
    var slug = String(value || '').trim().toLowerCase();
    return /^[a-z0-9][a-z0-9-]{0,62}$/.test(slug) ? slug : '';
  }

  /** The owner's colors and header choices, taken from the button's link. */
  function lookQuery(el) {
    var parts = String(el.getAttribute('href') || '').split('?')[1] || '';
    var keep = parts.split('&').filter(function (p) {
      return /^(accent|bg)=[0-9a-fA-F]{6}$/.test(p) || /^(name|logo)=0$/.test(p);
    });
    var accent = el.getAttribute('data-accent') || '';
    if (!/(^|&)accent=/.test(keep.join('&')) && /^[0-9a-fA-F]{6}$/.test(accent)) keep.push('accent=' + accent);
    return keep.length ? '?' + keep.join('&') : '';
  }

  function makeFrame(slug, query) {
    var el = document.createElement('iframe');
    el.src = embedUrl(slug) + query;
    el.title = 'Book online';
    el.setAttribute('allow', 'payment');
    el.style.cssText = 'display:block;width:100%;flex:1;border:0;background:#fff;';
    return el;
  }

  function close() {
    if (!overlay) return;
    overlay.remove();
    overlay = null;
    document.removeEventListener('keydown', onKey);
  }

  function onKey(e) {
    if (e.key === 'Escape') close();
  }

  function open(slug, query) {
    close();
    overlay = document.createElement('div');
    overlay.setAttribute('role', 'dialog');
    overlay.setAttribute('aria-modal', 'true');
    overlay.setAttribute('aria-label', 'Book online');
    overlay.style.cssText = 'position:fixed;inset:0;z-index:2147483647;background:rgba(0,0,0,.55);display:flex;align-items:center;justify-content:center;padding:12px;';
    var panel = document.createElement('div');
    panel.style.cssText = 'display:flex;flex-direction:column;width:100%;max-width:720px;height:100%;max-height:860px;background:#fff;border-radius:14px;overflow:hidden;';
    var x = document.createElement('button');
    x.type = 'button';
    x.textContent = '\u00d7';
    x.setAttribute('aria-label', 'Close booking');
    x.style.cssText = 'align-self:flex-end;border:0;background:none;color:#1b1b1b;font:28px/1 sans-serif;padding:8px 14px;cursor:pointer;';
    x.onclick = close;
    function paint(bg) {
      if (!/^[0-9a-fA-F]{6}$/.test(bg || '')) return;
      panel.style.background = '#' + bg;
      x.style.color = inkOn('#' + bg);
    }
    var fromLink = (/[?&]bg=([0-9a-fA-F]{6})/.exec(query) || [])[1];
    if (fromLink) paint(fromLink);
    else loadLook(slug).then(function (p) { paint(String(p && p.bg || '').replace('#', '')); });
    var frame = makeFrame(slug, query);
    panel.appendChild(x);
    panel.appendChild(frame);
    overlay.appendChild(panel);
    overlay.addEventListener('click', function (e) { if (e.target === overlay) close(); });
    document.body.appendChild(overlay);
    document.addEventListener('keydown', onKey);
    x.focus();
  }

  var looks = {};

  /** The shop's saved look, so changes in Design show without pasting the code again. */
  function loadLook(slug) {
    if (!window.fetch) return Promise.resolve(null);
    if (!looks[slug]) {
      looks[slug] = fetch('https://firestore.googleapis.com/v1/projects/test-app-96812/databases/(default)/documents/publicSites/' +
        slug + '?mask.fieldPaths=bookingWidget')
        .then(function (r) { return r.ok ? r.json() : null; })
        .then(function (doc) {
          var fields = (((doc && doc.fields || {}).bookingWidget || {}).mapValue || {}).fields;
          if (!fields) return null;
          var out = {};
          Object.keys(fields).forEach(function (k) {
            var v = fields[k];
            out[k] = v.stringValue !== undefined ? v.stringValue : v.booleanValue;
          });
          return out;
        })
        .catch(function () { return null; });
    }
    return looks[slug];
  }

  function inkOn(hex) {
    return parseInt(hex.substr(1, 2), 16) * 0.299 + parseInt(hex.substr(3, 2), 16) * 0.587 +
      parseInt(hex.substr(5, 2), 16) * 0.114 > 160 ? '#000000' : '#ffffff';
  }

  /** Only buttons from our code are restyled; a button the owner designed is left alone. */
  function dressButtons() {
    var radius = { round: '30px', soft: '10px', square: '0' };
    [].forEach.call(document.querySelectorAll('[data-bookking][data-bookking-style="auto"]'), function (el) {
      var slug = cleanSlug(el.getAttribute('data-bookking'));
      if (!slug) return;
      loadLook(slug).then(function (p) {
        if (!p) return;
        if (/^#[0-9a-fA-F]{6}$/.test(p.color || '')) {
          el.style.background = p.color;
          el.style.color = inkOn(p.color);
        }
        if (radius[p.shape] !== undefined) el.style.borderRadius = radius[p.shape];
        if (String(p.words || '').trim()) el.textContent = String(p.words).trim();
      });
    });
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', dressButtons);
  else dressButtons();

  // Delegated, so buttons added to the page later work too. New-tab clicks keep the normal link.
  document.addEventListener('click', function (e) {
    var el = e.target && e.target.closest ? e.target.closest('[data-bookking]') : null;
    if (!el || e.defaultPrevented || e.metaKey || e.ctrlKey || e.shiftKey || e.button) return;
    var slug = cleanSlug(el.getAttribute('data-bookking'));
    if (!slug) return;
    e.preventDefault();
    open(slug, lookQuery(el));
  });
})();
