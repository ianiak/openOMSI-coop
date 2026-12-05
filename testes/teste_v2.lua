local file=(arg and arg[1]) or 'plugins/cooperativo/main.lua'
local clients,queue,now={}, {},1
local crew, fare, line, approvals=nil,nil,'219',0
local d={busy=false,change_given=0,currency='BRL',denominations={{index=0,value=0.05},{index=1,value=0.10},{index=2,value=0.25},{index=3,value=0.50},{index=4,value=1},{index=5,value=2},{index=6,value=5},{index=7,value=10}},payment_on_desk=false}
local sounds=0
local function setup(id)
  local e={}; setmetatable(e,{__index=_G}); local handlers,ticks={},{}; local ui
  local function fire(ev,...) for _,f in ipairs(handlers[ev] or {}) do f(...) end end
  local o={}; e.omsi=o
  o.on=function(k,f) handlers[k]=handlers[k] or {}; table.insert(handlers[k],f) end
  o.every=function(_,f) ticks[#ticks+1]=f end; o.after=function(_,f) f() end
  o.time=function() return now end; o.log=function() end
  o.info=function() return {on_foot=id==2,map='Praia',line=line} end
  o.lan={active=function() return true end,players=function() return {{id=3-id,name='P'..(3-id)}} end,send=function(to,msg) queue[#queue+1]={id,to,msg}; return true end}
  o.bus={file=function() return 'bus1' end,coop_driver=function() return id==2 and 1 or nil end,
    coop_peer_inside=function(p) return id==1 and p==2 end,coop_crew=function() return id==1 and crew or nil end,
    coop_authorize=function(p,on) assert(id==1 and p==2); crew=on and p or nil; return true end,
    coop_cashdesk=function() if id==1 then return d end end,
    coop_br_fare=function(f) assert(id==1); if f~=0 then assert(f>=400 and f<=880 and f%10==0); fare=f else fare=nil end; return true end,
    coop_br_release=function(p) if id~=1 or p~=d.passenger or d.phase~=5 or d.change_given~=d.change_required or d.released then return false end; approvals=approvals+1; d.released=true; return true end,
    coop_coin=function(p,i) assert(id==1 and p==d.passenger); local v=d.denominations[i+1].value; if math.floor((d.change_given+v)*100+0.5)>math.floor(d.change_required*100+0.5) or d.released then return false end; d.change_given=math.floor((d.change_given+v)*100+0.5)/100; return true end,
    coop_clear_change=function(p) assert(p==d.passenger); if d.released then return false end; d.change_given=0; return true end,
    action=function(n) error('Unexpected stock ticket action: '..n) end}
  local focused=false
  o.ui={toast=function() end,set_menu_item=function() end,focus=function(x) focused=x; return x end,focused=function() return focused end,screen=function() return 960,540 end,set=function(_,p) ui=p; return true end,remove=function() ui=nil end}
  o.audio={play=function(f) if f=='catraca.wav' then sounds=sounds+1 end; return 1 end}; o.camera={set_view=function() end}
  assert(loadfile(file,'t',e))(); fire('start'); clients[id]={fire=fire,ticks=ticks,panel=function() return ui end}; return clients[id]
end
local a,b=setup(1),setup(2)
local function flush() local n=0; while #queue>0 do n=n+1; assert(n<200); local m=table.remove(queue,1); clients[m[2]].fire('lan_message',m[1],m[3]) end end
local function tick(n) for i=1,n do now=now+0.35; for _,c in ipairs(clients) do for _,f in ipairs(c.ticks) do f() end end; flush() end end
local function click(c,k) c.fire('ui_click','coop_panel',k); flush() end
local function panel_text(c) local t={}; local function walk(e) t[#t+1]=e.text or ''; for _,k in ipairs(e.children or {}) do walk(k) end end; for _,x in ipairs(c.panel().children) do walk(x) end; return table.concat(t,'\n') end
b.fire('menu_item','cooperativo'); click(b,'request'); a.fire('menu_item','cooperativo'); click(a,'accept'); assert(crew==2 and fare); click(b,'tickets'); tick(15)
local f1=fare; assert(panel_text(b):find('Linha: 219',1,true)); assert(panel_text(b):find('Aguardando próximo passageiro',1,true))
d.busy=true; d.passenger=99; d.phase=4; d.price=f1/100; tick(1); assert(panel_text(b):find('Aguardando dinheiro',1,true))
d.phase=5; d.received=(f1+440)/100; d.change_required=4.40; tick(1)
assert(panel_text(b):find('Troco necessário: 4,40',1,true)); click(b,'release'); assert(approvals==0)
click(b,'coin6'); assert(d.change_given==0) -- too much
click(b,'coin5'); click(b,'coin5'); for i=1,4 do click(b,'coin1') end
assert(d.change_given==4.4); assert(panel_text(b):find('Troco entregue: 4,40',1,true));
line='220'; tick(1); assert(fare~=f1); assert(d.price==f1/100); assert(panel_text(b):find('Linha: 220',1,true))
click(b,'release'); assert(approvals==1 and sounds==2); click(b,'release'); assert(approvals==1)
d.phase=8; tick(1); d.busy=false; d.passenger=nil; d.phase=nil; d.price=nil; d.received=nil; d.change_required=nil; d.change_given=0; d.released=nil; tick(2)
d.busy=true; d.passenger=100; d.phase=5; d.price=fare/100; d.received=d.price; d.change_required=0; tick(1); click(b,'release'); assert(approvals==2)
click(a,'revoke'); assert(crew==nil and fare==nil); assert(panel_text(b):find('Solicitar cobrador',1,true)); print('PASS: tarifa fixa, troca de linha, troco correto, bloqueio de excesso, liberacao unica, duas vendas, bipe e revogacao (mock Lua).')
