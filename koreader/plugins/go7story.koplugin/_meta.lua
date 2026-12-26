-- KOReader may load metadata before adding the plugin to package.path.
local lang=G_reader_settings and G_reader_settings:readSetting("language")
local gettext=package.loaded.gettext
if not lang and type(gettext)=="table" then lang=gettext.current_lang end
local override=G_reader_settings and G_reader_settings:readSetting("go7story_language")
if override=="en" or override=="ru" then lang=override end
local function tr(ru,en) return tostring(lang):lower():match("^ru") and ru or en end
return {
    version = "1.7.0",
    fullname = tr("Story Guide · Справочник книги","Story Guide"),
    description = tr("Персонажи, мир книги, сюжетные линии и пересказ до текущей позиции в EPUB. Разметка готовится на компьютере.","Characters, places, storylines and recaps up to your reading position. Create the guide on your computer."),
}
