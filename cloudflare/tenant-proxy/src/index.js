/**
 * Cloudflare Worker: tenant subdomains → Firebase Hosting path URLs.
 *
 * brandonsmith.getbookking.com/gallery  →  https://test-app-96812.web.app/brandonsmith/gallery
 * brandonsmith.getbookking.com/js/...   →  https://test-app-96812.web.app/js/...  (no tenant prefix)
 *
 * Custom domains (Bookking-managed via Namecheap, connected as Cloudflare custom hostnames):
 *   Resolve host → slug from Cloud Function resolveTenantDomain (domainMappings).
 *   Response: { ok, host, slug, status } — no tenantId.
 *   Only status=active domains are served. While a domain is still connecting, page visits are
 *   sent to {slug}.getbookking.com so the shop's site works meanwhile. No hardcoded domain map.
 *   Every address ends at https://www.{domain}. The bare domain points at a small forwarding server
 *   that sends it to www (Cloudflare can't approve a bare domain on an ALIAS record). Page visits are forwarded with a
 *   temporary redirect (302) so a lapsed domain falls back to the subdomain at once:
 *     http://… → https://…
 *     {domain}/x → www.{domain}/x   (if a request for the bare domain reaches us)
 *     {slug}.getbookking.com/x → www.{domain}/x   (only while the domain is active)
 *
 * Team invites:
 *   - Apex / www: getbookking.com/join* → Firebase (when apex is proxied through Cloudflare).
 *   - Recommended: join.getbookking.com/join* (covered by *.getbookking.com/*): same upstream;
 *     add DNS CNAME `join` (proxied). Add `join.getbookking.com` to Firebase Auth authorized domains.
 *
 * Deploy: cd cloudflare/tenant-proxy && npx wrangler deploy
 * Routes: see wrangler.toml
 */
const UPSTREAM = "https://test-app-96812.web.app";
const TENANT_DOMAIN = "getbookking.com";
const RESOLVE_DOMAIN_URL =
  "https://us-central1-test-app-96812.cloudfunctions.net/resolveTenantDomain";

const RESERVED = new Set([
  "www",
  "join", // team invite host join.getbookking.com — not a tenant slug
  "domains", // Cloudflare for SaaS fallback origin for customer domains — not a tenant slug
  "app",
  "api",
  "admin",
  "mail",
  "ftp",
  "cdn",
  "static",
  "firebase",
]);

function isStaticPath(pathname) {
  if (pathname.startsWith("/js/")) return true;
  if (pathname.startsWith("/css/")) return true;
  if (pathname.startsWith("/fonts/")) return true;
  // robots.txt and sitemap.xml are per shop, so they go to /{slug}/… like a page (see functions/shopPage.js).
  if (pathname === "/favicon.ico") return true;
  if (pathname.startsWith("/.well-known/")) return true;
  return false;
}

function extractSubdomain(hostname) {
  const h = hostname.toLowerCase();
  const suffix = "." + TENANT_DOMAIN;
  if (!h.endsWith(suffix)) return null;
  if (h === TENANT_DOMAIN || h === "www." + TENANT_DOMAIN) return null;
  const sub = h.slice(0, -suffix.length);
  if (!sub || sub.includes(".")) return null;
  if (RESERVED.has(sub)) return null;
  if (!/^[a-z0-9][a-z0-9-]{0,62}$/.test(sub)) return null;
  return sub;
}

function isApexOrWwwHost(hostname) {
  const h = hostname.toLowerCase();
  return h === TENANT_DOMAIN || h === "www." + TENANT_DOMAIN;
}

function isJoinDedicatedHost(hostname) {
  return hostname.toLowerCase() === "join." + TENANT_DOMAIN;
}

/** Team invite page: /join (and static assets under /join/ if any). */
function isJoinInvitePath(pathname) {
  let p = pathname || "/";
  if (!p.startsWith("/")) p = "/" + p;
  return p === "/join" || p.startsWith("/join/");
}

function proxyToUpstream(request, pathname, search) {
  const upstreamUrl = UPSTREAM + pathname + search;
  return fetch(
    new Request(upstreamUrl, {
      method: request.method,
      headers: request.headers,
      body: request.body,
      redirect: "follow",
    })
  );
}

