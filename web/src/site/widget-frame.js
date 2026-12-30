/**
 * The booking page inside the widget on another website (/{slug}/appointments, see web/marketing/widget.js).
 * Only the booking form is shown. Colors and the header come from the shop's Design → Look choices.
 */
function isWidgetFrame() {
  return /(?:^|\/)appointments(?:\/pay)?\/?$/.test(location.pathname || '');
}

/** The owner's choices under Design → Look, saved on the shop. A value in the address wins. */
var widgetPrefs = {};

function applyWidgetLook(tenant) {
  widgetPrefs = (tenant && tenant.bookingWidget) || {};
  var accent = String(widgetParam('accent') || widgetPrefs.calendarColor || widgetPrefs.color || '').replace('#', '');
  if (/^[0-9a-fA-F]{6}$/.test(accent)) applyWidgetAccent(accent);
  applyWidgetBackground(tenant);
}

function widgetParam(name) {
  return new URLSearchParams(location.search || '').get(name) || '';
}

function widgetMix(hex, other, amount) {
  return '#' + [1, 3, 5].map(function(i) {
    var v = Math.round(parseInt(hex.substr(i, 2), 16) * (1 - amount) + parseInt(other.substr(i, 2), 16) * amount);
    return (v < 16 ? '0' : '') + v.toString(16);
  }).join('');
}

/**
 * ?bg=RRGGBB sets the popup's background to match the owner's website. It replaces the theme's
 * colors on the loaded shop, so every color the page works out follows from it.
 */
function applyWidgetBackground(tenant) {
  var raw = String(widgetParam('bg') || widgetPrefs.bg || '').replace('#', '');
  if (!/^[0-9a-fA-F]{6}$/.test(raw)) return;
  var bg = '#' + raw;
  var light = parseInt(raw.substr(0, 2), 16) * 0.299 + parseInt(raw.substr(2, 2), 16) * 0.587 + parseInt(raw.substr(4, 2), 16) * 0.114 > 150;
  var ink = light ? '#1a1a1a' : '#f5f5f5';
  var card = widgetMix(bg, '#ffffff', light ? 0.6 : 0.07);
  ['backgroundColor', 'featuredWorkBackgroundColor', 'galleryPageBackgroundColor', 'aboutSectionBackgroundColor']
    .forEach(function(k) { tenant[k] = bg; });
  ['textColor', 'featuredWorkTextColor', 'galleryPageTextColor', 'aboutSectionTextColor']
    .forEach(function(k) { tenant[k] = ink; });
  tenant.cardSurfaceColor = card;
  tenant.bookingFormCardBackgroundColor = card;
  delete tenant.webSurfaceColors;
  delete tenant.webSurfaceGradients;
  delete tenant.webTextColors;
}

/** Shop logo and name above the form. ?logo=0 and ?name=0 turn each off. */
function paintWidgetHeader(tenant) {
  var root = document.getElementById('root');
  if (!root || document.getElementById('bk-widget-head')) return;
  var logo = widgetParam('logo') === '0' || widgetPrefs.showLogo === false ? '' : String(tenant.logoUrl || '').trim();
  var name = widgetParam('name') === '0' || widgetPrefs.showName === false ? '' : String(tenantSiteDisplayName(tenant, '') || '').trim();
  if (!/^https:\/\//.test(logo)) logo = '';
  if (!logo && !name) return;
  var head = document.createElement('header');
  head.id = 'bk-widget-head';
  if (logo) {
    var img = document.createElement('img');
    img.src = logo;
    img.alt = name ? '' : String(tenantSiteDisplayName(tenant, 'Logo'));
    head.appendChild(img);
  }
  if (name) {
    var title = document.createElement('h1');
    title.textContent = name;
    head.appendChild(title);
  }
  root.parentNode.insertBefore(head, root);
}

/** The deposit page must stay inside the frame: other pages refuse to be framed. */
function widgetPayUrl(tenant, payUrl) {
  var query = new URLSearchParams(String(payUrl).split('?')[1] || '');
  // Keep the owner's colors and header choices on the deposit page.
  ['accent', 'bg', 'name', 'logo'].forEach(function(k) { if (widgetParam(k)) query.set(k, widgetParam(k)); });
  query = query.toString();
  var base = location.pathname.replace(/\/(pay\/?)?$/, '');
  return location.origin + base + '/pay' + (query ? '?' + query : '');
}

function startWidgetFrame() {
  document.documentElement.classList.add('bk-widget');

  // Links lead to the shop's full site, which cannot load in a frame, so they open a new tab.
  document.addEventListener('click', function(e) {
    var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
    if (!a || (a.getAttribute('href') || '').charAt(0) === '#') return;
    a.target = '_blank';
    a.rel = 'noopener';
  }, true);

}

function applyWidgetAccent(hex) {
  var rgb = [0, 2, 4].map(function(i) { return parseInt(hex.substr(i, 2), 16); });
  var ink = rgb[0] * 0.299 + rgb[1] * 0.587 + rgb[2] * 0.114 > 160 ? '#000000' : '#ffffff';
  var style = document.createElement('style');
  // Set on every element so it wins over the theme colors the shop's page sets further down.
  style.textContent = 'html.bk-widget body,html.bk-widget body *{--bk-accent:#' + hex + ' !important;--bk-accent-hover:#' + hex +
    ' !important;--bk-accent-fg:' + ink + ' !important}';
  document.head.appendChild(style);
}
