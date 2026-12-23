-- Only the recap preference goes into KOReader's shared settings.
-- Never prefill the editor with a saved credential, even in password mode.
local UI=require("ui/uimanager")
local Input=require("ui/widget/inputdialog")
local Info=require("ui/widget/infomessage")
local key=require("go7story_key")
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
local unavailable="Для ключа DeepSeek нужно закрытое хранилище KOReader на Android."
local function remove(owner,done)
    local confirm
    confirm=require("ui/widget/confirmbox"):new{
        text="Удалить ключ DeepSeek с устройства? Для новых ответов и пересказов его придётся ввести заново.",
        ok_text="Удалить",cancel_text="Отмена",
        ok_callback=function()
            if not owner.dialogs[confirm] then return end
            if not key.save("") then return note("Не удалось удалить ключ.") end
            done()
        end,
    }
    owner:track(confirm)
end

-- Used from settings, the question draft and both source previews.
-- Return to the caller without submitting anything or borrowing Wi-Fi.
function M.editKey(owner,back)
    local state=key.status()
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
        if not key.valid(value) then return note("Проверьте формат ключа DeepSeek.") end
        if not key.save(value) then return note("Не удалось сохранить ключ в закрытой папке KOReader.") end
        finish()
        note("Ключ DeepSeek сохранён.")
    end
    local buttons={{text="Отмена",id="close",callback=finish}}
    if state~="missing" then
        buttons[#buttons+1]={text="Удалить…",callback=function() remove(owner,finish) end}
    end
    buttons[#buttons+1]={text="Сохранить",callback=save}
    dialog=Input:new{
        title=state=="missing" and "Ключ API DeepSeek" or "Новый ключ API DeepSeek",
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

function M.open(owner)
    if owner.askjob then return note("Дождитесь окончания запроса или отмените его.") end
    local dialog
    local state=key.status()
    local status={saved="Ключ сохранён",missing="Ключ не задан",invalid="Проверьте формат ключа"}
    local function refresh()
        if not owner.dialogs[dialog] then return end
        UI:close(dialog)
        M.open(owner)
    end
    local buttons={}
    if state~="unavailable" then
        buttons[#buttons+1]={{text=state=="missing" and "Добавить ключ API" or "Заменить ключ API",
            callback=function() M.editKey(owner,refresh) end}}
        if state~="missing" then
            buttons[#buttons+1]={{text="Удалить ключ…",callback=function() remove(owner,refresh) end}}
        end
        buttons[#buttons+1]={{text="Пересказ · "..selected()[2],callback=function() chooseDepth(owner,refresh) end}}
    end
    buttons[#buttons+1]={{text="Закрыть",callback=function() UI:close(dialog) end}}
    dialog=require("ui/widget/buttondialog"):new{
        title="Story Guide\n"..(status[state] and ("DeepSeek Flash · "..status[state]) or unavailable),
        title_align="center",buttons=buttons,
    }
    owner:track(dialog)
end
return M
