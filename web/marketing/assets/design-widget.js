/**
 * Design editor for owners who keep their own website: the "Where will customers book?" screen, and
 * the Booking / Look / Add to site tools. design-app.js creates it with BkDesignWidget(ctx).
 * Choices are saved on the tenant as bookingWidget { mode, color, words, shape, calendarColor, bg, showName, showLogo }.
 */
window.BkDesignWidget = function (ctx) {
  'use strict';

  var state = ctx.state;
  var $ = function (id) { return document.getElementById(id); };
  var RADIUS = { round: '30px', soft: '10px', square: '0' };
  var SWATCHES = ['#1B1B1B', '#1F4D3A', '#24456B', '#8C2F39'];
  var TYPES = [
    ['instant_book', 'Instant book', 'Confirmed as soon as they pick an open time.'],
    ['request_approve', 'Request + approve', 'You approve each request.'],
    ['deposit_to_confirm', 'Deposit to confirm', 'Confirmed once they pay the deposit.'],
    ['approve_and_deposit', 'Approve and deposit', 'You approve, then ask for the deposit.'],
    ['consultation_first', 'Consultation first', 'You schedule a consultation before the service.']
  ];
  var tool = 'booking';
  var hours = window.BkHoursPopup({ db: ctx.db, tenantId: function () { return state.tenantId; } });
  $('widgetHoursOpen').addEventListener('click', function () { hours.open(); });
  var saveTimer = null;

  function prefs() {
    return (state.tenant && state.tenant.bookingWidget) || {};
  }

  function esc(s) {
    return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  }

  function slug() {
    return String((state.tenant && state.tenant.slug) || '').trim().toLowerCase();
  }

  function shopColor() {
    return ctx.normalizeHex(state.tenant && state.tenant.primaryColor, '#2C2018');
  }

  function look() {
    var p = prefs();
    var color = ctx.normalizeHex(p.color, shopColor());
    return {
      color: color,
      words: String(p.words || '').trim() || 'Book now',
      shape: RADIUS[p.shape] !== undefined ? p.shape : 'round',
      calendar: p.calendarColor ? ctx.normalizeHex(p.calendarColor, color) : color,
      // Empty means the popup keeps the shop's theme color.
      bg: p.bg ? ctx.normalizeHex(p.bg, '#FFFFFF') : '',
      showName: p.showName !== false,
      showLogo: p.showLogo !== false
    };
  }

  function inkOn(hex) {
    var rgb = [1, 3, 5].map(function (i) { return parseInt(hex.substr(i, 2), 16); });
    return rgb[0] * 0.299 + rgb[1] * 0.587 + rgb[2] * 0.114 > 160 ? '#000000' : '#FFFFFF';
  }

  /** No colors in the address: the popup and button read them from the shop, so changes show on their own. */
  function bookingLink() {
    return 'https://' + slug() + '.getbookking.com/appointments';
  }

  function buttonStyle() {
    var l = look();
    return 'display:inline-block;padding:14px 24px;border-radius:' + RADIUS[l.shape] + ';background:' + l.color +
      ';color:' + inkOn(l.color) + ';font-weight:600;text-decoration:none';
  }

  function snippet() {
    if (!slug()) return '';
    return '<a href="' + bookingLink() + '" data-bookking="' + slug() + '" data-bookking-style="auto' +
      '" style="' + buttonStyle() + '">' + esc(look().words) + '</a>\n' +
      '<script src="https://getbookking.com/widget.js" async></' + 'script>';
  }

  /** Shops that already designed their website with us are not asked where customers book. */
  function hasDesignedSite() {
    var t = state.tenant || {};
    if (t.customDomain) return true;
    return ['webPage', 'webCopyOverrides', 'webSectionLayouts', 'webSurfaceColors', 'webTextColors', 'webButtonColors']
      .some(function (k) { return t[k] && Object.keys(t[k]).length; });
  }

  function save(changes, now) {
    state.tenant.bookingWidget = Object.assign({}, prefs(), changes);
    clearTimeout(saveTimer);
    saveTimer = setTimeout(function () {
      ctx.db.collection('tenants').doc(state.tenantId).update({ bookingWidget: prefs() }).then(function () {
        $('widgetSaveError').hidden = true;
      }).catch(function (err) {
        console.error(err);
        $('widgetSaveError').hidden = false;
      });
    }, now ? 0 : 500);
  }

  // —— what is on screen ——

  function setMode(mode) {
    var own = mode === 'own';
    var app = $('designApp');
    var was = app.classList.contains('is-widget-mode');
    app.classList.toggle('is-widget-mode', own);
    app.classList.remove('is-choosing');
    $('widgetChoose').hidden = true;
    // The website editor's top bar is full, so there the switch sits in the bar above the preview.
    var tag = document.querySelector('.design-wmode');
    if (own) $('shopTitle').after(tag);
    else {
      var bar = document.querySelector('.design-canvas-bar');
      if (bar) bar.insertBefore(tag, bar.lastElementChild);
    }
    $('widgetModeText').textContent = own ? 'Using my own website' : 'Using our website';
    $('saveBtn').textContent = own ? 'Save' : 'Publish';
    if (!own) $('panelLook').hidden = $('panelAdd').hidden = $('panelHours').hidden = true;
    if (own) showTool('booking');
    else {
      $('widgetTypes').hidden = true;
      if (was) ctx.setPanel('pages');
    }
  }

  function choose() {
    $('designApp').classList.add('is-choosing');
    $('widgetChoose').hidden = false;
  }

  function showTool(name) {
    tool = name;
    $('panelHours').hidden = name !== 'hours';
    // Booking reuses the editor's own panel; setPanel also hides the other editor panels.
    ctx.setPanel('booking');
    $('panelBooking').classList.toggle('hidden', name !== 'booking');
    $('panelLook').hidden = name !== 'look';
    $('panelAdd').hidden = name !== 'add';
    Array.prototype.forEach.call(document.querySelectorAll('.design-wtool'), function (btn) {
      btn.classList.toggle('is-active', btn.getAttribute('data-tool') === name);
    });
    render();
  }

  function monthPreview(accent) {
    var today = new Date();
    // Late in a month there is little left to show, so preview the next one.
    var first = new Date(today.getFullYear(), today.getMonth() + (today.getDate() > 20 ? 1 : 0), 1);
    var days = new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate();
    var html = ['Su', 'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa'].map(function (d) { return '<span class="h">' + d + '</span>'; }).join('');
    for (var i = 0; i < first.getDay(); i++) html += '<i></i>';
    var picked = false;
    for (var d = 1; d <= days; d++) {
      var date = new Date(first.getFullYear(), first.getMonth(), d);
      var off = date.getDay() === 0 || date < today;
      var sel = !off && !picked && d > 5;
      if (sel) picked = true;
      html += sel
        ? '<span style="background:' + accent + ';color:' + inkOn(accent) + '">' + d + '</span>'
        : '<span class="' + (off ? 'off' : '') + '">' + d + '</span>';
    }
    return '<div class="wp-month"><b>‹</b><strong>' +
      first.toLocaleDateString('en-US', { month: 'long', year: 'numeric' }) +
      '</strong><b>›</b></div><div class="wp-days">' + html + '</div>';
  }

  function workflow() {
    return (state.tenant && state.tenant.workflow) || {};
  }

  /** Charters always book by calendar and set payment in Settings. */
  function isCharter() {
    return String((state.tenant && state.tenant.subscriptionPlan) || '').toLowerCase() === 'charter';
  }

  function confirmType() {
    return String(workflow().confirmationType || 'request_approve').toLowerCase();
  }

  /** What the booking page shows, decided the same way as web/src/site/booking.js. */
  function formKind() {
    var t = state.tenant || {};
    var calendar = /^(calendar_slots|calendar|slots|slot_booking|online_booking|online)$/;
    var form = /^(form|inquiry|request)$/;
    var modes = [workflow().bookingMode, t.bookingMode].map(function (m) { return String(m || '').trim().toLowerCase(); });
    var style = String(t.bookingFormStyleId || '').trim().toLowerCase();
    var isCalendar = isCharter() || confirmType() === 'instant_book' || modes.some(function (m) { return calendar.test(m); }) ||
      (!modes.some(function (m) { return form.test(m); }) && /^(calendar|online|online_booking|appointments)$/.test(style));
    if (isCalendar) return 'calendar';
    return style === 'guided' ? 'guided' : 'standard';
  }

  function takesDeposit(type) {
    return type === 'deposit_to_confirm' || type === 'approve_and_deposit';
  }

  function renderTypes() {
    $('widgetTypes').hidden = isCharter();
    if (isCharter()) return;
    var type = confirmType();
    var kind = formKind();
    var options = TYPES.slice();
    // Set elsewhere and not offered here: show it, so the picker doesn't claim another type.
    if (type === 'pay_in_full') options.push(['pay_in_full', 'Pay in full', 'Arrives as a request. Nobody is charged.']);
    $('widgetType').innerHTML = options.map(function (o) { return '<option value="' + o[0] + '">' + o[1] + '</option>'; }).join('');
    $('widgetType').value = type;
    $('widgetForm').value = kind;
    $('widgetForm').disabled = type === 'instant_book';
    var hint = (options.filter(function (o) { return o[0] === type; })[0] || [])[2] || '';
    $('widgetTypeHint').textContent = type === 'instant_book' ? hint + ' Uses the calendar.' : hint;
    $('widgetDepositWrap').hidden = !takesDeposit(type);
    $('bookSubmitLabel').placeholder = type === 'instant_book' ? 'Book now' : 'Request booking';
    if (document.activeElement !== $('widgetDeposit')) $('widgetDeposit').value = workflow().depositAmount || '';
  }

  function saveTypes() {
    var type = $('widgetType').value;
    var kind = type === 'instant_book' ? 'calendar' : $('widgetForm').value;
    var payload = { bookingMode: kind === 'calendar' ? 'calendar_slots' : 'form', confirmationType: type };
    var deposit = Number($('widgetDeposit').value);
    if (takesDeposit(type) && deposit > 0) payload.depositAmount = deposit;
    var status = $('widgetTypeStatus');
    status.textContent = 'Saving…';
    $('widgetType').disabled = $('widgetForm').disabled = true;
    var style = kind === 'calendar' ? Promise.resolve() :
      ctx.db.collection('tenants').doc(state.tenantId).update({ bookingFormStyleId: kind }).then(function () {
        state.tenant.bookingFormStyleId = kind;
        delete state.pending.bookingFormStyleId;
      });
    style.then(function () {
      return firebase.functions().httpsCallable('updateTenantBookingWorkflow')(payload);
    }).then(function () {
      var next = Object.assign({}, workflow(), { bookingMode: payload.bookingMode, confirmationType: type });
      if (payload.depositAmount) next.depositAmount = payload.depositAmount;
      state.tenant.workflow = next;
      state.tenant.bookingMode = payload.bookingMode;
      status.textContent = takesDeposit(type) && !(Number(next.depositAmount) > 0)
        ? 'Saved. Enter a deposit amount, or no deposit is asked for.' : 'Saved';
    }).catch(function (err) {
      console.error(err);
      status.textContent = (err && err.message) || 'Couldn’t save that change.';
    }).then(function () {
      $('widgetType').disabled = false;
      render();
    });
  }

  /** Same hints as the booking page (web/src/site/core.js fieldPlaceholder). */
  function hint(f) {
    if (f.type === 'email') return 'you@example.com';
    if (f.type === 'phone') return '(xxx) xxx-xxxx';
    if (f.type === 'select') return f.placeholder || 'Select ' + f.label;
    if (f.type === 'file') return 'Choose files';
    return f.placeholder || f.label;
  }

  function formPreview(kind) {
    var fields = ctx.fields();
    // Step by step starts with the service; the rest follow on later steps.
    var rows = [{ label: 'Service', type: 'select' }].concat(kind === 'guided' ? [] : fields.filter(function (f) {
      return f.key !== 'service';
    }));
    return (kind === 'guided' ? '<p class="wp-step">Step 1 of 4</p>' : '') +
      rows.map(function (f) {
        return '<div class="wp-label2">' + esc(f.label) + '</div><div class="wp-field">' + esc(hint(f)) + '</div>';
      }).join('') +
      '<div class="wp-go" style="background:' + look().calendar + ';color:' + inkOn(look().calendar) + '">' +
      (kind === 'guided' ? 'Next' : confirmType() === 'instant_book' ? 'Book now' : 'Request booking') + '</div>';
  }

  function themeBg() {
    return ctx.normalizeHex(state.tenant && state.tenant.backgroundColor, '#FFFFFF');
  }

  /** The popup's preview card: background and the logo and name above the form. */
  function popup(body) {
    var l = look();
    var t = state.tenant || {};
    var bg = l.bg || themeBg();
    var name = String((t.webCopyOverrides || {})['wc.site.displayName'] || t.displayName || t.slug || '').trim();
    // Without a logo, the preview marks its spot. Customers just see the name.
    var mark = t.logoUrl ? '<img src="' + esc(t.logoUrl) + '" alt="">'
      : '<button type="button" class="wp-logo-slot" data-logo-upload>Upload logo</button>';
    var head = (l.showLogo ? mark : '') +
      (l.showName ? '<strong>' + esc(name) + '</strong>' : '');
    return '<div class="wp-pop" style="background:' + bg + ';color:' + inkOn(bg) + '"><span class="wp-x">×</span>' +
      (head ? '<div class="wp-head">' + head + '</div>' : '') + body + '</div>';
  }

  function renderStage() {
    var l = look();
    if (tool === 'add') {
      $('widgetStage').innerHTML = '<div class="wp-label">Where the button goes</div>' +
        '<div class="wp-site"><div class="wp-nav">yoursite.com · Home · Services · Contact</div>' +
        '<div class="wp-hero">Your headline and photo</div><div class="wp-center"><span class="wp-marked" style="' +
        buttonStyle() + '">' + esc(l.words) + '</span></div><div class="wp-line" style="width:70%"></div>' +
        '<div class="wp-line" style="width:55%"></div><div class="wp-line" style="width:62%"></div></div>';
      return;
    }
    var s = (state.booking.services || [])[0];
    var meta = s
      ? [s.durationMinutes ? s.durationMinutes + ' min' : '', s.price ? '$' + s.price : ''].filter(Boolean).join(' · ')
      : 'Add a service to see it here';
    var times = ['10:00 AM', '10:30 AM', '11:00 AM', '1:00 PM', '1:30 PM', '3:00 PM']
      .map(function (t) { return '<span>' + t + '</span>'; }).join('');
    var kind = formKind();
    if (kind !== 'calendar') {
      $('widgetStage').innerHTML = '<div class="wp-label">What your customers see</div>' +
        popup(formPreview(kind)) +
        '<p class="wp-note">Your form fields. Edit them on the left under Booking.</p>';
      return;
    }
    $('widgetStage').innerHTML = '<div class="wp-label">What your customers see</div>' +
      popup('<h4>' + esc(s ? s.name : 'Your service') + '</h4><p>' + esc(meta) + '</p>' +
        monthPreview(l.calendar) + '<div class="wp-times">' + times + '</div>') +
      '<p class="wp-note">Sample days and times. Customers see your open times.</p>';
  }

  function renderLook() {
    var l = look();
    var colors = [shopColor()].concat(SWATCHES.filter(function (c) { return c !== shopColor(); }));
    $('widgetSwatches').innerHTML = colors.map(function (c) {
      return '<button type="button" data-color="' + c + '" aria-label="Button color ' + c + '" aria-pressed="' + (c === l.color) +
        '" style="background:' + c + '"></button>';
    }).join('') + '<label class="wl-pick" aria-pressed="' + (colors.indexOf(l.color) < 0) + '" title="Another color">+' +
      '<input type="color" id="widgetColor" value="' + l.color + '" aria-label="Another button color" /></label>';
    if (document.activeElement !== $('widgetWords')) $('widgetWords').value = prefs().words || 'Book now';
    Array.prototype.forEach.call($('widgetShape').children, function (btn) {
      btn.setAttribute('aria-pressed', String(btn.getAttribute('data-shape') === l.shape));
    });
    var separate = !!prefs().calendarColor;
    $('widgetCalLabel').textContent = separate ? l.calendar : 'Same as the button';
    $('widgetCalColor').value = l.calendar;
    $('widgetCalReset').hidden = !separate;
    $('widgetBgLabel').textContent = l.bg || 'Your theme color';
    $('widgetBgColor').value = l.bg || themeBg();
    $('widgetBgReset').hidden = !l.bg;
    $('widgetShowName').checked = l.showName;
    $('widgetShowLogo').checked = l.showLogo;
    ctx.fillLogo();
    renderSample();
  }

  function renderSample() {
    $('widgetSample').setAttribute('style', buttonStyle());
    $('widgetSample').textContent = look().words;
  }

  function renderAdd() {
    $('widgetCode').value = snippet();
    $('widgetBookOff').hidden = state.tenant.showBookPage !== false;
  }

  function render() {
    if (!state.tenant || !$('designApp').classList.contains('is-widget-mode')) {
      $('widgetTypes').hidden = true;
      return;
    }
    if (tool === 'booking') renderTypes();
    if (tool === 'look') renderLook();
    if (tool === 'add') renderAdd();
    renderStage();
  }

  function copy(text, button, label) {
    var failed = function () {
      $('widgetCopyStatus').textContent = 'Couldn’t copy. Copy this: ' + text;
    };
    if (!navigator.clipboard) return failed();
    navigator.clipboard.writeText(text).then(function () {
      button.textContent = 'Copied';
      $('widgetCopyStatus').textContent = '';
      setTimeout(function () { button.textContent = label; }, 2000);
    }, failed);
  }

  function bind() {
    ['widgetForm', 'widgetType', 'widgetDeposit'].forEach(function (id) { $(id).addEventListener('change', saveTypes); });
    $('widgetModeChange').addEventListener('click', choose);
    Array.prototype.forEach.call(document.querySelectorAll('[data-widget-mode]'), function (btn) {
      btn.addEventListener('click', function () {
        var mode = btn.getAttribute('data-widget-mode');
        save({ mode: mode }, true);
        setMode(mode);
      });
    });
    Array.prototype.forEach.call(document.querySelectorAll('.design-wtool'), function (btn) {
      btn.addEventListener('click', function () { showTool(btn.getAttribute('data-tool')); });
    });
    $('widgetSwatches').addEventListener('click', function (e) {
      var color = e.target.getAttribute && e.target.getAttribute('data-color');
      if (!color) return;
      save({ color: color });
      render();
    });
    // While the picker is open, leave it in place and redraw only what shows the color.
    $('widgetSwatches').addEventListener('input', function (e) {
      save({ color: e.target.value.toUpperCase() });
      renderSample();
      renderStage();
    });
    $('widgetSwatches').addEventListener('change', render);
    $('widgetWords').addEventListener('input', function () {
      save({ words: $('widgetWords').value });
      renderSample();
    });
    $('widgetShape').addEventListener('click', function (e) {
      var shape = e.target.getAttribute('data-shape');
      if (!shape) return;
      save({ shape: shape });
      render();
    });
    $('widgetCalColor').addEventListener('input', function () {
      save({ calendarColor: $('widgetCalColor').value.toUpperCase() });
      render();
    });
    $('widgetCalReset').addEventListener('click', function () {
      save({ calendarColor: '' });
      render();
    });
    $('widgetBgColor').addEventListener('input', function () {
      save({ bg: $('widgetBgColor').value.toUpperCase() });
      render();
    });
    $('widgetBgReset').addEventListener('click', function () {
      save({ bg: '' });
      render();
    });
    $('widgetShowName').addEventListener('change', function () {
      save({ showName: $('widgetShowName').checked });
      render();
    });
    $('widgetShowLogo').addEventListener('change', function () {
      save({ showLogo: $('widgetShowLogo').checked });
      render();
    });
    $('widgetCopy').addEventListener('click', function () { copy(snippet(), $('widgetCopy'), 'Copy code'); });
    $('widgetCopyLink').addEventListener('click', function () { copy(bookingLink(), $('widgetCopyLink'), 'Copy link'); });
  }

  bind();

  return {
    /** Called once the shop has loaded. */
    start: function () {
      var mode = prefs().mode;
      if (mode === 'own' || mode === 'ours') return setMode(mode);
      setMode('ours');
      if (!hasDesignedSite()) choose();
    },
    /** Called when services change. */
    render: render
  };
};
