local LrApplication = import "LrApplication"
local LrDate = import "LrDate"
local LrDialogs = import "LrDialogs"
local LrFileUtils = import "LrFileUtils"
local LrFunctionContext = import "LrFunctionContext"
local LrPathUtils = import "LrPathUtils"
local LrTasks = import "LrTasks"
local child = LrPathUtils.child
-- What the picture beside the photo is called in the status line.
local function scopeLabel(inspection)
    local luma=inspection.hist=="luma"
    if inspection.scope=="waveform" then return luma and "Luma waveform" or "RGB parade" end
    return (luma and "Luma" or "RGB").." histogram"
end
local function module(name) return dofile(child(_PLUGIN.path,name..".lua")) end
local Json = require "Json"
local Worker = require "WorkerSession"
local ExportInputs = require "ExportInputs"

-- What rendered the last frame (the worker writes it): " · GPU", " · CPU", or nothing when unknown.
local function processorLabel()
    local ok, label = LrTasks.pcall(function()
        local path = LrPathUtils.child(LrPathUtils.child(LrPathUtils.parent(_PLUGIN.path), ".runtime"), "processor-status.json")
        local status = Json.decode(LrFileUtils.readFile(path))
        return type(status) == "table" and type(status.using) == "string" and status.using or nil
    end)
    return ok and label and label ~= "" and (" · " .. label) or ""
end
local Settings = module("ExportSettings")
local Render, Printing, Panel = module("Render"),module("Printing"),module("RecipePanel")
local PhotoRecipes, Workspace = module("PhotoRecipes"),module("WorkspaceSession")
local Strip, Inspector = module("BrowseTools"),module("WorkspaceInspector")

local function preferred(items, value)
    for _, item in ipairs(items) do
        if item.value == value then return value end
    end
    return items[1].value
end

local function samePhoto(a, b)
    return a == b or (a and b and a.localIdentifier and a.localIdentifier == b.localIdentifier)
end

local function sameSelection(left, right)
    if #left ~= #right then return false end
    for i, photo in ipairs(left) do
        if not samePhoto(photo, right[i]) then return false end
    end
    return true
end

