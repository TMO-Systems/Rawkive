return {
  LrSdkVersion = 13.0,
  LrSdkMinimumVersion = 6.0,
  LrToolkitIdentifier = "io.github.tmo-systems.rawkive.lightroom",
  LrPluginName = "Rawkive",
  LrPluginInfoUrl = "https://github.com/TMO-Systems/Rawkive",
  -- Lightroom does not always run this when it starts. That is why Rawkive opens the address below as well.
  LrInitPlugin = "Start.lua",
  LrForceInitPlugin = true,
  -- Runs when Rawkive opens lightroom://io.github.tmo-systems.rawkive.lightroom/import
  URLHandler = "OpenURL.lua",
  LrLibraryMenuItems = { { title = "Import Projects from Rawkive", file = "Start.lua" } },
  VERSION = { major = 1, minor = 0, revision = 0 },
}
