-- Use the same Russian projection and spoiler filters as the offline reader.
package.path="./lua/?.lua;"..package.path
local json=require("dkjson")
local ru=require("ru_guide")
local guide=assert(json.decode(io.read("*a")))
guide.spot_pos={}
for i=1,#guide.spots do guide.spot_pos[i]=i end
local batches={}
for i=1,#guide.spots do
    local queue={}
    ru.prepare(guide,i,queue)
    if #queue>0 then batches[#batches+1]={through=i,cards=queue} end
end
print(json.encode(batches))
