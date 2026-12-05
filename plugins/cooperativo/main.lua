-- OpenOMSI Cooperativo V3-dev2.1 | native Rust UI; V2.7 session bridge retained.
-- The owner's game runs the BRL payment model and validates each release. Local drawer preview; owner remains authoritative.
local HUD_TROCO,HUD_RECEBIDO,HUD_ROLETA="coop_troco","coop_recebido","coop_roleta"
local hudSignature=nil
local PREFIX,PANEL='COOP20:','coop_panel'
local INFO_PANEL='coop_info_panel'
local mainMin,infoMin=false,false
local stats,lastStats,lastStatsTime=nil,nil,-100
local infoShown=false
local observedRemote,autoOpened=nil,false
local setupChoice=nil
local ownerCashReady,remoteCashReady=false,false
local startPendingAt=nil
local function nativePanel(id,model)
  if not omsi.ui or type(omsi.ui.coop_panel)~='function' then return false end
  local ok,err=omsi.ui.coop_panel(id,model)
  if not ok then omsi.log('Cooperativo V3 UI: '..tostring(err)) end
  return ok
end
local opened,locked=false,false
local incoming,outgoing,crew,driver=nil,nil,nil,nil
local page='home'
local serial,revision=0,0
local key,lastStatus,lastSync=nil,nil,-100
local ownedFile=nil
local state={}; local tickets,denoms={},{}
local catalogQueue={}
local remote={}; local selected=nil; local ticketPage,coinPage=1,1
local saleSent,saleSentAt=nil,nil; local nativeConfirmed=nil; local lastCollect=-100; local lastPanel=nil
local focusGeneration=0; local actions={}
local statusText=''; local lastReceipt=''
local lineKey, ownerFare, ownerLine=nil,nil,nil
local remoteFare,remoteLine=nil,nil
local ownerMode,remoteMode="BRL","BRL"
local ready=omsi.bus and type(omsi.bus.coop_cashdesk)=='function' and type(omsi.bus.coop_authorize)=='function' and type(omsi.bus.coop_coin)=='function' and type(omsi.bus.coop_clear_change)=='function' and type(omsi.bus.coop_driver)=='function' and type(omsi.bus.coop_peer_inside)=='function' and type(omsi.bus.coop_crew)=='function' and type(omsi.bus.coop_br_fare)=='function' and type(omsi.bus.coop_br_release)=='function' and type(omsi.bus.coop_payment_session)=='function'
local function paymentSession(enabled)
  return omsi.bus and type(omsi.bus.coop_payment_session)=='function' and omsi.bus.coop_payment_session(enabled)
end
local drawerNative=omsi.bus and type(omsi.bus.coop_drawer_set)=='function' and type(omsi.bus.coop_drawer_model)=='function' and type(omsi.bus.coop_drawer_origin)=='function' and type(omsi.bus.coop_drawer_click)=='function'
local drawerModel,drawerProfile,drawerGroup,drawerAxis,drawerStep=nil,nil,'coins',1,0.01
local meshNative=omsi.bus and type(omsi.bus.coop_mesh_action)=='function' and type(omsi.bus.coop_mesh_status)=='function'
local seatNative=omsi.bus and type(omsi.bus.coop_seat_origin)=='function' and type(omsi.bus.coop_seat_status)=='function' and type(omsi.bus.coop_seat_action)=='function'
local seatDraft,seatAxis,seatStep=nil,1,0.01
local seatSelecting=false
local drawerSelecting=false
local replacementNative=meshNative and type(omsi.bus.coop_mesh_drawer_key)=='function'
local meshRx,meshEpoch,meshLast,meshLastTime=nil,0,nil,-100
local seatPickNative=meshNative and type(omsi.bus.coop_mesh_seat_origin)=='function'
local function stopSeatPick()
  if (seatSelecting or drawerSelecting) and meshNative then omsi.bus.coop_mesh_action('stop') end
  seatSelecting=false; drawerSelecting=false
end
local function validSeat(v)
  if type(v)~='table' then return false end
  for i=1,4 do local n=v[i]; if type(n)~='number' or n~=n or math.abs(n)>(i==4 and 360 or 39) then return false end end
  return true
end
local function seatCopy(v) return {v[1],v[2],v[3],v[4]} end
local function seatApply(kind,v)
  return seatNative and validSeat(v) and omsi.bus.coop_seat_action(kind..','..string.format('%.4f,%.4f,%.4f,%.4f',v[1],v[2],v[3],v[4]))
end
local function drawerHide()
  stopSeatPick()
  if seatNative then omsi.bus.coop_seat_action('reset') end
  seatDraft=nil
  if drawerNative then omsi.bus.coop_drawer_set('') end
  if replacementNative then omsi.bus.coop_mesh_action('drawer_clear') end
  drawerModel,drawerProfile=nil,nil
end
local function drawerKey() return 'drawer2:'..tostring(drawerModel) end
local drawerSession={}
local function copyProfile(p)
  local function copy(g) return {g[1],g[2],g[3],g[4],g[5],g[6]} end
  return {enabled=p.enabled,coins=copy(p.coins),bills=copy(p.bills),seat=p.seat and seatCopy(p.seat) or nil,replacement=p.replacement}
end
local function validGroup(g)
    if type(g)~='table' then return false end
    for i=1,6 do local n=g[i]; if type(n)~='number' or n~=n or math.abs(n)>360 then return false end end
    return math.abs(g[1])<=40 and math.abs(g[2])<=40 and math.abs(g[3])<=40 and g[4]>=0 and g[4]<=0.5 and g[5]>=0.1 and g[5]<=3
  end
-- HF07: whole meshes remain compatible with HF06 profiles. Partial keys add the
-- original triangle ordinal and region radius (0 = connected island).
local function validMeshKey(k)
  if type(k)~='string' or #k>52 then return false end
  if k:match('^%d+,%d+,%x%x%x%x%x%x%x%x$') then return true end
  local seed,radius=k:match('^%d+,%d+,%x%x%x%x%x%x%x%x,(%d+),(%d+)$')
  seed,radius=tonumber(seed),tonumber(radius)
  return seed~=nil and seed<250000 and radius~=nil and (radius==0 or (radius>=10 and radius<=90))
end
local function validReplacement(k)
  if k==nil then return true end
  if type(k)~='string' or #k>55 then return false end
  local raw,flip=k:match('^(.*),([01])$')
  return flip~=nil and validMeshKey(raw)
end
local function validProfile(v)
  return type(v)=='table' and type(v.enabled)=='boolean' and validGroup(v.coins) and validGroup(v.bills) and (v.seat==nil or validSeat(v.seat)) and validReplacement(v.replacement)
