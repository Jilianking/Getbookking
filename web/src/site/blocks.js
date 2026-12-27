/* Sections owners add from the web editor: text box, FAQ, policies, hours and map.
   Saved in tenant.webBlocks as { 'blk-xxxx': { type, page, align, count } } and placed in the
   page order like any template section. Their words live in webCopyOverrides under
   wc.block.{id}.*, so click-to-edit saves them the same way as the rest of the site's text. */

var BLOCK_TYPES = {
  text: { label: 'Text box' },
  custom: { label: 'Custom section' },
  faq: { label: 'FAQ' },
  policies: { label: 'Policies' },
  hours: { label: 'Hours and map' }
};

var BLOCK_DEFAULT_ITEMS = {
  faq: [
    ['How do I book?', 'Pick a service and a time on the Book page. You’ll get a confirmation right away.'],
    ['Do you take walk-ins?', 'When there’s an opening, yes. Booking ahead is the best way to get the time you want.'],
    ['How do I pay?', 'Pay online when you book or in person at your appointment.']
  ],
  policies: [
    ['Deposits', 'Some services need a deposit to hold your time. It goes toward your total.'],
    ['Cancellations', 'Please give at least 24 hours’ notice if you need to cancel or reschedule.'],
    ['Late arrivals', 'If you’re more than 15 minutes late, we may need to shorten or move your appointment.']
  ]
};

var BLOCK_DEFAULT_TITLES = {
  text: 'A few words',
  custom: 'A few words',
  faq: 'Questions',
  policies: 'Policies',
  hours: 'Hours and location'
};

var BLOCK_MAX_ITEMS = 12;

function blockKey(id, field) {
  return 'wc.block.' + id + '.' + field;
}

function blockItemCount(block) {
  var n = parseInt(block && block.count, 10);
  if (isNaN(n)) n = 3;
  return Math.max(1, Math.min(n, BLOCK_MAX_ITEMS));
}

function blockTitleHtml(tenant, id, type) {
  return '<h2 class="bk-block-title">' + wcSpan(tenant, blockKey(id, 'title'), BLOCK_DEFAULT_TITLES[type] || '') + '</h2>';
}

/* Small built-in icons for a text section (set by the AI assistant): outline shapes in the section's accent color. */
var BLOCK_ICONS = {
  tree: '<path d="M12 3l5 6h-3l4 5h-4l3 4H7l3-4H6l4-5H7z"/><path d="M12 18v3"/>',
  snowflake: '<path d="M12 3v18M4.2 7.5l15.6 9M19.8 7.5l-15.6 9"/><path d="M9.5 4.5L12 6.5l2.5-2M9.5 19.5L12 17.5l2.5 2"/>',
  gift: '<rect x="4" y="9" width="16" height="11" rx="1.5"/><path d="M12 9v11M3 9h18M12 9c-2-4-6-4-5-1.2.6 1.2 3 1.2 5 1.2zM12 9c2-4 6-4 5-1.2-.6 1.2-3 1.2-5 1.2z"/>',
  star: '<path d="M12 3.5l2.6 5.4 5.9.8-4.3 4.1 1 5.9L12 17l-5.2 2.7 1-5.9-4.3-4.1 5.9-.8z"/>',
  heart: '<path d="M12 20s-7-4.4-8.5-9A4.7 4.7 0 0112 6.6 4.7 4.7 0 0120.5 11C19 15.6 12 20 12 20z"/>',
  scissors: '<circle cx="6.5" cy="6.5" r="2.5"/><circle cx="6.5" cy="17.5" r="2.5"/><path d="M8.5 8l11 9M8.5 16l11-9"/>',
  calendar: '<rect x="4" y="5" width="16" height="15" rx="2"/><path d="M4 10h16M8 3v4M16 3v4"/>',
  clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
  check: '<circle cx="12" cy="12" r="8.5"/><path d="M8 12.3l2.7 2.7L16 9.5"/>',
  sparkle: '<path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8z"/><path d="M18.5 16.5l.7 1.8 1.8.7-1.8.7-.7 1.8-.7-1.8-1.8-.7 1.8-.7z"/>',
  phone: '<rect x="7" y="3" width="10" height="18" rx="2.2"/><path d="M11 18h2"/>',
  pin: '<path d="M12 21s-6.5-5.6-6.5-11a6.5 6.5 0 0113 0c0 5.4-6.5 11-6.5 11z"/><circle cx="12" cy="10" r="2.4"/>',
  card: '<rect x="3" y="6" width="18" height="12" rx="2"/><path d="M3 10.5h18M7 15h3"/>',
  chat: '<path d="M5 5h14a1.5 1.5 0 011.5 1.5v8A1.5 1.5 0 0119 16h-7l-4.5 3.5V16H5a1.5 1.5 0 01-1.5-1.5v-8A1.5 1.5 0 015 5z"/>',
  camera: '<path d="M4 8h3l1.5-2.5h7L17 8h3a1 1 0 011 1v9a1 1 0 01-1 1H4a1 1 0 01-1-1V9a1 1 0 011-1z"/><circle cx="12" cy="13.5" r="3.5"/>'
};

