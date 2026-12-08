# porter.md — site

Marketing site for MediaPorter. Astro 5, static output, deployed to Cloudflare Pages.

## Stack

- **Astro 5** — static site generator. No JS shipped by default.
- **Cloudflare Pages** — host. `wrangler.toml` is in this folder.
- **Design tokens** live in `../brand/tokens.css` (imported by `src/styles/global.css`). Edit them there, not here.

## Develop

```bash
cd site
npm install
npm run dev          # http://localhost:4321
```

## Build & deploy

```bash
npm run build        # → dist/
npm run preview      # local preview of the built site
npm run deploy          # production: build + wrangler pages deploy (account ID-Sky)
npm run deploy:preview  # preview deploy of the current branch
```

The site and the `porter.md` zone live in the Cloudflare account **ID-Sky** (`d25ec8516e8bff3746a7e4a2052334bd`); the Pages project `porter-md` is served at `porter-md-7zk.pages.dev`, with `porter.md` as its custom domain.

Both run `scripts/deploy.sh`. It sets `CLOUDFLARE_ACCOUNT_ID` because the wrangler login sees several accounts, and a Pages `wrangler.toml` can't hold `account_id`. Wrangler 3 also caches the account in `node_modules/.cache/wrangler/pages.json`, and for `pages deploy` that cache wins over the variable, so the script deletes it first. A production deploy passes `--branch=main` (the project's production branch, checked 2026-12-08) and refuses to run unless `main` is checked out with no uncommitted changes under `site/`; `deploy:preview` deploys under the current branch name instead and refuses on `main`.

The first deploy needs `npx wrangler login` (one-time).

## Structure

```
site/
  astro.config.mjs       # site: https://porter.md, static output
  wrangler.toml          # Cloudflare Pages config
  package.json
  tsconfig.json
  public/
    favicon.svg          # mark, accent pink
  src/
    layouts/
      Base.astro         # <html>, head, header, footer slot
    components/
      Header.astro       # sticky vibrancy header with wordmark + .md TLD nod
      Footer.astro
      MarkAnimated.astro # hero mark with stroke-dasharray draw-in
    pages/
      index.astro        # landing: hero, features, how-it-works, download
      privacy.astro      # required for App Store
      support.astro      # required for App Store
      changelog.astro    # release notes (static for now; auto-gen later)
    styles/
      global.css         # resets, layout primitives, .md decorative styles
```

## Design notes

The site leans into the `.md` TLD: code-style accents (`## heading`, `# comments`, mono tags), monospace
for technical labels, syntax-coloured code strip in the hero. The structure stays macOS-native: vibrancy
header, dark surfaces, accent pink (`#EC4899`), SF Pro / SF Pro Rounded / SF Mono stack.

All visual tokens come from `../brand/`. Do not hard-code colours or fonts in components — extend
`brand/tokens.css` and re-import.

## What's intentionally not here

- **No tracking, no analytics.** The privacy page promises it; the site reflects it.
- **No webfont downloads.** macOS/iOS visitors get the real SF stack; others get system rounded/mono.
- **No JS framework.** Astro outputs static HTML. If a future feature needs an island (compare-view, e.g.),
  add it then — not preemptively.

## Notes for future updates

- When the App Store build ships, drop the email-capture form and replace it with a real download link
  (and a Mac App Store badge).
- Once `CHANGELOG.md` at repo root stabilizes a format, convert `pages/changelog.astro` to a content
  collection that reads from it directly.
- App icon master needs to be re-cut in a vector tool from `designideas/grok.jpg` before App Store
  submission — see `../brand/appstore/README.md`.
