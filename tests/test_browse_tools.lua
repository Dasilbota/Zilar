-- The WPF filmstrip requests Lightroom thumbnails only for the visible page.
package.path="Zilar.lrplugin/?.lua;"..package.path
local deleted={}
function import(name)
    if name=="LrFileUtils" then return {delete=function(p) deleted[p]=true end} end
    return {startAsyncTask=function(f) f() end,pcall=pcall}
end
local Strip=require "BrowseTools"
local photos,pending={},{}
for i=1,20 do
    photos[i]={localIdentifier=i,requestJpegThumbnail=function(_,w,h,cb)
        assert(w>=200 and h>=100);pending[i]=cb;return {}
    end}
end
local files,changed=0,0
local strip=Strip.new({}, {stage=function(_,leaf,bytes)
    files=files+1;assert(bytes=="JPEG");return leaf
end},function() changed=changed+1 end)
strip:update(photos,1)
local rows=strip:snapshot()
assert(#rows==9 and rows[1].selected and not strip.back and strip.forward)
pending[1]("JPEG")
assert(strip:snapshot()[1].path and changed==1)
strip:update(photos,1,1)
assert(strip:snapshot()[1].index==10 and strip.back and strip.forward)
pending[2]("JPEG")
assert(files==1,"an obsolete page must not publish pending assets")
strip:update(photos,20)
rows=strip:snapshot()
assert(#rows==2 and rows[2].selected and not strip.forward)
strip:update({},0)
assert(#strip:snapshot()==0 and not strip.back)
-- The window reports how many thumbnails fit: the page is laid out again around the current photo.
assert(not strip:setSlots("x") and not strip:setSlots(9) and strip.slots==9)
assert(strip:setSlots(14) and strip.slots==14)
strip:update(photos,3)
rows=strip:snapshot()
assert(#rows==14 and rows[1].index==1 and rows[3].selected and strip.forward and not strip.back)
strip:update(photos,18)
rows=strip:snapshot()
assert(#rows==6 and rows[1].index==15 and rows[4].selected and strip.back and not strip.forward)
assert(strip:setSlots(1) and strip.slots==5 and strip:setSlots(99) and strip.slots==30)
strip:setSlots(9);strip:update(photos,18);assert(strip:snapshot()[1].index==10)
-- A page loads the whole thumbnails plus one cut at the edge, and turns by the whole ones only.
strip:setSlots(9);strip:update(photos,1)
assert(strip:setSlots(10,9) and strip.slots==10 and strip.step==9 and not strip:setSlots(10,9))
strip:update(photos,1)
rows=strip:snapshot()
assert(#rows==10 and rows[10].index==10 and rows[1].selected and strip.forward)
strip:update(photos,9);assert(strip:snapshot()[1].index==1)
strip:update(photos,10);assert(strip:snapshot()[1].index==10)
strip:update(photos,1);strip:update(photos,1,1)
rows=strip:snapshot()
assert(rows[1].index==10 and #rows==10 and rows[10].index==19 and strip.back and strip.forward)
strip:update(photos,1,1)
rows=strip:snapshot()
assert(rows[1].index==19 and #rows==2 and not strip.forward)
strip:setSlots(9);strip:update(photos,1)
-- A refresh reloads the photo being edited only; the neighbours keep their thumbnails (Lightroom may answer white while it exports).
do
    local fresh=Strip.new({}, {stage=function(_,leaf) return leaf end},function() end)
    local requests={}
    local list={}
    for i=1,5 do
        list[i]={localIdentifier=100+i,requestJpegThumbnail=function(_,_,_,cb) requests[i]=(requests[i] or 0)+1;return {} end}
    end
    fresh:update(list,3)
    for i=1,5 do assert(requests[i]==1) end
    fresh.entries["102"].path="kept-102";fresh.entries["103"].path="old-103"
    fresh:update(list,3,nil,true)
    assert(requests[3]==2 and fresh.entries["103"].path==nil,"the edited photo is reloaded")
    for _,i in ipairs{1,2,4,5} do assert(requests[i]==1,"neighbour "..i.." must not be requested again") end
    assert(fresh.entries["102"].path=="kept-102" and not deleted["kept-102"])
end
strip.closed=true
pending[20]("JPEG");assert(files==1)
print("Passed visible-page thumbnail loading, late callbacks, paging, and empty selection.")
