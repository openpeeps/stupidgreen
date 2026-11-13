# StupidGreen media pipeline integration test
#
# Builds a temporary project with uploads in `storage/uploads/` and verifies
# stripping, UUID renaming, WebP conversion, filename-based rewriting,
# stable URLs across rebuilds, orphan pruning and build failure on
# corrupt uploads. Pure rewrite helpers are unit-tested below.
#
# (c) 2026 George Lemon | MIT License

import std/[os, osproc, strutils, tempfiles, tables, unittest, sequtils, algorithm]
import pkg/image/[color, buffer]
import ../src/service/provider/media

proc fail(msg: string) =
  stderr.writeLine("FAILED: " & msg)
  quit(1)

proc assertFile(project, rel: string) =
  if not fileExists(project / rel):
    fail("expected file does not exist: " & rel)

proc assertContains(project, rel, needle: string) =
  if not fileExists(project / rel):
    fail("expected file does not exist: " & rel)
  let content = readFile(project / rel)
  if needle notin content:
    fail("expected `" & needle & "` in " & rel)

proc assertNotContains(project, rel, needle: string) =
  if not fileExists(project / rel):
    fail("expected file does not exist: " & rel)
  let content = readFile(project / rel)
  if needle in content:
    fail("did not expect `" & needle & "` in " & rel)

proc le16(v: int): string =
  result = newString(2)
  result[0] = chr(v and 0xFF)
  result[1] = chr((v shr 8) and 0xFF)

proc le32(v: int): string =
  result = newString(4)
  result[0] = chr(v and 0xFF)
  result[1] = chr((v shr 8) and 0xFF)
  result[2] = chr((v shr 16) and 0xFF)
  result[3] = chr((v shr 24) and 0xFF)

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

proc wavFixture(): string =
  var samples = newStringOfCap(800)
  for _ in 0 ..< 200:
    samples.add("\xE8\x03\x18\xFC") # 1000, -1000
  let fmt = "fmt " & le32(16) & le16(1) & le16(1) & le32(44100) &
    le32(88200) & le16(2) & le16(16)
  let list = "LIST" & le32(18) & "INFOINAM" & le32(6) & "Test\x00\x00"
  let data = "data" & le32(800) & samples
  "RIFF" & le32(4 + fmt.len + list.len + data.len) & "WAVE" & fmt & list & data

const gifFixture = # minimal single-frame 1x1 GIF89a
  "\x47\x49\x46\x38\x39\x61" &
  "\x01\x00\x01\x00\x80\x00\x00" &
  "\xFF\xFF\xFF\x00\x00\x00" &
  "\x21\xF9\x04\x00\x00\x00\x00\x00" &
  "\x2C\x00\x00\x00\x00\x01\x00\x01\x00\x00" &
  "\x02\x02\x44\x01\x00" &
  "\x3B"

proc mediaFiles(outDir: string): seq[string] =
  result = @[]
  for kind, path in walkDir(outDir / "media"):
    if kind == pcFile:
      result.add(path)
  result.sort()

