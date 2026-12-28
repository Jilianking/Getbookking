import sys, json
sys.path.insert(0, __file__.rsplit("/", 1)[0])
from sidebar import page, flush, OPEN_BTN

R = "/assets/resources/"
CLIP_V = "?v=2"  # bump after re-rendering clips so browsers fetch the new files
IPHONE_SVG = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><rect x="6.5" y="2.5" width="11" height="19" rx="2.6"/><path d="M10.5 18.5h3" stroke-linecap="round"/></svg>'
WEB_SVG = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><rect x="2.5" y="4" width="19" height="13" rx="2"/><path d="M8 20.5h8M12 17v3.5" stroke-linecap="round"/></svg>'
REPLAY = '<button type="button" class="rs-replay" aria-label="Play this demo again"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true"><path d="M3.5 12a8.5 8.5 0 1 0 2.5-6"/><path d="M3.5 4v5h5"/></svg>Replay</button>'
SEARCH_SVG = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"/><path d="M15.5 15.5 20 20"/></svg>'


def switch():
    return (f'<div class="rs-switch" role="group" aria-label="Show steps for">'
            f'<button type="button" data-platform="ios" aria-pressed="true">{IPHONE_SVG}iPhone</button>'
            f'<button type="button" data-platform="web" aria-pressed="false">{WEB_SVG}Web</button></div>')


def ios_clip(name, alt, zoom=None):
    z = f" data-zoom='{json.dumps(zoom)}'" if zoom else ""
    return f'''<div class="rs-demo" data-only="ios">
            <div class="rs-stage rs-stage--ios" data-demo>
              <div class="rs-phone"><div class="rs-phone-screen">
                <video muted loop playsinline preload="none" poster="{R}{name}.jpg{CLIP_V}" data-src="{R}{name}.mp4{CLIP_V}"{z} aria-label="{alt}"></video>
              </div></div>
              {REPLAY}
            </div>
          </div>'''


def web_clip(name, alt, url):
    return f'''<div class="rs-demo" data-only="web">
            <div class="rs-stage rs-stage--web" data-demo>
              <div class="rs-browser">
                <div class="rs-browser-bar"><span class="rs-browser-dots"><i></i><i></i><i></i></span><span class="rs-browser-url">{url}</span></div>
                <div class="rs-browser-view"><video muted loop playsinline preload="none" poster="{R}{name}.jpg{CLIP_V}" data-src="{R}{name}.mp4{CLIP_V}" aria-label="{alt}"></video></div>
              </div>
              {REPLAY}
            </div>
          </div>'''


def ios_mock(file, alt):
    return f'''<div class="rs-demo" data-only="ios">
            <div class="rs-stage rs-stage--ios" data-demo>
              <div class="rs-phone"><div class="rs-phone-screen"><span class="rs-phone-island"></span>
                <iframe data-src="/resources/demos/{file}" width="390" height="844" title="{alt}" loading="lazy" tabindex="-1" aria-hidden="true"></iframe>
              </div></div>
              {REPLAY}
            </div>
            <p class="rs-demo-cap">Illustrated demo with sample conversations</p>
          </div>'''


def web_mock(file, alt, url):
    return f'''<div class="rs-demo" data-only="web">
            <div class="rs-stage rs-stage--web" data-demo>
              <div class="rs-browser">
                <div class="rs-browser-bar"><span class="rs-browser-dots"><i></i><i></i><i></i></span><span class="rs-browser-url">{url}</span></div>
                <div class="rs-browser-view"><iframe data-src="/resources/demos/{file}" width="1280" height="800" title="{alt}" loading="lazy" tabindex="-1" aria-hidden="true"></iframe></div>
              </div>
              {REPLAY}
            </div>
            <p class="rs-demo-cap">Illustrated demo with sample conversations</p>
          </div>'''


CHEVRON = '<svg class="rs-ht-chev" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m6 9 6 6 6-6"/></svg>'


def ht_ios(name, alt):
    if not name:
        return ''
    return f'''<div class="rs-ht-demo" data-only="ios"><div class="rs-stage rs-stage--ios rs-stage--sm" data-demo>
                <div class="rs-phone"><div class="rs-phone-screen"><video muted loop playsinline preload="none" poster="{R}{name}.jpg{CLIP_V}" data-src="{R}{name}.mp4{CLIP_V}" aria-label="{alt}"></video></div></div>
                {REPLAY}</div></div>'''


def ht_web(name, alt):
    if not name:
        return '<div class="rs-ht-soon rs-ht-soon--web" data-only="web">Web recording coming soon</div>'
    return f'''<div class="rs-ht-demo" data-only="web"><div class="rs-stage rs-stage--web rs-stage--sm" data-demo>
                <div class="rs-browser"><div class="rs-browser-view"><video muted loop playsinline preload="none" poster="{R}{name}.jpg{CLIP_V}" data-src="{R}{name}.mp4{CLIP_V}" aria-label="{alt}"></video></div></div>
                {REPLAY}</div></div>'''


def howtos(items):
    """items: dicts with id, title, ios, web, optional new, note, ios_clip, web_clip."""
    rows = []
    for it in items:
        tag = ""  # no "New" badges anywhere on Resources
        note = f'<p class="rs-ht-note">{it["note"]}</p>' if it.get("note") else ""
        rows.append(f'''
            <details class="rs-ht-item" id="{it["id"]}">
              <summary><span class="rs-ht-name">{it["title"]}</span>{tag}{CHEVRON}</summary>
              <div class="rs-ht-body">
                <div class="rs-ht-text"><p data-only="ios">{it["ios"]}</p><p data-only="web">{it["web"]}</p>{note}</div>
                <div class="rs-ht-clip">{ht_ios(it.get("ios_clip"), it["title"] + " on iPhone")}{ht_web(it.get("web_clip"), it["title"] + " on the web")}</div>
              </div>
            </details>''')
    return f'''
        <div class="rs-ht rs-reveal">
          <h3 class="rs-ht-head">More how-tos</h3>
          <div class="rs-ht-list">{"".join(rows)}
          </div>
        </div>'''


def step(sid, num, title, lead, ios_steps, web_steps, demos, tip="", more=None, extra=""):
    li = lambda xs: "".join(f"<li><span>{x}</span></li>" for x in xs)
    tip_html = f'<p class="rs-tip">{tip}</p>' if tip else ""
    more_html = howtos(more) if more else ""
    return f'''
    <section class="rs-step" id="{sid}">
      <div class="rs-wrap">
        <header class="rs-step-head rs-reveal">
          <span class="rs-step-num">{num}</span>
          <h2>{title}</h2>
          <p>{lead}</p>
        </header>{extra}
        <div class="rs-step-body rs-reveal">
          <div class="rs-how">
            <h3><span data-only="ios">On iPhone</span><span data-only="web">On the web</span></h3>
            <ol data-only="ios">{li(ios_steps)}</ol>
            <ol data-only="web">{li(web_steps)}</ol>
            {tip_html}
          </div>
          {demos}
        </div>{more_html}
      </div>
    </section>'''


def guide_hero(crumb, title, lead, pills):
    # Section links live in the sidebar now; `pills` is kept so callers don't change.
    return f'''
    <section class="rs-hero rs-hero--guide">
      <div class="rs-wrap">
        <p class="rs-crumbs"><a href="/resources">Resources</a> &nbsp;/&nbsp; {crumb}</p>
        <p class="rs-eyebrow">Guide</p>
        <h1>{title}</h1>
        <p class="rs-hero-lead">{lead}</p>
      </div>
    </section>
    <div class="rs-bar">
      <div class="rs-bar-inner">
        {OPEN_BTN}
        {switch()}
      </div>
    </div>'''


def next_band(title, text, href, label):
    return f'''
    <section class="rs-section">
      <div class="rs-wrap">
        <div class="rs-next rs-reveal">
          <div><h2>{title}</h2><p>{text}</p></div>
          <div class="rs-next-actions">
            <a class="rs-btn rs-btn--light" href="{href}">{label} &rarr;</a>
            <a class="rs-btn rs-btn--ghost" href="/resources">All guides</a>
          </div>
        </div>
      </div>
    </section>'''


