# StupidGreen - A static blog generator for cool kids!
#
# (c) 2026 George Lemon | MIT License
#          Made by Humans from OpenPeeps

## Uploaded media pipeline: `storage/uploads/` -> `media/`.
##
## Every upload is stripped of metadata tags (via `pkg/striptease`),
## renamed to a UUID (via `openparser/uuid`) and written to the public
## `media/` dir. Images are additionally converted to WebP (via
## `pkg/image`); anything else keeps its lowercased original extension
## (`<uuid>.mp4`, `<uuid>.wav`). Animated GIFs keep their stripped
## `.gif` bytes (a WebP conversion would keep the first frame only).
##
## Posts reference uploads by bare filename (`![alt](photo.jpg)`,
## `cover: "photo.jpg"`); `rewriteMediaRefs`/`resolveMediaUrl` map those
## to the final `/media/<uuid>.<ext>` URL. Persistence (stable URLs
## across rebuilds) lives in the FBE snapshot next to posts/pages —
## see `processMediaUploads` in the Markdown service.

import std/[os, strutils, tables]
import pkg/checksums/sha1
import pkg/openparser/uuid
import pkg/striptease/[jpegstrip, pngstrip,
  gifstrip, webpstrip, mp4strip, avistrip, mkvstrip, rawstrip,
  cr3strip, heicstrip, wavstrip]
import pkg/image/[error, color, buffer, dynamic]
import pkg/image/codecs/[jpeg, png, gif, bmp, tiff, webp]

import ../../app/structs

export structs

const
  mediaUrlPrefix* = "/media/"
    ## Public URL prefix for processed uploads

  mediaDirName* = "media"
    ## Public output dir name (`<out>/media/`, `<project>/cache/media/`)

  uploadsDirName* = "uploads"
    ## Source dir name inside project storage (`<project>/storage/uploads/`)

proc uploadsDir*(projectPath: string): string =
  ## Absolute path of the uploads drop zone for a project
  projectPath / "storage" / uploadsDirName

proc mediaHash*(data: string): string =
  ## Stable content hash (SHA-1 hex) used for change detection: an
  ## unchanged upload reuses its UUID, so post links never churn.
  $secureHash(data)

proc isImageExt*(ext: string): bool =
  ## Whether `ext` (lowercased, with dot) is a convertible image
  ## (stripped, then re-encoded as WebP). HEIC/HEIF are stripped but
  ## kept as-is: this toolchain's `pkg/image` cannot decode them.
  ext in [".jpg", ".jpeg", ".png", ".gif", ".webp",
    ".tif", ".tiff", ".bmp"]

proc isSupportedMediaExt*(ext: string): bool =
  ## Whether `ext` (lowercased, with dot) is a processable upload:
  ## convertible images plus stripped audiovisual passthrough
  ## (video/audio keep their extension) and extension-less SVG art.
  isImageExt(ext) or ext in [".mp4", ".mov", ".m4v", ".avi",
    ".mkv", ".webm", ".wav", ".cr2", ".nef", ".nrw", ".arw",
    ".srf", ".dng", ".rw2", ".orf", ".pef", ".srw", ".cr3",
    ".hif", ".svg"]

proc stripMediaBytes*(ext, data: string): string =
  ## Returns `data` with all metadata tags stripped. Formats without a
  ## stripper (BMP pixel data, SVG text) pass through untouched.
  ## Raises `StripError` on corrupt input (callers fail the build).
  case ext
  of ".jpg", ".jpeg": stripJpegData(data).output
  of ".png": stripPngData(data).output
  of ".gif": stripGifData(data).output
  of ".webp": stripWebpData(data).output
  of ".tif", ".tiff", ".cr2", ".nef", ".nrw", ".arw", ".srf",
     ".dng", ".rw2", ".orf", ".pef", ".srw":
    stripRawData(data).output
  of ".cr3": stripCr3Data(data).output
  of ".heic", ".heif", ".hif": stripHeicData(data).output
  of ".mp4", ".mov", ".m4v": stripMp4Data(data).output
  of ".avi": stripAviData(data).output
  of ".mkv", ".webm": stripMkvData(data).output
  of ".wav": stripWavData(data, keepMusical = false).output
  else: data

proc stringToBytes*(s: string): seq[uint8] =
  ## Copies string bytes into a fresh byte sequence for `pkg/image`
  result = newSeq[uint8](s.len)
  if s.len > 0:
    copyMem(addr result[0], unsafeAddr s[0], s.len)

proc bytesToString*(b: seq[uint8]): string =
  ## Copies byte sequence contents into a string for `writeFile`
  result = newStringOfCap(b.len)
  result.setLen(b.len)
  if b.len > 0:
    copyMem(addr result[0], unsafeAddr b[0], b.len)

