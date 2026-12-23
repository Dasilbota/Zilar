local LrFileUtils = import "LrFileUtils"
local LrPathUtils = import "LrPathUtils"
local LrTasks = import "LrTasks"
local WorkFolder = require "WorkFolder"
local Worker = require "WorkerSession"
local Json = require "Json"
local child = LrPathUtils.child
local Inspector = {}
Inspector.__index = Inspector

function Inspector.new(session, render)
    return setmetatable({session=session,render=render},Inspector)
end

-- Reuse the TIFF when adjusting the comparison divider or moving a native crop.
-- Keep the finished comparison separate from the single-photo rendering inputs.
-- The Prep values (without the prep_ prefix) for the tone mask.
local function prepJson(options)
    local values={}
    for key,value in pairs(options or {}) do
        if type(key)=="string" and key:sub(1,5)=="prep_" and tonumber(value) then values[key:sub(6)]=tonumber(value) end
    end
    return Json.encode(values)
end

-- The photo as Lightroom hands it over (before any film), rendered once per photo and size and kept for the views.
-- A native-resolution view reads it at full size; the eyedropper uses the fit-size one.
function Inspector:source(photo, width, height, version, zoom)
    local box = width.."x"..height
    local sourceKey = Json.encode({photo=tostring(photo.localIdentifier),edited=photo:getRawMetadata("lastEditTime"),
        version=version,size=zoom and "native" or box})
    if self.sourceKey ~= sourceKey then
        if self.folder then LrFileUtils.delete(self.folder) end
        self.folder = WorkFolder(self.session,"inspect-input")
        self.key, self.data, self.sourceKey = nil,nil,nil
        self.original = self.render.input(photo,self.folder,not zoom and width or nil,not zoom and height or nil,"srgb")
        self.sourceKey = sourceKey
    end
    return self.original
end

-- Average colour of the original around a point (fractions of the photo): luma, r, g, b, hue and chroma.
function Inspector:sample(photo, width, height, version, x, y)
    local original = self:source(photo,width,height,version,false)
    local result = child(self.folder,"sample.json")
    LrFileUtils.delete(result)
    Worker.request(self.session,{"sample","--input",original,"--output",result,"--x",tostring(x),"--y",tostring(y)},150)
    local colour = Json.decode(LrFileUtils.readFile(result))
    LrFileUtils.delete(result)
    return colour
end

function Inspector:view(photo, recipe, inspection, width, height, version, current)
    local half = inspection.zoom == "z50"
    local zoom = inspection.zoom == "roi" or half
    local box = width.."x"..height
    if not zoom then self.region=nil end
    -- 50%: read twice the area at full size, then show it at half size.
    local nativeBox = half and (width*2).."x"..(height*2) or box
    self:source(photo,width,height,version,zoom)
    if not current() then return end
    local key = Json.encode({recipe=recipe,size=box,zoom=inspection.zoom,x=zoom and inspection.x,y=zoom and inspection.y})
    if self.key ~= key then
        if self.data then LrFileUtils.delete(self.data.folder) end
        self.key=nil
        local data = {folder=WorkFolder(self.folder,"result"),original=self.original}
        self.data=data
        local fraction
        if zoom then
            data.original,data.info=child(data.folder,"roi.tif"),child(data.folder,"region.json")
            Worker.request(self.session,{"crop-input","--input",self.original,"--output",data.original,"--info",data.info,
                "--box",nativeBox,"--x",tostring(inspection.x/100),"--y",tostring(inspection.y/100)},150)
            local region=Json.decode(LrFileUtils.readFile(data.info))
            self.region=region
            fraction=region.fraction
        end
        if not current() then return end
        data.after=child(data.folder,"after.png")
        self.render.film(self.session,data.original,data.after,recipe.film,recipe.paper,recipe.mode,recipe.options,
            {displayProof=true,inputSpace="srgb",outputSpace="srgb",frameFraction=fraction,paperBorder="none"})
        self.key=key
    end
    if not current() then return end
    local result=WorkFolder(self.session,"inspection")
    local output,hist=child(result,"view.png"),child(result,"histogram.png")
    local args={"inspect","--before",self.data.original,"--after",self.data.after,"--mode",inspection.mode,"--tone",inspection.tone or "off","--hist",inspection.hist or "rgb","--scope",inspection.scope or "histogram",
        "--prep-json",prepJson(recipe.options),
        "--halation-json",inspection.tone=="halation" and Json.encode({film=recipe.film,paper=recipe.paper,options=recipe.options}) or "{}",
        "--position",tostring(inspection.divider),"--orient",inspection.orient=="h" and "h" or "v","--box",box,"--output",output,"--histogram",hist}
    if self.data.info then args[#args+1]="--info";args[#args+1]=self.data.info end
    if inspection.clip==true then args[#args+1]="--clip-blown" end
    if inspection.clipColour==true then args[#args+1]="--clip-colour" end
    for _,key in ipairs({"reference","reference2"}) do
        local pinned=inspection[key]
        if type(pinned)=="string" and pinned~="" and LrFileUtils.exists(pinned) then args[#args+1]="--reference";args[#args+1]=pinned end
    end
    if half then args[#args+1]="--scale";args[#args+1]="0.5" end
    local ok,why=LrTasks.pcall(Worker.request,self.session,args,150)
    if not ok or not current() then
        LrFileUtils.delete(result)
        if not ok then error(why,0) end
        return
    end
    if self.outputFolder then LrFileUtils.delete(self.outputFolder) end
    self.outputFolder=result
    return output,hist
end

return Inspector
