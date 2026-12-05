//! Reversible mesh editing. Confirmed visibility is shared with the authorized driver only.
use crate::App;
use glam::{Mat4, Vec2, Vec3};
use omsi_geometry::MeshData;
use omsi_render::{AlphaMode, Renderer, Scene};
use omsi_sim::{VehicleInstance, VehicleType};
use std::path::PathBuf;

/// Section zero is the front body; section n is trailers[n - 1].
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
struct MeshKey { section: usize, index: usize, part: Part }
// A part is addressed by a triangle ordinal in the ORIGINAL O3D index order.
// Radius is measured in centimetres in model space. 0 is the connected island.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
enum Part { Full, Island(u32), Region(u32,u16) }
const MAX_TRIANGLES:usize=250_000;
fn bounds(mesh:&MeshData,triangles:&[usize])->Option<(Vec3,Vec3)> {
    let mut lo=Vec3::splat(f32::INFINITY);let mut hi=Vec3::splat(f32::NEG_INFINITY);
    for &t in triangles {for &i in mesh.indices.get(t*3..t*3+3)? {
        let p=*mesh.positions.get(i as usize)?;if !p.is_finite(){return None;}lo=lo.min(p);hi=hi.max(p);
    }}
    (lo.is_finite() && hi.is_finite()).then_some((lo,hi))
}
fn full_bounds(mesh:&MeshData)->Option<(Vec3,Vec3)> {
    let (lo,hi)=mesh.positions.iter().fold((Vec3::splat(f32::INFINITY),Vec3::splat(f32::NEG_INFINITY)),|(lo,hi),p|(lo.min(*p),hi.max(*p)));
    (lo.is_finite() && hi.is_finite()).then_some((lo,hi))
}
fn root(parent:&mut [usize],mut n:usize)->usize {
    while parent[n]!=n {let p=parent[n];parent[n]=parent[p];n=parent[n];}n
}
// Weld only for connectivity, never change the authored vertices, UVs or normals.
// Use shared edges (not a single touching vertex) and a 0.1 mm grid across UV seams.
fn island(mesh:&MeshData,seed:usize)->Option<Vec<usize>> {
    use std::collections::HashMap;
    let n=mesh.indices.len()/3;if n==0 || n>MAX_TRIANGLES || seed>=n || mesh.positions.len()>MAX_TRIANGLES*3{return None;}
    let mut vertices=HashMap::new();let mut weld=Vec::with_capacity(mesh.positions.len());
    for &p in &mesh.positions {
        if !p.is_finite() || p.abs().max_element()>1000.0{return None;}
        let k=((p.x*10000.0).round() as i32,(p.y*10000.0).round() as i32,(p.z*10000.0).round() as i32);
        let next=vertices.len();weld.push(*vertices.entry(k).or_insert(next));
    }
    let mut edges=HashMap::new();let mut parent:Vec<_>=(0..n).collect();
    for (t,tri) in mesh.indices.chunks_exact(3).enumerate(){
        let v=[*weld.get(tri[0] as usize)?,*weld.get(tri[1] as usize)?,*weld.get(tri[2] as usize)?];
        for (a,b) in [(v[0],v[1]),(v[1],v[2]),(v[2],v[0])] {
            if a==b{continue;}let key=(a.min(b),a.max(b));
            if let Some(&prev)=edges.get(&key){let x=root(&mut parent,t);let y=root(&mut parent,prev);if x!=y{parent[x.max(y)]=x.min(y);}}
            else {edges.insert(key,t);}
        }
    }
    let r=root(&mut parent,seed);
    Some((0..n).filter(|&t|root(&mut parent,t)==r).collect())
}
fn triangles(mesh:&MeshData,part:Part)->Option<Vec<usize>> {
    let n=mesh.indices.len()/3;
    match part {
        Part::Full=>Some((0..n).collect()),
        Part::Island(seed)=>island(mesh,seed as usize),
        Part::Region(seed,cm)=>{
            if n==0 || n>MAX_TRIANGLES || seed as usize>=n || !(10..=90).contains(&cm){return None;}
            let a=mesh.indices.get(seed as usize*3..seed as usize*3+3)?;
            let center=(*mesh.positions.get(a[0] as usize)?+*mesh.positions.get(a[1] as usize)?+*mesh.positions.get(a[2] as usize)?)/3.0;
            let radius=f32::from(cm)*0.01;let mut out=Vec::new();
            for (t,tri) in mesh.indices.chunks_exact(3).enumerate(){
                if tri.iter().all(|&i|mesh.positions.get(i as usize).is_some_and(|p|p.distance_squared(center)<=radius*radius)){out.push(t);}
            }
            (!out.is_empty() && out.contains(&(seed as usize))).then_some(out)
        }
    }
}
fn part_bounds(mesh:&MeshData,part:Part)->Option<(Vec3,Vec3)> {
    if part==Part::Full {full_bounds(mesh)} else {bounds(mesh,&triangles(mesh,part)?)}
}
fn suitable(lo:Vec3,hi:Vec3,drawer:bool)->bool {
    let e=hi-lo;
    if drawer {e.x>=0.12 && e.y>=0.12 && e.x<=1.0 && e.y<=1.0 && e.z>=0.015 && e.z<=0.45}
    else {e.x>=0.08 && e.y>=0.08 && e.x<=0.95 && e.y<=1.0 && e.z<=1.8}
}
fn choose_part(mesh:&MeshData,seed:u32,drawer:bool,seat:bool)->Option<(Part,Vec3,Vec3)> {
    let (full_lo,full_hi)=full_bounds(mesh)?;
    let comp=island(mesh,seed as usize);
    if let Some(ref ids)=comp {
        let (lo,hi)=bounds(mesh,ids)?;
        // Preserve a compact drawer made of several disconnected wells. If the clicked
        // island already fits and is substantially smaller, prefer that island instead.
        let e=hi-lo;let full=full_hi-full_lo;
        if drawer && suitable(full_lo,full_hi,true) && (!suitable(lo,hi,true) || (full.x<=e.x*1.5 && full.y<=e.y*1.5)) {
            return Some((Part::Full,full_lo,full_hi));
        }
        let part=if ids.len()==mesh.indices.len()/3 {Part::Full} else {Part::Island(*ids.first()? as u32)};
        if !drawer && !seat || suitable(lo,hi,drawer) {return Some((part,lo,hi));}
    } else if !drawer && !seat {return Some((Part::Full,full_lo,full_hi));}
    // Do not silently fall back to a whole joined dashboard or pair of seats.
    // Preview a bounded region automatically; confirmation is still mandatory.
    for cm in if drawer {[32,40,25,48,20,18]} else {[30,38,25,45,20,18]} {
        let part=Part::Region(seed,cm);
        if let Some((lo,hi))=part_bounds(mesh,part) {if suitable(lo,hi,drawer){return Some((part,lo,hi));}}
    }
    // No safe automatic fit: preserve an editable region if possible. No auto-confirm.
    for cm in [35,45,55,65,75,90] {let part=Part::Region(seed,cm);if let Some((lo,hi))=part_bounds(mesh,part){return Some((part,lo,hi));}}
    if let Some(ids)=comp {let (lo,hi)=bounds(mesh,&ids)?;return Some((Part::Island(*ids.first()? as u32),lo,hi));}
    Some((Part::Full,full_lo,full_hi))
}
// Rebuild the index buffer only. Keep material slots, UVs, normals and winding.
fn remaining(mesh:&MeshData,parts:&[Part])->Option<MeshData> {
    if mesh.indices.len()%3!=0 || mesh.ranges.is_empty(){return None;}
    let mut removed=vec![false;mesh.indices.len()/3];
    for &p in parts {for t in triangles(mesh,p)? {*removed.get_mut(t)?=true;}}
    let mut out=mesh.clone();out.indices.clear();out.ranges.clear();
    for &(first,count,slot) in &mesh.ranges {
        if first%3!=0 || count%3!=0{return None;}
        let start=out.indices.len() as u32;
        for k in (first as usize..(first as usize).checked_add(count as usize)?).step_by(3) {
            if !*removed.get(k/3)? {out.indices.extend_from_slice(mesh.indices.get(k..k+3)?);}
        }
        let count=out.indices.len() as u32-start;
        if count>0 {out.ranges.push((start,count,slot));}
    }
    Some(out)
}