# ---------------------------------------------------------------- How-tos
PAY_TAKE_MORE = [
    dict(id="tip", ios_clip="ios-ht-tip", web_clip="web-ht-tip", title="Add a tip",
         ios="After you enter the amount for Tap to Pay or a manual payment, hand the phone to the client. They pick 15%, 20%, 25%, Custom or No tip.",
         web="In <b>Take a payment</b>, pick a tip from the <b>Tip</b> menu, or leave it on <b>No tip</b>. Clients paying by link can add a tip on the pay page.",
         note="Tips go to the person who did the service. You can turn tips off or change the choices in Payment settings."),
]
# ---------------------------------------------------------------- Messages guide
def num_web_shot(file, alt, url):
    """Web screenshot in a browser frame for the one-card sections (shown in Web mode)."""
    return (f'<div class="rs-num-web" data-only="web"><div class="rs-browser"><div class="rs-browser-bar">'
            f'<div class="rs-browser-dots"><i></i><i></i><i></i></div><div class="rs-browser-url">{url}</div></div>'
            f'<div class="rs-browser-view"><img src="/assets/resources/{file}" alt="{alt}" loading="lazy" decoding="async" /></div></div></div>')


# Section 2 of the Messages guide: connecting Instagram.
MSG_IG_CONNECT = '''
    <section class="rs-step" id="connect-instagram">
      <div class="rs-wrap">
        <header class="rs-step-head rs-reveal">
          <span class="rs-step-num">2</span>
          <h2>Connect Instagram</h2>
          <p>Connect your shop&rsquo;s Instagram and new DMs show up in Messages next to your texts.</p>
        </header>
        <div class="rs-num rs-reveal">
          <div class="rs-num-text">
            <ol class="rs-num-list" data-only="ios">
              <li>Start your paid plan. During the free trial, Instagram is off.</li>
              <li>Make sure your Instagram is a professional account (business or creator).</li>
              <li>In the iPhone app, open <b>Messages</b>, tap <b>&middot;&middot;&middot;</b>, then <b>Settings</b>.</li>
              <li>Under <b>Instagram</b>, tap <b>Connect Instagram</b> and sign in.</li>
              <li>Your Instagram handle shows there once it&rsquo;s connected.</li>
            </ol>
            <ol class="rs-num-list" data-only="web">
              <li>Start your paid plan under <b>Billing</b>. During the free trial, Instagram is off.</li>
              <li>Make sure your Instagram is a professional account (business or creator).</li>
              <li>Click <b>Messages</b> in the left sidebar, then <b>Messaging settings</b>.</li>
              <li>Under <b>Instagram</b>, click <b>Connect Instagram</b> and sign in.</li>
              <li>Your Instagram handle shows there once it&rsquo;s connected.</li>
            </ol>
            <p class="rs-num-fine">Clients message you first. You can reply for 24 hours after their last message.</p>
          </div>
          <div class="rs-num-shot" data-only="ios"><img src="/assets/resources/ios-instagram-settings.jpg" alt="Instagram in Messaging settings in the iPhone app" loading="lazy" decoding="async" /></div>
          @@IGWEB@@
        </div>
      </div>
    </section>'''

# Section 1 of the Messages guide: getting a texting number, with a plan switch.
MSG_NUMBER = '''
    <section class="rs-step" id="number">
      <div class="rs-wrap">
        <header class="rs-step-head rs-reveal">
          <span class="rs-step-num">1</span>
          <h2>Get your texting number</h2>
          <p>Your shop gets its own local number for texting clients. Clients see this number, not your personal phone, and every reply comes back to Messages.</p>
        </header>
        <div class="rs-num rs-reveal" data-num-plan="solo">
          <div class="rs-num-text">
            <div class="rs-num-seg" role="group" aria-label="Your plan">
              <button type="button" aria-pressed="true" data-plan="solo">Solo or Charter<small>1 number</small></button>
              <button type="button" aria-pressed="false" data-plan="team">Studio or Shop<small>2 or more</small></button>
            </div>
            <ol class="rs-num-list" data-only="ios">
              <li>Start your paid plan. During the free trial, texting is off.</li>
              <li>In the iPhone app, open <b>Messages</b>, tap <b>&middot;&middot;&middot;</b>, then <b>Settings</b>.</li>
              <li>Under <b>Your number</b>, turn on the agreement and tap <b>Enable client texting</b>.</li>
              <li>Your local number shows as <b>Active</b> in a few seconds.</li>
              <li data-num="team">For a team member, tap <b>Add a new number</b> under <b>Texting lines</b> and pick them. On the web: <b>Billing</b> &rarr; <b>Add a texting number</b>.</li>
              <li data-num="team">If a team member asks for one, tap <b>Enable line</b> under <b>Number requests</b>.</li>
            </ol>
            <ol class="rs-num-list" data-only="web">
              <li>Start your paid plan under <b>Billing</b>. During the free trial, texting is off.</li>
              <li>Turn on your shop&rsquo;s first number in the iPhone app: <b>Messages</b> &rarr; <b>&middot;&middot;&middot;</b> &rarr; <b>Settings</b> &rarr; <b>Enable client texting</b>. The web can&rsquo;t turn it on.</li>
              <li>See your number on the web under <b>Messages</b> &rarr; <b>Messaging settings</b> &rarr; <b>Shop texting line</b>.</li>
              <li data-num="team">For a team member, go to <b>Billing</b>, click <b>Add a texting number</b> under <b>Client texting</b>, and pick them.</li>
            </ol>
            <p class="rs-num-fine" data-num="solo">Includes 1 number. If you remove it, a new one is $12.99 one time.</p>
            <p class="rs-num-fine" data-num="team">Includes 2 numbers, counting your shop&rsquo;s. Each one after that is $12.99 today plus $12.99 a month, up to 5 on Studio and 10 on Shop.</p>
          </div>
          <div class="rs-num-shot" data-only="ios"><img src="/assets/resources/ios-number-settings.jpg" alt="Messaging settings in the iPhone app" loading="lazy" decoding="async" /></div>
          @@NUMWEB@@
        </div>
        <h3 class="rs-num-sub rs-reveal">How your number works</h3>
        <div class="rs-facts rs-facts--3 rs-reveal">
          <div class="rs-fact"><h3>Booking updates send themselves</h3><p>When you confirm or decline a booking request, the client gets a text automatically. When you book an appointment yourself, uncheck <b>Text the client a confirmation</b> to skip it.</p></div>
          <div class="rs-fact"><h3>A monthly limit per number</h3><p>Each number has a monthly text limit. See how many you&rsquo;ve used under <b>Monthly limit</b> in Messaging settings.</p></div>
          <div class="rs-fact"><h3>Deleting only removes your copy</h3><p>Messages you delete are removed from Get Bookking only. The client still has them.</p></div>
        </div>
        <h3 class="rs-num-sub rs-reveal">Who you can text</h3>
        <div class="rs-facts rs-facts--3 rs-reveal">
          <div class="rs-fact"><h3>Opted in</h3><p>You can text them. Clients opt in by checking the box for texts when they book online, or by replying YES or START to your shop&rsquo;s number.</p></div>
          <div class="rs-fact"><h3>Not opted in</h3><p>Texts to them won&rsquo;t send yet. If they text your shop first, they get a one-time message asking them to reply YES.</p></div>
          <div class="rs-fact"><h3>Opted out (replied STOP)</h3><p>Texts to them are turned off. They can turn texts back on by replying START or YES.</p></div>
        </div>
      </div>
    </section>'''
MSG_NUMBER = MSG_NUMBER.replace("@@NUMWEB@@", num_web_shot("web-messaging-settings.jpg", "Messaging settings on the web", "getbookking.com/app/messages"))
MSG_IG_CONNECT = MSG_IG_CONNECT.replace("@@IGWEB@@", num_web_shot("web-messaging-settings.jpg", "Instagram in Messaging settings on the web", "getbookking.com/app/messages"))

