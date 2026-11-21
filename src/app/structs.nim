# StupidGreen - A static blog generator for cool kids!
#
# (c) 2026 George Lemon | MIT License
#          Made by Humans from OpenPeeps

import std/[options, strutils, tables]
import pkg/openparser/[html, json]

type
  AppearanceDefaultTheme* = enum
    themeSystem = "system"
      ## Follow the user's OS theme preference
    themeLight = "light"
      ## Light theme mode
    themeDark = "dark"
      ## Dark theme mode

  SiteMode* = enum
    modeBlog = "blog"
      ## Blog mode: `posts/` render as a dated index with
      ## tag/category archives, feed and search
    modePages = "pages"
      ## Pages mode: the site is built only from `pages/`
      ## (custom routes), without the blogging system

  PostLink* = object
    ## Represents a link to another post (e.g., prev/next navigation)
    title*: string
      ## The title of the linked post
    url*: string
      ## The URL path of the linked post

  PostNavigation* = object
    ## Represents the bottom navigation links for a post
    previous*: Option[PostLink]
      ## Older post navigation item
    next*: Option[PostLink]
      ## Newer post navigation item

  Heading* = object
    ## A single heading entry within a post's table of contents
    id*: string
      ## The anchor id of the heading
    title*: string
      ## The heading text
    level*: int
      ## The heading level (1-6)
    branch*: string
      ## Tree branch marker for nested items ("mid", "last", or "" for top level).
      ## Templates draw the branch with CSS pseudo-elements.

  PostMeta* = object
    ## Metadata for a blog post, extracted from the YAML front matter
    title*: string
      ## The title of the post
    date*: string
      ## The publication date of the post (e.g., "2026-01-15")
    dateUnix*: int64
      ## The publication date as a unix timestamp (for sorting)
    excerpt*: string
      ## A short summary of the post
    author*: string
      ## The author of the post
    cover*: string
      ## Optional cover image path
    slug*: string
      ## The URL slug of the post
    url*: string
      ## The URL path of the post (`/posts/{slug}`)
    series*: string
      ## An optional series this post belongs to
    tags*: seq[Tag]
      ## The tags associated with the post
    categories*: seq[Tag]
      ## The categories associated with the post
    draft*: bool
      ## Whether the post is a draft (excluded from builds)
    layout*: string = ""
      ## Optional custom theme view for this post/page
      ## (`views/<layout>.timl`). Empty selects the default view
      ## (`post` for posts, `page` for pages).
    fileMtime*: int64
      ## The file modification time, used for change detection
    filePath*: string
      ## The absolute path of the source markdown file, used to map file
      ## events back to the post URL when slugs are derived from the title
    lang*: string = ""
      ## The content language of this document (e.g. `"en"`, `"ro"`).
      ## Empty means the site's default language.
    translations*: Table[string, string]
      ## Available translations of this document: language code -> URL.
      ## Includes this document's own language. Empty when the
      ## `languages` feature is disabled.
    extra*: Table[string, JsonNode]
      ## Pass-through for any non-standard frontmatter keys, merged flat
      ## into `meta` when serialized for templates (`careers_url: "..."`
      ## reads as `$this["post"]["meta"]["careers_url"]`, `flag: true`
      ## as a real boolean). A `custom:` mapping in frontmatter is
      ## merged key by key. Missing keys union-fill with null.

  Tag* = object
    ## A tag or category associated with a post
    name*: string
      ## The display name of the tag
    slug*: string
      ## The URL-friendly slug of the tag

  Post* = object
    ## A blog post. The store persists the Markdown source (AST input);
    ## HTML is rendered on demand when serving or building pages.
    meta*: PostMeta
      ## The post metadata
    content*: string
      ## The raw Markdown source of the post
    last_updated*: string
      ## The last updated timestamp of the post
    reading_time*: int
      ## The estimated reading time in minutes
    toc*: seq[Heading]
      ## The table of contents for the post
    navigation*: PostNavigation
      ## Navigation information for the post (older/newer links)

  StupidGreenNavItem* = ref object
    ## Represents an item in the StupidGreen navigation bar
    title*: string
      ## The display title of the navigation item
    url*: string
      ## The URL path the navigation item points to
    icon*: Option[string]
      ## An optional icon associated with the navigation item

  StupidGreenFooter* = object
    ## Represents the footer configuration for StupidGreen
    text: Option[string]
      ## Footer text content
    links: Option[seq[StupidGreenNavItem]]
      ## Footer links configuration

  StupidGreenMetadata* = object
    ## Metadata information for the StupidGreen site
    url*: string
      ## The base URL of the blog
    logo*: Option[string]
      ## URL or path to the logo image for the site
    logo_keep_gradient*: bool
      ## Whether to keep the original colors of the logo
    title*: Option[string]
      ## The title of the blog
    description*: Option[string]
      ## A short description of the blog for SEO purposes
    keywords*: Option[seq[string]]
      ## A list of keywords for SEO purposes
    author*: Option[string]
      ## The default author for the blog

  ContentSettings* = object
    ## Settings related to Markdown processing in StupidGreen
    allowedRawHtmlTags*: Option[seq[HtmlTag]]
      ## A list of allowed raw HTML tags in Markdown content
    showReadingTime*: bool
      ## Whether to show the reading time on posts
    showLastUpdated*: bool
      ## Whether to show the "Last Updated" timestamp on posts
    lastDateUpdatedFormat*: string = "yyyy-MM-dd HH:mm:ss"
      ## The format string for displaying the "Last Updated" timestamp
    enableAutoFormatLinks*: bool = true
      ## Whether to automatically format URLs as clickable links in Markdown content
    bottom_navigation*: bool
      ## Whether to enable bottom navigation links (older/newer) on posts
    code_line_numbers*: bool
      ## Whether to render line numbers alongside fenced code blocks
      ## (CSS counters, not copied to clipboard) (default: false)
    highlight_strip_lines*: bool = true
      ## Whether to strip leading/trailing blank lines from fenced
      ## code blocks before highlighting (default: true)
    excerpt_length*: int = 160
      ## The maximum number of characters for auto-generated excerpts
    readMoreText*: string = "Continue reading this story"
      ## The label of the "read more" link shown on post cards in listings
    lazyloadIframes*: bool  = true
      ## Whether to lazyload iframes in Markdown content (default: false)
    lazyloadVideos*: bool  = true
      ## Whether to lazyload videos and audio in Markdown content (default: false)
    lazyloadImages*: bool = true
      ## Whether to lazyload images in Markdown content (default: false)
    slugFromTitle*: bool = true
      ## Whether to derive post slugs from the front-matter title instead of
      ## the file name. Per-file `slugify: false` in the front matter disables
      ## this for that post (falls back to the file name).
    postReferences*: bool = true
      ## Enable `@<post>.md` references in Markdown content that render as a
      ## post card. Only references that resolve to an existing post are
      ## converted; unknown references (e.g. `@somebrand.md`) stay as text.

  HeaderSearchSettings* = object
    ## Settings related to the search functionality in the header
    enable*: bool = true
      ## Whether to enable search functionality in the header
    index_meta_data*: bool = true
      ## Whether to index metadata for search
    index_page_titles*: bool = true
      ## Whether to index page titles for search

  HeaderSettings* = object
    ## General settings for StupidGreen
    search*: HeaderSearchSettings
      ## Whether to enable search functionality
    notification*: Option[string]
      ## Optional HTML content for displaying a
      ## notification banner in the header

  AppearanceSettings* = object
    ## Appearance-related settings for StupidGreen
    show_theme_switcher*: bool = true
      ## Whether to show a theme switcher (light/dark mode) in the header
    default_theme*: AppearanceDefaultTheme = AppearanceDefaultTheme.themeSystem
      ## The default theme for the site
    container_width*: string = "col-lg-10 mx-auto"
      ## Bootstrap 5 container width class for the main content area
    content_width*: string = "col-lg-8"
      ## Bootstrap 5 column width class for the content area
    background_noise_opacity*: float = 0.30
      ## Opacity of the background noise texture (0.0 to 1.0)

  PaginationSettings* = object
    ## Pagination settings for the blog index
    per_page*: int = 10
      ## The number of posts per page

  MediaEntry* = object
    ## One processed upload: source file in `storage/uploads/` mapped to
    ## its public output in `media/` (`/media/<uuid>.<ext>`). Persisted in
    ## the FBE snapshot so rebuilds reuse the same UUID (stable URLs).
    origName*: string
      ## Relative path in `storage/uploads/` (e.g. `"photo.jpg"`)
    hash*: string
      ## SHA-1 hex of the source bytes (change detection)
    fileName*: string
      ## Public output name: `<uuid>.<ext>` (`<uuid>.webp` for images)
    bytesOut*: int64
      ## Size of the processed output in bytes
    width*: int32
      ## Output image width in px (0 for non-images)
    height*: int32
      ## Output image height in px (0 for non-images)
    quality*: int32
      ## WebP quality the output was encoded with (images only)
    maxDim*: int32
      ## `maxWidth` in effect when the output was encoded

  MediaSettings* = object
    ## Uploaded media settings (`storage/uploads/` -> `media/`). On
    ## `build` (and at startup on `run`) every upload is stripped of
    ## metadata tags, renamed to a UUID and written to `media/`
    ## (images are also converted to WebP). Posts reference uploads by
    ## bare filename (`![alt](photo.jpg)`, `cover: "photo.jpg"`); the
    ## build rewrites them to the final `/media/<uuid>.<ext>` URL.
    enable*: bool = true
      ## Whether to process uploads on `build` and `run`
    webpQuality*: int = 80
      ## WebP encoding quality for converted images (1..100)
    maxWidth*: int = 1920
      ## Maximum image dimension in px (aspect preserved, `0` disables:
      ## keep original size). The pure-Nim WebP encoder is slow on
      ## multi-megapixel photos, so large images are downscaled first.

  AssetsSettings* = object
    ## Asset bundling settings (`stupidgreen build` and `stupidgreen run`
    ## pipe the declared files through Squeezy into `bundle.css` /
    ## `bundle.js`). Files consumed by bundling never ship standalone.
    bundle*: bool = true
      ## Whether to bundle assets on `build` and `run` (opt-out with `false`)
    css*: seq[string] = @[]
      ## Stylesheets to merge, in order, into `bundle.css`
      ## (relative to the theme `assets/` dirs, e.g. `"style.css"`).
      ## Listed files come first, in order; every other `*.css` found
      ## is appended automatically (vendored `*.min.css` first, then the
      ## rest, each alphabetical). Entries ending in `.min.css` are
      ## inlined raw — already minified, no re-serialization — so keep
      ## them first (cascade order, `@charset` stays at the top).
    js*: seq[string] = @[]
      ## Scripts to merge, in order, into `bundle.js`
      ## (relative to the theme `assets/` dirs, e.g. `"app.js"`).
      ## Listed files come first, in order; every other `*.js` found is
      ## appended automatically (vendored `*.min.js` first, then the
      ## rest, each alphabetical) and inlined raw.

  FeedSettings* = object
    ## Settings for the blog feed
    enable*: bool = true
      ## Whether to generate the feed
    limit*: int = 20
      ## The maximum number of posts in the feed
    kind*: string = "rss"
      ## The feed kind: "rss" or "atom"

  ActivityPubSettings* = object
    ## Settings for the ActivityPub federated mode
    enable*: bool = false
      ## Whether to enable ActivityPub federation (served by `StupidGreen start`)
    username*: string = "blog"
      ## The Fediverse username (handle) of the blog actor,
      ## e.g. `blog` results in `@blog@<metadata.url host>`
    name*: string = ""
      ## The display name of the blog actor
    summary*: string = ""
      ## A short biography shown on the actor's profile
    icon*: string = ""
      ## Optional avatar URL for the blog actor

  OgImageSettings* = object
    ## OpenGraph card settings (`stupidgreen build` renders one 1200x630
    ## PNG per post/page into `media/og/` via `pkg/ogimage`). Opt-in:
    ## absent sections stay disabled. Cards use the frontmatter `title`,
    ## `excerpt`, first tag (as badge) and `cover` (as background photo
    ## with overlay when the file resolves); unrenderable cards warn and
    ## are skipped, never failing the build.
    enable*: bool = false
      ## Whether to generate OpenGraph images on `build` (default: false)
    preset*: string = "dark"
      ## Card preset: "dark" | "light" | "gradient" | "photo" |
      ## "minimal" | "brand" (unknown falls back to "dark" with a warning)
    site*: string = ""
      ## Footer label drawn on every card (defaults to the site title)
    logo*: string = ""
      ## Optional project-relative logo file drawn on every card
    scale*: float = 1.0
      ## Output scale factor (1.0 = 1200x630 px, 2.0 = retina 2400x1260)
    fontTitle*: string = ""
      ## Optional project-relative title font (else system fonts resolve)
    fontBody*: string = ""
      ## Optional project-relative body font (else falls back to title)

  LanguageSettings* = object
    ## Multilingual content settings. Opt-in: translations are only
    ## scanned, routed and built when `enable` is true. Translated
    ## files use a lang suffix (`hello-world.ro.md`); the default
    ## language keeps bare file names (`hello-world.md`) and
    ## unprefixed URLs, other languages live under `/<lang>/...`.
    enable*: bool = false
      ## Whether multilingual support is active (default: false)
    default*: string = "en"
      ## The default content language (bare file names, unprefixed URLs)
    supported*: seq[string] = @["en"]
      ## All supported language codes, including the default.
      ## Files with any other suffix are skipped with a warning.

  ServerSettings* = object
    ## Supranim server settings for `stupidgreen run`. Projects created
    ## before this section existed fall back to these defaults.
    address*: string = "127.0.0.1"
      ## TCP bind address (`unix = true` turns it into a socket path)
    port*: int = 8000
      ## TCP port to listen on (overridden by `run --port`)
    threads*: int = 1
      ## Worker threads. 1 = single worker, 0 = one per CPU core
    unix*: bool = false
      ## Serve over a Unix domain socket instead of TCP (single-threaded)

  StupidGreenConfig* = object
    ## Configuration options for StupidGreen.
    ## This object is automatically populated from `StupidGreen.config.yaml`
    ## or `StupidGreen.config.json` file in the current directory.
    server*: ServerSettings
      ## Supranim server settings used by `stupidgreen run`
    mode*: SiteMode = modeBlog
      ## The site mode: `blog` (posts, tags, categories, feed) or
      ## `pages` (custom routes from `pages/` only, no blogging system).
    theme*: string = "default"
      ## The active Tim theme, resolved from `<project>/themes/<name>`.
      ## Templates missing from the active theme fall back to the
      ## `default` theme shipped with StupidGreen.
    metadata*: StupidGreenMetadata
      ## Metadata information for the site
    appearance*: AppearanceSettings
      ## Appearance-related settings for StupidGreen
    header*: HeaderSettings
      ## Header-related settings for StupidGreen
    content*: ContentSettings
      ## Content-related settings for StupidGreen
    pagination*: PaginationSettings
      ## Pagination settings for the blog index
    assets*: AssetsSettings
      ## Asset bundling settings (Squeezy CSS merge + JS bundling on `build`)
    media*: MediaSettings
      ## Uploaded media settings (`storage/uploads/` -> `media/`)
    feed*: FeedSettings
      ## Feed-related settings for StupidGreen
    activitypub*: ActivityPubSettings
      ## ActivityPub federated mode settings
    ogimage*: OgImageSettings
      ## OpenGraph card settings (opt-in, `build` only)
    languages*: LanguageSettings
      ## Multilingual content settings (opt-in, disabled by default)
    navbar*: Option[seq[StupidGreenNavItem]]
      ## Top navigation bar configuration
    footer*: StupidGreenFooter
      ## Footer configuration

