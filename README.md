# Zoryn

Landing page plus Project 1: your own page at `zoryn.fun/username`.
Static site on GitHub Pages, accounts and data on Supabase. Total cost: 0.

## Files

| File | What it does |
|---|---|
| `index.html` | The whole site (landing, login, editor, public pages) |
| `404.html` | Same as `index.html`. GitHub Pages serves it for `/username` so the router can take over |
| `config.js` | Your two Supabase values |
| `schema.sql` | Database, security rules and photo storage |
| `CNAME` | Tells GitHub Pages to use `zoryn.fun` |

If you ever edit `index.html`, upload the same file as `404.html` too.

## Setup

**1. Supabase**
1. Create a free project at supabase.com.
2. SQL Editor > New query > paste `schema.sql` > Run.
3. Authentication > Sign In / Providers > Email: turn **Confirm email** off (the built-in email sender is limited to a few emails an hour, so confirmation emails would block signups).
4. Project Settings > API: copy the **Project URL** and the **anon public** key into `config.js`.
5. Authentication > URL Configuration: set Site URL to `https://zoryn.fun`.

**2. GitHub**
1. Create a new public repo and upload all five files.
2. Settings > Pages > Deploy from branch > `main` / root.
3. Under Custom domain enter `zoryn.fun`, then tick Enforce HTTPS once it's available.

**3. DNS** (at wherever you bought zoryn.fun)

| Type | Name | Value |
|---|---|---|
| A | @ | 185.199.108.153 |
| A | @ | 185.199.109.153 |
| A | @ | 185.199.110.153 |
| A | @ | 185.199.111.153 |
| CNAME | www | `<your-github-username>.github.io` |

DNS can take from a few minutes to a few hours.

Until the domain works, test at `<username>.github.io`: name the repo `<username>.github.io` so the site sits at the root. A normal repo name puts it under `/repo-name/`, which breaks the `/username` routing.

## How it works

- `/` landing, `/login` sign up or log in, `/edit` your editor, `/anything` a public page.
- Anyone can read profiles. Only the owner can write their own row and their own photo folder (row-level security).
- User text is always escaped, and links must be `http`, `https` or `mailto`.

## v2 features

- Search box on the home page (`sharix` goes to `zoryn.fun/sharix`).
- Public view counter (one view per person per day) and a like button (login needed).
- Premium (test mode, no real payment): see who viewed and liked your page. The button only flips `is_premium`; before taking real money, set it from a server (Stripe webhook), not the browser.
- After updating files, run the new `schema.sql` in Supabase again. It is safe to re-run.

## SEO files

`robots.txt`, `sitemap.xml`, `llms.txt` and `icon.svg` must sit in the repo root next to `index.html`. Zoryn is described as a site by Sharik (founder) in the page tags, footer and structured data.

## Ideas for next

- Click counts per link
- Real link previews (needs a Cloudflare Pages function)
- Projects 2 and 3