/** Where a section button goes: one of the site's own pages, or an owner-entered web, email, or phone link. '' when unusable. */
function blockLinkHref(tenant, link) {
  var value = String(link || '').trim().toLowerCase();
  var pages = { home: '/home', book: '/book', shop: '/shop', gallery: '/gallery', about: '/about', team: '/team' };
  if (pages[value]) return tenantBaseUrl(tenant) + pages[value];
  return footerExternalUrl(link);
}

function blockIconHtml(block, iconName, size) {
  var paths = BLOCK_ICONS[iconName !== undefined ? iconName : (block && block.icon)];
  if (!paths) return '';
  var color = /^#[0-9a-fA-F]{6}$/.test(String(block && block.accent || '')) ? ' style="color:' + block.accent + '"' : '';
  var px = size || 44;
  return '<div class="bk-block-icon" aria-hidden="true"' + color + '><svg viewBox="0 0 24 24" width="44" height="44" fill="none" stroke="currentColor" ' +
    'stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round">' + paths + '</svg></div>';
}

function textBlockHtml(tenant, id, block) {
  var kicker = webCopyOverrideText(tenant, blockKey(id, 'kicker'), '');
  var ctaLabel = webCopyOverrideText(tenant, blockKey(id, 'cta'), '');
  var href = ctaLabel ? blockLinkHref(tenant, block && block.link) : '';
  return blockIconHtml(block) +
    (kicker ? '<p class="bk-block-kicker">' + wcSpan(tenant, blockKey(id, 'kicker'), '') + '</p>' : '') +
    blockTitleHtml(tenant, id, 'text') +
    '<p class="bk-block-body">' +
    wcSpanMultiline(tenant, blockKey(id, 'body'), 'Tell visitors what makes you different, share news, or add anything else you’d like them to know.') +
    '</p>' +
    (href ? '<p class="bk-block-cta-wrap"><a class="bk-block-cta" data-cta-key="' + esc(blockKey(id, 'cta')) + '" href="' + esc(href) + '"' +
      (/^https?:/i.test(href) && href.indexOf(tenantBaseUrl(tenant)) !== 0 ? ' target="_blank" rel="noopener noreferrer"' : '') + '>' +
      wcSpan(tenant, blockKey(id, 'cta'), '') + '</a></p>' : '');
}

/* Custom sections (built by the AI assistant or in the editor): a heading, words, a button, and optional
   pieces (cards or numbered steps). Layouts: column, banner, cards, steps. A photo (webSectionPhotos) makes any
   of them a split. Words: wc.block.{id}.kicker|title|body|cta and, per piece, t{n} (title) and b{n} (text). */
var CUSTOM_LAYOUTS = { column: 1, banner: 1, cards: 1, steps: 1 };

function customLayout(block) {
  return CUSTOM_LAYOUTS[block && block.layout] ? block.layout : 'column';
}

function customColumns(block) {
  var n = parseInt(block && block.cols, 10);
  return isNaN(n) ? 3 : Math.max(2, Math.min(n, 4));
}

