import sys, json
sys.path.insert(0, __file__.rsplit("/", 1)[0])
from shell import page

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
        return '<div class="rs-ht-soon" data-only="ios">iPhone recording coming soon</div>'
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
        tag = '<span class="rs-ht-new">New</span>' if it.get("new") else ""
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


def step(sid, num, title, lead, ios_steps, web_steps, demos, tip="", more=None):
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
        </header>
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
    pill_html = "".join(f'<a class="rs-pill" href="#{i}">{t}</a>' for i, t in pills)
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
        <nav class="rs-pills" aria-label="Sections"><span class="rs-pill-glow" aria-hidden="true"></span>{pill_html}</nav>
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
MSG_INBOX_MORE = [
    dict(id="search", ios_clip="ios-ht-search", web_clip="web-ht-search", title="Search your conversations",
         ios="In Messages, use the search bar at the bottom. Type a client&rsquo;s name, a phone number or a word from a message.",
         web="Type in <b>Search conversations</b> at the top of the list. Results narrow as you type."),
    dict(id="booking-link", ios_clip="ios-ht-booking-link", web_clip="web-ht-booking-link", title="Send your booking link",
         ios="In a conversation, tap <b>+</b> then <b>Booking link</b>. The link to your booking page drops into the message so the client can pick a time.",
         web="In a conversation, click <b>+</b> next to the text box, then <b>Booking link</b>."),
    dict(id="quick-reply", ios_clip="ios-ht-quick-reply", web_clip="web-ht-quick-reply", title="Use a quick reply",
         ios="Tap <b>+</b> then <b>Quick reply</b> and pick a saved answer. Edit the list in Messaging settings.",
         web="Click <b>+</b> then <b>Quick reply</b>. Add or edit them under <b>Quick replies</b> in Messaging settings."),
    dict(id="new-message", ios_clip="ios-ht-new-message", web_clip="web-ht-new-message", title="Start a new message",
         ios="Tap <b>New message</b>, pick a client or type a phone number, then write your text.",
         web="Click <b>New conversation</b>, pick a client or type a phone number, then write your text."),
    dict(id="photos", ios_clip="ios-ht-photos", web_clip="web-ht-photos", title="Send photos and videos", new=True,
         ios="Tap the photo button next to the message box, pick your photos or videos, and send. Videos clients send you play right in the chat.",
         web="Click the photo button next to the text box, pick your photos, and send. Videos clients send you play right in the chat.",
         note="Works for texts and Instagram."),
    dict(id="select", ios_clip="ios-ht-select", web_clip="web-ht-select", title="Select messages to delete or forward", new=True,
         ios="Tap <b>&middot;&middot;&middot;</b> at the top of a conversation, then <b>Select messages</b>. Tick the ones you want, then tap the trash to delete them, or the forward arrow and <b>Forward to a client</b>.",
         web="Click <b>&middot;&middot;&middot;</b> at the top of a conversation, then <b>Select messages</b>. Tick the ones you want, then delete them or choose <b>Forward to a client</b>.",
         note="Deleting removes messages from Get Bookking only. The client still has their copy."),
]
MSG_DEPOSIT_MORE = [
    dict(id="request-payment", ios_clip="ios-ht-request-payment", web_clip="web-ht-request-payment", title="Request the full payment",
         ios="In a conversation, tap <b>+</b> then <b>Request payment</b>. Enter the amount and send the link.",
         web="In a conversation, click <b>+</b> then <b>Request payment</b>. Enter the amount and send the link."),
    dict(id="book-session", ios_clip="ios-ht-book-session", web_clip="web-ht-book-session", title="Book a session from a chat",
         ios="Tap <b>+</b> then <b>Book session</b> to add an appointment for this client without leaving the conversation.",
         web="Click <b>+</b> then <b>Book session</b> to add an appointment for this client without leaving the conversation."),
]
MSG_IG_MORE = [
    dict(id="seen", ios_clip="ios-ht-seen", web_clip="web-ht-seen", note="Illustrated with a sample conversation.", title="See when a message was Seen, and unsent messages", new=True,
         ios="Once the client opens your latest Instagram message, <b>Seen</b> and the time show under it. If a client unsends a message, it shows as <b>Message unsent</b>.",
         web="Once the client opens your latest Instagram message, <b>Seen</b> and the time show under it. If a client unsends a message, it shows as <b>Message unsent</b>."),
]
PAY_BALANCE_MORE = [
    dict(id="withdraw", ios_clip="ios-ht-withdraw", web_clip="web-ht-withdraw", title="Withdraw to your bank",
         ios="In Payments, tap <b>Withdraw to bank</b>, check the amount and confirm. It goes to the bank on your Stripe payout account.",
         web="In Payments, click <b>Withdraw to bank</b>, check the amount, pick Standard or Instant, and confirm. It goes to the bank on your Stripe payout account."),
    dict(id="filter", ios_clip="ios-ht-filter", web_clip="web-ht-filter", title="Filter your payments",
         ios="Under Recent transactions, tap <b>All</b>, <b>Payments</b> or <b>Payouts</b>.",
         web="Above Activity, click <b>All</b>, <b>Payments</b>, <b>Refunds</b> or <b>Payouts</b>, or search for a client or amount."),
    dict(id="details", ios_clip="ios-ht-details", web_clip="web-ht-details", title="Open a payment&rsquo;s details",
         ios="Tap any payment to see the amount, fees, tip, card and who paid.",
         web="Click any payment in Activity to see what it was for, the receipt number, the Stripe fee and what you received."),
    dict(id="receipt", ios_clip="ios-ht-receipt", web_clip="web-ht-receipt", title="Share a receipt",
         ios="Open a payment and tap <b>Share receipt</b>. Send it in Messages, or share it as a PDF.",
         web="Open a payment and click <b>View receipt</b>. It opens in a new tab, ready to print or send."),
    dict(id="add-name", ios_clip="ios-ht-add-name", web_clip="web-ht-add-name", title="Add a name to a payment", new=True,
         ios="On a payment with no name, tap <b>+ Add name</b> and pick a client or type a name.",
         web="On a payment with no name, click <b>+ Add name</b> and pick a client or type a name."),
    dict(id="refund", ios_clip="ios-ht-refund", web_clip="web-ht-refund", title="Refund a payment",
         ios="Open the payment and tap <b>Refund payment</b>. Choose <b>Full refund</b> or <b>Partial refund</b>, then confirm.",
         web="Open the payment and click <b>Refund</b>. Enter the amount, pick a reason, then confirm."),
]
PAY_TAKE_MORE = [
    dict(id="client-or-guest", ios_clip="ios-ht-client-or-guest", web_clip="web-ht-client-or-guest", title="Take a payment for a client or a guest", new=True,
         ios="In <b>Deposit link</b>, pick who it&rsquo;s for: search for a client, add a <b>New client</b>, or choose <b>Guest</b>.",
         web="In <b>Take a payment</b>, pick who it&rsquo;s for: search for a client, add a <b>New client</b>, or choose <b>Guest</b>.",
         note="Guests type their name on the pay page, so every payment has a name."),
    dict(id="tip", ios_clip="ios-ht-tip", web_clip="web-ht-tip", title="Add a tip",
         ios="After you enter the amount for Tap to Pay or a manual payment, hand the phone to the client. They pick 15%, 20%, 25%, Custom or No tip.",
         web="In <b>Take a payment</b>, pick a tip from the <b>Tip</b> menu, or leave it on <b>No tip</b>. Clients paying by link can add a tip on the pay page.",
         note="Tips go to the person who did the service. You can turn tips off or change the choices in Payment settings."),
]
PAY_LINKS_MORE = [
    dict(id="link-fees", ios_clip="ios-ht-link-fees", web_clip="web-ht-link-fees", title="See what the client pays",
         ios="When you enter the amount for a deposit link, you&rsquo;ll see what the client pays and what you receive before you send it.",
         web="In <b>Take a payment</b>, enter the amount and choose <b>Send link</b>. The client sees the processing fee at checkout, and you receive the full amount you entered."),
]


