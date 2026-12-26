-- Use real close, page, suspend and reflow handlers in fixture readers.
package.loaded["ui/widget/container/widgetcontainer"]={extend=function(_,o)return o end}
for _,id in ipairs({"dispatcher","datastorage","go7story_screen","libs/libkoreader-lfs"}) do
    package.loaded[id]={}
end
local guide=dofile("koreader/plugins/go7story.koplugin/main.lua")
return function(reader)
    return setmetatable(reader,{__index=guide})
end
