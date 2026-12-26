-- The provider and model ID are preferences, never credentials.
-- Never prefill the editor with a saved credential, even in password mode.
local UI=require("ui/uimanager")
local Input=require("ui/widget/inputdialog")
local Info=require("ui/widget/infomessage")
local key=require("go7story_key")
local providers=require("go7story_providers")
local M={}
local preference="go7story_recap_depth"
local modes={
    {"auto","Авто","Чем дольше перерыв, тем подробнее пересказ"},
    {"recent","Кратко","Только последняя сцена"},
    {"standard","Стандартно","Что произошло в последних эпизодах"},
    {"long","Подробно","Последние события и их предыстория"},
}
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
local unavailable="Для ключа API нужно закрытое хранилище KOReader на Android."
function M.remove(owner,done,p)
    local confirm
    confirm=require("ui/widget/confirmbox"):new{
        text="Удалить ключ "..p.name.." с устройства? Для новых ответов и пересказов его придётся ввести заново.",
        ok_text="Удалить",cancel_text="Отмена",
        ok_callback=function()
            if not owner.dialogs[confirm] then return end
            if not key.save("",p.id) then return note("Не удалось удалить ключ.") end
            done()
        end,
    }
    owner:track(confirm)
end

function M.editKey(owner,back,p)
    p=p or providers.selected()
    if not p then back();return note("Выберите модель в настройках Story Guide.") end
    local state=key.status(p.id)
    if state=="unavailable" then back();return note(unavailable) end
    local dialog
    local function finish()
        if not owner.dialogs[dialog] then return end
        UI:close(dialog)
        back()
    end
    local function save()
        if not owner.dialogs[dialog] then return end
        local value=dialog:getInputText():match("^%s*(.-)%s*$")
        if not key.valid(value,p.id) then return note("Проверьте формат ключа "..p.name..".") end
        if not key.save(value,p.id) then return note("Не удалось сохранить ключ в закрытой папке KOReader.") end
        finish()
        note("Ключ "..p.name.." сохранён.")
    end
    dialog=Input:new{
        title=(state=="missing" and "Ключ API " or "Новый ключ API ")..p.name,
        text_type="password",input="",input_hint="Вставьте ключ API",
        description="Ключ хранится в закрытой папке приложения. Другие плагины KOReader могут его прочитать.",
        buttons={{{text="Отмена",id="close",callback=finish},{text="Сохранить",callback=save}}},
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
        if not p then return note("Проверьте ID модели "..service.name..". Не вставляйте ключ или адрес сервера.") end
        UI:close(dialog)
        choose(p)
    end
    local api=service.id=="openai" and "Responses API" or "Messages API"
    dialog=Input:new{
        title="Своя модель · "..service.name,
        input=current or "",input_hint="ID модели",input_type="text",
        description="Нужна текстовая модель с поддержкой "..api..". Введите только ID, без ключа и адреса сервера.",
        buttons={{{text="Отмена",id="close",callback=cancel},
            {text="Выбрать",is_enter_default=true,callback=save}}},
    }
    owner:track(dialog)
    dialog:onShowKeyboard()
end

M.modes=modes
M.unavailable=unavailable
function M.setDepth(mode)
    if mode==M.selectedDepth() then return end
    if mode[1]=="auto" then G_reader_settings:delSetting(preference)
    else G_reader_settings:saveSetting(preference,mode[1]) end
end

function M.open(owner)
    if owner.askjob then return note("Дождитесь окончания запроса или отмените его.") end
    owner:track(require("go7story_preferences"):new{owner=owner})
end
return M
