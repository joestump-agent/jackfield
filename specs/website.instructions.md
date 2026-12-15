---
description: "Use when changing the public website, its guides, the hosted privacy policy and terms, or the GitHub Pages workflow."
applyTo: "{website/**,docs/**,.github/workflows/website.yml}"
---

# Website

`website/` is a Docusaurus project that builds the public site for GitHub Pages. It is independent of the Xcode project.

## Commands

Run these in `website/`. CI runs the same `npm ci`, `npm run typecheck` and `npm run build`.

- `npm start` serves the site locally and reloads on changes.
- `npm run build` writes `website/build/`. It fails on a broken link or anchor, then runs `scripts/check-build.mjs`.
- Preview a build with a plain static file server. `docusaurus serve` redirects `.html` addresses, so the legal pages do
  not open there.

## Address

`docusaurus.config.ts` derives the site URL, base URL and repository links from `owner` and `repository` at the top of the
file. The current address is `https://joestump-agent.github.io/jackfield/`. `SITE_URL` and `SITE_BASE_URL` override it
for a custom domain. Links in `docs/`, the guides and the app name the repository themselves, so check them after a rename.
The app's legal links use `Constants.URLs.website`. The build check fails when it differs from the site's address. Released
versions of the app keep the address they shipped with, and GitHub Pages does not redirect after a rename.

## One source for each text

- `docs/` is a static directory of the site and is copied to its root unchanged. It is the only copy of `privacy.html`,
  `terms.html` and `legal/`. The app opens `legal/privacy-app-<language>.html` and `legal/terms-app-<language>.html`
  through `Constants.URLs`, so keep those paths. The build check reads the language list from `Constants.swift`.
- Do not add an `index.html` to `docs/`. The home page is `website/src/pages/index.tsx`.
- The LiteLLM and Ollama guides render `LiteLLM.md` and `Ollama.md` from the repository root. Keep those files valid both
  on GitHub and on the site, without relative links.
- The site imports the wordmark from `assets/branding/` and the app icons from the app's icon previews.
- `website/static/img/` holds reduced copies of images from `assets/iPhone/`. Replace them when those screenshots change.
- Leave out a screenshot that shows a removed feature until it is retaken, instead of describing around it.
- Every screenshot must come from Jackfield running in the iOS Simulator, never from OpenClient. Use neutral demo chats, and
  keep server addresses, keys, and MCP server names out of the picture.

## Content

- Follow `brand-voice.instructions.md`. Describe only shipped behavior that the code or a specification confirms, and use the labels
  that the app shows. Update the matching guide when that behavior changes.
- Do not offer a download until one exists.
- When a change adds a tool that reads device or personal data, the privacy policy changes with it in every language. The
  rule is in `agent-tool-calling.instructions.md`.
- Keep the credit to OpenClient and Arturo Carretero Calvo and the link to the license in the footer.

## Design and privacy

- The site loads only its own files. Do not add analytics, cookies, remote fonts, embeds or remote images. The build check
  rejects them.
- Colors follow `docs/css/style.css` and `assets/branding/icon.svg`: flat blue, silver and black, with green as a small
  accent. Draw pictures with the parts of the icon: rings, the blue bar and the grid.
- Support light and dark mode, narrow screens, keyboard use and Reduce Motion. Motion only answers a person's action.

## Deployment

`.github/workflows/website.yml` builds pull requests that touch the site or its sources. It deploys from `develop` on a push
to those paths, because a push to `main` also publishes an app release. GitHub offers a manual run only once the workflow is
on `main`. Pages must use **GitHub Actions** as its source, and the `github-pages` environment must allow `develop`. Only the
deploy job can write to Pages. Keep actions pinned to a commit.