messages ='<main class="rs" data-platform="ios">' + guide_hero(
    "Messages",
    "Text clients <em>without switching apps</em>",
    "Set up texting and Instagram, know who you can text, and ask for a deposit without leaving the chat. Here&rsquo;s how on iPhone and on the web.",
    [("number", "Your texting number"), ("connect-instagram", "Connect Instagram"), ("deposits", "Deposit requests")],
) + MSG_NUMBER + MSG_IG_CONNECT + step(
    "deposits", 3, "Ask for a deposit right in the chat",
    "Send a secure Stripe pay link without leaving the conversation. The client pays on their own phone, and the payment shows up in Payments.",
    ["In a conversation, tap <b>+</b>.",
     "Tap <b>Request deposit</b>, or <b>Request payment</b> for the full amount.",
     "Enter an amount or tap a suggestion, then tap <b>Create link</b> and <b>Send</b>."],
    ["In a conversation, click <b>+</b> next to the text box.",
     "Choose <b>Request deposit</b> or <b>Request payment</b>.",
     "Enter the amount or pick one, then click <b>Send deposit link</b>."],
    ios_clip("ios-deposit", "Requesting a $100 deposit from a conversation in the iPhone app", [[3.6, 6.3, 1.3, 50, 20]])
    + web_clip("web-deposit", "Requesting a $100 deposit from a conversation on the web", "getbookking.com/app/messages"),
    "<strong>Good to know:</strong> pay links need Stripe connected on a paid plan. Clients pay the processing fee at checkout, so you receive the full amount.",
) + next_band(
    "Next: Payments", "Withdrawals, refunds, Tap to Pay on iPhone and fees.", "/resources/payments", "Read the Payments guide",
) + "\n  </main>"

page("resources/messages.html", "Messages guide — Get Bookking Resources",
     "How to get your texting number, connect Instagram, know who you can text and request deposits in Get Bookking, on iPhone and on the web.",
     "/resources/messages", messages)

# ---------------------------------------------------------------- Payments guide
EXT = '<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M14 4h6v6M20 4l-9 9M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/></svg>'


def faq(items):
    """items: dicts with id, q, a (list of paragraphs), optional where, quote, links [(label, url)]."""
    rows = []
    for it in items:
        paras = "".join(f"<p>{x}</p>" for x in it["a"])
        quote = f'<blockquote class="rs-faq-quote">&ldquo;{it["quote"]}&rdquo; <cite>Stripe</cite></blockquote>' if it.get("quote") else ""
        where = f'<p class="rs-faq-where"><b>In Get Bookking:</b> {it["where"]}</p>' if it.get("where") else ""
        links = "".join(f'<a href="{u}" target="_blank" rel="noopener">{t} {EXT}</a>' for t, u in it.get("links", []))
        rows.append(f'''
            <details class="rs-ht-item" id="{it["id"]}">
              <summary><span class="rs-ht-name">{it["q"]}</span>{CHEVRON}</summary>
              <div class="rs-ht-body rs-faq-body">
                <div class="rs-ht-text">{paras}{quote}{where}<p class="rs-faq-links">{links}</p></div>
              </div>
            </details>''')
    return "".join(rows)


STRIPE_FAQ = [
    dict(id="stripe-verify", q="Why is Stripe asking for my SSN or a photo ID?",
         a=["Stripe has to confirm who it&rsquo;s paying. When you set up Stripe, you give your legal name, date of birth and the last 4 digits of your SSN. Later, Stripe may ask for your full SSN or a photo of your ID. Uploads go through your Stripe dashboard, and Stripe&rsquo;s review can take up to 24 hours.",
            "Until Stripe finishes checking your details, you can&rsquo;t take payments in Get Bookking, and the app shows <b>Stripe account in review</b>."],
         where="on iPhone, <b>Settings</b> &rarr; <b>Payment settings</b> &rarr; <b>Payouts &amp; Stripe account</b>. On the web, <b>Payments</b> &rarr; <b>Stripe dashboard</b>.",
         links=[("Stripe: Documents for identity verification", "https://support.stripe.com/questions/documents-for-identity-and-home-address-verification"), ("Stripe: SSN requirements", "https://support.stripe.com/questions/business-rep-owner-tax-id-requirements-for-us-companies")]),
    dict(id="stripe-first-payout", q="When will I get my first payout?",
         a=["Usually about 7 days after your first successful payment, and up to 14 days in some industries. Stripe can&rsquo;t skip this first wait."],
         links=[("Stripe: Waiting on your first payout", "https://support.stripe.com/questions/waiting-on-your-first-stripe-payout-what-you-need-to-know")]),
    dict(id="stripe-payout-timing", q="How long do payouts take after that?",
         a=["After the first one, Stripe sends your money to your bank on your payout schedule: daily, weekly, monthly or only when you ask. You can see and change it in your Stripe dashboard.",
            "Payouts only go out on business days. One that falls on a weekend or holiday arrives the next business day."],
         where="on iPhone, <b>Settings</b> &rarr; <b>Payment settings</b> &rarr; <b>Payouts &amp; Stripe account</b>. On the web, <b>Payments</b> &rarr; <b>Stripe dashboard</b>.",
         links=[("Stripe: Payout schedules", "https://docs.stripe.com/payouts"), ("Stripe: Late and missing payouts", "https://support.stripe.com/questions/where-is-my-payout-faq-for-late-and-missing-payouts")]),
    dict(id="stripe-instant", q="How do I get an instant payout?",
         a=["In <b>Payments</b>, tap or click <b>Withdraw to bank</b>, choose <b>Instant</b>, check the amount and confirm. It usually arrives within 30 minutes, even on weekends and holidays.",
            "Instant payouts cost <b>1.8%</b> of the amount. Standard payouts are free and follow your normal payout schedule.",
            "<b>Can&rsquo;t pick Instant?</b> One of these is usually why:",
            "&bull; <b>Your Stripe account is new.</b> Stripe doesn&rsquo;t offer instant payouts to new accounts right away.<br>"
            "&bull; <b>You need a debit card on file.</b> Instant payouts go to a debit card, or to a bank that supports them. Most US debit cards work. In your Stripe dashboard, go to <b>Balances</b> &rarr; <b>Pay out</b>, and Stripe asks you to add one if you don&rsquo;t have it yet.<br>"
            "&bull; <b>You hit a limit.</b> Each instant payout can be $0.50 to $9,999, and you can send up to 10 a day."],
         where="on iPhone, <b>Settings</b> &rarr; <b>Payment settings</b> &rarr; <b>Payouts &amp; Stripe account</b> opens Stripe. On the web, <b>Payments</b> &rarr; <b>Stripe dashboard</b>.",
         links=[("Stripe: Instant Payouts and who&rsquo;s eligible", "https://support.stripe.com/questions/what-are-instant-payouts-and-who-is-eligible"), ("Stripe: Instant Payouts guide", "https://docs.stripe.com/payouts/instant-payouts")]),
    dict(id="stripe-1099k", q="Where are my tax forms (1099-K)?",
         a=["Stripe makes and files your 1099-K automatically, not Get Bookking. You&rsquo;ll get one if you take more than $20,000 across more than 200 payments in a year, or less in some states (as low as $600). It&rsquo;s in the Documents section of your Stripe dashboard by January 31.",
            "Your income is taxable either way, so keep your own records too. For your own situation, check with an accountant."],
         where="on iPhone, <b>Settings</b> &rarr; <b>Payment settings</b> &rarr; <b>Tax documents (1099-K)</b>. On the web, <b>Payments</b> &rarr; <b>Stripe dashboard</b>.",
         links=[("Stripe: 1099-K tax forms", "https://support.stripe.com/questions/1099-k-tax-forms"), ("Stripe: State thresholds", "https://docs.stripe.com/connect/1099-k")]),
    dict(id="stripe-bank", q="How do I change the bank my payouts go to?",
         a=["Update it in your Stripe dashboard. A payout that&rsquo;s already on its way still goes to the old bank."],
         where="on iPhone, <b>Settings</b> &rarr; <b>Payment settings</b> &rarr; <b>Payouts &amp; Stripe account</b>. On the web, <b>Payments</b> &rarr; <b>Stripe dashboard</b>.",
         links=[("Stripe: Bank accounts and payouts FAQ", "https://support.stripe.com/questions/bank-accounts-and-payouts-faq")]),
]

