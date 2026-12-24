package.path="./lua/?.lua;"..package.path
local json=require("dkjson")
local g=assert(json.decode(io.read("*a")))
local names,blocked={},{}
local function collect(p)
    for _,n in ipairs(p.names) do
        n.parts=not (g.identity_check and n.whole)
        n.decline=true
        names[#names+1]=n
    end
end
for _,p in ipairs(g.entities) do
    collect(p)
    for _,other in ipairs(p.joins or {}) do collect(other) end
end
local allowed=assert(require("name_guard").compile(names))
for i,s in ipairs(g.summaries) do
    if not allowed(s.text,s.through,s.references) then blocked[#blocked+1]=g.by_index and i or s.through end
end
print(json.encode(blocked))
