local file=(arg and arg[1]) or 'plugins/cooperativo/main.lua'
local clients,queue,now={}, {},1
local crew, fare, line, approvals=nil,nil,'219',0
local physicalMode=false
local policy={false,false}
local preferences={{boarding='walk',exact_fare=true,no_ticket=true},{boarding='auto',exact_fare=false,no_ticket=true}}
local function effective(id)
  if policy[id] then return 'pay',false,false end
  local p=preferences[id];return p.boarding,p.exact_fare,p.no_ticket
end
local function checkPolicy(active)
  for id=1,2 do
    assert(policy[id]==active, 'payment policy mismatch for '..id)
    local board,exact,noTicket=effective(id)
    if active then assert(board=='pay' and not exact and not noTicket)
    else assert(board==preferences[id].boarding and exact==preferences[id].exact_fare and noTicket==preferences[id].no_ticket) end
  end
end
local rejectFare=false
local d={busy=false,change_given=0,currency='BRL',denominations={{index=0,value=0.05},{index=1,value=0.10},{index=2,value=0.25},{index=3,value=0.50},{index=4,value=1},{index=5,value=2},{index=6,value=5},{index=7,value=10}},payment_on_desk=false}
local sounds=0
local nativeActions={}
local saved, drawerCfg, queuedClick={},nil,nil
local docs, disk, encoded, model={}, {},0,"Vehicles/test.bus"
local meshEditing,meshSelected,meshHidden=false,nil,0
local sharedHidden=""; local virtualPoint=nil; local rejectPoint=false
local seatPicking=false
local drawerPicking=false
local repl=nil
local partialMode=false
local drawerOrigin="0.4,2.5,1.2"
local pickedSeat="0.70,1.80,1.90,0"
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
    coop_authorize=function(p,on) assert(id==1 and p==2); crew=on and p or nil; if not on then sharedHidden="" end; return true end,
    coop_cashdesk=function() if id==1 then return d end end,
    coop_br_fare=function(f) assert(id==1); physicalMode=false; if f~=0 and rejectFare then return false end; if f~=0 then assert(f>=400 and f<=880 and f%10==0); fare=f else fare=nil end; return true end,
    coop_br_release=function(p) if id~=1 or p~=d.passenger or d.phase~=5 or d.change_given~=d.change_required or d.released then return false end; approvals=approvals+1; d.released=true; return true end,
    coop_coin=function(p,i) assert(id==1 and p==d.passenger); local v=d.denominations[i+1].value; if math.floor((d.change_given+v)*100+0.5)>math.floor(d.change_required*100+0.5) or d.released then return false end; d.change_given=math.floor((d.change_given+v)*100+0.5)/100; return true end,
    coop_clear_change=function(p) assert(p==d.passenger); if d.released then return false end; d.change_given=0; return true end,
    action=function(n) assert(id==1 and fare==nil and (n=='ticket_give' or n=='change_take')); nativeActions[#nativeActions+1]=n; if n=='change_take' then d.payment_on_desk=false end; return true end}
  o.bus.coop_payment_session=function(enabled)
    if enabled and crew~=2 then return false end
    policy[id]=enabled; return true
  end
  o.bus.coop_br_physical_fare=function(f) local ok=o.bus.coop_br_fare(f); physicalMode=ok and f>0; return ok end
  o.bus.coop_mesh_action=function(action)
    if action=='reset' then if id==2 then meshEditing,meshSelected,meshHidden=false,nil,0; seatPicking=false; drawerPicking=false; repl=nil end; return true end
    if id~=2 or crew~=2 then return false end
    if action=='drawer_clear' then repl=nil
    elseif action:match('^drawer_use,') then repl=action:sub(12)
    elseif action=='start' or action=='seat_start' or action=='drawer_start' then meshEditing=true;meshSelected=nil;seatPicking=action=='seat_start';drawerPicking=action=='drawer_start'
    elseif action=='stop' then meshEditing=false;meshSelected=nil;seatPicking=false;drawerPicking=false
    elseif action=='confirm' then if not meshEditing or seatPicking or not meshSelected then return false end;meshSelected=nil;meshHidden=meshHidden+1
    elseif action=='region' or action=='expand' or action=='reduce' then meshSelected='Drawer.o3d [regiao 35cm]'
    elseif action=='cancel' then meshSelected=nil
    elseif action=='undo' then meshHidden=math.max(0,meshHidden-1);meshSelected=nil
    elseif action=='restore' then meshHidden=0;meshSelected=nil
    else return false end
    return true
  end
  o.bus.coop_mesh_export=function() if id==2 and crew==2 then local out={}; for i=1,meshHidden do out[i]='1,'..i..',deadbeef'..(partialMode and ',10,0' or '') end; if repl then out[#out+1]='R'..repl end;return table.concat(out,';') end end
  o.bus.coop_mesh_import=function(p,v) assert(id==1 and p==2 and crew==2); sharedHidden=v;return true end
  o.bus.coop_br_point=function(v) assert(id==1 and crew==2); if rejectPoint or not v:match('^[-%d.]+,[-%d.]+,[-%d.]+$') then return false end; virtualPoint=v;return true end
  o.bus.coop_drawer_payment_point=function() if id==2 and drawerCfg and drawerCfg~='' then return '0.400,-3.200,1.500' end end
  o.bus.coop_mesh_drawer_key=function() if id==2 and crew==2 and drawerPicking and (meshSelected=='Drawer.o3d' or meshSelected=='Drawer.o3d [regiao 35cm]') then return partialMode and '1,7,abcd1234,12,35,0' or '1,7,abcd1234,0' end end
  o.bus.coop_mesh_status=function() if id==2 and crew==2 then return meshHidden..'|'..(meshSelected or '') end end
  o.bus.coop_mesh_seat_origin=function() if id==2 and crew==2 and seatPicking and meshSelected then return pickedSeat end end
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
  o.bus.coop_drawer_origin=function() return drawerOrigin end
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
assert(crew==2 and fare==nil); checkPolicy(false); assert(a.panel().mode=='owner'); assert(not a.panel('coop_info_panel'))
local info=b.panel('coop_info_panel'); assert(info.mode=='info' and info.count=='17/54' and info.stop=='Praça Central')
click(b,'info_min'); assert(b.panel('coop_info_panel').mode=='info_mini'); click(b,'info_restore'); assert(b.panel('coop_info_panel').mode=='info')
click(a,'main_min'); assert(a.panel().mode=='mini'); click(a,'restore_main'); assert(a.panel().mode=='owner')
assert(panel_text(b):find('Remover mesh',1,true)); assert(panel_text(b):find('Instalar gaveta virtual',1,true))
click(b,'mesh_edit'); meshSelected='Static_NPC.o3d'; tick(1); assert(sharedHidden==''); click(b,'mesh_confirm'); assert(meshHidden==1 and sharedHidden=='1,1,deadbeef')
meshSelected='Second.o3d';tick(1);click(b,'mesh_confirm');assert(meshHidden==2 and sharedHidden=='1,1,deadbeef;1,2,deadbeef')
click(b,'mesh_undo');assert(meshHidden==1 and sharedHidden=='1,1,deadbeef')
click(b,'mesh_restore');assert(meshHidden==0 and sharedHidden=='')
meshSelected='Static_NPC.o3d';tick(1);click(b,'mesh_confirm');assert(meshHidden==1 and sharedHidden=='1,1,deadbeef');click(b,'back')
click(b,'dyes');assert(drawerPicking and panel_text(b):find('Selecione a gaveta original',1,true))
meshSelected='Dashboard.o3d';tick(1);assert(not panel_text(b):find('Substituir gaveta',1,true));click(b,'drawer_confirm');assert(not repl)
meshSelected='Drawer.o3d';tick(1);click(b,'drawer_confirm');assert(repl=='1,7,abcd1234,0' and sharedHidden=='1,1,deadbeef;R1,7,abcd1234,0')
click(b,'drawer_flip');assert(repl=='1,7,abcd1234,1' and sharedHidden=='1,1,deadbeef;R1,7,abcd1234,1')
click(b,'dsave');assert(saved['drawer2:'..model].replacement=='1,7,abcd1234,1');tick(1)
assert(fare==nil and not b.panel('coop_roleta'))
rejectPoint=true;click(b,'start_cash');tick(2);assert(crew==2 and fare==nil and panel_text(b):find('Ponto virtual inválido',1,true));rejectPoint=false; checkPolicy(false)
rejectFare=true; click(b,'start_cash'); tick(2); assert(crew==2 and fare==nil and meshHidden==1); assert(panel_text(b):find('Caixa indisponível',1,true)); assert(not b.panel('coop_roleta')); checkPolicy(false)
rejectFare=false; click(b,'start_cash'); tick(15); assert(crew==2 and fare and virtualPoint=='0.400,-3.200,1.500'); checkPolicy(true)
assert(panel_text(b):find('Linha: 219',1,true))
d.busy=true; d.passenger=99; d.phase=5; d.price=fare/100; d.received=(fare+200)/100; d.change_required=2; tick(1)
local cash=b.panel('coop_roleta'); assert(cash.mode=='cash' and cash.paid and cash.due=='2,00' and not cash.release)
click(b,'release'); assert(approvals==0); click(b,'coin5'); assert(d.change_given==2); assert(b.panel('coop_roleta').release)
click(b,'nclear'); assert(d.change_given==0 and not b.panel('coop_roleta').release); click(b,'coin5'); assert(b.panel('coop_roleta').release)
click(b,'main_min'); assert(b.panel().mode=='mini' and b.panel('coop_roleta').release); click(b,'restore_main'); assert(b.panel().mode=='regular')
click(b,'release'); assert(approvals==1 and not b.panel('coop_roleta')); click(b,'release'); assert(approvals==1)
click(a,'revoke'); assert(crew==nil and sharedHidden=='' and not b.panel('coop_info_panel')); checkPolicy(false); assert(b.panel().mode=='request')
-- Reset the test desk and exercise the two original drawer modes.
d.busy=false; d.released=false; d.change_given=0; tick(1)
click(b,'request');click(a,'accept');click(b,'choose_virtual');tick(3);assert(repl=='1,7,abcd1234,1' and sharedHidden=='R1,7,abcd1234,1')
click(b,'dedit');click(b,'drawer_original');assert(not repl and sharedHidden=='' and not saved['drawer2:'..model].enabled)
click(a,'revoke');assert(crew==nil)

click(b,'request'); click(a,'accept'); assert(crew==nil and b.panel().mode=='drawer_choice')
click(b,'choose_car'); assert(b.panel().mode=='currency_choice' and b.panel().physical)
click(b,'choose_real'); tick(3); assert(crew==2 and physicalMode and fare); checkPolicy(true)
click(a,'revoke'); assert(crew==nil); checkPolicy(false)
click(b,'request'); click(a,'accept'); click(b,'choose_car'); click(b,'choose_map'); tick(3)
assert(crew==2 and not physicalMode and fare==nil); checkPolicy(true); click(a,'revoke'); checkPolicy(false)
-- Driver can cancel before the mode choice; no native authorization should exist.
click(b,'request'); click(a,'accept'); assert(crew==nil); click(a,'revoke'); assert(crew==nil and b.panel().mode=='request')
-- No mode choice accepted until the driver has explicitly allowed it.
click(b,'request'); click(b,'choose_virtual'); assert(crew==nil)
click(a,'reject'); assert(b.panel().mode=='request')
print('PASS: virtual, physical BRL, native currency, cancellation before setup; request/authorization, native panel models, driver isolation, authentic remote stats, both minimize toggles, cash validation, clear, one-shot release and revocation (mock Lua).')

-- HF02: an exported JSON profile is used automatically without importing by hand.
model='Vehicles/profile_only.bus'
docs['auto_json']={version=1,vehicles={[model]={enabled=true,coins={0.541,1.229,2.283,0.01,0.7,90},bills={0.511,0.989,2.283,0.01,0.7,90},seat={0.8,1.4,1.7,180}}}}
disk['perfis_veiculos.json']='auto_json'
click(b,'request'); click(a,'accept'); click(b,'choose_virtual'); tick(3)
assert(crew==2 and drawerCfg:find('0.5410,1.2290,2.2830',1,true)); assert(seatCfg and seatCfg[4]==180)
assert(not panel_text(b):find('Salvar e concluir',1,true)); assert(panel_text(b):find('Configurar gaveta virtual',1,true))
click(b,'dedit'); drawerOrigin='0.6,1.7,2.4'; click(b,'dreset'); assert(drawerCfg:find('0.6000,1.7000,2.4000',1,true))
local previous=drawerCfg; drawerOrigin=nil; click(b,'dreset'); assert(drawerCfg==previous); drawerOrigin='0.6,1.7,2.4'
click(b,'dsave'); tick(1); click(b,'seat_edit'); assert(seatCfg[4]==180)
click(b,'seat_select_mesh'); assert(meshEditing and seatPicking); meshSelected='Seat.o3d'; tick(1)
assert(panel_text(b):find('Usar assento selecionado',1,true)); click(b,'seat_confirm_mesh'); assert(not meshEditing and meshHidden==0 and seatCfg[1]==0.7 and seatCfg[3]==1.9)
click(b,'seat_save'); assert(saved['drawer2:'..model].seat[1]==0.7)
click(b,'seat_select_mesh'); assert(meshEditing); click(b,'main_min'); assert(not meshEditing); click(b,'restore_main'); click(b,'back'); click(a,'revoke')
-- First installation waits for a real position rather than spawning at the origin.
model='Vehicles/new.bus'; drawerOrigin=nil
click(b,'request'); click(a,'accept'); click(b,'choose_virtual'); tick(3); assert(crew==2 and drawerCfg=='')
drawerOrigin='0.8,2.2,1.9'; tick(1); click(b,'dyes'); click(b,'drawer_manual'); assert(drawerCfg:find('0.8000,2.2000,1.9000',1,true)); assert(panel_text(b):find('Salvar e concluir',1,true))
print('PASS HF03: JSON auto-load, saved seat, placement/reset, no invalid origin fallback, selection/confirm/save and minimize cancellation (mock native API).')

print("PASS HF05: authorized rear payment point, rejected point retains setup, mesh confirmation/undo/restore mirrored (mock native API).")

print("PASS HF06: selection, rejection, replacement sync, flip and profile (mock native API).")

-- HF07: exercise the new wire/profile keys with native selection mocked.
click(b,'back');click(a,'revoke'); model='Vehicles/joined.bus';partialMode=true
click(b,'request');click(a,'accept');click(b,'choose_virtual');tick(3)
click(b,'mesh_edit');meshSelected='Interior.o3d [ilha]';tick(1);click(b,'mesh_confirm');assert(sharedHidden=='1,1,deadbeef,10,0');click(b,'back')
click(b,'dyes');meshSelected='Drawer.o3d [regiao 35cm]';tick(1);assert(panel_text(b):find('Área',1,true));click(b,'mesh_expand');click(b,'drawer_confirm');assert(repl=='1,7,abcd1234,12,35,0');assert(sharedHidden=='1,1,deadbeef,10,0;R1,7,abcd1234,12,35,0')
click(b,'drawer_flip');assert(repl=='1,7,abcd1234,12,35,1');click(b,'dsave');assert(saved['drawer2:'..model].replacement==repl);click(a,'revoke')
click(b,'request');click(a,'accept');click(b,'choose_virtual');tick(3);assert(repl=='1,7,abcd1234,12,35,1');assert(sharedHidden=='R1,7,abcd1234,12,35,1');click(a,'revoke')
print('PASS HF07: partial mesh wire keys, region controls, replacement, flip, saved profile and automatic reload (mock Lua).')

checkPolicy(false)
print("PASS V3-dev2.1: runtime payment override on both clients; deferred virtual activation; failure and revocation preserve individual preferences (mock Lua).")
