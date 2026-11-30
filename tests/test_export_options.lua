-- New export options must stay out of previews and out of the default command line.
package.path="Zilar.lrplugin/?.lua;"..package.path
local modules={
    LrDate={}, LrFileUtils={}, LrPathUtils={}, LrTasks={pcall=pcall},
}
function import(name)return modules[name] or {} end
local Printing=require("Printing")
local p={}
Printing.setup(p,nil)
assert(p.pngBits==8 and p.sharpen==false and p.metaMode=="none" and p.metaAuthor=="" and p.metaCopyright=="")
local photo={getRawMetadata=function()return nil end,getFormattedMetadata=function()return "" end}
local final=Printing.options(Printing.settings(p),photo,"film","paper",false,nil)
assert(final.pngBitDepth==8 and final.outputSharpen==false and final.metaMode=="none")
local preview=Printing.options(Printing.settings(p),photo,"film","paper",true,nil)
assert(preview.pngBitDepth==nil and preview.outputSharpen==nil and preview.metaMode==nil)
p.sharpen,p.metaMode,p.metaAuthor,p.pngBits=true,"all","-Fulana",16
local custom=Printing.options(Printing.settings(p),photo,"film","paper",false,nil)
assert(custom.outputSharpen==true and custom.metaMode=="all" and custom.metaAuthor=="-Fulana" and custom.pngBitDepth==16)
local saved=Printing.settings(p)
local again={}; Printing.setup(again,{printing=saved})
assert(again.sharpen==true and again.metaMode=="all" and again.metaAuthor=="-Fulana" and again.pngBits==16)
