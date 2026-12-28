# Docs-style sidebar for the Resources hub and guides (like Stripe docs).
# Pages are queued while pages.py runs; flush() reads every guide's section titles
# from the built bodies, then writes each page with the sidebar around it.
import re
import shell

_QUEUE = []


def page(path, title, desc, canonical, body, extra_head=""):
    _QUEUE.append((path, title, desc, canonical, body, extra_head))


def _ic(d):
    return ('<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" '
            f'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">{d}</svg>')


ICONS = {
    "home": _ic('<path d="M4 10.5 12 4l8 6.5V20a1 1 0 0 1-1 1h-4.5v-6h-5v6H5a1 1 0 0 1-1-1z"/>'),
    "messages": _ic('<path d="M20 15a2 2 0 0 1-2 2H8l-4 4V6a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2z"/>'),
    "payments": _ic('<rect x="3" y="5.5" width="18" height="13" rx="2.5"/><path d="M3 10h18M7 15h3"/>'),
    "bookings": _ic('<rect x="3.5" y="5" width="17" height="15" rx="2.5"/><path d="M3.5 9.5h17M8 3v4M16 3v4"/>'),
    "website": _ic('<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c2.5 2.6 3.5 5.4 3.5 8.5s-1 5.9-3.5 8.5c-2.5-2.6-3.5-5.4-3.5-8.5s1-5.9 3.5-8.5z"/>'),
    "team": _ic('<circle cx="9" cy="8.5" r="3"/><path d="M3.5 19a5.5 5.5 0 0 1 11 0"/><circle cx="17" cy="9.5" r="2.4"/><path d="M15.5 14.2A4.5 4.5 0 0 1 21 18.5"/>'),
    "clients": _ic('<rect x="4" y="3.5" width="16" height="17" rx="2.5"/><circle cx="12" cy="10" r="2.8"/><path d="M7.5 17a4.5 4.5 0 0 1 9 0"/>'),
    "insights": _ic('<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>'),
    "demo": _ic('<rect x="3.5" y="5" width="17" height="15" rx="2.5"/><path d="M3.5 9.5h17M8 3v4M16 3v4M9 14.5l2 2 4-4"/>'),
    "mail": _ic('<rect x="3" y="5.5" width="18" height="13" rx="2.5"/><path d="m4 7 8 6 8-6"/>'),
}
CHEV = ('<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" '
        'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m9 6 6 6-6 6"/></svg>')
MENU = ('<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" '
        'stroke-linecap="round" aria-hidden="true"><path d="M4 7h16M4 12h16M4 17h16"/></svg>')
SEARCH = ('<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" '
          'stroke-linecap="round" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"/><path d="M15.5 15.5 20 20"/></svg>')
CLOSE = ('<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" '
         'stroke-linecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6 6 18"/></svg>')

# Order and names in the sidebar. Sections come from each built page.
GUIDES = [
    ("messages", "Messages", "/resources/messages"),
    ("payments", "Payments", "/resources/payments"),
    ("bookings", "Bookings &amp; calendar", "/resources/bookings"),
    ("website", "Website builder", "/resources/website"),
    ("team", "Team &amp; payouts", "/resources/team"),
]
SOON = []

# Button that opens the sidebar on phones; pages put it in their sticky bar.
OPEN_BTN = (f'<button type="button" class="rs-side-open" aria-controls="rsSide" aria-expanded="false">{MENU}'
            '<span class="rs-side-open-t">All guides</span></button>')


def _sections(body):
    return re.findall(r'<section class="rs-step" id="([^"]+)".*?<h2>(.*?)</h2>', body, re.S)


def _sidebar(current, sections_by_guide):
    rows = []
    for key, name, href in GUIDES:
        cur = key == current
        secs = sections_by_guide.get(key, [])
        items = "".join(
            f'<li><a href="{"" if cur else href}#{sid}"{(' data-sec="' + sid + '"') if cur else ""}>{label}</a></li>'
            for sid, label in secs)
        cls = " is-cur is-open" if cur else ""
        aria_cur = ' aria-current="page"' if cur else ""
        expanded = "true" if cur else "false"
        plain = name.replace("&amp;", "and")
        rows.append(
            f'<div class="rs-side-guide{cls}" data-guide="{key}">'
            f'<div class="rs-side-row"><a class="rs-side-link" href="{href}"{aria_cur}>{ICONS[key]}<span>{name}</span></a>'
            f'<button type="button" class="rs-side-tog" aria-expanded="{expanded}" aria-label="Show sections in {plain}">{CHEV}</button></div>'
            f'<ul class="rs-side-secs">{items}</ul></div>')
    soon = "".join(f'<div class="rs-side-soon"><span>{s}</span><em>Soon</em></div>' for s in SOON)
    if soon:
        soon = '<p class="rs-side-lbl">Coming soon</p>' + soon
    home_cur = ' aria-current="page"' if current == "hub" else ""
    return f'''
    <aside class="rs-side" id="rsSide" aria-label="All guides">
      <div class="rs-side-head"><span>Resources</span><button type="button" class="rs-side-close" aria-label="Close menu">{CLOSE}</button></div>
      <label class="rs-side-search">{SEARCH}<input type="search" id="rsSideSearch" placeholder="Search guides" aria-label="Search guides" autocomplete="off" /></label>
      <nav class="rs-side-nav">
        <a class="rs-side-link rs-side-home" href="/resources"{home_cur}>{ICONS["home"]}<span>All resources</span></a>
        <p class="rs-side-lbl">Guides</p>
        {"".join(rows)}
        <p class="rs-side-empty">No guides match.</p>
        {soon}
        <p class="rs-side-lbl">Help</p>
        <a class="rs-side-link" href="https://calendar.app.google/fkwfFsgPNhmG3C2a9" target="_blank" rel="noopener">{ICONS["demo"]}<span>Book a demo</span></a>
        <a class="rs-side-link" href="/contact">{ICONS["mail"]}<span>Contact support</span></a>
      </nav>
    </aside>
    <div class="rs-side-scrim" hidden></div>'''


def flush():
    by_canon = {canon: body for _, _, _, canon, body, _ in _QUEUE}
    sections = {key: _sections(by_canon.get(href, "")) for key, _, href in GUIDES}
    for path, title, desc, canon, body, extra in _QUEUE:
        current = next((k for k, _, h in GUIDES if h == canon), "hub")
        start = '<main class="rs" data-platform="ios">'
        assert body.startswith(start) and body.rstrip().endswith("</main>"), path
        inner = body[len(start):body.rstrip().rfind("</main>")]
        body = (f'<main class="rs rs-docs" data-platform="ios" data-guide="{current}">{_sidebar(current, sections)}\n'
                f'    <div class="rs-docs-main">{inner}    </div>\n  </main>')
        shell.page(path, title, desc, canon, body, extra)
