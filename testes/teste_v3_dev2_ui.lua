local file=(arg and arg[1]) or 'plugins/cooperativo/main.lua'
local clients,queue,now={}, {},1
local crew, fare, line, approvals=nil,nil,'219',0
local physicalMode=false
local d={busy=false,change_given=0,currency='BRL',denominations={{index=0,value=0.05},{index=1,value=0.10},{index=2,value=0.25},{index=3,value=0.50},{index=4,value=1},{index=5,value=2},{index=6,value=5},{index=7,value=10}},payment_on_desk=false}
local sounds=0
local nativeActions={}
local saved, drawerCfg, queuedClick={},nil,nil
local docs, disk, encoded, model={}, {},0,"Vehicles/test.bus"
local meshEditing,meshSelected,meshHidden=false,nil,0
local seatCfg,seatSitting=nil,false
local function setup(id)
  local e={}; setmetatable(e,{__index=_G}); local handlers,ticks={},{}; local ui={}
  local function fire(ev,...) for _,f in ipairs(handlers[ev] or {}) do f(...) end end
  local o={}; e.omsi=o
  o.on=function(k,f) handlers[k]=handlers[k] or {}; table.insert(handlers[k],f) end
  o.every=function(_,f) ticks[#ticks+1]=f end; o.after=function(_,f) f() end
  o.time=function() return now end; o.log=function() end
  o.info=function() return {on_foot=id==2,map='Praia',line=line,passengers=id==1 and 17 or 99,passenger_capacity=id==1 and 54 or 100,next_stop=id==1 and 'Praça Central' or 'ERRADO'} end
  o.lan={active=function() return true end,players=function() return {{id=3-id,name='P'..(3-id)}} end,send=function(to,msg) queue[#queue+1]={id,to,msg}; return true end}
  o.bus={file=function() return 'bus1' end,coop_driver=function() return id==2 and 1 or nil end,
    coop_peer_inside=function(p) return id==1 and p==2 end,coop_crew=function() return id==1 and crew or nil end,
    coop_authorize=function(p,on) assert(id==1 and p==2); crew=on and p or nil; return true end,
    coop_cashdesk=function() if id==1 then return d end end,
    coop_br_fare=function(f) assert(id==1); physicalMode=false; if f~=0 then assert(f>=400 and f<=880 and f%10==0); fare=f else fare=nil end; return true end,
    coop_br_release=function(p) if id~=1 or p~=d.passenger or d.phase~=5 or d.change_given~=d.change_required or d.released then return false end; approvals=approvals+1; d.released=true; return true end,
    coop_coin=function(p,i) assert(id==1 and p==d.passenger); local v=d.denominations[i+1].value; if math.floor((d.change_given+v)*100+0.5)>math.floor(d.change_required*100+0.5) or d.released then return false end; d.change_given=math.floor((d.change_given+v)*100+0.5)/100; return true end,
    coop_clear_change=function(p) assert(p==d.passenger); if d.released then return false end; d.change_given=0; return true end,
    action=function(n) assert(id==1 and fare==nil and (n=='ticket_give' or n=='change_take')); nativeActions[#nativeActions+1]=n; if n=='change_take' then d.payment_on_desk=false end; return true end}
  o.bus.coop_br_physical_fare=function(f) local ok=o.bus.coop_br_fare(f); physicalMode=ok and f>0; return ok end
  o.bus.coop_mesh_action=function(action)
    if action=='reset' then if id==2 then meshEditing,meshSelected,meshHidden=false,nil,0 end; return true end
    if id~=2 or crew~=2 then return false end
    if action=='start' then meshEditing=true;meshSelected=nil
    elseif action=='stop' then meshEditing=false;meshSelected=nil
    elseif action=='confirm' then if not meshEditing or not meshSelected then return false end;meshSelected=nil;meshHidden=meshHidden+1
    elseif action=='cancel' then meshSelected=nil
    elseif action=='undo' then meshHidden=math.max(0,meshHidden-1);meshSelected=nil
    elseif action=='restore' then meshHidden=0;meshSelected=nil
    else return false end
    return true
  end
  o.bus.coop_mesh_status=function() if id==2 and crew==2 then return meshHidden..'|'..(meshSelected or '') end end
  o.bus.coop_seat_origin=function() if id==2 and crew==2 then return '0.50,1.50,1.80,90' end end
  o.bus.coop_seat_status=function() if id==2 then return seatSitting and 'sitting' or 'standing' end end
  o.bus.coop_seat_action=function(action)
    if id~=2 then return action=='reset' end
    if action=='reset' then seatCfg=nil; seatSitting=false; return true end
    if action=='stand' then seatSitting=false; return true end
    if crew~=2 then return false end
    local kind,x,y,z,rot=action:match('^(%a+),([^,]+),([^,]+),([^,]+),([^,]+)$')
    if kind~='configure' and kind~='sit' then return false end
    seatCfg={tonumber(x),tonumber(y),tonumber(z),tonumber(rot)}
    if kind=='sit' then seatSitting=true end
    return true
  end
  o.bus.coop_drawer_model=function() if id==2 and crew==2 then return model end end
  o.bus.coop_drawer_origin=function() return '0.4,2.5,1.2' end
  o.bus.coop_drawer_set=function(cfg) if id==2 then drawerCfg=cfg end; return true end
  o.bus.coop_drawer_click=function() if id==2 then local c=queuedClick; queuedClick=nil; return c end end
  local function clone(v) if type(v)~='table' then return v end; local t={}; for k,x in pairs(v) do t[k]=clone(x) end; return t end
  o.storage={get=function(k) return clone(saved[k]) end,set=function(k,v) saved[k]=clone(v) end,save=function() end,all=function() return clone(saved) end}
  o.files={dir=function() return 'plugins/cooperativo/data' end,write=function(k,v) disk[k]=v; return true end,read=function(k) return disk[k] end}
  o.json={encode=function(v) encoded=encoded+1; local k='json:'..encoded; docs[k]=clone(v); return k end,decode=function(v) return clone(docs[v]) end}
  local focused=false
  o.ui={toast=function() end,set_menu_item=function() end,focus=function(x) focused=x; return x end,focused=function() return focused end,screen=function() return 960,540 end,set=function(k,p) assert(not p.background or type(p.background)=="string"); ui[k]=p; return true end,coop_panel=function(k,p) ui[k]=p; return true end,remove=function(k) ui[k]=nil end}
  o.audio={play=function(f) if f=='catraca.wav' then sounds=sounds+1 end; return 1 end}; o.camera={set_view=function() end}
  assert(loadfile(file,'t',e))(); fire('start'); clients[id]={fire=fire,ticks=ticks,panel=function(k) return ui[k or "coop_panel"] end, focused=function() return focused end}; return clients[id]
end
local a,b=setup(1),setup(2)
local function flush() local n=0; while #queue>0 do n=n+1; assert(n<200); local m=table.remove(queue,1); clients[m[2]].fire('lan_message',m[1],m[3]) end end
local function tick(n) for i=1,n do now=now+0.35; for _,c in ipairs(clients) do for _,f in ipairs(c.ticks) do f() end end; flush() end end
local function click(c,k) c.fire('ui_click',k=='release' and 'coop_roleta' or k=='nclear' and 'coop_roleta' or (k=='info_min' or k=='info_restore') and 'coop_info_panel' or 'coop_panel',k); flush() end
local function panel_text(c,k) local t={}; local function walk(e) t[#t+1]=e.text or ''; for _,k in ipairs(e.children or {}) do walk(k) end end; for _,x in ipairs((c.panel(k).children or {})) do walk(x) end; return table.concat(t,'\n') end

-- Exercise the Lua/Rust bridge with mocked native API; the Rust layout itself is not run.
tick(1); assert(b.panel().mode=='request' and b.panel().name=='P1')
assert(not b.panel('coop_info_panel') and not a.panel('coop_info_panel'))
click(b,'main_min'); assert(b.panel().mode=='mini'); click(b,'restore_main'); assert(b.panel().mode=='request')
click(b,'request'); assert(panel_text(a):find('solicitou',1,true)); click(a,'accept'); assert(crew==nil and b.panel().mode=='drawer_choice'); click(b,'choose_virtual'); tick(3)
assert(crew==2 and fare); assert(a.panel().mode=='owner'); assert(not a.panel('coop_info_panel'))
local info=b.panel('coop_info_panel'); assert(info.mode=='info' and info.count=='17/54' and info.stop=='Praça Central')
click(b,'info_min'); assert(b.panel('coop_info_panel').mode=='info_mini'); click(b,'info_restore'); assert(b.panel('coop_info_panel').mode=='info')
click(a,'main_min'); assert(a.panel().mode=='mini'); click(a,'restore_main'); assert(a.panel().mode=='owner')
assert(panel_text(b):find('Salvar e concluir',1,true)); click(b,'dsave'); tick(15)
assert(panel_text(b):find('Linha: 219',1,true))
d.busy=true; d.passenger=99; d.phase=5; d.price=fare/100; d.received=(fare+200)/100; d.change_required=2; tick(1)
local cash=b.panel('coop_roleta'); assert(cash.mode=='cash' and cash.paid and cash.due=='2,00' and not cash.release)
click(b,'release'); assert(approvals==0); click(b,'coin5'); assert(d.change_given==2); assert(b.panel('coop_roleta').release)
click(b,'nclear'); assert(d.change_given==0 and not b.panel('coop_roleta').release); click(b,'coin5'); assert(b.panel('coop_roleta').release)
click(b,'main_min'); assert(b.panel().mode=='mini' and b.panel('coop_roleta').release); click(b,'restore_main'); assert(b.panel().mode=='regular')
click(b,'release'); assert(approvals==1 and not b.panel('coop_roleta')); click(b,'release'); assert(approvals==1)
click(a,'revoke'); assert(crew==nil and not b.panel('coop_info_panel')); assert(b.panel().mode=='request')
-- Reset the test desk and exercise the two original drawer modes.
d.busy=false; d.released=false; d.change_given=0; tick(1)
click(b,'request'); click(a,'accept'); assert(crew==nil and b.panel().mode=='drawer_choice')
click(b,'choose_car'); assert(b.panel().mode=='currency_choice' and b.panel().physical)
click(b,'choose_real'); tick(3); assert(crew==2 and physicalMode and fare)
click(a,'revoke'); assert(crew==nil)
click(b,'request'); click(a,'accept'); click(b,'choose_car'); click(b,'choose_map'); tick(3)
assert(crew==2 and not physicalMode and fare==nil); click(a,'revoke')
-- Driver can cancel before the mode choice; no native authorization should exist.
click(b,'request'); click(a,'accept'); assert(crew==nil); click(a,'revoke'); assert(crew==nil and b.panel().mode=='request')
-- No mode choice accepted until the driver has explicitly allowed it.
click(b,'request'); click(b,'choose_virtual'); assert(crew==nil)
click(a,'reject'); assert(b.panel().mode=='request')
print('PASS: virtual, physical BRL, native currency, cancellation before setup; request/authorization, native panel models, driver isolation, authentic remote stats, both minimize toggles, cash validation, clear, one-shot release and revocation (mock Lua).')
