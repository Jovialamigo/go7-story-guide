local tr=require("go7story_i18n").text
local UI=require("ui/uimanager")
local Input=require("ui/widget/inputdialog")
local Info=require("ui/widget/infomessage")
local Viewer=require("ui/widget/textviewer")
local core=require("go7story_core")
local context=require("go7story_context")
local api=require("go7story_api")
local cache=require("go7story_cache")
local providers=require("go7story_providers")
local key=require("go7story_key")
local settings=require("go7story_settings")
local wifi=require("go7story_wifi")
local M={}
local function note(text)
    UI:show(Info:new{text=text,timeout=4})
end
local function current(t)
    if t.ctx and t.ctx.strict~=nil and t.ctx.strict~=require("go7story_spoilers").enabled() then return false end
    if t.profile and t.profile~=providers.selected() then return false end
    local ui=t.owner.ui
    if not ui or t.doc~=ui.document or not ui.rolling then return false end
    local ok,x,p=pcall(core.position,t.doc,ui.rolling)
    if not ok or x~=t.xp or p~=t.page or t.owner.epoch~=t.epoch then return false end
    if t.guide and not t.resume then
        local checked,valid=pcall(function()
            return t.owner:read()==t.guide and core.pageStart(t.doc,x,p)==t.ctx.limit
        end)
        return checked and valid
    end
    if t.resume then
        local checked,valid=pcall(t.resume.valid,t)
        return checked and valid
    end
    return true
end
local function closeBusy(t)
    if t.owner.askjob==t then t.owner.askjob=nil end
    if t.stop then pcall(t.stop);t.stop=nil end
    t.waiting=nil
    local ok,released=pcall(wifi.finish,t)
    if t.busy then UI:close(t.busy);t.busy=nil end
    if not ok or not released then note(tr("Проверьте отключение Wi-Fi в GO7 Cover Sync.","Check Wi-Fi in GO7 Cover Sync.")) end
end
function M.cancel(owner)
    owner.positionRequest=nil
    owner.questionMemo=nil
    owner.epoch=(owner.epoch or 0)+1
    local t=owner.askjob
    if t then closeBusy(t) end
end
local function busy(t,text)
    local Dialog=require("ui/widget/buttondialog")
    t.owner.askjob=t
    local function cancel()
        if t.owner.askjob==t then M.cancel(t.owner) end
    end
    t.busy=Dialog:new{title=text,title_align="center",dismissable=false,
        buttons={{{text=tr("Отмена","Cancel"),callback=cancel}}}}
    UI:show(t.busy)
end

local selectModel,errors
require("go7story_i18n").bind(function()
    selectModel=tr("Выберите модель в настройках Story Guide.","Choose a model in Story Guide settings.")
    errors={
        expired=tr("Время ожидания ответа истекло.","The request timed out."),
        http401=tr("Проверьте ключ API.","Check your API key."),http402=tr("Недостаточно средств на балансе API.","Insufficient API credit."),
        http429=tr("Достигнут лимит запросов.","Request limit reached."),invalid=tr("Не удалось проверить ответ и его источники.","Could not verify the answer and its sources."),
        unknown=tr("Сведений для пересказа недостаточно.","There is not enough information for a recap."),
        network=tr("Не удалось установить защищённое соединение.","Could not establish a secure connection."),
        truncated=tr("Достигнут лимит ответа. Попробуйте более короткий вопрос или другую модель.","Response limit reached. Try a shorter question or a different model."),
        http400=tr("Проверьте ID модели и поддержку формата запроса.","Check the model ID and support for the requested response format."),
        http403=tr("Проверьте доступ к выбранной модели.","Check your access to this model."),http404=tr("Модель недоступна для этого ключа.","This key cannot access the model."),
        proxy=tr("Для запроса нужно прямое подключение без прокси.","This request requires a direct connection without a proxy."),
    }
end)
local wifiErrors
require("go7story_i18n").bind(function()
    wifiErrors={
        in_use=tr("Wi-Fi временно занят. Повторите через несколько секунд.","Wi-Fi is busy. Try again in a few seconds."),
        manual=tr("Включите Wi-Fi или разрешите «Wi-Fi по требованию» в GO7 Cover Sync.","Turn on Wi-Fi or enable on-demand Wi-Fi in GO7 Cover Sync."),
        changing=tr("Wi-Fi переключается. Повторите отправку через несколько секунд.","Wi-Fi is switching. Try again in a few seconds."),
        denied=tr("Cover Sync не смог включить Wi-Fi. Проверьте его настройки.","Cover Sync could not enable Wi-Fi. Check its settings."),
        lost=tr("Временное подключение завершено. Запрос отменён.","The temporary connection ended. Request cancelled."),
        timeout=tr("Не удалось подключиться к Wi-Fi за 15 секунд.","Could not connect to Wi-Fi within 15 seconds."),
        failed=tr("Не удалось запустить запрос.","Could not start the request."),
    }
end)