# ---------------------------------------------------------------- Messages guide
messages ='<main class="rs" data-platform="ios">' + guide_hero(
    "Messages",
    "Text clients <em>without switching apps</em>",
    "Every client conversation lives in Messages: texts from your shop&rsquo;s number and Instagram DMs, side by side. Here&rsquo;s how each part works on iPhone and on the web.",
    [("inbox", "Inbox &amp; replies"), ("deposits", "Deposit requests"), ("instagram", "Instagram DMs"), ("number", "Your texting number")],
) + step(
    "inbox", 1, "Find a conversation and reply",
    "Messages lists every client thread, newest first. Open one, type your reply, and the client gets a text from your shop&rsquo;s number.",
    ["Open the menu and tap <b>Messages</b>.",
     "Filter with <b>All</b>, <b>Texts</b> or <b>Instagram</b>, or search at the bottom.",
     "Tap a conversation, type your reply and tap <b>send</b>."],
    ["Click <b>Messages</b> in the left sidebar.",
     "Pick a conversation, or search at the top of the list.",
     "Type in <b>Write a text&hellip;</b> and click <b>Send</b>."],
    ios_clip("ios-text", "Opening a conversation and typing a reply in the iPhone app", [[5.2, 9.1, 1.3, 50, 96]])
    + web_clip("web-text", "Opening a conversation and typing a reply on the web", "getbookking.com/app/messages"),
    "<strong>Save time with quick replies.</strong> Tap <b>+</b> then <b>Quick reply</b> to drop in a saved answer. You can edit the list in Messaging settings.",
    more=MSG_INBOX_MORE,
) + step(
    "deposits", 2, "Ask for a deposit right in the chat",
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
    more=MSG_DEPOSIT_MORE,
) + step(
    "instagram", 3, "Answer Instagram DMs next to your texts",
    "Connect your professional Instagram account and new DMs land in Messages with an Instagram label. Reply from the app or the web.",
    ["In Messages, tap <b>&middot;&middot;&middot;</b> then <b>Settings</b>.",
     "Tap <b>Connect Instagram</b> and sign in to your business or creator account.",
     "New DMs show up under <b>All</b> and <b>Instagram</b>. Tap one to reply."],
    ["In Messages, click <b>Messaging settings</b>.",
     "Under Instagram, click <b>Connect Instagram</b> and sign in.",
     "New DMs show up in your conversation list. Click one to reply."],
    ios_mock("ios-instagram.html", "Illustration of replying to an Instagram DM in the iPhone app")
    + web_mock("web-instagram.html", "Illustration of replying to an Instagram DM on the web", "getbookking.com/app/messages"),
    "<strong>Instagram&rsquo;s rule:</strong> you can reply within 24 hours of the client&rsquo;s last message. Available on paid plans with a business or creator account.",
    more=MSG_IG_MORE,
) + '''
    <section class="rs-step" id="number">
      <div class="rs-wrap">
        <header class="rs-step-head rs-reveal">
          <span class="rs-step-num">4</span>
          <h2>Your shop&rsquo;s texting number</h2>
          <p>Texts go out from your business number, not your personal phone, and every reply comes back to Messages on iPhone and the web.</p>
        </header>
        <div class="rs-facts rs-reveal">
          <div class="rs-fact"><h3>One number clients know</h3><p>Clients see your shop&rsquo;s texting number on every text, so conversations stay with the business.</p></div>
          <div class="rs-fact"><h3>Clients opt in</h3><p>Clients agree to texts by replying YES. If someone replies STOP, texting turns off for them and the conversation shows it.</p></div>
          <div class="rs-fact"><h3>Booking updates send themselves</h3><p>When you confirm or decline a booking request, the client gets a text automatically.</p></div>
          <div class="rs-fact"><h3>Numbers for your team</h3><p>On Studio and Shop plans, team members can have their own texting number. See <a href="/pricing">pricing</a> for details.</p></div>
        </div>
      </div>
    </section>''' + next_band(
    "Next: Payments", "Balances, card payments, Tap to Pay on iPhone and pay links.", "/resources/payments", "Read the Payments guide",
) + "\n  </main>"

