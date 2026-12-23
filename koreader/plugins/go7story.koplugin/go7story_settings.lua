-- Only the model ID and recap preference go into KOReader's shared settings.
-- Never prefill the editor with a saved credential, even in password mode.
local UI=require("ui/uimanager")
local Input=require("ui/widget/inputdialog")
local Info=require("ui/widget/infomessage")
local key=require("go7story_key")
local providers=require("go7story_providers")
local M={}
local preference="go7story_recap_depth"
local modes={
    {"auto","Авто","По длительности перерыва"},
    {"recent","Кратко","Последняя сцена"},
    {"standard","Стандартно","Последние эпизоды"},
    {"long","Подробно","Больше предыстории"},
}
local function selected()
    local value=G_reader_settings:readSetting(preference)
    for _,mode in ipairs(modes) do
        if mode[1]==value then return mode end
    end
    return modes[1]
end
function M.depth(ui,page)
    local mode=selected()[1]
    if mode=="auto" then return require("go7story_break").forReader(ui,page) end
    return mode
end

local function note(message)
    UI:show(Info:new{text=message,timeout=4})
end
local unavailable="Для ключа API нужно закрытое хранилище KOReader на Android."
local function remove(owner,done,p)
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

-- Used from settings, the question draft and both source previews.
-- Return to the caller without submitting anything or borrowing Wi-Fi.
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
    local buttons={{text="Отмена",id="close",callback=finish}}
    if state~="missing" then
        buttons[#buttons+1]={text="Удалить…",callback=function() remove(owner,finish,p) end}
    end
    buttons[#buttons+1]={text="Сохранить",callback=save}
    dialog=Input:new{
        title=(state=="missing" and "Ключ API " or "Новый ключ API ")..p.name,
        text_type="password",input="",input_hint="Вставьте ключ API",
        description="Ключ хранится в закрытой папке приложения. Другие плагины KOReader могут его прочитать.",
        buttons={buttons},
    }
    owner:track(dialog)
    dialog:onShowKeyboard()
end

local function chooseDepth(owner,refresh)
    local dialog
    local buttons={}
    local current=selected()
    for _,mode in ipairs(modes) do
        local item=mode
        buttons[#buttons+1]={{text=(item==current and "✓ " or "")..item[2].." · "..item[3],
            callback=function()
                if not owner.dialogs[dialog] then return end
                if item[1]=="auto" then G_reader_settings:delSetting(preference)
                else G_reader_settings:saveSetting(preference,item[1]) end
                UI:close(dialog)
                refresh()
            end}}
    end
    buttons[#buttons+1]={{text="Назад",callback=function() UI:close(dialog) end}}
    dialog=require("ui/widget/buttondialog"):new{title="На чём я остановился?",buttons=buttons}
    owner:track(dialog)
end

local function chooseModel(owner,refresh,current)
    local dialog
    local buttons={}
    for _,item in ipairs(providers.choices) do
        local p=item
        local label=(p.id=="openai" and "OpenAI (ChatGPT) · " or "")..p.label
        buttons[#buttons+1]={{text=(p==current and "✓ " or "")..label,callback=function()
            if not owner.dialogs[dialog] then return end
            G_reader_settings:saveSetting(providers.preference,p.model)
            UI:close(dialog)
            refresh()
        end}}
    end
    buttons[#buttons+1]={{text="Назад",callback=function() UI:close(dialog) end}}
    dialog=require("ui/widget/buttondialog"):new{title="ИИ для вопросов и пересказов",buttons=buttons}
    owner:track(dialog)
end

function M.open(owner)
    if owner.askjob then return note("Дождитесь окончания запроса или отмените его.") end
    local dialog
    local p=providers.selected()
    local state=p and key.status(p.id) or "unknown"
    local status={saved="Ключ сохранён",missing="Ключ не задан",invalid="Проверьте формат ключа"}
    local function refresh()
        if not owner.dialogs[dialog] then return end
        UI:close(dialog)
        M.open(owner)
    end
    local buttons={}
    if state~="unavailable" then
        buttons[#buttons+1]={{text="Модель · "..(p and p.label or "Выбрать"),
            callback=function() chooseModel(owner,refresh,p) end}}
    end
    if p and state~="unavailable" then
        buttons[#buttons+1]={{text=state=="missing" and "Добавить ключ API" or "Заменить ключ API",
            callback=function() M.editKey(owner,refresh,p) end}}
        if state~="missing" then
            buttons[#buttons+1]={{text="Удалить ключ…",callback=function() remove(owner,refresh,p) end}}
        end
        buttons[#buttons+1]={{text="Пересказ · "..selected()[2],callback=function() chooseDepth(owner,refresh) end}}
    end
    buttons[#buttons+1]={{text="Закрыть",callback=function() UI:close(dialog) end}}
    dialog=require("ui/widget/buttondialog"):new{
        title="Story Guide\n"..(status[state] and (p.name.." · "..status[state]) or (p and unavailable or "Выберите модель ИИ")),
        title_align="center",buttons=buttons,
    }
    owner:track(dialog)
end
return M
