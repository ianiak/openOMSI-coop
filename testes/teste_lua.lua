local file=(arg and arg[1]) or 'plugins/cooperativo/main.lua'
local clients, queue, now={}, {}, 1
local crew, collected, sells=nil,0,0
local d={busy=true,passenger=99,phase=4,ticket_index=1,name='Fahrschein',price=19,change_given=0,currency='Kc',denominations={{index=0,value=1},{index=1,value=10},{index=2,value=20},{index=3,value=50}},payment_on_desk=false}
local function setup(id)
  local e={}; setmetatable(e,{__index=_G}); local handlers,ticks={},{}; local ui
  local function fire(ev,...) for _,f in ipairs(handlers[ev] or {}) do f(...) end end
  local o={}; e.omsi=o
  o.on=function(k,f) handlers[k]=handlers[k] or {}; table.insert(handlers[k],f) end
  o.every=function(_,f) ticks[#ticks+1]=f end; o.after=function(_,f) f() end
  o.time=function() return now end; o.log=function() end
  o.info=function() return {on_foot=id==2} end
  o.lan={active=function() return true end, players=function() return {{id=3-id,name='P'..(3-id)}} end, send=function(to,msg) queue[#queue+1]={id,to,msg}; return true end}
  o.bus={file=function() return 'bus1' end, coop_driver=function() return id==2 and 1 or nil end,
    coop_peer_inside=function(p) return id==1 and p==2 end, coop_crew=function() return id==1 and crew or nil end,
    coop_authorize=function(p,on) assert(id==1 and p==2); crew=on and p or nil; return true end,
    coop_cashdesk=function() if id==1 then return d end end,
    tickets=function() return {{name='Fahrschein',price=19}} end,
    coop_coin=function(p,i) assert(id==1 and p==d.passenger); local v=d.denominations[i+1].value; if d.change_given+v>d.change_required then return false end; d.change_given=d.change_given+v; return true end,
    coop_clear_change=function(p) assert(p==d.passenger); d.change_given=0; return true end,
    action=function(n) if n=='ticket_give' then assert(d.phase==5 and d.change_given==d.change_required); sells=sells+1; d.phase=6; return true elseif n=='change_take' then assert(not d.busy); collected=collected+1; d.payment_on_desk=false; return true end end}
  local focused=false
  o.ui={toast=function() end, set_menu_item=function() end, focus=function(x) focused=x; return x end, focused=function() return focused end, screen=function() return 960,540 end, set=function(_,p) ui=p; return true end, remove=function() ui=nil end}
  o.audio={play=function() return 1 end}; o.camera={set_view=function() end}
  assert(loadfile(file,'t',e))(); fire('start'); clients[id]={fire=fire,ticks=ticks,panel=function() return ui end}; return clients[id]
end
local a,b=setup(1),setup(2)
local function flush() local n=0; while #queue>0 do n=n+1; assert(n<200); local m=table.remove(queue,1); clients[m[2]].fire('lan_message',m[1],m[3]) end end
local function tick(n) for i=1,n do now=now+0.35; for _,c in ipairs(clients) do for _,f in ipairs(c.ticks) do f() end end; flush() end end
local function click(c,k) c.fire('ui_click','coop_panel',k); flush() end
local function panel_text(c) local t={}; local function walk(e) t[#t+1]=e.text or ''; for _,k in ipairs(e.children or {}) do walk(k) end end; for _,x in ipairs(c.panel().children) do walk(x) end; return table.concat(t,'\n') end
b.fire('menu_item','cooperativo'); click(b,'request'); a.fire('menu_item','cooperativo'); click(a,'accept'); assert(crew==2); click(b,'tickets'); tick(12)
assert(panel_text(b):find('Aguardando dinheiro',1,true)); assert(collected==0)
d.phase=5; d.received=50; d.change_required=31; d.payment_on_desk=true; tick(1); assert(panel_text(b):find('Recebido: 50,00',1,true)); assert(panel_text(b):find('Troco necessário: 31,00',1,true)); assert(collected==0)
click(b,'coin2'); click(b,'coin1'); click(b,'coin0'); assert(d.change_given==31); assert(panel_text(b):find('Troco entregue: 31,00',1,true)); click(b,'t1'); click(b,'give'); assert(sells==1); tick(1); assert(collected==0)
a.fire('ticket_sold','Fahrschein',19); flush(); d.phase=7; tick(1); assert(collected==0)
d.phase=8; tick(1); assert(collected==0)
d.busy=false; d.passenger=nil; d.phase=nil; d.price=nil; d.received=nil; d.change_required=nil; d.change_given=0; tick(3); assert(collected==1)
-- Next passenger same ticket, actual exact fare. Sale must be possible again.
d.busy=true; d.passenger=100; d.phase=5; d.ticket_index=1; d.name='Fahrschein'; d.price=19; d.received=19; d.change_required=0; d.payment_on_desk=true; tick(1); assert(panel_text(b):find('Recebido: 19,00',1,true)); click(b,'t1'); click(b,'give'); assert(sells==2)
click(a,'revoke'); assert(crew==nil); assert(panel_text(b):find('Solicitar cobrador',1,true)); print('PASS: autorização, pagamento 50/19, troco 31, duas vendas, coleta somente após liberar caixa, revogação.')
