-- Recipe files: names, folders, migration from the old single JSON files.
package.path="Zilar.lrplugin/?.lua;"..package.path
local Json=require "Json"
local files,stored={}, {}
local function has(base,p)return p:sub(1,#base+1)==base.."/" end
local modules={
    LrPathUtils={child=function(a,b)return a.."/"..b end,parent=function()return "." end},
    LrFileUtils={
        exists=function(p)
            if files[p] then return "file" end
            for path in pairs(files) do if has(p,path) then return "directory" end end
            return false
        end,
        recursiveFiles=function(base)
            local list={}
            for path in pairs(files) do if has(base,path) then list[#list+1]=path end end
            table.sort(list);local i=0
            return function() i=i+1;return list[i] end
        end,
        readFile=function(p)return files[p] end,
        move=function(a,b)files[b]=files[a];files[a]=nil;return true end},
    LrTasks={pcall=pcall},
}
function import(name)return assert(modules[name],name) end
_PLUGIN={path="Zilar.lrplugin"}
package.loaded.ProjectData={
    read=function(folder,key)return stored[folder.."/"..key] end,
    write=function(folder,records,helper)
        assert(helper=="recipe_files.py")
        for k,v in pairs(records) do files[folder.."/"..k..".json"]=Json.encode(v) end
    end}
local Recipes=require "RecipeFiles"
local Settings=dofile("Zilar.lrplugin/ExportSettings.lua")

assert(Recipes.valid("Plain") and Recipes.valid("Trip/Beach day") and Recipes.valid("Café ☀"))
for _,bad in ipairs({"","a//b","/a","a/","a:b","a*","a?","NUL","dir/con","trail.","a|b"," x"}) do
    assert(not Recipes.valid(bad),"should refuse '"..bad.."'")
end
assert(Recipes.sanitize("a/b:c?")=="a-b-c-" and Recipes.valid(Recipes.sanitize("CON")) and Recipes.valid(Recipes.sanitize("...")))

-- Migration: old file converted once, odd names made safe, duplicates kept apart, old file set aside.
stored[".runtime/film-presets"]={["Warm/Portra"]={film="a"},["Warm-Portra"]={film="b"},["Fine"]={film="c"}}
files["./.runtime/film-presets.json"]="old"
stored["./.runtime/film-presets"]=stored[".runtime/film-presets"]
local list=Settings.presets(true)
local n=0 for _ in pairs(list) do n=n+1 end
assert(n==3 and list.Fine.film=="c","all three migrated: "..n)
assert(list["Warm-Portra"] and list["Warm-Portra (2)"],"name clash resolved")
assert(not files["./.runtime/film-presets.json"] and files["./.runtime/film-presets.migrated.json"],"old file set aside")
assert(next(Settings.presets(false))==nil,"output list starts empty")
Settings.savePreset("Trips/Rio",{format="tif"},false)
assert(Settings.presets(false)["Trips/Rio"].format=="tif" and files["./Recipes/Output/Trips/Rio.json"])
print("Passed recipe files: names, folders, migration.")
