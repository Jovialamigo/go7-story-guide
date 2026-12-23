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
            return dir.."/go7story-deepseek.key"
        end
    end)
end
function M.path()
    local ok,result=pcall(location)
    if ok then return result end
end
function M.valid(value)
    return type(value)=="string" and #value>=16 and #value<=256 and value:match("^[%w_%-]+$")~=nil
end
local function read()
    local path=M.path()
    if not path then return nil,"unavailable" end
    local f,_,errno=io.open(path,"rb")
    if not f then return nil,errno==2 and "missing" or "unavailable" end
    local value,err=f:read(257)
    f:close()
    if err then return nil,"unavailable" end
    if M.valid(value) then return value,"saved" end
    return nil,"invalid"
end
function M.get()
    return (read())
end
function M.status()
    local _,state=read()
    return state
end
function M.save(value)
    local path=M.path()
    if not path then return false end
    if value=="" then return os.remove(path) end
    if not M.valid(value) then return false end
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