FEE_PRICING = "https://stripe.com/pricing"
FEE_ROWS = [
    ("Taking payments", [
        ("Card, online", "2.9% + 30&cent; (Stripe) + 1% (Get Bookking)", "Client", "Client pays $104.37. You get $100.", ("Stripe pricing", FEE_PRICING)),
        ("Bank payment, online", "2.6% + 30&cent; (Stripe) + 1% (Get Bookking)", "Client", "Client pays $104.05. You get $100.", ("Stripe pricing", FEE_PRICING)),
        ("Tap to Pay", "2.7% + 5&cent;, plus 10&cent; per Tap to Pay payment (Stripe) + 1% (Get Bookking)", "Client", "Client pays $104.00. You get $100.", ("Stripe pricing", FEE_PRICING)),
        ("Tip", "Stripe&rsquo;s card fee on the tip", "Client", "A $20 tip online costs the client $20.60. You get $20.", ("Stripe pricing", FEE_PRICING)),
    ]),
    ("Getting paid out", [
        ("Standard payout", "Free", "None", "Arrives on your payout schedule.", ("Stripe pricing", FEE_PRICING)),
        ("Instant payout", "1.8% of the amount", "You", "$1.80 on a $100 payout.", ("Stripe pricing", FEE_PRICING)),
    ]),
    ("When something goes wrong", [
        ("Refund", "Stripe keeps its processing fee. Get Bookking&rsquo;s 1% comes back to you.", "You", "The client is refunded the full $104.37. Stripe keeps its $3.33 fee, which comes out of your balance.", ("Stripe: Refund fees", "https://support.stripe.com/questions/understanding-fees-for-refunded-payments")),
        ("Dispute", "$15 (Stripe), plus $15 if you respond. The second $15 comes back if you win.", "You", "$15 to $30.", ("Stripe: How disputes work", "https://docs.stripe.com/disputes/how-disputes-work")),
    ]),
]


def fee_table(groups):
    rows = []
    for head, items in groups:
        rows.append(f'<tr class="rs-fees-grp"><th colspan="5" scope="colgroup">{head}</th></tr>')
        for name, amount, who, ex, (src_label, src_url) in items:
            cls = " rs-fees-who--you" if who == "You" else ""
            src = f'<a href="{src_url}" target="_blank" rel="noopener">{src_label} {EXT}</a>'
            rows.append(f'<tr><th scope="row">{name}</th><td>{amount}</td><td><span class="rs-fees-who{cls}">{who}</span></td><td>{ex}</td><td class="rs-fees-src">{src}</td></tr>')
    return ('<div class="rs-fees-wrap"><table class="rs-fees"><thead><tr><th scope="col">Fee</th><th scope="col">Amount</th>'
            '<th scope="col">Who pays</th><th scope="col">On a $100 service</th><th scope="col">Source</th></tr></thead><tbody>' + "".join(rows) + "</tbody></table></div>")


FEES_SECTION = f'''
    <section class="rs-step" id="fees">
      <div class="rs-wrap">
        <header class="rs-step-head rs-reveal">
          <span class="rs-step-num">4</span>
          <h2>Fees</h2>
        </header>
        <div class="rs-reveal">{fee_table(FEE_ROWS)}
          <p class="rs-fees-note">Online means booking deposits, pay links and your website. Bank payments are paid through Link, inside the card option at checkout.</p>
        </div>
      </div>
    </section>'''

STRIPE_SECTION = f'''
    <section class="rs-step" id="stripe">
      <div class="rs-wrap">
        <header class="rs-step-head rs-reveal">
          <span class="rs-step-num">5</span>
          <h2>Questions about Stripe</h2>
          <p>Get Bookking uses Stripe to take cards, Tap to Pay and pay links. Your Stripe account is yours, and the money goes from Stripe straight to your bank.</p>
        </header>
        <div class="rs-ht rs-faq rs-reveal">
          <div class="rs-ht-list">{faq(STRIPE_FAQ)}
          </div>
        </div>
      </div>
    </section>'''
TTP_IOS = f'''<div class="rs-demo" data-only="ios">
            <div class="rs-stage rs-stage--ios" data-demo>
              <div class="rs-media"><video muted loop playsinline preload="none" poster="/assets/tap-to-pay/card-to-iphone-1x1.jpg" data-src="/assets/tap-to-pay/card-to-iphone-9x16-us-en.mp4" aria-label="A customer taps a card near the top of an iPhone to pay"></video></div>
            </div>
            <p class="rs-demo-cap">Tap to Pay on iPhone</p>
          </div>'''
TTP_WEB = '''<div class="rs-demo" data-only="web">
            <div class="rs-facts">
              <div class="rs-fact"><h3>Tap to Pay stays on iPhone</h3><p>Contactless payments need the iPhone app. At your desk, use <b>Take a payment</b> and either enter the card or text the client a pay link.</p></div>
              <div class="rs-fact"><h3>Same balance everywhere</h3><p>Tap to Pay charges from the app show up in the web Activity list right away, with the fee next to each payment.</p></div>
            </div>
          </div>'''

payments = '<main class="rs" data-platform="ios">' + guide_hero(
    "Payments",
    "Get paid <em>your way</em>",
    'Get your money to your bank, refund a client, take a card in person and see what it costs. To send a deposit link, see the <a href="/resources/messages#deposits">Messages guide</a>.',
    [("withdraw", "Withdraw"), ("refund", "Refunds"), ("tap", "Tap to Pay"), ("fees", "Fees"), ("stripe", "Stripe")],
) + step(
    "withdraw", 1, "Withdraw to your bank",
    "Send your available balance to the bank or debit card on your Stripe payout account.",
    ["In Payments, tap <b>Withdraw to bank</b>.",
     "Check the amount and pick <b>Standard</b> or <b>Instant</b>.",
     "Confirm."],
    ["In Payments, click <b>Withdraw to bank</b>.",
     "Check the amount and pick <b>Standard</b> or <b>Instant</b>.",
     "Confirm."],
    ios_clip("ios-ht-withdraw", "Withdrawing to a bank in the iPhone app")
    + web_clip("web-ht-withdraw", "Withdrawing to a bank on the web", "getbookking.com/app/payments"),
    'Can&rsquo;t pick Instant? See <a href="#stripe-instant">how to get instant payouts</a>.',
) + step(
    "refund", 2, "Refund a payment",
    "Give a client all or part of their money back. Stripe keeps its processing fee, so check <a href=\"#fees\">Fees</a> first.",
    ["In Payments, tap the payment.",
     "Tap <b>Refund payment</b>.",
     "Choose <b>Full refund</b> or <b>Partial refund</b>, then confirm."],
    ["In Payments, click the payment.",
     "Click <b>Refund</b>.",
     "Enter the amount, pick a reason, then confirm."],
    ios_clip("ios-ht-refund", "Refunding a payment in the iPhone app")
    + web_clip("web-ht-refund", "Refunding a payment on the web", "getbookking.com/app/payments"),
) + step(
    "tap", 3, "Tap to Pay on iPhone",
    "Accept contactless cards, Apple Pay and other digital wallets right on your iPhone. No extra hardware.",
    ["In Payments, tap <b>Tap to Pay on iPhone</b>.",
     "Enter the amount and continue.",
     "Hold your iPhone out. The client taps their card, phone or watch near the top of it."],
    ["Tap to Pay is in the iPhone app.",
     "On the web, use <b>Take a payment</b> instead.",
     "Payments from both show up in the same Activity list."],
    TTP_IOS + TTP_WEB,
    'Just getting started? See <a href="/tap-to-pay">Tap to Pay on iPhone</a> for what you need to get started.',
    more=PAY_TAKE_MORE,
) + FEES_SECTION + STRIPE_SECTION + next_band(
    "Next: Messages", "Reply to clients, request deposits and answer Instagram DMs.", "/resources/messages", "Read the Messages guide",
) + "\n  </main>"

page("resources/payments.html", "Payments guide — Get Bookking Resources",
     "How to withdraw to your bank, refund a payment, use Tap to Pay on iPhone, and what the fees are in Get Bookking.",
     "/resources/payments", payments)

# ---------------------------------------------------------------- Bookings guide
def web_soon():
    return '<div class="rs-demo" data-only="web"><div class="rs-ht-soon rs-ht-soon--web">Web recording coming soon</div></div>'


def type_cards(cards):
    out = []
    for name, what, pick in cards:
        out.append(f'<div class="rs-fact"><h3>{name}</h3><p>{what}</p><p class="rs-fact-pick"><strong>Pick it if</strong> {pick}</p></div>')
    return "".join(out)


BOOK_TYPES_FORM = [
    ("Instant book", "The client picks a service and sends the booking. It&rsquo;s confirmed right away, with nothing for you to approve.",
     "Your services are quick and fixed, like flash or touch-ups, and you&rsquo;re happy to take whoever books."),
    ("Request + approve", "The client sends a request. Nothing is booked until you confirm a date and time, or decline. No card needed.",
     "You want to read every request before you commit your time."),
    ("Deposit to confirm", "The client pays your deposit while booking. The booking confirms itself once the deposit is paid. Unpaid holds drop off after 15 minutes.",
     "No-shows cost you money and you don&rsquo;t need to review requests first."),
    ("Approve + deposit", "You approve the request first. When you confirm, the client gets a text with a pay link, and the booking waits until the deposit is paid.",
     "You do custom work and only want to hold time for clients who are serious."),
    ("Consultation first", "The client books a consultation. Once you&rsquo;ve talked, you book the actual service.",
     "You need to see the idea, placement or size before you can quote."),
]

