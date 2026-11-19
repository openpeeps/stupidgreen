# StupidGreen OpenGraph image tests
#
# Builds a temporary project with `ogimage.enable: true` and verifies
# deterministic PNG output in `media/og/`, absolute `og:image` tags in
# post HTML, warn-and-skip on bad fonts, and no output when disabled.
# Pure mapping helpers are unit-tested below.
#
# (c) 2026 George Lemon | MIT License

import std/[os, osproc, strutils, tables, tempfiles, sequtils, unittest]
import pkg/ogimage
import ../src/service/provider/ogimage
import ../src/app/structs

proc fail(msg: string) =
  stderr.writeLine("FAILED: " & msg)
  quit(1)

const bmpFixture =
  "\x42\x4D" &               # BM
  "\x46\x00\x00\x00" &       # file size 70
  "\x00\x00\x00\x00" &
  "\x36\x00\x00\x00" &       # pixel offset 54
  "\x28\x00\x00\x00" &       # DIB 40
  "\x02\x00\x00\x00" &       # width 2
  "\x02\x00\x00\x00" &       # height 2
  "\x01\x00\x18\x00" &       # planes 1, 24bpp
  "\x00\x00\x00\x00" &       # no compression
  "\x10\x00\x00\x00" &       # image size 16
  "\x13\x0B\x00\x00\x13\x0B\x00\x00" &
  "\x00\x00\x00\x00\x00\x00\x00\x00" &
  "\x00\x00\xFF\x00\xFF\x00\x00\x00" &  # red, green + pad
  "\xFF\x00\x00\xFF\xFF\xFF\x00\x00"    # blue, white + pad

proc pngMagic(path: string): bool =
  let bytes = readFile(path)
  bytes.len > 8 and bytes[0 .. 7] == "\x89PNG\r\n\x1a\n"

proc runTests() =
  let binPath = getCurrentDir() / "build" / "stupidgreen"
  if not fileExists(binPath):
    fail("StupidGreen binary not found. Run `clue build` first: " & binPath)

  let dir = createTempDir("stupidgreen_ogimage_", "")
  defer: removeDir(dir)

  let newRes = execCmdEx(quoteShell(binPath) & " new " & quoteShell(dir))
  if newRes.exitCode != 0:
    fail("`stupidgreen new` failed: " & newRes.output)

  # disabled by default: no cards, no tags
  let offRes = execCmdEx(quoteShell(binPath) & " build " & quoteShell(dir))
  if offRes.exitCode != 0:
    fail("default build failed: " & offRes.output)
  if dirExists(dir / "_build" / "media" / "og"):
    fail("ogimage must stay off unless explicitly enabled")
  let offHtml = readFile(dir / "_build" / "posts" / "hello-world" / "index.html")
  if "og:image" in offHtml:
    fail("no og:image tags expected when ogimage is disabled")

  # enable + cover upload + tagged post
  let cfg = dir / "stupidgreen.config.yaml"
  writeFile(cfg, readFile(cfg).replace(
    "  enable: false\n  preset: \"dark\"",
    "  enable: true\n  preset: \"dark\""))
  writeFile(dir / "storage" / "uploads" / "hero.bmp", bmpFixture)
  writeFile(dir / "posts" / "og-post.md",
    "---\ntitle: \"OG Post\"\ndate: \"2026-01-15\"\ntags: [\"Nim\"]\n" &
    "categories: []\ncover: \"hero.bmp\"\ndraft: false\n---\n\n" &
    "Card body for the OG post.\n")

  let outDir = dir / "_build"
  let buildRes = execCmdEx(quoteShell(binPath) & " build " & quoteShell(dir))
  if buildRes.exitCode != 0:
    fail("ogimage build failed: " & buildRes.output)
  if "OG images:" notin buildRes.output:
    fail("expected an `OG images:` summary line in build output")

  let card = outDir / "media" / "og" / "posts-og-post.png"
  if not fileExists(card):
    fail("expected card at media/og/posts-og-post.png")
  if not pngMagic(card):
    fail("expected valid PNG bytes in the card")
  # every non-draft doc gets a card (hello-world, index, about, llms skip)
  var cards: seq[string] = @[]
  for kind, path in walkDir(outDir / "media" / "og"):
    if kind == pcFile:
      cards.add(extractFilename(path))
  if "posts-hello-world.png" notin cards:
    fail("expected a card for the sample post, got: " & $cards)

  let postHtml = readFile(outDir / "posts" / "og-post" / "index.html")
  if "https://example.com/media/og/posts-og-post.png" notin postHtml:
    fail("expected absolute og:image in post HTML")
  if "og:title" notin postHtml or "OG Post" notin postHtml:
    fail("expected og:title in post HTML")
  if "twitter:card" notin postHtml:
    fail("expected twitter:card in post HTML")

  # stale files in media/og/ are cleared on every build
  writeFile(outDir / "media" / "og" / "stale.png", "not a card")
  let rebuildRes = execCmdEx(quoteShell(binPath) & " build " & quoteShell(dir))
  if rebuildRes.exitCode != 0:
    fail("rebuild failed: " & rebuildRes.output)
  if fileExists(outDir / "media" / "og" / "stale.png"):
    fail("stale files in media/og/ must be cleared on rebuild")
  if not fileExists(card):
    fail("rebuild must regenerate the card")

  # unrenderable config warns and skips, never failing the build
  writeFile(cfg, readFile(cfg).replace(
    "  fontTitle: \"\"\n  fontBody: \"\"",
    "  fontTitle: \"missing.ttf\"\n  fontBody: \"\""))
  let badFontRes = execCmdEx(quoteShell(binPath) & " build " & quoteShell(dir))
  if badFontRes.exitCode != 0:
    fail("missing font must warn and skip, not fail: " & badFontRes.output)

  echo "OK: all stupidgreen ogimage tests passed"
  quit(0)