page("resources/messages.html", "Messages guide — Get Bookking Resources",
     "How to text clients, request deposits, and answer Instagram DMs in Get Bookking, on iPhone and on the web.",
     "/resources/messages", messages)

# ---------------------------------------------------------------- Payments guide
TTP_IOS = f'''<div class="rs-demo" data-only="ios">
            <div class="rs-stage rs-stage--ios" data-demo>
              <div class="rs-media"><video muted loop playsinline preload="none" poster="/assets/tap-to-pay/card-to-iphone-1x1.jpg" data-src="/assets/tap-to-pay/card-to-iphone-9x16-us-en.mp4" aria-label="A customer taps a card near the top of an iPhone to pay"></video></div>
              {REPLAY}
            </div>
            <p class="rs-demo-cap">Tap to Pay on iPhone</p>
          </div>'''
TTP_WEB = '''<div class="rs-demo" data-only="web">
            <div class="rs-facts">
              <div class="rs-fact"><h3>Tap to Pay stays on iPhone</h3><p>Contactless payments need the iPhone app. At your desk, use <a href="#take">Take a payment</a> and either enter the card or text the client a pay link.</p></div>
              <div class="rs-fact"><h3>Same balance everywhere</h3><p>Tap to Pay charges from the app show up in the web Activity list right away, with the fee next to each payment.</p></div>
            </div>
          </div>'''