BOOK_TYPE_MORE = [
    {"id": "calendar-deposit", "title": "Let clients pick a time and pay a deposit",
     "ios": "Want clients to choose their own time from your open hours, but still pay up front? Set <b>Booking type</b> to <b>Calendar / slots</b>. A <b>Confirmation</b> menu appears: choose <b>Deposit to confirm</b>, enter the <b>Deposit amount</b>, then tap <b>Save booking settings</b>.",
     "web": "Want clients to choose their own time from your open hours, but still pay up front? Set this one up in the iPhone app: the web lets you pick <b>Calendar / slots</b>, but the deposit confirmation is chosen in the app under <b>Booking settings</b> &rarr; <b>Confirmation</b>.",
     "note": "Calendar / slots uses the weekly hours you set under Scheduling &amp; hours, so check those first.",
     "ios_clip": "ios-ht-calendar-deposit"},
]

bookings = '<main class="rs" data-platform="ios">' + guide_hero(
    "Bookings &amp; calendar",
    "Fill your calendar <em>without the back-and-forth</em>",
    "Choose how clients book you, handle new requests, and keep your calendar right when plans change. Here&rsquo;s how on iPhone and on the web.",
    [("types", "Booking types"), ("requests", "Requests"), ("calendar", "Calendar"), ("hours", "Hours")],
) + f'''
    <section class="rs-step" id="types">
      <div class="rs-wrap">
        <header class="rs-step-head rs-reveal">
          <span class="rs-step-num">1</span>
          <h2>Pick how clients book you</h2>
          <p>Your booking type decides two things: how clients ask for time, and what has to happen before it&rsquo;s locked in. Start with how they ask.</p>
        </header>
        <div class="rs-facts rs-reveal">
          <div class="rs-fact"><h3>Form request</h3><p>Clients fill out your booking form with their idea, size and photos. You get a request and set the time.</p><p class="rs-fact-pick"><strong>Pick it if</strong> Every job is different and you need details first.</p></div>
          <div class="rs-fact"><h3>Calendar / slots</h3><p>Clients pick an open day and time from your hours, like a salon booking page. Then a confirmation setting decides what happens next.</p><p class="rs-fact-pick"><strong>Pick it if</strong> Your services have set lengths and you want fewer messages about timing.</p></div>
        </div>
        <h3 class="rs-sub rs-reveal">Then choose what confirms a booking</h3>
        <div class="rs-facts rs-facts--3 rs-reveal">{type_cards(BOOK_TYPES_FORM)}</div>
      </div>
    </section>''' + step(
    "change-type", 2, "Change your booking type",
    "Say you&rsquo;re getting lots of custom requests and too many no-shows. Switching to <b>Approve + deposit</b> means you still review each idea, and the client pays to hold the time.",
    ["Open the menu and tap <b>Settings</b>, then <b>Business settings</b>.",
     "Tap <b>Booking settings</b>, then <b>Booking type</b>.",
     "Choose <b>Approve + deposit</b> and enter your <b>Deposit amount</b>.",
     "Tap <b>Save booking settings</b>."],
    ["Click <b>Settings</b> in the left sidebar, then <b>Business settings</b> &rarr; <b>Booking settings</b>.",
     "Choose <b>Approve and deposit</b> under <b>Booking type</b>.",
     "Enter your deposit amount.",
     "Click <b>Save</b>."],
    ios_clip("ios-ht-booking-type", "Switching the booking type to Approve + deposit and entering a $100 deposit in the iPhone app")
    + web_clip("web-ht-booking-type", "Switching the booking type to Approve and deposit and entering a $100 deposit on the web", "getbookking.com/app/settings"),
    "<strong>Different prices, different deposits?</strong> Turn on <b>Different deposit per service</b> to set a deposit on each service instead of one amount for everything.",
    more=BOOK_TYPE_MORE,
) + step(
    "requests", 3, "Approve a new request",
    "A client sent a request from your booking page. Check what they want, pick the time, and confirm. They get a text letting them know it&rsquo;s booked.",
    ["Open the menu and tap <b>Requests</b>. Requests waiting for you are under <b>New</b>.",
     "Tap the request to see the service, date and notes.",
     "Tap <b>Accept</b>, check the date and time, then tap <b>Confirm</b>."],
    ["Click <b>Requests</b> in the left sidebar.",
     "Click the request to open it.",
     "Under <b>Schedule it</b>, set the date and time, then click <b>Confirm</b>."],
    ios_clip("ios-ht-approve", "Opening a new consultation request and tapping Accept in the iPhone app")
    + web_soon(),
    "<strong>Using a deposit type?</strong> When you confirm, the client is texted a pay link and the request moves to <b>Waiting</b> until they pay.",
) + step(
    "calendar", 4, "Block off a day",
    "You&rsquo;re taking Friday off. Block it so nobody can book it online. Anything already booked that day stays on your calendar.",
    ["Open <b>Calendar</b> and tap the day.",
     "Tap <b>Block time</b> and turn on <b>All day</b>.",
     "Add a label like <b>Day off</b> if you want, then tap <b>Save</b>."],
    ["Open <b>Calendar</b> and click <b>+ New</b>, then <b>Block time</b>.",
     "Pick the date and check <b>All day</b>.",
     "Add a label if you want, then click <b>Save</b>."],
    ios_clip("ios-ht-block-time", "Blocking all of Friday, October 30 as a day off in the iPhone app")
    + web_clip("web-ht-block-time", "Blocking all of Friday, December 4 as a day off on the web", "getbookking.com/app/calendar"),
    "<strong>Just a few hours?</strong> Leave <b>All day</b> off and set <b>From</b> and <b>To</b>, for a long lunch or an appointment of your own.<span data-only=\"web\"><br><strong>Moving an appointment?</strong> Drag it to the new time, and choose whether to text the client.</span>",
) + step(
    "hours", 5, "Set the hours clients can book",
    "Clients are booking you at 9 AM, but you don&rsquo;t open until 11. Your weekly hours decide which times show up on your booking page.",
    ["Go to <b>Settings</b> &rarr; <b>Scheduling &amp; hours</b>.",
     "Tap <b>Weekly business hours</b>, then the day you want to change.",
     "Set the opening and closing time and tap <b>Done</b>. Tap <b>Apply to all weekdays</b> to copy it to Monday through Friday."],
    ["Go to <b>Settings</b> &rarr; <b>Scheduling &amp; hours</b>.",
     "Change the open and close times for each day.",
     "Click <b>Save</b>."],
    ios_clip("ios-ht-hours", "Changing Monday's opening time from 9 AM to 11 AM in the iPhone app")
    + web_clip("web-ht-hours", "Changing Monday's opening time from 9 AM to 11 AM on the web", "getbookking.com/app/settings"),
    "<strong>Closed on a holiday?</strong> Add it under <b>Special dates</b> so your weekly hours stay the same.",
) + next_band(
    "Next: Payments", "Withdrawals, refunds, Tap to Pay on iPhone and fees.", "/resources/payments", "Read the Payments guide",
) + "\n  </main>"

page("resources/bookings.html", "Bookings & calendar guide — Get Bookking Resources",
     "How to choose a booking type, approve requests, block off time and set your hours in Get Bookking, on iPhone and on the web.",
     "/resources/bookings", bookings)

# ---------------------------------------------------------------- Website guide
def ios_note(title, text):
    return f'<div class="rs-demo" data-only="ios"><div class="rs-ht-soon rs-ht-soon--note"><div><strong>{title}</strong><span>{text}</span></div></div></div>'


SITE_FORM_STYLES = [
    ("Standard", "One page with every question: service, details, photos and contact info.",
     "your form is short, or clients are used to filling things out in one go."),
    ("Guided", "Step by step: <b>Service</b>, then <b>Design</b>, then <b>You</b>, then <b>Confirm</b>. Each screen asks a few questions.",
     "your form is long and you want fewer half-filled requests."),
]

