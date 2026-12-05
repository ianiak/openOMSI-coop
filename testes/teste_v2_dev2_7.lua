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
  o.info=function() return {on_foot=id==2,map='Praia',line=line} end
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
  o.ui={toast=function() end,set_menu_item=function() end,focus=function(x) focused=x; return x end,focused=function() return focused end,screen=function() return 960,540 end,set=function(k,p) assert(not p.background or type(p.background)=="string"); ui[k]=p; return true end,remove=function(k) ui[k]=nil end}
  o.audio={play=function(f) if f=='catraca.wav' then sounds=sounds+1 end; return 1 end}; o.camera={set_view=function() end}
  assert(loadfile(file,'t',e))(); fire('start'); clients[id]={fire=fire,ticks=ticks,panel=function(k) return ui[k or "coop_panel"] end, focused=function() return focused end}; return clients[id]
end
local a,b=setup(1),setup(2)
local function flush() local n=0; while #queue>0 do n=n+1; assert(n<200); local m=table.remove(queue,1); clients[m[2]].fire('lan_message',m[1],m[3]) end end
local function tick(n) for i=1,n do now=now+0.35; for _,c in ipairs(clients) do for _,f in ipairs(c.ticks) do f() end end; flush() end end
local function click(c,k) c.fire('ui_click',k=='release' and 'coop_roleta' or k=='nclear' and 'coop_troco' or 'coop_panel',k); flush() end
local function panel_text(c,k) local t={}; local function walk(e) t[#t+1]=e.text or ''; for _,k in ipairs(e.children or {}) do walk(k) end end; for _,x in ipairs(c.panel(k).children) do walk(x) end; return table.concat(t,'\n') end
b.fire('menu_item','cooperativo'); click(b,'request'); a.fire('menu_item','cooperativo'); click(a,'accept'); assert(crew==2 and fare); tick(2)
assert(panel_text(b):find('Deseja instalar a gaveta virtual?',1,true)); click(b,'dno'); assert(drawerCfg==''); assert(saved['drawer2:Vehicles/test.bus'].enabled==false)
click(b,'denable'); assert(panel_text(b):find('Setup da gaveta virtual',1,true)); assert(drawerCfg:match('^-1,')); click(b,'dgbills'); click(b,'da1'); click(b,'dp'); assert(drawerCfg:find('0.3800',1,true)); click(b,'da6'); click(b,'dp'); click(b,'dsave'); assert(saved['drawer2:Vehicles/test.bus'].enabled); assert(saved['drawer2:Vehicles/test.bus'].bills[6]==91); tick(15)
-- Disable/re-enable must not reset either group; both coordinates and yaw survive.
local key='drawer2:Vehicles/test.bus'; local before=saved[key]; click(b,'dsetup'); click(b,'doff'); assert(saved[key].enabled==false); click(b,'denable'); click(b,'dsave'); assert(saved[key].enabled); for _,g in ipairs({'coins','bills'}) do for i=1,6 do assert(saved[key][g][i]==before[g][i]) end end
local f1=fare; assert(panel_text(b):find('Linha: 219',1,true)); assert(panel_text(b):find('Aguardando próximo passageiro',1,true)); assert(not b.panel('coop_roleta'))
d.busy=true; d.passenger=99; d.phase=4; d.price=f1/100; tick(1); assert(panel_text(b):find('Aguardando dinheiro',1,true))
d.phase=5; d.received=(f1+440)/100; d.change_required=4.40; tick(1)
assert(panel_text(b,'coop_recebido'):find('R$ 4,40',1,true)); assert(panel_text(b,'coop_roleta'):find('Bloqueada',1,true)); assert(b.panel('coop_roleta').grab); assert(b.focused()); assert(not panel_text(b):find('Troco necessário:',1,true)); click(b,'release'); assert(approvals==0)
click(b,'coin6'); assert(d.change_given==0) -- too much
queuedClick='98,5'; tick(1); assert(d.change_given==0) -- stale passenger
queuedClick='99,5'; tick(1); assert(d.change_given==2); queuedClick='99,5'; tick(1); assert(d.change_given==4); for i=1,4 do click(b,'coin1') end
assert(d.change_given==4.4); assert(panel_text(b,'coop_troco'):find('R$ 4,40',1,true)); assert(b.panel('coop_roleta').children[1].id=='release');
line='220'; tick(1); assert(fare~=f1); assert(d.price==f1/100); assert(panel_text(b):find('Linha: 220',1,true))
click(b,'release'); assert(approvals==1 and sounds==2); assert(not b.panel('coop_roleta')); assert(not b.panel('coop_troco')); assert(not b.panel('coop_recebido')); click(b,'release'); assert(approvals==1)
d.phase=8; tick(1); d.busy=false; d.passenger=nil; d.phase=nil; d.price=nil; d.received=nil; d.change_required=nil; d.change_given=0; d.released=nil; tick(2)
d.busy=true; d.passenger=100; d.phase=5; d.price=fare/100; d.received=d.price; d.change_required=0; tick(1); click(b,'release'); assert(approvals==2)
click(a,'revoke'); assert(crew==nil and fare==nil); assert(panel_text(b):find('Solicitar cobrador',1,true)); assert(drawerCfg==''); click(b,'request'); click(a,'accept'); tick(2); assert(panel_text(b):find('Configurar gaveta virtual',1,true)); assert(drawerCfg:find('0.3800',1,true)); click(a,'revoke'); b=setup(2); b.fire('menu_item','cooperativo'); click(b,'request'); click(a,'accept'); tick(2); assert(saved[key].bills[6]==91 and drawerCfg:find('0.3800',1,true)); click(a,'revoke'); print('PASS HUD +  instalacao opcional, posicao, rotacao, persistencia, clique fisico simulado, passageiro antigo rejeitado, tarifa, troco, bipe, revogacao e reconexao (mock Lua).')

-- Profile manager: export existing legacy keys and import without overwriting.
click(b,'request'); click(a,'accept'); tick(2); click(b,'profiles'); click(b,'profile_export')
local file='perfis_veiculos.json'; local export=docs[disk[file]]; assert(export.version==1 and export.vehicles['Vehicles/test.bus'].bills[6]==91)
local p={enabled=true,coins={0.7,1.1,2.2,0.01,0.7,90},bills={0.4,1.1,2.2,0.01,0.7,90}}
docs.import={version=1,vehicles={['Vehicles/test.bus']=p,['Vehicles/other.bus']=p}}
disk[file]='import'; click(b,'profile_import'); assert(saved[key].bills[6]==91); assert(saved['drawer2:Vehicles/other.bus'].coins[1]==0.7)
-- Invalid file is rejected before any profile is written.
docs.invalid={version=1,vehicles={['Vehicles/invalid.bus']={enabled=true,coins={0,0,0,0,0,0},bills=p.bills},['Vehicles/new.bus']=p}}
disk[file]='invalid'; click(b,'profile_import'); assert(not saved['drawer2:Vehicles/invalid.bus'] and not saved['drawer2:Vehicles/new.bus'])
-- Copy only affects the preview until save, then loads in the same bus after reconnect.
click(b,'profile_copy1'); click(b,'profile_cancel'); assert(saved[key].bills[6]==91)
click(b,'profile_copy1'); click(b,'profile_apply'); assert(drawerCfg:find('0.7000',1,true)); assert(saved[key].bills[6]==91)
click(b,'dsave'); assert(saved[key].bills[6]==90 and saved[key].coins[1]==0.7)
click(a,'revoke'); model='Vehicles/other.bus'; click(b,'request'); click(a,'accept'); tick(2); assert(drawerCfg:find('0.7000',1,true)); assert(panel_text(b):find('Configurar gaveta virtual',1,true)); click(a,'revoke')
print('PASS: exportacao, importacao sem sobrescrever, documento invalido, copia com confirmacao e carregamento por modelo (API JSON simulada).')

-- Mesh menu integration (native calls mocked, not a renderer test).
click(b,'request'); click(a,'accept'); tick(2); click(b,'mesh_edit'); assert(meshEditing)
assert(panel_text(b):find('Remover mesh (temporário)',1,true))
meshSelected='interior/cobrador.o3d'; tick(1); assert(panel_text(b):find('cobrador.o3d',1,true)); click(b,'mesh_cancel'); assert(not meshSelected and meshHidden==0)
meshSelected='interior/cobrador.o3d'; tick(1); click(b,'mesh_confirm'); assert(meshHidden==1); click(b,'mesh_undo'); assert(meshHidden==0)
meshSelected='interior/cobrador.o3d'; tick(1); click(b,'mesh_confirm'); click(b,'mesh_restore'); assert(meshHidden==0)
meshSelected='interior/cobrador.o3d'; tick(1); click(b,'mesh_confirm'); click(b,'back'); assert(not meshEditing and meshHidden==1)
click(b,'mesh_edit'); assert(meshEditing); click(a,'revoke'); assert(not meshEditing and meshHidden==0)
print('PASS: selecao, confirmacao, cancelar, desfazer, restaurar, sair e revogar (API mesh simulada).')

-- Native mode, out-of-order map denominations. Menu sorts by face value, not index.
d={busy=false,change_given=0,currency='CZK',denominations={{index=0,value=10},{index=1,value=0.50},{index=2,value=1}},payment_on_desk=false}
click(b,'request'); click(a,'accept_native'); tick(5)
assert(crew==2 and fare==nil and drawerCfg=='')
assert(panel_text(b):find('Modo original do OMSI',1,true)); click(b,'tickets'); tick(5)
assert(panel_text(b):find('Moeda: CZK',1,true)); assert(not b.panel('coop_roleta'))
d.busy=true; d.passenger=501; d.phase=5; d.price=4; d.received=5; d.change_required=1; d.name='Fahrschein'; tick(1)
local t=panel_text(b); local p1=assert(t:find('0,50',1,true)); local p2=assert(t:find('1,00',1,true)); local p3=assert(t:find('10,00',1,true)); assert(p1<p2 and p2<p3)
assert(panel_text(b,'coop_recebido'):find('5,00',1,true)); assert(not panel_text(b,'coop_recebido'):find('R$',1,true)); assert(panel_text(b,'coop_roleta'):find('Bloqueada',1,true))
click(b,'release'); assert(#nativeActions==0)
click(b,'coin0'); assert(d.change_given==0) -- denomination too large
click(b,'coin1'); assert(d.change_given==0.50); assert(panel_text(b,'coop_roleta'):find('Bloqueada',1,true)); click(b,'nclear'); assert(d.change_given==0)
-- Excessive physical change can be removed; payment is kept intact.
d.change_given=10; tick(1); click(b,'nclear'); assert(d.change_given==0 and d.received==5)
click(b,'coin1'); click(b,'coin1'); assert(d.change_given==1); assert(b.panel('coop_roleta').children[1].text=='Liberar roleta')
local previousSounds=sounds
click(b,'release'); click(b,'release'); assert(#nativeActions==1 and nativeActions[1]=='ticket_give' and sounds==previousSounds)
-- Native confirmation comes from the simulator, not just the user's click.
d.phase=6; tick(1); assert(sounds==previousSounds+2 and not b.panel('coop_roleta'))
d.phase=7; tick(1); assert(not b.panel('coop_roleta')); assert(#nativeActions==1)
d.busy=false; d.passenger=nil; d.phase=nil; d.payment_on_desk=true; tick(4)
assert(#nativeActions==2 and nativeActions[2]=='change_take' and not d.payment_on_desk and not b.panel('coop_roleta'))
tick(4); assert(#nativeActions==2)
-- Following NPC pays exact fare; no manual ticket or collection needed.
d.busy=true; d.passenger=502; d.phase=5; d.price=4; d.received=4; d.change_required=0; d.change_given=0; tick(1)
assert(b.panel('coop_roleta').children[1].id=='release'); click(b,'release'); assert(#nativeActions==3 and nativeActions[3]=='ticket_give')
d.phase=6; tick(1); d.busy=false; d.passenger=nil; d.phase=nil; d.payment_on_desk=true; tick(4); assert(#nativeActions==4 and nativeActions[4]=='change_take')
click(a,'revoke'); assert(crew==nil and fare==nil)
d.currency='BRL'; d.denominations={{index=0,value=0.05}}; click(b,'request'); click(a,'accept'); tick(2); assert(fare and drawerCfg~=''); click(a,'revoke')
print('PASS: native sorted menu, actual change, exact release, duplicate prevention, confirmation, automatic collection, next passenger and return to BRL (mock Lua).')

-- Original meshes with the BRL ledger: no virtual drawer or native ticket.
d={busy=false,change_given=0,currency='BRL',denominations={{index=0,value=0.05},{index=1,value=0.10},{index=2,value=0.25},{index=3,value=0.50},{index=4,value=1},{index=5,value=2},{index=6,value=5},{index=7,value=10}},payment_on_desk=false}
local beforeActions=#nativeActions; local beforeApprovals=approvals
click(b,'request'); click(a,'accept_physical'); tick(5)
assert(physicalMode and fare and drawerCfg==''); assert(panel_text(b):find('Gaveta original em reais',1,true))
click(b,'tickets'); tick(5); assert(not b.panel('coop_roleta'))
d.busy=true; d.passenger=601; d.phase=5; d.price=fare/100; d.received=d.price+1; d.change_required=1; tick(1)
assert(panel_text(b,'coop_recebido'):find('R$',1,true)); click(b,'release'); assert(approvals==beforeApprovals)
click(b,'coin3'); assert(d.change_given==0.5); click(b,'nclear'); assert(d.change_given==0); click(b,'coin3'); click(b,'coin3'); assert(d.change_given==1)
assert(b.panel('coop_roleta').children[1].text=='Liberar roleta'); local oldFare=fare; line='334'; tick(1); assert(physicalMode and fare~=oldFare and d.price==oldFare/100)
click(b,'release'); click(b,'release'); assert(approvals==beforeApprovals+1 and #nativeActions==beforeActions); assert(not b.panel('coop_roleta')); assert(drawerCfg=='')
click(a,'revoke'); assert(not physicalMode and fare==nil and crew==nil)
d.busy=false; d.phase=nil; d.passenger=nil; d.released=nil; click(b,'request'); click(a,'accept'); tick(2); assert(not physicalMode and fare and drawerCfg~=''); click(a,'revoke')
print('PASS: physical BRL selection, fixed fare, no virtual drawer, exact change, no ticket, clear, release and return to virtual BRL (mock Lua).')

-- Seat editor: local native calls mocked; no geometry or Rust execution here.
local seatBus='Vehicles/seat_only.bus'; model=seatBus
local seatKey='drawer2:'..seatBus
click(b,'request'); click(a,'accept_physical'); tick(2)
assert(drawerCfg=='' and not seatSitting)
click(b,'seat_edit'); assert(panel_text(b):find('Configurar assento do cobrador',1,true))
assert(seatCfg and seatCfg[1]==0.5 and seatCfg[3]==1.8)
click(b,'seat_sit'); assert(seatSitting)
click(b,'sa3'); click(b,'sp'); assert(math.abs(seatCfg[3]-1.81)<1e-6)
click(b,'sa4'); click(b,'sp'); assert(seatCfg[4]==91)
click(b,'seat_save'); assert(saved[seatKey].seat[4]==91 and saved[seatKey].enabled==false)
click(b,'seat_stand'); assert(not seatSitting and seatCfg)
click(b,'seat_sit'); assert(seatSitting); click(b,'back'); click(b,'profiles'); click(b,'profile_export')
assert(docs[disk[file]].vehicles[seatBus].seat[4]==91)
click(a,'revoke'); assert(not seatCfg and not seatSitting)
-- Reconnect under a different billing mode, keep coordinates but never sit automatically.
b=setup(2); b.fire('menu_item','cooperativo'); click(b,'request'); click(a,'accept_native'); tick(2)
assert(seatCfg and seatCfg[4]==91 and not seatSitting and drawerCfg=='')
click(b,'seat_edit'); click(b,'seat_sit'); assert(seatSitting); click(b,'seat_remove'); assert(not seatSitting and not seatCfg and saved[seatKey].seat==nil)
click(a,'revoke')
-- Existing drawer coordinates survive adding/removing the seat in virtual mode.
model='Vehicles/test.bus'; click(b,'request'); click(a,'accept'); tick(2)
local oldX=saved[key].coins[1]; local oldRot=saved[key].bills[6]
click(b,'seat_edit'); click(b,'seat_save'); assert(saved[key].coins[1]==oldX and saved[key].bills[6]==oldRot and saved[key].enabled and saved[key].seat[4]==90)
click(b,'seat_remove'); assert(saved[key].coins[1]==oldX and saved[key].bills[6]==oldRot and not saved[key].seat)
click(b,'back'); click(b,'profiles')
local invalidSeat={enabled=true,coins=p.coins,bills=p.bills,seat={0,0,999,90}}
docs.badSeat={version=1,vehicles={['Vehicles/badseat.bus']=invalidSeat}}; disk[file]='badSeat'; click(b,'profile_import'); assert(not saved['drawer2:Vehicles/badseat.bus'])
local goodSeat={enabled=false,coins=p.coins,bills=p.bills,seat={0.1,1.2,2.3,45}}
docs.goodSeat={version=1,vehicles={['Vehicles/goodseat.bus']=goodSeat}}; disk[file]='goodSeat'; click(b,'profile_import'); assert(saved['drawer2:Vehicles/goodseat.bus'].seat[4]==45)
click(a,'revoke'); assert(not seatSitting and not seatCfg)
print('PASS: seat editor, native API mock, position/rotation, profile export/import, preserving drawer, restore and revocation in 3 billing modes.')