local function fail(t,reason)
    if t.owner.askjob~=t then return end
    closeBusy(t)
    if current(t) then
        if not t.resume then M.open(t.owner,t.person,t.ctx.question) end
        note(wifiErrors[reason] or (t.profile.name.." · "..(errors[reason] or tr("Не удалось получить ответ. Проверьте доступ к модели.","No response. Check your access to the model."))))
    end
end

-- Poll a bounded worker. No JNI, document access or UI in the child.
local function launch(t,token,body)
    local util=require("ffi/util")
    local pid,fd=util.runInSubProcess(function(_,out)
        local ok,response=pcall(api.request,token,body,t.sources,t.ctx.resume,t.profile)
        util.writeToFD(out,ok and response or "network",true)
    end,true)
    if not pid then return fail(t,"failed") end
    local function collect()
        if not fd or not util.isSubProcessDone(pid) then return end
        local f=fd
        fd=nil
        return util.readAllFromFD(f) or ""
    end
    t.stop=function()
        if not fd or collect() then return end
        util.terminateSubProcess(pid)
        local function reap()
            if fd and not collect() then UI:scheduleIn(.2,reap) end
        end
        UI:scheduleIn(.2,reap)
    end
    local deadline=math.min(t.started+55,wifi.now()+40)
    local function poll()
        if t.owner.askjob~=t then return end
        if not current(t) then return M.cancel(t.owner) end
        local response=collect()
        if not response then
            if wifi.now()>=deadline then return fail(t,"expired") end
            return UI:scheduleIn(.2,poll)
        end
        t.stop=nil
        if response:sub(1,3)~="ok " then return fail(t,response) end
        closeBusy(t)
        if t.resume then return M.showResume(t,response:sub(4),true) end
        if t.ctx.blocked and t.ctx.blocked(response:sub(4)) then return note(tr("Ответ пока скрыт.","This answer is still hidden.")) end
        local answer=response:sub(4)
        if t.id then
            local ok,saved=pcall(cache.storeAnswer,t.id,t.sources,answer)
            if not ok or not saved then note(tr("Не удалось сохранить ответ на устройстве.","Could not save the answer on this device.")) end
        end
        M.showAnswer(t,answer)
    end
    UI:scheduleIn(.2,poll)
end

local function missingKey(t)
    if not t.resume then M.open(t.owner,t.person,t.ctx.question) end
    note(tr("Проверьте ключ ","Check your ")..t.profile.name..tr(" в разделе «Настройки → Story Guide → Ключ API»."," key in Settings → Story Guide → API key."))
end

