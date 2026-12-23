local LrFileUtils = import "LrFileUtils"
local LrTasks = import "LrTasks"
local Strip = {}
Strip.__index = Strip
-- Thumbnails per page: 9 until the window reports how many fit (see Strip:setSlots).
local defaultSlots, minSlots, maxSlots = 9, 5, 30

function Strip.new(workspace, transport, changed)
    return setmetatable({workspace=workspace,transport=transport,changed=changed,first=1,slots=defaultSlots,step=defaultSlots,
        entries={},items={},sequence=0},Strip)
end

function Strip:load(photo, id)
    self.sequence=self.sequence+1
    local entry={sequence=self.sequence}
    self.entries[id]=entry
    LrTasks.startAsyncTask(function()
        if self.closed or self.entries[id]~=entry then return end
        local ok,request=LrTasks.pcall(function()
            return photo:requestJpegThumbnail(224,150,function(bytes)
                if self.closed or self.entries[id]~=entry or not bytes then return end
                LrTasks.startAsyncTask(function()
                    if self.closed or self.entries[id]~=entry then return end
                    local saved,path=LrTasks.pcall(self.transport.stage,self.workspace,
                        "thumb-"..entry.sequence..".jpg",bytes)
                    if saved and not self.closed and self.entries[id]==entry and not entry.own then
                        entry.path=path
                        self.changed()
                    end
                end)
            end)
        end)
        if ok then entry.request=request end
    end)
    return entry
end

-- Put a thumbnail the window made itself (JPEG bytes) in place of the one Lightroom hands out.
function Strip:setImage(id, bytes)
    local entry=self.entries[id]
    if self.closed or not entry or not bytes or #bytes==0 then return end
    local saved,path=LrTasks.pcall(self.transport.stage,self.workspace,"strip-"..id..".jpg",bytes)
    if not saved or not path or self.closed or self.entries[id]~=entry then return end
    if entry.path then LrFileUtils.delete(entry.path) end
    entry.path,entry.own=path,true
    self.changed()
end

-- The window says how many thumbnails it loads (count: the whole ones plus one cut at the edge) and how many are whole (step: the
-- page turns by that many, so the cut one starts the next page). The next update lays the page out again around the current photo.
function Strip:setSlots(count, step)
    count=tonumber(count)
    if not count then return false end
    count=math.max(minSlots,math.min(maxSlots,math.floor(count)))
    step=tonumber(step) and math.max(1,math.min(count,math.floor(tonumber(step)))) or count
    if count==self.slots and step==self.step then return false end
    self.slots,self.step,self.relayout=count,step,true
    return true
end

function Strip:update(candidates,index,pageDelta,refresh)
    local count=#candidates
    local slots,step=self.slots,self.step
    if pageDelta then self.first=self.first+pageDelta*step
    elseif self.index~=index or refresh or self.relayout or self.pool~=candidates then
        self.first=math.floor(math.max(0,index-1)/step)*step+1
    end
    self.index,self.pool,self.relayout=index,candidates,nil
    self.first=math.max(1,math.min(self.first,math.floor(math.max(0,count-1)/step)*step+1))
    self.back,self.forward=self.first>1,self.first+step<=count
    local visible,items={},{}
    for i=self.first,math.min(count,self.first+slots-1) do
        local photo=candidates[i]
        local id=tostring(photo.localIdentifier)
        local entry=self.entries[id]
        -- A thumbnail made by the window itself (see Strip:setImage) is kept on refresh; it is remade with the new preview.
        local own=entry and entry.own
        -- Only the photo being edited is reloaded on a refresh. The others keep the thumbnail they already have: asking Lightroom
        -- again while it is busy exporting the new photo can come back white or never come back, and the old file is gone by then.
        local reload=refresh and i==index and not own
        if reload and entry and entry.path then LrFileUtils.delete(entry.path) end
        if reload or not entry then entry=self:load(photo,id) end
        visible[id]=true
        items[#items+1]={id=id,index=i,label=tostring(i),selected=i==index}
    end
    for id,entry in pairs(self.entries) do
        if not visible[id] then
            self.entries[id]=nil
            if entry.path then LrFileUtils.delete(entry.path) end
        end
    end
    self.items=items
end

function Strip:snapshot()
    for _,row in ipairs(self.items) do row.path=self.entries[row.id].path end
    return self.items
end

return Strip