/** The pieces of a cards or steps section. Pieces left empty in the editor are left off the live site. */
function customPiecesHtml(tenant, id, block, layout) {
  var editing = isWebDesignPreview();
  var icons = Array.isArray(block.itemIcons) ? block.itemIcons : [];
  var out = '';
  var shown = 0;
  for (var i = 1; i <= blockItemCount(block); i++) {
    var tKey = blockKey(id, 't' + i);
    var bKey = blockKey(id, 'b' + i);
    var t = webCopyOverrideText(tenant, tKey, layout === 'steps' ? 'Step ' + i : 'Title');
    var b = webCopyOverrideText(tenant, bKey, 'Describe it here.');
    if (!editing && !t && !b) continue;
    shown++;
    var lead = layout === 'steps'
      ? '<span class="bk-block-step-num" aria-hidden="true">' + shown + '</span>'
      : blockIconHtml(block, icons[i - 1] || '', 34);
    out += '<div class="bk-block-piece">' + lead +
      '<h3 class="bk-block-piece-title">' + wcSpan(tenant, tKey, layout === 'steps' ? 'Step ' + i : 'Title') + '</h3>' +
      '<p class="bk-block-piece-text">' + wcSpanMultiline(tenant, bKey, 'Describe it here.') + '</p></div>';
  }
  if (!out) return '';
  return '<div class="bk-block-pieces bk-block-pieces--' + layout + '" style="--bk-cols:' + customColumns(block) + '">' + out + '</div>';
}

function customBlockHtml(tenant, id, block) {
  var layout = customLayout(block);
  var head = textBlockHtml(tenant, id, block);
  // Words left empty never show the "Tell visitors…" sample on the live site.
  if (!isWebDesignPreview() && !webCopyOverrideText(tenant, blockKey(id, 'body'), '')) {
    head = head.replace(/<p class="bk-block-body">[\s\S]*?<\/p>/, '');
  }
  // The button goes after the pieces, not between the words and the pieces.
  var ctaAt = head.indexOf('<p class="bk-block-cta-wrap">');
  var cta = ctaAt === -1 ? '' : head.slice(ctaAt);
  if (ctaAt !== -1) head = head.slice(0, ctaAt);
  var pieces = layout === 'cards' || layout === 'steps' ? customPiecesHtml(tenant, id, block, layout) : '';
  return head + pieces + cta;
}

/** FAQ and policies: a heading plus question/answer pairs. Pairs cleared in the editor are left off the site. */
function listBlockHtml(tenant, id, block, type) {
  var defaults = BLOCK_DEFAULT_ITEMS[type] || [];
  var editing = isWebDesignPreview();
  var rows = '';
  for (var i = 1; i <= blockItemCount(block); i++) {
    var d = defaults[i - 1] || [type === 'faq' ? 'A question' : 'A policy', 'Write the details here.'];
    var qKey = blockKey(id, 'q' + i);
    var aKey = blockKey(id, 'a' + i);
    var q = webCopyOverrideText(tenant, qKey, d[0]);
    var a = webCopyOverrideText(tenant, aKey, d[1]);
    if (!editing && !q && !a) continue;
    if (type === 'faq') {
      rows += '<details class="bk-block-faq-item"' + (editing ? ' open' : '') + '>' +
        '<summary class="bk-block-q">' + wcSpan(tenant, qKey, d[0]) + '</summary>' +
        '<p class="bk-block-a">' + wcSpanMultiline(tenant, aKey, d[1]) + '</p></details>';
    } else {
      rows += '<div class="bk-block-policy">' +
        '<h3 class="bk-block-q">' + wcSpan(tenant, qKey, d[0]) + '</h3>' +
        '<p class="bk-block-a">' + wcSpanMultiline(tenant, aKey, d[1]) + '</p></div>';
    }
  }
  if (!rows && !editing) return '';
  return blockTitleHtml(tenant, id, type) + '<div class="bk-block-list">' + rows + '</div>';
}

