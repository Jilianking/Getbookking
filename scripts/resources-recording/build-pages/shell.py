# Pulls the site's nav + footer from messaging.html, makes links absolute, and wraps page bodies.
import re, sys, pathlib
SITE = pathlib.Path(__file__).resolve().parents[3] / "web" / "marketing"
src = (SITE / "messaging.html").read_text()
nav = src[src.index("  <nav>"):src.index("  <main>")]
footer = src[src.index("  <footer>"):src.index("  </footer>") + len("  </footer>")]
scripts = src[src.index('  <script src="https://www.gstatic.com/firebasejs'):src.index("</body>")]

def absolutize(html):
    html = re.sub(r'(href|src)="(?!https?:|/|#|mailto:)([^"]+)"', lambda m: f'{m.group(1)}="/{m.group(2)}"', html)
    html = html.replace('href="/index.html#', 'href="/#').replace('href="/index.html"', 'href="/"')
    html = re.sub(r'href="/([a-z0-9-]+)\.html(#[^"]*)?"', lambda m: f'href="/{m.group(1)}{m.group(2) or ""}"', html)
    return html

nav, footer, scripts = absolutize(nav), absolutize(footer), absolutize(scripts)
# Resources link in the footer Support column.
footer = footer.replace('<li><a href="/contact">Get help</a></li>', '<li><a href="/resources">Resources</a></li>\n            <li><a href="/contact">Get help</a></li>')

def page(path, title, desc, canonical, body, extra_head=""):
    html = f'''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <meta name="apple-itunes-app" content="app-id=6785088401" />
  <script src="/assets/gtm-events.js?v=3"></script>
  <script src="/assets/cookie-consent.js?v=6"></script>
  <title>{title}</title>
  <meta name="description" content="{desc}" />
  <link rel="canonical" href="https://getbookking.com{canonical}" />
  <meta property="og:type" content="website" />
  <meta property="og:site_name" content="Get Bookking" />
  <meta property="og:title" content="{title}" />
  <meta property="og:description" content="{desc}" />
  <meta property="og:url" content="https://getbookking.com{canonical}" />
  <meta property="og:image" content="https://getbookking.com/assets/brand/logo-dark-512.png" />
  <meta name="twitter:card" content="summary" />
  <meta name="twitter:title" content="{title}" />
  <meta name="twitter:description" content="{desc}" />
  <link rel="icon" type="image/png" sizes="32x32" href="/assets/brand/favicon-32.png?v=13" />
  <link rel="icon" type="image/png" sizes="128x128" href="/assets/brand/favicon-128.png?v=13" />
  <link rel="apple-touch-icon" sizes="256x256" href="/assets/brand/favicon-256.png?v=13" />
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=Instrument+Serif:ital@0;1&family=DM+Sans:opsz,wght@9..40,300;9..40,400;9..40,500;9..40,600&display=swap" rel="stylesheet" />
  <link rel="stylesheet" href="/assets/legal.css" />
  <link rel="stylesheet" href="/assets/footer.css?v=5" />
  <link rel="stylesheet" href="/assets/nav.css?v=31" />
  <link rel="stylesheet" href="/assets/resources.css?v=24" />{extra_head}
</head>
<body>

{nav}
{body}

{footer}

{scripts}  <script src="/assets/resources.js?v=11"></script>
</body>
</html>
'''
    out = SITE / path
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(html)
    print("wrote", out.relative_to(SITE))