SITE_FORM_MORE = [
    {"id": "add-question", "title": "Ask a new question on your form",
     "ios": "Need to know something your form doesn&rsquo;t ask yet, like skin allergies? Go to <b>Website Builder</b> &rarr; <b>Manage</b> &rarr; <b>Book</b> and tap <b>Form fields</b>. Tap <b>Add field</b> (or <b>Add field to this step</b> on a Guided form), type the question, pick a type, then tap <b>Save</b> and <b>Done</b>.",
     "web": "Need to know something your form doesn&rsquo;t ask yet, like skin allergies? In the website editor, open <b>Booking</b> in the left bar and click <b>Form fields</b>. Click <b>Add field</b>, type the question and pick a type, then click <b>Publish</b>."},
]

website = '<main class="rs" data-platform="ios">' + guide_hero(
    "Website builder",
    "A booking site that <em>looks like your shop</em>",
    "Change your look, ask the right questions and get your own web address. Here&rsquo;s how on iPhone and on the web.",
    [("look", "Look"), ("form", "Booking form"), ("quick", "Prices &amp; sections"), ("domain", "Domain")],
) + step(
    "look", 1, "Change your template and colors",
    "Your site doesn&rsquo;t feel like your shop yet. Try a different template for the layout, then a color palette. A dark palette suits a tattoo studio; a light one suits a salon.",
    ["Open the menu and tap <b>Website Builder</b>.",
     "Tap the template menu at the top (it shows your current one, like <b>Classic</b>) and pick a new one.",
     "Tap the colors menu next to it, choose <b>Light</b> or <b>Dark</b>, and pick a palette."],
    ["Click <b>Website builder</b> in the left sidebar.",
     "Click <b>Templates</b> at the top and click the one you want.",
     "Click <b>Palettes</b>, choose <b>Light</b> or <b>Dark</b>, and pick a palette. Click <b>Publish</b> when you like it."],
    ios_clip("ios-ht-look", "Switching from the Classic template to Blade, then picking the Rust Night colors in the iPhone app")
    + web_clip("web-ht-look", "Switching to the Blade template, then picking the Rust Night palette in the website editor", "getbookking.com/design"),
    "<strong>Heads up:</strong> a new template goes live as soon as you pick it, and it starts on its own default colors. On iPhone, colors also save right away. On the web, colors wait for <b>Publish</b>.",
) + step(
    "form", 2, "Get the details you need on every request",
    "Requests keep coming in without a size, so you can&rsquo;t quote. Pick the form style that fits, then make the questions you need <b>Required</b> so the form won&rsquo;t send without them. Form style only applies when your booking type is <b>Form request</b>.",
    ["In <b>Website Builder</b>, tap <b>Manage</b> &rarr; <b>Book</b>.",
     "Tap <b>Form style</b> and pick <b>Standard</b> or <b>Guided</b>. This saves as soon as you tap it.",
     "Tap <b>Form fields</b> (or <b>Guided steps</b>), tap the question, turn on <b>Required</b>, then tap <b>Save</b> and <b>Done</b>."],
    ["In the website editor, click <b>Booking</b> in the left bar.",
     "Choose <b>Standard</b> or <b>Guided</b> under <b>Form style</b>.",
     "Click <b>Form fields</b> (or <b>Guided steps</b>), check <b>Required</b> under the question, then click <b>Publish</b>."],
    ios_clip("ios-ht-form", "Switching the form style to Guided, opening Guided steps and making Approx size required in the iPhone app")
    + web_clip("web-ht-form", "Switching the form style to Guided and checking Required on Approx size in the website editor", "getbookking.com/design"),
    more=SITE_FORM_MORE,
    extra=f'\n        <div class="rs-facts rs-reveal rs-facts--intro">{type_cards(SITE_FORM_STYLES)}</div>',
) + '''
    <section class="rs-step" id="quick">
      <div class="rs-wrap">
        <header class="rs-step-head rs-reveal">
          <span class="rs-step-num">3</span>
          <h2>Prices and new sections</h2>
        </header>
        <div class="rs-facts rs-facts--3 rs-reveal">
          <div class="rs-fact"><h3>Update your prices</h3><p data-only="ios">In <b>Website Builder</b>, tap <b>Manage</b> &rarr; <b>Book</b>, tap the service, change the price and tap <b>Save</b>.</p><p data-only="web">In the website editor, click <b>Booking</b>, click the service and change the price. It saves right away, no <b>Publish</b> needed.</p></div>
          <div class="rs-fact"><h3>Add a section</h3><p data-only="ios">In <b>Website Builder</b>, turn on <b>Edit</b>, tap <b>Sections</b>, then <b>Add section</b> and pick <b>Text box</b>, <b>FAQ</b>, <b>Policies</b> or <b>Hours and map</b>. It goes on your Home page.</p><p data-only="web">In the website editor, click any section, then <b>Add section</b> and pick <b>Text box</b>, <b>FAQ</b>, <b>Policies</b> or <b>Hours and map</b>. Click <b>Publish</b> when you&rsquo;re done.</p></div>
          <div class="rs-fact"><h3>Page not showing?</h3><p>An empty <b>Shop</b> is hidden from visitors, and so is an empty <b>Gallery</b> unless you&rsquo;re on a team plan, even though you still see the page in your editor. Add a product or a photo and it shows up.</p></div>
        </div>
      </div>
    </section>''' + step(
    "domain", 4, "Get your own web address",
    "You want clients to type <b>northlinetattoo.com</b>, not a getbookking.com link. Search for a name and buy it. We connect it for you.",
    ["Open the menu and tap <b>Settings</b>, then <b>Domain</b>.",
     "Under <b>Buy a domain</b>, type the name you want and tap the search button.",
     "Pick one and tap <b>Buy on getbookking.com</b> to finish."],
    ["Click <b>Plan &amp; billing</b> in the left sidebar.",
     "Under <b>Website domain</b>, type the name you want and click <b>Search</b>.",
     "Click <b>Buy</b> next to the one you want."],
    ios_clip("ios-ht-domain", "Searching for northlinetattoo in Settings, Domain and seeing prices in the iPhone app")
    + web_clip("web-ht-domain", "Searching for northlinetattoo under Website domain in Plan and billing", "getbookking.com/app/billing"),
    "<strong>Already own one?</strong> Choose <b>Transfer</b> instead. Your free getbookking.com link keeps working either way.",
) + next_band(
    "Next: Bookings &amp; calendar", "Choose a booking type, approve requests and set your hours.", "/resources/bookings", "Read the Bookings guide",
) + "\n  </main>"

page("resources/website.html", "Website builder guide — Get Bookking Resources",
     "How to change your template and colors, set up your booking form, update prices, add sections, and get a custom domain in Get Bookking.",
     "/resources/website", website)

# ---------------------------------------------------------------- Team guide
def anno_row(n, label, value="", kind=""):
    """One row of the drawn iPhone screen. kind: 'on' / 'off' toggle, 'link' (brown text), 'danger' (red text)."""
    num = f'<span class="rs-anno-n">{n}</span>' if n else ""
    if kind in ("on", "off"):
        right = f'<span class="rs-anno-tg{" is-on" if kind == "on" else ""}"></span>'
    else:
        right = f'<span class="rs-anno-v">{value}</span>' if value else ""
    cls = {"link": " rs-anno-r--link", "danger": " rs-anno-r--danger"}.get(kind, "")
    return f'<div class="rs-anno-r{cls}">{num}<span class="rs-anno-l">{label}</span>{right}</div>'


def anno_group(head, rows):
    h = f'<p class="rs-anno-hd">{head}</p>' if head else '<p class="rs-anno-hd rs-anno-hd--gap"></p>'
    return h + '<div class="rs-anno-grp">' + "".join(anno_row(*r) for r in rows) + "</div>"


def anno_block(title, where, screen_title, groups, notes, after=""):
    phone = "".join(anno_group(h, rows) for h, rows in groups)
    items = "".join(
        f'<li><span class="rs-anno-n">{i}</span><div><h4>{t}</h4><p>{d}</p></div></li>'
        for i, (t, d) in enumerate(notes, 1))
    return f'''
        <div class="rs-anno rs-reveal">
          <div class="rs-anno-head"><h3>{title}</h3><p>{where}</p></div>
          <div class="rs-anno-grid">
            <div class="rs-anno-phone" aria-hidden="true">
              <div class="rs-anno-top"><span class="rs-anno-back">&lsaquo;</span><span>{screen_title}</span><span class="rs-anno-save">Save</span></div>
              {phone}
            </div>
            <ol class="rs-anno-list">{items}</ol>
          </div>{after}
        </div>'''