proc gifFrameCount*(data: string): int =
  ## Number of frames in GIF `data` (-1 when it is not a decodable GIF)
  let g = decodeGif(stringToBytes(data))
  if not g.ok: -1 else: g.value.frames.len

proc decodeUploadImage(ext: string, bytes: seq[uint8]): DynamicImage =
  ## Decodes stripped upload `bytes` to a `DynamicImage`.
  ## Raises `CatchableError` on undecodable input.
  case ext
  of ".jpg", ".jpeg":
    let r = decodeJpeg(bytes)
    if not r.ok:
      raise newException(CatchableError, "could not decode JPEG: " & r.err.msg)
    r.value
  of ".png":
    let r = decodePng(bytes)
    if not r.ok:
      raise newException(CatchableError, "could not decode PNG: " & r.err.msg)
    r.value
  of ".gif":
    let g = decodeGif(bytes)
    if not g.ok:
      raise newException(CatchableError, "could not decode GIF: " & g.err.msg)
    if g.value.frames.len == 0:
      raise newException(CatchableError, "could not decode GIF: no frames")
    # composite frame 0 over a transparent full-canvas buffer
    let fr = gifFrameToRgba(g.value, 0)
    if not fr.ok:
      raise newException(CatchableError, "could not decode GIF frame: " & fr.err.msg)
    let cw = int(g.value.width); let ch = int(g.value.height)
    let fw = int(fr.value.width); let fh = int(fr.value.height)
    let ox = min(int(g.value.frames[0].left), cw)
    let oy = min(int(g.value.frames[0].top), ch)
    var px = newSeq[Rgba[uint8]](cw * ch)
    for y in 0 ..< fh:
      if oy + y >= ch: break
      for x in 0 ..< fw:
        if ox + x >= cw: break
        px[(oy + y) * cw + (ox + x)] = fr.value.pixels[y * fw + x]
    DynamicImage(kind: dkRgba8,
      rgba8: RgbaImage(width: uint32(cw), height: uint32(ch), pixels: move(px)))
  of ".webp":
    let r = decodeWebp(bytes)
    if not r.ok:
      raise newException(CatchableError, "could not decode WebP: " & r.err.msg)
    r.value
  of ".bmp":
    let r = decodeBmp(bytes)
    if not r.ok:
      raise newException(CatchableError, "could not decode BMP: " & r.err.msg)
    r.value
  of ".tif", ".tiff":
    let r = decodeTiff(bytes)
    if not r.ok:
      raise newException(CatchableError, "could not decode TIFF: " & r.err.msg)
    r.value
  else:
    raise newException(CatchableError, "unsupported image format: " & ext)

