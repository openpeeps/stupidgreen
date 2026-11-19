# StupidGreen - A static blog generator for cool kids!
#
# (c) 2026 George Lemon | MIT License
#          Made by Humans from OpenPeeps

## OpenGraph card generation for `stupidgreen build`, powered by
## `pkg/ogimage` (pure-Nim raster, no browser needed). Opt-in via the
## `ogimage` config section: one 1200x630 PNG per post/page lands in
## `media/og/` (served at `/media/og/*`), built from the frontmatter
## `title`, `excerpt`, first tag (badge) and `cover` (background photo
## with overlay when the file resolves). Cards that fail to render warn
## and are skipped, never failing the build.

import std/[os, strutils, tables, options, algorithm]

import pkg/ogimage
import pkg/kapsis/interactive/prompts
import pkg/supranim/service/storage

import ./media
import ../../app/structs

const ogDirName* = "og"
  ## Subdirectory of `media/` holding the generated cards

proc ogPresetFor*(name: string): OgPreset =
  ## Maps the `ogimage.preset` config value to an ogimage preset.
  ## Unknown values warn and fall back to `opDark`.
  case name.strip().toLowerAscii()
  of "light": opLight
  of "gradient": opGradient
  of "photo": opPhoto
  of "minimal": opMinimal
  of "brand": opBrand
  of "dark", "": opDark
  else:
    displayWarning("Unknown ogimage preset \"" & name &
      "\", using \"dark\"")
    opDark

proc ogFileName*(url: string): string =
  ## Deterministic flat PNG name for a route URL (`/posts/foo` ->
  ## `posts-foo.png`, `/` -> `index.png`, `/ro/posts/foo` ->
  ## `ro-posts-foo.png`), so rebuilds are stable without a manifest.
  var segs: seq[string] = @[]
  for s in url.split('/'):
    if s.len > 0:
      segs.add(s)
  if segs.len == 0:
    return "index.png"
  segs.join("-") & ".png"

proc ogMediaPath*(url: string): string =
  ## Root-relative card path for a route (`/media/og/<name>.png`).
  ## Empty when disabled. Callers prepend their base URL: the absolute
  ## site URL in builds (`baseUrl()`), nothing in dev (root-relative).
  ## (`/media/*` is exempt from language prefixing, so no `siteUrl`
  ## routing is needed — plain concatenation matches it exactly.)
  if not globalStupidGreenConfig.ogimage.enable:
    return ""
  "/media/" & ogDirName & "/" & ogFileName(url)

proc siteLabel*(): string =
  ## Footer label drawn on every card: the configured `ogimage.site`,
  ## else the site title.
  let cfg = globalStupidGreenConfig.ogimage.site.strip()
  if cfg.len > 0:
    return cfg
  globalStupidGreenConfig.metadata.title.get("StupidGreen")

proc resolveProjectFile*(projectPath, p: string): string =
  ## Resolves a project-relative asset path (logo, fonts) to an absolute
  ## one; absolute paths pass through untouched, empty stays empty.
  let path = p.strip()
  if path.len == 0:
    return ""
  if isAbsolute(path):
    return path
  projectPath / path

proc coverAbsPath*(coverUrl, outMediaDir: string): string =
  ## Maps a resolved cover URL (`/media/<uuid>.<ext>`) to its absolute
  ## output file. Empty when the cover names no processed upload
  ## (raw filename with `media.enable: false`) or is missing on disk.
  if not coverUrl.startsWith("/media/"):
    return ""
  let abs = outMediaDir / extractFilename(coverUrl)
  if fileExists(abs):
    return abs
  ""

proc buildOgImage*(post: Post, coverPath, logoPath,
    fontTitle, fontBody: string): OgImage =
  ## Assembles a card from a doc's frontmatter meta: title, excerpt,
  ## first tag as badge, site label, preset/scale/fonts from config,
  ## and the cover as background photo with overlay when resolved.
  let cfg = globalStupidGreenConfig.ogimage
  result = newOgImage(post.meta.title, post.meta.excerpt,
    ogPresetFor(cfg.preset))
  if post.meta.tags.len > 0:
    result.content.badge = post.meta.tags[0].name
  result.content.site = siteLabel()
  if logoPath.len > 0:
    result.content.logoPath = logoPath
  result.scale = cfg.scale
  if fontTitle.len > 0:
    result.fontTitlePath = fontTitle
  if fontBody.len > 0:
    result.fontBodyPath = fontBody
  if coverPath.len > 0:
    result.background = imageBackground(coverPath)
    result.hasBackground = true

