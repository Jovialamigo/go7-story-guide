-- Two independent, bounded files under KOReader's private no_backup folder.
-- Only digests and the validated answer go on disk. Never store request bodies.
local M={}
local files={resume="go7story-resume-v1.json",question="go7story-answers-v1.json"}
local function path(kind)
    local file=require("go7story_key").path()
    local dir=file and file:match("^(.+)/[^/]+$")
    return dir and dir.."/"..files[kind]
end
local function digest(values)
    return require("ffi/sha2").sha256(require("dkjson").encode(values))
end
local function validHex(s)
    return type(s)=="string" and #s==64 and s:match("^%x+$")~=nil
end
local function valid(row,kind)
    return type(row)=="table" and validHex(row.id) and type(row.answer)=="string"
        and #row.answer<=3800 and row.answer:find("%S") and not row.answer:find("[%z\1-\8\11\12\14-\31]")
        and (kind=="resume" or validHex(row.check))
end
local function load(p)
    local f=io.open(p,"rb")
    if not f then return {} end
    local text=f:read(131073)
    f:close()
    if not text or #text>131072 then return {} end
    local ok,items,pos,err=pcall(require("dkjson").decode,text)
    if ok and not err and type(items)=="table" and #items<=16 and not text:find("%S",pos) then return items end
    return {}
end
local function find(kind,id)
    local p=path(kind)
    if not p then return end
    for _,row in ipairs(load(p)) do
        if valid(row,kind) and row.id==id then return row end
    end
end
local function save(kind,id,answer,check,previous)
    local p=path(kind)
    if not p then return false end
    local items={}
    if answer then
        local row={id=id,answer=answer,check=check}
        if not valid(row,kind) then return false end
        items[1]=row
    end
    for _,row in ipairs(load(p)) do
        if valid(row,kind) and row.id~=id and row.id~=previous and #items<16 then
            items[#items+1]={id=row.id,answer=row.answer,check=kind=="question" and row.check or nil}
        end
    end
    local json=require("dkjson")
    local bytes=json.encode(items)
    while #bytes>131072 and #items>1 do
        items[#items]=nil
        bytes=json.encode(items)
    end
    local tmp=p..".new"
    local f=io.open(tmp,"wb")
    if not f then return false end
    local wrote=f:write(bytes)
    local closed=f:close()
    if wrote and closed and os.rename(tmp,p) then return true end
    os.remove(tmp)
    return false
end

function M.recap(id)
    local row=find("resume",id)
    return row and row.answer
end
function M.storeRecap(id,answer,previous)
    return save("resume",id,answer,nil,previous)
end

-- The cheap first lookup avoids scanning an entire book when there is
-- neither an API key nor a possible cached answer. A hit still requires
-- an exact match of the newly filtered sources, including citation order.
function M.question(sha,ctx,profile,person)
    local id=digest({require("go7story_i18n").text("go7.ask.v1","go7.ask.v1.en"),sha,ctx.page,ctx.limit,ctx.strict==true,profile.id,profile.model,
        person or false,ctx.person or false,ctx.question})
    return id,find("question",id)
end
local function proof(id,sources,answer)
    local data={id,answer}
    for _,r in ipairs(sources) do data[#data+1]={r.id,r.label,r.text} end
    return digest(data)
end
function M.answer(id,row,sources)
    if row and row.id==id and row.check==proof(id,sources,row.answer) then return row.answer end
end
function M.storeAnswer(id,sources,answer)
    return save("question",id,answer,proof(id,sources,answer))
end
return M
