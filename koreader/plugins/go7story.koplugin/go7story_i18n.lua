-- Only Story Guide follows this override. KOReader and stored book text stay intact.
local M={setting="go7story_language"}
local function valid(lang) return lang=="en" or lang=="ru" end
local reader=G_reader_settings and G_reader_settings:readSetting("language")
local gettext=package.loaded.gettext
if not reader and type(gettext)=="table" then reader=gettext.current_lang end
-- Standalone tools without KOReader keep the original Russian defaults.
M.reader=type(reader)=="string" and not reader:lower():match("^ru") and "en" or "ru"
local saved=G_reader_settings and G_reader_settings:readSetting(M.setting)
M.choice=valid(saved) and saved or "auto"
M.language=valid(saved) and saved or M.reader
M.english=M.language=="en"

function M.text(ru,en) return M.english and en or ru end

-- Rebuild module-level strings, never retain a live document or widget here.
local bindings={}
function M.bind(update)
    bindings[#bindings+1]=update
    update()
end

function M.choose(choice)
    if not G_reader_settings or choice==M.choice or (choice~="auto" and not valid(choice)) then return false end
    if choice=="auto" then G_reader_settings:delSetting(M.setting)
    else G_reader_settings:saveSetting(M.setting,choice) end
    M.choice=choice
    local language=choice=="auto" and M.reader or choice
    if language==M.language then return false end
    M.language,M.english=language,language=="en"
    for _,update in ipairs(bindings) do update() end
    return true
end
return M
