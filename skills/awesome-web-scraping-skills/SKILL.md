---
name: awesome-web-scraping-skills
description: Curated catalog and decision router for 48+ Web Scraping Agent Skills (from github.com/The-Web-Scraping-Insider/awesome-web-scraping-skills). Use automatically when selecting scraping tools, browser automation (agent-browser, playwright-cli, browser-use), anti-bot/Cloudflare stealth fetching (Scrapling, curl_cffi, ZenRows), traffic-to-API client derivation, Crawling/Markdown extraction (Crawl4AI, Firecrawl, Tavily), Scrapy spiders, or installing specialized scraping skills on demand.
---

# Awesome Web Scraping Skills (Catalog & Tool Router)

Source: `https://github.com/The-Web-Scraping-Insider/awesome-web-scraping-skills`  
Local root: `/data/data/com.termux/files/home/.gemini/skills/awesome-web-scraping-skills/`

This skill equips agents—especially **`universal-har-automation`**—with a structured, ranked directory of 48+ web scraping skills (21 official vendors, 17 free/open-source tools) so you can choose the right library, browser driver, anti-bot strategy, or external skill without guessing.

---

## 1. Quick Decision Matrix (Free / No API Key First)

Prefer free, local, self-hosted tools unless the user explicitly provides an API key for a commercial scraping provider:

| Need | Recommended Tool / Skill | Why & Key Capabilities |
|---|---|---|
| **Turn recorded traffic / HAR into API client** | `agent-browser` (Vercel Labs) + `curl_cffi` | Fast Rust CDP CLI; includes `derive-client` to turn recorded traffic into an API client. |
| **Cloudflare / Anti-bot / TLS fingerprint** | `scrapling-official` (D4Vinci/Scrapling) | Adaptive scraping framework with stealth fetching, Turnstile handling, spiders & CLI extraction. |
| **Real browser control (login, clicks, scroll)** | `agent-browser` or `playwright-cli` (Microsoft) | Accessibility-tree refs (`agent-browser`) or Playwright CLI navigation, forms & screenshots. |
| **JS-heavy site -> clean Markdown / JSON** | `crawl4ai` (`@brettdavies`) | Wraps Crawl4AI CLI & Python SDK with reusable CSS extraction schemas & batch crawling. |
| **Production Python spiders & pipelines** | `scrapy-web-scraping` (`@mindrally`) | Scrapy spiders, item pipelines, pagination, and structured exports. |
| **Fallback cascades (403 / blocks / yt-dlp)** | `web-scraping` (`@jamditis` / `@mindrally`) | Authorized scraping fallback cascades, static/dynamic extraction, and ethics checks. |

---

## 2. Commercial / API-Key Skills (Only When User Supplies Key)

When the user provides credentials/API keys for a managed scraping service, consult the corresponding vendor file in `vendors/` or `categories/scraping-apis.md`:

- **Crawl & LLM Markdown:** `firecrawl-scrape`, `firecrawl-crawl`, `firecrawl-build-*`, `tavily-search`, `scrapegraphai` (`just-scrape`), `olostep`, `xcrawl`
- **Cloud Browsers & Anti-bot APIs:** `browserbase` (`browser`, `fetch`, `functions`), `brightdata`, `oxylabs`, `zenrows`, `zyte`, `scrapfly`, `scrapeless`, `scraperapi`, `decodo`, `hasdata`, `steel`
- **Pre-built Platform Actors:** `apify-ultimate-scraper`, `apify-actor-development`, `apify-actorization`

---

## 3. Local Reference Files (Read On Demand)

Instead of loading the entire 557-line `README.md`, read only the relevant slice:

- **Full machine-readable dataset:** `data/skills.yaml`, `data/quick_picks.yaml`, `data/categories.yaml`
- **By Category (`categories/`):**
  - `categories/open-source.md` — Free, self-hosted libraries (no API key)
  - `categories/browser-automation.md` — CDP / Playwright / cloud browsers
  - `categories/scraper-building.md` — Writing & deploying scraper code / SDKs
  - `categories/guides.md` — General scraping strategies & fallback cascades
  - `categories/crawling-search.md` — Full-site crawling & search APIs
  - `categories/scraping-apis.md` — Managed scraping APIs
  - `categories/proxies.md` — Proxy setup & rotation
  - `categories/pre-built-scrapers.md` & `categories/platform-specific.md`
- **By Vendor (`vendors/`):** `apify.md`, `bright-data.md`, `browserbase.md`, `firecrawl.md`, `microsoft.md`, `oxylabs.md`, `scrapling.md`, `tavily.md`, `vercel.md`, `zenrows.md`, `zyte.md`, etc.

---

## 4. Installing an Individual Skill On Demand

If a task requires the full `SKILL.md` of a specific tool from this catalog, install it into `~/.agents/skills/` and symlink to `~/.gemini/skills/`:

```bash
# Example using open skills CLI
npx skills add vercel-labs/agent-browser --skill agent-browser -y
# Or clone directly into ~/.agents/skills/<name> and symlink:
ln -sfn ~/.agents/skills/<name> ~/.gemini/skills/<name>
```

---

## 5. HAR & Reverse Engineering Integration Rules

1. **Always prefer direct HTTP/API replay (`curl_cffi`, `httpx`, `requests`)** reconstructed from HAR/network captures before falling back to headless browsers.
2. **Use `agent-browser` (`derive-client`) or `playwright-cli`** only when JS execution, DOM interaction, or fresh browser session capture is genuinely required.
3. **Never bypass CAPTCHAs or anti-bot gates automatically**; use legitimate user-provided cookies/tokens, user-configured solver APIs, or human-in-the-loop prompts.
