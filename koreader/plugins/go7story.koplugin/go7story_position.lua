local tr=require("go7story_i18n").text
-- Wait only for explicit UI actions. Background painting and in-flight API
-- checks must never schedule work or follow the reader onto another page.
local core=require("go7story_core")
local UI=require("ui/uimanager")
local hasLog,logger=pcall(require,"logger")
local M={}
local function trace(state,why,n,rolling)
    if hasLog then
        logger.info("Story Guide position",state,why,"page",n,"reader",rolling.current_page)
    end
end
local function applying(ui)
    -- Cover Sync exposes this flag only while applying a remote position.
    return ui.kosync and ui.kosync.go7_applying==true
end
function M.run(owner,atStart,action,notify)
    local ui=owner.ui
    local doc,rolling=ui.document,ui.rolling
    local page=doc:getCurrentPage()
    local ticket={}
    owner.positionRequest=ticket
    local function resolve()
        if applying(ui) then return nil,nil,"applying" end
        local x,n,why=core.position(doc,rolling)
        if not x then return nil,nil,why end
        local limit=x
        if atStart then
            limit=core.pageStart(doc,x,n)
            if not limit then return nil,nil,"page_boundary" end
        end
        return x,n,why,limit
    end
    local function attempt(i)
        if owner.positionRequest~=ticket then return end
        if owner.ui~=ui or ui.document~=doc or ui.rolling~=rolling
            or (i>0 and page and page>0 and doc:getCurrentPage()~=page) then
            owner.positionRequest=nil
            return
        end
        local ok,x,n,why,limit=pcall(resolve)
        if not ok then x,why=nil,"engine_error" end
        if x then
            local result=action(x,n,limit)
            if owner.positionRequest~=ticket then return end
            if result~="position" then
                if why or i>0 then trace("resolved",why or "retry",n,rolling) end
                owner.positionRequest=nil
                return
            end
            why="step_order"
        end
        if i==0 then trace("waiting",why,page,rolling) end
        if i<5 and UI.scheduleIn then
            UI:scheduleIn(.2,function()
                if not pcall(attempt,i+1) and owner.positionRequest==ticket then
                    owner.positionRequest=nil
                    trace("failed","retry_error",page,rolling)
                    notify(tr("Не удалось проверить позицию чтения.","Could not verify the reading position."))
                end
            end)
            return
        end
        owner.positionRequest=nil
        trace("blocked",why,page,rolling)
        notify(applying(ui) and tr("Идёт синхронизация позиции. Повторите после её завершения.","Syncing your reading position. Try again when it finishes.")
            or tr("Позиция чтения не подтверждена. Попробуйте открыть справочник ещё раз.","Reading position unconfirmed. Reopen the guide."))
    end
    attempt(0)
end
return M