-- Only explicit AI actions enter this path. A failure never retries a request.
function M.send(t)
    if t.sent or t.owner.askjob then return end
    if t.resume and not t.ctx.first then return note(tr("Пока нет прочитанных отрывков для уточнения.","No earlier passages are available for a more detailed recap.")) end
    if not t.profile then return note(selectModel) end
    if t.profile~=providers.selected() then return note(tr("Модель изменилась. Откройте запрос заново.","The model changed. Start the request again.")) end
    if not current(t) then return note(tr("Позиция изменилась. Откройте запрос заново.","Your reading position changed. Try again.")) end
    local token=key.get(t.profile.id)
    if not token then return missingKey(t) end
    local body=api.payload(t.ctx,t.sources,t.profile)
    if #body>api.maxBytes then return note(tr("Слишком много текста для запроса.","Too much text for this request.")) end
    t.sent=true
    t.started=wifi.now()
    busy(t,t.resume and tr("Готовлю пересказ…","Preparing recap…") or tr("Подключаюсь к Wi-Fi…","Connecting to Wi-Fi…"))
    local function check()
        if t.owner.askjob~=t then return end
        if not current(t) then return M.cancel(t.owner) end
        if wifi.now()-t.started>=15 then return fail(t,"timeout") end
        local state
        if not t.waiting then
            t.waiting=true
            state=wifi.start(t)
        else state=wifi.check(t) end
        if state=="waiting" then
            return UI:scheduleIn(.25,function()
                if not pcall(check) then fail(t,"failed") end
            end)
        end
        if state~="online" then return fail(t,state) end
        if not t.resume then
            UI:close(t.busy)
            t.busy=nil
            busy(t,tr("Готовлю ответ…","Preparing answer…"))
        end
        launch(t,token,body)
    end
    if not pcall(check) then fail(t,"failed") end
end

-- Keep only the most recent selection, in RAM. The lookup ID includes the
-- page boundary, edition, focus, question, profile and spoiler mode. Always
-- verify the disk answer against the exact sources, even on a warm hit.
local function cachedAnswer(t,candidate)
    local ok,answer=pcall(cache.answer,t.id,candidate,t.sources)
    if ok and answer and current(t) and not (t.ctx.blocked and t.ctx.blocked(answer)) then
        M.showAnswer(t,answer)
        return true
    end
end

local function prepareAt(owner,person,question,xp,page,limit,profile)
    if profile~=providers.selected() then return note(tr("Модель изменилась. Откройте вопрос заново.","The model changed. Reopen the question.")) end
    local doc=owner.ui.document
    local g=owner:read()
    local memo=owner.questionMemo
    owner.questionMemo=nil
    local view=limit and g and core.visible(g,doc,limit,false)
    if view and view.blocked and view.blocked(question) then
        return note(tr("В прочитанной части пока мало сведений.","There is not enough information yet."))
    end
    local ctx=view and context.start(view,person and person.id,question,page)
    if not ctx then return note(tr("Не удалось проверить текущую позицию и справочник.","Could not verify the guide and reading position.")) end
    -- Old files lack a trustworthy lower bound. Omit their first scene.
    ctx.first=g.start or g.steps[1].xp
    ctx.stop=g.stop
    ctx.limit=limit
    if ctx.first=="@end" then ctx.next=0 end
    local t={profile=profile,owner=owner,epoch=owner.epoch,doc=doc,xp=xp,page=page,person=person,ctx=ctx,guide=g}
    local sha=owner.cache and owner.cache.sha
    local candidate
    if sha then
        local ok,id,row=pcall(cache.question,sha,ctx,profile,person and person.id)
        if ok then t.id,candidate=id,row end
    end
    if candidate and memo and memo.id==t.id and memo.doc==doc and memo.guide==g
        and memo.stamp==owner.cache.stamp and memo.epoch==owner.epoch then
        t.sources=memo.sources
        if cachedAnswer(t,candidate) then
            if owner.epoch==t.epoch then owner.questionMemo=memo end
            return
        end
    end
    if not candidate and key.status(profile.id)~="saved" then return missingKey(t) end
    busy(t,tr("Ищу факты и фрагменты до стр. ","Finding facts and passages before page ")..page.."…")
    local function nextBatch()
        if owner.askjob~=t then return end
        if not current(t) then return M.cancel(owner) end
        if not t.triedIndex then
            t.triedIndex=true
            local ok,found=pcall(context.indexed,ctx,g,view,doc,person and person.id)
            if not ok then
                closeBusy(t)
                return note(tr("Не удалось проверить границы текста. Запрос отменён.","Could not verify the reading boundary. Request cancelled."))
            end
            if found then ctx.next=0 end
        end
        local ok,complete=pcall(context.batch,ctx,doc,xp,25)
        if ok and complete==false then return UI:scheduleIn(.01,nextBatch) end
        closeBusy(t)
        if not ok or not complete then return note(tr("Не удалось проверить границы текста. Запрос отменён.","Could not verify the reading boundary. Request cancelled.")) end
        t.sources=context.sources(ctx)
        if #t.sources==0 then return note(tr("Пока нет подходящих фактов и фрагментов.","No relevant facts or passages yet.")) end
        if t.id and current(t) then
            owner.questionMemo={id=t.id,doc=doc,guide=g,stamp=owner.cache.stamp,epoch=t.epoch,sources=t.sources}
        end
        if candidate and cachedAnswer(t,candidate) then return end
        M.send(t)
    end
    UI:scheduleIn(.05,nextBatch)