TEAM_MEMBER_GROUPS = [
    ("Job title", [(0, "Title", "Barber")]),
    ("Online booking page", [(1, "Bookable on website", "", "on"), (0, "Page path", "/team/diego-cole"), (0, "Short bio &middot; Portfolio photos")]),
    ("Barber self-service", [(0, "Can edit portfolio", "", "off"), (0, "Can edit bio", "", "off")]),
    ("Booking", [(2, "Booking type", "Request + approve")]),
    ("Payments", [(3, "Can take payments", "", "on"), (4, "Payout mode", "Own Stripe")]),
    ("Payment split", [(5, "Enable payment split", "", "on"), (0, "Barber keeps", "70%"), (0, "Applies to", "Service payments")]),
    ("Personal texting", [(6, "Texting line")]),
    ("", [(7, "Make manager", "", "link"), (8, "Remove from team", "", "danger")]),
]

TEAM_MEMBER_NOTES = [
    ("Bookable on website", "On: clients can pick them on your booking page, and they get their own page. Off: hidden from online booking, but you can still book them in the app."),
    ("Booking type", "How clients book with them: instant, request and approve, deposit to confirm, and more. They choose it in their own Settings, unless you set one for the whole team in <b>Booking settings</b>."),
    ("Can take payments", "Lets them connect their own Stripe and take card and Tap to Pay payments. Turn it off for anyone who shouldn&rsquo;t charge clients."),
    ("Payout mode", "They&rsquo;re paid through their own Stripe account. The payment split below decides the studio&rsquo;s share."),
    ("Payment split", "Choose what they keep. The studio gets the rest, sent to your Stripe after each payment. Pick whether it covers services, deposits, or both. The split is on the service price, before the checkout fee. Bookings with no one assigned stay with the studio."),
    ("Texting line", "Gives them their own number for texting clients from Messages. Shows once your shop has texting set up. Extra numbers may cost more, billed to you under <b>Messaging</b>."),
    ("Make manager", "Managers can do more, like approving requests or seeing every booking. Choose exactly what in <b>Team settings</b> (on the web, <b>Team</b> &rarr; <b>Permissions</b>)."),
    ("Remove from team", "They lose access, their booking page comes down, their texting number is released, and their open bookings become unassigned."),
]

OWNER_PROFILE_GROUPS = [
    ("Public title", [(0, "Title", "Custom&hellip;"), (0, "Owner &middot; Barber")]),
    ("Online booking", [(1, "Bookable on website", "", "on"), (0, "Page path", "/team/marcus-stone"), (0, "Short bio &middot; Portfolio photos")]),
]

OWNER_PROFILE_NOTES = [
    ("Bookable on website", "On: you appear on your booking page with your own page link. Off: clients can only book your team. Handy if you just run the shop."),
]

TEAM_WEB_NOTE = '\n          <p class="rs-anno-web"><b>On the web:</b> click <b>Team</b>, then a person, to change their role, job title, whether they take bookings, and their texting number. Payments and splits are set in the iPhone app.</p>'

team = f'''<main class="rs" data-platform="ios">{guide_hero(
    "Team", "Team &amp; <em>payouts</em>",
    "The team settings that decide who can be booked, who can take payments and how the money is split.",
    [("settings", "Team settings")],
)}
    <section class="rs-step" id="settings">
      <div class="rs-wrap">
        <header class="rs-step-head rs-reveal">
          <span class="rs-step-num">1</span>
          <h2>Team settings, explained</h2>
          <p>Each person on your team has their own settings. Here are the ones worth knowing. Teams are on the Studio and Shop plans.</p>
        </header>{anno_block(
            "A team member&rsquo;s settings",
            "On iPhone, open <b>Team</b> and tap a person. Only the owner sees this screen.",
            "Diego Cole", TEAM_MEMBER_GROUPS, TEAM_MEMBER_NOTES, TEAM_WEB_NOTE)}{anno_block(
            "Your booking profile",
            "On iPhone, <b>Settings</b> &rarr; <b>Your booking profile</b>. This is how you appear to clients. Your own payments always go to the studio&rsquo;s Stripe.",
            "Your booking profile", OWNER_PROFILE_GROUPS, OWNER_PROFILE_NOTES)}
      </div>
    </section>''' + next_band(
    "Next: Payments", "Take cards, use Tap to Pay and send pay links.", "/resources/payments", "Read the Payments guide",
) + "\n  </main>"

page("resources/team.html", "Team & payouts guide — Get Bookking Resources",
     "The team settings in Get Bookking that matter: online booking, booking type, payments, payment splits, texting lines and managers.",
     "/resources/team", team)

# ---------------------------------------------------------------- Insights guide
def tbl(head, rows, widths=None):
    """head: list of column titles ('' allowed). rows: lists of cells; a cell may be (html, colspan)."""
    cols = "".join(f'<col style="width:{w}">' for w in widths) if widths else ""
    th = "".join(f'<th scope="col">{h}</th>' for h in head)
    body = []
    for i, r in enumerate(rows):
        cells = []
        for j, c in enumerate(r):
            html, span = (c if isinstance(c, tuple) else (c, 1))
            sp = f' colspan="{span}"' if span > 1 else ""
            cells.append(f'<th scope="row"{sp}>{html}</th>' if j == 0 else f'<td{sp}>{html}</td>')
        body.append(f'<tr style="--i:{i}">' + "".join(cells) + "</tr>")
    return (f'<div class="rs-tbl-wrap rs-reveal"><table class="rs-tbl"><colgroup>{cols}</colgroup>'
            f'<thead><tr>{th}</tr></thead><tbody>{"".join(body)}</tbody></table></div>')


def ins_section(sid, num, title, lead, content):
    lead_html = f"<p>{lead}</p>" if lead else ""
    return f'''
    <section class="rs-step" id="{sid}">
      <div class="rs-wrap">
        <header class="rs-step-head rs-reveal">
          <span class="rs-step-num">{num}</span>
          <h2>{title}</h2>
          {lead_html}
        </header>
        <div class="rs-ins-body">{content}
        </div>
      </div>
    </section>'''


YES = '<span class="rs-tbl-yes">Yes</span>'
NO = '<span class="rs-tbl-no">No</span>'

INS_DEMO = '''
          <div class="rs-ins-demo rs-reveal" data-ins-demo>
            <div class="rs-ins-top">
              <div class="rs-ins-seg" role="group" aria-label="Sample dates">
                <button type="button" data-r="d30" aria-pressed="true">30 days</button>
                <button type="button" data-r="d90" aria-pressed="false">90 days</button>
                <button type="button" data-r="d365" aria-pressed="false">12 months</button>
              </div>
              <span class="rs-ins-sample">Sample numbers</span>
            </div>
            <div class="rs-ins-tiles" aria-live="polite"></div>
            <div class="rs-ins-chart" aria-hidden="true"></div>
            <div class="rs-ins-legend" aria-hidden="true"><span><i class="is-now"></i>Revenue</span><span><i></i>Previous period</span></div>
          </div>'''

insights = '<main class="rs" data-platform="ios">' + guide_hero(
    "Insights", "Your <em>insights</em>",
    "What each number counts, and who on your team sees the money.",
    [("numbers", "Numbers"), ("access", "Who sees money")],
) + ins_section(
    "numbers", 1, "The numbers at the top",
    "Open <b>Insights</b> from the menu on iPhone or the left sidebar on the web. Tap or click a number to jump to its details. Try the dates below.",
    INS_DEMO + tbl(["Number", "What it counts"], [
        ["Revenue", "Card payments taken through Get Bookking, after Stripe&rsquo;s fees. Filtered by team member or service, it shows <b>Service value</b>: the price of those visits."],
        ["Visits", "Appointments that were booked, not counting no-shows."],
        ["Avg ticket", "The average price of a visit."],
        ["No-shows", "The share of past appointments marked as a no-show."],
        ["Booked time", "Booked hours out of your open hours, from your weekly hours."],
        ["Returning", "The share of visits from clients who had been in before."],
        ["Upcoming &middot; 7 days", "The value of visits booked in the next 7 days."],
    ], ["26%", "74%"]),
) + ins_section(
    "access", 2, "Who sees the money", "",
    tbl(["Who", "Dollar amounts", "Counts and percentages"], [
        ["Owner", YES, YES],
        ["Manager, <b>See shop revenue</b> on", YES, YES],
        ["Manager, <b>See shop revenue</b> off", NO, YES],
    ], ["40%", "30%", "30%"]) + '\n          <p class="rs-tbl-note">Turn <b>See shop revenue</b> on or off in <b>Team</b> &rarr; <b>Permissions</b>.</p>',
) + next_band(
    "Next: Payments", "Withdrawals, refunds, Tap to Pay and fees.", "/resources/payments", "Read the Payments guide",
) + "\n  </main>"

