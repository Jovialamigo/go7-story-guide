-- GO7 Cover Sync 1.3. Only operation names cross the Android boundary.
-- The helper arbitrates temporary ownership and arms its own 60 s alarm.
local M={}
local function provider(android,op)
    local activity=android.app.activity
    return android.jni:context(activity.vm,function(j)
        local e=j.env
        local function stringArg(s) return e[0].NewStringUTF(e,s) end
        local function checked(obj)
            if e[0].ExceptionCheck(e)~=0 or obj==nil then error("provider unavailable") end
            return obj
        end
        local ok,result=pcall(function()
            local resolver=checked(j:callObjectMethod(activity.clazz,
                "getContentResolver","()Landroid/content/ContentResolver;"))
            local bundle=checked(j:callObjectMethod(resolver,"call",
                "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Landroid/os/Bundle;)Landroid/os/Bundle;",
                stringArg("local.go7.sleepwifi"),stringArg(op),nil,nil))
            return j:callBooleanMethod(bundle,"getBoolean","(Ljava/lang/String;)Z",stringArg("ok"))
        end)
        if e[0].ExceptionCheck(e)~=0 then e[0].ExceptionClear(e);return nil end
        if ok then return result==true end
    end)
end

function M.call(op)
    local available,android=pcall(require,"android")
    if available then
        local ok,value=pcall(provider,android,op)
        if ok then return value end
    end
end
function M.connected()
    local ok,android=pcall(require,"android")
    if not ok then return false end
    local success,up,kind=pcall(android.getNetworkInfo)
    return success and tonumber(up)==1 and tonumber(kind)==1
end
function M.now()
    local time=require("ui/time")
    return time.to_s(time.boottime_or_monotonic())
end

-- Don't join a connection borrowed by a progress transfer. The existing
-- provider has a single loan, not a reference counter or per-client IDs.
function M.start(t)
    local temporary=M.call("temporary")
    if temporary then return "in_use" end
    if M.connected() then return "online" end
    if temporary==nil or not M.call("demand") then return "manual" end
    if M.call("changing") then return "changing" end
    if M.call("ready") then return "waiting" end
    if not M.call("borrow") then return "denied" end
    t.borrowed=M.call("temporary")~=false
    return "waiting"
end

function M.check(t)
    if t.borrowed then
        if not M.call("temporary") or not M.call("demand") then return "lost" end
    elseif M.call("temporary") then return "in_use" end
    if M.connected() and M.call("ready") then return "online" end
    return "waiting"
end

function M.finish(t)
    if not t.borrowed then return true end
    t.borrowed=nil
    -- Never finish a newer loan after our own deadline elapsed while asleep.
    if M.now()-t.started>=60 or M.call("temporary")==false then return true end
    return M.call("finish")==true
end
return M