/** Hours from the business schedule and a map of the business address. */
function hoursBlockHtml(tenant, id) {
  var editing = isWebDesignPreview();
  var hours = '';
  var rows = tenantShowBusinessHours(tenant) ? businessHoursWeeklyGroupedRows(tenant) : null;
  if (rows && rows.length) {
    hours = '<div class="bk-block-hours">' + rows.map(function (row) {
      return '<div class="bk-block-hours-row"><span>' + esc(row.label) + '</span>' +
        '<span' + (row.closed ? ' class="is-closed"' : '') + '>' + esc(row.time) + '</span></div>';
    }).join('') + '</div>';
  } else if (tenantShowBusinessHours(tenant) && tenantBusinessHoursTrimmed(tenant)) {
    hours = '<p class="bk-block-body">' + esc(tenantBusinessHoursTrimmed(tenant)).replace(/\n/g, '<br>') + '</p>';
  }
  var address = tenantStreetAddressText(tenant);
  var place = address ? '<p class="bk-block-address"><a href="' + esc(googleMapsSearchUrl(address)) + '" target="_blank" rel="noopener noreferrer">' +
    esc(address).replace(/\n/g, '<br>') + '</a></p>' : '';
  var map = address ? '<div class="bk-block-map"><iframe src="' + esc(googleMapsEmbedUrl(address)) +
    '" loading="lazy" referrerpolicy="no-referrer-when-downgrade" title="Map"></iframe></div>' : '';
  if (!hours && !address) {
    if (!editing) return '';
    hours = '<p class="bk-block-body bk-block-hint">Add your business hours and address in Settings, and they’ll show here.</p>';
  }
  return blockTitleHtml(tenant, id, 'hours') +
    '<div class="bk-block-hours-wrap"><div>' + hours + place + '</div>' + map + '</div>';
}

function blockInnerHtml(tenant, id, block) {
  if (block.type === 'text') return textBlockHtml(tenant, id, block);
  if (block.type === 'custom') return customBlockHtml(tenant, id, block);
  if (block.type === 'faq' || block.type === 'policies') return listBlockHtml(tenant, id, block, block.type);
  if (block.type === 'hours') return hoursBlockHtml(tenant, id);
  return '';
}

/** Templates with left-aligned headings start added sections on the left; the rest centered. */
var BLOCK_LEFT_THEMES = { 'blade-v1': 1, 'studio-12-v1': 1, 'stonecut-v1': 1 };

function blockAlign(tenant, block) {
  if (block.align === 'left' || block.align === 'center') return block.align;
  if (block.type === 'custom' && customLayout(block) === 'banner') return 'center';
  var theme = (tenant && (tenant.resolvedWebThemeId || resolvedWebThemeId(tenant))) || '';
  return BLOCK_LEFT_THEMES[theme] ? 'left' : 'center';
}

/** Page-order label: the kind of section plus its heading, so two FAQs can be told apart. */
function blockLabel(tenant, id, block) {
  var base = BLOCK_TYPES[block.type].label;
  var title = webCopyOverrideText(tenant, blockKey(id, 'title'), BLOCK_DEFAULT_TITLES[block.type] || '');
  if (!title || title === BLOCK_DEFAULT_TITLES[block.type]) return base;
  return base + ' · ' + (title.length > 24 ? title.slice(0, 23) + '…' : title);
}

function blockSectionHtml(tenant, id, block) {
  var inner = blockInnerHtml(tenant, id, block);
  if (!inner) return '';
  var cls = 'bk-block bk-block--' + esc(block.type) + (blockAlign(tenant, block) === 'center' ? ' bk-block--center' : '');
  var extra = '';
  if (block.type === 'custom') {
    var radius = { square: 1, soft: 1, round: 1 }[block.radius] ? block.radius : 'soft';
    var space = { tight: 1, normal: 1, roomy: 1 }[block.space] ? block.space : 'normal';
    var accent = /^#[0-9a-fA-F]{6}$/.test(String(block.accent || '')) ? block.accent : '';
    cls += ' bk-layout-' + customLayout(block);
    extra = ' data-bk-radius="' + radius + '" data-bk-space="' + space + '"' + (accent ? ' style="--bk-block-accent:' + accent + '"' : '');
  }
  return '<section class="' + cls + '"' + extra + ' data-bk-block="' + esc(id) +
    '" data-bk-surface-key="block.' + esc(id) +
    '" data-bk-block-type="' + esc(block.type) + '"><div class="bk-block-inner">' + inner + '</div></section>';
}

