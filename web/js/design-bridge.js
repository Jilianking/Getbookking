/**
 * Design editor bridge — runs on the public booking site when framed by getbookking.com/design.
 * Dormant for normal visitors and for the iOS WKWebView (no ?bk_design=1 / Design shell).
 * Speaks postMessage with the parent Design shell only.
 */
(function () {
  'use strict';

  var ALLOWED_PARENT_ORIGINS = [
    'https://getbookking.com',
    'https://www.getbookking.com',
    'https://getbooking.com',
    'https://www.getbooking.com',
    'https://test-app-96812-marketing.web.app',
    'http://127.0.0.1:5000',
    'http://localhost:5000',
    'http://127.0.0.1:5002',
    'http://localhost:5002',
    'http://127.0.0.1:5007',
    'http://localhost:5007'
  ];

  var SHEET_ONLY = {
    heroImage: 1,
    studio12PhilosophyImage: 1,
    studio12BookCtaImage: 1,
    classicAboutImage: 1
  };

  /** Keys the web editor cannot save yet — no dashed outline, no inline edit. */
  function isUnsupportedTextKey(key) {
    if (!key) return true;
    if (/^svc:/.test(key)) return true;
    if (/^s12Process:/.test(key) && !/^s12Process:\d+:(title|body)$/.test(key)) return true;
    if (/^charterFaq:/.test(key)) return true;
    if (/^tm:/.test(key)) return true;
    if (/:edit$/.test(key)) return true;
    return false;
  }

  var active = false;
  var editingStartValue = '';
  var browsing = false;
  var designTool = null;
  var cursorEl = null;
  var lastSample = '';
  var hoverEl = null;
  var hoverFrame = null;
  var selectFrame = null;
  var parentOrigin = null;
  var pendingSection = null;
  var cardClicksInstalled = false;
  var styleEl = null;
  var editingEl = null;
  var markObserver = null;
  var stampTimer = null;
  var navGuardsInstalled = false;
  var originalAssign = null;
  var originalReplace = null;
  var originalOpen = null;
  var originalPushState = null;
  var originalReplaceState = null;

  function resolveEditTarget(t) {
    if (!t || !t.closest) return null;
    var keyed = t.closest('[data-edit-key]');
    if (keyed) return keyed;
    var link = t.closest('a[href]');
    if (link) {
      if (link.getAttribute('data-edit-key')) return link;
      return link.querySelector('[data-edit-key][data-bk-design-editable="1"],[data-edit-key][data-bk-design-photo="1"]') ||
        link.querySelector('[data-edit-key]');
    }
    return null;
  }

  function activateEditTarget(keyed) {
    if (!keyed) return false;
    var key = keyed.getAttribute('data-edit-key');
    if (isUnsupportedTextKey(key) && !isPhotoKey(key)) return false;
    if (isSheetOnlyKey(key)) {
      selectPhoto(keyed, key);
      return true;
    }
    if (isInlineTextKey(key)) {
      startInlineEdit(keyed);
      return true;
    }
    return false;
  }

  function isAllowedOrigin(origin) {
    if (!origin) return false;
    if (ALLOWED_PARENT_ORIGINS.indexOf(origin) !== -1) return true;
    if (/^https?:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/.test(origin)) return true;
    return false;
  }

  function post(type, payload) {
    // iPhone builder: a section's details changed (layout, order); send them to the app instead.
    if (type === 'section-refresh' && window.__bkNativeDesign && window.parent === window) {
      var refreshed = document.querySelector('[data-bk-design-selected]');
      if (refreshed) nativePost({ action: 'sectionSelect', info: nativeSectionPayload(refreshed) });
      return;
    }
    // iPhone builder: a "+ Text here" spot was tapped.
    if (type === 'tbox-place' && window.__bkNativeDesign && window.parent === window) {
      nativePost({ action: 'tboxPlace', where: payload || {} });
      return;
    }
    if (type === 'section-open' && (!parentOrigin || window.parent === window)) {
      pendingSection = payload || {};
      return;
    }
    if (!parentOrigin || window.parent === window) return;
    try {
      window.parent.postMessage({ source: 'bk-design-bridge', type: type, payload: payload || {} }, parentOrigin);
    } catch (e) { /* ignore */ }
  }

  function flushPendingSection() {
    if (!pendingSection || !parentOrigin || window.parent === window) return;
    var payload = pendingSection;
    pendingSection = null;
    post('section-open', payload);
  }

  function isSheetOnlyKey(key) {
    if (!key) return true;
    if (SHEET_ONLY[key]) return true;
    if (key.indexOf('galleryImage') === 0) return true;
    if (key.indexOf('featuredWork') === 0) return true;
    if (key.indexOf('sectionPhoto:') === 0) return true;
    return false;
  }

  function isPhotoKey(key) {
    return isSheetOnlyKey(key);
  }

  function isInlineTextKey(key) {
    if (!key || isSheetOnlyKey(key) || isUnsupportedTextKey(key)) return false;
    if (key.indexOf('color:') === 0) return false;
    return true;
  }

  function textOf(el) {
    var raw = (el.innerText != null ? el.innerText : el.textContent) || '';
    return String(raw).replace(/^\s+|\s+$/g, '');
  }

  function ringChild(el, kind) {
    if (!el || !el.children) return null;
    for (var i = 0; i < el.children.length; i++) {
      var child = el.children[i];
      if (child.getAttribute && child.getAttribute('data-ring') === kind) return child;
    }
    return null;
  }

  function ensureCardRing(el, kind) {
    if (!el || ringChild(el, kind)) return;
    if (window.getComputedStyle(el).position === 'static') el.style.position = 'relative';
    var ring = document.createElement('div');
    ring.className = 'bk-card-ring';
    ring.setAttribute('data-ring', kind);
    el.appendChild(ring);
  }

  function removeCardRing(el, kind) {
    var ring = ringChild(el, kind);
    if (ring && ring.parentNode) ring.parentNode.removeChild(ring);
  }

  function clearSelection() {
    [].forEach.call(document.querySelectorAll('[data-bk-design-selected]'), function (n) {
      n.removeAttribute('data-bk-design-selected');
      removeCardRing(n, 'selected');
    });
    if (selectFrame) {
      selectFrame.style.display = 'none';
      selectFrame.removeAttribute('data-label');
    }
  }

  function placeCaretAtEnd(el) {
    try {
      el.focus();
      var range = document.createRange();
      range.selectNodeContents(el);
      range.collapse(false);
      var sel = window.getSelection();
      if (sel) {
        sel.removeAllRanges();
        sel.addRange(range);
      }
    } catch (e) { /* ignore */ }
  }

  function installStyle() {
    if (styleEl) return;
    styleEl = document.createElement('style');
    styleEl.id = 'bk-design-bridge-style';
    // Canvas-only: site chrome is inert. Only edit / photo / color targets receive hits.
    styleEl.textContent =
      'html.bk-design-mode{overscroll-behavior:none;}' +
      // Text you can type in shows a text cursor; clicking it edits in place.
      'html.bk-design-mode:not(.bk-tool-text):not(.bk-tool-background) [data-edit-key][data-bk-design-editable="1"]{cursor:text!important;}' +
      // Hidden sections collapse to a labeled bar while editing so they can be selected and shown again.
      // Color bands ignore the pointer on their content; text boxes, their bar and the spots must take it.
      'html.bk-design-mode .bk-tbox,html.bk-design-mode .bk-tbox *,html.bk-design-mode .bk-tbox-spot{pointer-events:auto!important;}' +
      'html.bk-design-mode .bk-tbox{display:block!important;outline:1px dashed rgba(0,122,255,.45);outline-offset:4px;min-height:1.6em;cursor:text;}' +
      'html.bk-design-mode .bk-tbox [data-edit-key]:empty::before{content:"Type here";opacity:.45;}' +
      'html.bk-design-mode .bk-tbox [data-edit-key]{display:inline-block;min-width:8em;}' +
      'html.bk-design-mode .bk-tbox-tools{position:absolute;left:50%;bottom:100%;transform:translateX(-50%);display:none;gap:2px;padding:3px;background:#1f1f1f;border-radius:8px;z-index:40;white-space:nowrap;}' +
      'html.bk-design-mode .bk-tbox:hover .bk-tbox-tools,html.bk-design-mode .bk-tbox:focus-within .bk-tbox-tools{display:flex;}' +
      'html.bk-design-mode .bk-tbox-tools button{all:unset;cursor:pointer;color:#fff;font:600 11px/1 system-ui,sans-serif;padding:6px 9px;border-radius:6px;}' +
      'html.bk-design-mode .bk-tbox-tools button:hover{background:#3a3a3a;}' +
      'html.bk-design-mode .bk-tbox-tools{align-items:center;}' +
      'html.bk-design-mode .bk-tbox-tools button[aria-pressed="true"]{background:#fff;color:#2b201c;}' +
      'html.bk-design-mode .bk-tbox-spot{grid-column:1/-1;flex:0 0 100%;width:100%;box-sizing:border-box;margin:6px 0;padding:10px;text-align:center;border:2px dashed #007aff;border-radius:8px;color:#007aff;background:rgba(0,122,255,.06);font:600 12px/1 system-ui,sans-serif;letter-spacing:0;text-transform:none;cursor:pointer;position:relative;z-index:30;}' +
      // Faint until the pointer is over their section, so a long page isn't a wall of blue.
      'html.bk-design-mode .bk-tbox-spot{opacity:.22;}' +
      // Empty About photos say what a click does.
      'html.bk-design-mode :is(.classic-about-photo--empty,.stonecut-about-photo--empty){display:flex!important;align-items:center;justify-content:center;cursor:pointer;}' +
      'html.bk-design-mode :is(.classic-about-photo--empty,.stonecut-about-photo--empty)::after{content:"Add photo";font:600 16px/1 system-ui,sans-serif;letter-spacing:.08em;text-transform:uppercase;opacity:.75;}' +
      'html.bk-design-mode [data-bk-section]:hover .bk-tbox-spot,html.bk-design-mode [data-bk-section].bk-tbox-over .bk-tbox-spot{opacity:1;}' +
      'html.bk-design-mode .bk-tbox-spot:hover,html.bk-design-mode .bk-tbox-spot.is-over{background:#007aff;color:#fff;}' +
      'html.bk-design-mode [data-bk-section-hidden]{display:block!important;position:relative!important;height:48px!important;min-height:0!important;padding:0!important;margin:0!important;overflow:hidden!important;cursor:pointer;}' +
      'html.bk-design-mode [data-bk-section-hidden]>*{visibility:hidden!important;}' +
      'html.bk-design-mode [data-bk-section-hidden]::after{content:attr(data-bk-section-label) " \\00B7  hidden";position:absolute;inset:0;display:flex;align-items:center;justify-content:center;font:600 12px/1 system-ui,sans-serif;letter-spacing:.08em;text-transform:uppercase;color:#6b5e4a;background:repeating-linear-gradient(135deg,#f4efe6 0 10px,#ebe4d8 10px 20px);}' +
      'html.bk-design-mode a[href],' +
      'html.bk-design-mode button,' +
      'html.bk-design-mode input,' +
      'html.bk-design-mode select,' +
      'html.bk-design-mode textarea,' +
      'html.bk-design-mode form,' +
      'html.bk-design-mode label,' +
      'html.bk-design-mode [role="button"],' +
      'html.bk-design-mode [role="link"],' +
      'html.bk-design-mode .tattoo-sidebar,' +
      'html.bk-design-mode .tattoo-nav-menu,' +
      'html.bk-design-mode .gallery-lightbox-trigger{pointer-events:none!important;cursor:default!important;}' +
      /* Menu opens the drawer; the panel fill is the sidebar color. */
      'html.bk-design-mode .tattoo-nav-menu,' +
      'html.bk-design-mode .tattoo-sidebar-panel,' +
      'html.bk-design-mode .tattoo-sidebar-close{pointer-events:auto!important;cursor:pointer!important;}' +
      'html.bk-design-mode .tattoo-sidebar-open .tattoo-sidebar-backdrop{pointer-events:auto!important;cursor:pointer!important;}' +
      'html.bk-design-mode .tattoo-sidebar:not(.tattoo-sidebar-open) .tattoo-sidebar-backdrop{pointer-events:none!important;}' +
      'html.bk-design-mode .tattoo-sidebar-open .tattoo-sidebar-panel{outline:2px dashed rgba(139,111,71,0.45)!important;outline-offset:-2px!important;}' +
      'html.bk-design-mode .tattoo-sidebar-panel[data-bk-design-selected]{outline:2px solid rgba(44,32,24,0.85)!important;outline-offset:-2px!important;}' +
      /* Band content stays hittable so each home card, not the invisible cover, is the target. */
      'html.bk-design-mode .bk-band-content,' +
      'html.bk-design-mode .blade-band-content{pointer-events:auto!important;}' +
      'html.bk-design-mode button.bk-hero-image-hit,' +
      'html.bk-design-mode button.luxe-hero-image-hit,' +
      'html.bk-design-mode button.bk-color-band-hit,' +
      'html.bk-design-mode button.bk-hero-image-hit[data-edit-key],' +
      'html.bk-design-mode button.luxe-hero-image-hit[data-edit-key],' +
      'html.bk-design-mode button.bk-color-band-hit[data-edit-key]{pointer-events:none!important;}' +
      /* Re-enable only builder targets */
      'html.bk-design-mode [data-edit-key][data-bk-design-editable="1"],' +
      'html.bk-design-mode [data-edit-key][data-bk-design-photo="1"],' +
      'html.bk-design-mode [data-bk-color-surface],' +
      'html.bk-design-mode nav,' +
      'html.bk-design-mode footer{pointer-events:auto!important;}' +
      /* Brand / CTA links that wrap editable text — hit the link, edit the child, never navigate */
      'html.bk-design-mode a[href]:has([data-bk-design-editable="1"]),' +
      'html.bk-design-mode a[href]:has([data-bk-design-photo="1"]),' +
      'html.bk-design-mode a[data-edit-key][data-bk-design-editable="1"],' +
      'html.bk-design-mode a[data-edit-key][data-bk-design-photo="1"]{pointer-events:auto!important;cursor:text!important;}' +
      'html.bk-design-mode a[href]:has([data-bk-design-editable="1"]) [data-bk-design-editable="1"],' +
      'html.bk-design-mode a[href]:has([data-bk-design-photo="1"]) [data-bk-design-photo="1"]{pointer-events:auto!important;}' +
      'html.bk-design-mode [data-edit-key]{cursor:default;outline:none!important;box-shadow:none!important;}' +
      'html.bk-design-mode.bk-tool-text [data-edit-key][data-bk-design-editable="1"]{cursor:text!important;' +
      'outline:2px dashed rgba(139,111,71,0.55)!important;outline-offset:3px!important;}' +
      'html.bk-design-mode [data-edit-key][data-bk-inline-editing]{outline:2px solid rgba(44,32,24,0.9)!important;' +
      'outline-offset:3px!important;}';
    document.head.appendChild(styleEl);
    stampEditableMarks();
  }

  function stampEditableMarks() {
    if (active) addTboxTools();
    [].forEach.call(document.querySelectorAll('[data-edit-key]'), function (el) {
      var key = el.getAttribute('data-edit-key');
      el.removeAttribute('data-bk-design-editable');
      el.removeAttribute('data-bk-design-photo');
      if (isPhotoKey(key)) {
        el.setAttribute('data-bk-design-photo', '1');
      } else if (isInlineTextKey(key)) {
        el.setAttribute('data-bk-design-editable', '1');
      }
    });
  }

  function scheduleStamp() {
    if (stampTimer) return;
    stampTimer = setTimeout(function () {
      stampTimer = null;
      if (active) stampEditableMarks();
    }, 80);
  }

  function observeEditableMarks() {
    if (markObserver || !document.documentElement) return;
    markObserver = new MutationObserver(scheduleStamp);
    markObserver.observe(document.documentElement, { childList: true, subtree: true });
  }

  function stopObservingEditableMarks() {
    if (markObserver) {
      markObserver.disconnect();
      markObserver = null;
    }
    if (stampTimer) {
      clearTimeout(stampTimer);
      stampTimer = null;
    }
  }

  function uninstallStyle() {
    if (styleEl && styleEl.parentNode) styleEl.parentNode.removeChild(styleEl);
    styleEl = null;
    if (hoverFrame && hoverFrame.parentNode) hoverFrame.parentNode.removeChild(hoverFrame);
    if (selectFrame && selectFrame.parentNode) selectFrame.parentNode.removeChild(selectFrame);
    hoverFrame = null;
    selectFrame = null;
    document.documentElement.classList.remove('bk-design-mode');
    clearSelection();
    [].forEach.call(document.querySelectorAll('[data-bk-design-editable],[data-bk-design-photo]'), function (n) {
      n.removeAttribute('data-bk-design-editable');
      n.removeAttribute('data-bk-design-photo');
    });
    if (editingEl) {
      editingEl.removeAttribute('contenteditable');
      editingEl.removeAttribute('spellcheck');
      editingEl.removeAttribute('data-bk-inline-editing');
      editingEl = null;
    }
  }

  function commitInlineEdit() {
    if (!editingEl) return;
    var el = editingEl;
    var key = el.getAttribute('data-edit-key');
    var value = textOf(el);
    // Removing contenteditable can blur the text and run this again; hold on to the element.
    el.removeAttribute('contenteditable');
    el.removeAttribute('spellcheck');
    el.removeAttribute('data-bk-inline-editing');
    var unchanged = value === editingStartValue;
    editingEl = null;
    // Clicking text and clicking away without typing isn't an edit; don't mark the design unsaved.
    if (!key || !isInlineTextKey(key) || unchanged) return;
    var extra = { key: key, value: value };
    // Studio 12 process steps save as one list, so send every step's current words.
    if (/^s12Process:\d+:(title|body)$/.test(key)) extra.steps = processStepsOnPage();
    post('field-edit', extra);
  }

  function processStepsOnPage() {
    var steps = [];
    [].forEach.call(document.querySelectorAll('[data-edit-key^="s12Process:"]'), function (n) {
      var m = /^s12Process:(\d+):(title|body)$/.exec(n.getAttribute('data-edit-key') || '');
      if (!m) return;
      var i = Number(m[1]);
      steps[i] = steps[i] || { title: '', body: '' };
      steps[i][m[2]] = textOf(n);
    });
    return steps.filter(Boolean);
  }

  function textColorOf(el) {
    try { return cssColorToHex(window.getComputedStyle(el).color); } catch (e) { return ''; }
  }

  function startInlineEdit(el) {
    if (editingEl === el) return;
    commitInlineEdit();
    editingEl = el;
    editingStartValue = textOf(el);
    el.setAttribute('data-bk-inline-editing', '1');
    el.setAttribute('contenteditable', 'true');
    el.setAttribute('spellcheck', 'true');
    setTimeout(function () {
      if (editingEl !== el) return;
      placeCaretAtEnd(el);
    }, 0);
    var fontSize = 0;
    try { fontSize = Math.round(parseFloat(window.getComputedStyle(el).fontSize)) || 0; } catch (e) { fontSize = 0; }
    post('field-select', {
      key: el.getAttribute('data-edit-key'),
      value: textOf(el),
      kind: 'text',
      fontSize: fontSize,
      color: textColorOf(el)
    });
  }

  /* ── Text boxes placed anywhere in a section ── */

  var tboxMoving = null;

  function clearTboxSpots() {
    tboxMoving = null;
    [].forEach.call(document.querySelectorAll('.bk-tbox-over'), function (n) { n.classList.remove('bk-tbox-over'); });
    [].forEach.call(document.querySelectorAll('.bk-tbox-spot'), function (n) { n.parentNode.removeChild(n); });
    if (window.__bkTbox) {
      [].forEach.call(document.querySelectorAll('[data-bk-section]'), function (section) { window.__bkTbox.unstack(section); });
    }
  }

  function tboxSpot(section, anchor, pos, index, label) {
    var spot = document.createElement('div');
    spot.className = 'bk-tbox-spot';
    spot.setAttribute('data-section', section.getAttribute('data-bk-section'));
    spot.setAttribute('data-anchor', anchor);
    spot.setAttribute('data-pos', pos);
    spot.setAttribute('data-index', String(index));
    spot.textContent = label;
    return spot;
  }

  /** One spot per place a box can go, matching how the section is laid out right now. */
  function showTboxSpots(moving) {
    var T = window.__bkTbox;
    if (!T) return;
    if (editingEl) commitInlineEdit();
    clearSelection();
    clearTboxSpots();
    tboxMoving = moving || null;
    var verb = moving ? '+ Move here' : '+ Text here';
    [].forEach.call(document.querySelectorAll('[data-bk-section]:not([data-bk-section-hidden])'), function (section) {
      var items = T.items(section).map(function (item) { return T.isButton(item) ? T.stack(item) : item; });
      var columns = !!section.querySelector('.bk-sec-photo') || !!section.querySelector(T.columns);
      // Measured before any spot is added, so the spots don't change the answer.
      var beside = items.map(function (item, i) {
        return i > 0 && item.parentNode === items[i - 1].parentNode &&
          item.getBoundingClientRect().left >= items[i - 1].getBoundingClientRect().right - 1;
      });
      if (!items.length) T.container(section).appendChild(tboxSpot(section, '', 'after', 0, verb));
      items.forEach(function (item, i) {
        var key = T.key(item);
        var parent = item.parentNode;
        var first = i === 0 || items[i - 1].parentNode !== parent;
        var next = items[i + 1] && items[i + 1].parentNode === parent ? items[i + 1] : null;
        if (beside[i]) columns = true;
        if (item.classList.contains('bk-tbox-stack')) {
          // Under the button is its own place; above it only needs a spot when nothing else covers it.
          if (first || beside[i]) item.insertBefore(tboxSpot(section, key, 'before', i, verb), item.firstChild);
          item.appendChild(tboxSpot(section, key, 'after', i + 1, verb));
        } else {
          if (first) parent.insertBefore(tboxSpot(section, key, 'before', i, verb), item);
          parent.insertBefore(tboxSpot(section, key, 'after', i + 1, verb), next);
        }
      });
      var photo = section.querySelector('.bk-sec-photo');
      if (photo) photo.appendChild(tboxSpot(section, 'photo', 'after', 0, moving ? '+ Move under photo' : '+ Text under photo'));
      if (columns) section.appendChild(tboxSpot(section, 'end', 'after', 0, moving ? '+ Move across section' : '+ Text across section'));
    });
  }

  function placeTboxAt(spot) {
    var moving = tboxMoving;
    var where = {
      section: spot.getAttribute('data-section'),
      anchor: spot.getAttribute('data-anchor'),
      pos: spot.getAttribute('data-pos'),
      index: Number(spot.getAttribute('data-index')),
      moving: moving
    };
    clearTboxSpots();
    post('tbox-place', where);
  }

  /** The empty text box being typed in, if any. */
  function emptyTboxBeingEdited() {
    var box = editingEl && editingEl.closest ? editingEl.closest('[data-bk-tbox]') : null;
    return box && !String(textOf(editingEl) || '').replace(/\u200b/g, '').trim() ? box : null;
  }

  /** Small Move / Align / Delete bar on each box, shown on hover or while typing in it. */
  /** Lights the icon matching how the box looks now (its own choice, or the layout's). */
  function markTboxSide(box) {
    var shown = window.getComputedStyle(box).textAlign;
    var current = shown === 'center' ? 'center' : (shown === 'right' || shown === 'end' ? 'right' : 'left');
    [].forEach.call(box.querySelectorAll('[data-tbox-action^="align-"]'), function (b) {
      var on = b.getAttribute('data-tbox-action') === 'align-' + current ? 'true' : 'false';
      if (b.getAttribute('aria-pressed') !== on) b.setAttribute('aria-pressed', on);
    });
  }

  /** Edit off: take the bars off the page, and drop boxes nothing was typed into. */
  function leaveTboxes() {
    [].forEach.call(document.querySelectorAll('.bk-tbox'), function (box) {
      var bar = box.querySelector('.bk-tbox-tools');
      if (bar) bar.parentNode.removeChild(bar);
      var field = box.querySelector('[data-edit-key]');
      var id = box.getAttribute('data-bk-tbox');
      if (id && field && !String(textOf(field) || '').replace(/\u200b/g, '').trim()) {
        post('tbox-action', { id: id, action: 'delete-empty' });
      }
    });
  }

  function addTboxTools() {
    if (!active) return;
    [].forEach.call(document.querySelectorAll('.bk-tbox'), function (box) {
      if (box.querySelector('.bk-tbox-tools')) { markTboxSide(box); return; }
      var bar = document.createElement('div');
      bar.className = 'bk-tbox-tools';
      // The same left / center / right icons as the Alignment control in the editor's side panel.
      // What the box looks like now, whether that comes from its own choice or from the layout.
      var shown = window.getComputedStyle(box).textAlign;
      var current = shown === 'center' ? 'center' : (shown === 'right' || shown === 'end' ? 'right' : 'left');
      [['move', 'Move'], ['align-left', 'M2 2h14M2 7h8M2 12h11'], ['align-center', 'M2 2h14M5 7h8M3.5 12h11'],
        ['align-right', 'M2 2h14M8 7h8M5 12h11'], ['delete', 'Delete']].forEach(function (a) {
        var b = document.createElement('button');
        b.type = 'button';
        b.setAttribute('data-tbox-action', a[0]);
        var side = a[0].indexOf('align-') === 0 ? a[0].slice(6) : '';
        if (side) {
          b.setAttribute('aria-label', 'Align ' + side);
          b.title = 'Align ' + side;
          b.setAttribute('aria-pressed', side === current ? 'true' : 'false');
          b.innerHTML = '<svg width="18" height="14" viewBox="0 0 18 14" aria-hidden="true" style="display:block"><path d="' + a[1] +
            '" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" fill="none"/></svg>';
        } else {
          b.textContent = a[1];
        }
        bar.appendChild(b);
      });
      box.appendChild(bar);
      markTboxSide(box);
    });
  }

  function onTboxDragOver(ev) {
    var over = ev.target && ev.target.closest ? ev.target.closest('[data-bk-section]') : null;
    [].forEach.call(document.querySelectorAll('.bk-tbox-over'), function (n) { if (n !== over) n.classList.remove('bk-tbox-over'); });
    if (over) over.classList.add('bk-tbox-over');
    var spot = ev.target && ev.target.closest ? ev.target.closest('.bk-tbox-spot') : null;
    if (!spot) return;
    ev.preventDefault();
    [].forEach.call(document.querySelectorAll('.bk-tbox-spot.is-over'), function (n) { n.classList.remove('is-over'); });
    spot.classList.add('is-over');
  }

  function onTboxDrop(ev) {
    var spot = ev.target && ev.target.closest ? ev.target.closest('.bk-tbox-spot') : null;
    if (!spot) return;
    ev.preventDefault();
    placeTboxAt(spot);
  }

  function selectPhoto(keyed, key) {
    commitInlineEdit();
    clearSelection();
    keyed.setAttribute('data-bk-design-selected', '1');
    post('field-select', { key: key, kind: 'sheet', value: '' });
  }

  function stopNavEvent(ev) {
    ev.preventDefault();
    ev.stopPropagation();
    if (ev.stopImmediatePropagation) ev.stopImmediatePropagation();
  }

  /** Clicks inside the preview open the card. Navigation stays off while Edit is on. */
  function onClickCapture(ev) {
    if (!designLive()) return;
    var t = ev.target;
    while (t && t.nodeType !== 1) t = t.parentNode;
    if (t && t.closest && (t.closest('.tattoo-nav-menu') || t.closest('.tattoo-sidebar-close') || (t.closest('.tattoo-sidebar-backdrop') && t.closest('.tattoo-sidebar-open')))) {
      stopNavEvent(ev);
      return;
    }
    // The click that follows a press on text must not re-select the card, or it would end the edit.
    if (editingEl && t && (t === editingEl || editingEl.contains(t))) {
      stopNavEvent(ev);
      return;
    }
    var spot = t && t.closest ? t.closest('.bk-tbox-spot') : null;
    if (spot) {
      stopNavEvent(ev);
      placeTboxAt(spot);
      return;
    }
    var tool = t && t.closest ? t.closest('[data-tbox-action]') : null;
    if (tool) {
      stopNavEvent(ev);
      var boxId = tool.closest('[data-bk-tbox]').getAttribute('data-bk-tbox');
      if (editingEl) commitInlineEdit();
      post('tbox-action', { id: boxId, action: tool.getAttribute('data-tbox-action') });
      return;
    }
    // An empty "Add photo" box (Photo left / right chosen, no photo yet): one click opens the picker.
    var emptyPhoto = t && t.closest ? t.closest('.bk-sec-photo--empty[data-edit-key],.classic-about-photo--empty[data-edit-key],.stonecut-about-photo--empty[data-edit-key]') : null;
    if (emptyPhoto) {
      stopNavEvent(ev);
      var emptyKey = emptyPhoto.getAttribute('data-edit-key');
      selectPhoto(emptyPhoto, emptyKey);
      post('photo-upload', { key: emptyKey });
      return;
    }
    var card = (t && cardFromPoint(ev.clientX, ev.clientY)) || (t && cardTargetFrom(t));
    if (card) {
      stopNavEvent(ev);
      selectCard(card, t);
      return;
    }
    if (active) stopNavEvent(ev);
  }

  function onSubmitCapture(ev) {
    if (!active) return;
    stopNavEvent(ev);
  }

  function installNavGuards() {
    if (navGuardsInstalled) return;
    navGuardsInstalled = true;
    try {
      originalAssign = window.location.assign.bind(window.location);
      window.location.assign = function () {
        if (active) return;
        return originalAssign.apply(window.location, arguments);
      };
    } catch (e) { /* ignore */ }
    try {
      originalReplace = window.location.replace.bind(window.location);
      window.location.replace = function () {
        if (active) return;
        return originalReplace.apply(window.location, arguments);
      };
    } catch (e2) { /* ignore */ }
    try {
      originalOpen = window.open.bind(window);
      window.open = function () {
        if (active) return null;
        return originalOpen.apply(window, arguments);
      };
    } catch (e3) { /* ignore */ }
    try {
      originalPushState = history.pushState.bind(history);
      history.pushState = function () {
        if (active) return;
        return originalPushState.apply(history, arguments);
      };
    } catch (e4) { /* ignore */ }
    try {
      originalReplaceState = history.replaceState.bind(history);
      history.replaceState = function () {
        if (active) return;
        return originalReplaceState.apply(history, arguments);
      };
    } catch (e5) { /* ignore */ }
  }

  function uninstallNavGuards() {
    if (!navGuardsInstalled) return;
    navGuardsInstalled = false;
    try {
      if (originalAssign) window.location.assign = originalAssign;
    } catch (e) { /* ignore */ }
    try {
      if (originalReplace) window.location.replace = originalReplace;
    } catch (e2) { /* ignore */ }
    try {
      if (originalOpen) window.open = originalOpen;
    } catch (e3) { /* ignore */ }
    try {
      if (originalPushState) history.pushState = originalPushState;
    } catch (e4) { /* ignore */ }
    try {
      if (originalReplaceState) history.replaceState = originalReplaceState;
    } catch (e5) { /* ignore */ }
    originalAssign = null;
    originalReplace = null;
    originalOpen = null;
    originalPushState = null;
    originalReplaceState = null;
  }

  function cssColorToHex(rgb) {
    var text = String(rgb || '');
    var m = text.match(/rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/i);
    if (!m) return '';
    if (/rgba/i.test(text)) {
      var alpha = text.match(/rgba\(\s*\d+\s*,\s*\d+\s*,\s*\d+\s*,\s*([0-9.]+)\s*\)/i);
      if (alpha && Number(alpha[1]) === 0) return '';
    }
    function part(n) {
      var s = Number(n).toString(16);
      return s.length < 2 ? '0' + s : s;
    }
    return ('#' + part(m[1]) + part(m[2]) + part(m[3])).toUpperCase();
  }

  function ensureToolCursor() {
    if (cursorEl) return cursorEl;
    cursorEl = document.createElement('div');
    cursorEl.id = 'bk-design-cursor';
    cursorEl.style.cssText = 'position:fixed;z-index:100000;pointer-events:none;display:none;align-items:center;gap:6px;transform:translate(10px,14px);';
    document.body.appendChild(cursorEl);
    return cursorEl;
  }

  function syncToolCursorStyle() {
    var node = document.getElementById('bk-design-tool-cursor');
    if (!designTool || !active) {
      if (node && node.parentNode) node.parentNode.removeChild(node);
      if (cursorEl) cursorEl.style.display = 'none';
      return;
    }
    if (!node) {
      node = document.createElement('style');
      node.id = 'bk-design-tool-cursor';
      document.head.appendChild(node);
    }
    node.textContent = 'html.bk-design-mode, html.bk-design-mode *{cursor:none!important;}' +
      'html.bk-design-mode [data-bk-inline-editing]{cursor:text!important;}';
  }

  function designLive() {
    return active || document.documentElement.classList.contains('bk-design-mode');
  }

  function ensureFrame(id, selected) {
    var el = document.getElementById(id);
    if (!el) {
      el = document.createElement('div');
      el.id = id;
      document.documentElement.appendChild(el);
    }
    el.style.cssText =
      'position:fixed;z-index:2147483000;pointer-events:none!important;box-sizing:border-box;display:none;margin:0;padding:0;' +
      'border:' + (selected ? '3px' : '2px') + ' solid #2C2018;' +
      'background:rgba(44,32,24,' + (selected ? '0.16' : '0.12') + ');' +
      'box-shadow:0 0 0 1px #F5EDD8;';
    return el;
  }

  function placeFrame(frame, node) {
    if (!frame) return;
    if (!node || !node.getBoundingClientRect) {
      frame.style.display = 'none';
      return;
    }
    var r = node.getBoundingClientRect();
    if (r.width < 4 || r.height < 4) {
      frame.style.display = 'none';
      return;
    }
    frame.style.display = 'block';
    frame.style.left = Math.round(r.left) + 'px';
    frame.style.top = Math.round(r.top) + 'px';
    frame.style.width = Math.round(r.width) + 'px';
    frame.style.height = Math.round(r.height) + 'px';
    var chip = frame.firstChild;
    if (!chip) {
      chip = document.createElement('span');
      chip.style.cssText = 'position:absolute;left:10px;z-index:1;background:#2C2018;color:#F5EDD8;' +
        'font:600 12px/1.2 "DM Sans",system-ui,sans-serif;padding:6px 9px;border-radius:4px;' +
        'pointer-events:none;white-space:nowrap;';
      frame.appendChild(chip);
    }
    chip.textContent = frame.getAttribute('data-label') || 'Section';
    var chipTop = 10;
    if (r.top < 8) chipTop = Math.min(Math.max(10, 8 - r.top), Math.max(10, r.height - 32));
    chip.style.top = chipTop + 'px';
  }

  function syncFrames() {
    hoverFrame = ensureFrame('bk-design-hover-frame', false);
    selectFrame = ensureFrame('bk-design-select-frame', true);
    placeFrame(hoverFrame, hoverEl);
    placeFrame(selectFrame, document.querySelector('[data-bk-design-selected]'));
  }

  function clearHoverTarget() {
    if (hoverEl) {
      hoverEl.removeAttribute('data-bk-design-hover');
      removeCardRing(hoverEl, 'hover');
    }
    hoverEl = null;
    if (hoverFrame) {
      hoverFrame.style.display = 'none';
      hoverFrame.removeAttribute('data-label');
    }
  }

  function setHoverTarget(node) {
    while (node && node.nodeType !== 1) node = node.parentNode;
    if (node && node.hasAttribute && node.hasAttribute('data-bk-design-selected')) node = null;
    if (hoverEl === node) {
      syncFrames();
      return;
    }
    clearHoverTarget();
    hoverEl = node || null;
    if (!hoverEl) {
      syncFrames();
      return;
    }
    hoverEl.setAttribute('data-bk-design-hover', '1');
    hoverFrame = ensureFrame('bk-design-hover-frame', false);
    hoverFrame.setAttribute('data-label', describeCard(hoverEl).label);
    syncFrames();
  }

  function isFrameNode(n) {
    if (!n || !n.closest) return false;
    return n.id === 'bk-design-hover-frame' || n.id === 'bk-design-select-frame' ||
      !!n.closest('#bk-design-hover-frame, #bk-design-select-frame');
  }

  function cardTargetFrom(t) {
    if (!t || !t.closest) return null;
    if (isFrameNode(t)) return null;
    if (t.closest('.tattoo-sidebar-backdrop') && !t.closest('.tattoo-sidebar-open')) return null;
    var hit = t.closest('.bk-color-band-hit, .bk-hero-image-hit, .luxe-hero-image-hit');
    if (hit && hit.parentNode && hit.parentNode.closest) t = hit.parentNode;
    var side = t.closest('.tattoo-sidebar-panel');
    if (side) return side;
    var keyed = t.closest('[data-bk-surface-key]');
    if (keyed && keyed !== document.body && keyed !== document.documentElement) return keyed;
    var surface = t.closest('[data-bk-color-surface]');
    if (surface) return surface;
    var footer = t.closest('footer');
    if (footer) return footer;
    var nav = t.closest('nav');
    if (nav) return nav;
    return null;
  }

  function cardFromPoint(x, y) {
    var frames = [
      document.getElementById('bk-design-hover-frame'),
      document.getElementById('bk-design-select-frame')
    ];
    var shown = frames.map(function (el) { return el ? el.style.display : ''; });
    frames.forEach(function (el) { if (el) el.style.display = 'none'; });
    var stack = [];
    try { stack = document.elementsFromPoint(x, y) || []; } catch (e) { stack = []; }
    frames.forEach(function (el, i) { if (el) el.style.display = shown[i]; });
    for (var i = 0; i < stack.length; i++) {
      var n = stack[i];
      if (!n || isFrameNode(n)) continue;
      var card = cardTargetFrom(n);
      if (card) return card;
    }
    return null;
  }

  function colorTargetFrom(t) {
    return cardTargetFrom(t);
  }

  function ownedEditNodes(card) {
    var nodes = card.querySelectorAll ? card.querySelectorAll('[data-edit-key]') : [];
    var out = [];
    [].forEach.call(nodes, function (node) {
      var owner = node.closest('[data-bk-surface-key]') || node.closest('[data-bk-color-surface]');
      if (owner && owner !== card && card.contains(owner)) return;
      out.push(node);
    });
    return out;
  }

  // Current text alignment of the section's main heading, so the editor highlights the right option.
  function headingAlign(el) {
    var h = el.querySelector && el.querySelector('h1, h2');
    if (!h) return '';
    var ta = '';
    try { ta = window.getComputedStyle(h).textAlign; } catch (e) { return ''; }
    if (ta === 'center') return 'center';
    if (ta === 'right' || ta === 'end') return 'right';
    return 'left';
  }

  /** The movable page section this card is the root of: its id, visibility, and the page's current order. */
  function pageSectionInfo(el) {
    var sec = el.closest ? el.closest('[data-bk-section]') : null;
    if (!sec) return null;
    // Cards nested inside a section (a product, a team member) don't get the section's controls.
    // The section is this card when it is the labeled root, or — if the root itself isn't a card —
    // the first card inside it.
    if (sec !== el) {
      var rootIsCard = sec.hasAttribute('data-bk-surface-key') || sec.hasAttribute('data-bk-color-surface');
      if (rootIsCard || sec.querySelector('[data-bk-surface-key], [data-bk-color-surface]') !== el) return null;
    }
    return {
      page: 'home',
      id: sec.getAttribute('data-bk-section'),
      label: sec.getAttribute('data-bk-section-label') || '',
      hidden: sec.hasAttribute('data-bk-section-hidden'),
      order: [].map.call(document.querySelectorAll('[data-bk-section]'), function (n) {
        return n.getAttribute('data-bk-section');
      }),
      items: [].map.call(document.querySelectorAll('[data-bk-section]'), function (n) {
        return {
          id: n.getAttribute('data-bk-section'),
          label: n.getAttribute('data-bk-section-label') || '',
          hidden: n.hasAttribute('data-bk-section-hidden')
        };
      })
    };
  }

  /** Live reorder / hide from the editor; the saved version is rendered by renderPageSections. */
  function applyPageSections(payload) {
    var els = [].slice.call(document.querySelectorAll('[data-bk-section]'));
    if (!els.length) return;
    var parent = els[0].parentNode;
    var anchor = els[els.length - 1].nextSibling;
    var byId = {};
    els.forEach(function (n) { byId[n.getAttribute('data-bk-section')] = n; });
    var ordered = [];
    (payload.order || []).forEach(function (id) {
      if (!byId[id]) return;
      ordered.push(byId[id]);
      delete byId[id];
    });
    els.forEach(function (n) { if (byId[n.getAttribute('data-bk-section')]) ordered.push(n); });
    ordered.forEach(function (n) { parent.insertBefore(n, anchor); });
    var hidden = payload.hidden || [];
    ordered.forEach(function (n) {
      if (hidden.indexOf(n.getAttribute('data-bk-section')) !== -1) n.setAttribute('data-bk-section-hidden', '1');
      else n.removeAttribute('data-bk-section-hidden');
    });
  }

  function cacheBustLogoUrl(url) {
    var logo = String(url || '');
    if (!logo) return '';
    return logo + (logo.indexOf('?') >= 0 ? '&' : '?') + 'bk=' + Date.now();
  }

  /** Header shows the name, the logo, or both. */
  function applyHeaderBrand(payload) {
    var mode = payload.mode === 'logo' || payload.mode === 'both' ? payload.mode : 'name';
    var logo = String(payload.logoUrl || '');
    var h = Math.min(parseInt(payload.height, 10), 64);
    var src = payload.bust ? cacheBustLogoUrl(logo) : logo;
    var sized = h >= 24 && h <= 64;
    var scale = sized ? String(Math.round(h / 40 * 100) / 100) : '';
    // The Classic phone header bar sizes itself from this too, so it lives on the page wrapper as well.
    var holders = [].slice.call(document.querySelectorAll('[data-bk-nav-brand], .classic-home-page'));
    holders.forEach(function (holder) {
      if (sized) {
        holder.style.setProperty('--bk-logo-h', h + 'px');
        holder.style.setProperty('--bk-brand-scale', scale);
      } else {
        holder.style.removeProperty('--bk-logo-h');
        holder.style.removeProperty('--bk-brand-scale');
      }
    });
    document.querySelectorAll('[data-bk-nav-brand]').forEach(function (el) {
      el.setAttribute('data-mode', mode);
      var img = el.querySelector('.bk-nav-logo');
      if (!logo) {
        el.removeAttribute('data-has-logo');
        if (img) img.parentNode.removeChild(img);
        return;
      }
      el.setAttribute('data-has-logo', '1');
      if (!img) {
        img = document.createElement('img');
        img.className = 'bk-nav-logo';
        img.alt = '';
        el.insertBefore(img, el.firstChild);
      }
      img.src = src;
    });
  }

  function describeCard(el) {
    var key = keyOnColorTarget(el);
    var surface = (el.getAttribute && el.getAttribute('data-bk-color-surface')) || '';
    var label = 'Section';
    var labeled = el.closest ? el.closest('[data-bk-section-label]') : null;
    if (labeled) label = labeled.getAttribute('data-bk-section-label') || label;
    if (el.classList && el.classList.contains('booking-card') || /bookingCard$/.test(key) || key === 'charter.stickyBook') label = 'Booking form';
    else if (el.classList && el.classList.contains('booking-page-band') || /bookingPage$/.test(key)) label = 'Booking page';
    else if ((el.matches && el.matches('nav')) || (el.classList && el.classList.contains('tattoo-nav')) || /\.nav$/.test(key)) label = 'Header';
    else if ((el.tagName && el.tagName === 'FOOTER') || /\.footer$/.test(key) || key === 'luxe.legal') label = 'Footer';
    else if (/\.hero$/.test(key) || surface === 'hero') label = 'Hero';
    else if (/\.svcCard\./.test(key)) label = 'Service';
    else if (/\.services$/.test(key) || el.id === 'services') label = 'Services';
    else if (/Product\./.test(key) || (el.hasAttribute && el.hasAttribute('data-product-id'))) label = 'Product';
    else if (/shopPage$/.test(key)) label = 'Shop page';
    else if (/\.shop$/.test(key)) label = 'Shop';
    else if (/galleryPage$/.test(key) || surface === 'gallery') label = 'Gallery';
    else if (/\.about$/.test(key)) label = 'About';
    else if (/\.promo$/.test(key)) label = 'Promo';
    // Meet the team borrows the featured colors on some templates; it is still the team section.
    else if ((el.getAttribute && el.getAttribute('data-bk-section') === 'team') ||
      (el.classList && el.classList.contains('bk-team-roster-section'))) label = 'Team';
    else if (/\.featured$/.test(key) || surface === 'featured') label = 'Featured';
    else if (/team/i.test(key)) label = 'Team';
    else if (surface === 'sidebar' || (el.classList && el.classList.contains('tattoo-sidebar-panel'))) label = 'Sidebar';
    else if (surface === 'about') label = 'Contact';
    else if (surface === 'page') label = 'Page';
    var texts = [];
    var photos = [];
    ownedEditNodes(el).forEach(function (node) {
      var editKey = node.getAttribute('data-edit-key');
      if (!editKey || isUnsupportedTextKey(editKey)) return;
      if (isPhotoKey(editKey)) {
        // Slots the current layout hides (e.g. the 4th tile in "Three across") aren't editable here.
        if (!node.getClientRects().length) return;
        if (photos.length < 5) photos.push({ key: editKey });
        return;
      }
      if (!isInlineTextKey(editKey) || texts.length >= 10) return;
      texts.push({ key: editKey, value: textOf(node) });
    });
    var buttons = [];
    [].forEach.call(el.querySelectorAll ? el.querySelectorAll('[data-cta-key]') : [], function (node) {
      // Buttons inside a smaller box still belong here, unless that box is its own page section.
      var ownerSection = node.closest('[data-bk-section]');
      if (ownerSection && ownerSection !== el && el.contains(ownerSection)) return;
      // A button the current layout or screen size hides (e.g. Stonecut's header Book on a phone) isn't listed.
      if (!node.getClientRects().length) return;
      if (buttons.length >= 6) return;
      buttons.push({
        key: node.getAttribute('data-cta-key'),
        label: textOf(node) || 'Button'
      });
    });
    var hex = '';
    try { hex = cssColorToHex(window.getComputedStyle(el).backgroundColor); } catch (e) { hex = ''; }
    return {
      label: label,
      // Built-in photo (e.g. Studio 12 Philosophy): Layout flips or hides it instead of adding one.
      ownPhoto: !!(el.querySelector && el.querySelector('[data-bk-own-media]')),
      ownPhotoSide: (el.getAttribute && el.getAttribute('data-own-photo-side')) || 'left',
      theme: document.documentElement.getAttribute('data-bk-theme') || '',
      align: headingAlign(el),
      section: pageSectionInfo(el),
      surface: surface,
      surfaceKey: key,
      texts: texts,
      photos: photos,
      buttons: buttons,
      hex: hex
    };
  }

  /** Which service was clicked: a service card's own key, or the service row under the pointer. */
  function serviceIdFor(card, target) {
    var cardKey = /\.svcCard\.(.+)$/.exec(keyOnColorTarget(card) || '');
    if (cardKey) return cardKey[1];
    var row = target && target.closest ? target.closest('[data-edit-key^="svc:"]') : null;
    if (!row || !card.contains(row)) row = card.matches && card.matches('[data-edit-key^="svc:"]') ? card : null;
    var rowKey = row ? /^svc:(.+):edit$/.exec(row.getAttribute('data-edit-key') || '') : null;
    return rowKey ? rowKey[1] : '';
  }

  /**
   * Shows a service edit from the editor's side panel on its card without a reload. Templates lay
   * services out differently, so this swaps the old text for the new wherever it appears in the card.
   */
  function applyServicePatch(payload) {
    var id = String(payload.id || '').replace(/"/g, '');
    var before = payload.before || {};
    var after = payload.after || {};
    if (!id) return;
    var swaps = [];
    ['name', 'description'].forEach(function (field) {
      var from = String(before[field] || '').trim();
      var to = String(after[field] || '').trim();
      if (from && from !== to) swaps.push({ exact: from, to: to });
    });
    ['price', 'durationMinutes'].forEach(function (field) {
      var from = Number(before[field]) || 0;
      var to = Number(after[field]) || 0;
      if (from > 0 && to > 0 && from !== to) swaps.push({ number: String(from), to: String(to) });
    });
    if (!swaps.length) return;
    [].forEach.call(document.querySelectorAll('[data-edit-key="svc:' + id + ':edit"]'), function (card) {
      var walker = document.createTreeWalker(card, NodeFilter.SHOW_TEXT);
      var node;
      while ((node = walker.nextNode())) {
        var text = node.nodeValue;
        swaps.forEach(function (swap) {
          if (swap.exact) {
            if (text.trim() === swap.exact) text = text.replace(swap.exact, swap.to);
          } else {
            // A whole number only ("45", not the 45 inside "145" or "4.50").
            text = text.replace(new RegExp('(^|[^0-9.])' + swap.number + '(?![0-9]|\\.[0-9])'), '$1' + swap.to);
          }
        });
        if (text !== node.nodeValue) node.nodeValue = text;
      }
    });
    syncFrames();
  }

  /** Which shop product was clicked: the product card itself, or the one under the pointer. */
  function productIdFor(card, target) {
    var el = card.hasAttribute && card.hasAttribute('data-product-id') ? card : null;
    if (!el && target && target.closest) {
      var hit = target.closest('[data-product-id]');
      if (hit && card.contains(hit)) el = hit;
    }
    return el ? (el.getAttribute('data-product-id') || '') : '';
  }

  /** Swaps a product card's text (name, category, prices) after an edit in the side panel. */
  function applyProductPatch(payload) {
    var id = String(payload.id || '').replace(/"/g, '');
    var swaps = (payload.swaps || []).filter(function (swap) { return swap.from && swap.from !== swap.to; });
    if (!id || !swaps.length) return;
    [].forEach.call(document.querySelectorAll('[data-product-id="' + id + '"]'), function (card) {
      var walker = document.createTreeWalker(card, NodeFilter.SHOW_TEXT);
      var node;
      while ((node = walker.nextNode())) {
        var text = node.nodeValue;
        for (var i = 0; i < swaps.length; i++) {
          if (text.trim() === swaps[i].from) {
            node.nodeValue = text.replace(swaps[i].from, swaps[i].to);
            break;
          }
        }
      }
    });
    syncFrames();
  }

  function selectCard(card, target) {
    if (!card) return;
    commitInlineEdit();
    clearSelection();
    clearHoverTarget();
    card.setAttribute('data-bk-design-selected', '1');
    var info = describeCard(card);
    info.serviceId = serviceIdFor(card, target);
    info.productId = productIdFor(card, target);
    selectFrame = ensureFrame('bk-design-select-frame', true);
    selectFrame.setAttribute('data-label', info.label);
    syncFrames();
    post('section-open', info);
  }

  function keyOnColorTarget(el) {
    if (!el) return '';
    if (el.hasAttribute && el.hasAttribute('data-bk-surface-key')) {
      return (el.getAttribute('data-bk-surface-key') || '').trim();
    }
    var surface = el.getAttribute ? (el.getAttribute('data-bk-color-surface') || '') : '';
    if (surface === 'card') return '';
    var host = el.closest ? el.closest('[data-bk-surface-key]') : null;
    return host ? (host.getAttribute('data-bk-surface-key') || '').trim() : '';
  }

  function setDesignTool(tool) {
    designTool = tool === 'text' || tool === 'background' ? tool : null;
    lastSample = '';
    document.documentElement.classList.toggle('bk-tool-text', designTool === 'text');
    document.documentElement.classList.toggle('bk-tool-background', designTool === 'background');
    clearHoverTarget();
    syncToolCursorStyle();
  }

  function onToolPointerMove(ev) {
    if (!designLive()) return;
    if (!editingEl) setHoverTarget(cardFromPoint(ev.clientX, ev.clientY));
    if (!designTool) {
      if (cursorEl) cursorEl.style.display = 'none';
      return;
    }
    var el = ensureToolCursor();
    el.style.display = 'flex';
    el.style.left = ev.clientX + 'px';
    el.style.top = ev.clientY + 'px';
    if (designTool === 'text') {
      el.textContent = 'T';
      el.style.font = '650 22px/1 Georgia, "Times New Roman", serif';
      el.style.color = '#2c2018';
      el.style.textShadow = '0 1px 0 #fff';
      return;
    }
    var node = cardTargetFrom(ev.target);
    var hex = '';
    if (node) hex = cssColorToHex(window.getComputedStyle(node).backgroundColor);
    el.textContent = '';
    el.style.font = '';
    el.style.textShadow = '';
    var drop = document.createElement('span');
    drop.style.cssText = 'width:16px;height:16px;border-radius:50% 50% 50% 0;transform:rotate(-45deg);border:2px solid #2c2018;box-shadow:0 0 0 1px #fff;background:' + (hex || '#fff') + ';';
    var label = document.createElement('span');
    label.textContent = hex || '';
    label.style.cssText = 'font:11px/1.2 ui-monospace, monospace;color:#2c2018;background:rgba(255,255,255,.92);border-radius:4px;padding:1px 4px;';
    el.appendChild(drop);
    el.appendChild(label);
    if (hex !== lastSample) {
      lastSample = hex;
      post('color-sample', { hex: hex });
    }
  }

  function onPointerDown(ev) {
    if (!designLive()) return;
    var t = ev.target;
    while (t && t.nodeType !== 1) t = t.parentNode;
    if (!t || !t.closest) return;

    if (editingEl && (t === editingEl || editingEl.contains(t))) {
      return;
    }

    var abandoned = emptyTboxBeingEdited();
    if (abandoned && !abandoned.contains(t) && !t.closest('.bk-tbox-spot')) {
      var emptyId = abandoned.getAttribute('data-bk-tbox');
      commitInlineEdit();
      post('tbox-action', { id: emptyId, action: 'delete-empty' });
    }

    // Text box spots and its Move / Align / Delete bar act on click; pressing them must not select the section.
    if (t.closest('.bk-tbox-spot, .bk-tbox-tools')) {
      ev.preventDefault();
      ev.stopPropagation();
      return;
    }

    if (t.closest('.tattoo-nav-menu')) {
      stopNavEvent(ev);
      var sidebar = document.getElementById('tattoo-sidebar') || document.querySelector('.tattoo-sidebar');
      var open = !(sidebar && sidebar.classList.contains('tattoo-sidebar-open'));
      if (sidebar) sidebar.classList.toggle('tattoo-sidebar-open', open);
      [].forEach.call(document.querySelectorAll('.tattoo-nav-menu'), function (btn) {
        btn.setAttribute('aria-expanded', open ? 'true' : 'false');
      });
      return;
    }
    if (t.closest('.tattoo-sidebar-close') || (t.closest('.tattoo-sidebar-backdrop') && t.closest('.tattoo-sidebar-open'))) {
      stopNavEvent(ev);
      var drawer = document.getElementById('tattoo-sidebar') || document.querySelector('.tattoo-sidebar');
      if (drawer) drawer.classList.remove('tattoo-sidebar-open');
      [].forEach.call(document.querySelectorAll('.tattoo-nav-menu'), function (btn) {
        btn.setAttribute('aria-expanded', 'false');
      });
      return;
    }

    var card = cardFromPoint(ev.clientX, ev.clientY) || cardTargetFrom(t);
    if (card) {
      stopNavEvent(ev);
      selectCard(card, t);
      // Clicking a piece of text also starts typing in it, right on the page.
      var text = editableTextFrom(t, card);
      if (text) startInlineEdit(text);
      return;
    }

    stopNavEvent(ev);
  }

  /** The editable text under the pointer, if it belongs to this card. Photos and unsupported fields don't count. */
  function editableTextFrom(t, card) {
    var keyed = resolveEditTarget(t);
    if (!keyed || !card.contains(keyed)) return null;
    if (keyed.getAttribute('data-bk-design-editable') !== '1') return null;
    return isInlineTextKey(keyed.getAttribute('data-edit-key')) ? keyed : null;
  }

  function onDblClick(ev) {
    if (!active) return;
    var t = ev.target;
    while (t && t.nodeType !== 1) t = t.parentNode;
    if (!t || !t.closest) return;
    var keyed = t.closest('[data-edit-key]');
    if (!keyed) {
      // Double-click on open space in a section: a new text box at the closest spot.
      var section = t.closest('[data-bk-section]');
      if (!section || t.closest('button, a, img, input, .bk-tbox')) return;
      ev.preventDefault();
      var T = window.__bkTbox;
      if (!T) return;
      var items = T.items(T.container(section));
      var index = 0;
      while (index < items.length) {
        var r = items[index].getBoundingClientRect();
        if (ev.clientY < r.top + r.height / 2) break;
        index++;
      }
      clearTboxSpots();
      var above = items[index - 1];
      var anchorItem = above || items[0];
      post('tbox-place', {
        section: section.getAttribute('data-bk-section'),
        anchor: anchorItem ? T.key(anchorItem) : '',
        pos: above ? 'after' : 'before',
        index: index,
        moving: null
      });
      return;
    }
    var key = keyed.getAttribute('data-edit-key');
    if (!isPhotoKey(key)) return;
    ev.preventDefault();
    ev.stopPropagation();
    selectPhoto(keyed, key);
    post('photo-upload', { key: key });
  }

  function onKeyDown(ev) {
    if (!active) return;
    if (ev.key === 'Escape') {
      ev.preventDefault();
      if (document.querySelector('.bk-tbox-spot')) {
        clearTboxSpots();
        post('tbox-mode', { on: false });
        return;
      }
      if (editingEl) {
        editingEl.blur();
      } else {
        clearSelection();
        post('field-select', null);
      }
      return;
    }
    if (!editingEl) return;
    // Live inspector sync while typing
    if (ev.key.length === 1 || ev.key === 'Backspace' || ev.key === 'Delete' || ev.key === 'Enter') {
      setTimeout(function () {
        if (!editingEl) return;
        post('field-input', {
          key: editingEl.getAttribute('data-edit-key'),
          value: textOf(editingEl),
          kind: 'text'
        });
      }, 0);
    }
  }

  function onInput() {
    if (!active || !editingEl) return;
    post('field-input', {
      key: editingEl.getAttribute('data-edit-key'),
      value: textOf(editingEl),
      kind: 'text'
    });
  }

  function onFocusOut(ev) {
    if (!active || !editingEl) return;
    if (ev.target === editingEl) commitInlineEdit();
  }

  function enable() {
    setBrowse(false);
    if (active) return;
    active = true;
    document.documentElement.classList.add('bk-design-mode');
    installStyle();
    // installStyle only stamps the first time; stamp again so text is editable as soon as Edit turns on.
    stampEditableMarks();
    observeEditableMarks();
    installNavGuards();
    installCardClicks();
    document.addEventListener('submit', onSubmitCapture, true);
    document.addEventListener('dblclick', onDblClick, true);
    document.addEventListener('dragover', onTboxDragOver, true);
    document.addEventListener('drop', onTboxDrop, true);
    addTboxTools();
    document.addEventListener('keydown', onKeyDown, true);
    document.addEventListener('input', onInput, true);
    document.addEventListener('focusout', onFocusOut, true);
    post('ready', { href: location.href, cardClicks: true });
  }

  function disable() {
    if (editingEl) commitInlineEdit();
    // Edit off: no selected-section outline or label left on the page.
    clearSelection();
    clearHoverTarget();
    if (active) {
      active = false;
      document.removeEventListener('pointerdown', onPointerDown, true);
      cardClicksInstalled = false;
      document.removeEventListener('click', onClickCapture, true);
      document.removeEventListener('submit', onSubmitCapture, true);
      document.removeEventListener('dblclick', onDblClick, true);
      document.removeEventListener('dragover', onTboxDragOver, true);
      document.removeEventListener('drop', onTboxDrop, true);
      clearTboxSpots();
      leaveTboxes();
      document.removeEventListener('keydown', onKeyDown, true);
      document.removeEventListener('input', onInput, true);
      document.removeEventListener('focusout', onFocusOut, true);
      stopObservingEditableMarks();
      uninstallNavGuards();
      uninstallStyle();
    }
    setBrowse(true);
    post('disabled', { href: location.href });
  }

  function paintRoleKeys(payload) {
    var surfaces = payload.surfaces || [];
    var hex = payload.hex || '';
    if (!surfaces.length || hex.charAt(0) !== '#') return;
    var want = {};
    surfaces.forEach(function (s) { want[s] = 1; });
    var keys = [];
    [].forEach.call(document.querySelectorAll('[data-bk-surface-key]'), function (el) {
      var sid = el.getAttribute('data-bk-color-surface') || '';
      if (!want[sid]) return;
      var key = (el.getAttribute('data-bk-surface-key') || '').trim();
      if (!key) return;
      keys.push(key);
      try { el.style.setProperty('background', hex, 'important'); }
      catch (e) { el.style.background = hex; }
    });
    post('role-keys', { keys: keys, hex: hex });
  }

  function applyColorPatch(patch) {
    if (typeof window.__bkApplyPreviewColorPatch === 'function') {
      window.__bkApplyPreviewColorPatch(patch, { full: true });
    }
  }

  function applyAnnouncement(text, enabled) {
    var existing = document.getElementById('bk-site-announcement');
    if (!enabled || !text) {
      if (existing && existing.parentNode) existing.parentNode.removeChild(existing);
      return;
    }
    if (!existing) {
      existing = document.createElement('div');
      existing.id = 'bk-site-announcement';
      existing.setAttribute('role', 'status');
      existing.style.cssText =
        'position:sticky;top:0;z-index:9999;width:100%;padding:10px 16px;text-align:center;' +
        'font:500 13px/1.4 DM Sans,system-ui,sans-serif;background:#2C2018;color:#F5EDD8;';
      document.body.insertBefore(existing, document.body.firstChild);
    }
    existing.textContent = text;
  }

  function applySeo(title, description) {
    if (title) document.title = title;
    var meta = document.querySelector('meta[name="description"]');
    if (description) {
      if (!meta) {
        meta = document.createElement('meta');
        meta.setAttribute('name', 'description');
        document.head.appendChild(meta);
      }
      meta.setAttribute('content', description);
    }
  }

  function applyTextPatch(key, value) {
    if (!key) return;
    var nodes = document.querySelectorAll('[data-edit-key="' + key.replace(/"/g, '') + '"]');
    var text = value == null ? '' : String(value);
    [].forEach.call(nodes, function (el) {
      if (el === editingEl) return;
      // Multi-line values (street + suite) keep their line breaks.
      if (text.indexOf('\n') !== -1) el.innerText = text;
      else el.textContent = text;
    });
    // A headline that got its own wording stops following the website name.
    if (/^wc\.[a-z0-9]+\.heroTitle$/.test(key)) {
      [].forEach.call(nodes, function (el) {
        if (text.trim()) el.removeAttribute('data-bk-follows-name');
        else el.setAttribute('data-bk-follows-name', '1');
      });
    }
    // Placement aliases for site display name, and headlines that still show the name
    if (key === 'wc.site.displayName' || key === 'displayName') {
      [].forEach.call(document.querySelectorAll('[data-edit-key^="displayName"], [data-bk-follows-name]'), function (el) {
        if (el === editingEl) return;
        el.textContent = text;
      });
    }
  }

  function preserveDesignQuery(url) {
    var current = new URL(location.href);
    ['bk_design', 'bk_web_theme', 'bk_vis'].forEach(function (key) {
      var value = current.searchParams.get(key);
      if (value) url.searchParams.set(key, value);
    });
    if (!url.searchParams.get('bk_design')) url.searchParams.set('bk_design', '1');
  }

  function navigate(path) {
    try {
      var url = new URL(path, location.origin);
      if (url.origin !== location.origin) return;
      preserveDesignQuery(url);
      var next = url.pathname + url.search + url.hash;
      if (originalAssign) originalAssign(next);
      else window.location.href = next;
    } catch (e) { /* ignore */ }
  }

  function onBrowseClick(ev) {
    if (!browsing || active) return;
    if (ev.metaKey || ev.ctrlKey || ev.shiftKey || ev.altKey || ev.button !== 0) return;
    var a = ev.target && ev.target.closest ? ev.target.closest('a[href]') : null;
    if (!a) return;
    if (a.target && a.target !== '_self') return;
    var href = a.getAttribute('href') || '';
    if (!href || href.charAt(0) === '#' || href.indexOf('mailto:') === 0 || href.indexOf('tel:') === 0) return;
    var url;
    try { url = new URL(href, location.href); } catch (e) { return; }
    if (url.origin !== location.origin) return;
    if (url.pathname === location.pathname && url.search === location.search) return;
    ev.preventDefault();
    ev.stopPropagation();
    navigate(url.pathname + url.search + url.hash);
  }

  function setBrowse(on) {
    var inDesign = /(?:^|[?&])bk_design=1(?:&|$)/.test(location.search || '');
    browsing = !!(on && inDesign && !active);
    document.removeEventListener('click', onBrowseClick, true);
    if (browsing) document.addEventListener('click', onBrowseClick, true);
  }

  function helloOrigins() {
    var origins = {};
    ALLOWED_PARENT_ORIGINS.forEach(function (o) { origins[o] = 1; });
    try {
      if (document.referrer) origins[new URL(document.referrer).origin] = 1;
    } catch (e) { /* ignore */ }
    return Object.keys(origins);
  }

  window.addEventListener('message', function (ev) {
    if (!isAllowedOrigin(ev.origin)) return;
    var data = ev.data;
    if (!data || data.source !== 'bk-design-shell') return;
    parentOrigin = ev.origin;
    flushPendingSection();
    handleShellMessage(data);
  });

  /** One message from the editor: the web Design shell (postMessage) or the iPhone app (__bkNativeDesign). */
  function handleShellMessage(data) {
    switch (data.type) {
      case 'ping':
        post('pong', { href: location.href, cardClicks: true });
        break;
      case 'enable':
        enable();
        syncToolCursorStyle();
        break;
      case 'disable':
        disable();
        syncToolCursorStyle();
        break;
      case 'tool':
        setDesignTool((data.payload && data.payload.tool) || '');
        break;
      case 'clear-selection':
        clearSelection();
        clearHoverTarget();
        break;
      case 'color-patch':
        applyColorPatch(data.payload || {});
        break;
      case 'layouts':
        if (window.__bkApplySectionLayouts) {
          window.__bkApplySectionLayouts({ webSectionLayouts: data.payload || {} });
        }
        syncFrames();
        // A layout can show or hide photo slots, so refresh the open section's fields.
        var selectedCard = document.querySelector('[data-bk-design-selected]');
        if (selectedCard) post('section-refresh', describeCard(selectedCard));
        addTboxTools();
        break;
      case 'page-sections':
        applyPageSections(data.payload || {});
        syncFrames();
        var movedCard = document.querySelector('[data-bk-design-selected]');
        if (movedCard) {
          if (movedCard.scrollIntoView) movedCard.scrollIntoView({ block: 'nearest' });
          syncFrames();
          post('section-refresh', describeCard(movedCard));
        }
        break;
      case 'tbox-spots':
        if (data.payload && data.payload.on) showTboxSpots(data.payload.moving);
        else clearTboxSpots();
        break;
      case 'tbox-focus': {
        var newBox = document.querySelector('[data-bk-tbox="' + String((data.payload || {}).id || '').replace(/"/g, '') + '"]');
        if (newBox) {
          newBox.scrollIntoView({ block: 'center' });
          // Ready to type straight away.
          var field = newBox.querySelector('[data-edit-key]');
          if (field) startInlineEdit(field);
        }
        break;
      }
      case 'blocks':
        // Added sections changed in the editor: the site redraws them, then the order is re-applied.
        if (typeof window.__bkPreviewBlocks === 'function' && window.__bkPreviewBlocks(data.payload || {})) {
          stampEditableMarks();
          syncFrames();
        }
        break;
      case 'surface-gradients':
        if (typeof window.__bkPreviewSurfaceGradients === 'function') window.__bkPreviewSurfaceGradients((data.payload || {}).webSurfaceGradients || {});
        break;
      case 'button-styles':
        if (typeof window.__bkPreviewButtonStyles === 'function') window.__bkPreviewButtonStyles((data.payload || {}).webButtonStyles || {});
        break;
      case 'section-photos':
        if (typeof window.__bkPreviewSectionPhotos === 'function') {
          window.__bkPreviewSectionPhotos((data.payload || {}).webSectionPhotos || {});
          stampEditableMarks();
          syncFrames();
        }
        break;
      case 'select-section':
        // A section was just added in the editor: bring it into view and open it.
        var addedId = String((data.payload || {}).id || '').replace(/"/g, '');
        var added = addedId && document.querySelector('[data-bk-section="' + addedId + '"]');
        if (added) {
          if (added.scrollIntoView) added.scrollIntoView({ block: 'center' });
          selectCard(added, added);
        }
        break;
      case 'header-cart':
        document.documentElement.classList.toggle('bk-cart-off', (data.payload || {}).show === false);
        syncFrames();
        break;
      case 'header-brand':
        applyHeaderBrand(data.payload || {});
        syncFrames();
        break;
      case 'paint-role':
        paintRoleKeys(data.payload || {});
        break;
      case 'announcement':
        applyAnnouncement((data.payload || {}).text || '', !!(data.payload || {}).enabled);
        break;
      case 'seo':
        applySeo((data.payload || {}).title || '', (data.payload || {}).description || '');
        break;
      case 'footer':
        // Footer blocks switched on or off in the editor: the site re-renders just the footer.
        if (typeof window.__bkPreviewFooter === 'function' && window.__bkPreviewFooter(data.payload || {})) {
          var newFooter = document.querySelector('footer.bk-footer, footer[data-bk-surface-key$=".footer"], footer[data-bk-surface-key="luxe.legal"]');
          stampEditableMarks();
          // The old footer element is gone; keep the new one selected if the footer was.
          if (newFooter && (data.payload || {}).keepSelected) {
            clearSelection();
            newFooter.setAttribute('data-bk-design-selected', '1');
            selectFrame = ensureFrame('bk-design-select-frame', true);
            selectFrame.setAttribute('data-label', 'Footer');
          }
          syncFrames();
        }
        break;
      case 'measure-text':
        // The editor asks for a text's rendered size after it changes or resets it.
        var measured = document.querySelector('[data-edit-key="' + String((data.payload || {}).key || '').replace(/"/g, '') + '"]');
        if (measured) {
          post('text-size', {
            key: measured.getAttribute('data-edit-key'),
            fontSize: Math.round(parseFloat(window.getComputedStyle(measured).fontSize)) || 0,
            color: textColorOf(measured)
          });
        }
        break;
      case 'product-patch':
        applyProductPatch(data.payload || {});
        break;
      case 'service-patch':
        applyServicePatch(data.payload || {});
        break;
      case 'text-patch':
        applyTextPatch((data.payload || {}).key, (data.payload || {}).value);
        break;
      case 'navigate':
        navigate((data.payload || {}).path || '/');
        break;
      case 'reload':
        location.reload();
        break;
      default:
        break;
    }
  }

  // The iPhone builder's preview (WKWebView, no parent frame) sends the same live changes directly,
  // e.g. __bkNativeDesign('header-brand', { mode: 'both', logoUrl: '...', height: 48 }). Only defined there.
  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.bkPreviewEdit) {
    window.__bkNativeDesign = function (type, payload) {
      try {
        if (type === 'native-sections') {
          nativeTboxMode(!!(payload && payload.enabled));
          nativeSetSections(!!(payload && payload.enabled));
        } else if (type === 'native-tbox-spots') nativeTboxSpots(payload || {});
        else if (type === 'native-tbox-blocks') nativeTboxBlocks(payload || {});
        else if (type === 'native-clear-section') nativeClearSection(false);
        else if (type === 'native-describe-section') nativeDescribeSelected();
        else if (type === 'native-list-sections') nativeSectionList();
        else if (type === 'native-select-section') nativeSelectSection(payload || {});
        else handleShellMessage({ type: String(type || ''), payload: payload || {} });
      } catch (e) { /* ignore */ }
    };
  }

  /* iPhone builder: text boxes. The app's quick edit does the typing; this places and redraws them. */
  var nativeTboxStyle = null;
  var nativeTboxTouch = null;

  /** While Edit is on, empty boxes stay visible and tappable. */
  function nativeTboxMode(on) {
    if (!on) {
      clearTboxSpots();
      if (nativeTboxStyle && nativeTboxStyle.parentNode) nativeTboxStyle.parentNode.removeChild(nativeTboxStyle);
      nativeTboxStyle = null;
      return;
    }
    if (nativeTboxStyle) return;
    nativeTboxStyle = document.createElement('style');
    nativeTboxStyle.textContent =
      '.bk-tbox,.bk-tbox *,.bk-tbox-spot{pointer-events:auto!important;}' +
      '.bk-tbox{display:block!important;outline:1px dashed rgba(0,122,255,.55);outline-offset:4px;}' +
      // WebKit can't put the cursor in an empty field that has generated text, so the hint goes while typing.
      '.bk-tbox [data-edit-key]{display:block;min-height:1.7em;-webkit-user-select:text!important;user-select:text!important;}' +
      '.bk-tbox [data-edit-key]:not([contenteditable="true"]):empty::before{content:"Tap to type";opacity:.45;}' +
      '.bk-tbox-spot{grid-column:1/-1;flex:0 0 auto;width:100%;box-sizing:border-box;margin:6px 0;padding:12px;text-align:center;' +
      'border:2px dashed #007aff;border-radius:8px;color:#007aff;background:rgba(0,122,255,.08);font:600 13px/1 system-ui,sans-serif;' +
      'letter-spacing:0;text-transform:none;position:relative;z-index:30;}';
    document.head.appendChild(nativeTboxStyle);
  }

  /** Shows the spots, or takes them away if they're already up. `moving` is the box being moved. */
  function nativeTboxSpots(payload) {
    var shown = !!document.querySelector('.bk-tbox-spot');
    if (payload.off || (shown && !payload.moving)) { clearTboxSpots(); return; }
    nativeTboxMode(true);
    showTboxSpots(payload.moving || null);
    // The top banner takes no text boxes: bring the first spot into view if none is on screen.
    var spots = [].slice.call(document.querySelectorAll('.bk-tbox-spot'));
    var onScreen = spots.some(function (n) {
      var r = n.getBoundingClientRect();
      // The app's tools cover the bottom of the preview, so a spot down there doesn't count as seen.
      return r.bottom > 0 && r.top < window.innerHeight * 0.6;
    });
    if (spots.length && !onScreen) spots[0].scrollIntoView({ block: 'center' });
  }

  /** Redraws the boxes after the app saves a change, keeping words typed since the page loaded. */
  function nativeTboxBlocks(payload) {
    var tenant = window.__bkBlocksTenant;
    if (!tenant || !window.__bkPreviewBlocks) return;
    var copy = Object.assign({}, tenant.webCopyOverrides || {}, payload.webCopyOverrides || {});
    [].forEach.call(document.querySelectorAll('[data-bk-tbox]'), function (box) {
      var field = box.querySelector('[data-edit-key]');
      if (field) copy[field.getAttribute('data-edit-key')] = String(field.innerText || '').replace(/\u200b/g, '').trim();
    });
    clearTboxSpots();
    window.__bkPreviewBlocks({ webBlocks: payload.webBlocks || {}, webCopyOverrides: copy, page: 'home' });
    // A box was just placed: put away the other "add" slots too, so the next tap on Add shows both again.
    if (payload.focusId && document.querySelector('[data-bk-empty-slot]') && window.__bkQuickEditShowEmptyTextSlots) {
      window.__bkQuickEditShowEmptyTextSlots();
    }
    var fresh = payload.focusId && document.querySelector('[data-bk-tbox="' + String(payload.focusId).replace(/"/g, '') + '"]');
    if (fresh) fresh.scrollIntoView({ block: 'center' });
  }

  // On `window`, so a tap on a spot is handled before the app's own quick-edit handlers see it.
  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.bkPreviewEdit) {
    var tboxSpotFor = function (ev) {
      return ev.target && ev.target.closest ? ev.target.closest('.bk-tbox-spot') : null;
    };
    window.addEventListener('touchstart', function (ev) {
      nativeTboxTouch = tboxSpotFor(ev) && ev.touches[0] ? { x: ev.touches[0].clientX, y: ev.touches[0].clientY } : null;
      if (nativeTboxTouch) ev.stopImmediatePropagation();
    }, { capture: true, passive: true });
    window.addEventListener('touchend', function (ev) {
      var spot = tboxSpotFor(ev);
      var start = nativeTboxTouch;
      nativeTboxTouch = null;
      if (!spot || !start) return;
      var t = ev.changedTouches && ev.changedTouches[0];
      // A scroll that began on a spot isn't a tap.
      if (!t || Math.abs(t.clientX - start.x) > 10 || Math.abs(t.clientY - start.y) > 10) return;
      ev.preventDefault();
      ev.stopImmediatePropagation();
      placeTboxAt(spot);
    }, { capture: true, passive: false });
    // Section selection listens for pointer events; a tap on a spot isn't a tap on its section.
    ['pointerdown', 'pointerup'].forEach(function (type) {
      window.addEventListener(type, function (ev) { if (tboxSpotFor(ev)) ev.stopImmediatePropagation(); }, true);
    });
    window.addEventListener('click', function (ev) {
      var spot = tboxSpotFor(ev);
      if (!spot) return;
      ev.preventDefault();
      ev.stopImmediatePropagation();
      placeTboxAt(spot);
    }, true);
  }

  /*
   * iPhone builder: while Edit is on, tapping a page section (not its text, photos or buttons, which the
   * app's own quick edit handles) selects it and tells the app which section it is, with the same
   * details the web editor's section panel gets. The app then shows that section's tools.
   */
  var nativeSectionsOn = false;
  var nativeScrollBound = false;

  function nativePost(message) {
    try { window.webkit.messageHandlers.bkPreviewEdit.postMessage(message); } catch (e) { /* ignore */ }
  }

  function nativeSectionPayload(card) {
    var info = describeCard(card);
    // Only a page section's own card gets Move / Hide / Photo (a service card inside Services doesn't).
    var id = info.section ? info.section.id : '';
    var sec = id ? card.closest('[data-bk-section]') : null;
    info.sectionId = id;
    info.isBlock = /^blk-/.test(id);
    info.blockType = sec ? (sec.getAttribute('data-bk-block-type') || '') : '';
    return info;
  }

  function nativeSelect(card) {
    clearSelection();
    clearHoverTarget();
    card.setAttribute('data-bk-design-selected', '1');
    selectFrame = ensureFrame('bk-design-select-frame', true);
    selectFrame.setAttribute('data-label', describeCard(card).label);
    syncFrames();
    nativePost({ action: 'sectionSelect', info: nativeSectionPayload(card) });
  }

  function nativeClearSection(notify) {
    clearSelection();
    if (selectFrame) selectFrame.style.display = 'none';
    if (notify) nativePost({ action: 'sectionClear' });
  }

  /** The page's header and footer (they aren't movable sections, so they're found by what they are). */
  function chromeElement(kind) {
    if (kind === 'header') return document.querySelector('.tattoo-nav, nav[data-bk-color-surface], [data-bk-surface-key$=".nav"], nav');
    if (kind === 'footer') return document.querySelector('footer, [data-bk-surface-key$=".footer"]');
    return null;
  }

  /** Tells the app the page's sections in order (for the Sections list), plus whether it has a header and footer. */
  function nativeSectionList() {
    nativePost({
      action: 'sectionList',
      page: 'home',
      hasHeader: !!chromeElement('header'),
      hasFooter: !!chromeElement('footer'),
      items: [].map.call(document.querySelectorAll('[data-bk-section]'), function (n) {
        return {
          id: n.getAttribute('data-bk-section'),
          label: n.getAttribute('data-bk-section-label') || '',
          hidden: n.hasAttribute('data-bk-section-hidden')
        };
      })
    });
  }

  /** Opens a section (by id), or the header or footer (by kind), as if it had been tapped. */
  function nativeSelectSection(payload) {
    var id = String((payload && payload.id) || '').replace(/"/g, '');
    var el = id ? document.querySelector('[data-bk-section="' + id + '"]') : chromeElement(payload && payload.kind);
    if (!el) return;
    if (el.scrollIntoView) el.scrollIntoView({ block: id ? 'center' : 'start' });
    nativeSelect(el);
  }

  function nativeDescribeSelected() {
    var card = document.querySelector('[data-bk-design-selected]');
    if (card) nativePost({ action: 'sectionSelect', info: nativeSectionPayload(card) });
  }

  // iOS only sends click events to things that look clickable, and quick edit consumes touchend, so a
  // tap is read from pointer events: a short press that didn't move. Text, photos and buttons are left
  // to quick edit by onNativeSectionTap.
  var nativePress = null;

  function onNativePointerDown(ev) {
    if (!nativeSectionsOn || ev.isPrimary === false) { nativePress = null; return; }
    nativePress = { x: ev.clientX, y: ev.clientY, at: Date.now(), target: ev.target };
  }

  function onNativePointerUp(ev) {
    var start = nativePress;
    nativePress = null;
    if (!nativeSectionsOn || !start) return;
    if (Math.abs(ev.clientX - start.x) > 10 || Math.abs(ev.clientY - start.y) > 10 || Date.now() - start.at > 600) return;
    onNativeSectionTap(start.target);
  }

  function onNativeSectionTap(t) {
    while (t && t.nodeType !== 1) t = t.parentNode;
    if (!t || !t.closest || isFrameNode(t)) return;
    // A text box is for typing, not for selecting the section it sits in.
    if (t.closest('.bk-tbox, .bk-tbox-spot')) return;
    // Edit mode lays a see-through button over each color band (for Background paint); a tap there is
    // still a tap on that section. Real buttons, links, text and photos stay with quick edit.
    var bandHit = t.closest('.bk-color-band-hit');
    if (!bandHit && t.closest('[data-edit-key], [data-cta-key], a[href], button, input, select, textarea, label, [contenteditable="true"]')) return;
    var card = cardTargetFrom(t);
    if (!card) {
      if (document.querySelector('[data-bk-design-selected]')) nativeClearSection(true);
      return;
    }
    nativeSelect(card);
  }

  function nativeSetSections(on) {
    nativeSectionsOn = on;
    document.removeEventListener('pointerdown', onNativePointerDown, true);
    document.removeEventListener('pointerup', onNativePointerUp, true);
    if (on) {
      document.addEventListener('pointerdown', onNativePointerDown, true);
      document.addEventListener('pointerup', onNativePointerUp, true);
      if (!nativeScrollBound) {
        nativeScrollBound = true;
        // The selection frame is position:fixed; keep it on the section while the preview scrolls.
        document.addEventListener('scroll', function () {
          if (nativeSectionsOn && document.querySelector('[data-bk-design-selected]')) syncFrames();
        }, true);
        window.addEventListener('resize', function () { if (nativeSectionsOn) syncFrames(); });
      }
    } else {
      nativeClearSection(false);
    }
  }

  var lastPointer = { x: 0, y: 0 };
  function trackPointer(ev) {
    lastPointer.x = ev.clientX;
    lastPointer.y = ev.clientY;
    onToolPointerMove(ev);
  }
  function onDesignScroll() {
    if (!designLive()) return;
    if (editingEl) {
      syncFrames();
      return;
    }
    setHoverTarget(cardFromPoint(lastPointer.x, lastPointer.y));
  }
  document.addEventListener('pointermove', trackPointer, true);
  document.addEventListener('scroll', onDesignScroll, true);
  window.addEventListener('resize', onDesignScroll);

  function installCardClicks() {
    if (cardClicksInstalled) return;
    cardClicksInstalled = true;
    document.addEventListener('pointerdown', onPointerDown, true);
    document.addEventListener('click', onClickCapture, true);
  }

  if (window.parent !== window && /(?:^|[?&])bk_design=1(?:&|$)/.test(location.search || '')) {
    document.documentElement.classList.add('bk-design-mode');
    installStyle();
    installCardClicks();
    setTimeout(function () {
      helloOrigins().forEach(function (origin) {
        try {
          window.parent.postMessage({ source: 'bk-design-bridge', type: 'hello', payload: { href: location.href, cardClicks: true } }, origin);
        } catch (e) { /* ignore */ }
      });
    }, 50);
  }
})();
