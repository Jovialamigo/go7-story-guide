-- Only a coarse narrative depth leaves this module. Read KOReader's own
-- book id, never dates from history.lua (opening a book updates them).
local M={}
function M.depth(now,last)
    if not last or last<=0 or last>now then return "standard" end
    local days=(now-last)/86400
    if days<2 then return "recent" end
    return days<14 and "standard" or "long"
end

local function previous(ui,page,now)
    local stat=ui.statistics
    if not stat or stat.document~=ui.document or not stat:isEnabledAndNotFrozen()
        or not stat.id_curr_book then return end
    local md5=ui.doc_settings:readSetting("partial_md5_checksum")
    if type(md5)~="string" or #md5~=32 then return end
    -- Ignore reopening the current page and brief flips. The in-memory
    -- tuples are not necessarily flushed when the user requests a recap.
    local latest=0
    for n,visits in pairs(stat.page_stat or {}) do
        if n~=page and n>0 then
            for _,v in ipairs(visits) do
                local finish=v[1]+v[2]
                if v[2]>=10 and finish<=now and finish>latest then latest=finish end
            end
        end
    end
    if M.depth(now,latest)=="recent" then return latest end
    local path=require("datastorage"):getSettingsDir().."/statistics.sqlite3"
    local db=require("lua-ljsqlite3/init").open(path,"ro")
    local ok,last=pcall(function()
        local stmt=db:prepare([[
            SELECT max(s.start_time+s.duration)
            FROM page_stat_data s JOIN book b ON b.id=s.id_book
            WHERE b.id=? AND b.md5=? AND s.page>0 AND s.page<>?
              AND s.duration>=10 AND s.start_time>0 AND s.start_time+s.duration<=?
        ]])
        local row=stmt:bind(stat.id_curr_book,md5,page,now):step()
        return row and tonumber(row[1])
    end)
    db:close()
    if not ok and latest==0 then return end
    return math.max(latest,ok and last or 0)
end

function M.forReader(ui,page,now)
    now=now or os.time()
    local ok,last=pcall(previous,ui,page,now)
    return M.depth(now,ok and last or nil)
end
return M
