local i18n=require("go7story_i18n")
local tr=i18n.text
-- Only a model selection goes into KOReader preferences. Credentials and
-- destinations are always looked up separately using a fixed provider ID.
local M={preference="go7story_model",choices={},services={}}
local models,services={},{}
local function service(id,name,summary)
    local s={id=id,name=name,summary=summary,models={}}
    services[id]=s
    M.services[#M.services+1]=s
    return s
end
local function model(s,id,label,hint,price,effort)
    local p={id=s.id,name=s.name,model=id,label=label,effort=effort}
    i18n.bind(function()
        p.hint=tr(hint[1],hint[2])
        p.price=i18n.english and price:gsub(",",".") or price
    end)
    models[id]=p
    s.models[#s.models+1]=p
    M.choices[#M.choices+1]=p
    return p
end
-- Standard USD rates per million tokens, uncached short input / output.
-- Snapshot 2026-12-24. Flash has off-peak and peak rates.
local ds=service("deepseek","DeepSeek","Flash")
M.default=model(ds,"deepseek-flash","DeepSeek Flash",{"Короткие вопросы и пересказы","Quick questions and recaps"},"$0,15–0,30 / $0,60–1,20")
local oa=service("openai","OpenAI","Luna, Terra, Sol")
model(oa,"gpt-6-luna","GPT-6 Luna",{"Быстрые ответы по тексту","Fast answers from the text"},"$0,10 / $0,50","none")
model(oa,"gpt-6.1-terra","GPT-6.1 Terra",{"Пересказы и вопросы о героях","Recaps and character questions"},"$1 / $5","none")
model(oa,"gpt-6.2-sol","GPT-6.2 Sol",{"Сложные вопросы и мотивы героев","Complex questions and motives"},"$2 / $10","low")
local cl=service("anthropic","Claude","Haiku, Sonnet, Opus")
model(cl,"claude-haiku-5-5","Claude Haiku 5.5",{"Быстрый поиск фактов","Quick fact lookup"},"$0,10 / $0,50","low")
model(cl,"claude-sonnet-5-6","Claude Sonnet 5.6",{"Пересказы и анализ событий","Recaps and event analysis"},"$2 / $10","low")
model(cl,"claude-opus-5-6","Claude Opus 5.6",{"Подробный разбор сюжетных связей","Detailed storyline analysis"},"$4 / $20","medium")

-- Keep earlier selections active. No upgrade or change of tariff on load.
for _,size in ipairs({"mini","nano"}) do
    local id="gpt-5.4-"..size
    models[id]={id=oa.id,name=oa.name,model=id,label="GPT-5.4 "..size,
        legacy=true,effort="none"}
    i18n.bind(function() models[id].hint=tr("Ранее выбранная модель","Previously selected model") end)
end

function M.service(id) return services[id] end
-- Pending requests compare profile objects by identity. Reuse an immutable
-- profile while a dialog holds it, even when the setting is read again.
local custom=setmetatable({},{__mode="v"})
function M.custom(id,value)
    if (id~="openai" and id~="anthropic") or type(value)~="string" or #value>256 then return end
    local v=value:match("^%s*(.-)%s*$")
    local lower=v:lower()
    if #v<2 or #v>128 or not v:match("^[A-Za-z0-9][A-Za-z0-9._:%-]*$")
        or lower:match("^sk[%-_]") or lower:match("^bearer") or lower:match("^https?:")
        or lower:match("^custom:") or lower:match("^deepseek") or lower:find("..",1,true)
        or (id=="openai" and lower:match("^claude"))
        or (id=="anthropic" and (lower:match("^gpt") or lower:match("^ft:"))) then return end
    if models[v] then
        if models[v].id==id then return models[v] end
        return
    end
    local selection="custom:"..id..":"..v
    local p=custom[selection]
    if not p then
        p={id=id,name=services[id].name,model=v,label=v,custom=true,selection=selection}
        custom[selection]=p
    end
    return p
end
function M.selected()
    if not G_reader_settings then return M.default end
    local value=G_reader_settings:readSetting(M.preference)
    if value==nil then return M.default end
    if type(value)~="string" then return end
    if models[value] then return models[value] end
    local id,v=value:match("^custom:([a-z]+):(.+)$")
    if id then return M.custom(id,v) end
    -- Never fall back to another provider for an unknown stored selection.
end
function M.choose(p)
    if p and p~=M.selected() then
        G_reader_settings:saveSetting(M.preference,p.selection or p.model)
    end
end
return M