proc languagesEnabled*(config: StupidGreenConfig): bool =
  ## Whether multilingual support is active (opt-in via
  ## `languages.enable` in the site config).
  config.languages.enable

proc defaultLangCode*(config: StupidGreenConfig): string =
  ## The default content language code, `"en"` when unset.
  let d = config.languages.default.strip().toLowerAscii()
  if d.len > 0: d else: "en"

proc supportedLangCodes*(config: StupidGreenConfig): seq[string] =
  ## Supported language codes (lowercased, deduplicated),
  ## falling back to the default language when unset.
  result = @[]
  for l in config.languages.supported:
    let c = l.strip().toLowerAscii()
    if c.len > 0 and c notin result:
      result.add(c)
  if result.len == 0:
    result.add(config.defaultLangCode())

proc splitLangSuffixRaw*(relNoExt: string; enabled: bool;
                         defaultCode: string;
                         supported: seq[string]): (string, string, bool) =
  ## Pure core of language-suffix parsing: splits a `.md`-less relative
  ## path into (base, lang, ok). Disabled feature -> (relNoExt, "", true).
  ## Enabled: trailing `.<code>` in `supported` -> (stem, code, true);
  ## a trailing 2-3 letter code that is *not* supported -> ("", "", false);
  ## anything else is default-language content under its full name.
  if not enabled:
    return (relNoExt, "", true)
  let dot = relNoExt.rfind('.')
  if dot <= 0:
    return (relNoExt, defaultCode, true)
  let code = relNoExt[dot + 1 .. ^1].toLowerAscii()
  if code in supported:
    return (relNoExt[0 ..< dot], code, true)
  if code.len in 2..3 and '/' notin code:
    var alpha = true
    for c in code:
      if c notin {'a'..'z'}:
        alpha = false
        break
    if alpha:
      return ("", "", false)
  (relNoExt, defaultCode, true)

