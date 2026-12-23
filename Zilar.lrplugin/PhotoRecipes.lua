local LrDigest = import "LrDigest"
local LrPathUtils = import "LrPathUtils"
local LrTasks = import "LrTasks"
local Data = require "ProjectData"
local Json = require "Json"
local Recipes = {}
Recipes.__index = Recipes

local SUFFIX = ".spektrafilm.json"

function Recipes.open(catalog, onError)
    local root = LrPathUtils.child(LrPathUtils.parent(_PLUGIN.path), ".runtime")
    local digest = LrDigest.SHA256.digest(catalog:getPath())
    local folder = LrPathUtils.child(LrPathUtils.child(root, "photo-recipes"), digest)
    return setmetatable({folder=folder, sidecarFolder=LrPathUtils.child(root, "sidecar-queue"),
        onError=onError, saved={}, dirty={}, sidecarDirty={}}, Recipes)
end

local function id(photo)
    return tostring(assert(photo.localIdentifier, "Photo has no catalog identifier"))
end

-- Settings file kept next to the photo (so the film settings travel with the file,
-- whatever catalog it is added to). Virtual copies share the master's file, so they
-- do not get one and keep their settings only inside the app.
local function sidecarPath(photo)
    local ok, path, virtual = LrTasks.pcall(function()
        return photo:getRawMetadata("path"), photo:getRawMetadata("isVirtualCopy")
    end)
    if not ok or type(path) ~= "string" or path == "" then return nil, true end
    if virtual then return nil end
    return path .. SUFFIX
end

local function validRecipe(value)
    return type(value)=="table" and type(value.film)=="string" and type(value.paper)=="string"
        and (value.options==nil or type(value.options)=="table")
        and (value.printing==nil or type(value.printing)=="table")
end

local function wrap(recipe) return {version=1, recipe=recipe} end

function Recipes:noLocation()
    if self.locationWarned then return end
    self.locationWarned = true
    if self.onError then
        self.onError("Could not read the photo's file location, so no settings file was written beside it.")
    end
end

function Recipes:queueSidecar(key, path, recipe)
    self.sidecarDirty[key] = {path=path, data=wrap(Json.clone(recipe))}
end

function Recipes:get(photo, defaults)
    self.defaults = self.defaults or Json.clone(defaults)
    local key = id(photo)
    if self.saved[key] == nil then
        local sidecar, noPath = sidecarPath(photo)
        if noPath then self:noLocation() end
        local fromSidecar, sidecarMissing
        if sidecar then
            local ok, wrapped = LrTasks.pcall(Data.readPath, sidecar)
            if ok and wrapped == nil then
                sidecarMissing = true
            elseif ok and type(wrapped)=="table" and validRecipe(wrapped.recipe) then
                self.saved[key] = wrapped.recipe
                fromSidecar = true
            end
            -- An unreadable or newer-format file is ignored (and never overwritten).
        end
        if not fromSidecar then
            local ok,value = LrTasks.pcall(Data.read,self.folder,key)
            local valid = value == nil or validRecipe(value)
            self.saved[key] = ok and valid and value or false
            if self.onError and (not ok or not valid) then
                self.onError("Cannot read recipe for photo "..key.." - using current defaults.")
            end
            -- Edits made before the settings file existed: create it once.
            if sidecarMissing and ok and valid and value then
                self:queueSidecar(key, sidecar, value)
                self:schedule()
            end
        end
    end
    return Json.clone(self.saved[key] or defaults)
end

function Recipes:sidecarFailed(why)
    if self.sidecarWarned then return end
    self.sidecarWarned = true
    if self.onError then
        self.onError("Could not save settings next to the photo ("..tostring(why)..
            ") - they are still saved inside the app.")
    end
end

