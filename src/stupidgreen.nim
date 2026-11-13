#
# This is the main file for the StupidGreen application.
#
# It initializes the application, loads configurations,
# and sets up the necessary services and middlewares.
#
import std/[os, tables]

import pkg/supranim
import pkg/powpow as pw

import ./app/[structs, cli_commands]
import ./service/provider/[activitypub, media]

initApp(skipLocalConfig = true):
  config do:
    # StupidGreen does not use the default Supranim configuration
    # loading mechanism. Defaults live in the merged
    # `src/stupidgreen.config.toml`, baked into the binary at compile
    # time; at startup it is split into the per-area config objects
    # (`[app]` -> `App.configs["app"]`, `[tim]` -> `App.configs["tim"]`).
    # Everything stays in memory: nothing is read from files at runtime,
    # and `run`/`build` never create a config directory.
    const sgDefaultConfig = staticRead(basePath / "stupidgreen.config.toml")
    let mergedConfig = parseConfiguration(".toml", sgDefaultConfig)
    App.configs = newOrderedTable[string, Configuration]()
    for area in mergedConfig.tomlDoc.tableVal.keys:
      let sub = mergedConfig.tomlDoc.tableVal[area]
      if sub.kind == tvkTable:
        App.configs[area] = Configuration(format: cfgToml, tomlDoc: sub)

  cli do:
    new string(project), ?bool("--json"), ?bool("--pages"):
      ## Create a new SG project (`--pages` scaffolds a pages-only
      ## site without the blogging system)

    post string(title), ?string("--lang"):
      ## Create a new blog post in the current project
      ## (`--lang ro` writes `title.ro.md` for the languages feature)

    theme string(name):
      ## Create a new blank SG theme in ./<name>

    run path(project), ?bool("--sync"), ?port("--port"):
      ## Create a new SG instance for given project

    build path(project), ?string("--out"):
      ## Generate static HTML website from SG project
      ## (`--out <dir>` writes to a custom output dir instead of `<project>/_build`)

  services do:
    # init Logger Service
    logger.init()

    # init Tim Engine
    tim.init(
      App.config("tim.source").getStr,
      App.config("tim.output").getStr,
      if stupidgreenProjectPath.len > 0: stupidgreenProjectPath else: supranim.basePath,
      global = %*{
        "isDev": (when defined release: false else: true),
        "enableMarkdownSync": App.config("tim.sync").getBool,
        "browserSync": {
          "appPort": App.config("app.server.port").getInt,
        }
      },
      activeTheme = activeThemeName(),
      fallbackTheme = defaultThemeName
    )

    # init Search Service
    search.init()

    # init Markdown Service
    markdown.init(App)

  serveAssets "assets": 
    when defined release:
      # Note: theme assets are NOT embedded as servable files. The embedded
      # default theme bundle only seeds `<project>/themes/default/`; the
      # built site and the dev server always read assets from the project.
      # (Tabler SVG icons for `icon()` are still embedded below.)

      # embed Tim Engine default theme directly into the binary for production.
      # Project themes resolve from `<project>/themes/` at runtime; the embedded
      # bundle seeds `themes/default/` into projects missing it.
      embedDirectory("themes/default", "themes/default")

      # embed Tabler SVG icons directly into the binary for production
      # embedDirectory("storage/icons", "storage/icons")

      # Preload embedded resources into memory (default theme bundle used for
      # seeding `themes/` into projects; icons used by `icon()` in templates)
      # preloadBundle("storage/icons")
      preloadBundle("themes/default")

  #
  # Starts the application. This will start the HTTP
  # server and listen for incoming requests.
  #
  # The application will be available at the specified port.
  #
  run do(app: Application):
    # Serve processed uploads (`<project>/cache/media/`) at `/media/*`.
    # The `serveAssets "assets"` mount only covers `/assets/*` (single
    # prefix), so chain a media branch in front of it.
    let prevAssetsHandler = app[].assetsHandler
    app.withAssetsHandler:
      proc (req: var Request, res: var Response, foundRes: var bool) =
        if req.path == "/media" or req.path.startsWith("/media/"):
          var rel = if req.path == "/media": ""
                    else: req.path[mediaUrlPrefix.len .. ^1]
          let q = rel.find('?')
          if q >= 0:
            rel = rel[0 ..< q]
          rel = normalizedPath(rel.strip(chars = {'/'}, leading = true))
          if rel.len > 0 and not rel.startsWith(".") and rel != ".." and
              not rel.startsWith(".." / ""):
            let fpath = stupidGreenProjectPath / "cache" / mediaDirName / rel
            if fileExists(fpath):
              req.sendAssetFile(fpath, res.getHeaders())
              foundRes = true
          return
        if prevAssetsHandler != nil:
          prevAssetsHandler(req, res, foundRes)

    # StupidGreen WebSocket endpoint for live-reloading.
    if enableBrowserSync:
      App.server.registerCallback("/ws",
        proc (req: pw.HttpRequest, res: pw.HttpResponse) {.gcsafe.} =
          discard websocketUpgrade(res, req,
            onOpen = onOpenCallback,
            onClose = onClose,
            onError = onError)
      )

    # ActivityPub federation endpoints (WebFinger, actor, inbox, outbox, ...).
    # Exact-path low-level callbacks, mirroring the `/ws` pattern above.
    if activitypub.apEnabled():
      for apPath in activitypub.apPaths():
        App.server.registerCallback(apPath,
          proc (req: pw.HttpRequest, res: pw.HttpResponse) {.gcsafe.} =
            {.gcsafe.}:
              activitypub.apRoute(req, res)
        )
