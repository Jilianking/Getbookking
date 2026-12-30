/**
 * Design's "Set hours & time off" popup: one calendar for Block time and weekly hours.
 * Writes the same tenant fields as the Calendar page and Settings → Scheduling & hours.
 */
window.BkHoursPopup = function (ctx) {
  'use strict';

  var DAY_KEYS = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'];
  var WEEK = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
  var NAMES = { sun: 'Sunday', mon: 'Monday', tue: 'Tuesday', wed: 'Wednesday', thu: 'Thursday', fri: 'Friday', sat: 'Saturday' };
  var MAX_DAYS = 180;

  var dlg = null;
  var tenant = null;
  var view = new Date();
  var day = '';
  var tab = 'block';
  var editing = null; // the block on the selected day being changed; null when adding one
  var run = [];
  var startWas = '';
  var busy = false;
  var changed = {}; // weekdays set in the list but not saved yet
  var typed = false; // the time boxes were changed since the last Apply

  function $(id) { return document.getElementById(id); }

  // —— dates and times ——

  function ymd(d) {
    return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0');
  }
  function parse(key) { return new Date(key + 'T12:00:00'); }
  function shift(key, n) {
    var d = parse(key);
    d.setDate(d.getDate() + n);
    return ymd(d);
  }
  function toMin(value) {
    var bits = String(value || '').split(':');
    return bits.length < 2 ? NaN : Number(bits[0]) * 60 + Number(bits[1]);
  }
  function toTime(min) {
    return String(Math.floor(min / 60)).padStart(2, '0') + ':' + String(min % 60).padStart(2, '0');
  }
  function words(min) {
    var h = Math.floor(min / 60) % 12 || 12;
    return h + ':' + String(min % 60).padStart(2, '0') + ' ' + (min >= 720 ? 'PM' : 'AM');
  }
  function short(min) {
    return (Math.floor(min / 60) % 12 || 12) + (min % 60 ? ':' + String(min % 60).padStart(2, '0') : '');
  }

  // —— what the shop has saved ——

  function weekly() {
    var w = tenant.businessHoursWeekly;
    if (w && typeof w === 'object' && Object.keys(w).length) return w;
    var out = {};
    WEEK.forEach(function (key, i) {
      out[key] = i >= 5 ? { closed: true, ranges: [] } : { closed: false, ranges: [{ openMin: 540, closeMin: 1020 }] };
    });
    return out;
  }

  function hoursOn(key) {
    var d = weekly()[DAY_KEYS[parse(key).getDay()]] || {};
    var ranges = Array.isArray(d.ranges) ? d.ranges : [];
    if (!ranges.length && d.openMin != null) ranges = [{ openMin: d.openMin, closeMin: d.closeMin }];
    return d.closed === true ? [] : ranges;
  }

  function blocksOn(key) {
    var out = [];
    if ((tenant.blockedDates || []).indexOf(key) >= 0) {
      out.push({ kind: 'day', date: key, label: (tenant.blockedDateLabels || {})[key] || '' });
    }
    (tenant.blockedTimeRanges || []).forEach(function (r) {
      if (String(r.date) !== key) return;
      out.push({ kind: 'range', date: key, id: String(r.id || ''), startMin: Number(r.startMin), endMin: Number(r.endMin), label: r.label || '' });
    });
    return out;
  }

  /** Back-to-back days with the same label and hours are one run, such as a week of vacation. */
  function runOf(block) {
    var out = [block];
    [-1, 1].forEach(function (step) {
      for (var i = 1; i < MAX_DAYS; i++) {
        var twin = blocksOn(shift(block.date, step * i)).filter(function (b) {
          return b.kind === block.kind && b.label === block.label && b.startMin === block.startMin && b.endMin === block.endMin;
        })[0];
        if (!twin) break;
        if (step < 0) out.unshift(twin);
        else out.push(twin);
      }
    });
    return out;
  }

  // —— the popup ——

  function build() {
    dlg = document.createElement('dialog');
    dlg.className = 'bkh';
    dlg.setAttribute('aria-labelledby', 'bkhTitle');
    dlg.innerHTML =
      '<div class="bkh-head"><h2 id="bkhTitle">Hours &amp; time off</h2>' +
      '<button type="button" class="bkh-x" id="bkhClose" aria-label="Close">×</button></div>' +
      '<p class="design-hint" id="bkhLoading">Loading…</p>' +
      '<div class="bkh-body" id="bkhBody" hidden>' +
        '<div>' +
          '<div class="bkh-month"><button type="button" id="bkhPrev" aria-label="Previous month">‹</button>' +
          '<strong id="bkhMonth" aria-live="polite"></strong>' +
          '<button type="button" id="bkhNext" aria-label="Next month">›</button></div>' +
          '<div class="bkh-grid" id="bkhGrid"></div>' +
        '</div>' +
        '<div class="bkh-side">' +
          '<h3 id="bkhDay" aria-live="polite"></h3>' +
          '<div class="bkh-tabs"><button type="button" data-bkh-tab="block">Block time</button>' +
          '<button type="button" data-bkh-tab="hours">Weekly hours</button></div>' +
          '<form id="bkhBlock" novalidate>' +
            '<div class="bkh-chips" id="bkhChips"></div>' +
            '<fieldset class="bkh-scope" id="bkhScope" hidden>' +
              '<label><input type="radio" name="bkhScope" value="day" checked /> Just this day</label>' +
              '<label><input type="radio" name="bkhScope" value="all" /> <span id="bkhAllText"></span></label>' +
            '</fieldset>' +
            '<label class="bkh-field">Starts<input type="date" id="bkhStart" /></label>' +
            '<label class="bkh-field">Ends<input type="date" id="bkhEnd" /></label>' +
            '<label class="bkh-check"><input type="checkbox" id="bkhAllDay" /> All day</label>' +
            '<div class="bkh-times" id="bkhTimes"><input type="time" id="bkhFrom" aria-label="From" /><span>to</span>' +
            '<input type="time" id="bkhTo" aria-label="To" /></div>' +
            '<label class="bkh-field">Label (optional)<input type="text" id="bkhLabel" maxlength="40" placeholder="Lunch, Vacation…" /></label>' +
            '<p class="design-hint">Booked appointments stay booked.</p>' +
            '<button type="submit" class="design-btn design-btn--save bkh-wide">Save</button>' +
            '<button type="button" class="design-btn design-btn--ghost bkh-wide" id="bkhDelete">Delete</button>' +
          '</form>' +
          '<form id="bkhHours" novalidate hidden>' +
            '<div class="bkh-picks">' +
              '<button type="button" data-bkh-pick="sun,mon,tue,wed,thu,fri,sat">Select all</button>' +
              '<button type="button" data-bkh-pick="mon,tue,wed,thu,fri">Weekdays</button>' +
              '<button type="button" data-bkh-pick="sun,sat">Weekends</button>' +
            '</div>' +
            '<div id="bkhWeek"></div>' +
            '<div class="bkh-set">' +
              '<p class="bkh-sub" id="bkhSetTitle" aria-live="polite"></p>' +
              '<label class="bkh-check"><input type="checkbox" id="bkhOpen" /> Open</label>' +
              '<div id="bkhOpenFields">' +
                '<div class="bkh-times"><input type="time" id="bkhOpens" aria-label="Opens" /><span>to</span>' +
                '<input type="time" id="bkhCloses" aria-label="Closes" /></div>' +
                '<button type="button" class="design-btn design-btn--ghost bkh-wide" id="bkhAddBreak">+ Add a break</button>' +
                '<div id="bkhBreak"><p class="bkh-sub">Break</p>' +
                '<div class="bkh-times"><input type="time" id="bkhBreakFrom" aria-label="Break starts" /><span>to</span>' +
                '<input type="time" id="bkhBreakTo" aria-label="Break ends" /></div>' +
                '<button type="button" class="design-btn design-btn--ghost bkh-wide" id="bkhNoBreak">Remove break</button></div>' +
              '</div>' +
              '<button type="button" class="design-btn design-btn--ghost bkh-wide" id="bkhApply">Apply to checked days</button>' +
              '<button type="submit" class="design-btn design-btn--save bkh-wide">Save week</button>' +
            '</div>' +
          '</form>' +
          '<p class="bkh-msg" id="bkhMsg" aria-live="polite"></p>' +
        '</div>' +
      '</div>';
    document.body.appendChild(dlg);

    $('bkhClose').addEventListener('click', function () { dlg.close(); });
    $('bkhPrev').addEventListener('click', function () { view = new Date(view.getFullYear(), view.getMonth() - 1, 1); drawMonth(); });
    $('bkhNext').addEventListener('click', function () { view = new Date(view.getFullYear(), view.getMonth() + 1, 1); drawMonth(); });
    dlg.querySelectorAll('[data-bkh-tab]').forEach(function (btn) {
      btn.addEventListener('click', function () { showTab(btn.getAttribute('data-bkh-tab')); });
    });
    $('bkhAllDay').addEventListener('change', function () { $('bkhTimes').hidden = $('bkhAllDay').checked; });
    $('bkhStart').addEventListener('change', keepLength);
    dlg.querySelectorAll('input[name="bkhScope"]').forEach(function (el) { el.addEventListener('change', applyScope); });
    $('bkhBlock').addEventListener('submit', function (ev) { ev.preventDefault(); saveBlock(); });
    $('bkhDelete').addEventListener('click', deleteBlock);
    $('bkhOpen').addEventListener('change', function () { $('bkhOpenFields').hidden = !$('bkhOpen').checked; });
    $('bkhAddBreak').addEventListener('click', function () { typed = true; showBreak(true); });
    $('bkhNoBreak').addEventListener('click', function () { typed = true; showBreak(false); });
    ['bkhOpen', 'bkhOpens', 'bkhCloses', 'bkhBreakFrom', 'bkhBreakTo'].forEach(function (id) {
      $(id).addEventListener('input', function () { typed = true; });
      $(id).addEventListener('change', function () { typed = true; });
    });
    dlg.querySelectorAll('[data-bkh-pick]').forEach(function (btn) {
      btn.addEventListener('click', function () {
        var keys = btn.getAttribute('data-bkh-pick').split(',');
        boxes().forEach(function (box) { box.checked = keys.indexOf(box.value) >= 0; });
        syncPicks();
      });
    });
    $('bkhApply').addEventListener('click', applyHours);
    $('bkhHours').addEventListener('submit', function (ev) { ev.preventDefault(); saveHours(); });
  }

  function say(text, bad) {
    $('bkhMsg').textContent = text || '';
    $('bkhMsg').classList.toggle('is-bad', !!bad);
  }

  function drawMonth() {
    var y = view.getFullYear();
    var m = view.getMonth();
    var today = ymd(new Date());
    var grid = $('bkhGrid');
    $('bkhMonth').textContent = view.toLocaleDateString('en-US', { month: 'long', year: 'numeric' });
    grid.textContent = '';
    ['Su', 'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa'].forEach(function (name) {
      var span = document.createElement('span');
      span.className = 'bkh-dow';
      span.textContent = name;
      grid.appendChild(span);
    });
    for (var p = 0; p < new Date(y, m, 1).getDay(); p++) grid.appendChild(document.createElement('span'));
    var count = new Date(y, m + 1, 0).getDate();
    for (var i = 1; i <= count; i++) grid.appendChild(cell(ymd(new Date(y, m, i)), i, today));
  }

  function cell(key, number, today) {
    var blocks = blocksOn(key);
    var off = blocks.filter(function (b) { return b.kind === 'day'; })[0];
    var hours = hoursOn(key);
    var lines = [];
    if (off) lines.push(off.label || 'Day off');
    else if (!hours.length) lines.push('Closed');
    else {
      lines.push(short(hours[0].openMin) + '–' + short(hours[hours.length - 1].closeMin));
      blocks.forEach(function (b) { lines.push((b.label || 'Blocked') + ' ' + short(b.startMin)); });
    }
    var btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'bkh-d' + (off ? ' is-off' : !hours.length ? ' is-closed' : '') +
      (key === day ? ' is-sel' : '') + (key === today ? ' is-today' : '');
    btn.setAttribute('data-bkh-day', key);
    btn.setAttribute('aria-pressed', key === day ? 'true' : 'false');
    var num = document.createElement('b');
    num.textContent = number;
    btn.appendChild(num);
    lines.slice(0, 3).forEach(function (text) {
      var line = document.createElement('span');
      line.textContent = text;
      btn.appendChild(line);
    });
    btn.addEventListener('click', function () { selectDay(key); });
    return btn;
  }

  function selectDay(key) {
    day = key;
    say('');
    drawMonth();
    $('bkhDay').textContent = parse(key).toLocaleDateString('en-US', { weekday: 'long', month: 'short', day: 'numeric' });
    editBlock(blocksOn(key)[0] || null);
  }

  function showTab(name) {
    tab = name;
    say('');
    $('bkhBlock').hidden = name !== 'block';
    $('bkhHours').hidden = name !== 'hours';
    // The week list is not about the day picked on the calendar.
    $('bkhDay').hidden = name !== 'block';
    dlg.querySelectorAll('[data-bkh-tab]').forEach(function (btn) {
      btn.setAttribute('aria-pressed', btn.getAttribute('data-bkh-tab') === name ? 'true' : 'false');
    });
  }

  // —— Block time ——

  function editBlock(block) {
    editing = block;
    run = block ? runOf(block) : [];
    var chips = $('bkhChips');
    var there = blocksOn(day);
    chips.textContent = '';
    if (there.length) {
      there.concat([null]).forEach(function (b) {
        var chip = document.createElement('button');
        chip.type = 'button';
        chip.textContent = !b ? '+ New' : (b.label || (b.kind === 'day' ? 'Day off' : 'Blocked')) + (b.kind === 'range' ? ' ' + words(b.startMin) : '');
        var on = b ? !!block && b.kind === block.kind && b.id === block.id : !block;
        chip.setAttribute('aria-pressed', on ? 'true' : 'false');
        chip.addEventListener('click', function () { say(''); editBlock(b); });
        chips.appendChild(chip);
      });
    }
    $('bkhScope').hidden = run.length < 2;
    dlg.querySelector('input[name="bkhScope"][value="day"]').checked = true;
    $('bkhAllText').textContent = 'All ' + run.length + ' days';
    $('bkhStart').value = day;
    $('bkhEnd').value = day;
    startWas = day;
    $('bkhAllDay').checked = !!block && block.kind === 'day';
    $('bkhTimes').hidden = $('bkhAllDay').checked;
    $('bkhFrom').value = toTime(block && block.kind === 'range' ? block.startMin : 720);
    $('bkhTo').value = toTime(block && block.kind === 'range' ? block.endMin : 780);
    $('bkhLabel').value = block ? block.label : '';
    $('bkhDelete').hidden = !block;
    $('bkhDelete').textContent = 'Delete';
  }

  function wholeRun() {
    return run.length > 1 && dlg.querySelector('input[name="bkhScope"][value="all"]').checked;
  }
  function targets() { return !editing ? [] : wholeRun() ? run : [editing]; }

  function applyScope() {
    $('bkhStart').value = wholeRun() ? run[0].date : day;
    $('bkhEnd').value = wholeRun() ? run[run.length - 1].date : day;
    startWas = $('bkhStart').value;
    $('bkhDelete').textContent = wholeRun() ? 'Delete all ' + run.length + ' days' : 'Delete';
  }

  /** Moving the start date keeps the same number of days. */
  function keepLength() {
    var start = $('bkhStart').value;
    var end = $('bkhEnd').value;
    if (start && end && startWas) {
      var span = Math.round((parse(end) - parse(startWas)) / 86400000);
      $('bkhEnd').value = shift(start, Math.max(0, span));
    }
    startWas = start;
  }

  /** The shop's block lists without the given entries. */
  function without(remove) {
    var ids = {};
    var off = {};
    remove.forEach(function (t) {
      if (t.kind === 'range') ids[t.id] = true;
      else off[t.date] = true;
    });
    var labels = Object.assign({}, tenant.blockedDateLabels || {});
    Object.keys(off).forEach(function (d) { delete labels[d]; });
    return {
      blockedTimeRanges: (tenant.blockedTimeRanges || []).filter(function (r) { return !ids[String(r.id || '')]; }),
      blockedDates: (tenant.blockedDates || []).filter(function (d) { return !off[d]; }),
      blockedDateLabels: labels
    };
  }

  function saveBlock() {
    var start = $('bkhStart').value;
    var end = $('bkhEnd').value || start;
    var allDay = $('bkhAllDay').checked;
    var from = toMin($('bkhFrom').value);
    var to = toMin($('bkhTo').value);
    var label = $('bkhLabel').value.trim().slice(0, 40);
    if (!start) return say('Pick a start date.', true);
    if (end < start) return say('The end date can’t be before the start date.', true);
    if (end >= shift(start, MAX_DAYS)) return say('Block up to ' + MAX_DAYS + ' days at a time.', true);
    if (!allDay && !(to > from)) return say('The end time has to be after the start time.', true);
    var replace = targets();
    write(function () {
      var next = without(replace);
      for (var d = start, n = 0; d <= end; d = shift(d, 1), n++) {
        if (allDay) {
          if (next.blockedDates.indexOf(d) < 0) next.blockedDates.push(d);
          if (label) next.blockedDateLabels[d] = label;
          continue;
        }
        // Keep the id when the same entry is only being changed.
        var keep = n === 0 && replace.length === 1 && replace[0].kind === 'range';
        var entry = { id: keep ? replace[0].id : 'blk_' + Date.now().toString(36) + Math.random().toString(36).slice(2, 8), date: d, startMin: from, endMin: to };
        if (label) entry.label = label;
        next.blockedTimeRanges.push(entry);
      }
      next.blockedDates.sort();
      return next;
    }, start, 'Saved');
  }

  function deleteBlock() {
    var remove = targets();
    if (!remove.length) return;
    write(function () { return without(remove); }, day, 'Deleted');
  }

  // —— weekly hours ——

  function boxes() { return Array.prototype.slice.call($('bkhWeek').querySelectorAll('input')); }
  function checkedKeys() { return boxes().filter(function (b) { return b.checked; }).map(function (b) { return b.value; }); }

  function rangesOf(d) {
    var ranges = d && Array.isArray(d.ranges) ? d.ranges : [];
    if (!ranges.length && d && d.openMin != null) ranges = [{ openMin: d.openMin, closeMin: d.closeMin }];
    return !d || d.closed === true ? [] : ranges;
  }

  function drawWeek(keep) {
    var all = weekly();
    var list = $('bkhWeek');
    list.textContent = '';
    DAY_KEYS.forEach(function (key) {
      var ranges = rangesOf(changed[key] || all[key]);
      var row = document.createElement('label');
      row.className = 'bkh-row' + (changed[key] ? ' is-changed' : '');
      var box = document.createElement('input');
      box.type = 'checkbox';
      box.value = key;
      box.checked = keep.indexOf(key) >= 0;
      box.addEventListener('change', syncPicks);
      var name = document.createElement('span');
      name.textContent = NAMES[key].slice(0, 3);
      var hours = document.createElement('span');
      hours.textContent = ranges.length
        ? ranges.map(function (r) { return words(r.openMin) + ' – ' + words(r.closeMin); }).join('\n')
        : 'Closed';
      row.appendChild(box);
      row.appendChild(name);
      row.appendChild(hours);
      list.appendChild(row);
    });
    syncPicks();
  }

  function syncPicks() {
    var on = checkedKeys();
    $('bkhSetTitle').textContent = on.length
      ? 'Set ' + on.length + ' checked ' + (on.length === 1 ? 'day' : 'days') + ' to'
      : 'Check the days to change';
    dlg.querySelectorAll('[data-bkh-pick]').forEach(function (btn) {
      btn.setAttribute('aria-pressed', btn.getAttribute('data-bkh-pick') === on.join(',') ? 'true' : 'false');
    });
  }

  /** Starts the list over from what is saved, with the weekdays checked. */
  function resetWeek(keep) {
    changed = {};
    typed = false;
    keep = keep || ['mon', 'tue', 'wed', 'thu', 'fri'];
    var ranges = rangesOf(weekly()[keep[0] || 'mon']);
    var first = ranges[0] || { openMin: 540, closeMin: 1020 };
    var last = ranges[ranges.length - 1] || first;
    $('bkhOpen').checked = true;
    $('bkhOpenFields').hidden = false;
    $('bkhOpens').value = toTime(first.openMin);
    $('bkhCloses').value = toTime(last.closeMin);
    var hasBreak = ranges.length > 1 && ranges[1].openMin > first.closeMin;
    $('bkhBreakFrom').value = toTime(hasBreak ? first.closeMin : 720);
    $('bkhBreakTo').value = toTime(hasBreak ? ranges[1].openMin : 780);
    showBreak(hasBreak);
    drawWeek(keep);
  }

  function showBreak(on) {
    $('bkhBreak').hidden = !on;
    $('bkhAddBreak').hidden = on;
  }

  /** What the time boxes say, or null after explaining what is wrong with them. */
  function typedHours() {
    if (!$('bkhOpen').checked) return { closed: true, ranges: [] };
    var open = toMin($('bkhOpens').value);
    var close = toMin($('bkhCloses').value);
    if (!(close > open)) return say('Closing time has to be after opening time.', true), null;
    var ranges = [{ openMin: open, closeMin: close }];
    if (!$('bkhBreak').hidden) {
      var from = toMin($('bkhBreakFrom').value);
      var to = toMin($('bkhBreakTo').value);
      if (!(from > open && to > from && to < close)) return say('The break has to fit inside your open hours.', true), null;
      ranges = [{ openMin: open, closeMin: from }, { openMin: to, closeMin: close }];
    }
    return { closed: false, ranges: ranges };
  }

  function applyHours() {
    var keys = checkedKeys();
    if (!keys.length) return say('Check at least one day.', true), false;
    var value = typedHours();
    if (!value) return false;
    keys.forEach(function (key) { changed[key] = value; });
    typed = false;
    drawWeek(keys);
    say('Press Save week to keep these.');
    return true;
  }

  function hoursLines(all) {
    return WEEK.map(function (key) {
      var d = all[key] || {};
      var short3 = NAMES[key].slice(0, 3) + ' ';
      if (d.closed === true || !(d.ranges || []).length) return short3 + 'Closed';
      return short3 + d.ranges.map(function (r) { return words(r.openMin) + '–' + words(r.closeMin); }).join(', ');
    }).join('\n');
  }

  function saveHours() {
    // Times typed but not applied yet count too, so Save never drops them.
    if (typed && !applyHours()) return;
    var edits = Object.assign({}, changed);
    if (!Object.keys(edits).length) return say('Nothing to save yet.');
    var keys = checkedKeys();
    write(function () {
      var all = Object.assign({}, weekly(), edits);
      var patch = { businessHoursWeekly: all, businessHours: hoursLines(all) };
      // A hand-typed hours text on the website would now be out of date.
      var copy = tenant.webCopyOverrides;
      if (copy && copy['wc.contact.hours'] != null) {
        patch.webCopyOverrides = Object.assign({}, copy);
        delete patch.webCopyOverrides['wc.contact.hours'];
      }
      return patch;
    }, day, 'Saved your week', function () { resetWeek(keys); });
  }

  // —— saving ——

  function load() {
    return ctx.db.collection('tenants').doc(ctx.tenantId()).get().then(function (snap) {
      tenant = snap.data() || {};
    });
  }

  /** The owner's own record keeps a copy of days and blocks. Booking reads the shop's. */
  function mirror(patch) {
    var user = window.firebase && firebase.auth && firebase.auth().currentUser;
    if (!user || user.uid !== tenant.ownerUid) return null;
    var availability = {};
    if (patch.blockedDates) {
      availability.blockedDates = patch.blockedDates;
      availability.blockedTimeRanges = patch.blockedTimeRanges;
    }
    if (patch.businessHoursWeekly) {
      availability.daysOpen = DAY_KEYS.map(function (key, i) {
        var d = patch.businessHoursWeekly[key];
        return d && d.closed !== true ? i : -1;
      }).filter(function (i) { return i >= 0; });
    }
    return ctx.db.collection('users').doc(user.uid).set({ availability: availability }, { merge: true })
      .catch(function (err) { console.warn(err); });
  }

  /** Reads the shop again first, so a change made elsewhere meanwhile is not overwritten. */
  function write(makePatch, showDay, done, after) {
    if (busy) return;
    busy = true;
    say('Saving…');
    var patch;
    load().then(function () {
      patch = makePatch();
      return ctx.db.collection('tenants').doc(ctx.tenantId()).update(patch);
    }).then(function () {
      Object.assign(tenant, patch);
      return mirror(patch);
    }).then(function () {
      var keep = tab;
      view = new Date(parse(showDay).getFullYear(), parse(showDay).getMonth(), 1);
      selectDay(showDay);
      if (after) after();
      showTab(keep);
      say(done);
    }).catch(function (err) {
      console.error(err);
      say('Couldn’t save. Check your connection and try again.', true);
    }).then(function () { busy = false; });
  }

  return {
    open: function () {
      if (!dlg) build();
      $('bkhBody').hidden = true;
      $('bkhLoading').hidden = false;
      $('bkhLoading').textContent = 'Loading…';
      dlg.showModal();
      load().then(function () {
        $('bkhLoading').hidden = true;
        $('bkhBody').hidden = false;
        var today = ymd(new Date());
        view = new Date(new Date().getFullYear(), new Date().getMonth(), 1);
        selectDay(today);
        resetWeek();
        showTab('block');
      }).catch(function (err) {
        console.error(err);
        $('bkhLoading').textContent = 'Couldn’t load your hours. Close this and try again.';
      });
    }
  };
};
