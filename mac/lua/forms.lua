-- Share exactly the same morphology between compilation and lookup.
local ru=require("ru_names")
local json=require("dkjson")
local result={}
for _,name in ipairs(assert(json.decode(io.read("*a")))) do
    result[name]=assert(ru.keys({text=name},false))
end
print(json.encode(result))