function Recipes:flush()
    while self.writing do LrTasks.sleep(0.05) end
    while next(self.dirty) or next(self.sidecarDirty) do
        local pending, side = self.dirty, self.sidecarDirty
        self.dirty, self.sidecarDirty = {}, {}
        self.writing = true
        local ok, why = true, nil
        if next(pending) then ok, why = LrTasks.pcall(Data.write,self.folder,pending) end
        if ok and next(side) then
            local sok, swhy = LrTasks.pcall(Data.write,self.sidecarFolder,side,"sidecar_files.py")
            if not sok then self:sidecarFailed(swhy) end
        end
        self.writing = false
        if not ok then
            for k,v in pairs(pending) do if self.dirty[k] == nil then self.dirty[k] = v end end
            for k,v in pairs(side) do if self.sidecarDirty[k] == nil then self.sidecarDirty[k] = v end end
            error(why,0)
        end
    end
end

function Recipes:schedule()
    if self.scheduled then return end
    self.scheduled = true
    LrTasks.startAsyncTask(function()
        LrTasks.sleep(0.45)
        self.scheduled = false
        local ok, why = LrTasks.pcall(function() self:flush() end)
        if not ok and self.onError then self.onError("Saving per-photo settings failed: "..tostring(why)) end
    end)
end

function Recipes:set(photo, value)
    local key = id(photo)
    self.saved[key] = Json.clone(value)
    self.dirty[key] = self.saved[key]
    local sidecar, noPath = sidecarPath(photo)
    if noPath then self:noLocation() end
    if sidecar then self:queueSidecar(key, sidecar, self.saved[key]) end
    self:schedule()
end

local groups = {
    {label="Film, paper and scan", top={"film","paper"}, opts={"scan"}},
    {label="Film exposure and enlarger", opts={"film_ev","dev_time","print_ev","print_comp","yellow","magenta","preflash","preflash_y","preflash_m","prep_exposure","prep_highlights","prep_shadows",
        "prep_contrast","prep_lift","prep_gain","prep_black","prep_white","prep_color_boost","prep_saturation","prep_midtone_detail","prep_shadow_detail","prep_highlight_detail",
        "pd_on", "pd_family", "pd_strength", "pd_scale", "pd_warmth", "pd_core_i", "pd_core_s", "pd_halo_i",
        "pd_halo_s", "pd_bloom_i", "pd_bloom_s", "pc_on", "pc_gamma", "pc_fast", "pc_slow", "pc_red", "pc_green",
        "pc_blue", "pc_exhaust"}},
    {label="Format and film effects", opts={"format_mm","lens_blur","grain_on","grain","grain_per_film","grain_mono","halation_on","antihalation",
        "halation","scatter","boost","couplers_on","couplers","dc_size","dc_tail","dc_tailw","dc_same","dc_inter","spectral_blur","glare_on","glare",
        "glare_rough", "glare_blur", "film_gamma", "grain_sublayers", "g_size_r", "g_size_g", "g_size_b", "g_layer_1",
        "g_layer_2", "g_layer_3", "g_dmin", "g_nonuni", "g_blur", "g_cloud", "g_micro_sigma", "g_micro_clump", "g_usm_sigma", "g_usm_amount",
        "h_scatter_size", "h_halo_size", "h_core", "h_tail", "h_tailw", "h_str_r", "h_str_g", "h_str_b", "h_sigma",
        "h_decay", "h_protect", "h_range", "h_thresh", "h_tsoft", "h_tluma", "cd_on", "cd_family", "cd_strength", "cd_scale", "cd_warmth", "cd_core_i",
        "cd_core_s", "cd_halo_i", "cd_halo_s", "cd_bloom_i", "cd_bloom_s"}},
    {label="Post-print grading and scene placement", opts={"exposure","contrast","brightness","saturation","highlights",
        "shadows","black","white","curves","zones","mixer","highlight_pull","shadow_pull",
        "sc_blur", "sc_white_on", "sc_white", "sc_black_on", "sc_black", "sc_unsharp_sigma", "sc_unsharp_amount"}},
    {label="Result look and simulation mode", top={"printing","mode"}},
}

function Recipes.merge(target, source, selected)
    local result = Json.clone(target)
    result.options = result.options or {}
    for i,g in ipairs(groups) do
        if selected[i] then
            for _,k in ipairs(g.top or {}) do result[k] = Json.clone(source[k]) end
            for _,k in ipairs(g.opts or {}) do result.options[k] = Json.clone((source.options or {})[k]) end
        end
    end
    return result
end

return Recipes
