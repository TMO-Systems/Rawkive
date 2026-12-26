-- Adds the photos of a Rawkive project to the open catalog. Files stay where they are.
local LrApplication   = import "LrApplication"
local LrDialogs       = import "LrDialogs"
local LrFileUtils     = import "LrFileUtils"
local LrLocalization  = import "LrLocalization"
local LrPathUtils     = import "LrPathUtils"
local LrProgressScope = import "LrProgressScope"
local LrTasks         = import "LrTasks"

local Jobs, busy = {}, false

local function L(english, german)
  return LrLocalization.currentLanguage() == "de" and german or english
end

-- Line 1: name of the project. Then per photo: collection, tab, path.
-- With an umlaut or accent, further spellings of the path follow. Lightroom's catalog may hold another one than the drive.
local function read(file)
  local text = LrFileUtils.readFile(file)
  local project, body = text:match("^([^\n]*)\n(.*)$")
  if not project or project == "" then return nil end
  local rows = {}
  for collection, rest in body:gmatch("([^\t\n]+)\t([^\n]+)") do
    local paths = {}
    for path in rest:gmatch("[^\t]+") do paths[#paths + 1] = path end
    rows[#rows + 1] = { collection = collection, paths = paths }
  end
  return project, rows
end

local function import1(file)
  local project, rows = read(file)
  LrFileUtils.delete(file)
  if not project or #rows == 0 then return end
  local catalog = LrApplication.activeCatalog()

  local new = 0
  for _, r in ipairs(rows) do
    for _, path in ipairs(r.paths) do r.photo = r.photo or catalog:findPhotoByPath(path) end
    if not r.photo then new = new + 1 end
  end
  -- Lightroom needs about a second per photo here. Its own import window is much faster.
  if new > 300 then
    local answer = LrDialogs.confirm(
      L("Add " .. new .. " photos from “" .. project .. "”?", new .. " Fotos aus „" .. project .. "“ hinzufügen?"),
      L("This can take about " .. math.ceil(new / 60) .. " minutes. You can keep working.",
        "Das kann etwa " .. math.ceil(new / 60) .. " Minuten dauern. Du kannst dabei weiterarbeiten."),
      L("Add", "Hinzufügen"), L("Cancel", "Abbrechen"))
    if answer ~= "ok" then return end
  end

  local progress = LrProgressScope { title = "Rawkive: " .. project }
  local set
  catalog:withWriteAccessDo("Rawkive", function()
    set = catalog:createCollectionSet(project, nil, true)
  end, { timeout = 60 })

  local collections, failed = {}, 0
  for first = 1, #rows, 25 do -- small steps, so Lightroom stays usable
    if progress:isCanceled() then break end
    local last = math.min(first + 24, #rows)
    -- A new collection can only be filled after the step that created it.
    catalog:withWriteAccessDo("Rawkive", function()
      for i = first, last do
        local name = rows[i].collection
        collections[name] = collections[name] or catalog:createCollection(name, set, true)
      end
    end, { timeout = 60 })
    catalog:withWriteAccessDo("Rawkive", function()
      local groups = {}
      for i = first, last do
        local r = rows[i]
        if not r.photo then
          local ok, photo = LrTasks.pcall(function() return catalog:addPhoto(r.paths[1]) end)
          if ok then r.photo = photo else failed = failed + 1 end
        end
        if r.photo then
          groups[r.collection] = groups[r.collection] or {}
          table.insert(groups[r.collection], r.photo)
        end
      end
      for name, photos in pairs(groups) do collections[name]:addPhotos(photos) end
    end, { timeout = 60 })
    progress:setPortionComplete(last, #rows)
  end
  progress:done()

  if set then catalog:setActiveSources { set } end
  if failed > 0 then
    LrDialogs.message("Rawkive",
      L("Files that could not be added: " .. failed .. ". They are unchanged in the project folder.",
        "Nicht hinzugefügte Dateien: " .. failed .. ". Sie liegen unverändert im Projektordner."), "warning")
  end
end

function Jobs.run()
  if busy then return end
  busy = true
  LrTasks.startAsyncTask(function()
    local folder = LrPathUtils.child(LrPathUtils.getStandardFilePath("home"), "Library/Application Support/Rawkive/Lightroom")
    local found = true
    while found do
      found = false
      if LrFileUtils.exists(folder) then
        for file in LrFileUtils.files(folder) do
          if LrPathUtils.extension(file) == "job" then
            found = true
            local ok, problem = LrTasks.pcall(import1, file)
            if not ok then
              LrFileUtils.delete(file)
              LrDialogs.message("Rawkive", tostring(problem), "critical")
            end
          end
        end
      end
    end
    busy = false
  end)
end

return Jobs
