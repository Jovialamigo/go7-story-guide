-- Android app-private storage, excluded from Android auto-backup. Never
-- fall back to KOReader's shared settings directory or to the plugin tree.
local M={}
local function location()
    local android=require("android")
    local a=android.app.activity
    return android.jni:context(a.vm,function(j)
        local e=j.env
        local f=j:callObjectMethod(a.clazz,"getNoBackupFilesDir","()Ljava/io/File;")
        if f==nil then return end
        local s=j:callObjectMethod(f,"getAbsolutePath","()Ljava/lang/String;")
        if s==nil then return end
        local ptr=e[0].GetStringUTFChars(e,s,nil)
        if ptr==nil then return end
        local dir=require("ffi").string(ptr)
        e[0].ReleaseStringUTFChars(e,s,ptr)
        if dir:match("^/data/user/%d+/[%w_.]+/no_backup$") or dir:match("^/data/data/[%w_.]+/no_backup$") then
            return dir
        end
    end)
end
function M.directory()
    local ok,result=pcall(location)
    if ok then return result end
end
local files={deepseek="go7story-deepseek.key",openai="go7story-openai.key",anthropic="go7story-anthropic.key"}
function M.path(id)
    local file=files[id==nil and "deepseek" or id]
    local dir=file and M.directory()
    if dir then return dir.."/"..file end
end
function M.valid(value,id)
    if type(value)~="string" then return false end
    if value:match("^sk%-ant%-") and id~="anthropic" then return false end
    if value:match("^sk%-proj%-") and id~="openai" then return false end
    return #value>=16 and #value<=512 and value:match("^[%w_.%-]+$")~=nil
end
local function read(id)
    local path=M.path(id)
    if not path then return nil,"unavailable" end
    local f,_,errno=io.open(path,"rb")
    if not f then return nil,errno==2 and "missing" or "unavailable" end
    local value,err=f:read(513)
    f:close()
    if err then return nil,"unavailable" end
    if M.valid(value,id) then return value,"saved" end
    return nil,"invalid"
end
function M.get(id)
    return (read(id))
end
function M.status(id)
    local _,state=read(id)
    return state
end
function M.save(value,id)
    local path=M.path(id)
    if not path then return false end
    if value=="" then return os.remove(path) end
    if not M.valid(value,id) then return false end
    local tmp=path..".new"
    local f=io.open(tmp,"wb")
    if not f then return false end
    local wrote=f:write(value)
    local closed=f:close()
    if wrote and closed and os.rename(tmp,path) then return true end
    os.remove(tmp)
    return false
end
return M