# Insights is hidden for now: add page("resources/insights.html", ...), its sidebar entry and hub card to bring it back.

# ---------------------------------------------------------------- Hub
def soon(cat, title, text, icon, keywords=""):
    return f'''<div class="rs-card rs-card--soon rs-reveal" data-card="{cat}" data-keywords="{keywords}">
            <span class="rs-card-tag">Coming soon</span>
            <div class="rs-card-art"><span class="rs-card-icon">{icon}</span></div>
            <div class="rs-card-body"><h3>{title}</h3><p>{text}</p></div>
          </div>'''

ICON = lambda d: f'<svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">{d}</svg>'
I_CAL = ICON('<rect x="3.5" y="5" width="17" height="15" rx="2.5"/><path d="M3.5 9.5h17M8 3v4M16 3v4"/>')
I_WEB = ICON('<rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="M3 8.5h18M7 6.2h.01M9.5 6.2h.01"/>')
I_TEAM = ICON('<circle cx="9" cy="8.5" r="3"/><path d="M3.5 19a5.5 5.5 0 0 1 11 0"/><circle cx="17" cy="9.5" r="2.4"/><path d="M15.5 14.2A4.5 4.5 0 0 1 21 18.5"/>')
I_CLIENT = ICON('<rect x="4" y="3.5" width="16" height="17" rx="2.5"/><circle cx="12" cy="10" r="2.8"/><path d="M7.5 17a4.5 4.5 0 0 1 9 0"/>')
I_START = ICON('<path d="M12 3.5v4M12 16.5v4M3.5 12h4M16.5 12h4"/><circle cx="12" cy="12" r="3.5"/>')
I_CHART = ICON('<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>')

hub = f'''<main class="rs" data-platform="ios">
    <section class="rs-hero">
      <div class="rs-wrap">
        <p class="rs-eyebrow">Resources</p>
        <h1>Learn <em>Get Bookking</em></h1>
        <p class="rs-hero-lead">Everything you need to run your shop in Get Bookking.</p>
      </div>
    </section>

    <div class="rs-bar">
      <div class="rs-bar-inner">
        {OPEN_BTN}
        <div class="rs-pills" role="group" aria-label="Filter guides"><span class="rs-pill-glow" aria-hidden="true"></span>
          <button type="button" class="rs-pill is-on" data-cat="all" aria-pressed="true">All</button>
          <button type="button" class="rs-pill" data-cat="messages" aria-pressed="false">Messages</button>
          <button type="button" class="rs-pill" data-cat="payments" aria-pressed="false">Payments</button>
          <button type="button" class="rs-pill" data-cat="bookings" aria-pressed="false">Bookings</button>
          <button type="button" class="rs-pill" data-cat="website" aria-pressed="false">Website</button>
          <button type="button" class="rs-pill" data-cat="team" aria-pressed="false">Team</button>
        </div>
        <label class="rs-search">{SEARCH_SVG}<input id="rsSearch" type="search" placeholder="Search guides" aria-label="Search guides" autocomplete="off" /></label>
      </div>
    </div>

    <section class="rs-section">
      <div class="rs-wrap">
        <div class="rs-section-head">
          <h2>Feature guides</h2>
          <p>Pick a feature to see how it works.</p>
        </div>
        <div class="rs-grid">
          <a class="rs-card rs-reveal" href="/resources/messages" data-card="messages" data-keywords="text texting sms instagram dm deposit inbox number opt in opt out stop consent client">
            <div class="rs-card-art"><img class="art-web" src="{R}web-text.jpg" alt="" loading="lazy" width="330" height="206" /><img class="art-phone" src="{R}ios-text.jpg" alt="" loading="lazy" width="128" height="278" /></div>
            <div class="rs-card-body"><p class="rs-eyebrow" style="margin:0">Messages</p><h3>Text clients from your shop</h3><p>Get your number, connect Instagram, know who you can text and request deposits in the chat.</p><span class="rs-card-link">Read the guide &rarr;</span></div>
          </a>
          <a class="rs-card rs-reveal" href="/resources/payments" data-card="payments" data-keywords="payment pay card tap to pay balance payout withdraw stripe fees refund tip">
            <div class="rs-card-art"><img class="art-web" src="{R}web-payments.jpg" alt="" loading="lazy" width="330" height="206" /><img class="art-phone" src="{R}ios-payments.jpg" alt="" loading="lazy" width="128" height="278" /></div>
            <div class="rs-card-body"><p class="rs-eyebrow" style="margin:0">Payments</p><h3>Get paid your way</h3><p>Withdraw to your bank, refund a client, use Tap to Pay on iPhone and check the fees.</p><span class="rs-card-link">Read the guide &rarr;</span></div>
          </a>
          <a class="rs-card rs-reveal" href="/resources/bookings" data-card="bookings" data-keywords="booking type requests calendar appointment schedule confirm decline deposit block time day off reschedule hours instant book approve consultation">
            <div class="rs-card-art"><img class="art-phone" src="{R}ios-ht-booking-type.jpg" alt="" loading="lazy" width="128" height="278" /><img class="art-phone art-phone--2" src="{R}ios-ht-block-time.jpg" alt="" loading="lazy" width="128" height="278" /></div>
            <div class="rs-card-body"><p class="rs-eyebrow" style="margin:0">Bookings</p><h3>Fill your calendar</h3><p>Pick a booking type, approve requests, block off days and set your hours.</p><span class="rs-card-link">Read the guide &rarr;</span></div>
          </a>
          <a class="rs-card rs-reveal" href="/resources/website" data-card="website" data-keywords="website site template colors palette services prices booking form guided standard required section faq domain publish design">
            <div class="rs-card-art"><img class="art-phone" src="{R}ios-ht-look.jpg" alt="" loading="lazy" width="128" height="278" /><img class="art-phone art-phone--2" src="{R}ios-ht-form.jpg" alt="" loading="lazy" width="128" height="278" /></div>
            <div class="rs-card-body"><p class="rs-eyebrow" style="margin:0">Website</p><h3>A site that looks like your shop</h3><p>Change your look, set up your booking form, and get your own domain.</p><span class="rs-card-link">Read the guide &rarr;</span></div>
          </a>
          <a class="rs-card rs-reveal" href="/resources/team" data-card="team" data-keywords="team staff member roles manager split payouts payout mode stripe texting line bookable bio portfolio remove">
            <div class="rs-card-art"><img class="art-phone" src="{R}ios-team-list.jpg" alt="" loading="lazy" width="128" height="278" /><img class="art-phone art-phone--2" src="{R}ios-team-member.jpg" alt="" loading="lazy" width="128" height="278" /></div>
            <div class="rs-card-body"><p class="rs-eyebrow" style="margin:0">Team</p><h3>Team &amp; payouts</h3><p>Who can be booked, who can take payments and how the money is split.</p><span class="rs-card-link">Read the guide &rarr;</span></div>
          </a>
        </div>
        <p class="rs-empty">No guides match that yet. Try another word, or <a href="/contact">ask us</a>.</p>
      </div>
    </section>

    <section class="rs-section" style="padding-top:0">
      <div class="rs-wrap">
        <div class="rs-section-head"><h2>Still have questions?</h2></div>
        <div class="rs-help">
          <a href="https://calendar.app.google/fkwfFsgPNhmG3C2a9" target="_blank" rel="noopener"><strong>Book a demo</strong><span>Walk through the app with us, live.</span></a>
          <a href="/contact"><strong>Contact support</strong><span>Send us a message and we&rsquo;ll get back to you.</span></a>
          <a href="/#faq"><strong>FAQ</strong><span>Quick answers about plans, payments and setup.</span></a>
        </div>
      </div>
    </section>
  </main>'''

page("resources.html", "Resources — Get Bookking",
     "Guides and real screen recordings for every part of Get Bookking: messages, payments and more, on iPhone and on the web.",
     "/resources", hub)

flush()