proc prefixUrlFor*(lang, url: string; enabled: bool;
                   defaultCode: string): string =
  ## Pure core of language URL prefixing: `/about` -> `/ro/about`,
  ## `/` -> `/ro`. Default-language and empty-lang URLs pass through.
  if not enabled or lang.len == 0 or lang == defaultCode:
    return url
  if url == "/":
    return "/" & lang
  "/" & lang & url

var
  enableBrowserSync* = true
    ## Whether to enable BrowserSync for live-reloading during writing

  stupidGreenProjectPath*: string
    ## The absolute path to the current StupidGreen project

  globalStupidGreenConfig*: StupidGreenConfig
    ## Global variable to hold the StupidGreen configuration loaded from the config file.

proc isAbsoluteUrl*(url: string): bool =
  ## Whether a URL is absolute (has a scheme), protocol-relative, or a fragment
  ## (e.g. `https://...`, `mailto:...`, `//cdn.example.com`, `#section`)
  url.startsWith("http://") or url.startsWith("https://") or
  url.startsWith("//") or url.startsWith("#") or
  url.startsWith("mailto:") or url.startsWith("tel:") or
  url.startsWith("javascript:") or url.startsWith("data:")

proc ensureLeadingSlash*(config: StupidGreenConfig) =
  ## Ensures that relative URLs start with a leading slash.
  ## Absolute URLs (e.g. `https://github.com/example`) are left untouched.
  for navItem in config.navbar.get(@[]):
    if navItem.url.len > 0 and navItem.url[0] != '/' and not isAbsoluteUrl(navItem.url):
      navItem.url.insert("/", 0)
  for link in config.footer.links.get(@[]):
    if link.url.len > 0 and link.url[0] != '/' and not isAbsoluteUrl(link.url):
      link.url.insert("/", 0)

proc normalizeSiteUrl*(raw: string): string =
  ## Normalizes `metadata.url`: trims whitespace, prepends `https://`
  ## when no scheme is present (so `website.com`, `sub.website.com` and
  ## `website.com/other/website` all work), and strips trailing slashes.
  ## Returns "" when the input is empty (callers must reject it:
  ## the site URL is required for absolute asset/feed/sitemap links).
  result = raw.strip()
  if result.len == 0:
    return ""
  if "://" notin result:
    result = "https://" & result
  while result.len > 0 and result[^1] == '/':
    result.setLen(result.len - 1)