proc ogDocFor*(url: string, posts, pages: TableRef[string, Post]): Post =
  ## Doc serving `url` (pages win ties, mirroring route precedence).
  ## Empty Post when no doc serves the URL.
  if not pages.isNil and pages.hasKey(url):
    return pages[url]
  if not posts.isNil and posts.hasKey(url):
    return posts[url]
  Post()

proc ogSiteTitle*(): string =
  ## Fallback card title/description source: the site metadata.
  globalStupidGreenConfig.metadata.title.get("StupidGreen")

proc ogSiteDescription*(): string =
  globalStupidGreenConfig.metadata.description.get("")

proc ogTitleDescFor*(view, routePath: string,
    posts, pages: TableRef[string, Post]): (string, string) =
  ## Card title/description for a rendered route: the serving doc's
  ## frontmatter meta for post/page views (custom layouts included),
  ## the site metadata for listing views (`index`, `tag`, `category`,
  ## `search`) and routes with no doc.
  if view notin ["index", "tag", "category", "search"]:
    let doc = ogDocFor(routePath, posts, pages)
    if doc.meta.url.len > 0:
      return (doc.meta.title, doc.meta.excerpt)
  (ogSiteTitle(), ogSiteDescription())

proc collectOgDocs*(posts, pages: TableRef[string, Post],
    pagesMode: bool): seq[Post] =
  ## Every non-draft doc with a rendered route, sorted by URL.
  ## Blog-mode `pages["/"]` has no route (home is the index view) and
  ## is skipped; a URL present in both maps prefers the page.
  var seen = initTable[string, bool]()
  if not pages.isNil:
    for url, page in pages:
      if page.meta.draft:
        continue
      if not pagesMode and url == "/":
        continue
      result.add(page)
      seen[url] = true
  if not posts.isNil:
    for url, post in posts:
      if post.meta.draft or seen.hasKey(url):
        continue
      result.add(post)
  result.sort(proc(a, b: Post): int = cmp(a.meta.url, b.meta.url))

proc generateOgImages*(projectPath, outMediaDir: string,
    posts, pages: TableRef[string, Post], pagesMode: bool) =
  ## Renders one card per doc into `outMediaDir/og/`, clearing stale
  ## cards first. No-op when disabled. Failures warn and skip — a bad
  ## card never fails the build.
  let cfg = globalStupidGreenConfig.ogimage
  if not cfg.enable:
    return
  let disk = newLocalDriver(outMediaDir)
  try:
    disk.deleteDir(ogDirName, force = true)
  except CatchableError:
    discard # first run: nothing stale to clear
  var logo = resolveProjectFile(projectPath, cfg.logo)
  if logo.len > 0 and not fileExists(logo):
    displayWarning("OG image logo not found: `" & cfg.logo & "`, skipping logo")
    logo = ""
  var fontTitle = resolveProjectFile(projectPath, cfg.fontTitle)
  if fontTitle.len > 0 and not fileExists(fontTitle):
    displayWarning("OG image title font not found: `" & cfg.fontTitle &
      "`, falling back to system fonts")
    fontTitle = ""
  var fontBody = resolveProjectFile(projectPath, cfg.fontBody)
  if fontBody.len > 0 and not fileExists(fontBody):
    displayWarning("OG image body font not found: `" & cfg.fontBody &
      "`, falling back to the title font")
    fontBody = ""
  let docs = collectOgDocs(posts, pages, pagesMode)
  var rendered, skipped = 0
  for doc in docs:
    let cover = coverAbsPath(doc.meta.cover, outMediaDir)
    try:
      let og = buildOgImage(doc, cover, logo, fontTitle, fontBody)
      disk.writeBuffer(ogDirName / ogFileName(doc.meta.url), og.encodePng())
      inc rendered
    except CatchableError as e:
      displayWarning("Could not render OG image for `" & doc.meta.url &
        "`: " & e.msg & " — skipping")
      inc skipped
  displayInfo("OG images: " & $rendered & " rendered, " & $skipped &
    " skipped (" & $docs.len & " docs)")
