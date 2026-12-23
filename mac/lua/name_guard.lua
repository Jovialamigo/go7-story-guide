-- Build a phrase index once per guide. The UI never receives future names.
local ru=require("ru_names")
local M={}

local function valid(n)
    return type(n)=="number" and n>=0 and n%1==0
end

-- A demonstrative in a fixed construction cannot be a personal name.
-- Only exempt this one token, never a longer match or a capitalised name.
local following={["что"]=true,["как"]=true,["кто"]=true,["где"]=true,
    ["чтобы"]=true,["чем"]=true,["когда"]=true,["почему"]=true,["же"]=true}
local function demonstrative(words,capitals,i)
    if words[i]~="том" or capitals[i] then return false end
    local prev,nextword=words[i-1],words[i+1]
    return (prev=="в" and nextword=="числе") or
        ((prev=="о" or prev=="в" or prev=="на" or prev=="при") and following[nextword])
end

-- A distinct full reference is attested by the local compiler in this
-- exact reading window. Never whitelist the same first name elsewhere.
local function reference(words,i,refs,limit)
    for _,ref in ipairs(refs or {}) do
        if type(ref)=="table" and ref.at==limit and type(ref.text)=="string" then
            local j=i
            for token in ru.key(ref.text):gmatch("%S+") do
                if words[j]~=token then j=i; break end
                j=j+1
            end
            if j>=i+2 then return true end
        end
    end
    return false
end

function M.compile(records)
    if type(records)~="table" then return nil,"invalid" end
    local root={}
    local count=0
    for i,record in pairs(records) do
        if not valid(i) or i==0 or type(record)~="table" or not valid(record.at)
            or record.at==0 then return nil,"invalid" end
        count=count+1
        local keys=ru.keys(record,record.parts==true)
        if not keys then return nil,"invalid" end
        for key in pairs(keys) do
            local node=root
            for word in key:gmatch("%S+") do
                node[word]=node[word] or {}
                node=node[word]
            end
            -- A visible namesake must not be hidden by a later one.
            node[1]=math.min(node[1] or record.at,record.at)
        end
    end
    if count~=#records or (count>0 and records[count]==nil) then return nil,"invalid" end
    return function(text,limit,refs)
        if type(text)~="string" or not valid(limit) then return false,"invalid" end
        local tokens,capitals={},{}
        for word in ru.key(text,capitals):gmatch("%S+") do tokens[#tokens+1]=word end
        for i=1,#tokens do
            local node=root
            for j=i,#tokens do
                node=node[tokens[j]]
                if not node then break end
                if node[1] and node[1]>limit then
                    if j~=i or not (demonstrative(tokens,capitals,i) or
                            reference(tokens,i,refs,limit)) then
                        return false,"future-name"
                    end
                end
            end
        end
        return true
    end
end

function M.check(text,records,limit)
    local check,err=M.compile(records)
    if not check then return false,err end
    return check(text,limit)
end
return M
