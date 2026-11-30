local LrFileUtils = import "LrFileUtils"
local LrPathUtils = import "LrPathUtils"
local LrTasks = import "LrTasks"
local Data = require "ProjectData"
local Recipes = require "RecipeFiles"

local Settings = {}
local root = LrPathUtils.parent(_PLUGIN.path)
local runtime = LrPathUtils.child(root, ".runtime")
local config = LrPathUtils.child(runtime, "export-settings.tsv")

local function valid(folder, format, edge, mode)
    return type(folder)=="string" and not folder:find("%c") and LrPathUtils.isAbsolute(folder)
        and (format == "jpg" or format == "tif" or format == "png" or format == "di")
        and type(edge)=="number" and edge>=0 and edge<=65535 and edge==math.floor(edge)
        and (mode == "full" or mode == "fast-color")
end

function Settings.load()
    local defaults = { folder = LrPathUtils.child(root, "exports"), format = "jpg", edge = 0, mode = "full" }
    local parsed, saved = LrTasks.pcall(Data.read, runtime, "export-settings")
    if parsed and type(saved)=="table" and valid(saved.folder,saved.format,saved.edge,saved.mode) then return saved end
    if LrFileUtils.exists(config) ~= "file" then return defaults end
    local ok, data = LrTasks.pcall(LrFileUtils.readFile, config)
    if ok and type(data) == "string" then
        local format, edge, mode, folder = data:match("^v2\t(%a+)\t(%d+)\t([%a-]+)\t([^\t\r\n]+)\r?\n?$")
        if not format then
            format, edge, folder = data:match("^v1\t(%a+)\t(%d+)\t([^\t\r\n]+)\r?\n?$")
            mode = "full"
        end
        edge = tonumber(edge)
        local parsed, usable = LrTasks.pcall(valid, folder, format, edge, mode)
        if parsed and usable then return { folder = folder, format = format, edge = edge, mode = mode } end
    end
    return defaults
end

function Settings.save(folder, format, edge, mode, printing)
    mode = mode or "full"
    if not valid(folder, format, edge, mode) then error("Invalid export settings.", 0) end
    Data.write(runtime, {["export-settings"]={folder=folder,format=format,edge=edge,mode=mode,printing=printing or {}}})
end

-- Recipes are one file each in Recipes/Film and Recipes/Output. Recipes saved by
-- older builds (.runtime/film-presets.json, print-recipes.json) are converted once.
local function migrate(film)
    local key=film and "film-presets" or "print-recipes"
    local old=Data.read(runtime,key)
    if type(old)~="table" or not next(old) then return end
    local converted,used={},{}
    local names={}
    for name in pairs(old) do names[#names+1]=tostring(name) end
    table.sort(names)
    for _,name in ipairs(names) do
        if type(old[name])=="table" then
            local base=Recipes.sanitize(name)
            local final,n=base,1
            while used[final:lower()] do n=n+1;final=base.." ("..n..")" end
            used[final:lower()]=true
            converted[final]=old[name]
        end
    end
    Recipes.saveMany(film and "film" or "output",converted)
    local path=LrPathUtils.child(runtime,key..".json")
    LrTasks.pcall(LrFileUtils.move,path,LrPathUtils.child(runtime,key..".migrated.json"))
end

function Settings.presets(film)
    local kind=film and "film" or "output"
    local records,exists=Recipes.list(kind)
    if not exists then
        migrate(film)
        records=Recipes.list(kind)
    end
    return records
end

function Settings.savePreset(name, values, film)
    assert(type(name)=="string" and Recipes.valid(name),
        "Recipe names cannot contain \\ : * ? \" < > | and must be 100 characters or fewer. Use / to put a recipe in a folder.")
    Recipes.save(film and "film" or "output",name,values)
end

return Settings