/** Added sections for one page, as page-section entries ({ id, label, html }). */
function pageBlockSections(tenant, pageId) {
  var all = tenant && tenant.webBlocks;
  if (!all || typeof all !== 'object') return [];
  return Object.keys(all).filter(function (id) {
    var b = all[id];
    return /^blk-[a-z0-9]{1,24}$/.test(id) && b && BLOCK_TYPES[b.type] && (b.page || 'home') === pageId;
  }).map(function (id) {
    var b = all[id];
    return { id: id, label: blockLabel(tenant, id, b), html: blockSectionHtml(tenant, id, b) };
  });
}

/**
 * Web editor: re-renders added sections from unsaved changes. Replaces, adds, or removes each
 * section in place, then the editor re-applies the page order. Returns true when it ran.
 */
function previewPageBlocks(payload) {
  var base = window.__bkBlocksTenant;
  if (!base || !payload) return false;
  var tenant = Object.assign({}, base, {
    webBlocks: payload.webBlocks || {},
    webSectionPhotos: payload.webSectionPhotos || base.webSectionPhotos || {},
    webCopyOverrides: payload.webCopyOverrides || base.webCopyOverrides || {}
  });
  window.__bkBlocksTenant = tenant;
  var pageId = payload.page || 'home';
  var existing = [].slice.call(document.querySelectorAll('[data-bk-section^="blk-"]'));
  var wanted = {};
  pageBlockSections(tenant, pageId).forEach(function (s) { wanted[s.id] = s; });
  existing.forEach(function (el) {
    if (!wanted[el.getAttribute('data-bk-section')]) el.parentNode.removeChild(el);
  });
  var sections = [].slice.call(document.querySelectorAll('[data-bk-section]'));
  if (!sections.length) return false;
  var last = sections[sections.length - 1];
  Object.keys(wanted).forEach(function (id) {
    var s = wanted[id];
    var holder = document.createElement('div');
    var photo = sectionPhotoFor(tenant, id);
    holder.innerHTML = s.html ? stampPageSection(photo ? wrapSectionWithPhoto(s.html, photo) : s.html, s, false) : '';
    var fresh = holder.firstElementChild;
    var old = document.querySelector('[data-bk-section="' + id + '"]');
    if (old && fresh) {
      if (old.hasAttribute('data-bk-section-hidden')) fresh.setAttribute('data-bk-section-hidden', '1');
      if (old.hasAttribute('data-bk-design-selected')) fresh.setAttribute('data-bk-design-selected', '1');
      old.parentNode.replaceChild(fresh, old);
    } else if (old) {
      old.parentNode.removeChild(old);
    } else if (fresh) {
      last.parentNode.insertBefore(fresh, last.nextSibling);
      last = fresh;
    }
  });
  [].forEach.call(document.querySelectorAll('[data-bk-section]'), function (el) {
    placeTextBoxesIn(el, tenant, el.getAttribute('data-bk-section'));
  });
  alignTextBoxes();
  return true;
}

/* Text boxes placed anywhere inside a section: tenant.webBlocks entries
   { type: 'inline', page, section, index, align }. `index` counts the section's own items (0 = first).
   Their words are webCopyOverrides wc.block.{id}.body; an empty box never shows on the live site. */
function textBoxesFor(tenant, sectionId) {
  var all = tenant && tenant.webBlocks;
  if (!all || typeof all !== 'object') return [];
  return Object.keys(all).filter(function (id) {
    var b = all[id];
    return /^blk-[a-z0-9]{1,24}$/.test(id) && b && b.type === 'inline' && textBoxHome(b.section) === sectionId;
  }).map(function (id) {
    // A box moved here from another template's section goes at the end; its saved spot is untouched.
    var moved = all[id].section !== sectionId;
    return {
      id: id, index: moved ? 999 : (parseInt(all[id].index, 10) || 0), align: all[id].textAlign,
      anchor: moved ? '' : String(all[id].anchor || ''), pos: all[id].pos === 'before' ? 'before' : 'after'
    };
  }).sort(function (a, b) { return a.index - b.index || (a.id < b.id ? -1 : 1); });
}

