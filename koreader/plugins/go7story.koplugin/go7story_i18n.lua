-- KOReader applies UI language changes on restart. Never translate book data.
local lang=G_reader_settings and G_reader_settings:readSetting("language")
local gettext=package.loaded.gettext
if not lang and type(gettext)=="table" then lang=gettext.current_lang end
-- Standalone tools without KOReader keep the original Russian defaults.
local english=type(lang)=="string" and not lang:lower():match("^ru")
local M={english=english,language=english and "en" or "ru"}
function M.text(ru,en) return english and en or ru end
return M