local function runEditor(context, ws)
    local catalog = LrApplication.activeCatalog()
    local p={photoName=""}
    local session = Render.newSession()
    local queue = {}
    local state = {revision=0,inputVersion=0,dirty=true,busy=false,closed=false,
        width=1600,height=1000,selection={},candidates={},index=0,previews={},options={},
        inspection={enabled=false,mode="after",zoom="fit",divider=50,orient="v",x=50,y=50,tone="off",hist="rgb",scope="histogram"}}
    local function status(text)
        if not state.closed then p.status=text;state.dirty=true end
    end
    local strip=Strip.new(ws,Workspace,function() state.dirty=true end)
    local inspector=Inspector.new(session,Render)
    context:addCleanupHandler(function() strip.closed=true;state.closed=true;Render.closeSession(session) end)
    local makeFolder=require "WorkFolder"
    local inputs=ExportInputs.new(makeFolder(session,"export-inputs"))
    local lists = Render.profiles(session)
    local store = PhotoRecipes.open(catalog,status)
    local presets=Settings.presets()
    local filmPresets=Settings.presets(true)
    p.film = preferred(lists.film, "kodak_portra_400")
    p.paper = preferred(lists.paper, "kodak_portra_endura")
    local previous = Settings.load()
    p.folder, p.format, p.edge = previous.folder, previous.format, previous.edge
    p.mode = previous.mode or "full"
    p.status, p.selection = "", ""
    Printing.setup(p, previous)
    p.category = "all"
    Panel.match(p, lists, state.options, false)

    local function setPicture(path, photo, mate, histogram, draft)
        state.pictureDraft=draft==true
        state.finishedRevision=path and not draft and not histogram and state.revision or nil
        p.picture, p.histogram = path,histogram
        state.picturePhoto, state.pictureMate, state.dirty = photo, mate, true
    end

    local function currentPhoto()
        return state.candidates[state.index]
    end
    local function alignPair()
        if p.pair and #state.selection > 1 and state.index > 0 then
            state.index = state.index - (state.index-1) % 2
        end
    end

    local function getRecipe()
        return {film=p.film, paper=p.paper, mode=p.mode, options=Json.clone(state.options),
                printing=Printing.snapshot(p)}
    end
    -- A photo that has no saved settings starts from the settings the window opened with, not from whatever
    -- the previous photo was left at.
    local function baseRecipe()
        return store.defaults or getRecipe()
    end
    local function pairOptions(printing, mate, second)
        printing.pairFilm, printing.pairPaper = second.film, second.paper
        printing.pairRecipe = second.options or {}
        printing.pairMode = second.mode
        printing.partnerSource = mate:getRawMetadata("path")
    end

    local function restorePhoto(force)
        local photo = currentPhoto()
        if not force and samePhoto(photo, state.controlsPhoto) then return end
        state.restoring = true
        if photo then
            local recipe = store:get(photo, baseRecipe())
            p.category, p.film, p.paper = "all", recipe.film, recipe.paper
            p.mode, state.options = recipe.mode or "full", Json.clone(recipe.options or {})
            Printing.restore(p, recipe.printing or {})
            Panel.match(p, lists, state.options, false)
        end
        state.controlsPhoto, state.signature = photo, Json.encode(getRecipe())
        state.restoring = false
    end

    local function syncSelection(keepCursor)
        local active = catalog:getTargetPhoto()
        -- With no active photo, both list APIs can return the whole filmstrip.
        local selection = active and catalog:getTargetPhotos() or {}
        local candidates = selection
        if active and #selection <= 1 then
            candidates = catalog:getMultipleSelectedOrAllPhotos()
        end
        local keep = keepCursor and samePhoto(active, state.anchor) and sameSelection(selection, state.selection)
        local cursor = keep and currentPhoto()
        local activeIndex, cursorIndex
        for i, photo in ipairs(candidates) do
            if samePhoto(photo, active) then activeIndex = i end
            if cursor and samePhoto(photo, cursor) then cursorIndex = i end
        end
        if active and not activeIndex then
            -- A source/filter may still be changing. Show only the known target.
            candidates, activeIndex, cursorIndex = { active }, 1, nil
        end
        local changed = not samePhoto(active,state.anchor) or not sameSelection(selection,state.selection)
            or not sameSelection(candidates,state.candidates)
        state.anchor, state.selection = active, selection
        if changed then state.candidates=candidates end
        state.index = cursorIndex or activeIndex or 0
        alignPair()
        return changed
    end

    local function updateControls()
        if state.closed then return end
        local photo, total = currentPhoto(), #state.candidates
        p.selection = photo and string.format("%d selected", #state.selection) or "Select photos in LrC"
        p.position = photo and string.format("%d / %d", state.index, total) or "0 / 0"
        if p.pair and photo and state.index < total then
            p.position = string.format("%d–%d / %d",state.index,state.index+1,total)
        end
        p.exportTitle = p.pair and "Develop and export pair" or (#state.selection > 1 and "Develop and export selected" or "Develop and export")
        p.canEdit = true
        p.canExport = photo ~= nil and not state.stop
        p.canRefresh = photo ~= nil and p.canEdit
        p.canPaper = p.canRefresh and not p.directScan
        p.canGrain = p.canRefresh and p.mode ~= "fast-color" and state.options.grain_on ~= false
        p.canScan = p.canRefresh and not p.forcedScan
        p.canStop = state.exporting and not state.stop
        p.canPrevious = p.canEdit and state.index > 1
        local step = p.pair and #state.selection > 1 and 2 or 1
        p.canNext = p.canEdit and state.index+step <= total
        state.dirty=true
    end

    local function buildPreview(revision,draft)
        local photo = currentPhoto()
        if not photo then status(""); return end
        local version, recipe = state.inputVersion, Panel.forRender(getRecipe(), lists)
        local film, paper = recipe.film, recipe.paper
        local mode=recipe.mode
        local width,height=state.width,state.height
        local inspection=Json.clone(state.inspection)
        if inspection.enabled then
            status((inspection.zoom=="roi" or inspection.zoom=="z50") and "Reading full-size crop…" or "Generating comparison…")
            local function current() return not state.closed and revision==state.revision end
            local path,hist=inspector:view(photo,recipe,inspection,width,height,version,current)
            if path and current() then
                setPicture(path,photo,nil,hist)
                -- Full photo size, so the window can turn a mouse drag into a new crop position.
                state.inspection.native=inspector.region and inspector.region.size or nil
                status(inspection.tone and inspection.tone~="off" and (inspection.tone=="halation" and "Mask mode · halation · colour = the light it adds" or "Mask mode · "..inspection.tone:gsub("_"," ").." · grey = where it changes the photo") or inspection.zoom=="roi" and "100% crop · "..scopeLabel(inspection) or inspection.zoom=="z50" and "50% view · "..scopeLabel(inspection) or "Fit to window · "..scopeLabel(inspection))
            end
            return
        end
        local printing = Printing.options(p, photo, film, paper, true, recipe.printing)
        printing.displayProof = true
        printing.draft = draft or nil
        local mate = p.pair and state.candidates[state.index+1] or nil
        if p.pair and p.format == "di" then setPicture(nil); status("Cineon intermediate does not support half-frame pairing."); return end
        if p.pair and not mate then setPicture(nil); status("Half-frame pairing needs the next photo."); return end
        if mate then pairOptions(printing, mate, Panel.forRender(store:get(mate, baseRecipe()),lists)) end
        local mateEdit = mate and mate:getRawMetadata("lastEditTime")
        local signature = Json.encode({recipe=recipe, print=printing, format=p.format,width=width,height=height})
        local edited = photo:getRawMetadata("lastEditTime")
        if state.closed or revision ~= state.revision then return end
        local ready = mode == "fast-color" and "HD preview · Fast color" or "HD preview · Full simulation"..processorLabel()
        if p.format == "di" then ready = "Cineon log preview · negative scan, no paper, rebate or date back overlay" end
        if draft then ready="Quick view · HD preview renders when you stop adjusting" end
        for i, entry in ipairs(state.previews) do
            if edited and entry.edited == edited and samePhoto(entry.photo, photo) and entry.version == version
                    and entry.signature == signature and samePhoto(entry.mate, mate) and entry.mateEdit == mateEdit then
                table.remove(state.previews, i)
                table.insert(state.previews, 1, entry)
                setPicture(entry.path, photo, mate)
                state.measurements = entry.measurements
                status(ready)
                return
            end
        end
        status("Generating preview…")
        if not samePhoto(state.cachedPhoto, photo) or state.cachedVersion ~= version
                or not edited or state.cachedEdit ~= edited or state.cachedWidth~=width or state.cachedHeight~=height then
            local input = Render.input(photo, session, width, height)
            if state.input then LrFileUtils.delete(state.input) end
            state.input, state.cachedPhoto, state.cachedVersion = input, photo, version
            state.cachedEdit,state.cachedWidth,state.cachedHeight = edited,width,height
        end
        if state.closed or revision ~= state.revision then return end
        local path = child(session, "preview-" .. revision .. ".png")
        local diagnostics = not draft and child(session, "measure-" .. revision .. ".tsv") or nil
        if mate then
            printing.pairInput = Render.input(mate, session, width, height)
        end
        local success, reason = LrTasks.pcall(Render.film, session, state.input, path, film, paper,
                                             mode, recipe.options, printing, diagnostics)
        if printing.pairInput then LrFileUtils.delete(printing.pairInput) end
        if not success then error(reason, 0) end
        local measurements
        if diagnostics then
            measurements=Panel.readMeasurements(diagnostics)
            LrFileUtils.delete(diagnostics)
        end
        local latestEdit = photo:getRawMetadata("lastEditTime")
        if not state.closed and revision == state.revision and samePhoto(currentPhoto(), photo) then
            if latestEdit ~= edited or (mate and mate:getRawMetadata("lastEditTime") ~= mateEdit) then
                LrFileUtils.delete(path)
                setPicture(nil)
                status("Photo adjustments changed. Refresh the preview.")
                return
            end
            if draft then
                if state.lastDraft then LrFileUtils.delete(state.lastDraft) end
                state.lastDraft=path
                setPicture(path, photo, mate, nil, true)
                status(ready)
                return
            end
            table.insert(state.previews, 1, { photo = photo, edited = edited, version = version,
                          mate = mate, mateEdit = mateEdit, signature = signature,
                          path = path, measurements = measurements })
            if #state.previews > 4 then LrFileUtils.delete(table.remove(state.previews).path) end
            setPicture(path, photo, mate)
            state.measurements = measurements
            status(ready)
            -- The thumbnail Lightroom hands out for the photo being previewed can come back white (it is being exported
            -- at the same time, and again on every Refresh). Once its preview is up, make that thumbnail from the exported image.
            if samePhoto(state.cachedPhoto, photo) and state.input then
                local source, id = state.input, tostring(photo.localIdentifier)
                LrTasks.startAsyncTask(function()
                    local small = child(session, "strip-" .. id .. ".jpg")
                    local done = LrTasks.pcall(Worker.request, session, {"thumb","--input",source,"--output",small,"--size","224x150"}, 150)
                    if done and LrFileUtils.exists(small) then
                        local bytes = LrFileUtils.readFile(small)
                        if not state.closed then strip:setImage(id, bytes) end
                    end
                    LrFileUtils.delete(small)
                end)
            end
        else
            LrFileUtils.delete(path)
        end
    end

    local function requestPreview(refreshInput,draft)
        if state.closed then return end
        alignPair()
        restorePhoto(false)
        state.revision = state.revision + 1
        state.wantDraft=draft==true and not state.inspection.enabled
        local requested = state.revision
        if refreshInput then state.inputVersion = state.inputVersion + 1 end
        local photo = currentPhoto()
        local mate = p.pair and state.candidates[state.index+1] or nil
        -- Keep the same photo on screen while its sliders render. A new
        -- selection gets a neutral canvas immediately, never a stale image.
        if not photo or not samePhoto(photo,state.picturePhoto) or not samePhoto(mate,state.pictureMate) then
            setPicture(nil)
            p.photoName = ""
        end
        state.measurements = nil
        strip:update(state.candidates,state.index,nil,refreshInput)
        updateControls()
        if photo then
            LrTasks.startAsyncTask(function()
                local ok, name = LrTasks.pcall(function()
                    local name = photo:getFormattedMetadata("fileName")
                    return mate and (name.." + "..mate:getFormattedMetadata("fileName")) or name
                end)
                if ok and not state.closed and requested == state.revision then p.photoName = name; state.dirty=true end
            end)
        end
        if state.busy then return end
        state.busy = "preview"
        updateControls()
        LrTasks.startAsyncTask(function()
            local revision
            repeat
                revision = state.revision
                -- Collapse rapid navigation and popup changes before starting work.
                LrTasks.sleep(state.wantDraft and 0.01 or 0.12)
                if not state.closed and revision == state.revision then
                    local ok, reason = LrTasks.pcall(buildPreview, revision,state.wantDraft)
                    if not ok and revision == state.revision then status(tostring(reason)) end
                end
            until state.closed or revision == state.revision
            state.busy = false
            updateControls()
        end)
    end


    local function navigate(delta)
        if state.closed then return end
        -- The host poll updates the pool. Browsing never changes the host selection.
        if not samePhoto(catalog:getTargetPhoto(), state.anchor) then
            syncSelection(false)
            requestPreview(true)
            return
        end
        local step = p.pair and #state.selection > 1 and 2 or 1
        local index = state.index + delta*step
        if index >= 1 and index <= #state.candidates then
            state.index = index
            requestPreview(false)
        end
    end

    local function exportSelection()
        if state.stop or state.closed then return end
        local shown, shownSelection = currentPhoto(), state.selection
        syncSelection(true)
        local current = currentPhoto()
        if not samePhoto(shown, current) or not sameSelection(shownSelection, state.selection) then
            requestPreview(true)
            return
        end
        if not current then updateControls(); return end
        local photos = #state.selection > 1 and state.selection or { current }
        local pair = p.pair
        if pair and #state.selection == 1 then photos = {current, state.candidates[state.index+1]} end
        if pair and p.format == "di" then status("Cineon intermediate does not support half-frame pairing."); return end
        local defaultRecipe, folder = baseRecipe(), p.folder
        local size = tonumber(p.edge)
        if not size or size < 0 or size > 65535 or size ~= math.floor(size) then
            status("Enter a whole-number long edge from 0 to 65535 (0 = original size)."); return
        end
        p.edge = size
        local edge = size > 0 and size or nil
        local settings=Printing.settings(p)
        settings.folder,settings.format,settings.edge=folder,p.format,size
        local recipes={}
        for i,photo in ipairs(photos) do
            recipes[i]=Panel.forRender(store:get(photo,defaultRecipe),lists)
        end
        local function runBatch()
            local completed, failed, skipped = 0, 0, 0
            local results, published = {}, {}
            local ok, reason = LrTasks.pcall(function()
                local accessible, problem = LrFileUtils.createAllDirectories(folder)
                if not accessible then error("Cannot create export folder: " .. tostring(problem), 0) end
                local step = pair and 2 or 1
                for index = 1, #photos, step do
                    if state.closed or state.stop then break end
                    local photo, mate = photos[index], pair and photos[index+1] or nil
                    local name = photo:getFormattedMetadata("fileName")
                    status(string.format("Exporting %d / %d · %s",index,#photos,name))
                    local input, second
                    local success, failure = LrTasks.pcall(function()
                        if pair and not mate then
                            skipped = skipped+1
                            results[#results+1] = "Skipped · "..name.." (second photo missing)"
                            return
                        end
                        local recipe = recipes[index]
                        local path, skip = Printing.target(settings, photo, recipe.film, recipe.paper, pair)
                        if skip then
                            skipped = skipped+1
                            results[#results+1] = "Skipped · "..name.." (file already exists)"
                            return
                        end
                        local outputKey = LrPathUtils.standardizePath(path):lower()
                        if published[outputKey] then
                            skipped = skipped+1
                            results[#results+1] = "Skipped · "..name.." (same-name output already in this batch)"
                            return
                        end
                        if settings.collision == "overwrite" and LrFileUtils.exists(path) == "file"
                                and catalog:findPhotoByPath(path) then
                            error("Target file belongs to the current LrC catalog and cannot be overwritten: "..path,0)
                        end
                        local printing = Printing.options(settings, photo, recipe.film, recipe.paper, false, recipe.printing)
                        local start = LrDate.currentTime()
                        local reused, mateReused
                        status(string.format("%d / %d · Preparing LrC image · %s",index,#photos,name))
                        input,reused = inputs:acquire(photo,edge,printing.metaMode)
                        if state.closed then return end
                        if mate then
                            pairOptions(printing, mate, recipes[index+1])
                            second,mateReused = inputs:acquire(mate,edge,printing.metaMode)
                            printing.pairInput = second.path
                        end
                        if state.closed then return end
                        local rendered = LrDate.currentTime()
                        status(string.format("%d / %d · Rendering final image · %s",index,#photos,name))
                        Render.film(session, input.path, path, recipe.film, recipe.paper, recipe.mode, recipe.options, printing)
                        completed = completed + 1
                        published[outputKey] = true
                        local cacheNote = reused and (not mate or mateReused) and " (reused)" or ""
                        results[#results+1] = string.format("Done · %s  |  LrC %.1f s%s, render and write %.1f s",
                            path,rendered-start,cacheNote,LrDate.currentTime()-rendered)
                    end)
                    inputs:release(input)
                    inputs:release(second)
                    if not success then
                        failed = failed + 1
                        results[#results+1] = "Failed · "..name..": "..tostring(failure)
                    end
                end
            end)
            if state.closed then return end
            if not ok then results[#results+1] = tostring(reason) end
            local detail=table.concat(results,"\n")
            local summary = string.format("Exported %d, failed %d.", completed, failed)
            if skipped > 0 then summary = summary.." Skipped "..skipped.." item(s)." end
            if state.stop then summary = summary.." Queue stopped." end
            status(summary)
            state.results=table.concat({state.results or "",summary,detail},"\n"):gsub("^\n","")
        end
        queue[#queue+1]=runBatch
        state.dirty=true
        if state.exporting then return end
        state.exporting=true
        updateControls()
        LrTasks.startAsyncTask(function()
            while #queue>0 and not state.closed and not state.stop do
                local batch=table.remove(queue,1)
                local ok,reason=LrTasks.pcall(batch)
                if not ok then status(tostring(reason)) end
            end
            if state.stop and #queue>0 then
                local note=string.format("Cancelled %d pending batch(es).",#queue)
                state.results=(state.results or "").."\n"..note
                status(note)
            end
            queue={}
            state.exporting,state.stop=false,false
            updateControls()
        end)
    end

    local function savePhoto(preferPaper,draft)
        Panel.match(p,lists,state.options,preferPaper)
        local recipe=getRecipe()
        local signature=Json.encode(recipe)
        if signature~=state.signature and currentPhoto() then
            store:set(currentPhoto(),recipe)
            state.signature=signature
        end
        requestPreview(false,draft)
    end

    local function output()
        local keys={"folder","format","edge","pair","quality","space","bits","collision","nameTemplate",
            "pngBits","sharpen","metaMode","metaAuthor","metaCopyright"}
        local data={}
        for _,key in ipairs(keys) do data[key]=p[key] end
        return data
    end

    local function presetNames(records)
        local names={}
        for name in pairs(records) do names[#names+1]=name end
        table.sort(names,function(x,y) return x:lower()<y:lower() end)
        return names[1] and names
    end

    local function publish()
        if not state.dirty then return end
        state.dirty=false
        local photo=currentPhoto()
        Workspace.publish(ws,{photoId=photo and tostring(photo.localIdentifier) or "",fileName=p.photoName,
            index=state.index,total=#state.candidates,position=p.position,selection=p.selection,draft=state.pictureDraft,
            canPin=state.finishedRevision==state.revision and not state.inspection.enabled,
            partnerId=p.pair and state.candidates[state.index+1] and tostring(state.candidates[state.index+1].localIdentifier) or "",
            status=(state.exporting and ("Export queue · pending "..#queue.." batch(es)  |  ") or "")..(p.status or ""),busy=state.busy,preview=p.picture,histogram=p.histogram,inspection=state.inspection,
            filmItems=lists.film,paperItems=p.paperItems[1] and p.paperItems,categories=Panel.categories(lists),
            recipe=getRecipe(),export=output(),presets=presetNames(presets),filmPresets=presetNames(filmPresets),diagnostics=state.measurements,
            results=state.results,thumbs=strip.items[1] and strip:snapshot(),stockHint=p.stockHint,forcedScan=p.forcedScan,
            devTimes=p.devTimes,filmBw=p.filmBw,noAntihalation=p.noAntihalation,directScan=p.directScan,canScan=p.canScan,canPaper=p.canPaper,canGrain=p.canGrain,canEdit=p.canEdit,
            canExport=p.canExport,canRefresh=p.canRefresh,canStop=p.canStop,canPrevious=p.canPrevious,
            canNext=p.canNext,canBackPage=strip.back,canNextPage=strip.forward,exportTitle=p.exportTitle})
    end

    local function applyEdit(a)
        local key,value=a.key,a.value
        if a.group=="export" then
            if output()[key]==nil then return end
            if key=="folder" and (type(value)~="string" or value:find("%c") or not LrPathUtils.isAbsolute(value)) then
                error("Enter the full export folder path.",0)
            end
            if key=="pngBits" and value~=8 and value~=16 then return end
            if key=="metaMode" and value~="none" and value~="copyright" and value~="no_location" and value~="all" then return end
            if (key=="metaAuthor" or key=="metaCopyright") and (type(value)~="string" or #value>200 or value:find("%c")) then
                error("Enter a short single-line text (max 200 bytes).",0)
            end
            p[key]=value
            if key=="pair" or key=="format" or (key=="space" and p.format=="di") then
                requestPreview(false)
            else
                state.dirty=true
            end
        elseif currentPhoto() then
            if a.group=="recipe" then
                if key~="film" and key~="paper" and key~="mode" then return end
                p[key]=value
            elseif a.group=="options" then
                if key=="scan" and p.forcedScan then return end
                if value==Json.null then value=nil end
                state.options[key]=value
            elseif a.group=="printing" and Printing.snapshot(p)[key]~=nil then
                if key=="watermarkPng" then
                    value=tostring(value):match("^%s*(.-)%s*$"):gsub('^"(.*)"$','%1')
                    if value~="" and (not value:lower():match("%.png$") or not LrPathUtils.isAbsolute(value)) then
                        error("Enter the full path of the PNG watermark file.",0)
                    end
                end
                if (key=="paperCaption" or key=="watermarkText") and (type(value)~="string" or #value>480 or value:find("%c")) then
                    error("Enter a short single-line caption (max 480 UTF-8 bytes).",0)
                end
                if (key=="paperColor" or key=="watermarkColor") and (type(value)~="string" or not value:match("^#%x%x%x%x%x%x$")) then
                    error("Enter a six-digit color value, e.g. #F7F3E9.",0)
                end
                p[key]=value
            else return end
            savePhoto(key=="film",a.draft)
        end
    end

    local function paste(batch,groups)
        local current=currentPhoto()
        if not current then return end
        local source=batch and getRecipe() or store.clipboard
        if not source then status("Copy photo settings first.");return end
        if batch and #state.selection<2 then status("Select at least two photos in LrC first.");return end
        local selected,count={},0
        for _,i in ipairs(groups or {}) do selected[i]=true end
        if not next(selected) then status("Select the setting groups to apply.");return end
        for _,photo in ipairs(batch and state.selection or {current}) do
            if not batch or not samePhoto(photo,current) then
                store:set(photo,PhotoRecipes.merge(store:get(photo,baseRecipe()),source,selected))
                count=count+1
            end
        end
        restorePhoto(true)
        requestPreview(false)
        status(string.format("Updated %d photo(s).",count))
    end

    local function preset(a)
        if a.operation=="save" then
            local values=Printing.settings(p)
            for _,key in ipairs({"format","edge","mode","folder"}) do values[key]=p[key] end
            Settings.savePreset(a.name,values)
            presets[a.name]=values
            status("Saved output recipe · "..a.name)
        elseif a.operation=="load" and presets[a.name] then
            local values=presets[a.name]
            for k in pairs(Printing.settings(p)) do if values[k]~=nil then p[k]=values[k] end end
            for _,k in ipairs({"format","edge","mode","folder"}) do if values[k]~=nil then p[k]=values[k] end end
            savePhoto(false)
        end
    end

    -- Re-read the Recipes folder (after files were renamed, deleted or added outside the plugin).
    local function recipeRescan()
        presets=Settings.presets()
        filmPresets=Settings.presets(true)
        status("Recipe list refreshed.")
    end

    local function filmPreset(a)
        local photo=currentPhoto()
        if not photo then return end
        if a.operation=="save" then
            local recipe=getRecipe()
            Settings.savePreset(a.name,recipe,true)
            filmPresets[a.name]=recipe
            status("Saved film recipe · "..a.name)
            return
        end
        local recipe=filmPresets[a.name]
        if not recipe then error("Select a saved film recipe.",0) end
        if type(recipe)~="table" or type(recipe.film)~="string" or type(recipe.paper)~="string"
            or type(recipe.options)~="table" or type(recipe.printing)~="table"
            or (recipe.mode~="full" and recipe.mode~="fast-color") then
            error("Invalid film recipe data: "..a.name,0)
        end
        local targets={photo}
        if a.operation=="selection" then
            if syncSelection(true) then
                requestPreview(false);status("Selection changed. Check it and apply again.");return
            end
            if #state.selection<2 then status("Select at least two photos in LrC first.");return end
            targets=state.selection
        elseif a.operation~="current" then return end
        for _,target in ipairs(targets) do store:set(target,recipe) end
        restorePhoto(true)
        requestPreview(false)
        status(string.format("Applied '%s' to %d photo(s).",a.name,#targets))
    end

    local function dispatch(kind,a)
        a=a or {}
        if kind=="close" then state.closed=true;return end
        if kind=="viewport" then
            local width,height=tonumber(a.width),tonumber(a.height)
            if not width or not height or width<64 or height<64 then return end
            local scale=math.min(1,4096/math.max(width,height))
            width,height=math.max(64,math.floor(width*scale+.5)),math.max(64,math.floor(height*scale+.5))
            if width~=state.width or height~=state.height then
                state.width,state.height=width,height
                requestPreview(false)
            end
            return
        end
        if kind=="stripSlots" then
            if strip:setSlots(a.slots,a.step) then strip:update(state.candidates or {},state.index or 0);state.dirty=true end
            return
        end
        if kind=="stop" then
            if state.exporting then state.stop=true;updateControls();status("Will stop after the current item.") end
            return
        end
        local photo=currentPhoto()
        if a.photoId and a.photoId~="" and (not photo or tostring(a.photoId)~=tostring(photo.localIdentifier)) then
            state.dirty=true;return
        end
        if kind=="navigate" then
            if a.index and state.candidates[a.index] then state.index=a.index;requestPreview(false)
            elseif a.delta then navigate(a.delta) end
        elseif kind=="thumbPage" then
            strip:update(state.candidates,state.index,a.delta);state.dirty=true
        elseif kind=="refresh" then inputs:invalidate();syncSelection(true);requestPreview(true)
        elseif kind=="edit" then applyEdit(a)
        elseif kind=="instant" and photo then
            if p.format=="di" then status("Switch to JPEG, PNG or TIFF before applying an instant combo.");return end
            if a.stock=="color" then
                p.film,p.paper,p.paperBorder="kodak_portra_400","kodak_portra_endura","warm"
            elseif a.stock=="bw" then
                p.film,p.paper,p.paperBorder="kodak_doublex","kodak_2302","white"
            else return end
            p.category,p.paperLayout,p.paperMargin,p.gate="all","instant",0.06,"none"
            state.options.scan=false
            savePhoto(false)
        elseif kind=="copy" and photo then store.clipboard=getRecipe();status("Copied settings from the current photo.")
        elseif kind=="paste" or kind=="sync" then paste(kind=="sync",a.groups)
        elseif kind=="export" then exportSelection()
        elseif kind=="preset" then preset(a)
        elseif kind=="filmPreset" then filmPreset(a)
        elseif kind=="recipeRescan" then recipeRescan()
        elseif kind=="pickReady" or kind=="pick" then
            -- Eyedropper: "pickReady" renders the original as soon as the tool is switched on, so the first
            -- click does not wait for it; "pick" returns the average colour of the original at a point.
            if not photo then return nil end
            if kind=="pickReady" then
                local ok=LrTasks.pcall(inspector.source,inspector,photo,state.width,state.height,state.inputVersion,false)
                return {ready=ok}
            end
            status("Eyedropper: reading the original…")
            return inspector:sample(photo,state.width,state.height,state.inputVersion,tonumber(a.x) or 0.5,tonumber(a.y) or 0.5)
        elseif kind=="inspect" then
            local nextView=Json.clone(state.inspection)
            nextView.enabled=a.enabled~=false
            for _,key in ipairs({"mode","zoom","divider","orient","x","y","tone","hist","scope","reference","reference2","clip","clipColour"}) do
                if a[key]~=nil then nextView[key]=a[key] end
            end
            state.inspection=nextView
            if not nextView.enabled then p.histogram=nil end
            requestPreview(false)
        end
    end

    syncSelection(false)
    requestPreview(false)
    local nextHostCheck,nextPoolCheck=0,0
    while not state.closed do
        publish()
        if not Workspace.poll(ws,function(kind,payload)
            local ok,why=LrTasks.pcall(dispatch,kind,payload)
            if not ok then status(tostring(why));error(why,0) end
            -- The eyedropper's colour reading travels back in the reply. Other actions return nothing: whatever
            -- their handlers happen to return is not meant for the window.
            if kind=="pick" and type(why)=="table" then return why end
        end) then break end
        local now=LrDate.currentTime()
        if now>=nextHostCheck then
            nextHostCheck=now+0.6
            local active=catalog:getTargetPhoto()
            local selection=active and catalog:getTargetPhotos() or {}
            if now>=nextPoolCheck or not samePhoto(active,state.anchor) or not sameSelection(selection,state.selection) then
                if syncSelection(true) then requestPreview(false) end
                nextPoolCheck=now+math.max(1.2,math.min(15,#state.candidates/1500))
            end
        end
        LrTasks.sleep(0.08)
    end
    strip.closed=true
    Render.stopSession(session)
    state.closed = true
    -- The worker owns intermediate files until its process exits.
    while state.busy or state.exporting do LrTasks.sleep(0.1) end
    local problem=Workspace.status(ws)
    store:flush()
    Settings.save(p.folder, p.format, p.edge, p.mode, Printing.settings(p))
    if problem then error(problem,0) end
end

local function show(context)
    local ws=Workspace.open()
    _G.spektrafilmWindow.toFront=function() Workspace.focus(ws) end
    context:addCleanupHandler(function() Workspace.close(ws) end)
    local ok,why=LrTasks.pcall(function()
        LrFunctionContext.callWithContext("Zilar renderer",function(renderContext)
            runEditor(renderContext,ws)
        end)
    end)
    if not ok then
        if Workspace.status(ws) then error(why,0) end
        local message="Workspace error · "..tostring(why)
        Workspace.publish(ws,{fileName="Zilar",position="",status=message,results=message,
            recipe={options={},printing={}},export={},canEdit=false,canExport=false})
        local closed=false
        while not closed and Workspace.poll(ws,function(kind) closed=kind=="close" end) do
            LrTasks.sleep(0.1)
        end
    end
end

LrTasks.startAsyncTask(function()
    -- The SDK shares this plug-in environment between menu invocations.
    local existing = _G.spektrafilmWindow
    if existing then
        if existing.toFront then existing.toFront() end
        return
    end
    _G.spektrafilmWindow = {}
    local ok, reason = LrTasks.pcall(function()
        LrFunctionContext.callWithContext("Zilar", show)
    end)
    _G.spektrafilmWindow = nil
    if not ok then LrDialogs.showBezel("Zilar · "..tostring(reason),8) end
end)
