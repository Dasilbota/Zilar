-- Lua 5.1 regression: two photos and two catalogs, independent per-photo recipes,
-- grouped sync, cached defaults and preserving unsaved changes after a write failure.
package.path = "Zilar.lrplugin/?.lua;" .. package.path
local Json = require "Json"
local persisted, tasks, fail = {}, {}, false
local sidecars, sidecarFail, corrupt = {}, false, {}
local modules={
    LrPathUtils={child=function(a,b)return a.."/"..b end,parent=function()return "root" end},
    LrDigest={SHA256={digest=function(path)return path end}},
    LrDialogs={message=function()end},
    LrTasks={pcall=pcall,sleep=function()end,startAsyncTask=function(f)tasks[#tasks+1]=f end},
    LrView={},
}
_PLUGIN={path="project/plugin"}
function import(name) return assert(modules[name],name) end
package.preload.ProjectData=function() return {
    read=function(folder,key) return persisted[folder.."/"..key] end,
    readPath=function(path)
        if corrupt[path] then error("bad json") end
        return sidecars[path]
    end,
    write=function(folder,records,helper)
        if helper=="sidecar_files.py" then
            if sidecarFail then error("read-only folder") end
            for _,v in pairs(records) do sidecars[v.path]=Json.clone(v.data) end
            return
        end
        if fail then error("disk unavailable") end
        for k,v in pairs(records) do persisted[folder.."/"..k]=Json.clone(v) end
    end,
} end
local Recipes=require "PhotoRecipes"
local catalog={getPath=function()return "catalog-A" end}
local a,b={localIdentifier=1},{localIdentifier=2}
local defaults={film="Portra",paper="Endura",mode="full",options={}}
local store=Recipes.open(catalog)
local own=store:get(a,defaults)
own.film="Tri-X"; own.paper="MG"; own.options.grain=1.6
store:set(a,own)
local second=store:get(b,defaults)
second.options.film_ev=1
store:set(b,Recipes.merge(second,own,{[3]=true}))
fail=true
assert(not pcall(function()store:flush()end))
fail=false
store:flush()
local reopened=Recipes.open(catalog)
assert(reopened:get(a,defaults).film=="Tri-X")
local independent=reopened:get(b,defaults)
assert(independent.film=="Portra" and independent.options.film_ev==1 and independent.options.grain==1.6)
local other=Recipes.open({getPath=function()return "catalog-B" end})
assert(other:get(a,defaults).film=="Portra")
assert(Json.decode('{"label":"\\u80f6\\u7247","choice":false}').label=="胶片")
-- The film, print and scanner controls travel with their section (and a photo without them gets the neutral value back).
do
    local src={film="Tri-X",paper="MG",options={pd_on=true,pc_gamma=1.3,h_str_r=2,g_size_r=1.5,sc_blur=1,glare_rough=.4,film_gamma=1.2,cd_on=true}}
    local dst={film="Portra",paper="Endura",options={sc_blur=3,h_str_r=3}}
    src.options.prep_exposure=1.5
    local m=Recipes.merge(dst,src,{[2]=true})
    assert(m.options.pd_on==true and m.options.pc_gamma==1.3 and m.film=="Portra" and m.options.h_str_r==3 and m.options.sc_blur==3 and m.options.prep_exposure==1.5)
    m=Recipes.merge(dst,src,{[3]=true})
    assert(m.options.h_str_r==2 and m.options.g_size_r==1.5 and m.options.glare_rough==.4 and m.options.film_gamma==1.2 and m.options.cd_on==true)
    m=Recipes.merge(dst,src,{[4]=true})
    assert(m.options.sc_blur==1 and m.options.h_str_r==3)
    local old=Recipes.merge(src,{film="X",options={}},{[2]=true,[3]=true,[4]=true})
    assert(old.options.pd_on==nil and old.options.sc_blur==nil and old.options.h_str_r==nil and old.options.film_gamma==nil)
end
print("Per-photo round-trip, retry, selective sync and catalog isolation passed.")

-- Settings file next to the photo.
local function photo(idn,path,virtual)
    return {localIdentifier=idn,getRawMetadata=function(_,what)
        if what=="path" then return path elseif what=="isVirtualCopy" then return virtual or false end
    end}
end
local errors={}
local function open(name) return Recipes.open({getPath=function()return name end},function(m)errors[#errors+1]=m end) end
local p1=photo(10,"D:/shots/a.dng")
local A=open("catalog-A")
local r=A:get(p1,defaults); r.film="Tri-X"; r.options.grain=2
A:set(p1,r); A:flush()
local side=sidecars["D:/shots/a.dng.spektrafilm.json"]
assert(side and side.version==1 and side.recipe.film=="Tri-X" and side.recipe.options.grain==2, "sidecar written")
-- a different catalog (other ids, nothing stored inside the app) still finds it
local C=open("catalog-C")
local fromFile=C:get(photo(999,"D:/shots/a.dng"),defaults)
assert(fromFile.film=="Tri-X" and fromFile.options.grain==2, "sidecar read in a new catalog")
-- the file next to the photo wins over the copy inside the app
local D=open("catalog-D")
persisted[D.folder.."/11"]={film="Old",paper="Endura",options={}}
sidecars["D:/shots/b.dng.spektrafilm.json"]={version=1,recipe={film="New",paper="Endura",options={}}}
assert(D:get(photo(11,"D:/shots/b.dng"),defaults).film=="New", "sidecar wins")
-- virtual copies keep their settings inside the app only
local V=open("catalog-V")
local vr=V:get(photo(20,"D:/shots/v.dng",true),defaults); vr.film="Vivid"
V:set(photo(20,"D:/shots/v.dng",true),vr); V:flush()
assert(sidecars["D:/shots/v.dng.spektrafilm.json"]==nil, "no sidecar for a virtual copy")
assert(persisted[V.folder.."/20"].film=="Vivid")
-- settings made before the feature get their file the first time the photo is opened
local M=open("catalog-M")
persisted[M.folder.."/30"]={film="Ektar",paper="Endura",options={}}
assert(M:get(photo(30,"D:/shots/m.dng"),defaults).film=="Ektar")
M:flush()
assert(sidecars["D:/shots/m.dng.spektrafilm.json"].recipe.film=="Ektar", "one-time sidecar creation")
-- an unreadable file is ignored and never overwritten
local K=open("catalog-K")
persisted[K.folder.."/40"]={film="Keep",paper="Endura",options={}}
corrupt["D:/shots/k.dng.spektrafilm.json"]=true
assert(K:get(photo(40,"D:/shots/k.dng"),defaults).film=="Keep")
K:flush()
assert(sidecars["D:/shots/k.dng.spektrafilm.json"]==nil, "unreadable sidecar not overwritten")
-- a folder that cannot be written warns once and the in-app copy is still saved
sidecarFail=true
local W=open("catalog-W")
local wr=W:get(photo(50,"E:/ro/w.dng"),defaults); wr.film="Fuji"
W:set(photo(50,"E:/ro/w.dng"),wr); W:flush()
wr.film="Fuji2"; W:set(photo(50,"E:/ro/w.dng"),wr); W:flush()
sidecarFail=false
assert(persisted[W.folder.."/50"].film=="Fuji2", "in-app copy saved")
local warned=0
for _,m in ipairs(W.onError and errors or {}) do if m:find("next to the photo",1,true) then warned=warned+1 end end
assert(warned==1, "warned exactly once, got "..warned)
print("Settings file next to the photo: write, new catalog, priority, virtual copy, migration, corrupt file, read-only folder passed.")
