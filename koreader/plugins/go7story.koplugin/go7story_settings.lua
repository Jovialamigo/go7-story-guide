local tr=require("go7story_i18n").text
-- The provider and model ID are preferences, never credentials.
-- Never prefill the editor with a saved credential, even in password mode.
local UI=require("ui/uimanager")
local Input=require("ui/widget/inputdialog")
local Info=require("ui/widget/infomessage")
local key=require("go7story_key")
local providers=require("go7story_providers")
local M={}
local preference="go7story_recap_depth"
local modes
require("go7story_i18n").bind(function()
    M.unavailable=tr("Для ключа API нужно закрытое хранилище KOReader на Android.","API keys require private storage in KOReader for Android.")
    modes={
        {"auto",tr("Авто","Auto"),tr("Чем дольше перерыв, тем подробнее пересказ","Longer breaks get more detailed recaps")},
        {"recent",tr("Кратко","Brief"),tr("Только последняя сцена","Only the last scene")},
        {"standard",tr("Стандартно","Standard"),tr("Что произошло в последних эпизодах","Events in recent episodes")},
        {"long",tr("Подробно","Detailed"),tr("Последние события и их предыстория","Recent events and their background")},
    }
    M.modes=modes
end)
function M.selectedDepth()
    local value=G_reader_settings and G_reader_settings:readSetting(preference)
    for _,mode in ipairs(modes) do
        if mode[1]==value then return mode end
    end
    return modes[1]
end
function M.depth(ui,page)
    local mode=M.selectedDepth()[1]
    if mode=="auto" then return require("go7story_break").forReader(ui,page) end
    return mode
end

local function note(message)
    UI:show(Info:new{text=message,timeout=4})
end
function M.remove(owner,done,p)
    local confirm
    confirm=require("ui/widget/confirmbox"):new{
        text=tr("Удалить ключ ","Delete the ")..p.name..tr(" с устройства? Для новых ответов и пересказов его придётся ввести заново."," key from this device? You will need to enter it again for new answers and recaps."),
        ok_text=tr("Удалить","Delete"),cancel_text=tr("Отмена","Cancel"),
        ok_callback=function()
            if not owner.dialogs[confirm] then return end
            if not key.save("",p.id) then return note(tr("Не удалось удалить ключ.","Could not delete the key.")) end
            done()
        end,
    }
    owner:track(confirm)
end

function M.editKey(owner,back,p)
    p=p or providers.selected()
    if not p then back();return note(tr("Выберите модель в настройках Story Guide.","Choose a model in Story Guide settings.")) end
    local state=key.status(p.id)
    if state=="unavailable" then back();return note(M.unavailable) end
    local dialog
    local function finish()
        if not owner.dialogs[dialog] then return end
        UI:close(dialog)
        back()
    end
    local function save()
        if not owner.dialogs[dialog] then return end
        local value=dialog:getInputText():match("^%s*(.-)%s*$")
        if not key.valid(value,p.id) then return note(tr("Проверьте формат ключа ","Check the key format for ")..p.name..".") end
        if not key.save(value,p.id) then return note(tr("Не удалось сохранить ключ в закрытой папке KOReader.","Could not save the key in private storage.")) end
        finish()
        note(tr("Ключ ","Your ")..p.name..tr(" сохранён."," key was saved."))
    end
    dialog=Input:new{
        title=(state=="missing" and tr("Ключ API ","API key for ") or tr("Новый ключ API ","New API key for "))..p.name,
        text_type="password",input="",input_hint=tr("Вставьте ключ API","Paste API key"),
        description=tr("Ключ хранится в закрытой папке приложения. Другие плагины KOReader могут его прочитать.","Stored in the app’s private folder. Other KOReader plugins can read this key."),
        buttons={{{text=tr("Отмена","Cancel"),id="close",callback=finish},{text=tr("Сохранить","Save"),callback=save}}},
    }
    owner:track(dialog)
    dialog:onShowKeyboard()
end


function M.editModel(owner,service,current,choose)
    local dialog
    local function cancel()
        if owner.dialogs[dialog] then UI:close(dialog) end
    end
    local function save()
        if not owner.dialogs[dialog] then return end
        local p=providers.custom(service.id,dialog:getInputText())
        if not p then return note(tr("Проверьте ID модели ","Check the model ID for ")..service.name..tr(". Не вставляйте ключ или адрес сервера.",". Do not enter a key or server address.")) end
        UI:close(dialog)
        choose(p)
    end
    local api=service.id=="openai" and "Responses API" or "Messages API"
    dialog=Input:new{
        title=tr("Своя модель · ","Custom model · ")..service.name,
        input=current or "",input_hint=tr("ID модели","Model ID"),input_type="text",
        description=tr("Нужна текстовая модель с поддержкой ","Choose a text model that supports ")..api..tr(". Введите только ID, без ключа и адреса сервера.",". Enter only the model ID, without a key or server address."),
        buttons={{{text=tr("Отмена","Cancel"),id="close",callback=cancel},
            {text=tr("Выбрать","Choose"),is_enter_default=true,callback=save}}},
    }
    owner:track(dialog)
    dialog:onShowKeyboard()
end

function M.setDepth(mode)
    if mode==M.selectedDepth() then return end
    if mode[1]=="auto" then G_reader_settings:delSetting(preference)
    else G_reader_settings:saveSetting(preference,mode[1]) end
end

function M.open(owner)
    if owner.askjob then return note(tr("Дождитесь окончания запроса или отмените его.","Wait for the request to finish or cancel it.")) end
    owner:track(require("go7story_preferences"):new{owner=owner})
end
return M