fn section_type(bus: &VehicleInstance, section: usize) -> Option<&VehicleType> {
    if section == 0 { Some(bus.ty.as_ref()) }
    else { Some(bus.trailers.get(section - 1)?.ty.as_ref()) }
}
fn section_instances<'a>(front: &'a [usize], trailers: &'a [crate::scene::VehicleRender], section: usize) -> Option<&'a [usize]> {
    if section == 0 { Some(front) }
    else { Some(trailers.get(section - 1)?.instances.as_slice()) }
}
fn model_paths(bus: &VehicleInstance) -> impl Iterator<Item = &PathBuf> {
    std::iter::once(&bus.ty.def.path).chain(bus.trailers.iter().map(|t| &t.ty.def.path))
}

#[derive(Default)]
pub(crate) struct Editor {
    bus: Option<(u32, Vec<PathBuf>)>,
    editing: bool,
    seat_mode: bool,
    drawer_mode: bool,
    replacement: Option<ReplacementKey>,
    replacement_raw: Option<String>,
    selected: Option<(MeshKey, Vec3, Vec3)>,
    hit_seed: Option<u32>,
    key_cache:std::cell::RefCell<std::collections::HashMap<MeshKey,String>>,
    partial_scene:u64,
    variants:Vec<Variant>,
    applied:Vec<(usize,usize,usize)>,
    hidden: Vec<MeshKey>,
    serial: u64,
    marker: Option<usize>,
    shared: Option<Shared>,
}
const MAX_SHARED: usize = 64;
struct Shared { conductor:u32, paths:Vec<PathBuf>, keys:Vec<MeshKey>, replacement:Option<ReplacementKey>, serial:u64, uid:u64 }
#[derive(Clone, Copy, Debug)]
struct ReplacementKey { key: MeshKey, flip: bool, lo:Vec3, hi:Vec3 }
struct Variant { original:usize, keys:Vec<MeshKey>, mesh:Option<usize>, used:bool }
fn key_text(bus:&VehicleInstance,key:MeshKey)->Option<String> {
    let base=format!("{},{},{:08x}",key.section,key.index,signature(bus,key)?);
    Some(match key.part {Part::Full=>base,Part::Island(seed)=>format!("{base},{seed},0"),Part::Region(seed,r)=>format!("{base},{seed},{r}")})
}
fn read_key(bus:&VehicleInstance,value:&str)->Option<MeshKey> {
    let f:Vec<_>=value.split(',').collect();if f.len()!=3 && f.len()!=5{return None;}
    let part=if f.len()==3 {Part::Full} else {let seed=f[3].parse().ok()?;match f[4].parse::<u16>().ok()?{0=>Part::Island(seed),r @ 10..=90=>Part::Region(seed,r),_=>return None}};
    let key=MeshKey{section:f[0].parse().ok()?,index:f[1].parse().ok()?,part};
    if signature(bus,key)?!=u32::from_str_radix(f[2],16).ok()? {return None;}
    if part!=Part::Full {let mesh=section_type(bus,key.section)?.mesh_data(key.index)?;triangles(&mesh,part)?;}
    Some(key)
}
fn replacement_key(bus:&VehicleInstance, value:&str)->Option<ReplacementKey> {
    let (raw,flip)=value.rsplit_once(',')?;
    let flip=match flip {"0"=>false,"1"=>true,_=>return None};
    let key=read_key(bus,raw)?;let (lo,hi)=drawer_bounds(bus,key)?;
    Some(ReplacementKey{key,flip,lo,hi})
}
fn drawer_bounds(bus:&VehicleInstance,key:MeshKey)->Option<(Vec3,Vec3)> {
    let mesh=section_type(bus,key.section)?.mesh_data(key.index)?;
    let (lo,hi)=part_bounds(&mesh,key.part)?;
    suitable(lo,hi,true).then_some((lo,hi))
}
fn placement(_bus:&VehicleInstance,k:ReplacementKey,instances:&[usize],scene:&Scene)->Option<crate::coop_drawer::Placement> {
    let inst=*instances.get(k.key.index)?;let i=scene.instances.get(inst)?;
    let local=crate::coop_drawer::fit_drawer(k.lo,k.hi,k.flip)?;
    Some(crate::coop_drawer::Placement{origin:i.origin,transform:i.transform*local,original:inst,partial:k.key.part!=Part::Full})
}
fn same_mesh(a:MeshKey,b:MeshKey)->bool {a.section==b.section && a.index==b.index}
// Stable across different installation directories. Validate section, index and model/mesh name.
fn signature(bus:&VehicleInstance,key:MeshKey)->Option<u32> {
    let ty=section_type(bus,key.section)?;
    let m=ty.meshes.get(key.index)?;
    if !m.skin.is_empty() || ty.mesh_dropped(key.index) {return None;}
    let model=ty.def.path.file_name()?.to_string_lossy().to_ascii_lowercase();
    let mesh=m.file.strip_prefix(&ty.model_dir).unwrap_or(&m.file).to_string_lossy().replace('\\',"/").to_ascii_lowercase();
    let mut h=2166136261u32;
    for b in model.bytes().chain([0]).chain(mesh.bytes()) {h=(h^u32::from(b)).wrapping_mul(16777619);}
    if key.part!=Part::Full {
        let data=ty.mesh_data(key.index)?;
        if data.indices.len()/3>MAX_TRIANGLES || data.positions.len()>MAX_TRIANGLES*3{return None;}
        // Reject different geometry even if the file names and mesh indices agree.
        for p in &data.positions {for v in [p.x,p.y,p.z] {for b in v.to_bits().to_le_bytes(){h=(h^u32::from(b)).wrapping_mul(16777619);}}}
        for &v in &data.indices {for b in v.to_le_bytes(){h=(h^u32::from(b)).wrapping_mul(16777619);}}
    }
    Some(h)
}
fn hide_keys(keys:&[MeshKey],section:usize,instances:&[usize],r:&Renderer,scene:&mut Scene) {
    for key in keys.iter().filter(|k| k.section==section && k.part==Part::Full) {
        if let Some(&inst)=instances.get(key.index) {
            if let Some(i)=scene.instances.get(inst) {
                let (alpha,uv)=(i.slot_alpha.clone(),i.slot_uv.clone());
                r.set_params(scene,inst,&alpha,false,&uv);
            }
        }
    }
}
impl Editor {
    fn cached_key(&self,bus:&VehicleInstance,key:MeshKey)->Option<String>{
        if let Some(v)=self.key_cache.borrow().get(&key){return Some(v.clone());}
        let value=key_text(bus,key)?;let mut cache=self.key_cache.borrow_mut();if cache.len()>=256{cache.clear();}cache.insert(key,value.clone());Some(value)
    }
    /// Undo our temporary mesh swaps before recalculating the render state. No authored GPU
    /// mesh is mutated; unrelated instances sharing the source keep their original geometry.
    pub(crate) fn restore_partial(&mut self,r:&Renderer,scene:&mut Scene) {
        if self.partial_scene!=scene.serial {self.partial_scene=scene.serial;self.applied.clear();self.variants.clear();return;}
        for (inst,original,edited) in self.applied.drain(..) {
            if scene.instances.get(inst).is_some_and(|i|i.mesh==edited){r.set_instance_mesh(scene,inst,original);}
        }
        for v in &mut self.variants {v.used=false;}
    }
    fn apply_parts_for(&mut self,bus:&VehicleInstance,section:usize,instances:&[usize],keys:&[MeshKey],r:&Renderer,scene:&mut Scene){
        use std::collections::BTreeMap;
        let mut groups:BTreeMap<usize,Vec<MeshKey>>=BTreeMap::new();
        for &k in keys.iter().filter(|k|k.section==section) {groups.entry(k.index).or_default().push(k);}
        for (index,keys) in groups {
            if keys.iter().any(|k|k.part==Part::Full){continue;}
            let Some(&inst)=instances.get(index) else{continue;};
            let Some(i)=scene.instances.get(inst) else{continue;};let original=i.mesh;
            let idx=if let Some(idx)=self.variants.iter().position(|v|v.original==original && v.keys==keys){idx}else{
                let Some(mesh)=section_type(bus,section).and_then(|ty|ty.mesh_data(index)) else{continue;};
                let parts:Vec<_>=keys.iter().map(|k|k.part).collect();
                let Some(mut data)=remaining(&mesh,&parts) else{continue;};
                // A degenerate triangle is a valid empty visual mesh even on backends that
                // cannot allocate an index buffer of length zero.
                if data.indices.is_empty(){data.indices=vec![0,0,0];data.ranges=vec![(0,3,0)];}
                let edited=r.add_mesh(scene,&data);
                self.variants.push(Variant{original,keys,mesh:Some(edited),used:false});self.variants.len()-1
            };
            let v=&mut self.variants[idx];v.used=true;
            if let Some(edited)=v.mesh {r.set_instance_mesh(scene,inst,edited);self.applied.push((inst,original,edited));}
        }
    }
    pub(crate) fn apply_partials(&mut self,bus:Option<(u32,&VehicleInstance,&[usize],&[crate::scene::VehicleRender])>,player:Option<&crate::player::Player>,local_box:bool,shared_box:bool,r:&Renderer,scene:&mut Scene){
        if let Some((id,b,front,trailers))=bus.filter(|(id,b,_,_)|self.matches(*id,b)) {
            let _=id;let mut keys=self.hidden.clone();if local_box {if let Some(k)=self.replacement {keys.push(k.key);}}
            self.apply_parts_for(b,0,front,&keys,r,scene);
            for (i,t) in trailers.iter().enumerate(){self.apply_parts_for(b,i+1,&t.instances,&keys,r,scene);}
        }
        if let (Some(s),Some(p))=(&self.shared,player){
            let mut keys=s.keys.clone();if shared_box {if let Some(k)=s.replacement{keys.push(k.key);}}
            self.apply_parts_for(&p.vehicle,0,&p.render.instances,&keys,r,scene);
            for (i,t) in p.trailer_renders.iter().enumerate(){self.apply_parts_for(&p.vehicle,i+1,&t.instances,&keys,r,scene);}
        }
        // Keep only live variants. Repeated frame ticks never allocate another copy.
        self.variants.retain(|v|{if !v.used {if let Some(id)=v.mesh{r.free_mesh(scene,id);}}v.used});
    }
    pub(crate) fn clear_shared(&mut self) {self.shared=None;}
    pub(crate) fn sync_shared(&mut self, conductor:Option<u32>, player:Option<&crate::player::Player>, r:&Renderer, scene:&mut Scene) {
        let valid=self.shared.as_ref().zip(player).is_some_and(|(s,p)| conductor==Some(s.conductor) && s.serial==scene.serial && s.uid==p.uid && s.paths.iter().eq(model_paths(&p.vehicle)));
        if !valid {self.shared=None;return;}
        if let (Some(s),Some(p))=(&self.shared,player) {
            hide_keys(&s.keys,0,&p.render.instances,r,scene);
            for (i,t) in p.trailer_renders.iter().enumerate() {hide_keys(&s.keys,i+1,&t.instances,r,scene);}
        }
    }