payments = '<main class="rs" data-platform="ios">' + guide_hero(
    "Payments",
    "Get paid <em>your way</em>",
    "See what&rsquo;s coming in, take a card in person or online, and send pay links by text. Here&rsquo;s how payments work on iPhone and on the web.",
    [("balance", "Balance &amp; activity"), ("take", "Take a payment"), ("tap", "Tap to Pay"), ("links", "Pay links")],
) + step(
    "balance", 1, "See your balance and every payment",
    "Your total balance sits at the top, split into what&rsquo;s ready to pay out and what&rsquo;s still on the way. Every charge, refund and payout is listed underneath.",
    ["Open the menu and tap <b>Payments</b>.",
     "Tap <b>View details</b> to see available, available soon and this month.",
     "Scroll to <b>Recent transactions</b> and filter by <b>Payments</b> or <b>Payouts</b>."],
    ["Click <b>Payments</b> in the left sidebar.",
     "Your balance and payout figures are at the top.",
     "Use the <b>Activity</b> filters and search to find a payment, or export a CSV."],
    ios_clip("ios-payments", "Viewing the balance and recent transactions in the iPhone app", [[1.6, 4.3, 1.25, 50, 24]])
    + web_clip("web-payments", "Viewing the balance and activity on the web", "getbookking.com/app/payments"),
    "<strong>Withdraw to bank</strong> sends your available balance to the bank account on your Stripe payout account.",
    more=PAY_BALANCE_MORE,
) + step(
    "take", 2, "Take a payment by card or link",
    "Charge a client for a service in a few taps. You&rsquo;ll see exactly what the client pays and what you receive before you continue.",
    ["In Payments, tap <b>Manual payment</b>.",
     "Enter the amount or tap a suggestion. Check <b>Customer pays</b> and <b>You receive</b>.",
     "Tap <b>Continue</b> and enter the card details."],
    ["In Payments, click <b>Take a payment</b>.",
     "Enter the amount, what it&rsquo;s for and the client.",
     "Choose <b>Card</b> to enter it now, or <b>Send link</b> to text the client a pay link."],
    ios_clip("ios-manual", "Entering $100 for a manual payment and seeing the fee breakdown in the iPhone app", [[2.5, 5.5, 1.3, 50, 28]])
    + web_clip("web-take", "Filling in Take a payment and choosing Send link on the web", "getbookking.com/app/payments"),
    "<strong>Fees:</strong> the processing and service fee is added at checkout, so on a $100 service the client pays $104.37 and you receive $100.",
    more=PAY_TAKE_MORE,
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
    'New to it? See <a href="/tap-to-pay">Tap to Pay on iPhone</a> for what you need to get started.',
) + step(
    "links", 4, "Send deposit and pay links",
    "Hold a booking with a deposit or collect the full amount ahead of time. The client gets a secure Stripe link by text and pays on their own phone.",
    ["In Payments, tap <b>Deposit link</b>, or open a conversation and tap <b>+</b>.",
     "Choose <b>Request deposit</b> or <b>Request payment</b>.",
     "Enter the amount, tap <b>Create link</b>, then <b>Send</b>."],
    ["Open the client&rsquo;s conversation in <b>Messages</b> and click <b>+</b>.",
     "Choose <b>Request deposit</b> or <b>Request payment</b>.",
     "Enter the amount and click <b>Send deposit link</b>."],
    ios_clip("ios-deposit", "Requesting a deposit from a conversation in the iPhone app", [[3.6, 6.3, 1.3, 50, 20]])
    + web_clip("web-deposit", "Requesting a deposit from a conversation on the web", "getbookking.com/app/messages"),
    'More on texting clients in the <a href="/resources/messages">Messages guide</a>.',
    more=PAY_LINKS_MORE,
) + next_band(
    "Next: Messages", "Reply to clients, request deposits and answer Instagram DMs.", "/resources/messages", "Read the Messages guide",
) + "\n  </main>"