/** Closest matching section, in order, for templates that don't have the one a box was saved in. */
var TEXT_BOX_NEAREST = {
  promo: ['book', 'info', 'about', 'location'], book: ['info', 'promo', 'location'],
  info: ['location', 'book', 'promo'], location: ['info', 'book', 'promo'],
  about: ['philosophy', 'promo'], philosophy: ['about', 'promo'],
  featured: ['gallery', 'services', 'about'], gallery: ['featured', 'about'],
  services: ['featured', 'about'], process: ['services', 'about'], shop: ['featured', 'gallery', 'services'],
  reviews: ['about']
};

/** Which section on the page shows a box saved in `id`. Deleted added sections are not replaced. */
function textBoxHome(id) {
  var present = window.__bkSectionIds;
  if (!present || present.indexOf(id) !== -1 || /^blk-/.test(id)) return id;
  var near = (TEXT_BOX_NEAREST[id] || []).filter(function (n) { return present.indexOf(n) !== -1; })[0];
  return near || present[0];
}

/* Side-by-side layouts: boxes go inside a text column, never between the columns or inside a picture. */
var TEXT_BOX_COLUMNS = '.blade-info-half,.stonecut-info-card,.stonecut-about-copy,.classic-about-copy,.s12-phil-copy,.s12-info-half:not(.s12-info-map)';
var TEXT_BOX_MEDIA = '.stonecut-about-media,.classic-about-media,.s12-phil-media,.s12-info-map';

/** The element whose children are the section's items: single wrappers are stepped through. */
function textBoxContainer(section) {
  return textBoxStepIn(section.querySelector('.bk-sec-photo-body') || section);
}

function textBoxStepIn(el) {
  for (;;) {
    var kids = textBoxItems(el);
    if (kids.length !== 1 || !kids[0].children.length || !/^(DIV|SECTION)$/.test(kids[0].tagName) ||
        kids[0].hasAttribute('data-edit-key') || kids[0].classList.contains('bk-tbox-stack')) return el;
    el = kids[0];
  }
}

function textBoxItems(container) {
  return [].filter.call(container.children, function (k) {
    return !k.hasAttribute('data-bk-tbox') && !k.classList.contains('bk-tbox-spot') && !k.classList.contains('bk-color-band-hit');
  });
}

/** Every place-able item in the section, looking inside text columns. */
function textBoxAllItems(section) {
  var all = [];
  textBoxItems(textBoxContainer(section)).forEach(function (item) {
    if (item.matches(TEXT_BOX_MEDIA)) return;
    if (!item.matches(TEXT_BOX_COLUMNS)) { all.push(item); return; }
    all = all.concat(textBoxItems(textBoxStepIn(item)));
  });
  return all;
}

function textBoxIsButton(el) {
  return el.classList.contains('bk-tbox-stack') || el.hasAttribute('data-cta-key') || el.tagName === 'A' || el.tagName === 'BUTTON';
}

/** What a box remembers it sits under or above: the item's button or text key. */
function textBoxItemKey(el) {
  var own = el.getAttribute('data-cta-key') || el.getAttribute('data-edit-key');
  if (own) return own;
  var inside = [].filter.call(el.querySelectorAll('[data-cta-key],[data-edit-key]'), function (n) {
    return !n.closest('[data-bk-tbox]');
  })[0];
  if (inside) return inside.getAttribute('data-cta-key') || inside.getAttribute('data-edit-key');
  // Grids and the like carry no key of their own; name them so boxes can still hold on to them.
  if (el.classList.contains('bk-home-shop')) return 'shopGrid';
  return el.classList.length ? 'el:' + el.classList[0] : '';
}

/** A button and the boxes around it travel together, so layouts that move the button move them too. */
function textBoxStack(item) {
  if (item.classList.contains('bk-tbox-stack')) return item;
  var stack = document.createElement('div');
  stack.className = 'bk-tbox-stack';
  item.parentNode.insertBefore(stack, item);
  stack.appendChild(item);
  return stack;
}