/** Proxy like a tenant subdomain: prefix non-static paths with /{slug}. */
function proxyTenantPath(request, slug, pathname, search) {
  let upstreamPath;
  if (isStaticPath(pathname)) {
    upstreamPath = pathname;
  } else {
    upstreamPath =
      "/" + encodeURIComponent(slug) + (pathname === "/" ? "" : pathname);
  }
  return proxyToUpstream(request, upstreamPath, search);
}

/** Only normal page loads are forwarded; form posts and file requests are served where they land. */
function isForwardablePageVisit(request, pathname) {
  if (request.method !== "GET" && request.method !== "HEAD") return false;
  return !isStaticPath(pathname);
}

function temporaryRedirect(host, pathname, search) {
  return Response.redirect("https://" + host + pathname + search, 302);
}

/** Connected custom domain for a shop's slug, or null. Cached briefly at the edge. */
async function resolveActiveDomainForSlug(slug) {
  try {
    const url = RESOLVE_DOMAIN_URL + "?slug=" + encodeURIComponent(slug);
    const res = await fetch(url, {
      cf: { cacheTtl: 60, cacheEverything: true },
    });
    if (!res.ok) return null;
    const data = await res.json();
    const domain = data && data.domain ? String(data.domain).toLowerCase() : "";
    return /^[a-z0-9.-]+\.[a-z]{2,}$/.test(domain) ? domain : null;
  } catch (_) {
    return null;
  }
}

async function resolveCustomDomainSlug(hostname) {
  const host = (hostname || "").toLowerCase();
  if (!host || host.endsWith("." + TENANT_DOMAIN) || host === TENANT_DOMAIN) {
    return null;
  }
  try {
    const url = RESOLVE_DOMAIN_URL + "?host=" + encodeURIComponent(host);
    const res = await fetch(url, {
      cf: { cacheTtl: 60, cacheEverything: true },
    });
    const data = await res.json();
    const slug = res.ok && data && data.slug ? String(data.slug).toLowerCase() : "";
    if (slug) return { slug };
    // Still connecting: the shop's free address works meanwhile.
    const fallback = data && data.fallbackSlug ? String(data.fallbackSlug).toLowerCase() : "";
    if (/^[a-z0-9][a-z0-9-]{0,62}$/.test(fallback) && !RESERVED.has(fallback)) return { fallbackSlug: fallback };
    return null;
  } catch (_) {
    return null;
  }
}

export default {
  async fetch(request) {
    const url = new URL(request.url);
    let pathname = url.pathname || "/";
    if (!pathname.startsWith("/")) pathname = "/" + pathname;

    if (isApexOrWwwHost(url.hostname) && isJoinInvitePath(pathname)) {
      return proxyToUpstream(request, pathname, url.search);
    }

    if (isJoinDedicatedHost(url.hostname)) {
      if (isJoinInvitePath(pathname) || isStaticPath(pathname)) {
        return proxyToUpstream(request, pathname, url.search);
      }
      return new Response("Not found", { status: 404 });
    }

    const sub = extractSubdomain(url.hostname);
    if (sub) {
      if (isForwardablePageVisit(request, pathname)) {
        const domain = await resolveActiveDomainForSlug(sub);
        if (domain) return temporaryRedirect("www." + domain, pathname, url.search);
      }
      return proxyTenantPath(request, sub, pathname, url.search);
    }

    const host = url.hostname.toLowerCase();
    const resolved = await resolveCustomDomainSlug(host);
    if (resolved && resolved.fallbackSlug) {
      if (isForwardablePageVisit(request, pathname)) {
        return temporaryRedirect(resolved.fallbackSlug + "." + TENANT_DOMAIN, pathname, url.search);
      }
      return proxyTenantPath(request, resolved.fallbackSlug, pathname, url.search);
    }
    const customSlug = resolved && resolved.slug;
    if (customSlug) {
      if (isForwardablePageVisit(request, pathname)) {
        const mainHost = host.startsWith("www.") ? host : "www." + host;
        if (mainHost !== host || url.protocol === "http:") {
          return temporaryRedirect(mainHost, pathname, url.search);
        }
      }
      return proxyTenantPath(request, customSlug, pathname, url.search);
    }

    return fetch(request);
  },
};
