<p align="center">
  StupidGreen &mdash; A fast static blog generator built on top of <a href="https://github.com/supranim/supranim">Supranim</a><br>
  Compiled &bullet; Lightweight &bullet; Fast &bullet; 👑 Written in Nim language
</p>

<p align="center">
  <code>nimble install stupidgreen</code>
</p>

## 😍 Key Features
- 🔥 **Compiled**, extremely **lightweight**, **super fast!**
- Markdown support for writing content with YAML frontmatter
- Blog capabilities with support for **tags** and **categories**
- Support for pages and nested structure (`pages/projects/x.md` to `/projects/x`)
- **RSS/Atom feed** + **sitemap.xml** + **llms.txt** generation
- Lazy loading of iframes, images and other media
- Search functionality with support for fuzzy search and search suggestions
- **`/llms.txt`** from `pages/llms.md` (LLM-friendly plain text)
- **Reading time** & body-derived **excerpts** with "Continue reading" links
- **OpenGraph Image generation** for social media sharing
- **Multilingual content** (opt-in): lang-suffixed files, per-language
  URLs, header language switcher and `hreflang` alternates for SEO
- Automatic **CSS/JS bundling and minification** on `build`
  ([Squeezy](https://github.com/openpeeps/squeezy)): configured asset
  lists merged into `cache/bundle.css` + `cache/bundle.js` (bundled
  sources are never copied as standalone files)
- Backend **code highlighting** with line numbers (no client script)
- Media **uploads** (`storage/uploads/` → `/media/<uuid>.webp`):
  metadata stripped, UUID-renamed, images converted to WebP
- **Pages-only mode** (`mode: pages`): custom-route sites without the
  blogging system, with per-page layout views
- Easy to extend with custom **CSS** and **JS**

## About
StupidGreen is a static blog generator written in [Nim](https://nim-lang.org). It takes a
directory of Markdown files and generates a fully static website, powered by [Supranim](https://supranim.com),
[Tim Engine](https://github.com/openpeeps/tim), [Marvdown](https://github.com/openpeeps/marvdown) and [OpenParser](https://github.com/openpeeps/openparser) (lock-free FBE persistence).

## 🚀 Getting Started

```bash
stupidgreen new my-blog && cd my-blog

stupidgreen post "Hello World"   # create a new post
stupidgreen run --sync           # development server with live reload
stupidgreen build .              # generate the static site into `_build/`
```

## StupidGreen project structure

```
my-blog/
├── stupidgreen.config.yaml      # site configuration
├── posts/                   # blog posts (title, date, tags, draft, ...)
│   ├── index.md             # homepage intro (blog index) when no pages/index.md
│   └── hello-world.md
├── pages/                   # standalone pages, mapped to their URL path
│   ├── index.md             # homepage intro, rendered above the post list
│   ├── about.md             # /about
│   ├── llms.md              # /llms.txt (plain text)
│   └── projects/
│       ├── index.md         # /projects
│       └── demo.md          # /projects/demo
├── assets/                  # optional `style.css` override
├── storage/
│   └── uploads/               # media drop zone (`photo.jpg` -> `/media/<uuid>.webp`)
└── themes/                  # Tim themes (see Themes below)
    └── default/             # built-in theme, seeded by `stupidgreen new`
        ├── theme.yaml       # theme manifest (name, version, author, ...)
        ├── layouts/         # page layouts (`base.timl`)
        ├── views/           # page views (`index`, `post`, `page`, `tag`, ...)
        └── partials/        # reusable snippets (`header`, `post-cards`, ...)
```

### Themes
StupidGreen renders pages with [Tim Engine](https://github.com/openpeeps/tim)
templates organized into themes. Every project has a `themes/` directory; the
active theme is selected with the top-level `theme` key in
`stupidgreen.config.yaml` (defaults to `"default"`):

```yaml
theme: "my-theme"
```

Each theme lives in `themes/<name>/` and starts with a `theme.yaml` manifest:

```yaml
name: "my-theme"
version: "0.1.0"
author: "Jane Doe"
url: "https://example.com/my-theme"
license: "MIT"
description: "A minimal theme that only restyles the homepage"
```

Views go in `views/`, layouts in `layouts/`, reusable snippets in `partials/`.
The built-in `default` theme provides `layouts/base.timl`,
`views/{index,post,page,tag,category,search}.timl` (plus `views/errors/`)
and `partials/{header,post-cards,pagination}.timl`.

A theme may override only the templates it cares about: anything missing
from the active theme falls back to the built-in `default` theme at render
time. This applies to views, layouts and `@include`d partials alike, so a
one-file theme is fully functional.

#### Example 1 — restyle the homepage
Create a theme that only replaces the blog index. Every other page keeps
rendering from `default`:

```
themes/minimal/
├── theme.yaml
└── views/index.timl
```

```timl
@include "header"
div.container.my-5
  h1.display-4: $this["config"]["metadata"]["title"]
  p.lead: $this["config"]["metadata"]["description"]
  if $this["intro"] != "":
    article: $this["intro"]
  @include "post-cards"
  @include "pagination"
```

```yaml
# stupidgreen.config.yaml
theme: "minimal"
```

```bash
stupidgreen build .   # index.html uses minimal, posts/pages use default
```

The `@include "header"` / `@include "post-cards"` lines above resolve to
`minimal/partials/` first and fall back to `default/partials/` when the
minimal theme doesn't ship them.

#### Example 2 — override a partial
Partials are shared snippets, so overriding one affects every view that
includes it. To render your own post cards, copy the original as a starting
point and edit it:

```bash
mkdir -p themes/minimal/partials
cp themes/default/partials/post-cards.timl themes/minimal/partials/
```

```timl
# themes/minimal/partials/post-cards.timl
div.post-list
  for $post in items($this["posts"]):
    article.mb-4
      h2.h5: $post["meta"]["title"]
      a href=$post["url"]: "Read more →"
```

#### Example 3 — full custom layout
Override `layouts/base.timl` to take over the whole HTML shell (head, CSS,
navbar, footer). Views stay compatible as long as the layout renders the
view output where `base.timl` does:

```bash
mkdir -p themes/minimal/layouts
cp themes/default/layouts/base.timl themes/minimal/layouts/
```

#### Notes
- Missing `themes/default/` files are seeded automatically on `new`,
  `start` and `build` without overwriting your customizations, so old
  projects upgrade themselves on first run.
- An unknown theme name fails fast and lists the available themes, e.g.
  `Active theme not found: nope. Available themes: minimal, default`.
- In development (`start --sync`) theme files hot-reload in the browser.

### Asset pipeline
On `build` — and at startup on `run`, so the dev server serves the same
files — every stylesheet in the theme `assets/` dirs is merged into
`assets/bundle.css` and every script into `assets/bundle.js` (minified) —
powered by
[Squeezy](https://github.com/openpeeps/squeezy). Files named under
`assets.css`/`assets.js` come first, in listed order; every other
`*.css`/`*.js` in `assets/` is picked up automatically (vendored
`*.min.css` is inlined raw and first, so keep frameworks first for the
cascade and `@charset`; `*.min.js` is inlined raw too). The emitted
output is validated, and any failure (a listed file missing, a bundling
or validation error) fails the command.

```yaml
# stupidgreen.config.yaml
assets:
  bundle: true                          # opt out with `false`
  css: ["bootstrap.min.css", "style.css", "sweetsyntax.css", "print.css"]  # merged -> bundle.css, in order
  js: ["app.js"]                        # merged -> bundle.js, in order
```

Custom themes link the two bundles — only `bundle: false` disables the
pipeline (and keeps the old copy-everything behavior):

```timl
link rel="stylesheet" href=url("/assets/bundle.css")
script type="text/javascript" src=url("/assets/bundle.js")
```

Bundled sources are never copied as standalone files: the build output
ships `bundle.css`, `bundle.js` and the remaining static files (images,
fonts, ...) under `assets/`. Theme assets keep their source location
(`themes/<name>/assets/`). When running the dev server, the same merged
view is staged into the project `cache/` dir (gitignored scratch —
safe to delete) and served from there.

Existing projects (whose config has no `assets` section) get the same
behavior automatically: bundling is on and every stylesheet/script is
discovered. The dev server (`run`) watches theme assets: CSS/JS saves
rebuild the bundles and reload the browser, no restart needed.

### Media uploads
Drop files into `storage/uploads/` and reference them by bare filename
in markdown and `cover` (`![alt](photo.jpg)`, `cover: "photo.jpg"`).
On `build` — and at startup on `run` — every upload is stripped of
metadata tags (via [Striptease](https://github.com/openpeeps/striptease)),
renamed to a UUID and written to `media/` (`_build/media/`, served at
`/media/*`; `cache/media/` on `run`). Images are also converted to
WebP (via [image](https://github.com/nimbase/image)); anything else
keeps its lowercased extension (`<uuid>.mp4`, `<uuid>.wav`). Animated
GIFs stay `.gif` (a conversion would keep the first frame only).
References are rewritten to the final `/media/<uuid>.<ext>` URL at
render time; unchanged files reuse their UUID (stable URLs, tracked in
`storage/stupidgreen.db`), orphan outputs are pruned, and any failure
(unreadable, corrupt or unencodable file) fails the command.

```yaml
# stupidgreen.config.yaml
media:
  enable: true      # opt out with `false` (references stay raw)
  webpQuality: 80   # WebP quality for converted images (1..100)
  maxWidth: 1920    # downscale large photos first (`0` keeps originals)
```

### OpenGraph images
Opt-in social cards: with `ogimage.enable`, `build` renders one
1200x630 PNG per post/page into `media/og/` (served at `/media/og/*`,
`posts-hello-world.png` for `/posts/hello-world`) and every page head
gains `og:title` / `og:description` / `og:image` + `twitter:card` tags.
Cards are built from frontmatter (`title`, `excerpt`, first tag as
badge, `cover` as background photo with overlay when the file
resolves) via [ogimage](https://github.com/nimbase/ogimage) — no
browser needed. Filenames are deterministic (stable across rebuilds),
stale cards are cleared each build, and unrenderable cards warn and
are skipped without failing the build. Generation is build-only: dev
pages reference the same URLs (404 until built).

```yaml
# stupidgreen.config.yaml
ogimage:
  enable: false     # opt in with `true`
  preset: "dark"    # dark | light | gradient | photo | minimal | brand
  site: ""          # footer label (defaults to the site title)
  logo: ""          # optional project-relative logo drawn on every card
  scale: 1.0        # 2.0 = retina 2400x1260 output
  fontTitle: ""     # optional project-relative fonts (else OGIMAGE_FONT*
  fontBody: ""      # env vars, else system fonts)
```

```markdown
---
title: "Hello World"
date: 2026-01-15
tags: [nim, blogging]
categories: [tutorial]
author: "George Lemon"
excerpt: "Optional custom excerpt"  # overrides the auto-generated one
cover: "sunset.jpg"  # an upload: rewritten to /media/<uuid>.webp
draft: false
---

Here is the sunset:

![Sunset over the hills](sunset.jpg)
```

### Post front matter

```markdown
---
title: "Hello World"
date: 2026-01-15
tags: [nim, blogging]
categories: [tutorial]
author: "George Lemon"
excerpt: "Optional custom excerpt"  # overrides the auto-generated one
cover: "sunset.jpg"  # an upload (`storage/uploads/`): rewritten to /media/<uuid>.webp
draft: false
---
```

Here is the sunset:

![Sunset over the hills](sunset.jpg)
```

### Pages
Any `.md` file in `pages/` becomes a standalone page at its path. `index.md` is
reserved for the *first page* of a directory (`pages/projects/index.md` → `/projects`).
The homepage always renders the blog index (`index.timl`): it shows the intro from
`pages/index.md` (or `posts/index.md`) above the list of post cards.

> Note: page files under reserved route paths (`/posts/*`, `/page/*`, `/tags/*`,
> `/categories/*`, `/search`, `/feed.xml`, `/sitemap.xml`, `/llms.txt`) are
> shadowed by those routes.

### Languages
Multilingual sites are opt-in. Enable them in `stupidgreen.config.yaml`:

```yaml
languages:
  enable: true
  default: "en"
  supported: ["en", "ro"]
```

Write one file per language using a lang suffix: `posts/hello-world.md`
plus `posts/hello-world.ro.md`, `pages/about.md` plus `pages/about.ro.md`.
The default language keeps bare file names and unprefixed URLs (`/about`,
`/posts/hello-world`); other languages live under `/<lang>/...`
(`/ro/about`, `/ro/posts/hello-world`). Scaffold a translation with
`stupidgreen post "Title" --lang ro`.

Translated pages render a language switcher in the header (listing only
existing translations) and `hreflang` alternates for SEO. Missing
translations have no fallback: the translated URL 404s. Feeds, tag/category
archives and search stay on their own language (the default feed excludes
translations); `pages/llms.<lang>.md` builds `/<lang>/llms.txt`.

### Configuration
`stupidgreen.config.yaml` supports metadata (title, description, url, author),
appearance (theme, container widths), header (search, notification), content
(reading time, excerpt length, read-more label, lazyload), languages
(opt-in translations, see above), pagination (`per_page`),
feed (kind `rss`/`atom`, limit) and navbar/footer links.

### ❤ Contributions & Support
- 🐛 Found a bug? [Create a new Issue](https://github.com/openpeeps/stupidgreen/issues)
- 👋 Wanna help? [Fork it!](https://github.com/openpeeps/stupidgreen/fork)
- 🎉 Spread the word! **Tell your friends about StupidGreen**

### 🎩 License
StupidGreen | `MIT` license. [Made by Humans from OpenPeeps](https://github.com/openpeeps).<br>
Copyright &copy; 2026 OpenPeeps & Contributors &mdash; All rights reserved.