proc runTests() =
  let binPath = getCurrentDir() / "build" / "stupidgreen"
  if not fileExists(binPath):
    fail("StupidGreen binary not found. Run `clue build` first: " & binPath)

  let dir = createTempDir("stupidgreen_media_", "")
  defer: removeDir(dir)

  let newRes = execCmdEx(quoteShell(binPath) & " new " & quoteShell(dir))
  if newRes.exitCode != 0:
    fail("`stupidgreen new` failed: " & newRes.output)
  assertFile(dir, "storage" / "uploads" / ".gitkeep")
  assertContains(dir, "stupidgreen.config.yaml", "webpQuality: 80")
  assertContains(dir, "stupidgreen.config.yaml", "maxWidth: 1920")

  writeFile(dir / "storage" / "uploads" / "hero.bmp", bmpFixture)
  writeFile(dir / "storage" / "uploads" / "clip.wav", wavFixture())
  writeFile(dir / "storage" / "uploads" / "dot.gif", gifFixture)
  writeFile(dir / "storage" / "uploads" / "notes.txt", "not media\n")
  writeFile(dir / "posts" / "media-post.md",
    "---\ntitle: \"Media Post\"\ndate: \"2026-01-15\"\ntags: []\n" &
    "categories: []\ncover: \"hero.bmp\"\ndraft: false\n---\n\n" &
    "Here is a hero image:\n\n![Hero](hero.bmp)\n\n" &
    "A dot: ![Dot](dot.gif)\n\n" &
    "And a sound: [clip](clip.wav)\n")

  let outDir = dir / "_build"
  let buildRes = execCmdEx(quoteShell(binPath) & " build " & quoteShell(dir))
  if buildRes.exitCode != 0:
    fail("`stupidgreen build` failed: " & buildRes.output)
  if "Media:" notin buildRes.output:
    fail("expected a `Media:` summary line in build output")

  # exactly three outputs: webp (bmp), wav (stripped), webp (gif);
  # original names never ship, unsupported text is skipped
  var files = mediaFiles(outDir)
  if files.len != 3:
    fail("expected 3 files in media/, got: " & $files)
  var webps: seq[string] = @[]
  var wavs: seq[string] = @[]
  for f in files:
    let (_, name, ext) = splitFile(f)
    if name.len != 36 or '-' notin name:
      fail("expected UUID output names, got: " & f)
    if ext == ".webp": webps.add(f)
    elif ext == ".wav": wavs.add(f)
    else: fail("unexpected media output: " & f)
  if webps.len != 2 or wavs.len != 1:
    fail("expected 2 webp + 1 wav, got: " & $files)
  for p in webps:
    let bytes = readFile(p)
    if bytes.len < 12 or bytes[0 .. 3] != "RIFF" or bytes[8 .. 11] != "WEBP":
      fail("expected valid WebP bytes in " & p)
  let wavBytes = readFile(wavs[0])
  if not wavBytes.startsWith("RIFF") or "LIST" in wavBytes:
    fail("expected stripped WAV without LIST chunk")
  if wavBytes.len >= wavFixture().len:
    fail("expected stripped WAV to be smaller than the upload")

  # references are rewritten by bare filename; nothing raw leaks
  let postHtml = outDir / "posts" / "media-post" / "index.html"
  assertNotContains(dir, postHtml.relativePath(dir), "hero.bmp")
  assertNotContains(dir, postHtml.relativePath(dir), "clip.wav")
  assertNotContains(dir, postHtml.relativePath(dir), "dot.gif")
  var seenWebp = 0
  for w in webps:
    if ("/media/" & extractFilename(w)) in readFile(postHtml):
      inc seenWebp
  if seenWebp != 2:
    fail("expected both webp outputs referenced in the post")
  assertContains(dir, postHtml.relativePath(dir),
    "/media/" & extractFilename(wavs[0]))
  # cover resolves through the manifest (post view + feed + copy payload)
  # (the copy-markdown payload is JSON-embedded, hence escaped quotes)
  assertContains(dir, postHtml.relativePath(dir), "cover: \\\"/media/")
  assertContains(dir, "_build" / "feed.xml", "/media/")

  # rebuild reuses UUIDs (stable URLs)
  let namesBefore = files.mapIt(extractFilename(it))
  let rebuildRes = execCmdEx(quoteShell(binPath) & " build " & quoteShell(dir))
  if rebuildRes.exitCode != 0:
    fail("rebuild failed: " & rebuildRes.output)
  if "0 processed, 3 reused" notin rebuildRes.output:
    fail("expected full reuse on rebuild, got: " & rebuildRes.output)
  let namesAfter = mediaFiles(outDir).mapIt(extractFilename(it))
  if namesBefore.sorted() != namesAfter.sorted():
    fail("rebuild churned media URLs")

  # a wiped output dir regenerates the same UUIDs (manifest-driven)
  removeDir(outDir / "media")
  let regenRes = execCmdEx(quoteShell(binPath) & " build " & quoteShell(dir))
  if regenRes.exitCode != 0:
    fail("regen build failed: " & regenRes.output)
  let namesRegen = mediaFiles(outDir).mapIt(extractFilename(it))
  if namesBefore.sorted() != namesRegen.sorted():
    fail("wiped media/ regenerated different URLs")

  # changed bytes mint a new UUID and prune the orphan
  let oldWebp = webps.mapIt(extractFilename(it))
  var changed = bmpFixture
  changed[60] = chr(ord(changed[60]) xor 1)
  writeFile(dir / "storage" / "uploads" / "hero.bmp", changed)
  let changeRes = execCmdEx(quoteShell(binPath) & " build " & quoteShell(dir))
  if changeRes.exitCode != 0:
    fail("change build failed: " & changeRes.output)
  let namesChanged = mediaFiles(outDir).mapIt(extractFilename(it))
  if namesChanged.len != 3:
    fail("expected 3 files after change, got: " & $namesChanged)
  var keptOld = 0
  for n in oldWebp:
    if n in namesChanged: inc keptOld
  if keptOld != 1:
    fail("expected the gif webp kept and the bmp webp replaced, got: " & $namesChanged)

  # `media.enable: false` disables the pipeline (refs stay raw)
  let cfg = dir / "stupidgreen.config.yaml"
  writeFile(cfg, readFile(cfg).replace(
    "  enable: true\n  webpQuality: 80", "  enable: false\n  webpQuality: 80"))
  let offOut = dir / "nobuild"
  let offRes = execCmdEx(quoteShell(binPath) & " build " & quoteShell(dir) &
    " --out " & quoteShell(offOut))
  if offRes.exitCode != 0:
    fail("disabled-media build failed: " & offRes.output)
  if dirExists(offOut / "media"):
    fail("enable: false must not emit media/")
  assertContains(dir, (offOut / "posts" / "media-post" / "index.html").relativePath(dir), "hero.bmp")

  # corrupt uploads fail the build, never ship silently
  let badDir = createTempDir("stupidgreen_media_bad_", "")
  defer: removeDir(badDir)
  let newBad = execCmdEx(quoteShell(binPath) & " new " & quoteShell(badDir))
  if newBad.exitCode != 0:
    fail("`stupidgreen new` (bad project) failed: " & newBad.output)
  writeFile(badDir / "storage" / "uploads" / "bad.jpg",
    "not a jpeg at all, just text bytes................")
  let badRes = execCmdEx(quoteShell(binPath) & " build " & quoteShell(badDir))
  if badRes.exitCode == 0:
    fail("corrupt upload should fail the build")
  if "bad.jpg" notin badRes.output:
    fail("corrupt upload error should name the file")

  echo "OK: all stupidgreen media tests passed"
  quit(0)