end

function M.prepare(owner,person,question,profile)
    if owner.askjob then return end
    profile=profile or providers.selected()
    if not profile then return note(selectModel) end
    require("go7story_position").run(owner,true,function(xp,page,limit)
        prepareAt(owner,person,question,xp,page,limit,profile)
    end,note)
end

function M.open(owner,person,draft)
    if owner.askjob then return end
    local profile=providers.selected()
    if not profile then return note(selectModel) end
    local dialog
    local function prepare()
        if owner.askjob or not owner.dialogs[dialog] then return end
        if providers.selected()~=profile then return note(tr("Модель изменилась. Откройте вопрос заново.","The model changed. Reopen the question.")) end
        local q=dialog:getInputText():match("^%s*(.-)%s*$")
        if #q==0 or #q>1600 then return note(tr("Введите короткий вопрос о книге.","Enter a short question about the book.")) end
        UI:close(dialog)
        if not pcall(M.prepare,owner,person,q,profile) then M.cancel(owner);note(tr("Не удалось собрать материалы.","Could not gather sources.")) end
    end
    dialog=Input:new{title=person and (tr("Вопрос · ","Ask about ")..person.name) or tr("Задать вопрос ИИ о книге","Ask AI about the book"),
        input=draft or "",input_hint=person and tr("Что мы о нём знаем?","What do we know about this character?") or tr("Что вы хотите узнать?","What would you like to know?"),
        description=profile.label..tr(" · Сохранённый ответ откроется бесплатно. Новый запрос оплачивается по тарифу API."," · Saved answers are free. New requests incur API charges."),
        buttons={{
            {text=tr("Отмена","Cancel"),callback=function() UI:close(dialog) end},
            {text=tr("Отправить","Send"),is_enter_default=true,callback=prepare},
        }}}
    owner:track(dialog)
    dialog:onShowKeyboard()
end
-- Switching between the answer and its sources stays offline.
local function resultDialog(t,title,text,buttons)
    local dialog
    local actions={}
    for i,b in ipairs(buttons) do
        local action=b[2]
        actions[i]={text=b[1],callback=function()
            if t.resultDialog~=dialog or (t.owner.dialogs and not t.owner.dialogs[dialog]) then return end
            t.resultDialog=nil
            UI:close(dialog)
            if action and current(t) and not t.owner.askjob then action() end
        end}
    end
    dialog=Viewer:new{title=title,text=text,show_menu=false,buttons_table={actions}}
    t.resultDialog=dialog
    t.owner:track(dialog)