/** Undoes `textBoxStack` for stacks that no longer hold a box or a spot. */
function textBoxUnstack(section) {
  [].forEach.call(section.querySelectorAll('.bk-tbox-stack'), function (stack) {
    if (stack.querySelector('[data-bk-tbox], .bk-tbox-spot')) return;
    while (stack.firstChild) stack.parentNode.insertBefore(stack.firstChild, stack);
    stack.parentNode.removeChild(stack);
  });
}

/** Puts one box where it belongs: `anchor` is an item's key, 'photo' (under it) or 'end' (full width). */
function textBoxInsert(section, node, where) {
  if (where.anchor === 'end') { section.appendChild(node); return; }
  if (where.anchor === 'photo') { (section.querySelector('.bk-sec-photo') || section).appendChild(node); return; }
  var items = textBoxAllItems(section);
  var at = -1;
  for (var i = 0; where.anchor && i < items.length; i++) {
    if (textBoxItemKey(items[i]) === where.anchor) { at = i; break; }
  }
  if (at === -1) {
    // The item isn't on this template or layout any more: fall back to its place in the order.
    var near = items[where.index];
    if (near) near.parentNode.insertBefore(node, near);
    else textBoxContainer(section).appendChild(node);
    return;
  }
  var item = items[at];
  if (textBoxIsButton(item)) {
    var stack = textBoxStack(item);
    var button = [].filter.call(stack.children, function (k) { return textBoxIsButton(k); })[0];
    stack.insertBefore(node, where.pos === 'before' ? button : null);
    return;
  }
  var next = items[at + 1] && items[at + 1].parentNode === item.parentNode ? items[at + 1] : null;
  item.parentNode.insertBefore(node, where.pos === 'before' ? item : next);
}

/** A box lines up with the text it sits by: left, centered or right, whichever that text is (unless a side was chosen). */
function alignTextBoxes() {
  [].forEach.call(document.querySelectorAll('.bk-tbox'), function (box) {
    var ref = box.previousElementSibling;
    while (ref && (ref.hasAttribute('data-bk-tbox') || ref.classList.contains('bk-tbox-spot'))) ref = ref.previousElementSibling;
    var shown = window.getComputedStyle(ref || box.parentNode).textAlign;
    var side = shown === 'center' ? 'center' : (shown === 'right' || shown === 'end' ? 'right' : 'left');
    if (box.getAttribute('data-bk-tbox-side') !== side) box.setAttribute('data-bk-tbox-side', side);
  });
}

/** Removes and re-adds a section's text boxes. */
function placeTextBoxesIn(section, tenant, sectionId) {
  [].forEach.call(section.querySelectorAll('[data-bk-tbox]'), function (n) { n.parentNode.removeChild(n); });
  textBoxUnstack(section);
  textBoxesFor(tenant, sectionId).forEach(function (box) {
    var node = document.createElement('div');
    var align = box.align === 'left' || box.align === 'right' || box.align === 'center' ? box.align : '';
    node.className = 'bk-tbox' + (align ? ' bk-tbox--' + align : '');
    node.setAttribute('data-bk-tbox', box.id);
    node.innerHTML = '<div class="bk-tbox-text">' + wcSpanMultiline(tenant, blockKey(box.id, 'body'), '') + '</div>';
    textBoxInsert(section, node, box);
  });
}

function htmlWithTextBoxes(html, tenant, sectionId) {
  if (!textBoxesFor(tenant, sectionId).length) return html;
  var holder = document.createElement('div');
  holder.innerHTML = html;
  if (!holder.firstElementChild) return html;
  placeTextBoxesIn(holder.firstElementChild, tenant, sectionId);
  return holder.innerHTML;
}

/** The web editor's design bridge uses the same rules for its placement spots. */
var textBoxTools = {
  container: textBoxContainer, items: textBoxAllItems, key: textBoxItemKey, columns: TEXT_BOX_COLUMNS,
  isButton: textBoxIsButton, stack: textBoxStack, unstack: textBoxUnstack
};