suite "media filename refs":
  test "lookupMediaUrl matches bare names, tolerates prefixes":
    var urls = initTable[string, string]()
    urls["hero.bmp"] = "/media/uuid.webp"
    check lookupMediaUrl("hero.bmp", urls) == "/media/uuid.webp"
    check lookupMediaUrl("uploads/hero.bmp", urls) == "/media/uuid.webp"
    check lookupMediaUrl("/uploads/hero.bmp", urls) == "/media/uuid.webp"
    check lookupMediaUrl("HERO.BMP", urls) == "/media/uuid.webp"
    check lookupMediaUrl("hero.bmp?v=2", urls) == "/media/uuid.webp"
    check lookupMediaUrl("https://cdn.example/x.png", urls) == ""
    check lookupMediaUrl("/media/uuid.webp", urls) == ""
    check lookupMediaUrl("unknown.png", urls) == ""

  test "rewriteMediaRefs handles markdown, html and fences":
    var urls = initTable[string, string]()
    urls["hero.bmp"] = "/media/uuid.webp"
    urls["clip.wav"] = "/media/uuid2.wav"
    check rewriteMediaRefs("![Hero](hero.bmp)", urls) ==
      "![Hero](/media/uuid.webp)"
    check rewriteMediaRefs("[clip](clip.wav \"a\")", urls) ==
      "[clip](/media/uuid2.wav \"a\")"
    check rewriteMediaRefs("<img src=\"hero.bmp\">", urls) ==
      "<img src=\"/media/uuid.webp\">"
    check rewriteMediaRefs("<a href='clip.wav'>x</a>", urls) ==
      "<a href='/media/uuid2.wav'>x</a>"
    check rewriteMediaRefs("<img srcset=\"hero.bmp 480w, other.png 800w\">", urls) ==
      "<img srcset=\"/media/uuid.webp 480w, other.png 800w\">"
    check rewriteMediaRefs("[ref]: hero.bmp", urls) ==
      "[ref]: /media/uuid.webp"
    check rewriteMediaRefs("![Ext](https://x.test/a.png)", urls) ==
      "![Ext](https://x.test/a.png)"
    check rewriteMediaRefs("```\n![Hero](hero.bmp)\n```", urls) ==
      "```\n![Hero](hero.bmp)\n```"
    # idempotent: rewritten output has no managed basenames left
    let once = rewriteMediaRefs("![Hero](hero.bmp) and [c](clip.wav)", urls)
    check rewriteMediaRefs(once, urls) == once

  test "rewriteFrontMatterCover rewrites quoted and bare values":
    var urls = initTable[string, string]()
    urls["hero.bmp"] = "/media/uuid.webp"
    let src = "---\ntitle: \"T\"\ncover: \"hero.bmp\"\ndraft: false\n---\n\nBody\n"
    let res = rewriteFrontMatterCover(src, urls)
    check "cover: \"/media/uuid.webp\"" in res
    check "title: \"T\"" in res
    check rewriteFrontMatterCover("---\ncover: hero.bmp\n---\n", urls) ==
      "---\ncover: /media/uuid.webp\n---\n"
    check rewriteFrontMatterCover("---\ncover: other.png\n---\n", urls) ==
      "---\ncover: other.png\n---\n"

  test "downscaleRgba caps dimensions, keeps aspect":
    var px = newSeq[Rgba[uint8]](4000 * 2000)
    let big = RgbaImage(width: 4000, height: 2000, pixels: move(px))
    let small = downscaleRgba(big, 1920)
    check small.width == 1920
    check small.height == 960
    let kept = downscaleRgba(big, 0)
    check kept.width == 4000
    var sq = newSeq[Rgba[uint8]](100 * 100)
    let tiny = RgbaImage(width: 100, height: 100, pixels: move(sq))
    check downscaleRgba(tiny, 1920).width == 100

when isMainModule:
  runTests()
