-- Compact, non-persistent preview anchored to the tapped word's screen box.
local Panel=require("go7story_screen")
local UI=require("ui/uimanager")
local BB=require("ffi/blitbuffer")
local Quick=Panel:extend{covers_fullscreen=false}

function Quick:init()
    self:setupScreen()
    self:clearLayout()
    local p=self.person
    local left=math.floor((self.width-math.min(492,self.width-32))/2)
    local w=self.width-2*left
    local x=left+19
    local b=self.anchor
    local line=b.line/self.unit
    local above=math.floor(b.y/self.unit)-2
    local below=math.ceil(b.bottom/self.unit)+2
    local room=math.max(above,self.height-below)-8
    self:text(p.name,x,6,w-38,40,25,true,nil,nil,true)
    local y=47
    -- The person already passed the strict projection at the page start.
    -- Legacy guides only have a role. Never fall back to recent events.
    local who=p.identity and p.identity~="" and p.identity or p.role
    if who~="" then
        y=y+self:paragraph(who,x,y,w-38,math.min(141,room-y-62),18)
    end
    -- Align both borders to gaps between lines when space permits.
    local extra=math.floor(math.ceil((y+66)/line)*line-4)-(y+62)
    if extra>0 and extra<=26 and y+62+extra<=room then
        for _,op in ipairs(self.ops) do op.y=op.y+self:px(extra/2) end
        y=y+extra
    end
    y=y+12
    self:rect(left,y,w,1,BB.COLOR_GRAY_9)
    self:rect(self.width/2,y+10,1,30,BB.COLOR_GRAY_9)
    self:text("Вся карточка",left,y,w/2,50,18,true,"center")
    self:text("Закрыть",self.width/2,y,w/2,50,18,false,"center")
    local h=y+50
    local gap=math.floor(line+.5)
    local top
    if below+gap+h<=self.height-8 then top=below+gap
    elseif above-gap-h>=8 then top=above-gap-h
    elseif below+h<=self.height-8 then top=below
    else top=math.max(0,above-h) end
    self.box={x=left,y=top,w=w,h=h}
    for _,op in ipairs(self.ops) do op.y=op.y+self:px(top) end
    self:hit(left,top+y,w/2,50,function() self.expand(self) end)
    self:hit(self.width/2,top+y,w/2,50,function() self:onBack() end)
end

function Quick:paintTo(bb,x,y)
    local b=self.box
    local left,top,w,h=x+self:px(b.x),y+self:px(b.y),self:px(b.w),self:px(b.h)
    bb:paintRect(left,top,w,h,BB.COLOR_WHITE)
    self:paintLayout(bb,x,y)
    bb:paintBorder(left,top,w,h,self:px(1.5),BB.COLOR_BLACK,self:px(5))
end

function Quick:onTap(arg,gesture)
    if self.closed then return true end
    local b=self.box
    local x,y=gesture.pos.x/self.unit,gesture.pos.y/self.unit
    if x<b.x or x>=b.x+b.w or y<b.y or y>=b.y+b.h then return self:onBack() end
    return Panel.onTap(self,arg,gesture)
end
function Quick:onBack()
    if not self.closed then UI:close(self) end
    return true
end
Quick.onSwipe=Quick.onBack
Quick.turn=Quick.onBack
return Quick