proc imageToRgba8(img: DynamicImage): RgbaImage =
  ## Converts any decoded image to 8-bit RGBA. 16-bit channels map
  ## exactly (`v div 257`); float32 clamps [0, 1] then scales.
  case img.kind
  of dkRgba8: img.rgba8
  of dkRgb8:
    let s = img.rgb8
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      outP[i] = Rgba[uint8](data: [p.data[0], p.data[1], p.data[2], 255'u8])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))
  of dkLuma8:
    let s = img.luma8
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      outP[i] = Rgba[uint8](data: [p.data[0], p.data[0], p.data[0], 255'u8])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))
  of dkLumaA8:
    let s = img.lumaA8
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      outP[i] = Rgba[uint8](data: [p.data[0], p.data[0], p.data[0], p.data[1]])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))
  of dkLuma16:
    let s = img.luma16
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      let v = uint8(int(p.data[0]) div 257)
      outP[i] = Rgba[uint8](data: [v, v, v, 255'u8])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))
  of dkLumaA16:
    let s = img.lumaA16
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      let v = uint8(int(p.data[0]) div 257)
      let a = uint8(int(p.data[1]) div 257)
      outP[i] = Rgba[uint8](data: [v, v, v, a])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))
  of dkRgb16:
    let s = img.rgb16
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      outP[i] = Rgba[uint8](data: [uint8(int(p.data[0]) div 257),
        uint8(int(p.data[1]) div 257), uint8(int(p.data[2]) div 257), 255'u8])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))
  of dkRgba16:
    let s = img.rgba16
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      outP[i] = Rgba[uint8](data: [uint8(int(p.data[0]) div 257),
        uint8(int(p.data[1]) div 257), uint8(int(p.data[2]) div 257),
        uint8(int(p.data[3]) div 257)])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))
  of dkLuma32F:
    let s = img.luma32f
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      let v = uint8(clamp(int(p.data[0] * 255.0 + 0.5), 0, 255))
      outP[i] = Rgba[uint8](data: [v, v, v, 255'u8])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))
  of dkLumaA32F:
    let s = img.lumaA32f
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      let v = uint8(clamp(int(p.data[0] * 255.0 + 0.5), 0, 255))
      let a = uint8(clamp(int(p.data[1] * 255.0 + 0.5), 0, 255))
      outP[i] = Rgba[uint8](data: [v, v, v, a])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))
  of dkRgb32F:
    let s = img.rgb32f
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      outP[i] = Rgba[uint8](data: [
        uint8(clamp(int(p.data[0] * 255.0 + 0.5), 0, 255)),
        uint8(clamp(int(p.data[1] * 255.0 + 0.5), 0, 255)),
        uint8(clamp(int(p.data[2] * 255.0 + 0.5), 0, 255)), 255'u8])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))
  of dkRgba32F:
    let s = img.rgba32f
    var outP = newSeq[Rgba[uint8]](s.pixels.len)
    for i, p in s.pixels:
      outP[i] = Rgba[uint8](data: [
        uint8(clamp(int(p.data[0] * 255.0 + 0.5), 0, 255)),
        uint8(clamp(int(p.data[1] * 255.0 + 0.5), 0, 255)),
        uint8(clamp(int(p.data[2] * 255.0 + 0.5), 0, 255)),
        uint8(clamp(int(p.data[3] * 255.0 + 0.5), 0, 255))])
    RgbaImage(width: s.width, height: s.height, pixels: move(outP))

proc downscaleRgba*(img: RgbaImage, maxDim: int): RgbaImage =
  ## Bilinear downscale so neither side exceeds `maxDim` (aspect
  ## preserved; `maxDim <= 0` keeps the original). The pure-Nim WebP
  ## encoder is quadratic-ish on pixels, so multi-megapixel photos
  ## are shrunk to web size before encoding.
  if maxDim <= 0 or (img.width.int <= maxDim and img.height.int <= maxDim):
    return img
  let scale = min(maxDim.float64 / img.width.float64,
    maxDim.float64 / img.height.float64)
  let nw = max(1, int(img.width.float64 * scale))
  let nh = max(1, int(img.height.float64 * scale))
  var px = newSeq[Rgba[uint8]](nw * nh)
  let sw = img.width.int
  let sh = img.height.int
  for y in 0 ..< nh:
    let sy = min((y.float64 / scale), (sh - 1).float64)
    let y0 = int(sy)
    let y1 = min(y0 + 1, sh - 1)
    let fy = sy - y0.float64
    for x in 0 ..< nw:
      let sx = min((x.float64 / scale), (sw - 1).float64)
      let x0 = int(sx)
      let x1 = min(x0 + 1, sw - 1)
      let fx = sx - x0.float64
      for c in 0 ..< 4:
        let v00 = img.pixels[y0 * sw + x0].data[c].float64
        let v10 = img.pixels[y0 * sw + x1].data[c].float64
        let v01 = img.pixels[y1 * sw + x0].data[c].float64
        let v11 = img.pixels[y1 * sw + x1].data[c].float64
        px[y * nw + x].data[c] = uint8(clamp(
          int(v00 * (1 - fx) * (1 - fy) + v10 * fx * (1 - fy) +
            v01 * (1 - fx) * fy + v11 * fx * fy + 0.5), 0, 255))
  RgbaImage(width: uint32(nw), height: uint32(nh), pixels: move(px))

proc convertToWebp*(ext, data: string, quality, maxDim: int): tuple[output: string, width, height: int] =
  ## Re-encodes stripped image `data` as WebP at `quality` (1..100),
  ## downscaling to `maxDim` first (see `downscaleRgba`).
  ## Returns the bytes plus pixel dimensions. Raises `CatchableError`
  ## on undecodable input (callers fail the build).
  let img = decodeUploadImage(ext, stringToBytes(data))
  let small = downscaleRgba(imageToRgba8(img), maxDim)
  let enc = encodeWebpLossy(small, clamp(quality, 1, 100))
  if not enc.ok:
    raise newException(CatchableError, "could not encode WebP: " & enc.err.msg)
  (bytesToString(enc.value), small.width.int, small.height.int)

proc processUploadBytes*(ext, data: string, quality, maxDim: int): tuple[output, outExt: string, width, height: int] =
  ## Full per-file transform: strip tags, convert images to WebP.
  ## Returns the output bytes, the output extension (lowercased, with
  ## dot) and pixel dimensions (0 for non-images). Animated GIFs and
  ## non-image media keep their extension. Raises on corrupt input.
  let stripped = stripMediaBytes(ext, data)
  if isImageExt(ext) and not (ext == ".gif" and gifFrameCount(stripped) > 1):
    let (bytes, w, h) = convertToWebp(ext, stripped, quality, maxDim)
    return (bytes, ".webp", w, h)
  (stripped, ext, 0, 0)

proc newMediaFileName*(outExt: string): string =
  ## Fresh UUID output name (`<uuid><outExt>`, e.g. `<uuid>.webp`)
  $newUuidV4() & outExt

proc mediaPublicUrl*(fileName: string): string =
  ## Public URL for a processed output name (`/media/<uuid>.webp`)
  mediaUrlPrefix & fileName

proc lookupMediaUrl*(raw: string, urls: Table[string, string]): string =
  ## Maps an author-written reference to its public `/media/...` URL,
  ## or "" when it is not a managed upload. Accepts a bare filename
  ## (`photo.jpg`) and tolerates `uploads/`-prefixed or nested paths;
  ## absolute URLs (`https://...`, `/assets/...`, already `/media/...`)
  ## pass through as "" (left untouched by callers).
  var s = raw.strip()
  if s.len == 0 or isAbsoluteUrl(s):
    return ""
  # match on the path portion only (drop `?query` / `#fragment`)
  var p = s
  let q = p.find('?')
  if q >= 0: p = p[0 ..< q]
  let h = p.find('#')
  if h >= 0: p = p[0 ..< h]
  p = p.strip()
  if p.len == 0:
    return ""
  for prefix in ["storage/uploads/", "/storage/uploads/",
                 "uploads/", "/uploads/", "/"]:
    if p.startsWith(prefix):
      p = p[prefix.len .. ^1]
      break
  let base = extractFilename(p)
  if base.len == 0:
    return ""
  urls.getOrDefault(base.toLowerAscii(), "")

proc rewriteSrcSet(value: string, urls: Table[string, string]): string =
  ## Rewrites each URL candidate in an HTML `srcset` value
  ## (`"hero.bmp 480w, hero.bmp 800w"`) to its public `/media/...` URL,
  ## preserving descriptors. Unknown candidates pass through.
  result = newStringOfCap(value.len)
  var first = true
  for part in value.split(','):
    if not first: result.add(", ")
    first = false
    var i = 0
    while i < part.len and part[i] in {' ', '\t'}: inc i
    var j = i
    while j < part.len and part[j] notin {' ', '\t'}: inc j
    let publicUrl = lookupMediaUrl(part[i ..< j], urls)
    if publicUrl.len > 0:
      result.add(publicUrl & part[j .. ^1])
    else:
      result.add(part.strip())

proc rewriteFrontMatterCover*(content: string, urls: Table[string, string]): string =
  ## Rewrites a `cover: "name"` front-matter value to its public
  ## `/media/...` URL. Used for the copy-as-markdown payload, which
  ## embeds the raw source including front matter — body references
  ## are already rewritten by `rewriteMediaRefs`.
  if urls.len == 0 or not content.startsWith("---"):
    return content
  let e = content.find("\n---", 3)
  if e < 0:
    return content
  let fmEnd = e
  var outp = newStringOfCap(content.len)
  var i = 0
  while i < fmEnd:
    var lineEnd = content.find('\n', i)
    if lineEnd < 0 or lineEnd > fmEnd: lineEnd = fmEnd
    let line = content[i ..< lineEnd]
    if line.strip().startsWith("cover:"):
      let c = line.find(':')
      var vStart = c + 1
      while vStart < line.len and line[vStart] in {' ', '\t'}: inc vStart
      var quote = '\0'
      if vStart < line.len and line[vStart] in {'"', '\''}:
        quote = line[vStart]
        inc vStart
      var vEnd = vStart
      if quote != '\0':
        while vEnd < line.len and line[vEnd] != quote: inc vEnd
      else:
        while vEnd < line.len and line[vEnd] notin {' ', '\t'}: inc vEnd
      let publicUrl = lookupMediaUrl(line[vStart ..< min(vEnd, line.len)], urls)
      if publicUrl.len > 0:
        outp.add(line[0 ..< vStart] & publicUrl)
        if quote != '\0' and vEnd < line.len:
          outp.add($quote)
        outp.add(line[min(vEnd, line.len) + (if quote != '\0' and vEnd < line.len: 1 else: 0) ..< line.len])
        i = lineEnd + 1
        if i < fmEnd: outp.add('\n')
        continue
    outp.add(line)
    i = lineEnd + 1
    if i < fmEnd: outp.add('\n')
  outp.add(content[fmEnd .. ^1])
  outp

proc rewriteMediaRefs*(content: string, urls: Table[string, string]): string =
  ## Rewrites upload references in Markdown/HTML `content` to their
  ## public `/media/...` URLs: `![alt](photo.jpg)` destinations,
  ## `[id]: photo.jpg` definitions and `src`/`href`/`poster`/`srcset`
  ## attributes. Unknown or absolute URLs pass through. Fenced code
  ## blocks are left alone. Idempotent (already rewritten URLs have
  ## UUID basenames that never match the table).
  if urls.len == 0 or content.len == 0:
    return content
  result = newStringOfCap(content.len)
  var i = 0
  var inFence = false
  let n = content.len
  template emitUrlToken(srcStr, tokenStart, tokenEnd) =
    # Replaces the URL token in `srcStr[tokenStart ..< tokenEnd]`
    # (which may carry a `"title"` suffix for markdown) with the
    # public URL when it names a managed upload.
    var urlEnd = tokenEnd
    var j = tokenStart
    while j < tokenEnd and srcStr[j] in {' ', '\t'}: inc j
    var k = j
    if k < tokenEnd and srcStr[k] == '<':
      inc k
      while k < tokenEnd and srcStr[k] != '>': inc k
      urlEnd = min(k + 1, tokenEnd)
    else:
      while k < tokenEnd and srcStr[k] notin {' ', '\t', ')', '"', '\''}: inc k
      urlEnd = k
    let publicUrl = lookupMediaUrl(srcStr[j ..< urlEnd].strip(chars = {'<', '>'}), urls)
    if publicUrl.len > 0:
      result.add(publicUrl)
      result.add(srcStr[urlEnd ..< tokenEnd])
    else:
      result.add(srcStr[tokenStart ..< tokenEnd])
  while i < n:
    let lineStart = i
    var lineEnd = content.find('\n', i)
    if lineEnd < 0: lineEnd = n
    let line = content[lineStart ..< lineEnd]
    let stripped = line.strip()
    if stripped.startsWith("```") or stripped.startsWith("~~~"):
      inFence = not inFence
      result.add(line)
      if lineEnd < n: result.add('\n')
      i = lineEnd + 1
      continue
    if inFence:
      result.add(line)
      if lineEnd < n: result.add('\n')
      i = lineEnd + 1
      continue
    # walk the line, rewriting markdown `](url)` destinations,
    # `[id]: url` definitions and src/href/poster/srcset attributes
    var j = 0
    let m = line.len
    while j < m:
      if line[j] == ']' and j + 1 < m and line[j + 1] == '(':
        result.add("](")
        var k = j + 2
        var depth = 1
        while k < m:
          if line[k] == '(': inc depth
          elif line[k] == ')':
            dec depth
            if depth == 0: break
          inc k
        emitUrlToken(line, j + 2, min(k, m))
        j = min(k, m)
        if j < m:
          result.add(')')
          inc j
        continue
      if line[j] == ']' and j + 1 < m and line[j + 1] == ':':
        # `[id]: url "title"` reference definition (whitespace kept)
        var k = j + 2
        while k < m and line[k] in {' ', '\t'}: inc k
        var kEnd = k
        while kEnd < m and line[kEnd] notin {' ', '\t', '"', '\''}: inc kEnd
        result.add(line[j ..< k])
        emitUrlToken(line, k, kEnd)
        j = kEnd
        continue
      var matchedAttr = false
      for attr in ["src", "href", "poster", "srcset"]:
        let alen = attr.len
        if j + alen + 1 < m and line[j ..< j + alen] == attr and
            line[j + alen] in {' ', '\t', '='}:
          var k = j + alen
          while k < m and line[k] in {' ', '\t'}: inc k
          if k < m and line[k] == '=':
            inc k
            while k < m and line[k] in {' ', '\t'}: inc k
            if k < m and line[k] in {'"', '\''}:
              let quote = line[k]
              var vStart = k + 1
              var vEnd = vStart
              while vEnd < m and line[vEnd] != quote: inc vEnd
              result.add(line[j ..< k] & $quote)
              let rawVal = line[vStart ..< min(vEnd, m)]
              if attr == "srcset":
                result.add(rewriteSrcSet(rawVal, urls))
              else:
                let publicUrl = lookupMediaUrl(rawVal, urls)
                if publicUrl.len > 0: result.add(publicUrl)
                else: result.add(rawVal)
              j = min(vEnd, m)
              if j < m:
                result.add($quote)
                inc j
              matchedAttr = true
              break
      if matchedAttr: continue
      result.add(line[j])
      inc j
    if lineEnd < n: result.add('\n')
    i = lineEnd + 1