end
local PROFILE_FILE='perfis_veiculos.json'
local PROFILE_PREFIX='drawer2:'
local profilePage,profileSource=1,nil
local function listProfiles()
  local out={}
  if omsi.storage and type(omsi.storage.all)=='function' then
    local ok,all=pcall(omsi.storage.all)
    if ok and type(all)=='table' then
      for k,v in pairs(all) do
        if type(k)=='string' and k:sub(1,#PROFILE_PREFIX)==PROFILE_PREFIX and validProfile(v) then
          out[k:sub(#PROFILE_PREFIX+1)]=copyProfile(v)
        end
      end
    end
  end
  for k,v in pairs(drawerSession) do if validProfile(v) then out[k:sub(#PROFILE_PREFIX+1)]=copyProfile(v) end end
  return out
end
local function profileTools()
  return omsi.storage and type(omsi.storage.all)=='function' and omsi.files and type(omsi.files.read)=='function' and type(omsi.files.write)=='function' and omsi.json and type(omsi.json.encode)=='function' and type(omsi.json.decode)=='function'
end
local function exportProfiles()
  if not profileTools() then return false,'API de arquivos indisponível.' end
  local profiles=listProfiles(); local count=0
  for _ in pairs(profiles) do count=count+1 end
  if count==0 then return false,'Nenhum perfil salvo para exportar.' end
  local ok,result,reason=pcall(function()
    return omsi.files.write(PROFILE_FILE,omsi.json.encode({version=1,vehicles=profiles},true))
  end)
  if not ok or not result then return false,'Falha ao exportar: '..tostring(ok and reason or result) end
  return true,tostring(count)..' perfil(is) exportado(s).'
end
local function importProfiles()
  if not profileTools() then return false,'API de arquivos indisponível.' end
  local ok,result=pcall(function()
    local raw=omsi.files.read(PROFILE_FILE)
    if type(raw)~='string' or #raw>1048576 then error('Arquivo ausente ou maior que 1 MB.',0) end
    local doc=omsi.json.decode(raw)
    if type(doc)~='table' or doc.version~=1 or type(doc.vehicles)~='table' then error('Formato de perfil inválido.',0) end
    local existing=listProfiles(); local pending={}; local total,skipped=0,0
    -- Validate the entire document before any write. Existing profiles always win.
    for model,v in pairs(doc.vehicles) do
      total=total+1
      if total>1000 or type(model)~='string' or #model==0 or #model>1024 or model:find('[%c]') or not validProfile(v) then error('Perfil inválido; nada foi importado.',0) end
      if existing[model] then skipped=skipped+1 else pending[model]=copyProfile(v) end
    end
    local imported=0
    for model,v in pairs(pending) do
      omsi.storage.set(PROFILE_PREFIX..model,v); drawerSession[PROFILE_PREFIX..model]=copyProfile(v); imported=imported+1
    end
    omsi.storage.save()
    if drawerModel and not drawerProfile and pending[drawerModel] then drawerProfile=copyProfile(pending[drawerModel]); if drawerProfile.seat then seatApply("configure",drawerProfile.seat) end end
    return tostring(imported)..' importado(s); '..tostring(skipped)..' existente(s) preservado(s).'
  end)
  return ok,tostring(result)
end
local function drawerSave()
  if drawerModel and drawerProfile then drawerSession[drawerKey()]=copyProfile(drawerProfile) end
  if omsi.storage and drawerModel and drawerProfile then
    local ok,err=pcall(function() omsi.storage.set(drawerKey(),copyProfile(drawerProfile)); omsi.storage.save() end)
    if not ok then omsi.log('Cooperativo: falha ao salvar gaveta: '..tostring(err)) end
    return ok
  end
  return false
end
-- Local edits/cache take precedence. Automatically read the same exported JSON format
-- for models not already in storage; never overwrite another profile on load.
local function fileProfile(model)
  if not omsi.files or type(omsi.files.read)~='function' or not omsi.json or type(omsi.json.decode)~='function' then return nil end
  local ok,v=pcall(function()
    local raw=omsi.files.read(PROFILE_FILE)
    if type(raw)~='string' or #raw>1048576 then return nil end
    local doc=omsi.json.decode(raw)
    if type(doc)~='table' or doc.version~=1 or type(doc.vehicles)~='table' then return nil end
    local p=doc.vehicles[model]
    if validProfile(p) then return copyProfile(p) end
    return nil
  end)
  if ok then return v end
end
local function drawerLoad()
  if not drawerNative or not driver then return end
  local model=omsi.bus.coop_drawer_model()
  if not model then if drawerModel then drawerHide() end; return end
  if model==drawerModel then return end
  drawerHide(); drawerModel=model
  local cached=drawerSession[drawerKey()]
  if cached then drawerProfile=copyProfile(cached); if drawerProfile.seat then seatApply("configure",drawerProfile.seat) end; return end
  if omsi.storage then
    local ok,v=pcall(omsi.storage.get,drawerKey())
    if ok and validProfile(v) then
      drawerProfile=copyProfile(v); drawerSession[drawerKey()]=copyProfile(v); if drawerProfile.seat then seatApply("configure",drawerProfile.seat) end
    elseif not ok then omsi.log('Cooperativo: falha ao ler gaveta: '..tostring(v)) end
  end
  if not drawerProfile then
    local v=fileProfile(model)
    if v then drawerProfile=v; drawerSession[drawerKey()]=copyProfile(v); if v.seat then seatApply('configure',v.seat) end end
  end
end
local function drawerDefault()
  local a=omsi.bus.coop_drawer_origin()
  if type(a)~='string' then return false end
  local x,y,z=a:match('^([^,]+),([^,]+),([^,]+)$'); x,y,z=tonumber(x),tonumber(y),tonumber(z)
  if not x or not y or not z then return false end
  local p={enabled=true,coins={x,y,z,0.01,0.7,90},bills={x-0.03,y-0.24,z,0.01,0.7,90},seat=drawerProfile and drawerProfile.seat or nil}
  if not validProfile(p) then return false end
  drawerProfile=p; return true
end
local function seatOrigin(picked)
  if not seatNative then return nil end
  local raw
  if picked then if seatPickNative then raw=omsi.bus.coop_mesh_seat_origin() end else raw=omsi.bus.coop_seat_origin() end
  if type(raw)~='string' then return nil end
  local a,b,c,d=raw:match('^([^,]+),([^,]+),([^,]+),([^,]+)$')
  local v={tonumber(a),tonumber(b),tonumber(c),tonumber(d)}
  return validSeat(v) and v or nil
end
local function drawerEnable()
  if not drawerProfile then return drawerDefault() end
  drawerProfile.enabled=true; return true
end
local function drawerRefresh()
  if not drawerNative then return end
  drawerLoad()
  if remoteMode~="BRL" or not driver or not drawerProfile or not drawerProfile.enabled then
    if replacementNative then omsi.bus.coop_mesh_action('drawer_clear') end
    omsi.bus.coop_drawer_set(''); return
  end
  if replacementNative then
    if drawerProfile.replacement then
      if not omsi.bus.coop_mesh_action('drawer_use,'..drawerProfile.replacement) then omsi.bus.coop_drawer_set('');return end
    else omsi.bus.coop_mesh_action('drawer_clear') end
  end
  local p=remote; local id=(remoteCashReady and page~='drawer' and page~='drawer_pick' and page~='meshes' and page~='seat' and p.busy and p.phase==5 and p.paid and p.pax and p.due and p.given and p.given<p.due and statusText~='Catraca liberada.') and p.pax or -1
  local fields={tostring(id)}
  for _,g in ipairs({drawerProfile.coins,drawerProfile.bills}) do for i=1,6 do fields[#fields+1]=string.format('%.4f',tonumber(g[i]) or 0) end end
  omsi.bus.coop_drawer_set(table.concat(fields,','))
end
local function cents(v)
  v=tonumber(v); if not v or v~=v or v<0 or v>1000000 then return nil end
  return math.floor(v*100+0.5)
end
local function money(v) return v and string.format('%.2f',v/100):gsub('%.',',') or '—' end
local ptTickets = {
  ['Fahrschein-Fahrer'] = 'Bilhete do motorista',
  ['Fahrschein'] = 'Bilhete normal',
  ['Fahrschein-Kurzstrecke'] = 'Bilhete de curta distância',
  ['Kurzstrecke'] = 'Bilhete de curta distância',
  ['Tageskarte'] = 'Bilhete diário',
  ['Fahrschein (Ermäßigungstarif)'] = 'Bilhete normal (tarifa reduzida)',
  ['Kurzstrecke (Ermäßigungstarif)'] = 'Bilhete de curta distância (tarifa reduzida)',
  ['Fahrschein-Kurzstrecke (Ermäßigungstarif)'] = 'Bilhete de curta distância (tarifa reduzida)',
}
local function ticketLabel(n)
  local raw = tostring(n or '')
  return ptTickets[raw] or raw
end

local function clean(s,n)
  s=tostring(s or ''):gsub('[\r\n|]', ' ')
  return #s<=(n or 65) and s or ''
end
local function notice(s) omsi.ui.toast(s,{title='Cooperativo',seconds=4,icon='directions_bus'}) end
local function peer(id)
  if not omsi.lan.active() then return nil end
  for _,p in ipairs(omsi.lan.players()) do if p.id==id then return p end end
end
local function name(id) local p=peer(id); return p and tostring(p.name or id) or tostring(id) end
local function send(s,kind,value)
  if not s or not peer(s.id) then return false end
  local msg=PREFIX..kind..':'..s.token..':'..(value or '')
  if #msg>120 then return false end
  return omsi.lan.send(s.id,msg)
end
-- The whole snapshot is committed only when every fragment arrives. Refresh after packet loss.
local function syncMeshes(force)
  if not driver or not meshNative or type(omsi.bus.coop_mesh_export)~='function' then return end
  local data=omsi.bus.coop_mesh_export(); if type(data)~='string' then return end
  local now=omsi.time()
  if not force and data==meshLast and now-meshLastTime<4 then return end
  local entries={}; for k in data:gmatch('[^;]+') do entries[#entries+1]=k end
  if #entries>65 then return end
  meshEpoch=meshEpoch+1; local n=#entries
  local ok=true
  if n==0 then ok=send(driver,'MESH',meshEpoch..',0,0,')
  else for i,k in ipairs(entries) do if not send(driver,'MESH',meshEpoch..','..i..','..n..','..k) then ok=false; break end end end
  if ok then meshLast=data; meshLastTime=now end
end
local function receiveMeshes(val)
  if type(omsi.bus.coop_mesh_import)~='function' then return end
  local e,i,n,k=val:match('^(%d+),(%d+),(%d+),(.*)$'); e,i,n=tonumber(e),tonumber(i),tonumber(n)
  if not e or e<1 or e>2147483647 or not n or n>65 or not i or i>n or (n==0 and (i~=0 or k~='')) or (n>0 and (i<1 or not (validMeshKey(k) or (k:sub(1,1)=='R' and #k>1 and validReplacement(k:sub(2)))))) then return end
  if meshRx and e<meshRx.epoch then return end
  if not meshRx or e>meshRx.epoch then meshRx={epoch=e,n=n,items={},count=0,done=false} end
  if meshRx.done or meshRx.n~=n then return end
  if n>0 and not meshRx.items[i] then meshRx.items[i]=k;meshRx.count=meshRx.count+1 end
  if meshRx.count==n then
    meshRx.done=true
    if not omsi.bus.coop_mesh_import(crew.id,table.concat(meshRx.items,';')) then notice('Meshes não sincronizadas: confira se os modelos são iguais.') end
  end
end
local function same(s,id,token) return s and s.id==id and s.token==token end
local function ownBus()
  local i=omsi.info(); return not i.on_foot and omsi.bus.file() or nil
end
local function detect()
  if not ready or not omsi.lan.active() then return nil,nil end
  local id=omsi.bus.coop_driver()
  if id and peer(id) then return 'passenger',id end
  if ownBus() then return 'owner',nil end
  return nil,nil
end
local function sound() omsi.audio.play('roleta.wav',{volume=0.65}) end
local function beep() omsi.audio.play('catraca.wav',{volume=0.65}) end
-- Stable tariff per map and scheduled line. No active duty: R$ 5,60.
local function tariff()
  local i=omsi.info(); local map=tostring(i.map or '')
  local line=tostring(i.line or ''):match('^%s*(.-)%s*$')
  local k=map..'|'..line
  if k==lineKey and ownerFare then return k,ownerFare,ownerLine end
  if line=='' then return k,560,'Sem linha' end
  local hash=0; for j=1,#k do hash=(hash*31+k:byte(j))%49 end
  return k,400+hash*10,clean(line,40)
end
local function setFare(mode,fare)
  if mode=='PHYSICAL' then
    return type(omsi.bus.coop_br_physical_fare)=='function' and omsi.bus.coop_br_physical_fare(fare)
  end
  return omsi.bus.coop_br_fare(mode=='BRL' and fare or 0)
end
local function decodeMode(v)
  if v=='NATIVE' or v=='PHYSICAL' then return v end
  return 'BRL'
end
local function refreshFare(force)
  if not crew then return false end
  if ownerMode=="NATIVE" then return true end
  local k,f,l=tariff()
  local desk=omsi.bus.coop_cashdesk()
  if k~=lineKey or force or type(desk)~='table' or desk.currency~='BRL' then
    if not setFare(ownerMode,f) then return false end
    lineKey,ownerFare,ownerLine=k,f,l
    send(crew,'FARE',f..','..l)
  end
  return true
end
local function resetRemote()
  paymentSession(false)
  if meshNative then omsi.bus.coop_mesh_action('reset') end
  meshLast=nil; meshLastTime=-100; meshEpoch=0
  drawerHide()
  remote={}; tickets={}; denoms={}; selected=nil; ticketPage=1; coinPage=1
  stats=nil; infoMin=false; mainMin=false; setupChoice=nil; remoteCashReady=false; startPendingAt=nil
  statusText=''; lastReceipt=''; remoteFare,remoteLine=nil,nil; remoteMode='BRL'
end
local function leave()
  if driver then send(driver,'LEAVE') end
  if outgoing then send(outgoing,'LEAVE') end
  driver,outgoing=nil,nil; page='home'; resetRemote()
end
local function revoke(reason)
  if crew then
    if ready and ownerCashReady then omsi.bus.coop_br_fare(0) end
    if ready and omsi.bus.coop_crew()==crew.id then omsi.bus.coop_authorize(crew.id,false) end
    paymentSession(false)
    send(crew,'REVOKE',reason or 'Cooperativo encerrado')
  end
  meshRx=nil
  crew=nil; ownedFile=nil; key=nil; state={}; catalogQueue={}; saleSent=nil; lastStatus=nil; ownerCashReady=false
  lastStats=nil; lastStatsTime=-100
  lineKey,ownerFare,ownerLine=nil,nil,nil; ownerMode="BRL"
end
local function authorized()
  return crew and peer(crew.id) and ownBus()==ownedFile and omsi.bus.coop_crew()==crew.id and omsi.bus.coop_peer_inside(crew.id)
end
local function hideCashHud()
  if hudSignature then
    omsi.ui.remove(HUD_TROCO); omsi.ui.remove(HUD_RECEBIDO); omsi.ui.remove(HUD_ROLETA)
    hudSignature=nil
  end
end
local function close()
  stopSeatPick()
  hideCashHud()
  opened=false; autoOpened=false; lastPanel=nil; focusGeneration=focusGeneration+1
  omsi.ui.remove(PANEL); omsi.ui.remove(INFO_PANEL); infoShown=false; omsi.ui.focus(false)
end
local function current()
  local d=omsi.bus.coop_cashdesk()
  if type(d)~='table' then state={}; return nil end
  local k=d.busy and d.passenger and tostring(d.passenger) or (d.busy and 'busy' or '')
  if k~=key then key=k; revision=revision+1; saleSent=nil; nativeConfirmed=nil; lastStatus=nil end
  state=d; return d
end
local function confirmNative()
  if ownerMode=='NATIVE' and saleSent==revision and nativeConfirmed~=revision then
    nativeConfirmed=revision; beep(); send(crew,'NRELEASED',tostring(revision))
  end
end
local function sendState(force)
  if not crew or not ownerCashReady then return end
  local d=current()
  if not d then return end
  if d.busy and d.phase and d.phase>=6 then confirmNative() end
  local function num(v) return tostring(v or -1) end
  local val=table.concat({revision,num(d.phase),num(d.passenger),num(d.ticket_index),num(cents(d.price)),num(cents(d.received)),num(cents(d.change_required)),num(cents(d.change_given)),d.busy and '1' or '0',d.payment_on_desk and '1' or '0',clean(d.name,45)},',')
  if #PREFIX+#'DESK:'+#crew.token+1+#val>120 then val=table.concat({revision,num(d.phase),num(d.passenger),num(d.ticket_index),num(cents(d.price)),num(cents(d.received)),num(cents(d.change_required)),num(cents(d.change_given)),d.busy and '1' or '0',d.payment_on_desk and '1' or '0',''},',') end
  if val~=lastStatus then omsi.log('Cooperativo caixa: '..val) end
  if force or val~=lastStatus or omsi.time()-lastSync>1.5 then
    if send(crew,'DESK',val) then lastStatus=val; lastSync=omsi.time() end
  end
end
local function sendStats(force)
  if not authorized() then return end
  local i=omsi.info() or {}
  local function count(v) local n=tonumber(v); return n and n>=0 and n<=10000 and tostring(math.floor(n)) or '-1' end
  local stop=tostring(i.next_stop or ''):gsub('[%c|]',' ')
  -- Keep a UTF-8 boundary and the existing 120-byte packet budget.
  if #stop>54 then
    local cut=55
    while cut>1 and (stop:byte(cut) or 0)>=128 and (stop:byte(cut) or 0)<192 do cut=cut-1 end
    stop=stop:sub(1,cut-1)
  end
  local v=count(i.passengers)..','..count(i.passenger_capacity)..','..stop
  local now=omsi.time()
  if force or v~=lastStats or now-lastStatsTime>=1.5 then
    if send(crew,'STATS',v) then lastStats=v; lastStatsTime=now end
  end
end
local function queueCatalog()
  if not crew or not ownerCashReady then return end
  catalogQueue={}
  send(crew,'MODE',ownerMode)
  send(crew,'CATRESET'); sendStats(true)
  if ownerFare then send(crew,'FARE',ownerFare..','..ownerLine) end
  local d=omsi.bus.coop_cashdesk()
  if type(d)=='table' then
    for _,v in ipairs(d.denominations or {}) do
      local val=cents(v.value)
      if val and val>0 then catalogQueue[#catalogQueue+1]={'DEN',tostring(v.index)..','..val} end
    end
    catalogQueue[#catalogQueue+1]={'CUR',clean(d.currency,20)}
  end
end
-- The driver grants permission first; only a choice from that same passenger
-- can commit a mode. No payment/session is enabled before the final choice.
local function acceptChoice(req,mode)
  local role=detect()
  if incoming~=req or not req.offered or role~='owner' or locked or crew or ownBus()~=req.bus or not peer(req.id) or not omsi.bus.coop_peer_inside(req.id) then return end
  if mode~='BRL' and mode~='PHYSICAL' and mode~='NATIVE' then return end
  if mode=='PHYSICAL' and not req.physical then return end
  if not omsi.bus.coop_authorize(req.id,true) then
    send(req,'DENY','Autorização nativa recusada: confira o embarque e o cobrador atual.'); incoming=nil; notice('Autorização nativa recusada.'); return
  end
  meshRx=nil
  crew=req; ownedFile=ownBus(); incoming=nil; key=nil; saleSent=nil; lastStatus=nil
  ownerMode=mode; ownerCashReady=false
  if mode=='BRL' then
    if not send(crew,'ACCEPT',mode) then revoke('Falha de comunicação'); return end
    sendStats(true); notice('Cobrador autorizado para configurar a gaveta.'); return
  end
  local k,f,l=tariff()
  if not setFare(mode,f) then
    omsi.bus.coop_authorize(req.id,false); crew=nil; ownedFile=nil; send(req,'DENY','Caixa ocupado ou indisponível na cabine; confira sim_thread.')
    notice('Caixa ocupado, cabine sem ponto de venda ou simulação em thread ativa.'); return
  end
  ownerCashReady=true
  paymentSession(true)
  if mode~='NATIVE' then lineKey,ownerFare,ownerLine=k,f,l else lineKey,ownerFare,ownerLine=nil,nil,nil end
  if not send(crew,'ACCEPT',mode) then revoke('Falha de comunicação'); return end
  queueCatalog(); sendState(true); notice('Cobrador autorizado.')
end
-- Authorization is independent of the sale point, and editors require only the native crew grant.
local function startVirtual(point)
  if not authorized() or ownerMode~='BRL' then return end
  if not ownerCashReady then
    local k,f,l=tariff()
    if type(omsi.bus.coop_br_point)~='function' or not omsi.bus.coop_br_point(point or '') then
      local why='Ponto virtual inválido: confira caminhos das entradas, posição da gaveta e sim_thread.'
      send(crew,'SETUPFAIL',why); notice(why); return
    end
    if not setFare('BRL',f) then
      omsi.bus.coop_br_fare(0)
      local d=omsi.bus.coop_cashdesk()
      local why=type(d)=='table' and d.busy and 'Caixa ocupado. Finalize o atendimento atual.' or 'Caixa indisponível: confira sim_thread e se há outro atendimento.'
      send(crew,'SETUPFAIL',why); notice(why); return
    end
    ownerCashReady=true; lineKey,ownerFare,ownerLine=k,f,l
    paymentSession(true)
  end
  send(crew,'READY'); queueCatalog(); sendState(true)
end
local function collect()
  if not authorized() or omsi.time()-lastCollect<0.75 then return end
  local d=current()
  if d and not d.busy and d.payment_on_desk then
    lastCollect=omsi.time()
    omsi.bus.action('change_take') -- safe now: the passenger has already left the desk
  end
end
local function fail(s) send(crew,'FAIL',s); sendState(true) end
local function actionFor(kind,val)
  if not authorized() or not ownerCashReady then return end
  if kind=='NTAKE' then
    local d=current()
    if ownerMode~='NATIVE' or tonumber(val)~=revision or not d or d.busy or not d.payment_on_desk then fail('Recolha o dinheiro após o atendimento.'); return end
    omsi.bus.action('change_take'); sendState(true); return
  end
  local rid,arg=val:match('^(%d+),?(%d*)$'); rid,arg=tonumber(rid),tonumber(arg)
  local d=current()
  if not d or rid~=revision or not d.busy or not d.passenger then fail('Pedido alterado; aguarde o caixa.'); return end
  if kind=='COIN' then
    if not arg or not omsi.bus.coop_coin(d.passenger,arg) then fail('Moeda recusada pelo caixa. Confira o troco.'); return end
  elseif kind=='CLEAR' then
    if not omsi.bus.coop_clear_change(d.passenger) then fail('Não é possível limpar o troco agora.'); return end
  elseif kind=='NTICKET' then
    if ownerMode~='NATIVE' or d.phase~=5 then fail('Bilhete não disponível.'); return end
    if saleSent==revision then return end
    local due,given=cents(d.change_required),cents(d.change_given)
    if due==nil or given==nil or due~=given then fail('Complete ou limpe o troco antes de entregar o bilhete.'); return end
    if not omsi.bus.action('ticket_give') then fail('Comando original indisponível.'); return end
    saleSent=revision; saleSentAt=omsi.time()
    -- Wait until the simulator advances the passenger or reports the sale.
    -- The ticket itself is handled by the original simulator.
  elseif kind=='RELEASE' then
    if ownerMode=='NATIVE' then fail('No modo original, entregue o ticket pelos comandos do ônibus.'); return end
    if d.phase~=5 or saleSent==revision then fail('Catraca ainda não disponível.'); return end
    local due,given=cents(d.change_required),cents(d.change_given)
    if not due or not given or due~=given then fail('Complete o troco antes de liberar a catraca.'); return end
    if not omsi.bus.coop_br_release(d.passenger) then fail('Liberação recusada pelo simulador.'); return end
    saleSent=revision; saleSentAt=omsi.time()
    beep(); send(crew,'RELEASED',money(cents(d.price)))
  end
  sendState(true)
end
-- UI presentation is now built by Rust. Lua passes semantic session values/actions only.
local function hideInfo()
  if infoShown then omsi.ui.remove(INFO_PANEL); infoShown=false end
end
local function renderInfoPanel(role,id,sw,sh)
  if not driver or role~='passenger' or id~=driver.id then hideInfo(); return end
  local fresh=stats and omsi.time()-stats.at<=6
  local function number(n) return n and n>=0 and string.format('%02d',n) or '—' end
  local count=number(fresh and stats.pax or nil)..'/'..number(fresh and stats.cap or nil)
  local stop=fresh and stats.stop or '—'
  actions.info_min=function() infoMin=true end
  actions.info_restore=function() infoMin=false end
  if nativePanel(INFO_PANEL,{mode=infoMin and 'info_mini' or 'info',count=count,stop=stop,x=math.floor(sw*0.13),y=math.floor(sh*0.16)}) then infoShown=true end
end
local function cashHud(r,sw,sh)
  local native=remoteMode=='NATIVE'
  local activePhase=r.phase==5 or (native and r.phase==7)
  if not driver or not remoteCashReady or (page~='tickets' and page~='home') or not r.busy or r.paid==nil or not activePhase or statusText=='Catraca liberada.' then
    hideCashHud(); return
  end
  local canRelease=r.phase==5 and r.due~=nil and r.given~=nil and r.given==r.due
  local canClear=r.given~=nil and r.given>0
  if canRelease then
    actions.release=function()
      local p=remote
      if driver and p.rev==r.rev and p.busy and p.phase==5 and p.due~=nil and p.given==p.due and statusText~='Catraca liberada.' then send(driver,native and 'NTICKET' or 'RELEASE',p.rev) end
    end
  end
  if canClear then
    actions.nclear=function()
      local p=remote
      if driver and p.rev==r.rev and p.busy and (p.phase==5 or (native and p.phase==7)) and p.given and p.given>0 then send(driver,'CLEAR',p.rev) end
    end
  end
  local currency=native and (r.currency or '') or 'R$'
  local sig=table.concat({sw,sh,remoteMode or '',currency,r.rev or -1,r.phase or -1,money(r.paid),money(r.due),money(r.given),tostring(canRelease),tostring(canClear)},':')
  if sig==hudSignature then return end
  if nativePanel(HUD_ROLETA,{mode='cash',x=math.max(-245,-sw*0.26),y=0,width=155,currency=currency,paid=money(r.paid),due=money(r.due),given=money(r.given),clear=canClear,release=canRelease}) then
    hudSignature=sig
  else hideCashHud() end
end
local function render()
  if not opened then hideCashHud(); hideInfo(); return end
  actions={}; local c={}
  local function text(s,bold) c[#c+1]={type='text',text=s,size=12,weight=bold and 'bold' or nil} end
  local function button(id,label,fn) actions[id]=fn; c[#c+1]={type='button',id=id,text=label} end
  local function row(items)
    local r={type='row',gap=2,children={}}
    for _,v in ipairs(items) do actions[v[1]]=v[3]; r.children[#r.children+1]={type='button',id=v[1],text=v[2],grow=true} end
    c[#c+1]=r
  end
  -- Inline fallback controls, no additional navigation or selection-mode menu.
  local function regionControls(mesh,canAdjust)
    if not mesh or mesh=='' then return end
    if mesh:find(' [regiao ',1,true) then
      text('Região automática: confira a peça inteira no contorno verde.')
      row({{'mesh_reduce','− Área',function() if not omsi.bus.coop_mesh_action('reduce') then notice('Área mínima ou sem faces selecionáveis.') end end},{'mesh_expand','+ Área',function() if not omsi.bus.coop_mesh_action('expand') then notice('Área máxima ou sem faces selecionáveis.') end end}})
    elseif canAdjust then
      button('mesh_region','Ajustar região',function() if not omsi.bus.coop_mesh_action('region') then notice('Não foi possível isolar esta região; tente clicar em outra face.') end end)
    end
  end
  local sw,sh=omsi.ui.screen(); sw,sh=tonumber(sw) or 960,tonumber(sh) or 540
  local small=sh<800
  local role,id=detect()
  if type(omsi.ui.coop_panel)~='function' then
    omsi.ui.set(PANEL,{anchor='top_left',x=10,y=10,width=300,children={{type='text',text='V3: instale o executável correspondente.'}}})
    return
  end
  cashHud(remote,sw,sh)
  renderInfoPanel(role,id,sw,sh)
  local width=math.min(350,math.max(240,math.floor(sw*0.34)))
  local function compact(mode,extra)
    local model=extra or {}; model.mode=mode; model.width=(mode=='mini' and 230 or (mode=='drawer_choice' or mode=='currency_choice') and 230 or width)
    local sig=mode..':'..tostring(model.width)..':'..tostring(model.name or '')..':'..tostring(model.physical)
    if lastPanel~=sig and nativePanel(PANEL,model) then lastPanel=sig end
  end
  actions.main_min=function() stopSeatPick(); mainMin=true end
  actions.restore_main=function() mainMin=false end
  if mainMin then compact('mini'); return end
  if outgoing and setupChoice and role=='passenger' and id==outgoing.id then
    local function choose(mode)
      if not outgoing or outgoing.chosen then return end
      if send(outgoing,'CHOOSE',mode) then outgoing.chosen=mode; setupChoice='waiting' end
    end
    if setupChoice=='drawer' then
      actions.choose_virtual=function() choose('BRL') end
      actions.choose_car=function() setupChoice='currency' end
      compact('drawer_choice'); return
    elseif setupChoice=='currency' then
      if outgoing.physical then actions.choose_real=function() choose('PHYSICAL') end end
      actions.choose_map=function() choose('NATIVE') end
      compact('currency_choice',{physical=outgoing.physical}); return
    end
  end
  if ready and omsi.lan.active() and page=='home' and role=='owner' and incoming and incoming.offered then
    actions.revoke=function() if incoming and incoming.offered then send(incoming,'DENY'); incoming=nil end end
    compact('owner'); return
  end
  if ready and omsi.lan.active() and page=='home' and role=='owner' and crew and not incoming then
    actions.revoke=function() revoke('Removido pelo motorista') end
    compact('owner'); return
  end
  if ready and omsi.lan.active() and page=='home' and role=='passenger' and not driver and not outgoing and not crew then
    actions.request=function()
      local rr,now=detect(); if rr~='passenger' or now~=id then return end
      serial=serial+1; local req={id=id,token=tostring(math.floor(omsi.time()*1000))..'_'..serial}
      if send(req,'REQUEST') then outgoing=req end
    end
    compact('request',{name=name(id)}); return
  end
  text('Cooperativo V3',true)
  if not ready then text('Este plugin requer o executável Cooperativo.'); text('Nenhuma ação foi ativada.')
  elseif not omsi.lan.active() then text('Entre no multiplayer.')
  elseif page=='seat' and driver and seatNative and drawerModel then
    text('Configurar assento do cobrador',true)
    text('Aproxime-se do banco. Z é a altura do quadril.')
    if seatPickNative then
      if seatSelecting then
        text('Clique na parte do assento onde vai sentar. Contorno verde = selecionado.')
        local raw=omsi.bus.coop_mesh_status() or '0|'
        local mesh=raw:match('^%d+|(.*)$')
        if mesh and mesh~='' then
          text(mesh:match('[^/\\]+$') or mesh,true)
          local canUse=seatOrigin(true)~=nil
          regionControls(mesh,not canUse)
          button('seat_confirm_mesh','Usar assento selecionado',function()
            local v=seatOrigin(true)
            if v and seatApply('configure',v) then seatDraft=v; stopSeatPick()
            else notice('Selecione a almofada ou um assento individual perto do caminho da cabine.') end
          end)
        end
        button('seat_cancel_mesh','Cancelar seleção',stopSeatPick)
      else
        button('seat_select_mesh','Selecionar assento no ônibus',function()
          if omsi.bus.coop_mesh_action('seat_start') then seatSelecting=true else notice('Seleção indisponível.') end
        end)
      end
    end
    button('seat_origin','Utilizar minha posição atual',function()
      local v=seatOrigin(); if v and seatApply('configure',v) then seatDraft=v; stopSeatPick() else notice('Fique em pé dentro do ônibus ou no assento personalizado.') end
    end)
    if seatDraft and not seatSelecting then
      local names={'X lateral','Y profundidade','Z altura','Rotação Z'}
      row({{'sa1','X',function() seatAxis=1 end},{'sa2','Y',function() seatAxis=2 end},{'sa3','Z',function() seatAxis=3 end},{'sa4','Rot',function() seatAxis=4 end}})
      row({{'ss1','Lento',function() seatStep=0.001 end},{'ss2','Normal',function() seatStep=0.01 end},{'ss3','Rápido',function() seatStep=0.1 end}})
      text(string.format('%s: %.3f | passo %.3f',names[seatAxis],seatDraft[seatAxis],seatStep*(seatAxis==4 and 100 or 1)),true)
      local function move(sign)
        local v=seatCopy(seatDraft); local lim=seatAxis==4 and 360 or 39
        v[seatAxis]=math.max(-lim,math.min(lim,v[seatAxis]+sign*seatStep*(seatAxis==4 and 100 or 1)))
        if seatApply('configure',v) then seatDraft=v else notice('Posição recusada; mantenha o assento próximo ao caminho da cabine.') end
      end
      row({{'sm','−',function() move(-1) end},{'sp','+',function() move(1) end}})
      text(string.format('X %.3f | Y %.3f | Z %.3f | Rot %.1f',seatDraft[1],seatDraft[2],seatDraft[3],seatDraft[4]))
      if omsi.bus.coop_seat_status()=='sitting' then button('seat_stand','Levantar (G)',function() omsi.bus.coop_seat_action('stand') end)
      else button('seat_sit','Sentar (G)',function() if not seatApply('sit',seatDraft) then notice('Aproxime-se do assento e tente novamente.') end end) end
      button('seat_save','Salvar assento por veículo',function()
        if not seatApply('configure',seatDraft) then notice('Assento indisponível.'); return end
        if not drawerProfile then if not drawerDefault() then notice('Não foi possível obter a posição do jogador.'); return end; drawerProfile.enabled=false end
        drawerProfile.seat=seatCopy(seatDraft); notice(drawerSave() and 'Assento salvo.' or 'Assento ativo; falha ao salvar.')
      end)
    end
    button('seat_remove','Desativar e apagar assento salvo',function()
      stopSeatPick(); omsi.bus.coop_seat_action('reset'); seatDraft=nil
      if drawerProfile and drawerProfile.seat then drawerProfile.seat=nil; drawerSave() end
    end)
  elseif page=='meshes' and driver and meshNative then
    text('Remover mesh (temporário)',true)
    local raw=omsi.bus.coop_mesh_status() or '0|'
    local n,mesh=raw:match('^(%d+)|(.*)$'); n=tonumber(n) or 0
    text('Clique na peça. Ilhas geométricas são detectadas automaticamente.')
    text('Ocultadas: '..n)
    if mesh and mesh~='' then
      text(mesh:match('[^/\\]+$') or mesh,true)
      regionControls(mesh,true)
      button('mesh_confirm','Confirmar remoção',function() if not omsi.bus.coop_mesh_action('confirm') then notice('Selecione uma mesh válida.') else syncMeshes(true) end end)
      button('mesh_cancel','Cancelar seleção',function() omsi.bus.coop_mesh_action('cancel') end)
    end
    if n>0 then
      button('mesh_undo','Desfazer última remoção',function() if omsi.bus.coop_mesh_action('undo') then syncMeshes(true) end end)
      button('mesh_restore','Restaurar todas',function() if omsi.bus.coop_mesh_action('restore') then syncMeshes(true) end end)
    end
    text('Ocultação visual para motorista e cobrador. Arquivos e colisões intactos.')
  elseif page=='profiles' and driver and drawerNative and drawerModel then
    text('Perfis de veículos',true)
    text(drawerModel:match('[^/]+$') or drawerModel)
    text(drawerProfile and 'Perfil atual disponível.' or 'Sem perfil para este ônibus.')
    if drawerProfile then
      button('profile_save','Salvar perfil atual',function() notice(drawerSave() and 'Perfil salvo.' or 'Não foi possível salvar.') end)
    end
    if profileTools() then
      button('profile_export','Exportar perfis JSON',function() local _,msg=exportProfiles(); notice(msg) end)
      button('profile_import','Importar JSON (sem sobrescrever)',function() local _,msg=importProfiles(); notice(msg); drawerRefresh() end)
      if type(omsi.files.dir)=='function' then text(omsi.files.dir()..'/'..PROFILE_FILE) end
    else text('Exportação JSON indisponível nesta API.') end
    local profiles=listProfiles(); local names={}
    for model in pairs(profiles) do if model~=drawerModel then names[#names+1]=model end end
    table.sort(names); local per=small and 3 or 5; local pages=math.max(1,math.ceil(#names/per)); profilePage=math.max(1,math.min(profilePage,pages))
    if #names>0 then text('Copiar perfil de outro ônibus:',true) end
    for i=(profilePage-1)*per+1,math.min(profilePage*per,#names) do
      local model=names[i]; local name=model:match('[^/]+$') or model
      button('profile_copy'..i,name,function() profileSource=model; page='profile_confirm' end)
    end
    if pages>1 then row({{'pprev','‹',function() profilePage=math.max(1,profilePage-1) end},{'pnext',profilePage..'/'..pages..' ›',function() profilePage=math.min(pages,profilePage+1) end}}) end
  elseif page=='profile_confirm' and driver and drawerNative and drawerModel then
    local source=profileSource and listProfiles()[profileSource]
    text('Copiar perfil de gaveta',true)
    text(tostring(profileSource or '—'))
    text('Revise as posições no setup. O perfil salvo só muda ao salvar.')
    if source then button('profile_apply','Aplicar e ajustar',function() if source.replacement then local prev=drawerProfile;if not drawerDefault() then drawerProfile=prev;notice('Fique dentro do ônibus para ajustar o perfil de outro modelo.');return end;drawerProfile.seat=source.seat and seatCopy(source.seat) or nil else drawerProfile=copyProfile(source) end; drawerProfile.replacement=nil; if drawerProfile.seat then seatApply('configure',drawerProfile.seat) elseif seatNative then omsi.bus.coop_seat_action('reset') end; if remoteMode=='BRL' then drawerProfile.enabled=true; page='drawer' else drawerSave(); page='profiles' end; drawerRefresh() end) end
    button('profile_cancel','Cancelar',function() profileSource=nil; page='profiles' end)
  elseif page=='drawer_pick' and driver and replacementNative and not remoteCashReady then
    text('Selecione a gaveta original',true)
    text('Clique na caixa. Se estiver vinculada, a parte é isolada automaticamente.')
    local raw=omsi.bus.coop_mesh_status() or '0|';local _,mesh=raw:match('^(%d+)|(.*)$')
    local k=omsi.bus.coop_mesh_drawer_key()
    if mesh and mesh~='' then text(mesh);regionControls(mesh,not k) end
    if k then button('drawer_confirm','Substituir gaveta',function()
      if not omsi.bus.coop_mesh_action('drawer_use,'..k) then notice('Gaveta inválida.');return end
      if not drawerProfile and not drawerDefault() then drawerProfile={enabled=false,coins={0,0,0,0.01,0.7,90},bills={0,0,0,0.01,0.7,90}} end
      drawerProfile.replacement=k;drawerProfile.enabled=true;stopSeatPick();page='drawer';drawerRefresh();syncMeshes(true)
    end) elseif mesh and mesh~='' then text('Ainda não foi possível calcular o encaixe. Ajuste a região ou clique em outra face.') end
    button('drawer_manual','Instalar manualmente (sem substituir)',function()
      stopSeatPick();if drawerDefault() then page='drawer';drawerRefresh();syncMeshes(true) else page='home';notice('Posição indisponível.') end
    end)
  elseif page=='drawer' and driver and drawerNative and drawerProfile then
    text('Setup da gaveta virtual',true)
    if drawerProfile.replacement then
      text('Moedas e cédulas encaixadas na caixa selecionada.')
      if not remoteCashReady then
        button('drawer_flip','Girar gaveta 180°',function()
          local k=drawerProfile.replacement;drawerProfile.replacement=k:sub(1,-2)..(k:sub(-1)=='0' and '1' or '0');drawerRefresh();syncMeshes(true)
        end)
        button('drawer_reselect','Selecionar outra gaveta',function() if omsi.bus.coop_mesh_action('drawer_start') then drawerSelecting=true;page='drawer_pick' end end)
        button('drawer_original','Restaurar gaveta original',function()
          drawerProfile.replacement=nil;drawerProfile.enabled=false;drawerSave();drawerRefresh();syncMeshes(true);page='home'
        end)
      else text('Encerre a sessão para alterar a posição do caixa.') end
      button('dsave','Salvar e concluir',function() local ok=drawerSave();page=remoteCashReady and 'tickets' or 'home';notice(ok and 'Gaveta salva.' or 'Falha ao salvar.');drawerRefresh();syncMeshes(true) end)
    else
    text('Cédulas em pé, paralelas às moedas. Ajuste na superfície do ônibus.')
    if replacementNative and not remoteCashReady then button('drawer_pick_existing','Substituir gaveta original',function() if omsi.bus.coop_mesh_action('drawer_start') then drawerSelecting=true;page='drawer_pick' end end) end
    row({{'dgcoins',drawerGroup=='coins' and '[Moedas]' or 'Moedas',function() drawerGroup='coins' end},{'dgbills',drawerGroup=='bills' and '[Cédulas]' or 'Cédulas',function() drawerGroup='bills' end}})
    local g=drawerProfile[drawerGroup]; local labels={'X lateral','Y profundidade','Z altura','Gap','Scale','Rotação Z'}
    row({{'da1','X',function() drawerAxis=1 end},{'da2','Y',function() drawerAxis=2 end},{'da3','Z',function() drawerAxis=3 end}})
    row({{'da4','Gap',function() drawerAxis=4 end},{'da5','Scale',function() drawerAxis=5 end},{'da6','Rot',function() drawerAxis=6 end}})
    text(string.format('%s: %.3f | passo %.3f',labels[drawerAxis],g[drawerAxis],drawerAxis==6 and drawerStep*100 or drawerStep),true)
    row({{'ds1','Lento',function() drawerStep=0.001 end},{'ds2','Normal',function() drawerStep=0.01 end},{'ds3','Rápido',function() drawerStep=0.10 end}})
    local function move(sign)
      local i=drawerAxis; local delta=i==6 and drawerStep*100 or drawerStep
      local lo,hi=-40,40; if i==4 then lo,hi=0,0.5 elseif i==5 then lo,hi=0.1,3 elseif i==6 then lo,hi=-360,360 end
      g[i]=math.max(lo,math.min(hi,g[i]+sign*delta)); drawerRefresh()
    end
    row({{'dm','−',function() move(-1) end},{'dp','+',function() move(1) end}})
    text(string.format('X %.3f | Y %.3f | Z %.3f',g[1],g[2],g[3]))
    text(string.format('Gap %.3f | Scale %.3f | Rot %.1f',g[4],g[5],g[6]))
    button('dreset','Reposicionar perto de mim',function() if drawerDefault() then drawerRefresh() else notice('Fique dentro do ônibus, próximo ao balcão.') end end)
    button('dsave','Salvar e concluir',function() local ok=drawerSave(); page=remoteCashReady and 'tickets' or 'home'; notice(ok and 'Gaveta salva.' or 'Gaveta ativa, não foi possível salvar.'); drawerRefresh() end)
    button('doff','Desativar gaveta',function() drawerProfile.enabled=false; drawerSave(); page='home'; drawerRefresh();syncMeshes(true) end)
    end
  elseif page=='tickets' and driver and remoteMode=='NATIVE' then
    local r=remote
    text('Bilhetagem original do OMSI',true)
    text('Moeda: '..(r.currency or '—'))
    text(r.busy and 'Passageiro no caixa' or 'Aguardando próximo passageiro',true)
    if r.busy then
      if r.label and r.label~='' then text('Bilhete: '..ticketLabel(r.label)) end
      text('Tarifa: '..money(r.price))
      if r.paid~=nil and (r.phase==5 or r.phase==7) then
        if r.due and r.due>0 then
          text('Troco pelo menu (valores do mapa)')
          local ids={}; for idx in pairs(denoms) do ids[#ids+1]=idx end; table.sort(ids,function(a,b) return denoms[a]==denoms[b] and a<b or denoms[a]<denoms[b] end)
          local per=small and 8 or 12; local pages=math.max(1,math.ceil(#ids/per)); coinPage=math.min(coinPage,pages)
          for i=(coinPage-1)*per+1,math.min(coinPage*per,#ids),4 do
            local items={}
            for j=i,math.min(i+3,coinPage*per,#ids) do
              local idx=ids[j]; items[#items+1]={'coin'..idx,money(denoms[idx]),function() send(driver,'COIN',r.rev..','..idx) end}
            end
            row(items)
          end
          if pages>1 then row({{'cp','‹',function() coinPage=math.max(1,coinPage-1) end},{'cn',coinPage..'/'..pages..' ›',function() coinPage=math.min(pages,coinPage+1) end}}) end
        end
        if r.phase==5 then text('Com o troco correto, libere a roleta. O bilhete é entregue automaticamente.') end
      end
    end
    if not r.busy and r.onDesk then text('Recolhendo dinheiro automaticamente...') end
    if statusText~='' then text(statusText) end
  elseif page=='tickets' and driver then
    local r=remote
    text('Linha: '..(remoteLine or '—')..' | R$ '..money(remoteFare),true)
    text(r.busy and 'Passageiro no caixa' or 'Aguardando próximo passageiro',true)
    text('Tarifa: R$ '..money(r.price or remoteFare))
    if r.busy and r.paid and (r.phase==5 or r.phase==7) then
      if r.due and r.due>0 then
        local ids={}; for idx in pairs(denoms) do ids[#ids+1]=idx end; table.sort(ids,function(a,b) return denoms[a]==denoms[b] and a<b or denoms[a]<denoms[b] end)
        local per=small and 8 or 12; local pages=math.max(1,math.ceil(#ids/per)); coinPage=math.min(coinPage,pages)
        for i=(coinPage-1)*per+1,math.min(coinPage*per,#ids),4 do
          local items={}
          for j=i,math.min(i+3,coinPage*per,#ids) do
            local idx=ids[j]; items[#items+1]={'coin'..idx,money(denoms[idx]),function() send(driver,'COIN',r.rev..','..idx) end}
          end
          row(items)
        end
        if pages>1 then row({{'cp','‹',function() coinPage=math.max(1,coinPage-1) end},{'cn',coinPage..'/'..pages..' ›',function() coinPage=math.min(pages,coinPage+1) end}}) end
      end
      if r.phase==5 then
        if statusText=='Catraca liberada.' then
          text('Catraca liberada; aguardando próximo NPC.')
        elseif r.due~=nil and r.given==r.due then
          text('Troco correto. Libere pelo painel de cobrança.')
        else text('Catraca bloqueada: complete o troco.',true) end
      end
    elseif r.busy then text(r.phase and r.phase>=6 and 'Finalizando atendimento...' or 'Aguardando dinheiro do passageiro...')
    else text('Sem pedido. O caixa será liberado automaticamente.') end
    if remoteMode=='PHYSICAL' then text('Use as moedas da gaveta original ou os botões.') end
    if remoteMode=='BRL' and drawerNative and drawerProfile and drawerProfile.enabled then text('Clique nas moedas 3D ou nos botões.'); button('dsetup','Editar gaveta',function() page='drawer'; drawerRefresh() end) end
    if statusText~='' then text(statusText) end
    if lastReceipt~='' and not r.busy then text(lastReceipt) end

  else
    if crew then text('Cobrador: '..name(crew.id),true); if ownerMode~='NATIVE' then text('Tarifa da linha: R$ '..money(ownerFare)); text(ownerMode=='PHYSICAL' and 'Gaveta original em reais.' or 'Modo brasileiro virtual ativo.') else text('Bilhetagem original do OMSI ativa.') end; button('revoke','Desativar cobrador',function() revoke('Removido pelo motorista') end) end
    if incoming then
      local req=incoming; text(name(req.id)..' solicitou ser cobrador.',true)
      button('accept','Autorizar',function()
        if incoming~=req or role~='owner' or locked or crew or not omsi.bus.coop_peer_inside(req.id) then notice('Passageiro não está no seu ônibus.'); return end
        req.physical=type(omsi.bus.coop_br_physical_fare)=='function'; req.bus=ownBus()
        if send(req,'OFFER',req.physical and '1' or '0') then req.offered=true end
      end)
      button('reject','Recusar',function() send(req,'DENY'); incoming=nil end)
    end
    if driver then
      text('Motorista: '..name(driver.id),true)
      text(remoteMode=='NATIVE' and 'Modo original do OMSI' or (remoteMode=='PHYSICAL' and 'Gaveta original em reais' or 'Modo brasileiro'),true)
      if drawerNative and remoteMode=='BRL' then
        if not drawerModel then text('Aguardando identificação do modelo remoto...')
        elseif not drawerProfile then
          text('Deseja instalar a gaveta virtual?',true)
          button('dyes','Instalar gaveta virtual',function() if replacementNative and omsi.bus.coop_mesh_action('drawer_start') then drawerSelecting=true;page='drawer_pick' elseif drawerEnable() then page='drawer';drawerRefresh() else notice('Posição do jogador indisponível.') end end)
          button('dno','Não — manter modo atual',function() if drawerDefault() then drawerProfile.enabled=false; drawerSave(); drawerRefresh() end end)
        elseif drawerProfile.enabled then button('dedit','Configurar gaveta virtual',function() page='drawer'; drawerRefresh() end)
        else button('denable','Instalar gaveta virtual',function() if drawerProfile.replacement then drawerEnable();page='drawer';drawerRefresh();syncMeshes(true) elseif replacementNative and omsi.bus.coop_mesh_action('drawer_start') then drawerSelecting=true;page='drawer_pick' elseif drawerEnable() then page='drawer';drawerRefresh() else notice('Posição do jogador indisponível.') end end) end
      end
      if drawerNative and drawerModel then button('profiles','Perfis de veículos',function() profilePage=1; profileSource=nil; page='profiles' end) end
      if seatNative and drawerModel then
        button('seat_edit','Configurar assento do cobrador',function()
          seatDraft=drawerProfile and drawerProfile.seat and seatCopy(drawerProfile.seat) or nil
          if seatDraft then seatApply('configure',seatDraft)
          elseif seatPickNative then seatSelecting=omsi.bus.coop_mesh_action('seat_start')
          else seatDraft=seatOrigin(); if seatDraft then seatApply('configure',seatDraft) end end
          page='seat'
        end)
      end
      if remoteMode=='BRL' and not remoteCashReady then
        text('Preparação da gaveta: configure o ônibus antes de cobrar.',true)
        if statusText~='' then text(statusText) end
        if startPendingAt and omsi.time()-startPendingAt<3 then text('Aguardando confirmação do motorista...')
        elseif drawerProfile and drawerProfile.enabled then
          button('start_cash','Iniciar bilhetagem',function()
            drawerRefresh()
            local point=type(omsi.bus.coop_drawer_payment_point)=='function' and omsi.bus.coop_drawer_payment_point()
            if not point then notice('Não foi possível localizar a gaveta na cabine.'); return end
            if send(driver,'STARTCASH',point) then startPendingAt=omsi.time(); statusText='' end
          end)
        else text('Instale ou carregue a gaveta virtual primeiro.') end
      else
        button('tickets','Menu de bilhetagem',function() page='tickets'; send(driver,'STATUS') end)
      end
      button('signal','Bater na roleta',function() if send(driver,'SIGNAL') then sound() end end)
      text('Use o mouse para o caixa e os menus.')
      button('leave','Abandonar função',leave)
    elseif outgoing then text(setupChoice=='waiting' and 'Aguardando confirmação do caixa...' or 'Aguardando '..name(outgoing.id)); button('cancel','Cancelar pedido',leave)
    elseif role=='passenger' and not crew then
      text('Ônibus de: '..name(id),true)
      button('request','Solicitar cobrador',function()
        local rr,now=detect(); if rr~='passenger' or now~=id then return end
        serial=serial+1; local req={id=id,token=tostring(math.floor(omsi.time()*1000))..'_'..serial}
        if send(req,'REQUEST') then outgoing=req end
      end)
    elseif role=='owner' and not crew and not incoming then text(locked and 'Solicitações bloqueadas.' or 'Aguardando solicitações.')
    elseif not crew and not incoming then text('Embarque no ônibus de outro jogador.') end
    if role=='owner' then button('lock',locked and 'Liberar solicitações' or 'Bloquear solicitações',function() locked=not locked; if locked and incoming then send(incoming,'DENY'); incoming=nil end end) end
  end
  if page=='home' and driver and meshNative then button('mesh_edit','Remover mesh',function() if omsi.bus.coop_mesh_action('start') then page='meshes'; drawerRefresh() else notice('Editor indisponível.') end end) end
  if page~='home' then button('back','Continuar',function() stopSeatPick(); if page=='meshes' and meshNative then omsi.bus.coop_mesh_action('stop') end; page='home'; drawerRefresh() end) else button('close','Fechar painel',close) end
  button('main_min','Minim. Painel',function() stopSeatPick();if page=='drawer_pick' then page='home' end; mainMin=true end)
  local parts={tostring(sw),tostring(sh),tostring(driver~=nil),page}
  local function signature(el) parts[#parts+1]=table.concat({el.type or '',el.id or '',el.text or '',el.weight or ''},'\30'); for _,e in ipairs(el.children or {}) do signature(e) end end
  for _,e in ipairs(c) do signature(e) end
  local sig=table.concat(parts,'\31'); if lastPanel==sig then return end
  if nativePanel(PANEL,{mode='regular',anchor='top_right',x=10,y=10,width=width,padding=8,gap=4,children=c}) then lastPanel=sig end
end
omsi.on('lan_message',function(id,msg)
  if not ready or type(msg)~='string' or not peer(id) then return end
  local kind,token,val=msg:match('^COOP20:([A-Z]+):([%w_]+):(.*)$'); if not kind or #token>32 then return end
  if kind=='REQUEST' then
    local role=detect(); local req={id=id,token=token}
    if role~='owner' or locked or crew or incoming or outgoing or driver or not omsi.bus.coop_peer_inside(id) then send(req,'DENY'); return end
    incoming=req; mainMin=false; if not opened then opened=true; page='home' end; notice(name(id)..' solicitou ser cobrador. Abra Cooperativo.')
  elseif same(outgoing,id,token) and kind=='OFFER' then
    if not setupChoice and not outgoing.chosen then outgoing.physical=val=='1'; setupChoice='drawer'; mainMin=false; opened=true; page='home' end
  elseif same(outgoing,id,token) and kind=='ACCEPT' then
    if outgoing.chosen~=val then return end
    driver=outgoing; outgoing=nil; resetRemote(); remoteMode=decodeMode(val); remoteCashReady=remoteMode~='BRL'; if remoteCashReady then paymentSession(true) end; page='home'; notice('Cobrador autorizado.'); send(driver,'STATUS')
  elseif same(outgoing,id,token) and kind=='DENY' then outgoing=nil; setupChoice=nil; notice(val~='' and val or 'Solicitação recusada ou passageiro não detectado.')
  elseif same(incoming,id,token) and kind=='CHOOSE' then acceptChoice(incoming,val)
  elseif same(incoming,id,token) and kind=='LEAVE' then incoming=nil
  elseif same(crew,id,token) then
    if kind=='LEAVE' then revoke()
    elseif authorized() then
      if kind=='SIGNAL' then sound(); notice('Cobrador: desembarque concluído')
      elseif kind=='STARTCASH' then startVirtual(val)
      elseif kind=='MESH' then receiveMeshes(val)
      elseif kind=='STATUS' then if ownerCashReady then if ownerMode=='BRL' then send(crew,'READY') end; queueCatalog(); sendState(true) else sendStats(true) end
      elseif kind=='COIN' or kind=='CLEAR' or kind=='RELEASE' or kind=='NTICKET' or kind=='NTAKE' then actionFor(kind,val) end
    end
  elseif same(driver,id,token) then
    if kind=='REVOKE' then driver=nil; page='home'; resetRemote(); notice(val)
    elseif kind=='READY' and remoteMode=='BRL' then
      local first=not remoteCashReady; remoteCashReady=true; paymentSession(true); startPendingAt=nil; statusText=''
      if first then page='tickets'; mainMin=false; notice('Bilhetagem ativada.') end
    elseif kind=='SETUPFAIL' and remoteMode=='BRL' and not remoteCashReady then startPendingAt=nil; statusText=val; notice(val)
    elseif kind=='MODE' then remoteMode=decodeMode(val); drawerRefresh()
    elseif kind=='CATRESET' then tickets={}; denoms={}
    elseif kind=='CAT' then local idx,price,label=val:match('^(%d+),(%d+),(.*)$'); if idx then tickets[tonumber(idx)]={price=tonumber(price),name=label} end
    elseif kind=='DEN' then local idx,v=val:match('^(%d+),(%d+)$'); if idx then denoms[tonumber(idx)]=tonumber(v) end
    elseif kind=='STATS' then
      local n,cap,stop=val:match('^(-?%d+),(-?%d+),(.*)$')
      if n and cap then stats={pax=tonumber(n),cap=tonumber(cap),stop=stop,at=omsi.time()} end
    elseif kind=='CUR' then remote.currency=val
    elseif kind=='FARE' then local f,l=val:match('^(%d+),(.*)$'); if f then remoteFare,remoteLine=tonumber(f),l end
    elseif kind=='NRELEASED' then if remoteMode=='NATIVE' and tonumber(val)==remote.rev and statusText~='Catraca liberada.' then beep(); statusText='Catraca liberada.' end
    elseif kind=='RELEASED' then if statusText~='Catraca liberada.' then beep() end; statusText='Catraca liberada.'; lastReceipt='Última tarifa: R$ '..val
    elseif kind=='DESK' then
      local rev,phase,pax,idx,price,paid,due,given,busy,on,label=val:match('^(%d+),(-?%d+),(-?%d+),(-?%d+),(-?%d+),(-?%d+),(-?%d+),(-?%d+),([01]),([01]),(.*)$')
      local function nonneg(v) v=tonumber(v); return v and v>=0 and v or nil end
      rev=tonumber(rev)
      if rev and (not remote.rev or rev>=remote.rev) then
        if rev~=remote.rev then selected=nil; ticketPage=1; coinPage=1; statusText='' end
        remote={rev=rev,phase=nonneg(phase),pax=nonneg(pax),idx=nonneg(idx),price=nonneg(price),paid=nonneg(paid),due=nonneg(due),given=nonneg(given),busy=busy=='1',onDesk=on=='1',label=label,currency=remote.currency}
      end
    elseif kind=='FAIL' or kind=='RESULT' then statusText=val; if kind=='FAIL' then notice(val) end
    elseif kind=='RECEIPT' then lastReceipt=val; if statusText~='Catraca liberada.' then statusText='' end end
  end
  render()
end)
omsi.on('ticket_sold',function(n,p)
  if crew and ownerCashReady and authorized() then confirmNative(); send(crew,'RECEIPT','Venda registrada: '..money(cents(p))); sendState(true) end
end)
omsi.on('lan_leave',function(id)
  if crew and crew.id==id then revoke() end
  if incoming and incoming.id==id then incoming=nil end
  if (driver and driver.id==id) or (outgoing and outgoing.id==id) then driver,outgoing=nil,nil; page='home'; resetRemote() end
  render()
end)
omsi.on('menu_item',function(id)
  if id~='cooperativo' then return end
  stopSeatPick(); if meshNative then omsi.bus.coop_mesh_action('stop') end
  opened=true; autoOpened=false; mainMin=false; page='home'; render(); focusGeneration=focusGeneration+1; local g=focusGeneration
  omsi.ui.focus(true); omsi.after(0.25,function() if opened and g==focusGeneration and not omsi.ui.focused() then omsi.ui.focus(true) end end)
end)
omsi.on('key',function(k,down) if opened and down and k=='F10' then focusGeneration=focusGeneration+1; omsi.ui.focus(not omsi.ui.focused()) end end)
omsi.on('ui_click',function(panel,id) if opened and ((panel==PANEL and id~='release' and id~='nclear' and id~='info_min' and id~='info_restore') or (panel==HUD_ROLETA and (id=='release' or id=='nclear')) or (panel==INFO_PANEL and (id=='info_min' or id=='info_restore'))) and actions[id] then actions[id](); render() end end)
omsi.every(0.35,function()
  if not ready then return end
  if not omsi.lan.active() then
    revoke(); incoming,outgoing,driver=nil,nil,nil; locked=false; page='home'; resetRemote()
    observedRemote=nil; if autoOpened then close() end
  else
    local role,id=detect()
    if crew and not authorized() then revoke('Permissão ou embarque encerrado') end
    if incoming and (not peer(incoming.id) or not omsi.bus.coop_peer_inside(incoming.id) or (incoming.offered and ownBus()~=incoming.bus)) then send(incoming,'DENY'); incoming=nil end
    if (driver and (role~='passenger' or id~=driver.id)) or (outgoing and (role~='passenger' or id~=outgoing.id)) then leave() end
    local here=role=='passenger' and id or nil
    if here~=observedRemote then
      observedRemote=here
      if here and not opened then opened=true; autoOpened=true; mainMin=false; page='home'
      elseif not here and autoOpened then close() end
    end
    if crew and ownerCashReady then
      paymentSession(true)
      if not refreshFare(false) then revoke('Modo brasileiro indisponível'); render(); return end
      collect(); sendState(false); sendStats(false)
      -- Release is one-shot and validated by the simulator. Never retry automatically.
      local item=catalogQueue[1]; if item and send(crew,item[1],item[2]) then table.remove(catalogQueue,1) end
    elseif crew then sendStats(false) end
  end
  if driver and remoteCashReady then paymentSession(true) end
  if drawerNative and driver then
    drawerRefresh()
    syncMeshes(false)
    for _=1,16 do
      local click=omsi.bus.coop_drawer_click(); if not click then break end
      local pax,idx=click:match('^(%d+),(%d+)$'); pax,idx=tonumber(pax),tonumber(idx)
      local r=remote
      if remoteCashReady and remoteMode=='BRL' and page~='drawer' and page~='drawer_pick' and page~='meshes' and page~='seat' and r.busy and r.phase==5 and r.rev and pax==r.pax and idx and denoms[idx] and r.due and r.given and r.given+denoms[idx]<=r.due then send(driver,'COIN',r.rev..','..idx) end
    end
  end
  render()
end)
omsi.on('stop',function() paymentSession(false); if meshNative then omsi.bus.coop_mesh_action('reset') end; hideCashHud(); hideInfo(); drawerHide(); if crew then revoke('Plugin encerrado') end end)
omsi.on('start',function() omsi.ui.set_menu_item('cooperativo','Cooperativo','directions_bus'); omsi.log('Cooperativo V3-dev2.1: extensão nativa '..(ready and 'detectada' or 'ausente')) end)