end
local function sourceText(t)
    local lines={}
    for i,r in ipairs(t.sources) do
        local prefix=t.resume and "" or ((r.id or i)..". ")
        lines[#lines+1]=prefix..r.label.."\n"..r.text
    end
    return table.concat(lines,"\n\n")
end
local function review(t,back)
    resultDialog(t,tr("Источники · до стр. ","Sources · before page ")..t.page,sourceText(t),{{tr("Назад","Back"),back}})
end
function M.showAnswer(t,answer)
    local function show() M.showAnswer(t,answer) end
    resultDialog(t,t.profile.label..tr(" · до стр. "," · before page ")..t.page,t.ctx.question.."\n\n"..answer,{
        {tr("Источники","Sources"),function() review(t,show) end},
        {tr("К чтению","Back to book"),function() t.owner:dismiss() end},
    })
end
local function decode(t,answer)
    if type(answer)~="string" or #answer>3800 then return end
    local ok,body=pcall(require("dkjson").decode,answer)
    if ok then
        local result=t.resume.decode(body,t.sources)
        local blocked=t.ctx.blocked
        if result and blocked and (blocked(result.short) or blocked(result.detail)) then return end
        return result
    end
end
function M.showResume(t,answer,fresh,expanded)
    if not current(t) then return end
    local result=decode(t,answer)
    if not result then return note(tr("Не удалось проверить пересказ. Попробуйте позже.","Could not verify the recap. Try again later.")) end
    if fresh then
        local ok,saved=pcall(t.resume.store,t.id,answer,t.previous)
        if not ok or not saved then note(tr("Не удалось сохранить пересказ на устройстве.","Could not save the recap on this device.")) end
    end
    local lines={result.short}
    if expanded and result.detail:find("%S") then
        lines[2]=tr("Что было до этого\n","Previously\n")..result.detail
    end
    local function show() M.showResume(t,answer,false,expanded) end
    local buttons={}
    if result.detail:find("%S") then
        buttons[#buttons+1]={expanded and tr("Кратко","Brief") or tr("Подробнее","More detail"),function()
            M.showResume(t,answer,false,not expanded)
        end}
    end
    buttons[#buttons+1]={tr("Источники","Sources"),function() review(t,show) end}
    buttons[#buttons+1]={tr("К чтению","Back to book"),function() t.owner:dismiss() end}
    resultDialog(t,t.resume.title..tr(" · стр. "," · p. ")..t.page,table.concat(lines,"\n\n"),buttons)
end
local function resumeAt(owner,xp,page)
    local doc=owner.ui.document
    local resume=require("go7story_resume")
    local guide=owner:read()
    if not guide then return note(tr("Нужен справочник для этого издания EPUB.","A guide for this EPUB edition is required.")) end
    local depth=settings.depth(owner.ui,page)
    local profile=providers.selected()
    if not profile then return note(selectModel) end
    local ctx,rows=resume.collect(guide,doc,xp,page,depth,profile)
    if not ctx then
        if rows=="hidden" then return note(tr("Последняя сцена пока скрыта защитой от спойлеров.","Spoiler protection is hiding the last scene.")) end
        if rows=="size" then return note(tr("Слишком много текста для пересказа.","Too much text for a recap.")) end
        return note(rows=="early" and tr("Пока нет завершённых эпизодов.","No completed episodes yet.") or tr("Не удалось проверить границу страницы.","Could not verify the page boundary."))
    end
    local t={profile=profile,resume=resume,owner=owner,epoch=owner.epoch,doc=doc,xp=xp,page=page,
        ctx=ctx,sources=rows,guide=guide,sha=owner.cache.sha}
    t.id=resume.identity(t.sha,xp,ctx,rows,profile)
    if not current(t) then return end
    local ok,answer=pcall(resume.cached,t.id)
    if ok and decode(t,answer) then return M.showResume(t,answer) end
    -- Upgrade a compatible v3 entry without making another paid request.
    local previous=resume.identity(t.sha,xp,ctx,rows,profile,true)
    ok,answer=pcall(resume.cached,previous)
    if ok and decode(t,answer) then
        t.previous=previous
        return M.showResume(t,answer,true)
    end
    M.send(t)
end

function M.resume(owner,active)
    if owner.askjob then return end
    local doc=owner.ui.document
    if not doc or not owner.ui.rolling or not doc.file:lower():match("%.epub$") then
        return note(tr("Пересказ доступен в EPUB.","Recaps are available in EPUB books."))
    end
    local profile=providers.selected()
    require("go7story_position").run(owner,true,function(xp,page)
        if active and not active() then return end
        if profile~=providers.selected() then return note(tr("Модель изменилась. Откройте пересказ заново.","The model changed. Reopen the recap.")) end
        resumeAt(owner,xp,page)
    end,note)
end

return M