page("resources/payments.html", "Payments guide — Get Bookking Resources",
     "How to see your balance, take card payments, use Tap to Pay on iPhone, and send pay links in Get Bookking, on iPhone and on the web.",
     "/resources/payments", payments)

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
        <p class="rs-hero-lead">Short guides with real screen recordings for every part of the app. Each one shows the steps on iPhone and on the web.</p>
      </div>
    </section>

    <div class="rs-bar">
      <div class="rs-bar-inner">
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
          <p>Pick a feature to see how it works, step by step, with a recording of the real app.</p>
        </div>
        <div class="rs-grid">
          <a class="rs-card rs-reveal" href="/resources/messages" data-card="messages" data-keywords="text texting sms instagram dm deposit quick reply inbox number">
            <div class="rs-card-art"><img class="art-web" src="{R}web-text.jpg" alt="" loading="lazy" width="330" height="206" /><img class="art-phone" src="{R}ios-text.jpg" alt="" loading="lazy" width="128" height="278" /></div>
            <div class="rs-card-body"><p class="rs-eyebrow" style="margin:0">Messages</p><h3>Text clients from your shop</h3><p>Reply to texts and Instagram DMs, send quick replies and request deposits in the chat.</p><span class="rs-card-link">Read the guide &rarr;</span></div>
          </a>
          <a class="rs-card rs-reveal" href="/resources/payments" data-card="payments" data-keywords="payment pay card tap to pay balance payout withdraw deposit link stripe fees refund">
            <div class="rs-card-art"><img class="art-web" src="{R}web-payments.jpg" alt="" loading="lazy" width="330" height="206" /><img class="art-phone" src="{R}ios-payments.jpg" alt="" loading="lazy" width="128" height="278" /></div>
            <div class="rs-card-body"><p class="rs-eyebrow" style="margin:0">Payments</p><h3>Get paid your way</h3><p>Check your balance, take a card, use Tap to Pay on iPhone and send pay links by text.</p><span class="rs-card-link">Read the guide &rarr;</span></div>
          </a>
          {soon("bookings", "Bookings &amp; calendar", "Approve requests, add appointments and manage your day.", I_CAL, "requests calendar appointment schedule confirm decline")}
          {soon("website", "Website builder", "Pick a template, edit sections and share your booking page.", I_WEB, "site template domain design")}
          {soon("team", "Team &amp; payouts", "Invite your team, set roles and split pay.", I_TEAM, "staff roles split payouts")}
          {soon("bookings", "Clients", "Client profiles, notes and booking history.", I_CLIENT, "client profile notes history")}
          {soon("all", "Getting started", "Set up your shop on day one, on iPhone or desktop.", I_START, "setup start trial plan stripe")}
          {soon("payments", "Insights", "See revenue, bookings and what&rsquo;s coming up.", I_CHART, "insights revenue reports")}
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