    pub(crate) fn replacement_requested(&self)->bool {self.replacement.is_some()}
    pub(crate) fn replacement_section(&self)->Option<usize> {Some(self.replacement?.key.section)}
    pub(crate) fn replacement_frame(&self,id:u32,bus:&VehicleInstance,instances:&[usize],scene:&Scene)->Option<crate::coop_drawer::Placement> {
        if !self.matches(id,bus){return None;}
        placement(bus,self.replacement?,instances,scene)
    }
    pub(crate) fn shared_frame(&self,player:Option<&crate::player::Player>,scene:&Scene)->Option<crate::coop_drawer::Placement> {
        let p=player?;let k=self.shared.as_ref()?.replacement?;
        let instances=section_instances(&p.render.instances,&p.trailer_renders,k.key.section)?;
        placement(&p.vehicle,k,instances,scene)
    }
    pub(crate) fn reset(&mut self) { self.bus=None; self.editing=false; self.seat_mode=false; self.drawer_mode=false; self.replacement=None; self.replacement_raw=None; self.selected=None; self.hit_seed=None; self.hidden.clear(); self.key_cache.get_mut().clear(); }
    fn matches(&self, id:u32, bus:&VehicleInstance) -> bool {
        self.bus.as_ref().is_some_and(|(owner,paths)| *owner==id && paths.iter().eq(model_paths(bus)))
    }
    pub(crate) fn apply_hidden(&self,id:u32,bus:&VehicleInstance,section:usize,instances:&[usize],r:&Renderer,scene:&mut Scene) {
        if !self.matches(id,bus) { return; }
        for key in self.hidden.iter().filter(|key| key.section==section && key.part==Part::Full) {
            if let Some(&inst)=instances.get(key.index) {
                if let Some(i)=scene.instances.get(inst) {
                    // Preserve all script-controlled material parameters, not just visibility.
                    let (alpha,uv)=(i.slot_alpha.clone(),i.slot_uv.clone());
                    r.set_params(scene,inst,&alpha,false,&uv);
                }
            }
        }
    }
    pub(crate) fn sync(&mut self, bus:Option<(u32,&VehicleInstance,&[usize],&[crate::scene::VehicleRender])>, r:&Renderer, scene:&mut Scene) {
        if self.serial!=scene.serial { self.serial=scene.serial; self.marker=None; self.reset(); }
        if !bus.is_some_and(|(id,v,_,_)|self.matches(id,v)) { self.reset(); }
        let target = bus.and_then(|(_,_,front,trailers)| {
            if !self.editing {return None;}
            let (key,lo,hi)=self.selected?;
            let instances=section_instances(front,trailers,key.section)?;
            let i=scene.instances.get(*instances.get(key.index)?)?;
            let ext=(hi-lo).max(Vec3::splat(0.025));
            Some((i.origin,i.transform*Mat4::from_translation((lo+hi)*0.5)*Mat4::from_scale(ext+Vec3::splat(0.012))))
        });
        if let Some((origin,transform))=target {
            if self.marker.is_none() {
                let mesh=r.add_mesh(scene,&marker_mesh());
                let mat=r.add_material(scene,None,AlphaMode::Opaque,[0.10,1.0,0.20,1.0],true);
                let inst=r.add_instance(scene,mesh,origin,transform,vec![mat]);
                r.set_casts_shadow(scene,inst,false);
                self.marker=Some(inst);
            }
            if let Some(inst)=self.marker { r.set_transform(scene,inst,origin,transform); r.set_params(scene,inst,&[],true,&[]); }
        } else if let Some(inst)=self.marker { r.set_params(scene,inst,&[],false,&[]); }
    }
}
// A fixed wire box reused for every selection: twelve green bars, no resource per click.
fn marker_mesh()->MeshData {
    let mut m=MeshData::default();
    let t=0.012;
    for axis in 0..3 { for a in [-0.5f32,0.5] { for b in [-0.5f32,0.5] {
        let mut c=Vec3::ZERO; c[(axis+1)%3]=a; c[(axis+2)%3]=b;
        let mut h=Vec3::splat(t); h[axis]=0.5+t;
        let base=m.positions.len() as u32;
        for v in 0..8 { let p=Vec3::new(if v&1==0 {-h.x}else{h.x},if v&2==0 {-h.y}else{h.y},if v&4==0 {-h.z}else{h.z}); m.positions.push(c+p);m.normals.push(p.normalize_or_zero());m.uvs.push(Vec2::ZERO); }
        for i in [0,2,3,0,3,1,4,5,7,4,7,6,0,1,5,0,5,4,2,6,7,2,7,3,0,4,6,0,6,2,1,3,7,1,7,5] {m.indices.push(base+i);}
    }}}
    m.ranges.push((0,m.indices.len() as u32,0));m
}
pub(crate) fn editing(app:&App)->bool {
    let Some(id)=crate::coop_drawer::active_owner(app) else {return false;};
    let Some(v)=app.net.remotes.remotes.get(&id) else {return false;};
    let e=&app.gfx.sim_view.lan.coop_mesh;
    e.editing && e.matches(id,v.vehicle())
}
pub(crate) fn action(app:&mut App,action:&str)->bool {
    if action=="reset" {app.gfx.sim_view.lan.coop_mesh.reset();return true;}
    let Some(id)=crate::coop_drawer::active_owner(app) else {return false;};
    let Some(v)=app.net.remotes.remotes.get(&id) else {return false;};
    let bus=v.vehicle();let e=&mut app.gfx.sim_view.lan.coop_mesh;
    if !e.matches(id,bus) {e.reset();e.bus=Some((id,model_paths(bus).cloned().collect()));}
    if let Some(raw)=action.strip_prefix("drawer_use,") {
        if e.replacement.is_some() && e.replacement_raw.as_deref()==Some(raw){return true;}
        let Some(k)=replacement_key(bus,raw) else {e.replacement=None;return false;};
        if e.hidden.iter().any(|&h|same_mesh(h,k.key) && (h.part==Part::Full || k.key.part==Part::Full || h==k.key)) {e.replacement=None;return false;}
        e.replacement=Some(k);e.replacement_raw=Some(raw.to_owned());return true;
    }
    match action {
        "drawer_clear"=>{e.replacement=None;e.replacement_raw=None;},
        "drawer_start"=>{e.editing=true;e.seat_mode=false;e.drawer_mode=true;e.selected=None;},
        "start"=>{e.editing=true;e.seat_mode=false;e.drawer_mode=false;e.selected=None;},
        "seat_start"=>{e.editing=true;e.seat_mode=true;e.drawer_mode=false;e.selected=None;},
        "stop"=>{e.editing=false;e.seat_mode=false;e.drawer_mode=false;e.selected=None;},
        "cancel"=>{e.selected=None;},
        "confirm"=>{if !e.editing || e.seat_mode || e.drawer_mode {return false;} let Some((i,_,_))=e.selected else {return false;};
            if e.replacement.is_some_and(|k|same_mesh(k.key,i) && (i.part==Part::Full || k.key.part==Part::Full || k.key==i)){return false;}
            if !e.hidden.contains(&i) {if e.hidden.len()>=MAX_SHARED {return false;} e.hidden.push(i);}e.selected=None;},
        "region"|"expand"|"reduce"=>{
            if !e.editing{return false;}let Some((mut key,_,_))=e.selected else{return false;};
            let Some(seed)=e.hit_seed else{return false;};let cm=match key.part {Part::Region(_,r)=>r,_=>35};
            let cm=match action {"expand"=>(cm+5).min(90),"reduce"=>cm.saturating_sub(5).max(10),_=>cm};
            key.part=Part::Region(seed,cm);
            let Some(mesh)=section_type(bus,key.section).and_then(|ty|ty.mesh_data(key.index)) else{return false;};
            let Some((lo,hi))=part_bounds(&mesh,key.part) else{return false;};e.selected=Some((key,lo,hi));
        },
        "undo"=>{if e.seat_mode || e.drawer_mode {return false;} e.hidden.pop();e.selected=None;},
        "restore"=>{if e.seat_mode || e.drawer_mode {return false;} e.hidden.clear();e.selected=None;},
        _=>return false,
    }
    true
}
pub(crate) fn export_hidden(app:&App)->Option<String> {
    let id=crate::coop_drawer::active_owner(app)?;
    let bus=app.net.remotes.remotes.get(&id)?.vehicle();
    let e=&app.gfx.sim_view.lan.coop_mesh;
    if !e.matches(id,bus) {return Some(String::new());}
    let mut values=Vec::new();
    for &key in &e.hidden {values.push(e.cached_key(bus,key)?);}
    if let Some(k)=e.replacement {values.push(format!("R{},{}",e.cached_key(bus,k.key)?,u8::from(k.flip)));}
    Some(values.join(";"))
}
pub(crate) fn import_hidden(app:&mut App,conductor:u32,data:&str)->bool {
    if app.net.crew.conductor()!=Some(conductor) || !crate::plugin_io::bus::coop_peer_inside(app,conductor) || app.session.on_foot.is_some() || data.len()>4096 {return false;}
    let Some(p)=app.player.as_ref() else {return false;};
    let Some(scene)=app.scene.as_ref() else {return false;};
    let bus=&p.vehicle;
    let mut keys=Vec::new();let mut replacement=None;
    for item in data.split(';').filter(|s| !s.is_empty()) {
        if let Some(raw)=item.strip_prefix('R') {
            if replacement.is_some(){return false;}
            let Some(k)=replacement_key(bus,raw) else {return false;};
            replacement=Some(k);continue;
        }
        if keys.len()>=MAX_SHARED {return false;}
        let Some(key)=read_key(bus,item) else{return false;};
        if keys.contains(&key){return false;}keys.push(key);
    }
    if replacement.is_some_and(|k|keys.iter().any(|&h|same_mesh(h,k.key) && (h.part==Part::Full || k.key.part==Part::Full || h==k.key))){return false;}
    let shared=Shared{conductor,paths:model_paths(bus).cloned().collect(),keys,replacement,serial:scene.serial,uid:p.uid};
    app.gfx.sim_view.lan.coop_mesh.shared=Some(shared);
    true
}
pub(crate) fn drawer_key(app:&App)->Option<String> {
    let id=crate::coop_drawer::active_owner(app)?;let bus=app.net.remotes.remotes.get(&id)?.vehicle();
    let e=&app.gfx.sim_view.lan.coop_mesh;
    if !e.editing || !e.drawer_mode || !e.matches(id,bus){return None;}
    let (key,lo,hi)=e.selected?;
    if !suitable(lo,hi,true){return None;}
    Some(format!("{},0",e.cached_key(bus,key)?))
}
pub(crate) fn status(app:&App)->Option<String> {
    let id=crate::coop_drawer::active_owner(app)?;let bus=app.net.remotes.remotes.get(&id)?.vehicle();
    let e=&app.gfx.sim_view.lan.coop_mesh;
    if !e.matches(id,bus) {return Some("0|".into());}
    let name=e.selected.and_then(|(key,_,_)| {
        let m=section_type(bus,key.section)?.meshes.get(key.index)?;
        let name=m.file.to_string_lossy().replace(['|','\r','\n']," ");
        let suffix=match key.part {Part::Full=>" [completa]".into(),Part::Island(_)=>" [ilha]".into(),Part::Region(_,cm)=>format!(" [regiao {}cm]",cm)};
        Some(if key.section==0 {format!("{name}{suffix}")} else {format!("Trail {}: {}{}",key.section,name,suffix)})
    }).unwrap_or_default();
    Some(format!("{}|{}",e.hidden.len(),name))
}
/// Estimate a seat from the selected rigid mesh in the unfolded cabin frame.
/// A bounding box cannot identify upholstery or facing reliably; the editor retains XYZ/yaw adjustments.
pub(crate) fn seat_origin(app:&App)->Option<String> {
    let id=crate::coop_drawer::active_owner(app)?;
    let bus=app.net.remotes.remotes.get(&id)?.vehicle();
    let e=&app.gfx.sim_view.lan.coop_mesh;
    if !e.editing || !e.seat_mode || !e.matches(id,bus) {return None;}
    let (key,lo,hi)=e.selected?;
    let instances=app.gfx.sim_view.lan.coop_instances(id,key.section)?;
    let inst=app.scene.as_ref()?.instances.get(*instances.get(key.index)?)?;
    let (origin,rot)=if key.section==0 {(bus.position,bus.body_rotation())} else {
        let t=bus.trailers.get(key.section-1)?; (t.position,t.body_rotation())
    };
    let inv=rot.inverse();
    let offset=(inst.origin-origin).as_vec3();
    let cabin=omsi_sim::people::BusId::Ai(crate::humans::remote_bus_id(id));
    let humans=app.session.humans.as_ref()?;
    // First undo this section's current world pose, then unfold it into the cabin.
    // Never measure the rear mesh relative to the front's current (possibly bent) pose.
    let local=|p:Vec3| humans.coop_section_to_cabin(cabin,key.section,inv.transform_point3(offset+inst.transform.transform_point3(p)));
    let mut low=Vec3::splat(f32::INFINITY); let mut high=Vec3::splat(f32::NEG_INFINITY);
    for x in [lo.x,hi.x] {for y in [lo.y,hi.y] {for z in [lo.z,hi.z] {
        let p=local(Vec3::new(x,y,z))?; low=low.min(p); high=high.max(p);
    }}}
    let extent=high-low;
    if !low.is_finite() || !high.is_finite() || extent.x>0.95 || extent.y>1.0 || extent.z>1.8
        || extent.x<0.08 || extent.y<0.08 {return None;}
    let mut hip=(low+high)*0.5;
    let floor=humans.coop_seat_stand(cabin,hip)?;
    // For a thin cushion use its top; for a whole seat use the normal seated height.
    hip.z=if extent.z<0.28 && (0.28..=0.75).contains(&(high.z-floor.z)) {high.z+0.04} else {floor.z+0.45};
    if !hip.is_finite() || hip.abs().max_element()>39.0 || humans.coop_seat_stand(cabin,hip).is_none() {return None;}
    // Most passenger seats face forward. Rotation is an explicit final adjustment.
    Some(format!("{:.3},{:.3},{:.3},0.0",hip.x,hip.y,hip.z))
}
fn ray_remaining(o:Vec3,d:Vec3,mesh:&MeshData,transform:&Mat4,excluded:&[Part])->Option<omsi_geometry::MeshHit>{
    let mut removed=vec![false;mesh.indices.len()/3];
    for &part in excluded{for t in triangles(mesh,part)?{*removed.get_mut(t)?=true;}}
    let inv=transform.inverse();let ro=inv.transform_point3(o);let rd=inv.transform_vector3(d);let scale=rd.length();if !scale.is_finite() || scale<1e-9{return None;}let rd=rd/scale;
    let mut best:Option<omsi_geometry::MeshHit>=None;
    for (t,tri) in mesh.indices.chunks_exact(3).enumerate(){if removed[t]{continue;}
        let a=*mesh.positions.get(tri[0] as usize)?;let b=*mesh.positions.get(tri[1] as usize)?;let c=*mesh.positions.get(tri[2] as usize)?;
        if let Some(dist)=omsi_geometry::ray_triangle(ro,rd,a,b,c){let dist=dist/scale;if best.is_none_or(|h|dist<h.t){best=Some(omsi_geometry::MeshHit{t:dist,index:t*3,uv:Vec2::ZERO});}}
    }
    best
}
pub(crate) fn mouse(app:&mut App)->bool {
    if !editing(app) {return false;}
    let hit = (|| {
        let id=crate::coop_drawer::active_owner(app)?;
        let bus=app.net.remotes.remotes.get(&id)?.vehicle();
        let scene=app.scene.as_ref()?;let (o,d,_)=app.cursor_ray_now()?;let d=d.normalize_or_zero();
        let hidden=&app.gfx.sim_view.lan.coop_mesh.hidden;
        let mut best:Option<(f32,MeshKey,u32)>=None;
        for section in 0..=bus.trailers.len() {
            let Some(ty)=section_type(bus,section) else {continue;};
            let Some(instances)=app.gfx.sim_view.lan.coop_instances(id,section) else {continue;};
            for (idx,&inst) in instances.iter().enumerate() {
                let key=MeshKey{section,index:idx,part:Part::Full};
                let Some(i)=scene.instances.get(inst) else {continue;};
                if !i.visible || i.mirror_only || hidden.contains(&key) {continue;}
                let Some(gpu)=scene.meshes.get(i.mesh) else {continue;};
                let ro=(o-i.origin).as_vec3();
                let center=i.transform.transform_point3(gpu.bounds_center);
                if !omsi_geometry::ray_near_sphere(ro,d,center,gpu.bounds_radius*1.1) || (ro-center).length()>4.0+gpu.bounds_radius {continue;}
                // Rigid meshes only, using the model of this exact section.
                if ty.meshes.get(idx).is_none_or(|m|!m.skin.is_empty()) || ty.mesh_dropped(idx) {continue;}
                let Some(mesh)=ty.mesh_data(idx) else {continue;};
                // Exclude hidden triangles, including the replaced part, from picking.
                let e=&app.gfx.sim_view.lan.coop_mesh;
                let mut excluded:Vec<_>=hidden.iter().filter(|&&h|same_mesh(h,key)).map(|h|h.part).collect();
                if let Some(k)=e.replacement.filter(|k|same_mesh(k.key,key)){excluded.push(k.key.part);}
                if excluded.contains(&Part::Full){continue;}
                let hit=if excluded.is_empty(){omsi_geometry::ray_mesh_hit(ro,d,&mesh,&i.transform)}else{ray_remaining(ro,d,&mesh,&i.transform,&excluded)};
                if let Some(h)=hit {if h.t>4.0 || best.is_some_and(|b|b.0<=h.t){continue;}best=Some((h.t,key,(h.index/3) as u32));}
            }
        }
        let (_,mut key,seed)=best?;
        let mesh=section_type(bus,key.section)?.mesh_data(key.index)?;
        let e=&app.gfx.sim_view.lan.coop_mesh;
        let (part,lo,hi)=choose_part(&mesh,seed,e.drawer_mode,e.seat_mode)?;key.part=part;
        Some(((key,lo,hi),seed))
    })();
    let e=&mut app.gfx.sim_view.lan.coop_mesh; e.selected=hit.map(|(s,_)|s);e.hit_seed=hit.map(|(_,seed)|seed);
    true // editor consumes the click even if it missed; never hand it to the cash desk
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn coop_mesh_indices_are_section_specific() {
        let front=MeshKey{section:0,index:4,part:Part::Full};
        let rear=MeshKey{section:1,index:4,part:Part::Full};
        let rear2=MeshKey{section:2,index:4,part:Part::Full};
        let mut hidden=vec![front,rear];
        assert!(hidden.contains(&rear));
        assert!(!hidden.contains(&rear2));
        assert_eq!(hidden.pop(),Some(rear));
        assert!(hidden.contains(&front));
    }
    fn sample()->MeshData {
        // two disconnected coplanar squares, including duplicated vertices across a UV seam
        let mut m=MeshData::default();m.positions=vec![Vec3::new(0.,0.,0.),Vec3::new(0.3,0.,0.),Vec3::new(0.3,0.3,0.),Vec3::new(0.,0.,0.),Vec3::new(0.3,0.3,0.),Vec3::new(0.,0.3,0.),Vec3::new(2.,0.,0.),Vec3::new(2.3,0.,0.),Vec3::new(2.,0.3,0.)];m.indices=(0..9).collect();m.ranges=vec![(0,6,0),(6,3,1)];m
    }
    #[test] fn hf07_islands_across_uv_seams(){let m=sample();assert_eq!(island(&m,1),Some(vec![0,1]));assert_eq!(island(&m,2),Some(vec![2]));let cut=remaining(&m,&[Part::Island(0)]).unwrap();assert_eq!(cut.indices,vec![6,7,8]);assert_eq!(cut.ranges,vec![(0,3,1)]);assert_eq!(cut.positions,m.positions);}
    #[test] fn hf07_region_keeps_other_objects(){let m=sample();let cut=remaining(&m,&[Part::Region(0,50)]).unwrap();assert_eq!(cut.indices,vec![6,7,8]);assert!(triangles(&m,Part::Region(99,30)).is_none());}
    #[test] fn hf07_selects_island_for_linked_seats(){let m=sample();let (p,lo,hi)=choose_part(&m,2,false,true).unwrap();assert_eq!(p,Part::Island(2));assert!(lo.x>=2.0 && hi.x<2.4);}
    #[test] fn hf07_oversize_connected_uses_region(){
        let mut m=MeshData::default();m.positions=vec![Vec3::new(0.,0.,0.),Vec3::new(0.3,0.,0.),Vec3::new(0.3,0.3,0.06),Vec3::new(0.,0.3,0.06),Vec3::new(4.,0.3,0.06)];
        m.indices=vec![0,1,2,0,2,3,1,2,4];m.ranges=vec![(0,9,0)];
        assert_eq!(island(&m,0),Some(vec![0,1,2]));
        let (part,lo,hi)=choose_part(&m,0,true,false).unwrap();assert!(matches!(part,Part::Region(_, _)));assert!(suitable(lo,hi,true));
        assert_eq!(remaining(&m,&[part]).unwrap().indices,vec![1,2,4]);
    }
    #[test] fn coop_selection_marker_is_valid() {
        let m=marker_mesh();assert_eq!(m.positions.len(),96);assert_eq!(m.indices.len(),432);
        assert!(m.indices.iter().all(|i|(*i as usize)<m.positions.len()));
    }
}