suite "ogimage filename mapping":
  test "ogFileName flattens route URLs":
    check ogFileName("/") == "index.png"
    check ogFileName("/posts/hello-world") == "posts-hello-world.png"
    check ogFileName("/ro/posts/hello-world") == "ro-posts-hello-world.png"
    check ogFileName("/ro") == "ro.png"

  test "ogPresetFor parses known presets, warns on unknown":
    check ogPresetFor("dark") == opDark
    check ogPresetFor("light") == opLight
    check ogPresetFor("minimal") == opMinimal
    check ogPresetFor("nope") == opDark

  test "ogMediaPath is empty when disabled, rooted otherwise":
    globalStupidGreenConfig = StupidGreenConfig()
    check ogMediaPath("/posts/x") == ""
    globalStupidGreenConfig.ogimage.enable = true
    # unit scope: root-relative (the build prepends baseUrl(), making
    # the same call absolute — covered by the integration run below)
    check ogMediaPath("/posts/x") == "/media/og/posts-x.png"
    globalStupidGreenConfig = StupidGreenConfig()

suite "ogimage doc collection":
  test "collectOgDocs skips drafts and unreachable pages":
    var posts = newTable[string, Post]()
    var pages = newTable[string, Post]()
    posts["/posts/a"] = Post(meta: PostMeta(url: "/posts/a"))
    posts["/posts/draft"] = Post(meta: PostMeta(url: "/posts/draft", draft: true))
    posts["/"] = Post(meta: PostMeta(url: "/"))
    pages["/"] = Post(meta: PostMeta(url: "/"))
    pages["/about"] = Post(meta: PostMeta(url: "/about"))
    let blogMode = collectOgDocs(posts, pages, false)
    check "/posts/draft" notin blogMode.mapIt(it.meta.url)
    check "/" in blogMode.mapIt(it.meta.url) # posts["/"], not pages["/"]
    check blogMode.mapIt(it.meta.url).count("/") == 1
    let pagesModeDocs = collectOgDocs(posts, pages, true)
    check pagesModeDocs.mapIt(it.meta.url).count("/") == 1

  test "buildOgImage renders with cover background":
    globalStupidGreenConfig = StupidGreenConfig()
    globalStupidGreenConfig.ogimage.enable = true
    let post = Post(meta: PostMeta(url: "/posts/x", title: "T",
      excerpt: "Desc", tags: @[Tag(name: "Nim", slug: "nim")]))
    let plain = buildOgImage(post, coverPath = "", logoPath = "",
      fontTitle = "", fontBody = "")
    let coverPath = getTempDir() / "og_cover_test.bmp"
    writeFile(coverPath, bmpFixture)
    try:
      let bg = buildOgImage(post, coverPath, logoPath = "",
        fontTitle = "", fontBody = "")
      let plainBytes = plain.encodePng()
      let bgBytes = bg.encodePng()
      check bgBytes.len > 8
      check cast[string](bgBytes[0 .. 7]) == "\x89PNG\r\n\x1a\n"
      check bgBytes != plainBytes # background photo changes the raster
    finally:
      removeFile(coverPath)
    globalStupidGreenConfig = StupidGreenConfig()

when isMainModule:
  runTests()
