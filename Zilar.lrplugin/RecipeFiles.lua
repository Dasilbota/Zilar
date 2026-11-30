-- One .json file per recipe, kept in <plugin copy>/Recipes/Film and Recipes/Output.
-- A recipe name such as "Travel/Beach" is the file Recipes/Film/Travel/Beach.json.
local LrFileUtils = import "LrFileUtils"
local LrPathUtils = import "LrPathUtils"
local LrTasks = import "LrTasks"
local Data = require "ProjectData"
local Json = require "Json"
local child = LrPathUtils.child
local Files = {}

local root = child(LrPathUtils.parent(_PLUGIN.path), "Recipes")
local folders = {film="Film", output="Output"}
local reserved = {con=true,prn=true,aux=true,nul=true}
for i=1,9 do reserved["com"..i]=true;reserved["lpt"..i]=true end

Files.root = root

function Files.folder(kind) return child(root, folders[kind]) end

local function validPart(part)
    return type(part)=="string" and #part>=1 and #part<=100 and not part:find('[\\/:*?"<>|%c]')
        and part==part:match("^%s*(.-)%s*$") and part:sub(-1)~="." and not reserved[part:match("^[^.]*"):lower()]
end

-- "A/B/name" -> {"A","B"}, "name"; nil when any part is not a usable file name.
function Files.split(key)
    if type(key)~="string" or #key>200 then return nil end
    local parts={}
    for part in (key.."/"):gmatch("(.-)/") do
        if not validPart(part) then return nil end
        parts[#parts+1]=part
    end
    if #parts==0 then return nil end
    local name=table.remove(parts)
    return parts,name
end

function Files.valid(key) return Files.split(key)~=nil end

-- Returns records (name -> table) and whether the folder exists.
function Files.list(kind)
    local base=Files.folder(kind)
    local records={}
    if LrFileUtils.exists(base)~="directory" then return records,false end
    local prefix=(base:gsub("\\","/")).."/"
    for path in LrFileUtils.recursiveFiles(base) do
        local norm=(path:gsub("\\","/"))
        if norm:sub(1,#prefix):lower()==prefix:lower() and norm:lower():sub(-5)==".json" then
            local key=norm:sub(#prefix+1,-6)
            if Files.valid(key) then
                local ok,record=LrTasks.pcall(function() return Json.decode(LrFileUtils.readFile(path)) end)
                if ok and type(record)=="table" then records[key]=record end
            end
        end
    end
    return records,true
end

-- Write several recipes; one helper process per folder.
function Files.saveMany(kind, recipes)
    local groups={}
    for key,record in pairs(recipes) do
        local parts,name=Files.split(key)
        assert(parts, "Invalid recipe name: "..tostring(key))
        local folder=Files.folder(kind)
        for _,part in ipairs(parts) do folder=child(folder,part) end
        groups[folder]=groups[folder] or {}
        groups[folder][name]=record
    end
    for folder,records in pairs(groups) do Data.write(folder,records,"recipe_files.py") end
end

function Files.save(kind, key, record) Files.saveMany(kind,{[key]=record}) end

-- Turn an old recipe name into something usable as a file name.
function Files.sanitize(name)
    local clean=tostring(name):gsub('[\\/:*?"<>|%c]',"-"):gsub("^%s+",""):gsub("%s+$",""):gsub("%.+$","")
    clean=clean:sub(1,100)
    if not validPart(clean) then clean=(("Recipe "..clean):gsub("%s+$","")) end
    return clean
end

return Files
