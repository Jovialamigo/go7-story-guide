package.path="koreader/plugins/go7story.koplugin/?.lua;mac/lua/?.lua;"..package.path
local core=require("go7story_core")
local queue,trace={},{}
package.loaded["ui/uimanager"]={scheduleIn=function(_,delay,fn)
    assert(delay==.2)
    queue[#queue+1]=fn
end}
package.loaded.logger={info=function(_,state,reason)trace[#trace+1]=state.." "..reason end}
local wait=require("go7story_position")
local base="/body/DocFragment[14]/body/span"
local before,container,heading,pic,following="previous",base..".0",base.."/div/p/strong/text().0",base.."/p[1]/div/img.0","following"
local index={[before]=1,[container]=2,[heading]=3,[pic]=4,[following]=5}
local starts={[162]=before,[163]=heading,[164]=pic,[165]=following}
local pages={[before]=162,[container]=163,[heading]=163,[pic]=163,[following]=165}
local d={page=163,x=heading}
function d:getPageXPointer(n)return starts[n] end
function d:getCurrentPage()return self.page end
function d:getPageCount()return 358 end
function d:getXPointer()return self.x end
function d:getPageFromXPointer(x)return pages[x] end
function d:isXPointerInDocument(x)return index[x]~=nil end
function d:compareXPointers(a,b)return a==b and 0 or index[a]<index[b] and 1 or -1 end
local r={current_page=163,saved=container,getLastProgress=function(self)return self.saved end}
local owner={ui={document=d,rolling=r,kosync={}}}
local success,warning=0,nil
local function run()
    wait.run(owner,true,function(x,n,limit)
        assert(n==d.page and x==limit and limit==starts[n])
        success=success+1
    end,function(msg)warning=msg end)
end
local function drain()
    local n=0
    while #queue>0 do n=n+1;assert(n<=6);table.remove(queue,1)() end
    return n
end
run()
assert(success==1 and drain()==0 and trace[1]=="resolved container_start")
local g={steps={{xp=heading,recap="safe",changes={},order={}},{xp=following,recap="future",changes={},order={}}}}
assert(#core.visible(g,d,core.pageStart(d,core.position(d,r))).history==1)
r.saved=before
run()
assert(not core.position(d,r))
table.remove(queue,1)()
r.saved=container
assert(drain()==1 and success==2 and not warning)
r.saved=following
run()
assert(drain()==5 and warning:find("Позиция") and not warning:find("синхронизац") and success==2)
warning=nil
r.saved=heading
owner.ui.kosync.go7_applying=true
run()
assert(drain()==5 and warning:find("синхронизац") and success==2)
warning=nil
run()
owner.ui.kosync.go7_applying=nil
assert(drain()==1 and success==3)
r.current_page=164
run()
owner.positionRequest=nil
assert(drain()==1 and success==3 and not warning)
run()
d.page,d.x,r.saved=164,pic,pic
assert(drain()==1 and success==3 and not warning)
run()
assert(success==4 and drain()==0 and trace[#trace]=="resolved image_start")
assert(#core.visible(g,d,core.pageStart(d,core.position(d,r))).history==1)
r.saved=heading
assert(not core.position(d,r))
r.saved=pic
pages[following]=164
assert(not core.position(d,r))
pages[following]=165
starts[164]=heading
assert(not core.position(d,r))
starts[164]=pic
pages[pic]=165
assert(not core.position(d,r))
pages[pic]=163
r.current_page=163
run()
owner.ui.document={}
assert(drain()==1 and success==4 and not warning)
print("Story Guide: container and illustration, retries, sync flag, stale work and spoiler limits OK")
